--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Finalization;
with Ada.Text_IO; use Ada.Text_IO;
with Interfaces.C;
with OpenCL.Buffers;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Borrowing;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Events.Borrowing;
with OpenCL.Events.Execution;
with OpenCL.Events.Transfers;
with OpenCL.Kernels;
with OpenCL.Programs;
with OpenCL.Raw;
with OpenCL.Results;

procedure Transfer_Live is
   package D renames OpenCL.Discovery;
   package C renames OpenCL.Contexts;
   package Q renames OpenCL.Command_Queues;
   package B renames OpenCL.Buffers;
   package P renames OpenCL.Programs;
   package K renames OpenCL.Kernels;
   package E renames OpenCL.Events;
   package A renames E.Execution;
   package T renames E.Transfers;
   package R renames OpenCL.Results;
   package CL renames OpenCL.Raw;
   use type CL.Event, CL.Int, CL.ULong, CL.Command_Type, Interfaces.C.int, B.Byte, B.Byte_Array,
            R.Outcome_Kind, R.Runtime_Status, A.Submission_State, T.Submission_State,
            T.Transfer_State;

   function Native_Gate (Queue : CL.Command_Queue; Status : access CL.Int) return CL.Event
     with Import, Convention => C, External_Name => "transfer_native_gate";
   procedure Open_Gate with Import, Convention => C, External_Name => "transfer_open_gate";
   function User_Gate (Parent : CL.Context; Status : access CL.Int) return CL.Event
     with Import, Convention => C, External_Name => "transfer_user_gate";
   function Signal (Item : CL.Event; Status : CL.Int) return CL.Int
     with Import, Convention => C, External_Name => "transfer_signal";
   function Raw_Profile (Item : CL.Event; Stage : CL.UInt; Stamp : access CL.ULong) return CL.Int
     with Import, Convention => C, External_Name => "transfer_profile";
   function Raw_Type (Item : CL.Event; Kind : access CL.Command_Type) return CL.Int
     with Import, Convention => C, External_Name => "transfer_command_type";
   function Has_Native (Item : CL.Device_ID) return Interfaces.C.int
     with Import, Convention => C, External_Name => "transfer_native_supported";

   --  Unblocks gated work on any exit before non-event owners unwind, so the
   --  user-event release restriction is never violated. Never adopted.
   type Guard is new Ada.Finalization.Limited_Controlled with record
      ID : CL.Event := CL.Null_Event;
      Native : Boolean := False;
      Opened : Boolean := False;
   end record;
   overriding procedure Finalize (Item : in out Guard);
   procedure Unblock (Item : in out Guard; Code : CL.Int := CL.Complete) is
   begin
      if Item.ID /= CL.Null_Event and then not Item.Opened then
         if Item.Native then
            Open_Gate;
         elsif Signal (Item.ID, Code) /= CL.Success then
            raise Program_Error with "signal native user gate";
         end if;
         Item.Opened := True;
      end if;
   end Unblock;
   overriding procedure Finalize (Item : in out Guard) is
      Code : CL.Int;
   begin
      Unblock (Item);
      if Item.ID /= CL.Null_Event then
         Code := CL.Release_Event (Item.ID);
         pragma Assert (Code = CL.Success, "release test gate");
         Item.ID := CL.Null_Event;
      end if;
   end Finalize;

   N : constant := 48;
   Sentinel : constant B.Byte := 16#A5#;

   procedure OK (Step : String; Reply : R.Outcome) is
   begin
      pragma Assert (Reply.Kind = R.Success, Step & ": " & Reply.Kind'Image &
                     (if Reply.Status.Present then Reply.Status.Code'Image else ""));
   end OK;

   procedure Accepted (Owner : T.Transfer; Reply : T.Submission_Result; Step : String) is
   begin
      pragma Assert (Reply.State = T.Accepted and then Reply.Acquisition.Status = (True, CL.Success) and then
                     T.State (Owner) = T.Pending, Step & ": " & Reply.State'Image & " at " & Reply.Phase'Image);
   end Accepted;

   procedure Still_Pending (Owner : T.Transfer; Step : String) is
      Status : constant E.Execution_Statuses.Result := E.Execution_Status (T.Borrow (Owner));
   begin
      pragma Assert (Status.Kind = R.Success and then Status.Value.Code > CL.Complete, Step & ": still pending");
   end Still_Pending;

   procedure Complete (Owner : in out T.Transfer; Kind : CL.Command_Type; Step : String) is
      Done : T.Completion_Result;
      Native_Kind : aliased CL.Command_Type := 0;
   begin
      T.Wait (Owner, Done);
      pragma Assert (Done.State = T.Completed and then Done.Detail.Wait.Status = (True, CL.Success),
                     Step & ": completed " & Done.State'Image);
      declare
         Managed : constant E.Command_Types.Result := E.Command_Type (T.Borrow (Owner));
      begin
         pragma Assert (Managed.Kind = R.Success and then Managed.Value = Kind and then
                        Raw_Type (E.Borrowing.Borrow (T.Borrow (Owner)), Native_Kind'Access) = CL.Success and then
                        Native_Kind = Kind, Step & ": managed and native command type");
      end;
   end Complete;

   procedure Finish_Close (Owner : in out T.Transfer; Step : String) is
      Clean : T.Cleanup_Result;
   begin
      T.Close (Owner, Clean);
      OK (Step & " close", Clean.Result);
      pragma Assert (Clean.Remaining = T.Empty, Step & ": owner empty");
   end Finish_Close;

   --  A, B and F: snapshot, isolation and failed dependency on PoCL.
   procedure Basic (Platform : D.Platform; Device : D.Device) is
      Context : C.Context;
      Queue, Readback : Q.Command_Queue;
      Memory : B.Buffer;
      Writer, Reader : T.Transfer;
      Sub : T.Submission_Result;
      Done : T.Completion_Result;
      Reply : R.Outcome;
      Code : aliased CL.Int := -1;
      Initial : aliased constant B.Byte_Array := [0 .. N - 1 => Sentinel];
      Check : aliased B.Byte_Array := Initial;
      Expected : constant B.Byte_Array (3 .. 18) := [for I in 3 .. 18 => B.Byte (I * 7 mod 256)];
   begin
      C.Create (Context, Platform, [Device], Reply); OK ("context", Reply);
      Q.Create (Queue, Context, Device, (others => <>), Q.Legacy, Reply); OK ("queue", Reply);
      Q.Create (Readback, Context, Device, (others => <>), Q.Legacy, Reply); OK ("readback queue", Reply);
      B.Create (Memory, Context, N, B.Read_Write, Reply); OK ("buffer", Reply);
      B.Write (Readback, Memory, 0, Initial, Reply); OK ("initialize", Reply);

      --  A. Snapshot: the source array is modified and leaves scope while pending.
      declare
         Gate : Guard;
      begin
         Gate.ID := User_Gate (C.Borrow (Context), Code'Access);
         pragma Assert (Code = CL.Success, "user gate");
         declare
            Source : B.Byte_Array (-20 .. -5) := Expected;
         begin
            T.Enqueue_Write (Queue, Memory, 3, Source, [E.Borrowing.View (Gate.ID)], Writer, Sub);
            Accepted (Writer, Sub, "write snapshot");
            Still_Pending (Writer, "write snapshot");
            Source := [others => 0];
            pragma Assert (Source (Source'First) = 0, "caller storage reused immediately");
         end;
         Still_Pending (Writer, "write after source left scope");
         Unblock (Gate);
         Complete (Writer, CL.Command_Write_Buffer, "write snapshot");
      end;
      Finish_Close (Writer, "write snapshot");
      B.Read (Readback, Memory, 0, Check, Reply); OK ("verify snapshot", Reply);
      pragma Assert (Check (3 .. 18) = Expected and then Check (0 .. 2) = Initial (0 .. 2) and then
                     Check (19 .. N - 1) = Initial (19 .. N - 1), "device holds the original snapshot");
      Put_Line ("PASS: PoCL nonblocking write snapshot survives source modification and scope exit");

      --  B. Read isolation with prefix and suffix sentinels.
      declare
         Gate : Guard;
         Destination : B.Byte_Array (100 .. 119) := [others => 16#11#];
         Before : constant B.Byte_Array := Destination;
      begin
         Gate.ID := User_Gate (C.Borrow (Context), Code'Access);
         T.Enqueue_Read (Queue, Memory, 1, 20, [E.Borrowing.View (Gate.ID)], Reader, Sub);
         Accepted (Reader, Sub, "read");
         T.Copy_Result (Reader, Destination, Reply);
         pragma Assert (Reply.Kind = R.Invalid_Argument and then Destination = Before, "premature Copy_Result");
         T.Poll (Reader, Done);
         pragma Assert (Done.State = T.Pending, "poll before dependency");
         Unblock (Gate);
         Complete (Reader, CL.Command_Read_Buffer, "read");
         T.Copy_Result (Reader, Destination, Reply); OK ("Copy_Result", Reply);
         for I in Destination'Range loop
            pragma Assert (Destination (I) = Check (I - 100 + 1), "read byte" & I'Image);
         end loop;
         pragma Assert (Destination (100 .. 101) = [Sentinel, Sentinel] and then
                        Destination (119) = Sentinel, "prefix and suffix sentinels");
      end;
      Finish_Close (Reader, "read");
      Put_Line ("PASS: PoCL nonblocking read hidden until completion; every byte and sentinel verified");

      --  F. A failed dependency terminates the transfer; no data is exposed.
      declare
         Gate : Guard;
         Destination : B.Byte_Array (1 .. 8) := [others => 16#77#];
      begin
         Gate.ID := User_Gate (C.Borrow (Context), Code'Access);
         T.Enqueue_Read (Queue, Memory, 0, 8, [E.Borrowing.View (Gate.ID)], Reader, Sub);
         Accepted (Reader, Sub, "failing read");
         Unblock (Gate, -1001);
         T.Wait (Reader, Done);
         pragma Assert (Done.State = T.Failed and then Done.Detail.Waited and then Done.Detail.Observed, "failed");
         pragma Assert (Done.Detail.Wait.Status = (True, CL.Exec_Status_Error_For_Events_In_Wait_List) and then
                        Done.Detail.Execution.Code < 0, "separate wait and execution statuses");
         Put_Line ("  failed dependency: wait" & Done.Detail.Wait.Status.Code'Image & ", command" &
                   Done.Detail.Execution.Code'Image);
         T.Copy_Result (Reader, Destination, Reply);
         pragma Assert (Reply.Kind = R.Invalid_Argument and then Destination = [1 .. 8 => 16#77#], "no failed data");
         Finish_Close (Reader, "failed read");
      end;
      Put_Line ("PASS: PoCL failed dependency: exact statuses, no exposed data, safe staging cleanup");

      --  A real successful recovery uses the retained queue after the original
      --  queue owner has closed; host data remains inaccessible until then.
      declare
         Recovery_Queue : Q.Command_Queue;
         Recovered : T.Transfer;
         Destination : B.Byte_Array (Check'Range) := [others => 0];
      begin
         Q.Create (Recovery_Queue, Context, Device, (others => <>), Q.Legacy, Reply);
         OK ("create recovery queue", Reply);
         T.Enqueue_Read (Recovery_Queue, Memory, 0, N, E.No_Dependencies, Recovered, Sub);
         Accepted (Recovered, Sub, "recovery read");
         pragma Assert (T.Is_Open (Recovered) and then T.Status (Recovered).State = T.Pending);
         Q.Close (Recovery_Queue, Reply); OK ("close original recovery queue", Reply);
         T.Synchronize (Recovered, Done);
         OK ("explicit transfer synchronization", Done.Result);
         pragma Assert (Done.State = T.Completed and then Done.Detail.Finished
                        and then Done.Detail.Finish.Status = (True, CL.Success));
         T.Copy_Result (Recovered, Destination, Reply); OK ("recovered bytes", Reply);
         pragma Assert (Destination = Check);
         Finish_Close (Recovered, "recovered read");
         pragma Assert (not T.Is_Open (Recovered));
      end;
      Put_Line ("PASS: transfer synchronization on retained queue and exact recovered bytes");
   end Basic;

   type Stamps is array (E.Profiling_Stage) of E.Timestamp;
   --  G. Managed profiling compared with independent native queries.
   function Profile (Item : E.Identity; Label : String) return Stamps is
      Values : Stamps;
      Previous : E.Timestamp := 0;
   begin
      Put ("  " & Label & ":");
      for Stage in E.Profiling_Stage loop
         declare
            Managed : constant E.Timestamps.Result := E.Profiling (Item, Stage);
            Native : aliased CL.ULong := 0;
         begin
            OK ("profiling " & Stage'Image, (Managed.Kind, Managed.Status));
            pragma Assert (Raw_Profile (E.Borrowing.Borrow (Item), E.Profiling_Stage'Pos (Stage), Native'Access) =
                           CL.Success and then Native = Managed.Value and then Native >= Previous,
                           "managed equals native profiling, monotonic stages");
            Previous := Native;
            Values (Stage) := Native;
            Put (" " & Stage'Image & "=" & Native'Image);
         end;
      end loop;
      New_Line;
      return Values;
   end Profile;

   Source : constant String :=
     "__kernel void combine(__global const uchar *a,__global const uchar *b,__global uchar *out,int bias) {" &
     " size_t i=get_global_id(0); out[i]=(uchar)(a[i]*3+(b[i]^0x5A)+bias); }";

   --  C, D, E and G: write A, write B -> kernel -> read, without hidden waits.
   procedure Graph (Platform : D.Platform; Device : D.Device; Out_Of_Order : Boolean) is
      Gate_Queue : Q.Command_Queue;
      Write_A, Write_B, Read : T.Transfer;
      Kernel_Event : E.Event;
      Gate : Guard;
      Sub : T.Submission_Result;
      Launch : A.Submission_Result;
      Reply : R.Outcome;
      Code : aliased CL.Int := -1;
      Result : B.Byte_Array (-8 .. N - 9) := [others => 0];
      Bias : constant := 19;
      function Input_A (I : Natural) return B.Byte is (B.Byte ((I * 13 + 5) mod 256));
      function Input_B (I : Natural) return B.Byte is (B.Byte ((I * I + 7) mod 251));
   begin
      declare
         Context : C.Context;
         Program : P.Program;
         Kernel : K.Kernel;
         Q_A, Q_B, Q_K, Q_R, Setup : Q.Command_Queue;
         In_A, In_B, Output : B.Buffer;
         Arg : K.Assignment_Result;
         Options : constant Q.Host_Properties := (Out_Of_Order => Out_Of_Order, Profiling => True);
         Garbage : aliased constant B.Byte_Array := [1 .. N => 16#EE#];
      begin
         C.Create (Context, Platform, [Device], Reply); OK ("graph context", Reply);
         Q.Create (Gate_Queue, Context, Device, (others => <>), Q.Legacy, Reply); OK ("gate queue", Reply);
         Q.Create (Setup, Context, Device, (others => <>), Q.Legacy, Reply); OK ("setup queue", Reply);
         Q.Create (Q_A, Context, Device, Options, Q.Legacy, Reply); OK ("queue A", Reply);
         if not Out_Of_Order then
            Q.Create (Q_B, Context, Device, Options, Q.Legacy, Reply); OK ("queue B", Reply);
            Q.Create (Q_K, Context, Device, Options, Q.Legacy, Reply); OK ("kernel queue", Reply);
            Q.Create (Q_R, Context, Device, Options, Q.Legacy, Reply); OK ("read queue", Reply);
         end if;
         P.Create_From_Source (Program, Context, Source, Reply); OK ("program", Reply);
         OK ("build", P.Build (Program, [Device]));
         K.Create (Kernel, Program, "combine", Reply); OK ("kernel", Reply);
         B.Create (In_A, Context, N, B.Read_Only, Reply); OK ("input A", Reply);
         B.Create (In_B, Context, N, B.Read_Only, Reply); OK ("input B", Reply);
         B.Create (Output, Context, N, B.Write_Only, Reply); OK ("output", Reply);
         --  Setup before the graph: garbage everywhere detects any ordering error.
         B.Write (Setup, In_A, 0, Garbage, Reply); OK ("garbage A", Reply);
         B.Write (Setup, In_B, 0, Garbage, Reply); OK ("garbage B", Reply);
         B.Write (Setup, Output, 0, Garbage, Reply); OK ("garbage output", Reply);
         K.Set_Argument (Kernel, 0, In_A, Arg); OK ("arg 0", Arg.Assignment);
         K.Set_Argument (Kernel, 1, In_B, Arg); OK ("arg 1", Arg.Assignment);
         K.Set_Argument (Kernel, 2, Output, Arg); OK ("arg 2", Arg.Assignment);
         K.Set_Argument (Kernel, 3, CL.Int'(Bias), Arg); OK ("arg 3", Arg.Assignment);

         Gate.Native := True;
         Gate.ID := Native_Gate (Q.Borrow (Gate_Queue), Code'Access);
         pragma Assert (Code = CL.Success and then Gate.ID /= CL.Null_Event, "native gate");
         Q.Flush (Gate_Queue, Reply); OK ("submit gate", Reply);

         declare
            procedure Submit (QA, QB, QK, QR : Q.Command_Queue) is
               Host_A : constant B.Byte_Array (0 .. N - 1) := [for I in 0 .. N - 1 => Input_A (I)];
               Host_B : constant B.Byte_Array (7 .. N + 6) := [for I in 7 .. N + 6 => Input_B (I - 7)];
            begin
               T.Enqueue_Write (QA, In_A, 0, Host_A, [E.Borrowing.View (Gate.ID)], Write_A, Sub);
               Accepted (Write_A, Sub, "write A");
               T.Enqueue_Write (QB, In_B, 0, Host_B, [E.Borrowing.View (Gate.ID)], Write_B, Sub);
               Accepted (Write_B, Sub, "write B");
               Q.Flush (QA, Reply); OK ("submit producer A", Reply);
               Q.Flush (QB, Reply); OK ("submit producer B", Reply);
               A.Enqueue (QK, Kernel, [N], [T.Borrow (Write_A), T.Borrow (Write_B)], Kernel_Event, Launch);
               pragma Assert (Launch.State = A.Accepted, "kernel accepted: " & Launch.State'Image);
               Q.Flush (QK, Reply); OK ("submit kernel", Reply);
               T.Enqueue_Read (QR, Output, 0, N, [E.Borrow (Kernel_Event)], Read, Sub);
               Accepted (Read, Sub, "read result");
               Still_Pending (Write_A, "write A gated"); Still_Pending (Write_B, "write B gated");
               Still_Pending (Read, "read gated");
            end Submit;
         begin
            if Out_Of_Order then
               Submit (Q_A, Q_A, Q_A, Q_A);
            else
               Submit (Q_A, Q_B, Q_K, Q_R);
            end if;
         end;
         --  E. Close graph resources while pending behind a native command,
         --  not a user event. Keep the kernel event only for the timing run.
         if not Out_Of_Order then
            E.Close (Kernel_Event, Reply); OK ("close kernel event owner while pending", Reply);
         end if;
         K.Close (Kernel, Reply); OK ("close kernel", Reply);
         B.Close (In_A, Reply); OK ("close input A", Reply);
         B.Close (Output, Reply); OK ("close output", Reply);
         Q.Close (Q_A, Reply); OK ("close queue A", Reply);
         C.Close (Context, Reply); OK ("close context", Reply);
         --  Program, In_B, Setup and the remaining queues finalize here.
      end;
      Still_Pending (Read, "read pending after owners closed");
      Unblock (Gate);
      Complete (Read, CL.Command_Read_Buffer, "final read");
      T.Copy_Result (Read, Result, Reply); OK ("graph Copy_Result", Reply);
      for I in 0 .. N - 1 loop
         declare
            Expected : constant B.Byte :=
              B.Byte ((Natural (Input_A (I)) * 3 + Natural (Input_B (I) xor 16#5A#) + Bias) mod 256);
         begin
            pragma Assert (Result (I - 8) = Expected, "kernel result mismatch at" & I'Image);
         end;
      end loop;
      Complete (Write_A, CL.Command_Write_Buffer, "write A");
      Complete (Write_B, CL.Command_Write_Buffer, "write B");
      declare
         SA : constant Stamps := Profile (T.Borrow (Write_A), "write A");
         SB : constant Stamps := Profile (T.Borrow (Write_B), "write B");
         SR : constant Stamps := Profile (T.Borrow (Read), "read");
      begin
         pragma Assert (SA (E.Ended) <= SR (E.Start) and then SB (E.Ended) <= SR (E.Start),
                        "same-device dependency timing");
         if Out_Of_Order then
            declare
               SK : constant Stamps := Profile (E.Borrow (Kernel_Event), "kernel");
            begin
               pragma Assert (SA (E.Ended) <= SK (E.Start) and then SB (E.Ended) <= SK (E.Start) and then
                              SK (E.Ended) <= SR (E.Start), "out-of-order dependency timing on every edge");
            end;
            E.Close (Kernel_Event, Reply); OK ("close profiled kernel event", Reply);
         end if;
      end;
      Finish_Close (Write_A, "write A"); Finish_Close (Write_B, "write B"); Finish_Close (Read, "read");
      Put_Line ("PASS: PoCL asynchronous transfer graph; out-of-order=" & Out_Of_Order'Image &
                "; all" & N'Image & " results match the CPU");
   end Graph;

   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
begin
   OK ("platforms", (Platforms.Kind, Platforms.Status));
   for Platform of Platforms.Value loop
      declare
         CPUs : constant D.Devices.Lists.Result := D.Devices.Enumerate (Platform, D.Devices.CPU);
      begin
         if CPUs.Kind = R.Success then
            declare
               Device : constant D.Device := CPUs.Value (1);
               OOO : constant D.Devices.Availability.Result := D.Devices.Supports_Out_Of_Order (Device);
            begin
               Put_Line ("Transfer CPU: " & D.Devices.Name (Device).Value & "; " &
                         D.Platforms.Version (Platform).Value);
               OK ("out-of-order capability", (OOO.Kind, OOO.Status));
               pragma Assert (Has_Native (D.Borrowing.Borrow (Device)) /= 0, "native gate capability required");
               Basic (Platform, Device);
               if Ada.Command_Line.Argument_Count = 1 and then Ada.Command_Line.Argument (1) = "--basic-only" then
                  return;
               end if;
               pragma Assert (Ada.Command_Line.Argument_Count = 0, "unexpected transfer test argument");
               Graph (Platform, Device, False);
               if OOO.Value then
                  Graph (Platform, Device, True);
               else
                  Put_Line ("Out-of-order not advertised");
               end if;
               return;
            end;
         elsif CPUs.Kind /= R.No_Matching_Devices then
            OK ("CPU discovery", (CPUs.Kind, CPUs.Status));
         end if;
      end;
   end loop;
   raise Program_Error with "no OpenCL CPU device";
end Transfer_Live;
