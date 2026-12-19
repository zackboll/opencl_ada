--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Text_IO;
with Interfaces.C;
with OpenCL.Buffers;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Borrowing;
with OpenCL.Discovery.Platforms;
with OpenCL.Execution;
with OpenCL.Events.Borrowing;
with OpenCL.Events.Execution;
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
   package V renames OpenCL.Events;
   package A renames V.Execution;
   package R renames OpenCL.Results;
   package CL renames OpenCL.Raw;
   use type CL.Int, CL.UInt, R.Outcome_Kind, R.Runtime_Status, E.Execution_State, E.Validation_Step,
             E.Byte_Observation, E.Capacity_Decision, A.Submission_State, A.Preflight_Phase, V.Execution_State;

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
   procedure Configure (Count : CL.UInt; One, Two, Three : CL.Event; Mode : CL.UInt; Code : CL.Int)
     with Import, Convention => C, External_Name => "fixture_async";
   function Gate (Parent : CL.UInt) return CL.Event with Import, Convention => C, External_Name => "fixture_gate";
   procedure Signal (Item : CL.Event; Code : CL.Int) with Import, Convention => C, External_Name => "fixture_signal";
   procedure Seed (Item : CL.Mem; Value : CL.Int) with Import, Convention => C, External_Name => "fixture_value";
   function Read_Value (Item : CL.Mem) return CL.Int with Import, Convention => C, External_Name => "fixture_read";
   procedure Drain with Import, Convention => C, External_Name => "fixture_drain";

   Queues : array (CL.UInt range 0 .. 2) of Q.Command_Queue;
   Kernels : array (CL.UInt range 0 .. 2) of K.Kernel;
   Async : constant Boolean := Ada.Command_Line.Argument_Count = 1 and then Ada.Command_Line.Argument (1) = "--async";
   Snapshot_Context : C.Context;
   Snapshot_Program : P.Program;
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
      if Async then
         --  Replay all prior rejections through the public asynchronous entry
         --  point with the same exact native traces; normalize only for the
         --  existing detailed assertions below.
         declare
            Owner : V.Event;
            Reply : A.Submission_Result;
         begin
            A.Enqueue (Queues (I), Kernels (I), G, V.No_Dependencies, Owner, Reply, O, L, Budget);
            Stop;
            pragma Assert (Reply.Phase = A.Launch and then not V.Is_Open (Owner) and then
                             not Reply.Acquisition.Status.Present and then
                             Reply.State = (if Reply.Validation.Status.Present then A.Metadata_Failed
                                            else A.Validation_Rejected), "async launch rejection classification");
            return (Rejected_At => Reply.Rejected_At, Validation => Reply.Validation,
                    Local_Memory => Reply.Local_Memory, others => <>);
         end;
      end if;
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

   procedure Async_Cases is
      D1 : constant CL.Event := Gate (0);
      D2 : constant CL.Event := Gate (0);
      Bad : constant CL.Event := Gate (1);
      Other : constant CL.Event := Gate (1);
      Fail : constant CL.Event := Gate (0);
      function View (ID : CL.Event) return V.Identity renames V.Borrowing.View;
      One, Two, Three : V.Event;
      Reply : A.Submission_Result;
      Input_A, Input_B, Out_A, Out_B : B.Buffer;

      procedure Launch
        (Owner : in out V.Event; Result : out A.Submission_Result; Trace : String;
         After : V.Dependencies := V.No_Dependencies; Mode, I, Scenario : CL.UInt := 0; Code, Query : CL.Int := 0;
         G : E.Work_Vector := [4]; O, L : E.Work_Vector := No_Vector; Budget : V.Limits := V.Default_Limits)
      is
         C_Trace : constant Interfaces.C.char_array := Interfaces.C.To_C (Trace);
         function Value (X : E.Work_Vector; J : Natural) return CL.Size_T is
           (if J < X'Length then CL.Size_T (X (X'First + J)) else CL.Size_T'Last);
         function Dep (J : Natural) return CL.Event is
           (if J < After'Length then V.Borrowing.Borrow (After (After'First + J)) else CL.Null_Event);
      begin
         Start (I, C_Trace, Scenario, G'Length, Code, 0, 0, 4096);
         for J in 0 .. 2 loop
            Element (CL.UInt (J), Value (G, J), Value (O, J), Value (L, J));
         end loop;
         Configure (CL.UInt'Min (3, After'Length), Dep (0), Dep (1), Dep (2), Mode, Query);
         A.Enqueue (Queues (I), Kernels (I), G, After, Owner, Result, O, L, Dependency_Budget => Budget);
         Stop;
      end Launch;

      procedure Check (State : A.Submission_State; Phase : A.Preflight_Phase; Code : R.Runtime_Status) is
      begin
         pragma Assert (Reply.State = State and then Reply.Phase = Phase, "async submission " & State'Image);
         pragma Assert (Reply.Acquisition.Status = Code, "exact async enqueue status");
         Tests := Tests + 1;
      end Check;

      procedure Pending (Owner : V.Event) is
         Event_Status : constant V.Execution_Statuses.Result := V.Execution_Status (V.Borrow (Owner));
      begin
         pragma Assert (V.Is_Open (Owner) and then Event_Status.Kind = R.Success and then
                          Event_Status.Value.State = V.Queued, "accepted, not completed");
      end Pending;

      procedure Assign (Slot : K.Argument_Index; Buf : B.Buffer) is
      begin
         K.Set_Argument (Kernels (2), Slot, Buf, Arg);
         Okay (Arg.Assignment); Okay (Arg.Cleanup);
      end Assign;
      procedure Values (Scalar : CL.Int; Bytes : D.Byte_Count) is
      begin
         K.Set_Argument (Kernels (2), 1, Scalar, Arg); Okay (Arg.Assignment);
         K.Set_Local_Argument (Kernels (2), 2, Bytes, Arg); Okay (Arg.Assignment);
      end Values;
   begin
      Launch (One, Reply, Implicit & "e");
      Check (A.Accepted, A.Validated, (True, 0));
      Pending (One);
      Launch (One, Reply, "");
      Check (A.Validation_Rejected, A.Destination, (Present => False));
      V.Wait (One, Status); Okay (Status);
      V.Close (One, Status); Okay (Status);
      Launch (One, Reply, "", [View (CL.Null_Event)]);
      Check (A.Validation_Rejected, A.Dependency_List, (Present => False));
      Launch (One, Reply, "", [View (D1), View (D2)], Budget => (Max_Events => 1, others => <>));
      Check (A.Validation_Rejected, A.Dependency_List, (Present => False));
      Launch (One, Reply, Implicit & "v", [View (Bad)]);
      Check (A.Validation_Rejected, A.Dependency_Marshalling, (Present => False));
      Launch (One, Reply, Implicit & "v", [View (D1)], Query => -9821);
      Check (A.Metadata_Failed, A.Dependency_Marshalling, (Present => False));
      pragma Assert (Reply.Validation.Status = (True, -9821), "exact dependency query error");
      Launch (One, Reply, Implicit & "e", Code => -7661);
      Check (A.Enqueue_Failed, A.Validated, (True, -7661));
      Launch (One, Reply, Implicit & "e", Mode => 1);
      Check (A.Accepted_Without_Event, A.Validated, (True, 0));
      pragma Assert (not V.Is_Open (One), "no owner on malformed native success");
      Launch (One, Reply, Implicit & "e", Mode => 2, Code => -7662);
      Check (A.Failure_With_Event, A.Validated, (True, -7662));
      pragma Assert (not V.Is_Open (One), "no owner on malformed native failure");

      declare
         task type Worker (I : CL.UInt) is
            entry Inspect (Result : out A.Submission_Result);
         end Worker;
         task body Worker is
            Owner : V.Event;
            Report : A.Submission_Result;
         begin
            if I = 0 then
               Launch (Owner, Report, Explicit & "vvve", [-9 => View (D1), -8 => View (D2), -7 => View (D1)],
                       Scenario => 30, G => [-3 => 4, -2 => 6], O => [3, 7], L => [2, 3]);
               Pending (Owner);
            else
               Launch (Owner, Report, Explicit & "vve", [View (Other), View (Bad)],
                       Mode => 2, I => I, Scenario => 30, Code => -7663, G => [7, 12, 2], O => [5, 11, 17], L => [1, 3, 2]);
               pragma Assert (not V.Is_Open (Owner), "independent failed owner");
            end if;
            accept Inspect (Result : out A.Submission_Result) do Result := Report; end Inspect;
            --  Finalization releases only this caller's event, not its command.
         end Worker;
         First : Worker (0);
         Second : Worker (1);
      begin
         First.Inspect (Reply); Check (A.Accepted, A.Validated, (True, 0));
         Second.Inspect (Reply); Check (A.Failure_With_Event, A.Validated, (True, -7663));
      end;

      Launch (One, Reply, Implicit & "ve", [View (Fail)]);
      Check (A.Accepted, A.Validated, (True, 0));
      Launch (Two, Reply, Implicit & "e");
      Check (A.Accepted, A.Validated, (True, 0));
      Signal (Fail, -9001);
      V.Wait (One, Status);
      pragma Assert (Status.Status = (True, CL.Exec_Status_Error_For_Events_In_Wait_List) and then
                     V.Execution_Status (V.Borrow (One)).Value.Code = -56781, "distinct wait and execution errors");
      Pending (Two);
      V.Wait (Two, Status); Okay (Status);
      V.Close (One, Status); Okay (Status);
      V.Close (Two, Status); Okay (Status);

      declare
         Dev : constant D.Device := D.Borrowing.View (Device (0));
      begin
         C.Create (Snapshot_Context, Platform, [Dev], Status); Okay (Status);
         Q.Create (Queues (2), Snapshot_Context, Dev, (others => <>), Q.Legacy, Status); Okay (Status);
         P.Create_From_Source (Snapshot_Program, Snapshot_Context, "snapshot", Status); Okay (Status);
         K.Create (Kernels (2), Snapshot_Program, "snapshot", Status); Okay (Status);
      end;
      B.Create (Input_A, Snapshot_Context, 64, B.Read_Only, Status); Okay (Status);
      B.Create (Input_B, Snapshot_Context, 64, B.Read_Only, Status); Okay (Status);
      B.Create (Out_A, Snapshot_Context, 64, B.Read_Write, Status); Okay (Status);
      B.Create (Out_B, Snapshot_Context, 64, B.Read_Write, Status); Okay (Status);
      Seed (B.Borrow (Input_A), 17);
      Seed (B.Borrow (Input_B), 19);
      declare
         Hold : constant CL.Event := Gate (2);
      begin
         Assign (0, Out_A); Assign (3, Input_A); Assign (4, Input_A); Values (11, 16);
         Launch (One, Reply, Implicit & "ve", [View (Hold)], I => 2);
         Check (A.Accepted, A.Validated, (True, 0)); Pending (One);
         B.Close (Input_A, Status); Okay (Status);
         Arg_Code (CL.Invalid_Arg_Size);
         K.Set_Argument (Kernels (2), 3, Input_B, Arg);
         pragma Assert (Arg.Assignment.Status = (True, CL.Invalid_Arg_Size), "failed replacement while pending");
         Okay (Arg.Cleanup);
         Assign (0, Out_B); Assign (3, Input_B); Assign (4, Input_B); Values (29, 32);
         Launch (Two, Reply, Implicit & "ve", [View (Hold)], I => 2);
         Check (A.Accepted, A.Validated, (True, 0)); Pending (Two);
         Launch (Three, Reply, Implicit & "vve", [V.Borrow (One), V.Borrow (Two)], I => 2);
         Check (A.Accepted, A.Validated, (True, 0));
         V.Close (One, Status); Okay (Status);
         V.Close (Two, Status); Okay (Status);
         B.Close (Input_B, Status); Okay (Status);
         K.Close (Kernels (2), Status); Okay (Status);
         P.Close (Snapshot_Program, Status); Okay (Status);
         C.Close (Snapshot_Context, Status); Okay (Status);
         Q.Close (Queues (2), Status); Okay (Status);
         Pending (Three);
         Signal (Hold, CL.Complete);
         pragma Assert (CL.Release_Event (Hold) = CL.Success, "release signal owner before completion");
         V.Wait (Three, Status); Okay (Status);
         pragma Assert (Read_Value (B.Borrow (Out_A)) = 11 + 4 * 17 + 16 and then
                        Read_Value (B.Borrow (Out_B)) = 29 + 4 * 19 + 32, "independent argument snapshot calculations");
         V.Close (Three, Status); Okay (Status);
      end;
      Signal (D1, CL.Complete);
      Signal (D2, CL.Complete);
      declare
         All_Gates : constant array (1 .. 5) of CL.Event := [D1, D2, Bad, Other, Fail];
      begin
         for Event of All_Gates loop
            pragma Assert (CL.Release_Event (Event) = CL.Success, "release fixture dependency owner");
         end loop;
      end;
   end Async_Cases;
begin
   for I in CL.UInt range 0 .. 1 loop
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
   if Async then
      declare
         Event : V.Event;
         Report : A.Submission_Result;
      begin
         A.Enqueue (Empty_Q, Kernels (0), [4], V.No_Dependencies, Event, Report);
         pragma Assert (Report.Rejected_At = E.Owners, "async closed queue");
         A.Enqueue (Queues (0), Empty_K, [4], V.No_Dependencies, Event, Report);
         pragma Assert (Report.Rejected_At = E.Owners, "async closed kernel");
      end;
   else
      pragma Assert (E.Run (Empty_Q, Kernels (0), [4]).Rejected_At = E.Owners, "closed queue");
      pragma Assert (E.Run (Queues (0), Empty_K, [4]).Rejected_At = E.Owners, "closed kernel");
   end if;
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
   if Async then
      Rejected (E.Queue_Context, "aq", 21, Reason => R.Runtime_Failure, Code => (True, -123456721));
      Rejected (E.Kernel_Context, "aqc", 22, Reason => R.Runtime_Failure, Code => (True, -123456722));
      Rejected (E.Queue_Device, "aqcd", 23, Reason => R.Runtime_Failure, Code => (True, -123456723));
      Rejected (E.Kernel_Program, "aqcdp", 24, Reason => R.Runtime_Failure, Code => (True, -123456724));
      Rejected (E.Device_Executable, Prefix, 25, Reason => R.Runtime_Failure, Code => (True, -123456725));
      Async_Cases;
      for I in Queues'Range loop
         K.Close (Kernels (I), Status); Okay (Status);
         Q.Close (Queues (I), Status); Okay (Status);
      end loop;
      Drain;
      Ada.Text_IO.Put_Line ("PASS: asynchronous execution mock:" & Tests'Image & " scripted scenarios");
      return;
   end if;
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