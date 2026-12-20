--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Environment_Variables;
with Ada.Text_IO;
with Interfaces.C;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Events.Borrowing;
with OpenCL.Raw;
with OpenCL.Results;

procedure Event_Live is
   package E renames OpenCL.Events;
   package C renames OpenCL.Contexts;
   package Q renames OpenCL.Command_Queues;
   package D renames OpenCL.Discovery;
   package CL renames OpenCL.Raw;
   package R renames OpenCL.Results;
   use Ada.Text_IO;
   Baseline_Only : constant Boolean := Ada.Command_Line.Argument_Count = 1 and then
     Ada.Command_Line.Argument (1) = "--baseline-only";
   use type CL.Command_Queue, CL.Command_Type, CL.Context, CL.Event, CL.Int, CL.UInt, CL.ULong, CL.Size_T,
            CL.Command_Queue_Properties, E.Execution_State, R.Outcome_Kind;

   function User_Event (Parent : CL.Context; Status : access CL.Int) return CL.Event
   with Import, Convention => C, External_Name => "test_user_event";
   function Satisfy (Event : CL.Event; Fails : Interfaces.C.int) return CL.Int
   with Import, Convention => C, External_Name => "test_satisfy";
   function Raw_Profile (Event : CL.Event; Stage : CL.UInt; Stamp : access CL.ULong; Written : access CL.Size_T)
                         return CL.Int with Import, Convention => C, External_Name => "test_profile";

   Platform : D.Platform;
   Device : D.Device;
   Found : Boolean := False;

   procedure OK (Result : R.Outcome; Label : String) is
   begin
      pragma Assert (Result.Kind = R.Success, Label & ": " & Result.Kind'Image &
                       (if Result.Status.Present then Result.Status.Code'Image else ""));
   end OK;

   procedure Context (Owner : in out C.Context) is
      Result : R.Outcome;
   begin
      C.Create (Owner, Platform, [Device], Result);
      OK (Result, "create context");
   end Context;

   procedure Queue (Owner : in out Q.Command_Queue; Parent : C.Context; Options : Q.Host_Properties) is
      Result : R.Outcome;
      Expected : constant Q.Property_Mask :=
        (if Options.Profiling then CL.Queue_Profiling_Enable else 0) or
        (if Options.Out_Of_Order then CL.Queue_Out_Of_Order_Exec_Mode_Enable else 0);
   begin
      Q.Create (Owner, Parent, Device, Options, Q.Legacy, Result);
      OK (Result, "create queue");
      pragma Assert (Q.Properties (Owner).Value = Expected, "enabled queue flags");
      Put_Line ("  Queue properties:" & Expected'Image);
   end Queue;

   procedure Complete (Owner : E.Event) is
      Result : R.Outcome;
   begin
      E.Wait (Owner, Result);
      OK (Result, "event wait");
      pragma Assert (Result.Status.Present and then Result.Status.Code = CL.Success, "exact wait success");
      declare
         Observation : constant E.Execution_Statuses.Result := E.Execution_Status (E.Borrow (Owner));
      begin
         pragma Assert (Observation.Kind = R.Success and then Observation.Value.State = E.Complete and then
                          Observation.Value.Code = CL.Complete, "native event complete");
      end;
   end Complete;

   procedure Pending (Owner : E.Event; Label : String) is
      Status : constant E.Execution_Statuses.Result := E.Execution_Status (E.Borrow (Owner));
   begin
      pragma Assert (Status.Kind = R.Success and then Status.Value.State in E.Queued | E.Submitted | E.Running, Label);
   end Pending;

   procedure Inspect (Owner : E.Event; Q_ID : CL.Command_Queue; Parent : CL.Context; Kind : CL.Command_Type) is
      Item : constant E.Identity := E.Borrow (Owner);
      Info : constant E.Context_Identities.Result := E.Associated_Context (Item);
      On_Queue : constant E.Queue_Identities.Result := E.Associated_Queue (Item);
      Type_Info : constant E.Command_Types.Result := E.Command_Type (Item);
      Count : constant E.Counts.Result := E.Reference_Count (Item);
   begin
      pragma Assert (Info.Kind = R.Success and then Info.Value = Parent, "event context identity");
      pragma Assert (On_Queue.Kind = R.Success and then On_Queue.Value = Q_ID, "event queue identity");
      pragma Assert (Type_Info.Kind = R.Success and then Type_Info.Value = Kind, "event command type");
      pragma Assert (Count.Kind = R.Success and then Count.Value > 0, "event count observation");
   end Inspect;

   procedure Profile (Owner : E.Event) is
      Item : constant E.Identity := E.Borrow (Owner);
      Previous : E.Timestamp := 0;
   begin
      for Stage in E.Profiling_Stage loop
         declare
            Stamp : constant E.Timestamps.Result := E.Profiling (Item, Stage);
            Raw_Stamp : aliased CL.ULong := 0;
            Written : aliased CL.Size_T := 0;
         begin
            pragma Assert (Stamp.Kind = R.Success, "required profiling selector " & Stage'Image);
            pragma Assert (Raw_Profile (E.Borrowing.Borrow (Item), E.Profiling_Stage'Pos (Stage),
                                        Raw_Stamp'Access, Written'Access) = CL.Success and then Written = 8,
                           "independent Raw profiling query");
            pragma Assert (Stamp.Value = Raw_Stamp and then Stamp.Value >= Previous, "profiling value and order");
            Put_Line ("  Profiling " & Stage'Image & ":" & Stamp.Value'Image & " ns (managed = Raw)");
            Previous := Stamp.Value;
         end;
      end loop;
   end Profile;

   procedure In_Order is
      Parent : C.Context;
      Producer, Consumer : Q.Command_Queue;
      A, B, Non_Profiling : E.Event;
      Result : R.Outcome;
   begin
      Context (Parent);
      Queue (Producer, Parent, (others => <>));
      Queue (Consumer, Parent, (Profiling => True, others => <>));
      E.Enqueue_Marker (Producer, E.No_Dependencies, A, Result);
      OK (Result, "producer marker");
      Inspect (A, Q.Borrow (Producer), C.Borrow (Parent), CL.Command_Marker);
      Q.Flush (Producer, Result);
      OK (Result, "explicit producer Flush");
      E.Enqueue_Barrier (Consumer, [-5 => E.Borrow (A)], B, Result);
      OK (Result, "cross-queue consumer barrier");
      E.Close (A, Result);
      OK (Result, "close producer event before consumer wait");
      Complete (B);
      E.Wait (E.Borrow (B), Result);
      OK (Result, "wait on borrowed identity");
      E.Wait ([E.Borrow (B)], Result);
      OK (Result, "wait on explicit dependency list");
      Inspect (B, Q.Borrow (Consumer), C.Borrow (Parent), CL.Command_Barrier);
      Profile (B);
      E.Enqueue_Marker (Producer, E.No_Dependencies, Non_Profiling, Result);
      OK (Result, "non-profiling marker");
      Complete (Non_Profiling);
      declare
         Missing : constant E.Timestamps.Result := E.Profiling (E.Borrow (Non_Profiling), E.Start);
      begin
         if Baseline_Only then
            declare
               Stamp : aliased CL.ULong := 0;
               Written : aliased CL.Size_T := 0;
               Code : constant CL.Int := Raw_Profile (E.Borrowing.Borrow (E.Borrow (Non_Profiling)),
                                                      E.Profiling_Stage'Pos (E.Start), Stamp'Access, Written'Access);
            begin
               pragma Assert (Code = CL.Success and then Written = 8 and then Missing.Kind = R.Success
                              and then Missing.Value = Stamp, "compare the known simulator profiling discrepancy");
               Put_Line ("FAIL: Oclgrind native and managed profiling both succeed on a non-profiling queue");
            end;
         else
            pragma Assert (Missing.Kind = R.Runtime_Failure and then Missing.Status.Present and then
                             Missing.Status.Code = CL.Profiling_Info_Not_Available, "non-profiling queue unavailable");
         end if;
      end;
      Put_Line ("PASS: native in-order cross-queue dependency, explicit producer flush and release");
   end In_Order;

   procedure Gate (Out_Of_Order, Failure : Boolean) is
      Parent : C.Context;
      Target : Q.Command_Queue;
      Marker, Barrier, Later : E.Event;
      Code : aliased CL.Int := -999;
      User, Independent : CL.Event := CL.Null_Event;
      Result : R.Outcome;
      Started : Boolean := False;
   begin
      Context (Parent);
      Queue (Target, Parent, (Out_Of_Order => Out_Of_Order, Profiling => Out_Of_Order));
      User := User_Event (C.Borrow (Parent), Code'Access);
      pragma Assert (User /= CL.Null_Event and then Code = CL.Success, "create native user event");
      declare
         Dependency : constant E.Identity := E.Borrowing.View (User);
      begin
         pragma Assert (E.Associated_Queue (Dependency).Value = CL.Null_Command_Queue, "native user event has no queue");
         E.Enqueue_Marker (Target, [Dependency], Marker, Result);
         OK (Result, "marker with pending event");
         if Out_Of_Order then
            Independent := User_Event (C.Borrow (Parent), Code'Access);
            pragma Assert (Independent /= CL.Null_Event and then Code = CL.Success, "create independent user event");
            pragma Assert (Satisfy (Independent, 0) = CL.Success, "independent dependency already complete");
            E.Enqueue_Barrier (Target, [E.Borrow (Marker)], Barrier, Result);
            OK (Result, "barrier with explicitly dependent marker");
            --  Later's only explicit dependency is already complete, so it
            --  needs the barrier, not the pending user event, for ordering.
            E.Enqueue_Marker (Target, [E.Borrowing.View (Independent)], Later, Result);
            OK (Result, "later command without explicit barrier dependency");
         end if;
         Q.Flush (Target, Result);
         OK (Result, "issue gated commands");
         for Sample in 1 .. 5 loop
            Pending (Marker, "marker cannot complete before pending dependency");
            if Out_Of_Order then
               Pending (Barrier, "barrier waits for marker");
               Pending (Later, "later command cannot execute before barrier");
            end if;
            delay 0.01;
         end loop;
         pragma Assert (Satisfy (User, (if Failure then 1 else 0)) = CL.Success, "satisfy test dependency");
         Started := True;
         if Failure then
            E.Wait (Marker, Result);
            pragma Assert (Result.Kind = R.Runtime_Failure and then Result.Status.Present and then
                             Result.Status.Code = CL.Exec_Status_Error_For_Events_In_Wait_List, "failed dependency native wait");
            declare
               Parent_State : constant E.Execution_Statuses.Result := E.Execution_Status (Dependency);
               Child_State : constant E.Execution_Statuses.Result := E.Execution_Status (E.Borrow (Marker));
            begin
               pragma Assert (Parent_State.Kind = R.Success and then Parent_State.Value.State = E.Failed and then
                                Parent_State.Value.Code = -1001, "native user event failure preserved");
               pragma Assert (Child_State.Kind = R.Success and then Child_State.Value.State = E.Failed and then
                                Child_State.Value.Code < 0, "dependent command reports negative execution status");
               Put_Line ("  Failed dependency: wait" & Result.Status.Code'Image & ", user" &
                           Parent_State.Value.Code'Image & ", dependent" & Child_State.Value.Code'Image);
            end;
         else
            Complete (Marker);
            if Out_Of_Order then
               Complete (Later);
               pragma Assert (E.Execution_Status (E.Borrow (Barrier)).Value.State = E.Complete,
                              "following command implies barrier completion");
               declare
                  Marker_End : constant E.Timestamps.Result := E.Profiling (E.Borrow (Marker), E.Ended);
                  Barrier_Start : constant E.Timestamps.Result := E.Profiling (E.Borrow (Barrier), E.Start);
                  Barrier_End : constant E.Timestamps.Result := E.Profiling (E.Borrow (Barrier), E.Ended);
                  Later_Start : constant E.Timestamps.Result := E.Profiling (E.Borrow (Later), E.Start);
               begin
                  pragma Assert (Marker_End.Kind = R.Success and then Barrier_Start.Kind = R.Success and then
                                   Barrier_End.Kind = R.Success and then Later_Start.Kind = R.Success and then
                                   Marker_End.Value <= Barrier_Start.Value and then Barrier_Start.Value <= Barrier_End.Value and then
                                   Barrier_End.Value <= Later_Start.Value,
                                 "actual same-device barrier timestamp ordering");
                  Put_Line ("  Out-of-order timeline (marker end <= barrier start <= barrier end <= later start):" &
                              Marker_End.Value'Image & Barrier_Start.Value'Image & Barrier_End.Value'Image &
                              Later_Start.Value'Image & " ns");
               end;
            end if;
         end if;
      end;
      pragma Assert (CL.Release_Event (User) = CL.Success, "release test-owned dependency");
      User := CL.Null_Event;
      if Independent /= CL.Null_Event then
         pragma Assert (CL.Release_Event (Independent) = CL.Success, "release independent user event");
         Independent := CL.Null_Event;
      end if;
      Put_Line ("PASS: native pending dependency, out-of-order=" & Out_Of_Order'Image & ", failure=" & Failure'Image);
   exception
      when others =>
         if User /= CL.Null_Event then
            if not Started and then Satisfy (User, 1) /= CL.Success then
               Put_Line (Standard_Error, "could not unblock test dependency");
            end if;
            if CL.Release_Event (User) /= CL.Success then
               Put_Line (Standard_Error, "could not release test dependency");
            end if;
         end if;
         if Independent /= CL.Null_Event then
            if Satisfy (Independent, 1) /= CL.Success then
               null; -- It may already be complete.
            end if;
            if CL.Release_Event (Independent) /= CL.Success then
               Put_Line (Standard_Error, "could not release independent dependency");
            end if;
         end if;
         raise;
   end Gate;

   procedure Lifetime (Explicit : Boolean) is
      Event : E.Event;
      Q_ID : CL.Command_Queue;
      C_ID : CL.Context;
      Result : R.Outcome;
   begin
      declare
         Parent : C.Context;
         Target : Q.Command_Queue;
      begin
         Context (Parent);
         Queue (Target, Parent, (others => <>));
         Q_ID := Q.Borrow (Target);
         C_ID := C.Borrow (Parent);
         E.Enqueue_Marker (Target, E.No_Dependencies, Event, Result);
         OK (Result, "parent lifetime marker");
         if Explicit then
            Q.Close (Target, Result);
            OK (Result, "explicit queue close");
            C.Close (Parent, Result);
            OK (Result, "explicit context close");
         end if;
      end;
      Inspect (Event, Q_ID, C_ID, CL.Command_Marker);
      Complete (Event);
      Put_Line ("PASS: native metadata and wait after both parents gone; explicit=" & Explicit'Image);
   end Lifetime;

   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
begin
   pragma Assert (Platforms.Kind = R.Success, "PoCL platform required");
   for Candidate of Platforms.Value loop
      declare
         Name : constant R.Strings.Result := D.Platforms.Name (Candidate);
         Devices : constant D.Devices.Lists.Result := D.Devices.Enumerate (Candidate, D.Devices.CPU);
      begin
         if Name.Kind = R.Success and then Name.Value = Ada.Environment_Variables.Value
           ("OPENCL_QUALIFICATION_PLATFORM", "Portable Computing Language") and then
           Devices.Kind = R.Success and then Devices.Length > 0
         then
            Platform := Candidate;
            Device := Devices.Value (1);
            Found := True;
            exit;
         end if;
      end;
   end loop;
   pragma Assert (Found, "PoCL CPU required");
   Put_Line ("Event PoCL: " & D.Platforms.Version (Platform).Value & "; CPU " & D.Devices.Name (Device).Value &
               "; driver " & D.Devices.Driver_Version (Device).Value);
   In_Order;
   if Baseline_Only then
      Lifetime (True);
      Lifetime (False);
      Put_Line ("PASS: baseline event dependency, profiling and lifetime qualification");
      return;
   end if;
   pragma Assert (Ada.Command_Line.Argument_Count = 0, "unexpected event test argument");
   Gate (False, False);
   Gate (False, True);
   declare
      Capability : constant D.Devices.Availability.Result := D.Devices.Supports_Out_Of_Order (Device);
   begin
      pragma Assert (Capability.Kind = R.Success, "query out-of-order capability");
      if Capability.Value then
         Gate (True, False);
      else
         Put_Line ("Out-of-order queue not advertised by the native device");
      end if;
   end;
   Lifetime (True);
   Lifetime (False);
   Put_Line ("PASS: native PoCL managed event qualification");
end Event_Live;