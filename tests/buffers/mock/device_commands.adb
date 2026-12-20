--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with Interfaces.C;
with OpenCL.Buffers;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Raw;
with OpenCL.Results;
with System;

package body Device_Commands is
   package B renames OpenCL.Buffers;
   package Q renames OpenCL.Command_Queues;
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package CL renames OpenCL.Raw;
   package R renames OpenCL.Results;
   subtype U is Interfaces.C.unsigned;
   use type B.Byte, B.Byte_Array, B.Command_State, B.Command_Step, CL.Int, CL.Mem, CL.Size_T,
            D.Byte_Count, R.Outcome_Kind, U;

   procedure Expect_Create (Parent : CL.Context; Mask : CL.Mem_Flags; Size : CL.Size_T; Mode : U)
     with Import, Convention => C, External_Name => "fixture_create";
   procedure Expect_Release (Item : CL.Mem; Code : CL.Int := CL.Success)
     with Import, Convention => C, External_Name => "fixture_release";
   procedure Memory_State (Item : CL.Mem; Refs : U)
     with Import, Convention => C, External_Name => "fixture_memory";
   procedure Parent_State (Parent : CL.Context; Refs, Queues, Buffers : U)
     with Import, Convention => C, External_Name => "fixture_parent";
   procedure Expect_Memory_Info (Item : CL.Mem; Selector : CL.Mem_Info; Mode : U)
     with Import, Convention => C, External_Name => "fixture_info";
   procedure Expect_Queue_Info (Item : CL.Command_Queue; Selector : CL.Command_Queue_Info; Mode : U)
     with Import, Convention => C, External_Name => "fixture_info";
   procedure Expect_IO (Queue : CL.Command_Queue; Item : CL.Mem; Host : System.Address;
                        Offset, Length : CL.Size_T; Direction : U; Code : CL.Int)
     with Import, Convention => C, External_Name => "fixture_io";
   procedure Expect_Command (Queue : CL.Command_Queue; Source, Destination : CL.Mem;
                             Source_Offset, Destination_Offset, Length : CL.Size_T;
                             Pattern : System.Address; Width : CL.Size_T; Kind : U; Enqueue, Finish : CL.Int)
     with Import, Convention => C, External_Name => "fixture_command";
   function Applied return U with Import, Convention => C, External_Name => "fixture_command_applied";
   procedure Snapshot (Item : CL.Mem; Into : System.Address; Count : CL.Size_T)
     with Import, Convention => C, External_Name => "fixture_bytes";
   procedure Done with Import, Convention => C, External_Name => "fixture_done";
   procedure Rendezvous_Enqueue with Import, Convention => C, External_Name => "fixture_rendezvous_enqueue";

   Copy_Kind : constant U := 1;
   Fill_Kind : constant U := 2;
   Absent : constant R.Runtime_Status := (Present => False);
   Tiny : constant D.Limits := (Max_Information_Bytes => 1, others => <>);

   procedure Require (Condition : Boolean; Message : String) is
   begin
      if not Condition then
         Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, Message);
         raise Program_Error with Message;
      end if;
   end Require;

   function Same (Actual, Expected : R.Runtime_Status) return Boolean is
     (Actual.Present = Expected.Present and then (not Expected.Present or else Actual.Code = Expected.Code));

   function Image (Status : R.Runtime_Status) return String is
     (if Status.Present then Status.Code'Image else " absent");

   procedure Check
     (Result : B.Command_Result; State : B.Command_State; Step : B.Command_Step := B.No_Rejection;
      Kind : R.Outcome_Kind := R.Success; Status : R.Runtime_Status := Absent;
      Enqueue : R.Runtime_Status := Absent; Finish : R.Runtime_Status := Absent) is
   begin
      Require (Result.State = State, "command state " & Result.State'Image & " expected " & State'Image);
      Require (Result.Rejected_At = Step, "rejection step " & Result.Rejected_At'Image & " expected " & Step'Image);
      Require (Result.Validation.Kind = Kind and then Same (Result.Validation.Status, Status),
               "validation " & Result.Validation.Kind'Image & Image (Result.Validation.Status) &
               " expected " & Kind'Image & Image (Status));
      Require (Same (Result.Enqueue_Status, Enqueue),
               "enqueue status" & Image (Result.Enqueue_Status) & " expected" & Image (Enqueue));
      Require (Same (Result.Finish_Status, Finish),
               "finish status" & Image (Result.Finish_Status) & " expected" & Image (Finish));
   end Check;

   procedure Rejected (Result : B.Command_Result; Step : B.Command_Step;
                       Kind : R.Outcome_Kind := R.Invalid_Argument; Status : R.Runtime_Status := Absent) is
   begin
      Check (Result, B.Not_Enqueued, Step, Kind, Status);
      Require (Applied = 0, "rejected command changed device bytes");
   end Rejected;

   procedure Completed (Result : B.Command_Result) is
   begin
      Check (Result, B.Completed, Enqueue => (True, CL.Success), Finish => (True, CL.Success));
      Require (Applied = 1, "completed command was not applied natively");
   end Completed;


   type Bytes is array (Natural range <>) of B.Byte with Component_Size => 8;

   function View (Owner : B.Buffer; Count : Natural) return Bytes is
      Result : Bytes (0 .. Count - 1) := [others => 0];
   begin
      Snapshot (B.Borrow (Owner), Result (0)'Address, CL.Size_T (Count));
      return Result;
   end View;

   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;

   procedure Setup (Parent : in out C.Context; Queue : in out Q.Command_Queue) is
      Result : R.Outcome;
      Device : constant D.Device := D.Devices.Enumerate (Platforms.Value (1), D.Devices.CPU).Value (1);
   begin
      C.Create (Parent, Platforms.Value (1), D.Devices.CPU, Result);
      Require (Result.Kind = R.Success, "context setup");
      Q.Create (Queue, Parent, Device, (others => <>), Q.Legacy, Result);
      Require (Result.Kind = R.Success, "queue setup");
   end Setup;

   procedure Allocate (Owner : in out B.Buffer; Parent : C.Context; Size : D.Byte_Count) is
      Result : R.Outcome;
   begin
      Expect_Create (C.Borrow (Parent), CL.Mem_Read_Write, CL.Size_T (Size), 0);
      B.Create (Owner, Parent, Size, B.Read_Write, Result);
      Require (Result.Kind = R.Success, "buffer setup");
   end Allocate;

   procedure Load (Queue : Q.Command_Queue; Owner : B.Buffer; Data : aliased B.Byte_Array) is
      Result : R.Outcome;
   begin
      Expect_IO (Q.Borrow (Queue), B.Borrow (Owner), Data (Data'First)'Address, 0, Data'Length, 1, CL.Success);
      B.Write (Queue, Owner, 0, Data, Result);
      Require (Result.Kind = R.Success, "initial write");
   end Load;

   procedure Free (Owner : in out B.Buffer) is
      Result : R.Outcome;
   begin
      Expect_Release (B.Borrow (Owner));
      B.Close (Owner, Result);
      Require (Result.Kind = R.Success and then not B.Is_Open (Owner), "buffer release");
   end Free;

   function Pattern_Of (Width : Positive; Seed : B.Byte) return B.Byte_Array is
     [for I in 1 .. Width => Seed + B.Byte (I * 37 mod 256)];

   --  Independent expectation: repeat Pattern over [Offset, Offset + Length).
   function Filled (Before : Bytes; Pattern : B.Byte_Array; Offset, Length : Natural) return Bytes is
      Result : Bytes := Before;
   begin
      for I in 0 .. Length - 1 loop
         Result (Offset + I) := Pattern (Pattern'First + I mod Pattern'Length);
      end loop;
      return Result;
   end Filled;

   --  Independent expectation: copy Length bytes from Source.
   function Copied (Destination, Source : Bytes; Source_Offset, Destination_Offset, Length : Natural) return Bytes is
      Result : Bytes := Destination;
   begin
      for I in 0 .. Length - 1 loop
         Result (Destination_Offset + I) := Source (Source_Offset + I);
      end loop;
      return Result;
   end Copied;

   Size : constant := 512;
   type Width_List is array (Positive range <>) of Positive;
   Native_Widths : constant Width_List := [1, 2, 4, 8, 16, 32, 64, 128];
   type Code_List is array (Positive range <>) of CL.Int;
   Enqueue_Errors : constant Code_List :=
     [CL.Invalid_Value, CL.Out_Of_Resources, CL.Mem_Object_Allocation_Failure,
      CL.Invalid_Event_Wait_List, CL.Mem_Copy_Overlap, CL.Misaligned_Sub_Buffer_Offset];
   Finish_Errors : constant Code_List :=
     [CL.Out_Of_Resources, CL.Out_Of_Host_Memory, CL.Invalid_Command_Queue,
      CL.Exec_Status_Error_For_Events_In_Wait_List];

   --  Every native pattern size, at a nonzero aligned offset, with sentinels.
   procedure Fills (Scenarios : in out Natural) is
      Parent : C.Context;
      Queue : Q.Command_Queue;
      Owner : B.Buffer;
      Result : B.Command_Result;
      Initial : aliased constant B.Byte_Array := [for I in 0 .. Size - 1 => B.Byte ((I * 7 + 3) mod 256)];
   begin
      Setup (Parent, Queue);
      Allocate (Owner, Parent, Size);
      Load (Queue, Owner, Initial);
      for Width of Native_Widths loop
         declare
            Pattern : aliased constant B.Byte_Array := Pattern_Of (Width, B.Byte (Width));
            Offset : constant Natural := Width;
            Length : constant Natural := Width * (if Width >= 64 then 2 else 3);
            Expected : constant Bytes := Filled (View (Owner, Size), Pattern, Offset, Length);
         begin
            Expect_Command (Q.Borrow (Queue), CL.Null_Mem, B.Borrow (Owner), 0, CL.Size_T (Offset),
                            CL.Size_T (Length), Pattern (Pattern'First)'Address, CL.Size_T (Width), Fill_Kind,
                            CL.Success, CL.Success);
            B.Fill (Queue, Owner, Pattern, D.Byte_Count (Offset), D.Byte_Count (Length), Result);
            Completed (Result);
            Require (View (Owner, Size) = Expected, "fill bytes or sentinels for width" & Width'Image);
            Scenarios := Scenarios + 1;
         end;
      end loop;
      Memory_State (B.Borrow (Owner), 1);
      Free (Owner);
   end Fills;

   --  Copies between buffers and non-overlapping regions of one buffer.
   procedure Copies (Scenarios : in out Natural) is
      Parent : C.Context;
      Queue : Q.Command_Queue;
      First, Second : B.Buffer;
      Result : B.Command_Result;
      A : aliased constant B.Byte_Array := [for I in 0 .. 63 => B.Byte ((I * 11 + 5) mod 256)];
      Z : aliased constant B.Byte_Array := [for I in 0 .. 47 => B.Byte ((I * 13 + 200) mod 256)];

      procedure Copy (From, To : B.Buffer; Source_Offset, Destination_Offset, Length : Natural;
                      From_Size, To_Size : Natural) is
         Expected : constant Bytes :=
           Copied (View (To, To_Size), View (From, From_Size), Source_Offset, Destination_Offset, Length);
      begin
         Expect_Command (Q.Borrow (Queue), B.Borrow (From), B.Borrow (To), CL.Size_T (Source_Offset),
                         CL.Size_T (Destination_Offset), CL.Size_T (Length), System.Null_Address, 0, Copy_Kind,
                         CL.Success, CL.Success);
         B.Copy (Queue, From, To, D.Byte_Count (Source_Offset), D.Byte_Count (Destination_Offset),
                 D.Byte_Count (Length), Result);
         Completed (Result);
         Require (View (To, To_Size) = Expected, "copied bytes or destination sentinels");
         Scenarios := Scenarios + 1;
      end Copy;
   begin
      Setup (Parent, Queue);
      Allocate (First, Parent, 64);
      Allocate (Second, Parent, 48);
      Load (Queue, First, A);
      Load (Queue, Second, Z);
      Copy (First, Second, 5, 9, 17, 64, 48);                 --  Partial, nonzero offsets.
      Copy (Second, First, 0, 0, 48, 48, 64);                 --  Whole source.
      Copy (First, Second, 63, 47, 1, 64, 48);                --  Single byte at both ends.
      Copy (First, First, 0, 32, 32, 64, 64);                 --  Same owner, adjacent regions.
      Copy (First, First, 40, 10, 20, 64, 64);                --  Same owner, backwards.
      Memory_State (B.Borrow (First), 1);
      Memory_State (B.Borrow (Second), 1);
      Parent_State (C.Borrow (Parent), 1, 1, 2);
      Free (First);
      Free (Second);
   end Copies;


   --  Every local rejection leaves the destination untouched and makes no
   --  enqueue (the fixture aborts on an unexpected enqueue or Finish).
   procedure Rejections (Scenarios : in out Natural) is
      Parent, Foreign : C.Context;
      Queue, Other, Closed : Q.Command_Queue;
      First, Second, Huge, Alien, Empty : B.Buffer;
      Result : B.Command_Result;
      Four : aliased constant B.Byte_Array := [1, 2, 3, 4];
      Three : aliased constant B.Byte_Array := [1, 2, 3];
      Too_Wide : aliased constant B.Byte_Array := [1 .. 256 => 9];
      None : aliased constant B.Byte_Array := [1 .. 0 => 0];
      Max : constant D.Byte_Count := D.Byte_Count (CL.Size_T'Last);
      Before : Bytes (0 .. 63);

      procedure Pass is
      begin
         Require (View (First, 64) = Before, "rejected command modified bytes");
         Scenarios := Scenarios + 1;
      end Pass;
   begin
      Setup (Parent, Queue);
      Setup (Foreign, Other);
      Allocate (First, Parent, 64);
      Allocate (Second, Parent, 64);
      Allocate (Huge, Parent, Max);
      Allocate (Alien, Foreign, 64);
      Before := View (First, 64);

      --  Owners.
      B.Copy (Closed, First, Second, 0, 0, 4, Result); Rejected (Result, B.Owners); Pass;
      B.Copy (Queue, Empty, Second, 0, 0, 4, Result); Rejected (Result, B.Owners); Pass;
      B.Copy (Queue, First, Empty, 0, 0, 4, Result); Rejected (Result, B.Owners); Pass;
      B.Fill (Closed, First, Four, 0, 4, Result); Rejected (Result, B.Owners); Pass;
      B.Fill (Queue, Empty, Four, 0, 4, Result); Rejected (Result, B.Owners); Pass;

      --  Lengths and patterns.
      B.Copy (Queue, First, Second, 0, 0, 0, Result); Rejected (Result, B.Zero_Length); Pass;
      B.Fill (Queue, First, Four, 0, 0, Result); Rejected (Result, B.Zero_Length); Pass;
      B.Fill (Queue, First, None, 0, 4, Result); Rejected (Result, B.Pattern_Size); Pass;
      B.Fill (Queue, First, Three, 0, 3, Result); Rejected (Result, B.Pattern_Size); Pass;
      B.Fill (Queue, First, Too_Wide, 0, 256, Result); Rejected (Result, B.Pattern_Size); Pass;
      B.Fill (Queue, First, Four, 2, 8, Result); Rejected (Result, B.Alignment); Pass;
      B.Fill (Queue, First, Four, 4, 6, Result); Rejected (Result, B.Alignment); Pass;

      --  Limits and representation.
      B.Copy (Queue, First, Second, 0, 0, 8, Result, Max_Transfer_Bytes => 7);
      Rejected (Result, B.Transfer_Limit, R.Resource_Limit); Pass;
      B.Fill (Queue, First, Four, 0, 8, Result, Max_Transfer_Bytes => 0);
      Rejected (Result, B.Transfer_Limit, R.Resource_Limit); Pass;
      if CL.Size_T'Size < D.Byte_Count'Size then
         --  Only reachable where size_t is narrower than the Ada byte count.
         B.Copy (Queue, First, Second, D.Byte_Count'Last, 0, 4, Result);
         Rejected (Result, B.Representation, R.Resource_Limit);
         Pass;
      end if;

      --  Checked arithmetic: offsets whose sum with the length wraps.
      B.Copy (Queue, Huge, Second, Max - 1, 0, 4, Result); Rejected (Result, B.Source_Range); Pass;
      B.Copy (Queue, First, Huge, 0, Max - 2, 4, Result); Rejected (Result, B.Destination_Range); Pass;
      B.Fill (Queue, Huge, Four, Max - 3, 4, Result); Rejected (Result, B.Destination_Range); Pass;

      --  Out-of-range offsets, including the exact end.
      B.Copy (Queue, First, Second, 61, 0, 4, Result); Rejected (Result, B.Source_Range); Pass;
      B.Copy (Queue, First, Second, 0, 61, 4, Result); Rejected (Result, B.Destination_Range); Pass;
      B.Copy (Queue, First, Second, 65, 0, 1, Result); Rejected (Result, B.Source_Range); Pass;
      B.Fill (Queue, First, Four, 64, 4, Result); Rejected (Result, B.Destination_Range); Pass;
      B.Fill (Queue, First, Four, 0, 68, Result); Rejected (Result, B.Destination_Range); Pass;

      --  Same-owner overlap, both directions, and identical regions.
      B.Copy (Queue, First, First, 0, 8, 16, Result); Rejected (Result, B.Overlap); Pass;
      B.Copy (Queue, First, First, 8, 0, 16, Result); Rejected (Result, B.Overlap); Pass;
      B.Copy (Queue, First, First, 5, 5, 1, Result); Rejected (Result, B.Overlap); Pass;

      --  Context mismatch: queue, source and destination.
      B.Copy (Other, First, Second, 0, 0, 4, Result); Rejected (Result, B.Source_Context); Pass;
      B.Copy (Queue, Alien, Second, 0, 0, 4, Result); Rejected (Result, B.Source_Context); Pass;
      B.Copy (Queue, First, Alien, 0, 0, 4, Result); Rejected (Result, B.Destination_Context); Pass;
      B.Fill (Other, First, Four, 0, 4, Result); Rejected (Result, B.Destination_Context); Pass;

      --  Native metadata failures are preserved, not translated.
      Expect_Memory_Info (B.Borrow (First), CL.Mem_Size, 1);
      B.Copy (Queue, First, Second, 0, 0, 4, Result);
      Rejected (Result, B.Source_Range, R.Runtime_Failure, (True, CL.Out_Of_Resources)); Pass;
      Expect_Memory_Info (B.Borrow (Second), CL.Mem_Size, 1);
      B.Copy (Queue, First, Second, 0, 0, 4, Result);
      Rejected (Result, B.Destination_Range, R.Runtime_Failure, (True, CL.Out_Of_Resources)); Pass;
      Expect_Queue_Info (Q.Borrow (Queue), CL.Queue_Context, 1);
      B.Fill (Queue, First, Four, 0, 4, Result);
      Rejected (Result, B.Queue_Context, R.Runtime_Failure, (True, CL.Out_Of_Resources)); Pass;
      Expect_Memory_Info (B.Borrow (Second), CL.Mem_Context, 1);
      B.Copy (Queue, First, Second, 0, 0, 4, Result);
      Rejected (Result, B.Destination_Context, R.Runtime_Failure, (True, CL.Out_Of_Resources)); Pass;
      Expect_Memory_Info (B.Borrow (First), CL.Mem_Context, 4);
      B.Fill (Queue, First, Four, 0, 4, Result);
      Rejected (Result, B.Destination_Context, R.Inconsistent_Response); Pass;
      B.Copy (Queue, First, Second, 0, 0, 4, Result, Budget => Tiny);
      Rejected (Result, B.Source_Range, R.Resource_Limit); Pass;

      Free (First);
      Free (Second);
      Free (Huge);
      Free (Alien);
   end Rejections;


   --  Rejected enqueue never reaches Finish; failed Finish reports unresolved
   --  completion; neither is resubmitted, and every status is the exact code.
   procedure Native_Statuses (Scenarios : in out Natural) is
      Parent : C.Context;
      Queue : Q.Command_Queue;
      First, Second : B.Buffer;
      Result : B.Command_Result;
      Four : aliased constant B.Byte_Array := [16#A1#, 16#B2#, 16#C3#, 16#D4#];
      Before : Bytes (0 .. 63);

      procedure Expect_Fill (Enqueue, Finish : CL.Int) is
      begin
         Expect_Command (Q.Borrow (Queue), CL.Null_Mem, B.Borrow (First), 0, 8, 16,
                         Four (Four'First)'Address, 4, Fill_Kind, Enqueue, Finish);
      end Expect_Fill;

      procedure Expect_Copy (Enqueue, Finish : CL.Int) is
      begin
         Expect_Command (Q.Borrow (Queue), B.Borrow (Second), B.Borrow (First), 0, 8, 16,
                         System.Null_Address, 0, Copy_Kind, Enqueue, Finish);
      end Expect_Copy;
   begin
      Setup (Parent, Queue);
      Allocate (First, Parent, 64);
      Allocate (Second, Parent, 64);
      Before := View (First, 64);
      for Code of Enqueue_Errors loop
         Expect_Fill (Code, CL.Success);
         B.Fill (Queue, First, Four, 8, 16, Result);
         Check (Result, B.Enqueue_Failed, Enqueue => (True, Code));
         Require (Applied = 0 and then View (First, 64) = Before, "rejected fill changed bytes");
         Expect_Copy (Code, CL.Success);
         B.Copy (Queue, Second, First, 0, 8, 16, Result);
         Check (Result, B.Enqueue_Failed, Enqueue => (True, Code));
         Require (Applied = 0 and then View (First, 64) = Before, "rejected copy changed bytes");
         Scenarios := Scenarios + 1;
      end loop;
      for Code of Finish_Errors loop
         Expect_Fill (CL.Success, Code);
         B.Fill (Queue, First, Four, 8, 16, Result);
         Check (Result, B.Completion_Unknown, Enqueue => (True, CL.Success), Finish => (True, Code));
         Require (Applied = 0, "unresolved fill reported as applied");
         Expect_Copy (CL.Success, Code);
         B.Copy (Queue, Second, First, 0, 8, 16, Result);
         Check (Result, B.Completion_Unknown, Enqueue => (True, CL.Success), Finish => (True, Code));
         Require (Applied = 0, "unresolved copy reported as applied");
         Scenarios := Scenarios + 1;
      end loop;
      Memory_State (B.Borrow (First), 1);
      Memory_State (B.Borrow (Second), 1);
      Parent_State (C.Borrow (Parent), 1, 1, 2);
      Scenarios := Scenarios + 1;
      Free (First);
      Free (Second);
   end Native_Statuses;

   procedure Run (Scenarios : in out Natural) is
   begin
      Fills (Scenarios); Done;
      Copies (Scenarios); Done;
      Rejections (Scenarios); Done;
      Native_Statuses (Scenarios); Done;
   end Run;

   procedure Concurrent (Scenarios : in out Natural) is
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
         procedure Exercise is
            Parent : C.Context;
            Queue : Q.Command_Queue;
            Source, Target : B.Buffer;
            Pattern : aliased constant B.Byte_Array := [Seed, Seed + 1];
            Result : B.Command_Result;
         begin
            Setup (Parent, Queue);
            Allocate (Source, Parent, 32);
            Allocate (Target, Parent, 32);
            Meeting.Arrive;
            Meeting.Both_Ready;
            Rendezvous_Enqueue;
            Expect_Command (Q.Borrow (Queue), CL.Null_Mem, B.Borrow (Source), 0, 4, 24,
                            Pattern (Pattern'First)'Address, 2, Fill_Kind, CL.Success, CL.Success);
            B.Fill (Queue, Source, Pattern, 4, 24, Result);
            Completed (Result);
            Rendezvous_Enqueue;
            Expect_Command (Q.Borrow (Queue), B.Borrow (Source), B.Borrow (Target), 4, 0, 24,
                            System.Null_Address, 0, Copy_Kind, CL.Success, CL.Success);
            B.Copy (Queue, Source, Target, 4, 0, 24, Result);
            Completed (Result);
            Require (View (Target, 32) = [for I in 0 .. 31 =>
                                            (if I < 24 then Seed + B.Byte (I mod 2) else 16#A6#)],
                     "independent concurrent fill/copy bytes");
            Free (Source);
            Free (Target);
         end Exercise;
      begin
         Exercise;
         Done;
         Meeting.Passed;
      exception
         when others =>
            Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, "concurrent worker failed");
            raise;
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
   end Concurrent;
end Device_Commands;

