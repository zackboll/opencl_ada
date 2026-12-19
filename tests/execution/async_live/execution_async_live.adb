--  SPDX-License-Identifier: Apache-2.0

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
with OpenCL.Execution;
with OpenCL.Kernels;
with OpenCL.Programs;
with OpenCL.Raw;
with OpenCL.Results;

procedure Execution_Async_Live is
   package D renames OpenCL.Discovery;
   package C renames OpenCL.Contexts;
   package Q renames OpenCL.Command_Queues;
   package B renames OpenCL.Buffers;
   package P renames OpenCL.Programs;
   package K renames OpenCL.Kernels;
   package E renames OpenCL.Events;
   package A renames E.Execution;
   package X renames OpenCL.Execution;
   package R renames OpenCL.Results;
   package CL renames OpenCL.Raw;
   use type CL.Event, CL.Int, CL.ULong, CL.Size_T, CL.Command_Type, Interfaces.C.int,
            R.Outcome_Kind, R.Runtime_Status, E.Execution_State, A.Submission_State, B.Byte, X.Byte_Observation;

   function Native_Gate (Queue : CL.Command_Queue; Status : access CL.Int) return CL.Event
     with Import, Convention => C, External_Name => "async_native_gate";
   procedure Open_Gate with Import, Convention => C, External_Name => "async_open_gate";
   function User_Gate (Parent : CL.Context; Status : access CL.Int) return CL.Event
     with Import, Convention => C, External_Name => "async_user_gate";
   function Signal (Item : CL.Event; Status : CL.Int) return CL.Int
     with Import, Convention => C, External_Name => "async_signal";
   function Has_Native (Item : CL.Device_ID) return Interfaces.C.int
     with Import, Convention => C, External_Name => "async_native_supported";
   function Raw_Profile (Item : CL.Event; Stage : CL.UInt; Stamp : access CL.ULong; Written : access CL.Size_T)
     return CL.Int with Import, Convention => C, External_Name => "async_profile";

   --  Unblock work on an exceptional exit before any non-event owner unwinds.
   --  The guard never adopts a native handle as a managed event.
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
      end if;
   end Finalize;

   N : constant := 32;
   Sentinel : constant B.Byte := 16#A5#;
   Offset : constant := 2;
   Source : constant String :=
     "__kernel void producer(__global const uchar *a,__global const uchar *b,__global uchar *out) {" &
     " size_t i=get_global_id(0); out[i]=(uchar)(a[i]+3*b[i]); }" &
     " __kernel void consumer(__global const uchar *in,__global uchar *out,int bias) {" &
     " size_t i=get_global_id(0); out[i]=(uchar)(in[i]+bias); }" &
     " __kernel void snapshot(__global const uchar *a,__global uchar *out,int bias,__local uchar *scratch) {" &
     " size_t i=get_global_id(0), j=get_local_id(0); scratch[j]=a[i]; barrier(CLK_LOCAL_MEM_FENCE);" &
     " out[i]=(uchar)(scratch[(j+1)%get_local_size(0)]+bias); }";

   procedure OK (Step : String; Reply : R.Outcome) is
   begin
      pragma Assert (Reply.Kind = R.Success, Step & ": " & Reply.Kind'Image &
                     (if Reply.Status.Present then Reply.Status.Code'Image else ""));
   end OK;

   procedure Accepted (Item : E.Event; Reply : A.Submission_Result) is
   begin
      pragma Assert (Reply.State = A.Accepted and then Reply.Acquisition.Status = (True, CL.Success) and then
                     E.Is_Open (Item), Reply.State'Image & " at " & Reply.Rejected_At'Image);
   end Accepted;

   procedure Pending (Item : E.Event) is
      Reply : constant E.Execution_Statuses.Result := E.Execution_Status (E.Borrow (Item));
   begin
      pragma Assert (Reply.Kind = R.Success and then Reply.Value.Code > CL.Complete, "command still pending");
   end Pending;

   procedure Complete (Item : E.Event) is
      Reply : R.Outcome;
   begin
      E.Wait (Item, Reply); OK ("explicit event wait", Reply);
      declare
         State : constant E.Execution_Statuses.Result := E.Execution_Status (E.Borrow (Item));
         Kind : constant E.Command_Types.Result := E.Command_Type (E.Borrow (Item));
      begin
         pragma Assert (State.Kind = R.Success and then State.Value.State = E.Complete, "command complete");
         pragma Assert (Kind.Kind = R.Success and then Kind.Value = CL.Command_ND_Range_Kernel, "NDRange event type");
      end;
   end Complete;

   type Stamps is array (E.Profiling_Stage) of E.Timestamp;
   function Profile (Item : E.Identity) return Stamps is
      Values : Stamps;
      Previous : E.Timestamp := 0;
   begin
      for Stage in E.Profiling_Stage loop
         declare
            Managed : constant E.Timestamps.Result := E.Profiling (Item, Stage);
            Stamp : aliased CL.ULong := 0;
            Written : aliased CL.Size_T := 0;
         begin
            OK ("profiling " & Stage'Image, (Managed.Kind, Managed.Status));
            pragma Assert (Raw_Profile (E.Borrowing.Borrow (Item), E.Profiling_Stage'Pos (Stage),
                           Stamp'Access, Written'Access) = CL.Success and then Written = 8 and then
                           Managed.Value = Stamp and then Stamp >= Previous, "independent native profiling");
            Previous := Stamp;
            Values (Stage) := Stamp;
            Put (" " & Stage'Image & "=" & Stamp'Image);
         end;
      end loop;
      New_Line;
      return Values;
   end Profile;

   procedure Exercise (Platform : D.Platform; Device : D.Device; Out_Of_Order : Boolean) is
      Readback, Gate_Queue : Q.Command_Queue;
      Out_A, Out_B, Snapshot_Out : B.Buffer;
      Producer_Event, Consumer_Event, Snapshot_A, Snapshot_B : E.Event;
      Gate : Guard;
      Code : aliased CL.Int := -1;
      Reply : R.Outcome;
      Launch : A.Submission_Result;
      Host_A : aliased constant B.Byte_Array := [for I in 0 .. N + 3 => B.Byte ((11 * I + 7) mod 251)];
      Host_B : aliased constant B.Byte_Array := [for I in 0 .. N + 3 => B.Byte ((I * I + 3) mod 241)];
      Initial : aliased constant B.Byte_Array := [0 .. N + 3 => Sentinel];
      Read : aliased B.Byte_Array := Initial;
      Producer_Native : CL.Event := CL.Null_Event;

      procedure Snapshot_Arguments (Kernel : in out K.Kernel; In_Buf, Out_Buf : B.Buffer;
                                   Bias : CL.Int; Bytes : D.Byte_Count) is
         Arg : K.Assignment_Result;
         procedure Check is
         begin
            OK ("set snapshot argument", Arg.Assignment); OK ("snapshot assignment cleanup", Arg.Cleanup);
         end Check;
      begin
         K.Set_Argument (Kernel, 0, In_Buf, Arg); Check;
         K.Set_Argument (Kernel, 1, Out_Buf, Arg); Check;
         K.Set_Argument (Kernel, 2, Bias, Arg); Check;
         K.Set_Local_Argument (Kernel, 3, Bytes, Arg); Check;
      end Snapshot_Arguments;

      procedure Graph_Arguments (Producer, Consumer : in out K.Kernel; A_In, B_In, Mid : B.Buffer) is
         Arg : K.Assignment_Result;
         procedure Check is
         begin
            OK ("set graph argument", Arg.Assignment); OK ("graph assignment cleanup", Arg.Cleanup);
         end Check;
      begin
         K.Set_Argument (Producer, 0, A_In, Arg); Check;
         K.Set_Argument (Producer, 1, B_In, Arg); Check;
         K.Set_Argument (Producer, 2, Mid, Arg); Check;
         K.Set_Argument (Consumer, 0, Mid, Arg); Check;
         K.Set_Argument (Consumer, 1, Out_A, Arg); Check;
         K.Set_Argument (Consumer, 2, CL.Int'(19), Arg); Check;
      end Graph_Arguments;

      procedure Check_Output (Output : B.Buffer; Pass : Natural) is
         Expected : B.Byte;
      begin
         B.Read (Readback, Output, 0, Read, Reply); OK ("readback", Reply);
         for I in Read'Range loop
            Expected := Sentinel;
            if I in Offset .. Offset + N - 1 then
               if Pass = 0 then
                  Expected := B.Byte ((Integer (Host_A (I)) + 3 * Integer (Host_B (I)) + 19) mod 256);
               elsif Pass = 1 then
                  Expected := Host_A (I - (I - Offset) mod 2 + (I - Offset + 1) mod 2) + 7;
               elsif Pass = 2 then
                  Expected := Host_B (I - (I - Offset) mod 4 + (I - Offset + 1) mod 4) + 43;
               else
                  Expected := B.Byte ((Integer (Host_A (I)) + 3 * Integer (Host_B (I))) mod 256);
               end if;
            end if;
            pragma Assert (Read (I) = Expected, "computation or sentinel mismatch at" & I'Image);
         end loop;
         Put ("  verified pass" & Pass'Image & " values:");
         for Value of Read loop Put (Value'Image); end loop;
         New_Line;
      end Check_Output;
   begin
      declare
         Context : C.Context;
         Program : P.Program;
         Producer, Consumer, Snapshot : K.Kernel;
         Queue_1, Queue_2 : Q.Command_Queue;
         In_A, In_B, Intermediate : B.Buffer;
         Options : constant Q.Host_Properties := (Out_Of_Order => Out_Of_Order, Profiling => True);
      begin
         C.Create (Context, Platform, [Device], Reply); OK ("context", Reply);
         Q.Create (Readback, Context, Device, (others => <>), Q.Legacy, Reply); OK ("readback queue", Reply);
         Q.Create (Gate_Queue, Context, Device, (others => <>), Q.Legacy, Reply); OK ("gate queue", Reply);
         Q.Create (Queue_1, Context, Device, Options, Q.Legacy, Reply); OK ("producer queue", Reply);
         Q.Create (Queue_2, Context, Device, Options, Q.Legacy, Reply); OK ("consumer queue", Reply);
         Put_Line ("  graph queue flags:" & Q.Properties (Queue_1).Value'Image & Q.Properties (Queue_2).Value'Image);
         P.Create_From_Source (Program, Context, Source, Reply); OK ("program", Reply);
         OK ("build", P.Build (Program, [Device]));
         K.Create (Producer, Program, "producer", Reply); OK ("producer", Reply);
         K.Create (Consumer, Program, "consumer", Reply); OK ("consumer", Reply);
         K.Create (Snapshot, Program, "snapshot", Reply); OK ("snapshot", Reply);
         B.Create (In_A, Context, Initial'Length, B.Read_Only, Reply); OK ("A buffer", Reply);
         B.Create (In_B, Context, Initial'Length, B.Read_Only, Reply); OK ("B buffer", Reply);
         B.Create (Intermediate, Context, Initial'Length, B.Read_Write, Reply); OK ("intermediate buffer", Reply);
         B.Create (Out_A, Context, Initial'Length, B.Read_Write, Reply); OK ("output A", Reply);
         B.Create (Out_B, Context, Initial'Length, B.Read_Write, Reply); OK ("output B", Reply);
         B.Create (Snapshot_Out, Context, Initial'Length, B.Read_Write, Reply); OK ("snapshot temporary", Reply);
         B.Write (Readback, In_A, 0, Host_A, Reply); OK ("initialize A", Reply);
         B.Write (Readback, In_B, 0, Host_B, Reply); OK ("initialize B", Reply);
         B.Write (Readback, Out_A, 0, Initial, Reply); OK ("initialize output A", Reply);
         B.Write (Readback, Out_B, 0, Initial, Reply); OK ("initialize output B", Reply);
         B.Write (Readback, Snapshot_Out, 0, Initial, Reply); OK ("initialize snapshot output", Reply);
         B.Write (Readback, Intermediate, 0, Initial, Reply); OK ("initialize intermediate", Reply);
         Graph_Arguments (Producer, Consumer, In_A, In_B, Intermediate);

         for Failure in Boolean loop
            declare
               User : Guard;
            begin
               User.ID := User_Gate (C.Borrow (Context), Code'Access);
               pragma Assert (Code = CL.Success and then User.ID /= CL.Null_Event, "native user event");
               A.Enqueue (Queue_1, Producer, [N], [E.Borrowing.View (User.ID)], Producer_Event, Launch, [Offset]);
               Accepted (Producer_Event, Launch); Pending (Producer_Event);
               Unblock (User, (if Failure then -1001 else CL.Complete));
               if Failure then
                  E.Wait (Producer_Event, Reply);
                  pragma Assert (Reply.Kind = R.Runtime_Failure and then
                     Reply.Status = (True, CL.Exec_Status_Error_For_Events_In_Wait_List), "exact failed dependency wait");
                  declare
                     Observed : constant E.Execution_Statuses.Result := E.Execution_Status (E.Borrow (Producer_Event));
                     User_State : constant E.Execution_Statuses.Result := E.Execution_Status (E.Borrowing.View (User.ID));
                  begin
                     pragma Assert (Observed.Kind = R.Success and then Observed.Value.State = E.Failed and then
                                    Observed.Value.Code < 0 and then User_State.Kind = R.Success and then
                                    User_State.Value.Code = -1001, "signed user and dependent command failure");
                     Put_Line ("  failed dependency: wait" & Reply.Status.Code'Image & ", user" &
                               User_State.Value.Code'Image & ", dependent" & Observed.Value.Code'Image);
                  end;
               else
                  Complete (Producer_Event);
                  Check_Output (Intermediate, 3);
               end if;
               E.Close (Producer_Event, Reply); OK ("close user-dependent command event", Reply);
            end;
         end loop;

         --  The earlier user-event test wrote the correct producer values.
         --  Erase them so a consumer that runs before this producer fails.
         B.Write (Readback, Intermediate, 0, Initial, Reply); OK ("reset intermediate before dependency graph", Reply);

         Gate.Native := True;
         Gate.ID := Native_Gate (Q.Borrow (Gate_Queue), Code'Access);
         pragma Assert (Code = CL.Success and then Gate.ID /= CL.Null_Event, "native pending command gate");
         Q.Flush (Gate_Queue, Reply); OK ("submit gate queue", Reply);
         A.Enqueue (Queue_1, Producer, [N], [E.Borrowing.View (Gate.ID)], Producer_Event, Launch, [Offset]);
         Accepted (Producer_Event, Launch); Pending (Producer_Event);
         Q.Flush (Queue_1, Reply); OK ("submit producer", Reply);
         A.Enqueue (Queue_2, Consumer, [N], [E.Borrow (Producer_Event)], Consumer_Event, Launch, [Offset]);
         Accepted (Consumer_Event, Launch); Pending (Consumer_Event);
         if not Out_Of_Order then
            Producer_Native := E.Borrowing.Borrow (E.Borrow (Producer_Event));
            pragma Assert (CL.Retain_Event (Producer_Native) = CL.Success, "independent profiling reference");
         end if;
         E.Close (Producer_Event, Reply); OK ("release producer owner before completion", Reply);

         Snapshot_Arguments (Snapshot, In_A, Out_B, 7, 2);
         A.Enqueue (Queue_1, Snapshot, [N], [E.Borrowing.View (Gate.ID)], Snapshot_A, Launch, [Offset], [2]);
         Accepted (Snapshot_A, Launch); Pending (Snapshot_A);
         pragma Assert (Launch.Local_Memory.Managed_Dynamic = (True, 2), "first local snapshot");
         B.Close (In_A, Reply); OK ("close input A while pending", Reply);
         Snapshot_Arguments (Snapshot, In_B, Snapshot_Out, 43, 4);
         A.Enqueue (Queue_2, Snapshot, [N], [E.Borrowing.View (Gate.ID)], Snapshot_B, Launch, [Offset], [4]);
         Accepted (Snapshot_B, Launch); Pending (Snapshot_B);
         pragma Assert (Launch.Local_Memory.Managed_Dynamic = (True, 4), "second local snapshot");
         K.Close (Producer, Reply); OK ("close producer kernel", Reply);
         K.Close (Snapshot, Reply); OK ("close snapshot kernel", Reply);
         if Out_Of_Order then
            C.Close (Context, Reply); OK ("close original context", Reply);
         else
            P.Close (Program, Reply); OK ("close original program", Reply);
         end if;
         Q.Close (Queue_1, Reply); OK ("close producer queue", Reply);
         Pending (Snapshot_A); Pending (Snapshot_B);
         --  Context, Consumer, Queue_2, In_B and Intermediate finalize while
         --  the native command gate still prevents every launch completing.
      end;
      Pending (Consumer_Event); Pending (Snapshot_A); Pending (Snapshot_B);
      Unblock (Gate);
      Complete (Consumer_Event);
      Complete (Snapshot_A); Complete (Snapshot_B);
      Check_Output (Out_A, 0); Check_Output (Out_B, 1); Check_Output (Snapshot_Out, 2);
      declare
         Consumer_Stamps : constant Stamps := Profile (E.Borrow (Consumer_Event));
      begin
         if Producer_Native /= CL.Null_Event then
            declare
               Producer_Stamps : constant Stamps := Profile (E.Borrowing.View (Producer_Native));
            begin
               pragma Assert (Producer_Stamps (E.Ended) <= Consumer_Stamps (E.Start), "same-device dependency profiling");
            end;
            pragma Assert (CL.Release_Event (Producer_Native) = CL.Success, "release retained profile reference");
            Producer_Native := CL.Null_Event;
         end if;
      end;
      Put_Line ("PASS: PoCL asynchronous computation; out-of-order=" & Out_Of_Order'Image);
   exception
      when others =>
         Unblock (Gate);
         if Producer_Native /= CL.Null_Event then
            declare
               Ignored : constant CL.Int := CL.Release_Event (Producer_Native);
               pragma Unreferenced (Ignored);
            begin null; end;
         end if;
         raise;
   end Exercise;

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
               Put_Line ("Async CPU: " & D.Devices.Name (Device).Value & "; " & D.Platforms.Version (Platform).Value &
                         "; driver " & D.Devices.Driver_Version (Device).Value);
               OK ("out-of-order capability", (OOO.Kind, OOO.Status));
               pragma Assert (Has_Native (D.Borrowing.Borrow (Device)) /= 0, "PoCL native gate capability required");
               Exercise (Platform, Device, False);
               if OOO.Value then Exercise (Platform, Device, True);
               else Put_Line ("Out-of-order not advertised"); end if;
               return;
            end;
         elsif CPUs.Kind /= R.No_Matching_Devices then
            OK ("CPU discovery", (CPUs.Kind, CPUs.Status));
         end if;
      end;
   end loop;
   raise Program_Error with "no OpenCL CPU device";
end Execution_Async_Live;