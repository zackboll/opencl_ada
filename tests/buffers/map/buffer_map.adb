--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with Interfaces.C;
with Map_Hooks;
with OpenCL.Buffers.Mapping;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Raw;
with OpenCL.Results;
with System;

procedure Buffer_Map is
   pragma Warnings (Off, Map_Hooks);  --  Referenced only by the C fixture.
   package B renames OpenCL.Buffers;
   package M renames OpenCL.Buffers.Mapping;
   package Q renames OpenCL.Command_Queues;
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package CL renames OpenCL.Raw;
   package R renames OpenCL.Results;
   subtype U is Interfaces.C.unsigned;
   use type B.Byte, B.Byte_Array, CL.Int, CL.Map_Flags, D.Byte_Count, M.Map_Mode, M.Map_State, M.Map_Step, M.Region_State,
            M.Unmap_State, R.Outcome_Kind, U;

   procedure Expect_Map (Queue : CL.Command_Queue; Item : CL.Mem; Flags : CL.Map_Flags;
                         Offset, Size : CL.Size_T; Mode : U := 0; Code : CL.Int := CL.Success)
     with Import, Convention => C, External_Name => "fixture_expect_map";
   procedure Expect_Unmap (Mode : U := 0; Code : CL.Int := CL.Success)
     with Import, Convention => C, External_Name => "fixture_expect_unmap";
   procedure Unmap_Outcome (Status : CL.Int) with Import, Convention => C, External_Name => "fixture_unmap_outcome";
   procedure Finish_Code (Code : CL.Int) with Import, Convention => C, External_Name => "fixture_finish";
   procedure Finish_Raises with Import, Convention => C, External_Name => "fixture_finish_raise";
   procedure Retain_Failures (Memory, Queue : CL.Int)
     with Import, Convention => C, External_Name => "fixture_retain_failures";
   procedure Release_Failures (Memory, Queue, Event : CL.Int)
     with Import, Convention => C, External_Name => "fixture_release_failures";
   procedure Event_Query (Code : CL.Int) with Import, Convention => C, External_Name => "fixture_event_query";
   procedure Fail_Info (Item : CL.Mem; Selector : CL.Mem_Info; Code : CL.Int)
     with Import, Convention => C, External_Name => "fixture_info";
   procedure Fail_Queue_Info (Item : CL.Command_Queue; Selector : CL.Command_Queue_Info; Code : CL.Int)
     with Import, Convention => C, External_Name => "fixture_info";
   procedure Rendezvous with Import, Convention => C, External_Name => "fixture_rendezvous";
   function Memory_Refs (Item : CL.Mem) return U with Import, Convention => C, External_Name => "fixture_mem_refs";
   function Queue_Refs (Item : CL.Command_Queue) return U
     with Import, Convention => C, External_Name => "fixture_queue_refs";
   function Map_Count (Item : CL.Mem) return U with Import, Convention => C, External_Name => "fixture_map_count";
   function Map_Calls return U with Import, Convention => C, External_Name => "fixture_map_calls";
   function Unmap_Calls return U with Import, Convention => C, External_Name => "fixture_unmap_calls";
   function Finishes return U with Import, Convention => C, External_Name => "fixture_finishes";
   function Live_Events return U with Import, Convention => C, External_Name => "fixture_live_events";
   procedure Snapshot (Item : CL.Mem; Into : System.Address; Count : CL.Size_T)
     with Import, Convention => C, External_Name => "fixture_bytes";
   procedure Load (Item : CL.Mem; From : System.Address; Count : CL.Size_T)
     with Import, Convention => C, External_Name => "fixture_load";
   procedure Done with Import, Convention => C, External_Name => "fixture_done";

   type Offsets is array (Positive range <>) of D.Byte_Count;
   type Extent is array (1 .. 2) of D.Byte_Count;
   type Ranges is array (Positive range <>) of Extent;
   type Flag_Masks is array (Positive range <>) of CL.Map_Flags;
   type Codes is array (Positive range <>) of CL.Int;
   type Modes_Of is array (Positive range <>) of U;
   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
   Device : constant D.Device := D.Devices.Enumerate (Platforms.Value (1), D.Devices.CPU).Value (1);
   Scenarios : Natural := 0;
   Size : constant := 64;
   Pattern : constant B.Byte_Array (0 .. Size - 1) := [for I in 0 .. Size - 1 => B.Byte ((7 * I + 3) mod 256)];

   procedure Require (Condition : Boolean; Message : String) is
   begin
      if not Condition then
         Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, "ASSERTION: " & Message);
         raise Program_Error with Message;
      end if;
   end Require;

   function Same (Actual : R.Outcome; Kind : R.Outcome_Kind; Code : CL.Int) return Boolean is
     (Actual.Kind = Kind and then Actual.Status.Present and then Actual.Status.Code = Code);
   function Plain (Actual : R.Outcome; Kind : R.Outcome_Kind) return Boolean is
     (Actual.Kind = Kind and then not Actual.Status.Present);

   Unmaps_Before, Finishes_Before : U := 0;

   --  A scenario boundary inside one fixture session (owners still open).
   procedure Step (Name : String) is
   begin
      Scenarios := Scenarios + 1;
      Unmaps_Before := Unmap_Calls;
      Finishes_Before := Finishes;
      Ada.Text_IO.Put_Line ("  ok:" & Scenarios'Image & " " & Name);
   end Step;

   --  The last scenario of a session: every owner is closed, so the fixture
   --  checks for leaked or outstanding native state and resets.
   procedure Pass (Name : String) is
   begin
      Step (Name);
      Done;
      Unmaps_Before := 0;
      Finishes_Before := 0;
   end Pass;

   function New_Unmaps return U is (Unmap_Calls - Unmaps_Before);
   function New_Finishes return U is (Finishes - Finishes_Before);

   procedure Setup (Parent : in out C.Context; Queue : in out Q.Command_Queue; Owner : in out B.Buffer) is
      Result : R.Outcome;
   begin
      C.Create (Parent, Platforms.Value (1), D.Devices.CPU, Result);
      Require (Result.Kind = R.Success, "context setup");
      Q.Create (Queue, Parent, Device, (others => <>), Q.Legacy, Result);
      Require (Result.Kind = R.Success, "queue setup");
      B.Create (Owner, Parent, Size, B.Read_Write, Result);
      Require (Result.Kind = R.Success, "buffer setup");
      Load (B.Borrow (Owner), Pattern (0)'Address, Size);
   end Setup;

   function Device_Bytes (Owner : CL.Mem) return B.Byte_Array is
      Result : B.Byte_Array (0 .. Size - 1) := [others => 0];
   begin
      Snapshot (Owner, Result (0)'Address, Size);
      return Result;
   end Device_Bytes;

   procedure Close_All (Parent : in out C.Context; Queue : in out Q.Command_Queue; Owner : in out B.Buffer) is
      Result : R.Outcome;
   begin
      if B.Is_Open (Owner) then
         B.Close (Owner, Result);
         Require (Result.Kind = R.Success, "buffer close");
      end if;
      if Q.Is_Open (Queue) then
         Q.Close (Queue, Result);
         Require (Result.Kind = R.Success, "queue close");
      end if;
      C.Close (Parent, Result);
      Require (Result.Kind = R.Success, "context close");
   end Close_All;

   procedure Forgive (Item : CL.Mem; Queue : CL.Command_Queue := CL.Null_Command_Queue) with Import, Convention => C, External_Name => "fixture_forgive";

   function Has (Status : R.Runtime_Status; Code : CL.Int) return Boolean is
     (Status.Present and then Status.Code = Code);

   function Native_Flags (Mode : M.Map_Mode) return CL.Map_Flags is
     (case Mode is
         when M.Read_Only => CL.Map_Read, when M.Write_Only => CL.Map_Write,
         when M.Read_Write => CL.Map_Read or CL.Map_Write,
         when M.Write_Invalidate => CL.Map_Write_Invalidate_Region);

   procedure Map_Ok (Region : in out M.Mapped_Region; Queue : Q.Command_Queue; Owner : B.Buffer;
                     Offset, Length : D.Byte_Count; Mode : M.Map_Mode;
                     Budget : M.Limits := M.Default_Limits) is
      Result : M.Map_Result;
   begin
      Expect_Map (Q.Borrow (Queue), B.Borrow (Owner), Native_Flags (Mode), CL.Size_T (Offset), CL.Size_T (Length));
      M.Map (Region, Queue, Owner, Offset, Length, Mode, Result, Budget);
      Require (Result.State = M.Mapped and then Result.Rejected_At = M.Dispatched and then
               Plain (Result.Validation, R.Success) and then Same (Result.Memory_Retain, R.Success, CL.Success)
               and then Same (Result.Queue_Retain, R.Success, CL.Success) and then Has (Result.Map_Status, CL.Success)
               and then not Result.Memory_Rollback.Status.Present and then not Result.Queue_Rollback.Status.Present
               and then Result.Region = M.Mapped, "successful map result " & Result.State'Image);
      Require (M.Is_Mapped (Region) and then M.Length (Region) = Length and then M.Access_Mode (Region) = Mode,
               "mapped region inspection");
      Require (Memory_Refs (B.Borrow (Owner)) = 2 and then Queue_Refs (Q.Borrow (Queue)) = 2,
               "independent references held while mapped");
   end Map_Ok;

   procedure Unmap_Ok (Region : in out M.Mapped_Region) is
      Unmapped : M.Unmap_Result;
      Completion : M.Synchronization_Result;
   begin
      Expect_Unmap;
      M.Unmap (Region, Unmapped);
      Require (Unmapped.State = M.Accepted and then Same (Unmapped.Enqueue, R.Success, CL.Success) and then
               Unmapped.Region = M.Unmap_Pending and then not M.Is_Mapped (Region) and then M.Length (Region) = 0,
               "accepted unmap");
      M.Synchronize (Region, Completion);
      Require (Completion.Finished and then Same (Completion.Finish, R.Success, CL.Success) and then
               Completion.Queried and then Same (Completion.Query, R.Success, CL.Success) and then
               Has (Completion.Command, CL.Complete) and then Plain (Completion.Result, R.Success) and then
               Completion.Region = M.Unmapped, "completed unmap " & Completion.Region'Image);
   end Unmap_Ok;

   procedure Close_Ok (Region : in out M.Mapped_Region) is
      Cleanup : M.Cleanup_Result;
   begin
      M.Close (Region, Cleanup);
      Require (Plain (Cleanup.Result, R.Success) and then Cleanup.Region = M.Empty and then
               not Cleanup.Memory_Abandoned and then Same (Cleanup.Memory_Release, R.Success, CL.Success) and then
               Same (Cleanup.Queue_Release, R.Success, CL.Success), "clean region close");
      Require (M.State (Region) = M.Empty and then not M.Status (Region).Memory_Retained and then
               not M.Status (Region).Queue_Retained and then not M.Status (Region).Event_Owned, "empty after close");
   end Close_Ok;

   procedure Rejected (Result : M.Map_Result; Step : M.Map_Step; Kind : R.Outcome_Kind := R.Invalid_Argument;
                       Code : CL.Int := CL.Success) is
   begin
      Require (Result.State = M.Not_Submitted and then Result.Rejected_At = Step and then
               (if Code = CL.Success then Plain (Result.Validation, Kind) else Same (Result.Validation, Kind, Code))
               and then not Result.Map_Status.Present and then not Result.Memory_Retain.Status.Present and then
               not Result.Queue_Retain.Status.Present,
               "rejection " & Result.Rejected_At'Image & " " & Result.Validation.Kind'Image & " expected " &
               Step'Image & " " & Kind'Image);
   end Rejected;

   --  Read-only, write-only, read/write and write-invalidate mappings, with
   --  exact bytes, sentinels and the permission matrix of Read and Write.
   procedure Modes is
      Parent : C.Context;
      Queue : Q.Command_Queue;
      Owner : B.Buffer;
      Region : M.Mapped_Region;
      Result : R.Outcome;
      Probe : B.Byte_Array (100 .. 107) := [others => 16#11#];
      Update : constant B.Byte_Array (-3 .. 2) := [16#F0#, 16#F1#, 16#F2#, 16#F3#, 16#F4#, 16#F5#];
      Expected : B.Byte_Array (0 .. Size - 1);
   begin
      Setup (Parent, Queue, Owner);
      Map_Ok (Region, Queue, Owner, 9, 20, M.Read_Only);
      M.Read (Region, 0, Probe, Result);
      Require (Plain (Result, R.Success) and then Probe = Pattern (9 .. 16), "read-only exact bytes");
      M.Read (Region, 12, Probe, Result);
      Require (Plain (Result, R.Success) and then Probe = Pattern (21 .. 28), "read-only region end");
      M.Write (Region, 0, Update, Result);
      Require (Plain (Result, R.Invalid_Argument), "write refused on a read-only mapping");
      Require (Map_Count (B.Borrow (Owner)) = 1, "native map count while mapped");
      Unmap_Ok (Region);
      Require (Map_Count (B.Borrow (Owner)) = 0 and then Device_Bytes (B.Borrow (Owner)) = Pattern,
               "read-only unmap leaves the buffer unchanged");
      Close_Ok (Region);
      Step ("read-only mapping: exact bytes, write refused, native map count 1 then 0");

      Map_Ok (Region, Queue, Owner, 30, 12, M.Write_Only);
      M.Read (Region, 0, Probe, Result);
      Require (Plain (Result, R.Invalid_Argument) and then Probe = Pattern (21 .. 28),
               "read refused on a write-only mapping; destination unchanged");
      M.Write (Region, 6, Update, Result);
      Require (Plain (Result, R.Success), "write-only write");
      Unmap_Ok (Region);
      Expected := Pattern;
      Expected (36 .. 41) := Update;
      Require (Device_Bytes (B.Borrow (Owner)) = Expected, "write-only bytes and untouched sentinels");
      Close_Ok (Region);
      Step ("write-only mapping: read refused, written bytes reach the buffer, sentinels preserved");

      Map_Ok (Region, Queue, Owner, 0, Size, M.Read_Write);
      M.Read (Region, 36, Probe (100 .. 105), Result);
      Require (Plain (Result, R.Success) and then Probe (100 .. 105) = Update, "read/write sees prior bytes");
      M.Write (Region, 58, Update, Result);
      Require (Plain (Result, R.Success), "read/write write at the end");
      M.Read (Region, 58, Probe (100 .. 105), Result);
      Require (Plain (Result, R.Success) and then Probe (100 .. 105) = Update, "read/write read-back");
      Unmap_Ok (Region);
      Expected (58 .. 63) := Update;
      Require (Device_Bytes (B.Borrow (Owner)) = Expected, "read/write whole-buffer result");
      Close_Ok (Region);
      Step ("read/write mapping of the whole buffer: read-back and exact device bytes");

      Map_Ok (Region, Queue, Owner, 16, 6, M.Write_Invalidate);
      M.Read (Region, 0, Probe (100 .. 105), Result);
      Require (Plain (Result, R.Invalid_Argument), "read refused on a write-invalidate mapping");
      M.Write (Region, 0, Update, Result);
      Require (Plain (Result, R.Success), "write-invalidate full overwrite");
      Unmap_Ok (Region);
      Expected (16 .. 21) := Update;
      Require (Device_Bytes (B.Borrow (Owner)) = Expected, "write-invalidate bytes and sentinels");
      Close_Ok (Region);
      Close_All (Parent, Queue, Owner);
      Pass ("write-invalidate mapping: read refused, overwrite reaches the buffer, sentinels preserved");
   end Modes;

   --  Host access bounds and the per-call access limit; no native call.
   procedure Access_Bounds is
      Parent : C.Context;
      Queue : Q.Command_Queue;
      Owner : B.Buffer;
      Region : M.Mapped_Region;
      Result : R.Outcome;
      Four : B.Byte_Array (1 .. 4) := [others => 16#22#];
      None : B.Byte_Array (1 .. 0);
      Budget : constant M.Limits := (Max_Access_Bytes => 3, others => <>);
   begin
      Setup (Parent, Queue, Owner);
      Map_Ok (Region, Queue, Owner, 8, 10, M.Read_Write, Budget);
      for Offset of Offsets'(8, 9, 10, 11, D.Byte_Count'Last) loop
         begin
            M.Read (Region, Offset, Four (1 .. 3), Result);
            Require (Plain (Result, R.Invalid_Argument) and then Four = [1 .. 4 => 16#22#],
                     "out-of-range read rejected without change");
            M.Write (Region, Offset, Four (1 .. 3), Result);
            Require (Plain (Result, R.Invalid_Argument), "out-of-range write rejected");
         exception
            when Constraint_Error =>
               Require (False, "out-of-range access raised instead of being rejected at" & Offset'Image);
         end;
      end loop;
      M.Read (Region, 0, None, Result);
      Require (Plain (Result, R.Invalid_Argument), "empty read rejected");
      M.Write (Region, 0, None, Result);
      Require (Plain (Result, R.Invalid_Argument), "empty write rejected");
      M.Read (Region, 0, Four, Result);
      Require (Plain (Result, R.Resource_Limit) and then Four = [1 .. 4 => 16#22#], "access limit read");
      M.Write (Region, 0, Four, Result);
      Require (Plain (Result, R.Resource_Limit), "access limit write");
      M.Read (Region, 7, Four (1 .. 3), Result);
      Require (Plain (Result, R.Success) and then Four (1 .. 3) = Pattern (15 .. 17), "exact last bytes");
      Unmap_Ok (Region);
      M.Read (Region, 0, Four (1 .. 1), Result);
      Require (Plain (Result, R.Invalid_Argument), "read refused after unmap");
      Close_Ok (Region);
      M.Write (Region, 0, Four (1 .. 1), Result);
      Require (Plain (Result, R.Invalid_Argument), "write refused on an empty region");
      Close_All (Parent, Queue, Owner);
      Pass ("bounded host access: out of range, wrapping offset, empty, limit, unmapped and empty owner");
   end Access_Bounds;

   --  Local rejections, each before any retain or native map, in order.
   procedure Rejections is
      Parent, Other_Parent : C.Context;
      Queue, Other_Queue : Q.Command_Queue;
      Owner, Other_Owner, Closed : B.Buffer;
      Region, Busy : M.Mapped_Region;
      Result : M.Map_Result;
      Closed_Queue : Q.Command_Queue;
      Huge : constant D.Byte_Count := D.Byte_Count'Last;
   begin
      Setup (Parent, Queue, Owner);
      Setup (Other_Parent, Other_Queue, Other_Owner);
      M.Map (Region, Closed_Queue, Owner, 0, 4, M.Read_Only, Result);
      Rejected (Result, M.Owners);
      M.Map (Region, Queue, Closed, 0, 4, M.Read_Only, Result);
      Rejected (Result, M.Owners);
      for Mask of Flag_Masks'(0, CL.Map_Read or CL.Map_Write_Invalidate_Region,
                              CL.Map_Write or CL.Map_Write_Invalidate_Region,
                              CL.Map_Read or CL.Map_Write or CL.Map_Write_Invalidate_Region, 8,
                              CL.Map_Read or 16#8000_0000_0000_0000#) loop
         M.Map (Region, Queue, Owner, 0, 4, Mask, Result);
         Rejected (Result, M.Flags);
      end loop;
      Step ("closed queue and buffer owners, and six invalid flag combinations, rejected before native calls");

      M.Map (Region, Queue, Owner, 0, 0, M.Read_Only, Result);
      Rejected (Result, M.Zero_Length);
      M.Map (Region, Queue, Owner, 0, Huge, M.Read_Only, Result);
      Rejected (Result, M.Representation, R.Resource_Limit);
      M.Map (Region, Queue, Owner, 0, 65, M.Read_Only, Result, (Max_Map_Bytes => 64, others => <>));
      Rejected (Result, M.Map_Limit, R.Resource_Limit);
      M.Map (Region, Queue, Owner, 0, 1, M.Read_Only, Result, (Max_Map_Bytes => 0, others => <>));
      Rejected (Result, M.Map_Limit, R.Resource_Limit);
      M.Map (Region, Queue, Owner, 4, Huge - 3, M.Read_Only, Result);
      Rejected (Result, M.Representation, R.Resource_Limit);
      for Pair of Ranges'([0, 65], [1, 64], [64, 1], [65, 1], [60, 5], [Huge - 2, 4]) loop
         M.Map (Region, Queue, Owner, Pair (1), Pair (2), M.Read_Only, Result);
         Rejected (Result, M.Buffer_Range);
      end loop;
      Require (Map_Calls = 0, "no native map for any rejection");
      Step ("zero length, two host-unrepresentable lengths, two map limits, six out-of-range or wrapping ranges");

      Fail_Info (B.Borrow (Owner), CL.Mem_Size, CL.Out_Of_Resources);
      M.Map (Region, Queue, Owner, 0, 4, M.Read_Only, Result);
      Rejected (Result, M.Buffer_Range, R.Runtime_Failure, CL.Out_Of_Resources);
      Fail_Queue_Info (Q.Borrow (Queue), CL.Queue_Context, CL.Invalid_Command_Queue);
      M.Map (Region, Queue, Owner, 0, 4, M.Read_Only, Result);
      Rejected (Result, M.Queue_Context, R.Runtime_Failure, CL.Invalid_Command_Queue);
      Fail_Info (B.Borrow (Owner), CL.Mem_Context, CL.Invalid_Mem_Object);
      M.Map (Region, Queue, Owner, 0, 4, M.Read_Only, Result);
      Rejected (Result, M.Buffer_Context, R.Runtime_Failure, CL.Invalid_Mem_Object);
      M.Map (Region, Queue, Other_Owner, 0, 4, M.Read_Only, Result);
      Rejected (Result, M.Buffer_Context);
      M.Map (Region, Other_Queue, Owner, 0, 4, M.Read_Only, Result);
      Rejected (Result, M.Buffer_Context);
      Step ("exact native metadata failures preserved, and context mismatch in both directions");

      Map_Ok (Busy, Queue, Owner, 0, 8, M.Read_Only);
      M.Map (Busy, Queue, Owner, 8, 8, M.Read_Only, Result);
      Rejected (Result, M.Destination);
      Require (Result.Region = M.Mapped and then M.Is_Mapped (Busy) and then M.Length (Busy) = 8 and then
               Map_Calls = 1, "occupied region unchanged");
      Unmap_Ok (Busy);
      M.Map (Busy, Queue, Owner, 8, 8, M.Read_Only, Result);
      Rejected (Result, M.Destination);
      Close_Ok (Busy);
      Require (Memory_Refs (B.Borrow (Owner)) = 1 and then Queue_Refs (Q.Borrow (Queue)) = 1 and then
               Unmap_Calls = 1, "no references acquired by rejected maps");
      Close_All (Parent, Queue, Owner);
      Close_All (Other_Parent, Other_Queue, Other_Owner);
      Pass ("mapping into an occupied (Mapped or Unmapped) owner is rejected without native calls");
   end Rejections;

   --  Retain-before-use, failed retain rollback, map failures and
   --  contradictory native map responses.
   procedure Acquisition is
      Parent : C.Context;
      Queue : Q.Command_Queue;
      Owner : B.Buffer;
      Region : M.Mapped_Region;
      Result : M.Map_Result;
      Cleanup : M.Cleanup_Result;
      Mem : CL.Mem;
      Que : CL.Command_Queue;
   begin
      Setup (Parent, Queue, Owner);
      Mem := B.Borrow (Owner);
      Que := Q.Borrow (Queue);
      Retain_Failures (CL.Out_Of_Host_Memory, CL.Success);
      M.Map (Region, Queue, Owner, 0, 8, M.Read_Only, Result);
      Require (Result.State = M.Retain_Failed and then Result.Rejected_At = M.Memory_Reference and then
               Same (Result.Memory_Retain, R.Runtime_Failure, CL.Out_Of_Host_Memory) and then
               not Result.Queue_Retain.Status.Present and then not Result.Memory_Rollback.Status.Present and then
               Result.Region = M.Empty and then Map_Calls = 0, "buffer retain failure");
      Retain_Failures (CL.Success, CL.Out_Of_Resources);
      M.Map (Region, Queue, Owner, 0, 8, M.Read_Only, Result);
      Require (Result.State = M.Retain_Failed and then Result.Rejected_At = M.Queue_Reference and then
               Same (Result.Queue_Retain, R.Runtime_Failure, CL.Out_Of_Resources) and then
               Same (Result.Memory_Rollback, R.Success, CL.Success) and then
               not Result.Queue_Rollback.Status.Present and then Result.Region = M.Empty and then Map_Calls = 0 and then
               Memory_Refs (Mem) = 1 and then Queue_Refs (Que) = 1, "queue retain failure rolls back the buffer");
      Retain_Failures (CL.Success, CL.Out_Of_Resources);
      Release_Failures (CL.Invalid_Mem_Object, CL.Success, CL.Success);
      M.Map (Region, Queue, Owner, 0, 8, M.Read_Only, Result);
      Require (Result.State = M.Retain_Failed and then
               Same (Result.Memory_Rollback, R.Runtime_Failure, CL.Invalid_Mem_Object) and then
               Result.Region = M.Cleanup_Debt and then M.Status (Region).Memory_Retained and then
               not M.Status (Region).Queue_Retained, "failed rollback leaves exactly the buffer reference");
      M.Close (Region, Cleanup);
      Require (Plain (Cleanup.Result, R.Success) and then Same (Cleanup.Memory_Release, R.Success, CL.Success)
               and then not Cleanup.Queue_Release.Status.Present and then M.State (Region) = M.Empty and then
               Memory_Refs (Mem) = 1, "rollback debt retried by Close");
      Step ("retain before use: buffer and queue retain failures, rollback and rollback-failure recovery");

      for Code of Codes'(CL.Map_Failure, CL.Invalid_Operation, CL.Mem_Object_Allocation_Failure,
                         CL.Out_Of_Host_Memory, CL.Exec_Status_Error_For_Events_In_Wait_List) loop
         Expect_Map (Que, Mem, CL.Map_Write, 4, 8, Mode => 1, Code => Code);
         M.Map (Region, Queue, Owner, 4, 8, M.Write_Only, Result);
         Require (Result.State = M.Map_Failed and then Has (Result.Map_Status, Code) and then
                  Same (Result.Memory_Rollback, R.Success, CL.Success) and then
                  Same (Result.Queue_Rollback, R.Success, CL.Success) and then Result.Region = M.Empty and then
                  Memory_Refs (Mem) = 1 and then Queue_Refs (Que) = 1, "map failure" & Code'Image);
      end loop;
      Step ("five native map failures: exact status, null address, both references rolled back");

      for Mode of Modes_Of'(2, 3, 4) loop
         Expect_Map (Que, Mem, CL.Map_Read or CL.Map_Write, 0, 16, Mode => Mode, Code => CL.Invalid_Value);
         M.Map (Region, Queue, Owner, 0, 16, M.Read_Write, Result);
         Require (Result.State = M.Inconsistent and then Result.Region = M.Failed and then
                  (if Mode = 4 then not Result.Map_Status.Present
                   elsif Mode = 2 then Has (Result.Map_Status, CL.Success)
                   else Has (Result.Map_Status, CL.Invalid_Value)) and then
                  not M.Is_Mapped (Region) and then M.Length (Region) = 0 and then
                  M.Status (Region).Mapping_Unknown, "contradictory map" & Mode'Image);
         declare
            Probe : B.Byte_Array (1 .. 4) := [others => 0];
            Outcome : R.Outcome;
         begin
            M.Read (Region, 0, Probe, Outcome);
            Require (Plain (Outcome, R.Invalid_Argument), "no host access after a contradictory map");
         end;
         M.Close (Region, Cleanup);
         Require (Plain (Cleanup.Result, R.Success) and then Cleanup.Memory_Abandoned and then
                  not Cleanup.Memory_Release.Status.Present and then Same (Cleanup.Queue_Release, R.Success, CL.Success)
                  and then Memory_Refs (Mem) = 2 and then Queue_Refs (Que) = 1, "buffer abandoned, not released");
         Forgive (Mem);
      end loop;
      Close_All (Parent, Queue, Owner);
      Pass ("success with null, failure with an address, unwritten status: never adopted; buffer abandoned");
   end Acquisition;

   --  The region outlives explicit closure and finalization of its parents.
   procedure Lifetime is
      Parent : C.Context;
      Queue : Q.Command_Queue;
      Owner : B.Buffer;
      Region : M.Mapped_Region;
      Outcome : R.Outcome;
      Probe : B.Byte_Array (0 .. 3) := [others => 0];
      Mem : CL.Mem;
      Que : CL.Command_Queue;
      Update : constant B.Byte_Array (1 .. 4) := [16#D0#, 16#D1#, 16#D2#, 16#D3#];
   begin
      Setup (Parent, Queue, Owner);
      Mem := B.Borrow (Owner);
      Que := Q.Borrow (Queue);
      Map_Ok (Region, Queue, Owner, 20, 8, M.Read_Write);
      B.Close (Owner, Outcome);
      Require (Outcome.Kind = R.Success and then not B.Is_Open (Owner), "original buffer owner closed");
      Q.Close (Queue, Outcome);
      Require (Outcome.Kind = R.Success, "original queue owner closed");
      C.Close (Parent, Outcome);
      Require (Outcome.Kind = R.Success, "original context owner closed");
      Require (Memory_Refs (Mem) = 1 and then Queue_Refs (Que) = 1, "only the region's references remain");
      M.Read (Region, 0, Probe, Outcome);
      Require (Plain (Outcome, R.Success) and then Probe = Pattern (20 .. 23), "read after parents closed");
      M.Write (Region, 4, Update, Outcome);
      Require (Plain (Outcome, R.Success), "write after parents closed");
      Unmap_Ok (Region);
      Require (Device_Bytes (Mem) (24 .. 27) = Update and then Device_Bytes (Mem) (20 .. 23) = Pattern (20 .. 23),
               "unmap after parents closed reaches the buffer");
      Close_Ok (Region);
      Require (Memory_Refs (Mem) = 0 and then Queue_Refs (Que) = 0, "last references released by the region");
      Step ("region survives explicit closure of the buffer, queue and context owners");

      declare
         Outer : M.Mapped_Region;
      begin
         declare
            Scope_Parent : C.Context;
            Scope_Queue : Q.Command_Queue;
            Scope_Owner : B.Buffer;
         begin
            Setup (Scope_Parent, Scope_Queue, Scope_Owner);
            Mem := B.Borrow (Scope_Owner);
            Que := Q.Borrow (Scope_Queue);
            Map_Ok (Outer, Scope_Queue, Scope_Owner, 0, 4, M.Write_Only);
         end;  --  The three Ada parents finalize here.
         Require (Memory_Refs (Mem) = 1 and then Queue_Refs (Que) = 1, "region references after parent finalization");
         M.Write (Outer, 0, Update, Outcome);
         Require (Plain (Outcome, R.Success), "write after parent finalization");
         Unmap_Ok (Outer);
         Require (Device_Bytes (Mem) (0 .. 3) = Update, "unmap after parent finalization");
         Close_Ok (Outer);
      end;
      Pass ("region survives scope finalization of the buffer, queue and context owners");
   end Lifetime;

   --  Unmap acceptance, rejection, unresolved completion and recovery.
   procedure Unmapping is
      Parent : C.Context;
      Queue : Q.Command_Queue;
      Owner : B.Buffer;
      Region : M.Mapped_Region;
      Unmapped : M.Unmap_Result;
      Sync : M.Synchronization_Result;
      Cleanup : M.Cleanup_Result;
      Outcome : R.Outcome;
      Probe : B.Byte_Array (1 .. 2) := [others => 0];
      Mem : CL.Mem;
   begin
      Setup (Parent, Queue, Owner);
      Mem := B.Borrow (Owner);
      Map_Ok (Region, Queue, Owner, 0, 8, M.Write_Only);
      Expect_Unmap (Mode => 1, Code => CL.Out_Of_Resources);
      M.Unmap (Region, Unmapped);
      Require (Unmapped.State = M.Enqueue_Failed and then Same (Unmapped.Enqueue, R.Runtime_Failure, CL.Out_Of_Resources)
               and then Unmapped.Region = M.Mapped and then M.Is_Mapped (Region), "rejected unmap stays mapped");
      M.Write (Region, 0, Probe, Outcome);
      Require (Plain (Outcome, R.Success), "host access continues after a rejected unmap");
      M.Close (Region, Cleanup);
      Require (Plain (Cleanup.Result, R.Invalid_Argument) and then Cleanup.Region = M.Mapped, "Close refuses Mapped");
      Unmap_Ok (Region);
      M.Unmap (Region, Unmapped);
      Require (Unmapped.State = M.Not_Submitted and then not Unmapped.Enqueue.Status.Present and then
               New_Unmaps = 2, "no second submission after acceptance");
      Close_Ok (Region);
      Step ("rejected unmap: exact status, still Mapped, explicit retry accepted; never resubmitted afterwards");

      Map_Ok (Region, Queue, Owner, 0, 8, M.Read_Write);
      Expect_Unmap;
      M.Unmap (Region, Unmapped);
      Require (Unmapped.State = M.Accepted and then M.State (Region) = M.Unmap_Pending, "accepted unmap pending");
      M.Read (Region, 0, Probe, Outcome);
      Require (Plain (Outcome, R.Invalid_Argument), "read refused after acceptance");
      M.Write (Region, 0, Probe, Outcome);
      Require (Plain (Outcome, R.Invalid_Argument), "write refused after acceptance");
      M.Unmap (Region, Unmapped);
      Require (Unmapped.State = M.Not_Submitted, "pending unmap never resubmitted");
      M.Close (Region, Cleanup);
      Require (Plain (Cleanup.Result, R.Invalid_Argument) and then Cleanup.Region = M.Unmap_Pending and then
               not Cleanup.Memory_Release.Status.Present and then Memory_Refs (Mem) = 2,
               "Close refuses an unresolved unmap");
      Finish_Code (CL.Out_Of_Host_Memory);
      M.Synchronize (Region, Sync);
      Require (Sync.Finished and then Same (Sync.Finish, R.Runtime_Failure, CL.Out_Of_Host_Memory) and then
               not Sync.Queried and then Same (Sync.Result, R.Runtime_Failure, CL.Out_Of_Host_Memory) and then
               Sync.Region = M.Unmap_Pending, "failed Finish keeps the unmap pending");
      Event_Query (CL.Invalid_Event);
      M.Synchronize (Region, Sync);
      Require (Same (Sync.Finish, R.Success, CL.Success) and then Sync.Queried and then
               Same (Sync.Query, R.Runtime_Failure, CL.Invalid_Event) and then not Sync.Command.Present and then
               Sync.Region = M.Unmap_Pending, "failed status query keeps the unmap pending");
      M.Synchronize (Region, Sync);
      Require (Has (Sync.Command, CL.Complete) and then Sync.Region = M.Unmapped and then New_Unmaps = 1,
               "explicit recovery completes the unmap without resubmission");
      Close_Ok (Region);
      Close_All (Parent, Queue, Owner);
      Pass ("accepted unmap: host access ends; unrelated Finish and query failures recovered explicitly");
   end Unmapping;

   --  Failed unmap command, nonterminal status after Finish, accepted
   --  without event, failed with an unexpected event: never success.
   procedure Unresolved is
      Parent : C.Context;
      Queue : Q.Command_Queue;
      Owner : B.Buffer;
      Region : M.Mapped_Region;
      Unmapped : M.Unmap_Result;
      Sync : M.Synchronization_Result;
      Cleanup : M.Cleanup_Result;
      Outcome : R.Outcome;
      Probe : B.Byte_Array (1 .. 2) := [others => 0];
      Mem : CL.Mem;
      Que : CL.Command_Queue;
   begin
      Setup (Parent, Queue, Owner);
      Mem := B.Borrow (Owner);
      Que := Q.Borrow (Queue);
      for Status of Codes'(CL.Out_Of_Resources, CL.Running) loop
         Map_Ok (Region, Queue, Owner, 0, 8, M.Write_Only);
         Expect_Unmap;
         Unmap_Outcome (Status);
         M.Unmap (Region, Unmapped);
         M.Synchronize (Region, Sync);
         Require (Same (Sync.Finish, R.Success, CL.Success) and then Has (Sync.Command, Status) and then
                  Sync.Result.Kind = (if Status < 0 then R.Runtime_Failure else R.Inconsistent_Response) and then
                  Sync.Region = M.Failed and then M.Status (Region).Mapping_Unknown and then
                  Device_Bytes (Mem) = Pattern, "unresolved unmap" & Status'Image);
         M.Synchronize (Region, Sync);
         Require (not Sync.Finished and then Plain (Sync.Result, R.Invalid_Argument), "no resynchronization of Failed");
         M.Close (Region, Cleanup);
         Require (Plain (Cleanup.Result, R.Success) and then Cleanup.Memory_Abandoned and then
                  Same (Cleanup.Event_Release, R.Success, CL.Success) and then
                  Same (Cleanup.Queue_Release, R.Success, CL.Success) and then Memory_Refs (Mem) = 2,
                  "failed unmap: buffer abandoned, event and queue released");
         Forgive (Mem);
      end loop;
      Step ("failed unmap command and nonterminal status after Finish: Failed, never Unmapped; buffer abandoned");

      Map_Ok (Region, Queue, Owner, 0, 8, M.Read_Only);
      Expect_Unmap (Mode => 2);
      M.Unmap (Region, Unmapped);
      Require (Unmapped.State = M.Inconsistent and then Same (Unmapped.Enqueue, R.Inconsistent_Response, CL.Success)
               and then Unmapped.Region = M.Unmap_Pending and then not M.Status (Region).Event_Owned,
               "accepted without event");
      M.Read (Region, 0, Probe, Outcome);
      Require (Plain (Outcome, R.Invalid_Argument), "no access after event-less acceptance");
      M.Synchronize (Region, Sync);
      Require (Same (Sync.Finish, R.Success, CL.Success) and then not Sync.Queried and then
               Plain (Sync.Result, R.Inconsistent_Response) and then Sync.Region = M.Failed,
               "missing completion information is not success");
      M.Close (Region, Cleanup);
      Require (Cleanup.Memory_Abandoned and then Plain (Cleanup.Result, R.Success), "event-less unmap abandoned");
      Forgive (Mem);
      Step ("unmap accepted without an event: completion unprovable, Failed, buffer abandoned");

      Map_Ok (Region, Queue, Owner, 0, 8, M.Read_Write);
      Expect_Unmap (Mode => 3, Code => CL.Invalid_Value);
      M.Unmap (Region, Unmapped);
      Require (Unmapped.State = M.Inconsistent and then Same (Unmapped.Enqueue, R.Inconsistent_Response, CL.Invalid_Value)
               and then Unmapped.Region = M.Unmap_Pending and then not M.Status (Region).Event_Owned,
               "failed unmap with an unexpected event is never adopted");
      M.Write (Region, 0, Probe, Outcome);
      Require (Plain (Outcome, R.Invalid_Argument), "no access after a contradictory unmap");
      M.Synchronize (Region, Sync);
      Require (Sync.Region = M.Failed, "contradictory unmap is Failed after Finish");
      M.Close (Region, Cleanup);
      Require (Cleanup.Memory_Abandoned and then not Cleanup.Event_Release.Status.Present, "foreign event untouched");
      Forgive (Mem);
      Close_All (Parent, Queue, Owner);
      Require (Queue_Refs (Que) = 0, "queue released by every region");
      Pass ("unmap failure that writes an event: event never adopted or released; Failed; buffer abandoned");
   end Unresolved;

   --  Release failures keep exactly the failed reference as retryable debt.
   procedure Release_Debt is
      Parent : C.Context;
      Queue : Q.Command_Queue;
      Owner : B.Buffer;
      Region : M.Mapped_Region;
      Cleanup : M.Cleanup_Result;
      Mem : CL.Mem;
      Que : CL.Command_Queue;
   begin
      Setup (Parent, Queue, Owner);
      Mem := B.Borrow (Owner);
      Que := Q.Borrow (Queue);
      Map_Ok (Region, Queue, Owner, 0, 8, M.Read_Only);
      Unmap_Ok (Region);
      Release_Failures (CL.Out_Of_Resources, CL.Out_Of_Host_Memory, CL.Invalid_Event);
      M.Close (Region, Cleanup);
      Require (Same (Cleanup.Result, R.Runtime_Failure, CL.Invalid_Event) and then
               Same (Cleanup.Event_Release, R.Runtime_Failure, CL.Invalid_Event) and then
               Same (Cleanup.Memory_Release, R.Runtime_Failure, CL.Out_Of_Resources) and then
               Same (Cleanup.Queue_Release, R.Runtime_Failure, CL.Out_Of_Host_Memory) and then
               Cleanup.Region = M.Cleanup_Debt and then M.Status (Region).Event_Owned and then
               M.Status (Region).Memory_Retained and then M.Status (Region).Queue_Retained,
               "three release failures preserved as debt");
      Release_Failures (CL.Success, CL.Out_Of_Resources, CL.Success);
      M.Close (Region, Cleanup);
      Require (Same (Cleanup.Result, R.Runtime_Failure, CL.Out_Of_Resources) and then
               Same (Cleanup.Event_Release, R.Success, CL.Success) and then
               Same (Cleanup.Memory_Release, R.Success, CL.Success) and then Cleanup.Region = M.Cleanup_Debt and then
               not M.Status (Region).Event_Owned and then not M.Status (Region).Memory_Retained and then
               M.Status (Region).Queue_Retained and then Memory_Refs (Mem) = 1, "only the queue debt remains");
      M.Close (Region, Cleanup);
      Require (Plain (Cleanup.Result, R.Success) and then not Cleanup.Event_Release.Status.Present and then
               not Cleanup.Memory_Release.Status.Present and then Same (Cleanup.Queue_Release, R.Success, CL.Success)
               and then M.State (Region) = M.Empty and then Queue_Refs (Que) = 1, "debt retried exactly once each");
      Close_All (Parent, Queue, Owner);
      Pass ("release failures: exact statuses, per-reference debt, each reference released exactly once");
   end Release_Debt;

   --  Finalization: complete cleanup, unresolved abandonment, exceptions.
   procedure Finalization is
      Parent : C.Context;
      Queue : Q.Command_Queue;
      Owner : B.Buffer;
      Mem : CL.Mem;
      Que : CL.Command_Queue;
      Update : constant B.Byte_Array (1 .. 3) := [16#E1#, 16#E2#, 16#E3#];
      Outcome : R.Outcome;
   begin
      Setup (Parent, Queue, Owner);
      Mem := B.Borrow (Owner);
      Que := Q.Borrow (Queue);
      declare
         Region : M.Mapped_Region;
      begin
         Map_Ok (Region, Queue, Owner, 10, 3, M.Write_Only);
         M.Write (Region, 0, Update, Outcome);
         Require (Plain (Outcome, R.Success), "write before scope exit");
         Expect_Unmap;
      end;
      Require (New_Unmaps = 1 and then New_Finishes = 1 and then Memory_Refs (Mem) = 1 and then
               Queue_Refs (Que) = 1 and then Live_Events = 0 and then Device_Bytes (Mem) (10 .. 12) = Update,
               "finalization: one unmap, one Finish, every region reference released");
      Step ("scope exit of a Mapped region: single unmap, Finish, release; bytes reach the buffer");

      declare
         Region : M.Mapped_Region;
         Unmapped : M.Unmap_Result;
      begin
         Map_Ok (Region, Queue, Owner, 0, 4, M.Read_Only);
         Expect_Unmap;
         M.Unmap (Region, Unmapped);
         Finish_Code (CL.Out_Of_Resources);
      end;
      Require (New_Unmaps = 1 and then New_Finishes = 1 and then Memory_Refs (Mem) = 2 and then
               Queue_Refs (Que) = 2 and then Live_Events = 1, "unresolved finalization abandons every reference");
      Forgive (Mem, Que);
      Step ("scope exit with unresolved unmap after failed Finish: no resubmission, every reference abandoned");

      declare
         Region : M.Mapped_Region;
      begin
         Map_Ok (Region, Queue, Owner, 0, 4, M.Read_Write);
         Expect_Unmap (Mode => 1, Code => CL.Out_Of_Host_Memory);
      end;
      Require (New_Unmaps = 1 and then New_Finishes = 0 and then Memory_Refs (Mem) = 2 and then Queue_Refs (Que) = 2,
               "rejected unmap at scope exit abandons references without retry");
      Forgive (Mem, Que);
      Step ("scope exit with a rejected unmap: single attempt, no Finish, references abandoned");

      declare
         Region : M.Mapped_Region;
      begin
         Map_Ok (Region, Queue, Owner, 0, 4, M.Read_Write);
         Expect_Unmap;
         Finish_Raises;
      end;
      Require (New_Unmaps = 1 and then New_Finishes = 1 and then Memory_Refs (Mem) = 2 and then
               Queue_Refs (Que) = 2 and then Live_Events = 1, "exception contained; references abandoned");
      Forgive (Mem, Que);
      Close_All (Parent, Queue, Owner);
      Pass ("exception raised inside native Finish during finalization is contained; nothing released early");
   end Finalization;

   --  Two independent owners on separate tasks meet inside native map.
   procedure Concurrent is
      protected Meeting is
         procedure Arrive;
         entry Both_Ready;
         procedure Passed;
         function Completed return Natural;
      private
         Ready, Successes : Natural := 0;
      end Meeting;
      protected body Meeting is
         procedure Arrive is begin Ready := Ready + 1; end Arrive;
         entry Both_Ready when Ready = 2 is begin null; end Both_Ready;
         procedure Passed is begin Successes := Successes + 1; end Passed;
         function Completed return Natural is (Successes);
      end Meeting;
      task type Worker (Seed : B.Byte);
      task body Worker is
         Parent : C.Context;
         Queue : Q.Command_Queue;
         Owner : B.Buffer;
         Region : M.Mapped_Region;
         Outcome : R.Outcome;
         Mine : constant B.Byte_Array (1 .. 16) := [for I in 1 .. 16 => Seed + B.Byte (I)];
      begin
         Setup (Parent, Queue, Owner);
         Meeting.Arrive;
         Meeting.Both_Ready;
         Rendezvous;
         Map_Ok (Region, Queue, Owner, 8, 16, M.Write_Only);
         M.Write (Region, 0, Mine, Outcome);
         Require (Plain (Outcome, R.Success), "concurrent write");
         Unmap_Ok (Region);
         Close_Ok (Region);
         Require (Device_Bytes (B.Borrow (Owner)) (8 .. 23) = Mine and then
                  Device_Bytes (B.Borrow (Owner)) (0 .. 7) = Pattern (0 .. 7), "independent concurrent bytes");
         Close_All (Parent, Queue, Owner);
         Done;
         Meeting.Passed;
      exception
         when others =>
            Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, "concurrent worker failed");
      end Worker;
   begin
      declare
         Worker_A : Worker (17);
         Worker_B : Worker (101);
      begin
         null;
      end;
      Require (Meeting.Completed = 2, "concurrent workers did not pass");
      Scenarios := Scenarios + 1;
      Ada.Text_IO.Put_Line ("  ok:" & Scenarios'Image &
                            " two independent owners on separate tasks, meeting inside native map");
   end Concurrent;
begin
   Modes;
   Access_Bounds;
   Rejections;
   Acquisition;
   Lifetime;
   Unmapping;
   Unresolved;
   Release_Debt;
   Finalization;
   Concurrent;
   Ada.Text_IO.Put_Line ("PASS:" & Scenarios'Image & " deterministic mapped-region scenarios");
end Buffer_Map;
