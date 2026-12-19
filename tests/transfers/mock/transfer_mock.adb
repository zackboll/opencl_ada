--  SPDX-License-Identifier: Apache-2.0

with Ada.Exceptions;
with Ada.Text_IO;
with Interfaces.C;
with OpenCL.Buffers;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Events.Borrowing;
with OpenCL.Events.Transfers;
with OpenCL.Raw;
with OpenCL.Results;
with System;
with Transfer_Hooks;
pragma Unreferenced (Transfer_Hooks);

procedure Transfer_Mock is
   package B renames OpenCL.Buffers;
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package E renames OpenCL.Events;
   package T renames E.Transfers;
   package Q renames OpenCL.Command_Queues;
   package R renames OpenCL.Results;
   package CL renames OpenCL.Raw;
   use type CL.Command_Type, CL.Event, CL.Int, CL.UInt, CL.ULong, CL.Size_T, B.Byte, B.Byte_Array, D.Byte_Count,
            Interfaces.C.int, R.Outcome_Kind, R.Runtime_Status,
            T.Preflight_Phase, T.Submission_State, T.Transfer_State, T.Direction, E.Execution_State;

   --  Fixture controls (tests/transfers/mock/transfer_fixture.c).
   procedure Mark (Minimum : CL.Size_T) with Import, Convention => C, External_Name => "fixture_mark";
   procedure Fail_Alloc (Minimum : CL.Size_T) with Import, Convention => C, External_Name => "fixture_fail_alloc";
   function Heap (I : CL.UInt) return CL.UInt with Import, Convention => C, External_Name => "fixture_heap";
   function User (Parent : CL.Context) return CL.Event with Import, Convention => C, External_Name => "fixture_user";
   procedure Signal (Item : CL.Event; Code : CL.Int) with Import, Convention => C, External_Name => "fixture_signal";
   procedure Hold (Item : CL.Event; Held : CL.UInt) with Import, Convention => C, External_Name => "fixture_hold";
   function Run (Item : CL.Event) return Interfaces.C.int with Import, Convention => C, External_Name => "fixture_run";
   function In_Flight (Item : CL.Event) return CL.UInt
     with Import, Convention => C, External_Name => "fixture_in_flight";
   function Calls (I : CL.UInt) return CL.UInt with Import, Convention => C, External_Name => "fixture_calls";
   function Queue_Refs (Item : CL.Command_Queue) return CL.UInt
     with Import, Convention => C, External_Name => "fixture_queue_refs";
   function Event_Refs (Item : CL.Event) return CL.UInt
     with Import, Convention => C, External_Name => "fixture_event_refs";
   function Mem_Commands (Item : CL.Mem) return CL.UInt
     with Import, Convention => C, External_Name => "fixture_mem_commands";
   function Context_Live (Item : CL.Context) return CL.UInt
     with Import, Convention => C, External_Name => "fixture_context_live";
   procedure Seed (Item : CL.Mem; Base : B.Byte) with Import, Convention => C, External_Name => "fixture_seed";
   function Device_Byte (Item : CL.Mem; Index : CL.Size_T) return B.Byte
     with Import, Convention => C, External_Name => "fixture_byte";
   procedure Waits (Permits : CL.UInt; Code : CL.Int := 0)
     with Import, Convention => C, External_Name => "fixture_waits";
   procedure Finishes (Permits : CL.UInt; Code : CL.Int := 0)
     with Import, Convention => C, External_Name => "fixture_finishes";
   procedure Queries (Status, Memory : CL.Int) with Import, Convention => C, External_Name => "fixture_queries";
   procedure Release_Failures (Event_Count, Queue_Count : CL.UInt)
     with Import, Convention => C, External_Name => "fixture_release_failures";
   procedure Expect (Direction, Mode, Race : CL.UInt; Queue : CL.Command_Queue; Memory : CL.Mem;
                     Offset, Size : CL.Size_T; Count : CL.UInt; First, Second : CL.Event)
     with Import, Convention => C, External_Name => "fixture_expect";
   procedure Idle with Import, Convention => C, External_Name => "fixture_idle";
   procedure Caller (Base : System.Address; Size : CL.Size_T)
     with Import, Convention => C, External_Name => "fixture_caller";
   procedure Complete_When_Blocked (Enable : CL.UInt)
     with Import, Convention => C, External_Name => "fixture_complete_when_blocked";
   function Blocked return CL.UInt with Import, Convention => C, External_Name => "fixture_blocked";
   function Last return CL.Event with Import, Convention => C, External_Name => "fixture_last";
   function Overlap return CL.UInt with Import, Convention => C, External_Name => "fixture_overlap";
   procedure Raise_In_Finish with Import, Convention => C, External_Name => "fixture_raise_in_finish";
   procedure Drained (Staging, Queue_References : CL.UInt)
     with Import, Convention => C, External_Name => "fixture_drained";

   procedure Unwinding with Import, Convention => C, External_Name => "fixture_unwinding";
   --  Report a failed assertion before local owners finalize, then let the
   --  fixture fail waits so finalization takes its fail-closed path.
   procedure Failed (Error : Ada.Exceptions.Exception_Occurrence) is
   begin
      Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, "ASSERTION: " & Ada.Exceptions.Exception_Message (Error));
      Unwinding;
   end Failed;

   --  Fixture counter and heap indices.
   Write_Op : constant CL.UInt := 0;
   Read_Op : constant CL.UInt := 1;
   Retain_Q : constant CL.UInt := 2;
   Release_Q : constant CL.UInt := 3;
   Wait_Op : constant CL.UInt := 4;
   Finish_Op : constant CL.UInt := 5;
   Flush_Op : constant CL.UInt := 6;
   Release_E : constant CL.UInt := 8;
   Registered : constant CL.UInt := 2;
   Freed : constant CL.UInt := 3;
   Held : constant CL.UInt := 4;
   Live : constant CL.UInt := 5;
   Unsynchronized : constant CL.UInt := 6;
   Event_Info : constant CL.UInt := 7;

   type Counters is array (CL.UInt range 0 .. 12) of CL.UInt;
   function Snapshot return Counters is ([for I in Counters'Range => Calls (I)]);
   function Diff (Before : Counters; I : CL.UInt) return CL.UInt is (Calls (I) - Before (I));

   Success_Status : constant R.Runtime_Status := (True, CL.Success);
   Processed : Natural := 0;

   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
   Platform : constant D.Platform := Platforms.Value (1);
   Devices : constant D.Devices.Lists.Result := D.Devices.Enumerate (Platform, D.Devices.CPU);
   Device : constant D.Device := Devices.Value (1);

   function Ev (Owner : T.Transfer) return CL.Event is (E.Borrowing.Borrow (T.Borrow (Owner)));
   function View (Item : CL.Event) return E.Identity renames E.Borrowing.View;

   procedure Check (Result : R.Outcome; Kind : R.Outcome_Kind; Label : String;
                    Status : R.Runtime_Status := (Present => False)) is
   begin
      pragma Assert (Result.Kind = Kind, Label & ": classification " & Result.Kind'Image);
      pragma Assert (Result.Status = Status, Label & ": native status");
   end Check;

   procedure Scenario (Label : String) is
   begin
      Idle;
      Processed := Processed + 1;
      Ada.Text_IO.Put_Line ("PASS: transfer fixture: " & Label);
   end Scenario;

   procedure New_Context (Owner : in out C.Context) is
      Result : R.Outcome;
   begin
      C.Create (Owner, Platform, [Device], Result);
      Check (Result, R.Success, "context setup");
   end New_Context;

   procedure New_Queue (Owner : in out Q.Command_Queue; Parent : C.Context; Profile : Boolean := True) is
      Result : R.Outcome;
   begin
      Q.Create (Owner, Parent, Device, (Profiling => Profile, others => <>), Q.Legacy, Result);
      Check (Result, R.Success, "queue setup");
   end New_Queue;

   procedure New_Buffer (Owner : in out B.Buffer; Parent : C.Context; Bytes : D.Byte_Count := 64) is
      Result : R.Outcome;
   begin
      B.Create (Owner, Parent, Bytes, B.Read_Write, Result);
      Check (Result, R.Success, "buffer setup");
   end New_Buffer;

   procedure Close (Owner : in out T.Transfer; Label : String) is
      Clean : T.Cleanup_Result;
   begin
      T.Close (Owner, Clean);
      Check (Clean.Result, R.Success, Label & ": close");
      pragma Assert (Clean.Remaining = T.Empty and then not T.Is_Open (Owner), Label & ": closed owner");
   end Close;

   procedure Accepted (Sub : T.Submission_Result; Owner : T.Transfer; Label : String) is
   begin
      pragma Assert (Sub.State = T.Accepted and then Sub.Phase = T.Dispatched, Label & ": accepted submission");
      Check (Sub.Validation, R.Success, Label & ": validation");
      Check (Sub.Retain, R.Success, Label & ": retain", Success_Status);
      Check (Sub.Acquisition, R.Success, Label & ": acquisition", Success_Status);
      pragma Assert (not Sub.Rollback.Status.Present, Label & ": no rollback");
      pragma Assert (T.State (Owner) = T.Pending and then Ev (Owner) /= CL.Null_Event, Label & ": pending owner");
      pragma Assert (T.Status (Owner).Staging_Held, Label & ": staging held while accepted");
      pragma Assert (T.Status (Owner).Queue_Retained, Label & ": recovery queue reference retained");
   end Accepted;

   --  A rejected request makes no retain, transfer or staging registration.
   procedure Rejected (Sub : T.Submission_Result; Before : Counters; Staged : CL.UInt;
                       State : T.Submission_State; Phase : T.Preflight_Phase; Kind : R.Outcome_Kind;
                       Label : String; Status : R.Runtime_Status := (Present => False)) is
   begin
      pragma Assert (Sub.State = State, Label & ": submission state " & Sub.State'Image);
      pragma Assert (Sub.Phase = Phase, Label & ": phase " & Sub.Phase'Image);
      Check (Sub.Validation, Kind, Label & ": validation", Status);
      pragma Assert (Diff (Before, Write_Op) = 0 and then Diff (Before, Read_Op) = 0, Label & ": no transfer");
      pragma Assert (Diff (Before, Retain_Q) = 0 and then Heap (Registered) = Staged, Label & ": no native staging");
      pragma Assert (Heap (Live) = 0, Label & ": no staging retained");
   end Rejected;

   --  A. Deferred write snapshot from a temporary Ada array.
   procedure Write_Snapshot is
      Parent : C.Context;
      Queue : Q.Command_Queue;
      Target : B.Buffer;
      Owner : T.Transfer;
      Sub : T.Submission_Result;
      Done : T.Completion_Result;
      Gate : CL.Event;
      Before : Counters;
   begin
      New_Context (Parent); New_Queue (Queue, Parent); New_Buffer (Target, Parent);
      Seed (B.Borrow (Target), 16#40#);
      Gate := User (C.Borrow (Parent));
      pragma Assert (not T.Is_Open (Owner) and then T.State (Owner) = T.Empty and then Ev (Owner) = CL.Null_Event,
                     "initial owner is empty");
      declare
         Temporary : B.Byte_Array (-7 .. 4) := [for I in -7 .. 4 => B.Byte (16#A0# + I + 7)];
      begin
         Caller (Temporary (Temporary'First)'Address, Temporary'Length);
         Expect (0, 0, 0, Q.Borrow (Queue), B.Borrow (Target), 5, 12, 1, Gate, CL.Null_Event);
         Before := Snapshot;
         T.Enqueue_Write (Queue, Target, 5, Temporary, [View (Gate)], Owner, Sub);
         Accepted (Sub, Owner, "write snapshot");
         pragma Assert (Diff (Before, Write_Op) = 1 and then Diff (Before, Wait_Op) = 0 and then
                        Diff (Before, Finish_Op) = 0 and then Diff (Before, Flush_Op) = 0, "single nonblocking dispatch");
         pragma Assert (In_Flight (Ev (Owner)) = 1 and then Heap (Held) = 1, "native access still pending");
         pragma Assert (Device_Byte (B.Borrow (Target), 5) = 16#40# + 15, "no host read during enqueue");
         Temporary := [others => 16#FF#];  --  Modify, then let it leave scope.
      end;
      Caller (System.Null_Address, 0);
      Signal (Gate, CL.Complete);
      Waits (1);
      T.Wait (Owner, Done);
      pragma Assert (Done.State = T.Completed and then Done.Detail.Waited, "write completed");
      Check (Done.Detail.Wait, R.Success, "native wait", Success_Status);
      Check (Done.Result, R.Success, "completion result");
      for I in CL.Size_T range 0 .. 11 loop
         pragma Assert (Device_Byte (B.Borrow (Target), 5 + I) = B.Byte (16#A0# + I), "submitted snapshot byte");
      end loop;
      pragma Assert (Device_Byte (B.Borrow (Target), 4) = 16#40# + 12 and then
                     Device_Byte (B.Borrow (Target), 17) = 16#40# + 51, "bytes outside the range unchanged");
      declare
         Wrong : B.Byte_Array (1 .. 12) := [others => 7];
         Reply : R.Outcome;
      begin
         T.Copy_Result (Owner, Wrong, Reply);
         Check (Reply, R.Invalid_Argument, "no read result from a write");
         pragma Assert (Wrong = [1 .. 12 => 7], "destination unchanged");
      end;
      Before := Snapshot;
      Close (Owner, "write snapshot");
      pragma Assert (Diff (Before, Release_E) = 1 and then Diff (Before, Release_Q) = 1,
                     "Close releases the owned event and the retained recovery queue once each");
      pragma Assert (Heap (Live) = 0 and then Heap (Freed) = Heap (Registered), "staging reclaimed exactly once");
      Scenario ("deferred write uses the submitted snapshot after the caller array changed and left scope");
   exception
      when Error : others =>
         Failed (Error);
         raise;
   end Write_Snapshot;

   --  B. Read results are isolated until successful completion.
   procedure Read_Isolation is
      Parent : C.Context;
      Queue : Q.Command_Queue;
      Source : B.Buffer;
      Owner : T.Transfer;
      Sub : T.Submission_Result;
      Done : T.Completion_Result;
      Gate : CL.Event;
      Reply : R.Outcome;
      Sentinel : constant B.Byte_Array (100 .. 109) := [others => 16#5A#];
      Destination : B.Byte_Array (100 .. 109) := Sentinel;
      Short : B.Byte_Array (0 .. 8) := [others => 16#33#];
   begin
      New_Context (Parent); New_Queue (Queue, Parent); New_Buffer (Source, Parent);
      Seed (B.Borrow (Source), 16#10#);
      Gate := User (C.Borrow (Parent));
      Expect (1, 0, 0, Q.Borrow (Queue), B.Borrow (Source), 3, 10, 1, Gate, CL.Null_Event);
      T.Enqueue_Read (Queue, Source, 3, 10, [View (Gate)], Owner, Sub);
      Accepted (Sub, Owner, "read");
      pragma Assert (T.Status (Owner).Kind = T.From_Device and then T.Status (Owner).Bytes = 10, "read metadata");
      T.Copy_Result (Owner, Destination, Reply);
      Check (Reply, R.Invalid_Argument, "premature Copy_Result");
      pragma Assert (Destination = Sentinel, "pending read leaves destination unchanged");
      T.Poll (Owner, Done);
      pragma Assert (Done.State = T.Pending and then Done.Detail.Observed and then
                     Done.Detail.Execution.Code = CL.Queued and then not Done.Detail.Waited, "poll is not a wait");
      Check (Done.Result, R.Success, "successful poll");
      Signal (Gate, CL.Complete);
      pragma Assert (Run (Ev (Owner)) = 1, "deferred native host write");
      T.Copy_Result (Owner, Destination, Reply);
      Check (Reply, R.Invalid_Argument, "completion not yet established by the owner");
      pragma Assert (Destination = Sentinel, "unchanged before observation");
      T.Poll (Owner, Done);
      T.Copy_Result (Owner, Destination, Reply);
      Check (Reply, R.Invalid_Argument, "poll alone cannot publish bytes");
      pragma Assert (Destination = Sentinel and then Done.State = T.Needs_Sync and then
                     Done.Detail.Execution.Code = CL.Complete and then not Done.Detail.Waited,
                     "CL_COMPLETE is not a host synchronization point");
      Check (Done.Detail.Query, R.Success, "successful native query", Success_Status);
      declare
         Clean : T.Cleanup_Result;
      begin
         T.Close (Owner, Clean);
         pragma Assert (Clean.Remaining = T.Needs_Sync and then Heap (Live) = 1, "poll cannot recycle storage");
      end;
      Waits (1);
      T.Wait (Owner, Done);
      pragma Assert (Done.State = T.Completed, "explicit host synchronization");
      Scenario ("successful status poll does not publish or recycle unsynchronized staging");
      T.Copy_Result (Owner, Short, Reply);
      Check (Reply, R.Invalid_Argument, "short destination");
      pragma Assert (Short = [0 .. 8 => 16#33#], "short destination unchanged");
      for Attempt in 1 .. 2 loop
         T.Copy_Result (Owner, Destination, Reply);
         Check (Reply, R.Success, "Copy_Result");
         for I in Destination'Range loop
            pragma Assert (Destination (I) = B.Byte (16#10# + 3 * (I - 100 + 3)), "exact read byte");
         end loop;
         Destination := Sentinel;
      end loop;
      Close (Owner, "read");
      T.Copy_Result (Owner, Destination, Reply);
      Check (Reply, R.Invalid_Argument, "Copy_Result after Close");
      pragma Assert (Destination = Sentinel, "closed owner leaves destination unchanged");
      Scenario ("read data hidden while pending, exact repeatable Copy_Result after completion");
   exception
      when Error : others =>
         Failed (Error);
         raise;
   end Read_Isolation;

   --  C. Local validation never allocates staging, retains, or dispatches.
   procedure Validation is
      Parent, Other : C.Context;
      Queue, Foreign_Queue, Closed_Queue : Q.Command_Queue;
      Target, Foreign, Closed_Buffer : B.Buffer;
      Owner, Busy : T.Transfer;
      Sub : T.Submission_Result;
      Before : Counters;
      Staged : CL.UInt;
      Data : constant B.Byte_Array (Integer'Last - 7 .. Integer'Last) := [others => 1];
      Foreign_Event, Gate : CL.Event;
      Huge : constant D.Byte_Count := D.Byte_Count'Last;
      Tight : constant T.Limits := (Max_Staging_Bytes => 7, others => <>);
      Few : constant T.Limits := (Dependencies => (Max_Events => 1, others => <>), others => <>);

      procedure Expect_Rejection (Label : String; State : T.Submission_State; Phase : T.Preflight_Phase;
                                  Kind : R.Outcome_Kind; Status : R.Runtime_Status := (Present => False)) is
      begin
         Rejected (Sub, Before, Staged, State, Phase, Kind, Label, Status);
         pragma Assert (not T.Is_Open (Owner), Label & ": destination stays empty");
         Scenario ("rejects " & Label);
      end Expect_Rejection;
      procedure Prepare is
      begin
         Before := Snapshot;
         Staged := Heap (Registered);
      end Prepare;
   begin
      New_Context (Parent); New_Context (Other);
      New_Queue (Queue, Parent); New_Queue (Foreign_Queue, Other);
      New_Buffer (Target, Parent, 32); New_Buffer (Foreign, Other, 32);
      Foreign_Event := User (C.Borrow (Other));
      Gate := User (C.Borrow (Parent));

      Prepare; T.Enqueue_Write (Closed_Queue, Target, 0, Data, E.No_Dependencies, Owner, Sub);
      Expect_Rejection ("closed queue", T.Validation_Rejected, T.Transfer_Range, R.Invalid_Argument);
      Prepare; T.Enqueue_Read (Queue, Closed_Buffer, 0, 8, E.No_Dependencies, Owner, Sub);
      Expect_Rejection ("closed buffer", T.Validation_Rejected, T.Transfer_Range, R.Invalid_Argument);
      Prepare; T.Enqueue_Read (Queue, Target, 0, 0, E.No_Dependencies, Owner, Sub);
      Expect_Rejection ("zero-length read", T.Validation_Rejected, T.Transfer_Range, R.Invalid_Argument);
      Prepare; T.Enqueue_Write (Queue, Target, 0, Data (Data'First .. Data'First - 1), E.No_Dependencies, Owner, Sub);
      Expect_Rejection ("zero-length write", T.Validation_Rejected, T.Transfer_Range, R.Invalid_Argument);
      Prepare; T.Enqueue_Write (Queue, Target, 25, Data, E.No_Dependencies, Owner, Sub);
      Expect_Rejection ("range past buffer end", T.Validation_Rejected, T.Transfer_Range, R.Invalid_Argument);
      Prepare; T.Enqueue_Read (Queue, Target, 33, 1, E.No_Dependencies, Owner, Sub);
      Expect_Rejection ("offset past buffer end", T.Validation_Rejected, T.Transfer_Range, R.Invalid_Argument);
      Prepare; T.Enqueue_Read (Queue, Target, D.Byte_Count (CL.Size_T'Last) - 3, 8, E.No_Dependencies, Owner, Sub);
      Expect_Rejection ("offset-plus-length overflow", T.Validation_Rejected, T.Transfer_Range, R.Invalid_Argument);
      Prepare; T.Enqueue_Read (Queue, Target, 0, Huge, E.No_Dependencies, Owner, Sub);
      Expect_Rejection ("byte count above transfer cap", T.Validation_Rejected, T.Transfer_Range, R.Resource_Limit);
      Prepare; T.Enqueue_Read (Queue, Target, 0, 8, E.No_Dependencies, Owner, Sub, Tight);
      Expect_Rejection ("byte count above staging budget", T.Validation_Rejected, T.Staging_Budget,
                        R.Resource_Limit);
      Prepare;
      T.Enqueue_Read (Queue, Target, 0, D.Byte_Count (Natural'Last) + 1, E.No_Dependencies, Owner, Sub,
                      (Max_Transfer_Bytes | Max_Staging_Bytes => CL.Size_T'Last, others => <>));
      Expect_Rejection ("unrepresentable staging bound", T.Validation_Rejected, T.Staging_Budget,
                        R.Resource_Limit);
      pragma Assert (Before = Snapshot, "no metadata or native work before checking host bounds");
      Prepare; T.Enqueue_Write (Queue, Foreign, 0, Data, E.No_Dependencies, Owner, Sub);
      Expect_Rejection ("queue/buffer context mismatch", T.Validation_Rejected, T.Transfer_Range,
                        R.Invalid_Argument);
      Prepare; T.Enqueue_Write (Queue, Target, 0, Data, [View (CL.Null_Event)], Owner, Sub);
      Expect_Rejection ("null dependency", T.Validation_Rejected, T.Dependency_List, R.Invalid_Argument);
      Prepare; T.Enqueue_Write (Queue, Target, 0, Data, [View (Gate), View (Gate)], Owner, Sub, Few);
      Expect_Rejection ("dependency count bound", T.Validation_Rejected, T.Dependency_List, R.Resource_Limit);
      Prepare; T.Enqueue_Write (Queue, Target, 0, Data, [View (Gate), View (Foreign_Event)], Owner, Sub);
      Expect_Rejection ("cross-context dependency", T.Validation_Rejected, T.Dependency_Marshalling,
                        R.Invalid_Argument);
      Queries (0, -3170);
      Prepare; T.Enqueue_Read (Queue, Target, 0, 8, E.No_Dependencies, Owner, Sub);
      Queries (0, 0);
      Expect_Rejection ("buffer metadata query failure", T.Metadata_Failed, T.Transfer_Range,
                        R.Runtime_Failure, (True, -3170));

      Fail_Alloc (24);
      Prepare; T.Enqueue_Read (Queue, Target, 0, 24, E.No_Dependencies, Owner, Sub);
      Expect_Rejection ("staging allocation failure", T.Validation_Rejected, T.Staging, R.Resource_Limit);

      --  An open destination is rejected before any native work.
      Expect (1, 0, 0, Q.Borrow (Queue), B.Borrow (Target), 0, 4, 1, Gate, CL.Null_Event);
      T.Enqueue_Read (Queue, Target, 0, 4, [View (Gate)], Busy, Sub);
      Accepted (Sub, Busy, "busy setup");
      Before := Snapshot;
      Staged := Heap (Registered);
      T.Enqueue_Write (Queue, Target, 0, Data, E.No_Dependencies, Busy, Sub);
      pragma Assert (Sub.State = T.Validation_Rejected and then Sub.Phase = T.Destination and then
                     Diff (Before, Write_Op) = 0 and then Diff (Before, Retain_Q) = 0 and then
                     Heap (Registered) = Staged and then T.State (Busy) = T.Pending, "open destination rejected");
      Scenario ("rejects an open destination without touching its pending work");
      Signal (Gate, CL.Complete);
      Waits (1);
      declare
         Done : T.Completion_Result;
      begin
         T.Wait (Busy, Done);
         pragma Assert (Done.State = T.Completed, "busy completion");
      end;
      Close (Busy, "busy");
   exception
      when Error : others =>
         Failed (Error);
         raise;
   end Validation;

   --  D1. Native retain and enqueue failures, and rollback debt.
   procedure Submission_Failures is
      Parent : C.Context;
      Queue : Q.Command_Queue;
      Memory : B.Buffer;
      Owner : T.Transfer;
      Sub : T.Submission_Result;
      Before : Counters;
      Staged : CL.UInt;
      Data : constant B.Byte_Array (1 .. 6) := [9, 8, 7, 6, 5, 4];
      Destination : B.Byte_Array (1 .. 6) := [others => 0];
      Reply : R.Outcome;
      Refs : CL.UInt;
   begin
      New_Context (Parent); New_Queue (Queue, Parent); New_Buffer (Memory, Parent);
      Refs := Queue_Refs (Q.Borrow (Queue));

      Expect (0, 4, 0, Q.Borrow (Queue), B.Borrow (Memory), 0, 6, 0, CL.Null_Event, CL.Null_Event);
      Before := Snapshot; Staged := Heap (Registered);
      Mark (Data'Length);
      T.Enqueue_Write (Queue, Memory, 0, Data, E.No_Dependencies, Owner, Sub);
      pragma Assert (Heap (0) = 1 and then Heap (1) = 1, "retain failure balances the staging allocation");
      pragma Assert (Sub.State = T.Retain_Failed and then Sub.Phase = T.Queue_Reference, "retain failure state");
      Check (Sub.Validation, R.Success, "validation before retain");
      Check (Sub.Retain, R.Runtime_Failure, "exact retain failure", (True, -3160));
      pragma Assert (not Sub.Acquisition.Status.Present and then not Sub.Rollback.Status.Present, "no enqueue");
      pragma Assert (Diff (Before, Retain_Q) = 1 and then Diff (Before, Write_Op) = 0 and then
                     Diff (Before, Release_Q) = 0 and then Heap (Registered) = Staged and then Heap (Live) = 0 and then
                     Queue_Refs (Q.Borrow (Queue)) = Refs and then not T.Is_Open (Owner), "retain rollback");
      Scenario ("queue retain failure: no enqueue, staging reclaimed, original status kept");

      Expect (0, 1, 0, Q.Borrow (Queue), B.Borrow (Memory), 0, 6, 0, CL.Null_Event, CL.Null_Event);
      Before := Snapshot;
      T.Enqueue_Write (Queue, Memory, 0, Data, E.No_Dependencies, Owner, Sub);
      pragma Assert (Sub.State = T.Enqueue_Failed and then Sub.Phase = T.Dispatched, "enqueue failure state");
      Check (Sub.Acquisition, R.Runtime_Failure, "exact enqueue failure", (True, -3161));
      Check (Sub.Rollback, R.Success, "rollback release", Success_Status);
      pragma Assert (Diff (Before, Write_Op) = 1 and then Diff (Before, Release_Q) = 1 and then
                     Diff (Before, Release_E) = 0 and then Heap (Live) = 0 and then
                     Queue_Refs (Q.Borrow (Queue)) = Refs and then not T.Is_Open (Owner), "failed enqueue rollback");
      Scenario ("native enqueue failure: no event, staging and queue reference reclaimed");

      Expect (1, 1, 0, Q.Borrow (Queue), B.Borrow (Memory), 2, 6, 0, CL.Null_Event, CL.Null_Event);
      Release_Failures (0, 1);
      T.Enqueue_Read (Queue, Memory, 2, 6, E.No_Dependencies, Owner, Sub);
      pragma Assert (Sub.State = T.Enqueue_Failed and then T.State (Owner) = T.Cleanup_Debt, "rollback debt");
      Check (Sub.Rollback, R.Runtime_Failure, "exact rollback failure", (True, -3164));
      pragma Assert (not T.Status (Owner).Staging_Held and then T.Status (Owner).Queue_Retained and then
                     not T.Status (Owner).Event_Owned and then Heap (Live) = 0, "only the queue reference remains");
      T.Copy_Result (Owner, Destination, Reply);
      Check (Reply, R.Invalid_Argument, "no data from failed enqueue");
      Before := Snapshot;
      T.Enqueue_Write (Queue, Memory, 0, Data, E.No_Dependencies, Owner, Sub);
      pragma Assert (Sub.Phase = T.Destination and then Diff (Before, Retain_Q) = 0, "debt blocks reuse");
      Close (Owner, "rollback retry");
      pragma Assert (Diff (Before, Release_Q) = 1 and then Diff (Before, Release_E) = 0 and then
                     Queue_Refs (Q.Borrow (Queue)) = Refs, "exact rollback retry");
      Scenario ("failed rollback release becomes retryable debt and blocks reuse");
   exception
      when Error : others =>
         Failed (Error);
         raise;
   end Submission_Failures;

   --  D2. Malformed native outputs keep staging until Finish recovery.
   procedure Malformed_Outputs is
      Parent : C.Context;
      Queue : Q.Command_Queue;
      Memory : B.Buffer;
      Owner : T.Transfer;
      Sub : T.Submission_Result;
      Done : T.Completion_Result;
      Clean : T.Cleanup_Result;
      Before : Counters;
      Gate : CL.Event;
      Data : constant B.Byte_Array (1 .. 6) := [9, 8, 7, 6, 5, 4];
      Destination : B.Byte_Array (1 .. 6) := [others => 0];
      Reply : R.Outcome;
   begin
      New_Context (Parent); New_Queue (Queue, Parent); New_Buffer (Memory, Parent);
      Gate := User (C.Borrow (Parent));
      Expect (1, 2, 0, Q.Borrow (Queue), B.Borrow (Memory), 0, 6, 1, Gate, CL.Null_Event);
      T.Enqueue_Read (Queue, Memory, 0, 6, [View (Gate)], Owner, Sub);
      pragma Assert (Sub.State = T.Accepted_Without_Event and then T.State (Owner) = T.Untracked, "untracked");
      Check (Sub.Acquisition, R.Inconsistent_Response, "success without event", Success_Status);
      pragma Assert (Ev (Owner) = CL.Null_Event and then T.Status (Owner).Staging_Held and then
                     T.Status (Owner).Queue_Retained and then Heap (Held) = 1, "staging and queue kept");
      Before := Snapshot;
      T.Close (Owner, Clean);
      Check (Clean.Result, R.Invalid_Argument, "Close refuses untracked work");
      T.Poll (Owner, Done);
      pragma Assert (Done.State = T.Untracked and then not Done.Detail.Queried, "Poll needs an event");
      T.Wait (Owner, Done);
      pragma Assert (Done.State = T.Untracked and then not Done.Detail.Waited, "Wait needs an event");
      pragma Assert (Diff (Before, Release_Q) = 0 and then Diff (Before, Wait_Op) = 0 and then
                     Diff (Before, Finish_Op) = 0 and then Diff (Before, Write_Op) = 0 and then
                     Diff (Before, Read_Op) = 0 and then Heap (Live) = 1, "nothing destroyed or retried");
      Finishes (1, -3165);
      T.Synchronize (Owner, Done);
      pragma Assert (Done.State = T.Untracked and then Done.Detail.Finished, "failed recovery keeps state");
      Check (Done.Detail.Finish, R.Runtime_Failure, "exact Finish failure", (True, -3165));
      Check (Done.Result, R.Runtime_Failure, "recovery failure", (True, -3165));
      pragma Assert (Heap (Held) = 1 and then Heap (Live) = 1, "failed Finish keeps staging");
      Signal (Gate, CL.Complete);
      Finishes (1);
      T.Synchronize (Owner, Done);
      pragma Assert (Done.State = T.Queue_Finished and then not Done.Detail.Queried, "no fabricated status");
      Check (Done.Result, R.Success, "recovery established termination");
      T.Copy_Result (Owner, Destination, Reply);
      Check (Reply, R.Invalid_Argument, "no data without per-command status");
      pragma Assert (Destination = [1 .. 6 => 0], "destination unchanged");
      Before := Snapshot;
      Close (Owner, "untracked");
      pragma Assert (Diff (Before, Release_Q) = 1 and then Diff (Before, Release_E) = 0 and then
                     Heap (Live) = 0, "recovered cleanup");
      Scenario ("success without event: no retry, refused Close, Finish recovery without fabricated data");

      Expect (0, 3, 0, Q.Borrow (Queue), B.Borrow (Memory), 0, 6, 0, CL.Null_Event, CL.Null_Event);
      T.Enqueue_Write (Queue, Memory, 0, Data, E.No_Dependencies, Owner, Sub);
      pragma Assert (Sub.State = T.Failure_With_Event and then T.State (Owner) = T.Untracked,
                     "unexpected failure event is never adopted");
      Check (Sub.Acquisition, R.Inconsistent_Response, "failure with event", (True, -3162));
      pragma Assert (Ev (Owner) = CL.Null_Event and then not T.Status (Owner).Event_Owned and then
                     T.Status (Owner).Staging_Held, "unexpected event not adopted; staging kept");
      Before := Snapshot;
      Finishes (1);
      T.Synchronize (Owner, Done);
      pragma Assert (Done.State = T.Queue_Finished, "conservative recovery");
      Close (Owner, "failure with event");
      pragma Assert (Diff (Before, Release_E) = 0 and then Diff (Before, Release_Q) = 1, "unowned event untouched");
      Scenario ("failure with unexpected event: not adopted or released; staging kept until Finish");

      declare
         Retained : constant CL.Command_Queue := Q.Borrow (Queue);
      begin
         Expect (0, 2, 0, Retained, B.Borrow (Memory), 0, 6, 0, CL.Null_Event, CL.Null_Event);
         T.Enqueue_Write (Queue, Memory, 0, Data, E.No_Dependencies, Owner, Sub);
         pragma Assert (Sub.State = T.Accepted_Without_Event, "untracked snapshot");
         Q.Close (Queue, Reply);
         Check (Reply, R.Success, "original queue close");
         pragma Assert (Queue_Refs (Retained) = 1 and then Heap (Held) = 1, "only recovery reference left");
         Finishes (1);
         T.Synchronize (Owner, Done);
         pragma Assert (Done.State = T.Queue_Finished and then Heap (Held) = 0, "recovery after queue close");
         for I in Data'Range loop
            pragma Assert (Device_Byte (B.Borrow (Memory), CL.Size_T (I - 1)) = Data (I), "untracked payload");
         end loop;
         Close (Owner, "untracked snapshot");
         pragma Assert (Queue_Refs (Retained) = 0 and then Heap (Live) = 0, "last reference released");
      end;
      Scenario ("untracked transfer recovers using only its independent queue reference");
   exception
      when Error : others =>
         Failed (Error);
         raise;
   end Malformed_Outputs;

   --  E. Completion observations: only exact terminal evidence counts.
   procedure Completion is
      Parent : C.Context;
      Queue : Q.Command_Queue;
      Memory : B.Buffer;
      Owner : T.Transfer;
      Sub : T.Submission_Result;
      Done : T.Completion_Result;
      Clean : T.Cleanup_Result;
      Gate : CL.Event;
      Reply : R.Outcome;
      Sentinel : constant B.Byte_Array (-3 .. 4) := [others => 16#C3#];
      Destination : B.Byte_Array (-3 .. 4) := Sentinel;

      procedure Start (Direction : CL.UInt) is
      begin
         Gate := User (C.Borrow (Parent));
         Expect (Direction, 0, 0, Q.Borrow (Queue), B.Borrow (Memory), 8, 8, 1, Gate, CL.Null_Event);
         if Direction = 0 then
            T.Enqueue_Write (Queue, Memory, 8, Sentinel, [View (Gate)], Owner, Sub);
         else
            T.Enqueue_Read (Queue, Memory, 8, 8, [View (Gate)], Owner, Sub);
         end if;
         Accepted (Sub, Owner, "completion setup");
      end Start;
      procedure Refused (Label : String) is
      begin
         T.Close (Owner, Clean);
         Check (Clean.Result, R.Invalid_Argument, Label & ": Close refuses");
         pragma Assert (Clean.Remaining = T.State (Owner) and then T.Status (Owner).Staging_Held and then
                        Heap (Live) = 1, Label & ": staging preserved");
         T.Copy_Result (Owner, Destination, Reply);
         Check (Reply, R.Invalid_Argument, Label & ": no result");
         pragma Assert (Destination = Sentinel, Label & ": destination unchanged");
      end Refused;
   begin
      New_Context (Parent); New_Queue (Queue, Parent); New_Buffer (Memory, Parent);
      Seed (B.Borrow (Memory), 16#21#);

      --  Negative terminal status through a failed dependency.
      Start (1);
      Signal (Gate, -1234);
      Waits (1);
      T.Wait (Owner, Done);
      pragma Assert (Done.State = T.Failed and then Done.Detail.Waited and then Done.Detail.Observed,
                     "negative dependency propagates as terminal failure");
      Check (Done.Detail.Wait, R.Runtime_Failure, "wait status", (True, CL.Exec_Status_Error_For_Events_In_Wait_List));
      pragma Assert (Done.Detail.Execution.Code = CL.Exec_Status_Error_For_Events_In_Wait_List and then
                     Done.Detail.Execution.State = E.Failed, "exact execution status distinct from wait code");
      Check (Done.Result, R.Success, "terminal failure established");
      T.Copy_Result (Owner, Destination, Reply);
      Check (Reply, R.Invalid_Argument, "failed read not exposed");
      pragma Assert (Destination = Sentinel, "failed read leaves destination unchanged");
      Close (Owner, "failed read");
      pragma Assert (Heap (Live) = 0, "terminal failure reclaims staging");
      Scenario ("negative terminal status: exact codes, no data, safe cleanup");

      --  Native wait failure while the command is still pending.
      Start (0);
      Waits (1, -3171);
      T.Wait (Owner, Done);
      pragma Assert (Done.State = T.Unknown and then Done.Detail.Observed and then
                     Done.Detail.Execution.Code = CL.Queued, "pending after failed wait");
      Check (Done.Detail.Wait, R.Runtime_Failure, "exact wait failure", (True, -3171));
      Check (Done.Result, R.Runtime_Failure, "wait failure result", (True, -3171));
      Refused ("wait failure");
      Scenario ("native wait failure with pending status is not completion");

      --  Repeated unknown completion: wait failure plus metadata failure.
      Waits (1, -3172); Queries (-3173, 0);
      T.Wait (Owner, Done);
      Queries (0, 0);
      pragma Assert (Done.State = T.Unknown and then Done.Detail.Queried and then not Done.Detail.Observed, "unknown");
      Check (Done.Detail.Query, R.Runtime_Failure, "exact query failure", (True, -3173));
      Queries (-3174, 0);
      T.Poll (Owner, Done);
      Queries (0, 0);
      pragma Assert (Done.State = T.Unknown, "query failure stays unknown");
      Check (Done.Result, R.Runtime_Failure, "poll failure", (True, -3174));
      Refused ("repeated unknown");
      Scenario ("event metadata failure and repeated unknown completion keep resources");

      --  Native wait failure with a terminal negative status.
      Signal (Gate, -77);
      pragma Assert (Run (Ev (Owner)) = 1, "dependent command terminates");
      Waits (1, -3175);
      T.Wait (Owner, Done);
      Check (Done.Detail.Wait, R.Runtime_Failure, "wait code preserved", (True, -3175));
      Refused ("unrelated wait error");
      pragma Assert (Done.State = T.Failed_Needs_Sync and then
                     Done.Detail.Execution.Code = CL.Exec_Status_Error_For_Events_In_Wait_List,
                     "execution error is not the wait return code");
      Check (Done.Result, R.Runtime_Failure, "unsynchronized wait", (True, -3175));
      Waits (1);
      T.Wait (Owner, Done);
      pragma Assert (Done.State = T.Failed and then Heap (Unsynchronized) = 0, "retry synchronized");
      Close (Owner, "failed write");
      Scenario ("native wait error with negative status needs a synchronizing retry");

      --  A failed wait contradicted by CL_COMPLETE is never success.
      Start (1);
      Signal (Gate, CL.Complete);
      pragma Assert (Run (Ev (Owner)) = 1, "read completes natively");
      Waits (1, -3176);
      T.Wait (Owner, Done);
      pragma Assert (Done.State = T.Unknown and then Done.Detail.Execution.Code = CL.Complete, "contradiction");
      Check (Done.Result, R.Inconsistent_Response, "inconsistent completion", (True, -3176));
      Refused ("contradiction");
      Finishes (1, -3177);
      T.Synchronize (Owner, Done);
      pragma Assert (Done.State = T.Unknown, "failed recovery keeps unknown");
      Check (Done.Result, R.Runtime_Failure, "recovery failure", (True, -3177));
      Refused ("failed recovery");
      Finishes (1);
      T.Synchronize (Owner, Done);
      pragma Assert (Done.State = T.Completed and then Done.Detail.Finished and then Done.Detail.Observed,
                     "explicit recovery establishes completion");
      T.Copy_Result (Owner, Destination, Reply);
      Check (Reply, R.Success, "recovered read");
      pragma Assert (Destination (-3) = 16#21# + 24, "recovered bytes");
      Destination := Sentinel;
      Close (Owner, "recovered");
      Scenario ("contradictory wait, failed then successful explicit recovery");

      Start (1);
      Queries (1, 0);  --  Native success, correct size but no value written.
      T.Poll (Owner, Done);
      Queries (0, 0);
      pragma Assert (Done.State = T.Unknown and then Done.Result.Kind = R.Inconsistent_Response,
                     "unwritten status must not look terminal");
      Refused ("unwritten status");
      Signal (Gate, CL.Complete);
      Finishes (1); Queries (-3178, 0);
      T.Synchronize (Owner, Done);
      Queries (0, 0);
      pragma Assert (Done.State = T.Queue_Finished and then Done.Detail.Finish.Status = Success_Status and then
                     Done.Detail.Query.Status = (True, -3178), "Finish safe but no execution evidence");
      T.Copy_Result (Owner, Destination, Reply);
      pragma Assert (Destination = Sentinel and then Reply.Kind = R.Invalid_Argument, "unverified data hidden");
      Close (Owner, "finished without status");
      Scenario ("unwritten metadata then successful Finish with failed query permits only discard");

      Start (1);
      Signal (Gate, -77);
      pragma Assert (Run (Ev (Owner)) = 1, "read terminates abnormally");
      T.Poll (Owner, Done);
      Refused ("negative poll");
      pragma Assert (Done.State = T.Failed_Needs_Sync and then
                     Done.Detail.Execution.Code = CL.Exec_Status_Error_For_Events_In_Wait_List, "negative poll");
      Finishes (1);
      T.Synchronize (Owner, Done);
      pragma Assert (Done.State = T.Failed and then Heap (Unsynchronized) = 0, "negative poll recovery");
      T.Copy_Result (Owner, Destination, Reply);
      pragma Assert (Destination = Sentinel and then Reply.Kind = R.Invalid_Argument, "negative poll hides data");
      Close (Owner, "negative poll");
      Scenario ("negative poll requires synchronization before cleanup and never exposes read data");
   exception
      when Error : others =>
         Failed (Error);
         raise;
   end Completion;

   --  F1. Explicit Close and retryable release debts.
   procedure Explicit_Close is
      Parent : C.Context;
      Queue : Q.Command_Queue;
      Memory : B.Buffer;
      Owner : T.Transfer;
      Sub : T.Submission_Result;
      Done : T.Completion_Result;
      Clean : T.Cleanup_Result;
      Before : Counters;
      Gate : CL.Event;
      Data : constant B.Byte_Array (1 .. 4) := [1, 2, 3, 4];
      Refs : CL.UInt;
   begin
      New_Context (Parent); New_Queue (Queue, Parent); New_Buffer (Memory, Parent);
      Refs := Queue_Refs (Q.Borrow (Queue));
      T.Close (Owner, Clean);
      Check (Clean.Result, R.Success, "empty Close");
      pragma Assert (not Clean.Event_Release.Status.Present and then not Clean.Queue_Release.Status.Present,
                     "empty Close makes no native call");
      Gate := User (C.Borrow (Parent));
      Expect (0, 0, 0, Q.Borrow (Queue), B.Borrow (Memory), 0, 4, 1, Gate, CL.Null_Event);
      T.Enqueue_Write (Queue, Memory, 0, Data, [View (Gate)], Owner, Sub);
      Before := Snapshot;
      T.Close (Owner, Clean);
      Check (Clean.Result, R.Invalid_Argument, "pending Close refused");
      pragma Assert (Clean.Remaining = T.Pending and then Diff (Before, Release_E) = 0 and then
                     Diff (Before, Release_Q) = 0 and then Diff (Before, Wait_Op) = 0 and then
                     Diff (Before, Finish_Op) = 0 and then Heap (Held) = 1, "pending Close destroys nothing");
      Scenario ("Close of an empty owner and refused nonblocking Close of pending work");

      Signal (Gate, CL.Complete);
      Waits (1);
      T.Wait (Owner, Done);
      Release_Failures (1, 1);
      Before := Snapshot;
      T.Close (Owner, Clean);
      pragma Assert (T.Status (Owner).Event_Owned, "failed event release is kept as retryable debt");
      pragma Assert (T.Status (Owner).Queue_Retained, "failed queue release is kept as retryable debt");
      Check (Clean.Event_Release, R.Runtime_Failure, "exact event release failure", (True, -3163));
      Check (Clean.Queue_Release, R.Runtime_Failure, "exact queue release failure", (True, -3164));
      Check (Clean.Result, R.Runtime_Failure, "first failure reported", (True, -3163));
      pragma Assert (Clean.Remaining = T.Cleanup_Debt and then T.Status (Owner).Event_Owned and then
                     T.Status (Owner).Queue_Retained and then not T.Status (Owner).Staging_Held and then
                     Heap (Live) = 0, "independent debts, staging reclaimed");
      Release_Failures (0, 1);
      T.Close (Owner, Clean);
      Check (Clean.Event_Release, R.Success, "event retry", Success_Status);
      Check (Clean.Queue_Release, R.Runtime_Failure, "queue still failing", (True, -3164));
      pragma Assert (Clean.Remaining = T.Cleanup_Debt and then not T.Status (Owner).Event_Owned, "one debt left");
      T.Close (Owner, Clean);
      pragma Assert (not Clean.Event_Release.Status.Present, "released event is not released again");
      Check (Clean.Queue_Release, R.Success, "queue retry", Success_Status);
      pragma Assert (Clean.Remaining = T.Empty and then Diff (Before, Release_E) = 2 and then
                     Diff (Before, Release_Q) = 3 and then Queue_Refs (Q.Borrow (Queue)) = Refs, "exact retries");
      T.Close (Owner, Clean);
      Check (Clean.Result, R.Success, "repeated Close");
      pragma Assert (Diff (Before, Release_E) = 2 and then Diff (Before, Release_Q) = 3, "no duplicate release");
      Scenario ("event and queue release failures are independent, exact and retryable");

      Expect (1, 0, 0, Q.Borrow (Queue), B.Borrow (Memory), 0, 4, 0, CL.Null_Event, CL.Null_Event);
      T.Enqueue_Read (Queue, Memory, 0, 4, E.No_Dependencies, Owner, Sub);
      Accepted (Sub, Owner, "discard read");
      Waits (1);
      T.Wait (Owner, Done);
      Close (Owner, "discarded read result");
      pragma Assert (Heap (Live) = 0, "discarded read reclaimed");
      Scenario ("completed read result discarded safely without Copy_Result");
   exception
      when Error : others =>
         Failed (Error);
         raise;
   end Explicit_Close;

   --  F2. Safety-first finalization.
   procedure Finalization is
      Parent : C.Context;
      Queue : Q.Command_Queue;
      Memory : B.Buffer;
      Sub : T.Submission_Result;
      Done : T.Completion_Result;
      Before : Counters;
      Gate : CL.Event;
      Data : constant B.Byte_Array (1 .. 4) := [1, 2, 3, 4];
      Refs : CL.UInt;
      procedure Start (Owner : in out T.Transfer; Mode : CL.UInt := 0) is
      begin
         Gate := User (C.Borrow (Parent));
         Expect (0, Mode, 0, Q.Borrow (Queue), B.Borrow (Memory), 0, 4, 1, Gate, CL.Null_Event);
         T.Enqueue_Write (Queue, Memory, 0, Data, [View (Gate)], Owner, Sub);
      end Start;
   begin
      New_Context (Parent); New_Queue (Queue, Parent); New_Buffer (Memory, Parent);
      Refs := Queue_Refs (Q.Borrow (Queue));

      Before := Snapshot;
      declare
         Owner : T.Transfer;
      begin
         Start (Owner); Signal (Gate, CL.Complete); Waits (1); T.Wait (Owner, Done);
      end;
      pragma Assert (Diff (Before, Release_E) = 1 and then Diff (Before, Release_Q) = 1 and then
                     Diff (Before, Wait_Op) = 1 and then Diff (Before, Finish_Op) = 0 and then Heap (Live) = 0,
                     "finalization after completion");
      Scenario ("finalization after completion reclaims staging and both references without waiting");

      Before := Snapshot;
      declare
         Owner : T.Transfer;
      begin
         Start (Owner); Hold (Ev (Owner), 1); Complete_When_Blocked (1); Waits (1);
      end;
      Complete_When_Blocked (0);
      pragma Assert (Blocked >= 1 and then Diff (Before, Wait_Op) = 1 and then Diff (Before, Finish_Op) = 0 and then
                     Heap (Live) = 0 and then Heap (Held) = 0 and then Queue_Refs (Q.Borrow (Queue)) = Refs,
                     "finalization blocked until native completion, then reclaimed");
      Scenario ("finalization while pending blocks in Wait, then reclaims after native completion");

      Before := Snapshot;
      declare
         Owner : T.Transfer;
      begin
         Start (Owner); Signal (Gate, CL.Complete); Waits (1, -3180); Finishes (1);
      end;
      pragma Assert (Diff (Before, Wait_Op) = 1 and then Diff (Before, Finish_Op) = 1 and then Heap (Live) = 0 and then
                     Queue_Refs (Q.Borrow (Queue)) = Refs, "finalization recovered with Finish");
      Scenario ("finalization recovers a failed wait through explicit queue Finish");

      Before := Snapshot;
      declare
         Owner : T.Transfer;
      begin
         Start (Owner); Waits (1, -3181); Finishes (1, -3182);
      end;
      pragma Assert (Diff (Before, Release_E) = 1 and then Diff (Before, Release_Q) = 0 and then
                     Heap (Live) = 1 and then Heap (Held) = 1 and then Queue_Refs (Q.Borrow (Queue)) = Refs + 1,
                     "fail-closed abandonment: no free while native access may continue");
      Signal (Gate, CL.Complete);
      pragma Assert (Run (Last) = 1 and then Heap (Held) = 0, "late native access used live storage");
      Scenario ("unresolved finalization abandons staging and the queue reference instead of freeing");

      Before := Snapshot;
      declare
         Owner : T.Transfer;
      begin
         Start (Owner, 2); Raise_In_Finish; Finishes (1);
      end;
      pragma Assert (Diff (Before, Finish_Op) = 1 and then Heap (Held) = 1 and then Heap (Live) = 2 and then
                     Queue_Refs (Q.Borrow (Queue)) = Refs + 2, "exception contained; staging abandoned, not freed");
      Signal (Gate, CL.Complete);
      pragma Assert (Run (Last) = 1 and then Heap (Held) = 0, "late native access after exception");
      Scenario ("exception during finalization is contained without freeing in-flight staging");
   exception
      when Error : others =>
         Failed (Error);
         raise;
   end Finalization;

   --  G. Transfers outlive every managed owner they were enqueued with.
   procedure Lifetime is
      Owner : T.Transfer;
      Sub : T.Submission_Result;
      Done : T.Completion_Result;
      Reply : R.Outcome;
      Retained : CL.Command_Queue;
      Native_Memory : CL.Mem;
      Native_Context : CL.Context;
      Producer : CL.Event;
      Result : B.Byte_Array (0 .. 7) := [others => 0];
   begin
      declare
         Parent : C.Context;
         Queue : Q.Command_Queue;
         Memory : B.Buffer;
         Dependency : E.Event;
      begin
         New_Context (Parent); New_Queue (Queue, Parent); New_Buffer (Memory, Parent);
         Seed (B.Borrow (Memory), 16#61#);
         E.Enqueue_Marker (Queue, E.No_Dependencies, Dependency, Reply);
         Check (Reply, R.Success, "dependency marker", Success_Status);
         Producer := E.Borrowing.Borrow (E.Borrow (Dependency));
         Hold (Producer, 1);
         Expect (1, 0, 0, Q.Borrow (Queue), B.Borrow (Memory), 4, 8, 1, Producer, CL.Null_Event);
         T.Enqueue_Read (Queue, Memory, 4, 8, [E.Borrow (Dependency)], Owner, Sub);
         Accepted (Sub, Owner, "lifetime");
         Retained := Q.Borrow (Queue);
         Native_Memory := B.Borrow (Memory);
         Native_Context := C.Borrow (Parent);
         E.Close (Dependency, Reply);
         Check (Reply, R.Success, "dependency owner closed after acceptance");
         Q.Close (Queue, Reply);
         Check (Reply, R.Success, "original queue owner closed");
         B.Close (Memory, Reply);
         Check (Reply, R.Success, "buffer owner closed");
         --  The context owner finalizes here while the transfer is pending.
      end;
      pragma Assert (Queue_Refs (Retained) = 1 and then Mem_Commands (Native_Memory) = 1 and then
                     Context_Live (Native_Context) > 0 and then In_Flight (Ev (Owner)) = 1 and then
                     Heap (Held) = 1, "native attachments and the recovery reference keep the command valid");
      T.Poll (Owner, Done);
      pragma Assert (Done.State = T.Pending, "still pending after every owner closed");
      Hold (Producer, 0);
      Finishes (1);
      T.Synchronize (Owner, Done);
      pragma Assert (Done.State = T.Completed and then Done.Detail.Finished, "Finish through the retained queue");
      T.Copy_Result (Owner, Result, Reply);
      Check (Reply, R.Success, "read after every owner closed");
      for I in Result'Range loop
         pragma Assert (Result (I) = B.Byte (16#61# + 3 * (I + 4)), "read bytes from closed buffer owner");
      end loop;
      Close (Owner, "lifetime");
      pragma Assert (Context_Live (Native_Context) = 0, "native context finally destroyed");
      Scenario ("queue, buffer, context and dependency owners close while the transfer is pending");
   exception
      when Error : others =>
         Failed (Error);
         raise;
   end Lifetime;

   --  Dependency graph and profiling through borrowed completion events.
   procedure Graph is
      Parent : C.Context;
      Queue, Plain : Q.Command_Queue;
      Memory : B.Buffer;
      Write, Read : T.Transfer;
      Marker : E.Event;
      Sub : T.Submission_Result;
      Done : T.Completion_Result;
      Reply : R.Outcome;
      Gate : CL.Event;
      Input : constant B.Byte_Array (50 .. 55) := [16#11#, 16#22#, 16#33#, 16#44#, 16#55#, 16#66#];
      Output : B.Byte_Array (1 .. 6) := [others => 0];
   begin
      New_Context (Parent); New_Queue (Queue, Parent); New_Queue (Plain, Parent, Profile => False);
      New_Buffer (Memory, Parent);
      Gate := User (C.Borrow (Parent));
      Expect (0, 0, 0, Q.Borrow (Queue), B.Borrow (Memory), 10, 6, 1, Gate, CL.Null_Event);
      T.Enqueue_Write (Queue, Memory, 10, Input, [View (Gate)], Write, Sub);
      Accepted (Sub, Write, "graph write");
      pragma Assert (Event_Refs (Ev (Write)) = 1, "borrowing the completion event adds no reference");
      E.Enqueue_Marker (Queue, [T.Borrow (Write)], Marker, Reply);
      Check (Reply, R.Success, "marker after write", Success_Status);
      Expect (1, 0, 0, Q.Borrow (Plain), B.Borrow (Memory), 10, 6, 2,
              E.Borrowing.Borrow (E.Borrow (Marker)), Ev (Write));
      T.Enqueue_Read (Plain, Memory, 10, 6, [E.Borrow (Marker), T.Borrow (Write)], Read, Sub);
      Accepted (Sub, Read, "graph read");
      declare
         Kind : constant E.Command_Types.Result := E.Command_Type (T.Borrow (Write));
         Early : constant E.Timestamps.Result := E.Profiling (T.Borrow (Write), E.Queued);
      begin
         pragma Assert (Kind.Kind = R.Success and then Kind.Value = CL.Command_Write_Buffer, "write command type");
         pragma Assert (Early.Kind = R.Runtime_Failure and then
                        Early.Status = (True, CL.Profiling_Info_Not_Available), "no invented early timing");
      end;
      Signal (Gate, CL.Complete);
      Waits (1);
      T.Wait (Read, Done);
      pragma Assert (Done.State = T.Completed, "graph completes in order");
      T.Copy_Result (Read, Output, Reply);
      Check (Reply, R.Success, "graph read result");
      pragma Assert (Output = Input, "graph round trip");
      T.Poll (Write, Done);
      pragma Assert (Done.State = T.Needs_Sync, "producer observed complete");
      Waits (1);
      T.Wait (Write, Done);
      pragma Assert (Done.State = T.Completed, "producer synchronized");
      declare
         Kind : constant E.Command_Types.Result := E.Command_Type (T.Borrow (Read));
         Previous : E.Timestamp := 0;
      begin
         pragma Assert (Kind.Kind = R.Success and then Kind.Value = CL.Command_Read_Buffer, "read command type");
         for Stage in E.Profiling_Stage loop
            declare
               Stamp : constant E.Timestamps.Result := E.Profiling (T.Borrow (Write), Stage);
               Plain_Stamp : constant E.Timestamps.Result := E.Profiling (T.Borrow (Read), Stage);
            begin
               pragma Assert (Stamp.Kind = R.Success and then Stamp.Value >= Previous, "ordered profiling");
               pragma Assert (Plain_Stamp.Status = (True, CL.Profiling_Info_Not_Available),
                              "profiling unavailable on a non-profiling queue");
               Previous := Stamp.Value;
            end;
         end loop;
      end;
      E.Close (Marker, Reply);
      Close (Write, "graph write"); Close (Read, "graph read");
      Scenario ("write -> marker -> read graph, ordered dependencies, command types and profiling");
   exception
      when Error : others =>
         Failed (Error);
         raise;
   end Graph;

   --  H. Independent callers overlap inside the native transfer call.
   procedure Concurrency is
      Parent : C.Context;
      Queue_A, Queue_B : Q.Command_Queue;
      Memory_A, Memory_B : B.Buffer;
      Gate : CL.Event;
      Owners : array (CL.UInt range 0 .. 1) of T.Transfer;
      Submitted : array (CL.UInt range 0 .. 1) of Boolean := [others => False] with Independent_Components;
      Done : T.Completion_Result;
      Reply : R.Outcome;
      Output : B.Byte_Array (10 .. 14) := [others => 0];

      task type Caller (Direction : CL.UInt);
      task body Caller is
         Owner : T.Transfer renames Owners (Direction);
         Sub : T.Submission_Result;
         Data : constant B.Byte_Array (1 .. 12) := [for I in 1 .. 12 => B.Byte (16#B0# + I)];
         Queue_ID : constant CL.Command_Queue := (if Direction = 0 then Q.Borrow (Queue_A) else Q.Borrow (Queue_B));
      begin
         if Direction = 0 then
            Expect (0, 0, 1, Queue_ID, B.Borrow (Memory_A), 3, 12, 1, Gate, CL.Null_Event);
            T.Enqueue_Write (Queue_A, Memory_A, 3, Data, [View (Gate)], Owner, Sub);
         else
            Expect (1, 0, 1, Queue_ID, B.Borrow (Memory_B), 20, 5, 1, Gate, CL.Null_Event);
            T.Enqueue_Read (Queue_B, Memory_B, 20, 5, [View (Gate)], Owner, Sub);
         end if;
         Accepted (Sub, Owner, "concurrent caller");
         Idle;
         Submitted (Direction) := True;
      end Caller;
   begin
      New_Context (Parent);
      New_Queue (Queue_A, Parent); New_Queue (Queue_B, Parent);
      New_Buffer (Memory_A, Parent); New_Buffer (Memory_B, Parent);
      Seed (B.Borrow (Memory_B), 16#70#);
      Gate := User (C.Borrow (Parent));
      declare
         Writer : Caller (0);
         Reader : Caller (1);
      begin
         null;  --  Join both tasks before advancing the shared native model.
      end;
      pragma Assert (Submitted = [True, True] and then Overlap = 2 and then Heap (Held) = 2,
                     "both callers overlapped inside native transfer");
      Signal (Gate, CL.Complete);
      Waits (2);
      T.Wait (Owners (1), Done);
      pragma Assert (Done.State = T.Completed and then T.State (Owners (0)) = T.Pending,
                     "independent completion states");
      T.Copy_Result (Owners (1), Output, Reply);
      Check (Reply, R.Success, "concurrent read");
      for I in Output'Range loop
         pragma Assert (Output (I) = B.Byte (16#70# + 3 * (I - 10 + 20)), "independent read payload");
      end loop;
      T.Wait (Owners (0), Done);
      pragma Assert (Done.State = T.Completed, "concurrent write completion");
      T.Copy_Result (Owners (0), Output, Reply);
      Check (Reply, R.Invalid_Argument, "write has no result");
      Close (Owners (0), "concurrent write");
      Close (Owners (1), "concurrent read");
      for I in CL.Size_T range 0 .. 11 loop
         pragma Assert (Device_Byte (B.Borrow (Memory_A), 3 + I) = B.Byte (16#B1# + I), "independent write payload");
      end loop;
      Scenario ("overlapping callers use separate staging, dependency arrays, event outputs and results");
   exception
      when Error : others =>
         Failed (Error);
         raise;
   end Concurrency;

   --  Exercise both directions with a command error distinct from any wait
   --  or Finish error. Measure deltas because earlier abandonments stay live.
   procedure Negative_Transfers (Kind : T.Direction) is
      type Path is (Negative_Poll, Wait_Error, Negative_Wait, Unconfirmed_Wait,
                    Finalize_Recover, Finalize_Abandon);
      Parent : C.Context;
      Queue : Q.Command_Queue;
      Memory : B.Buffer;
      Sentinel : constant B.Byte_Array (1 .. 4) := [others => 16#35#];
      Code : constant CL.Int := -3190;
      Wait_Error_Code : constant CL.Int := -3191;
      Finish_Error : constant CL.Int := -3192;

      procedure Exercise (Mode : Path) is
         Label : constant String := Kind'Image & ": " & Mode'Image;
         Before : constant Counters := Snapshot;
         Staged : constant CL.UInt := Heap (Registered);
         Reclaimed : constant CL.UInt := Heap (Freed);
         Outstanding : constant CL.UInt := Heap (Unsynchronized);
         Native : constant CL.Command_Queue := Q.Borrow (Queue);
         Refs : constant CL.UInt := Queue_Refs (Native);
         Item : CL.Event;
         Released : constant CL.UInt := (if Mode = Finalize_Abandon then 0 else 1);

         procedure Run_Path is
            Owner : T.Transfer;
            Sub : T.Submission_Result;
            Done : T.Completion_Result;

            procedure Hidden is
               Destination : B.Byte_Array := Sentinel;
               Reply : R.Outcome;
            begin
               T.Copy_Result (Owner, Destination, Reply);
               Check (Reply, R.Invalid_Argument, Label & ": no publication");
               pragma Assert (Destination = Sentinel, Label & ": sentinel preserved");
            end Hidden;

            procedure Refuse_Close is
               Calls_Before : constant Counters := Snapshot;
               Clean : T.Cleanup_Result;
            begin
               T.Close (Owner, Clean);
               Check (Clean.Result, R.Invalid_Argument, Label & ": refused Close");
               pragma Assert (Snapshot = Calls_Before and then Ev (Owner) = Item and then
                              Event_Refs (Item) = 1 and then Queue_Refs (Native) = Refs + 1 and then
                              Heap (Freed) = Reclaimed and then Heap (Live) = Staged - Reclaimed + 1,
                              Label & ": refused Close touches nothing");
               Hidden;
            end Refuse_Close;
         begin
            Expect (T.Direction'Pos (Kind), 0, 0, Native, B.Borrow (Memory), 0, 4, 0, CL.Null_Event, CL.Null_Event);
            if Kind = T.To_Device then
               T.Enqueue_Write (Queue, Memory, 0, Sentinel, E.No_Dependencies, Owner, Sub);
            else
               T.Enqueue_Read (Queue, Memory, 0, 4, E.No_Dependencies, Owner, Sub);
            end if;
            Accepted (Sub, Owner, Label);
            Item := Ev (Owner);
            Signal (Item, Code);
            pragma Assert (Heap (Registered) = Staged + 1 and then Heap (Held) = 0 and then
                           Heap (Unsynchronized) = Outstanding + 1 and then In_Flight (Item) = 0,
                           Label & ": terminal without host synchronization");
            if Mode in Wait_Error | Negative_Wait | Unconfirmed_Wait then
               Waits (1, (if Mode = Wait_Error then Wait_Error_Code else 0));
               if Mode = Unconfirmed_Wait then
                  Queries (-3193, 0);
               end if;
               T.Wait (Owner, Done);
               Queries (0, 0);
               Check (Done.Detail.Wait, R.Runtime_Failure, Label & ": wait",
                      (True, (if Mode = Wait_Error then Wait_Error_Code else CL.Exec_Status_Error_For_Events_In_Wait_List)));
            else
               T.Poll (Owner, Done);
            end if;
            pragma Assert (Done.Detail.Queried and then Diff (Before, Event_Info) = 1, Label & ": one query");
            if Mode = Unconfirmed_Wait then
               Check (Done.Detail.Query, R.Runtime_Failure, Label & ": query", (True, -3193));
               pragma Assert (Done.State = T.Unknown and then not Done.Detail.Observed, Label & ": no confirmation");
               Refuse_Close;
               Finishes (1);
               T.Synchronize (Owner, Done);
            elsif Mode /= Negative_Wait then
               Check (Done.Detail.Query, R.Success, Label & ": query", Success_Status);
               pragma Assert (Done.State = T.Failed_Needs_Sync and then Done.Detail.Execution.Code = Code and then
                              Heap (Unsynchronized) = Outstanding + 1, Label & ": negative but unsynchronized");
               Refuse_Close;
               if Mode in Finalize_Recover | Finalize_Abandon then
                  Waits (1, Wait_Error_Code);
                  Finishes (1, (if Mode = Finalize_Abandon then Finish_Error else 0));
                  return;
               end if;
               Finishes (1, Finish_Error);
               T.Synchronize (Owner, Done);
               Check (Done.Detail.Finish, R.Runtime_Failure, Label & ": failed Finish", (True, Finish_Error));
               pragma Assert (Done.State = T.Failed_Needs_Sync and then T.Status (Owner).Last.Execution.Code = Code
                              and then Heap (Unsynchronized) = Outstanding + 1, Label & ": failure retained");
               Refuse_Close;
               Finishes (1);
               T.Synchronize (Owner, Done);
            end if;
            Check (Done.Result, R.Success, Label & ": synchronized");
            if Mode /= Negative_Wait then
               Check (Done.Detail.Finish, R.Success, Label & ": recovery", Success_Status);
            end if;
            pragma Assert (Done.State = T.Failed and then Done.Detail.Observed and then
                           Done.Detail.Execution.Code = Code and then Heap (Unsynchronized) = Outstanding,
                           Label & ": synchronized failure");
            Hidden;
            Close (Owner, Label);
            Close (Owner, Label);
         exception
            when Error : others =>
               Failed (Error);
               raise;
         end Run_Path;
      begin
         Run_Path;
         pragma Assert (Diff (Before, Wait_Op) = (if Mode = Negative_Poll then 0 else 1) and then
                        Diff (Before, Finish_Op) = (case Mode is
                           when Negative_Poll | Wait_Error => 2,
                           when Negative_Wait => 0,
                           when others => 1) and then
                        Diff (Before, Event_Info) = (if Mode = Unconfirmed_Wait then 2 else 1),
                        Label & ": exact synchronization calls");
         pragma Assert (Heap (Freed) = Reclaimed + Released and then Heap (Held) = 0 and then
                        Heap (Unsynchronized) = Outstanding + 1 - Released and then
                        Diff (Before, Release_E) = 1 and then Event_Refs (Item) = 0 and then
                        Diff (Before, Retain_Q) = 1 and then Diff (Before, Release_Q) = Released and then
                        Queue_Refs (Native) = Refs + 1 - Released, Label & ": exact reclamation and references");
         Scenario (Label);
      end Exercise;
   begin
      New_Context (Parent); New_Queue (Queue, Parent); New_Buffer (Memory, Parent);
      for Mode in Path loop
         Exercise (Mode);
      end loop;
   end Negative_Transfers;

begin
   Mark (1);
   Write_Snapshot;
   Read_Isolation;
   Validation;
   Submission_Failures;
   Malformed_Outputs;
   Completion;
   Explicit_Close;
   Finalization;
   Lifetime;
   Graph;
   Concurrency;
   for Kind in T.Direction loop
      Negative_Transfers (Kind);
   end loop;
   Drained (4, 4);
   pragma Assert (Heap (Registered) = Heap (Freed) + 4 and then Heap (Unsynchronized) = 4,
                  "only four exceptional abandonments");
   pragma Assert (Processed = 56, "transfer scenario count");
   Ada.Text_IO.Put_Line ("Staging at dispatch:" & Heap (Registered)'Image & "; freed:" & Heap (Freed)'Image &
                         "; abandoned:" & Heap (Live)'Image & "; still in flight:" & Heap (Held)'Image);
   Ada.Text_IO.Put_Line ("Native attempts: write" & Calls (Write_Op)'Image & ", read" & Calls (Read_Op)'Image &
                         ", queue retain" & Calls (Retain_Q)'Image & ", queue release" & Calls (Release_Q)'Image &
                         ", event release" & Calls (Release_E)'Image);
   Ada.Text_IO.Put_Line ("PASS: transfer mock:" & Processed'Image & " scripted scenarios");
end Transfer_Mock;
