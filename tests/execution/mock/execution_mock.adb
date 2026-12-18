--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with Interfaces.C;
with OpenCL.Buffers;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Borrowing;
with OpenCL.Discovery.Platforms;
with OpenCL.Execution;
with OpenCL.Kernels;
with OpenCL.Programs;
with OpenCL.Raw;
with OpenCL.Results;

procedure Execution_Mock is
   package D renames OpenCL.Discovery;
   package Q renames OpenCL.Command_Queues;
   package C renames OpenCL.Contexts;
   package B renames OpenCL.Buffers;
   package P renames OpenCL.Programs;
   package K renames OpenCL.Kernels;
   package E renames OpenCL.Execution;
   package R renames OpenCL.Results;
   package CL renames OpenCL.Raw;
   use type CL.Int, CL.UInt, R.Outcome_Kind, R.Runtime_Status, E.Execution_State, E.Validation_Step,
            E.Byte_Observation, E.Capacity_Decision;

   function Device (I : CL.UInt) return CL.Device_ID
     with Import, Convention => C, External_Name => "fixture_device";
   procedure Start (I : CL.UInt; Trace : Interfaces.C.char_array; Scenario, Dim : CL.UInt;
                    Enqueue, Finish : CL.Int; Native, Capacity : CL.ULong)
     with Import, Convention => C, External_Name => "fixture_begin";
   procedure Element (I : CL.UInt; Global, Offset, Local : CL.Size_T)
     with Import, Convention => C, External_Name => "fixture_geometry";
   procedure Stop with Import, Convention => C, External_Name => "fixture_end";
   procedure Clean with Import, Convention => C, External_Name => "fixture_clean";
   procedure Arg_Code (Code : CL.Int) with Import, Convention => C, External_Name => "fixture_arg_code";
   procedure Fail_Release (Identity : CL.Mem) with Import, Convention => C, External_Name => "fixture_fail_release";

   Queues : array (CL.UInt range 0 .. 1) of Q.Command_Queue;
   Kernels : array (CL.UInt range 0 .. 1) of K.Kernel;
   Empty_Q : Q.Command_Queue;
   Empty_K : K.Kernel;
   Input, Candidate : B.Buffer;
   Status : R.Outcome;
   Arg : K.Assignment_Result;
   Platform : constant D.Platform := D.Platforms.Enumerate.Value (1);
   No_Vector : E.Work_Vector renames E.No_Geometry;
   Wide : constant E.Work_Size := E.Work_Size'Last;
   Unbounded : constant E.Limits := (Max_Global_Work_Items => Wide, others => <>);
   Prefix : constant String := "aqcdpbt";
   Implicit : constant String := Prefix & "mwrnl";
   Explicit : constant String := Prefix & "mwmsigkrnl";
   Tests : Natural := 0;

   procedure Okay (Reply : R.Outcome) is
   begin
      pragma Assert (Reply.Kind = R.Success, "fixture setup outcome");
   end Okay;

   function Invoke
     (Trace : String; Scenario : CL.UInt; G : E.Work_Vector; O, L : E.Work_Vector := No_Vector;
      Enqueue, Finish : CL.Int := CL.Success; Native : CL.ULong := 0; Capacity : CL.ULong := 4096;
      Budget : E.Limits := E.Default_Limits; I : CL.UInt := 0) return E.Execution_Result
   is
      C_Trace : constant Interfaces.C.char_array := Interfaces.C.To_C (Trace);
      function Value (V : E.Work_Vector; J : Natural) return CL.Size_T is
        (if J < V'Length then CL.Size_T (V (V'First + J)) else CL.Size_T'Last);
   begin
      Start (I, C_Trace, Scenario, CL.UInt (G'Length), Enqueue, Finish, Native, Capacity);
      for J in 0 .. 2 loop
         Element (CL.UInt (J), Value (G, J), Value (O, J), Value (L, J));
      end loop;
      return Reply : constant E.Execution_Result := E.Run (Queues (I), Kernels (I), G, O, L, Budget) do
         Stop;
      end return;
   end Invoke;

   procedure Rejected
     (Step : E.Validation_Step; Trace : String; Scenario : CL.UInt := 0;
      G : E.Work_Vector := [4]; O, L : E.Work_Vector := No_Vector;
      Reason : R.Outcome_Kind := R.Invalid_Argument; Code : R.Runtime_Status := (Present => False);
      Budget : E.Limits := E.Default_Limits)
   is
      Result : constant E.Execution_Result := Invoke (Trace, Scenario, G, O, L, Budget => Budget);
   begin
      pragma Assert (Result.State = E.Not_Enqueued and then Result.Rejected_At = Step and then
                       Result.Validation.Kind = Reason and then Result.Validation.Status = Code and then
                       not Result.Enqueue_Status.Present and then not Result.Finish_Status.Present,
                     "rejection step/status: " & Step'Image);
      Tests := Tests + 1;
   end Rejected;

   procedure Phases
     (Result : E.Execution_Result; State : E.Execution_State; Enqueue : CL.Int; Finish : R.Runtime_Status)
   is
   begin
      pragma Assert (Result.State = State, "exact completion classification: " & State'Image);
      pragma Assert (Result.Validation.Kind = R.Success and then not Result.Validation.Status.Present and then
                       Result.Rejected_At = E.No_Rejection, "successful preflight");
      pragma Assert (Result.Enqueue_Status = (True, Enqueue) and then Result.Finish_Status = Finish,
                     "exact independent phase statuses");
   end Phases;

   procedure Successful
     (Trace : String; G : E.Work_Vector; O, L : E.Work_Vector := No_Vector; Scenario : CL.UInt := 0;
      Native : CL.ULong := 0; Capacity : CL.ULong := 4096; Dynamic : D.Byte_Count := 48; I : CL.UInt := 0)
   is
      Result : constant E.Execution_Result := Invoke (Trace & "ef", Scenario, G, O, L,
                                                       Native => Native, Capacity => Capacity, I => I);
   begin
      Phases (Result, E.Completed, CL.Success, (True, CL.Success));
      pragma Assert (Result.Local_Memory.Managed_Dynamic = (True, Dynamic) and then
                       Result.Local_Memory.Native_Kernel = (True, D.Byte_Count (Native)) and then
                       Result.Local_Memory.Device_Capacity = (True, D.Byte_Count (Capacity)) and then
                       Result.Local_Memory.Decision = E.Within_Bound, "independent memory observations");
      Tests := Tests + 1;
   end Successful;

   procedure Capacity_Rejected (Native, Capacity : CL.ULong; Dynamic : D.Byte_Count) is
      Result : constant E.Execution_Result := Invoke (Implicit, 0, [4], Native => Native, Capacity => Capacity);
   begin
      pragma Assert (Result.State = E.Not_Enqueued and then Result.Rejected_At = E.Local_Memory_Capacity and then
                       Result.Validation.Kind = R.Resource_Limit and then not Result.Validation.Status.Present and then
                       not Result.Enqueue_Status.Present and then not Result.Finish_Status.Present and then
                       Result.Local_Memory.Managed_Dynamic = (True, Dynamic) and then
                       Result.Local_Memory.Native_Kernel = (True, D.Byte_Count (Native)) and then
                       Result.Local_Memory.Device_Capacity = (True, D.Byte_Count (Capacity)) and then
                       Result.Local_Memory.Decision = E.Exceeds_Bound, "conservative capacity rejection");
      Tests := Tests + 1;
   end Capacity_Rejected;
begin
   for I in Queues'Range loop
      declare
         Parent : C.Context;
         Program : P.Program;
         Dev : constant D.Device := D.Borrowing.View (Device (I));
      begin
         C.Create (Parent, Platform, [Dev], Status);
         Okay (Status);
         Q.Create (Queues (I), Parent, Dev, (others => <>), Q.Legacy, Status);
         Okay (Status);
         P.Create_From_Source (Program, Parent, "fixture", Status);
         Okay (Status);
         K.Create (Kernels (I), Program, (if I = 0 then "normal" else "zero"), Status);
         Okay (Status);
         if I = 0 then
            B.Create (Input, Parent, 64, B.Read_Only, Status);
            Okay (Status);
            B.Create (Candidate, Parent, 64, B.Read_Only, Status);
            Okay (Status);
            P.Close (Program, Status);
            Okay (Status);
            C.Close (Parent, Status);
            Okay (Status);
         end if;
      end;
   end loop;
   pragma Assert (E.Run (Empty_Q, Kernels (0), [4]).Rejected_At = E.Owners, "closed queue");
   pragma Assert (E.Run (Queues (0), Empty_K, [4]).Rejected_At = E.Owners, "closed kernel");
   Tests := Tests + 2;
   Rejected (E.Arguments, "a");
   K.Set_Argument (Kernels (0), 0, Input, Arg);
   Okay (Arg.Assignment);
   Okay (Arg.Cleanup);
   B.Close (Input, Status);
   Okay (Status);
   K.Set_Local_Argument (Kernels (0), 1, 16, Arg);
   Okay (Arg.Assignment);
   Rejected (E.Arguments, "a");
   K.Set_Local_Argument (Kernels (0), 2, 32, Arg);
   Okay (Arg.Assignment);
   Arg_Code (CL.Out_Of_Resources);
   K.Set_Local_Argument (Kernels (0), 2, 31, Arg);
   pragma Assert (Arg.Assignment.Kind = R.Runtime_Failure, "uncertain assignment setup");
   pragma Assert (K.Bound_Local_Memory_Bytes (Kernels (0)).Kind = R.Inconsistent_Response,
                  "uncertain local accounting");
   Rejected (E.Arguments, "a");
   K.Set_Local_Argument (Kernels (0), 2, 32, Arg);
   Okay (Arg.Assignment);
   Arg_Code (CL.Invalid_Arg_Size);
   Fail_Release (B.Borrow (Candidate));
   K.Set_Argument (Kernels (0), 0, Candidate, Arg);
   pragma Assert (Arg.Cleanup.Kind = R.Runtime_Failure, "pending cleanup setup");
   Rejected (E.Cleanup, "");
   K.Retry_Cleanup (Kernels (0), Status);
   Okay (Status);
   B.Close (Candidate, Status);
   Okay (Status);

   Rejected (E.Context_Compatibility, "aqc", 1);
   Rejected (E.Queue_Device, "aqcd", 2, Reason => R.Inconsistent_Response);
   Rejected (E.Device_Executable, Prefix (1 .. 6), 3);
   Rejected (E.Device_Executable, Prefix (1 .. 6), 4, Reason => R.Runtime_Failure, Code => (True, -123456780));
   Rejected (E.Device_Executable, Prefix, 5);
   Rejected (E.Device_Executable, Prefix (1 .. 6), 18);
   Rejected (E.Geometry, "", G => No_Vector);
   Rejected (E.Geometry, "", G => [1, 1, 1, 1]);
   Rejected (E.Geometry, "", G => [0]);
   Rejected (E.Geometry, "", O => [1, 2]);
   Rejected (E.Geometry, "", L => [1, 1]);
   Rejected (E.Geometry, "", L => [0]);
   Rejected (E.Geometry, "", O => [Wide], Reason => R.Resource_Limit);
   Rejected (E.Global_Product, "", G => [Wide, 2], Reason => R.Resource_Limit, Budget => Unbounded);
   Rejected (E.Global_Product, "", G => [16_777_217], Reason => R.Resource_Limit);
   Rejected (E.Local_Product, "", G => [4, 4], L => [Wide, 2], Reason => R.Resource_Limit);
   Rejected (E.Local_Divisibility, "", G => [5], L => [2]);
   Rejected (E.Device_Dimensions, Prefix & "m", 6, G => [4, 6]);
   Rejected (E.Device_Address_Width, Prefix & "mw", 7, O => [16#FFFF_FFFF#], Reason => R.Resource_Limit);
   Rejected (E.Device_Address_Width, Prefix & "mw", 17, Reason => R.Inconsistent_Response);
   Rejected (E.Device_Item_Limits, Prefix & "mwmsi", 8, L => [2]);
   Rejected (E.Device_Item_Limits, Prefix & "mwmsi", 16, L => [2], Reason => R.Inconsistent_Response);
   Rejected (E.Device_Group_Limit, Prefix & "mwmsig", 9, L => [2]);
   Rejected (E.Kernel_Group_Limit, Prefix & "mwmsigk", 10, L => [2]);
   Rejected (E.Required_Group, Prefix & "mwmsigkr", 11, L => [2]);
   Rejected (E.Required_Group, Prefix & "mwr", 12, Reason => R.Inconsistent_Response);
   Rejected (E.Required_Group, Prefix & "mwr", 13);
   Rejected (E.Native_Local_Memory, Prefix & "mwrn", 14, Reason => R.Runtime_Failure, Code => (True, -123456781));
   Rejected (E.Device_Local_Memory, Implicit, 19, Reason => R.Runtime_Failure, Code => (True, -123456785));
   Rejected (E.Device_Item_Limits, Prefix & "mwm", L => [2], Reason => R.Resource_Limit,
             Budget => (Information => (Max_Information_Bytes => 16, others => <>), others => <>));
   Capacity_Rejected (0, 47, 48);
   Capacity_Rejected (48, 80, 48);
   Capacity_Rejected (50, 49, 48);
   Capacity_Rejected (CL.ULong'Last, CL.ULong'Last, 48);
   Successful (Implicit, [Integer'First => 4], Native => 0, Capacity => 48);
   Successful (Implicit, [Integer'Last => 4]);
   Successful (Explicit, [-8 => 4, -7 => 6], [Integer'Last - 1 => 11, Integer'Last => 17], [88 => 2, 89 => 3],
               Native => 48, Capacity => 96);
   Successful (Explicit, [4, 6, 10], [13, 23, 37], [2, 3, 5]);
   Successful (Explicit, [4], L => [2], Scenario => 13);
   Successful (Implicit, [4], I => 1, Capacity => 0, Dynamic => 0);

   Phases (Invoke (Implicit & "e", 0, [4], Enqueue => -123456782), E.Enqueue_Failed, -123456782, (Present => False));
   Phases (Invoke (Implicit & "ef", 0, [4], Finish => -123456783), E.Completion_Unknown, CL.Success, (True, -123456783));
   declare
      Trace : constant Interfaces.C.char_array := Interfaces.C.To_C ("f");
   begin
      Start (0, Trace, 0, 0, 0, 0, 0, 0);
      Q.Finish (Queues (0), Status);
      Okay (Status);
      Stop;
   end;
   Tests := Tests + 3;

   declare
      task type Worker (I : CL.UInt) is
         entry Result (Report : out E.Execution_Result);
      end Worker;
      task body Worker is
         Reply : constant E.Execution_Result :=
           (if I = 0 then Invoke (Explicit & "ef", 30, [4, 6], [13, 23], [2, 3], Finish => -123456784, I => I)
            else Invoke (Explicit & "ef", 30, [8, 10, 12], [31, 41, 59], [2, 5, 3], I => I));
      begin
         accept Result (Report : out E.Execution_Result) do
            Report := Reply;
         end Result;
      end Worker;
      First : Worker (0);
      Second : Worker (1);
      A, B_Result : E.Execution_Result;
   begin
      First.Result (A);
      Second.Result (B_Result);
      Phases (A, E.Completion_Unknown, CL.Success, (True, -123456784));
      Phases (B_Result, E.Completed, CL.Success, (True, CL.Success));
      Tests := Tests + 2;
   end;
   for I in Queues'Range loop
      K.Close (Kernels (I), Status);
      Okay (Status);
      Q.Close (Queues (I), Status);
      Okay (Status);
   end loop;
   Clean;
   Ada.Text_IO.Put_Line ("PASS: execution mock:" & Tests'Image & " scripted scenarios, exact phases and native overlap");
end Execution_Mock;