--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with Device_Commands;
with Interfaces.C;
with OpenCL.Buffers;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Raw;
with OpenCL.Results;
with System;

procedure Buffer_Mock is
   package B renames OpenCL.Buffers;
   package Q renames OpenCL.Command_Queues;
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package CL renames OpenCL.Raw;
   package R renames OpenCL.Results;
   subtype U is Interfaces.C.unsigned;
   use type B.Byte, B.Byte_Array, CL.Context, CL.Int, CL.Mem, CL.Mem_Flags, CL.Mem_Object_Type, CL.Size_T,
            D.Byte_Count, D.Count, R.Outcome_Kind, U;

   procedure Parent_State (Parent : CL.Context; Refs, Queues, Buffers : U)
     with Import, Convention => C, External_Name => "fixture_parent";
   procedure Memory_State (Item : CL.Mem; Refs : U)
     with Import, Convention => C, External_Name => "fixture_memory";
   procedure External_Reference with Import, Convention => C, External_Name => "fixture_external";
   procedure Done with Import, Convention => C, External_Name => "fixture_done";
   procedure Rendezvous_Enqueue with Import, Convention => C, External_Name => "fixture_rendezvous_enqueue";
   procedure Expect_Create (Parent : CL.Context; Mask : CL.Mem_Flags; Size : CL.Size_T; Mode : U)
     with Import, Convention => C, External_Name => "fixture_create";
   procedure Expect_Release (Item : CL.Mem; Code : CL.Int := CL.Success)
     with Import, Convention => C, External_Name => "fixture_release";
   procedure Expect_Memory_Info (Item : CL.Mem; Selector : CL.Mem_Info; Mode : U)
     with Import, Convention => C, External_Name => "fixture_info";
   procedure Expect_Queue_Info (Item : CL.Command_Queue; Selector : CL.Command_Queue_Info; Mode : U)
     with Import, Convention => C, External_Name => "fixture_info";
   procedure Expect_IO (Queue : CL.Command_Queue; Item : CL.Mem; Host : System.Address;
                        Offset, Length : CL.Size_T; Direction : U; Code : CL.Int)
     with Import, Convention => C, External_Name => "fixture_io";

   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
   Selected : constant D.Platform := Platforms.Value (1);
   Devices : constant D.Devices.Lists.Result := D.Devices.Enumerate (Selected, D.Devices.CPU);
   Device : constant D.Device := Devices.Value (1);
   Scenarios : Natural := 0;
   Tiny : constant D.Limits := (Max_Information_Bytes => 1, others => <>);

   procedure Check (Result : R.Outcome; Kind : R.Outcome_Kind := R.Success;
                    Status : R.Runtime_Status := (Present => False)) is
   begin
      pragma Assert (Result.Kind = Kind, "outcome " & Result.Kind'Image & " expected " & Kind'Image);
      pragma Assert (Result.Status.Present = Status.Present and then
                       (not Status.Present or else Result.Status.Code = Status.Code), "incorrect native status");
   end Check;

   procedure Require (Condition : Boolean; Message : String) is
   begin
      if not Condition then
         --  Report before unwinding: a malformed owner may make another
         --  unexpected native call during finalization of the test scope.
         Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, Message);
         raise Program_Error with Message;
      end if;
   end Require;

   procedure Pass is
   begin
      Scenarios := Scenarios + 1;
   end Pass;

   procedure New_Context (Owner : in out C.Context) is
      Result : R.Outcome;
   begin
      C.Create (Owner, Selected, D.Devices.CPU, Result);
      Check (Result);
   end New_Context;

   procedure New_Queue (Queue : in out Q.Command_Queue; Parent : C.Context) is
      Result : R.Outcome;
   begin
      Q.Create (Queue, Parent, Device, (others => <>), Q.Legacy, Result);
      Check (Result);
   end New_Queue;

   procedure New_Buffer (Owner : in out B.Buffer; Parent : C.Context; Size : D.Byte_Count := 8;
                         Mode : B.Kernel_Access := B.Read_Write) is
      Result : R.Outcome;
      Mask : constant CL.Mem_Flags := (case Mode is when B.Read_Write => CL.Mem_Read_Write,
                                                   when B.Read_Only => CL.Mem_Read_Only,
                                                   when B.Write_Only => CL.Mem_Write_Only);
   begin
      Expect_Create (C.Borrow (Parent), Mask, CL.Size_T (Size), 0);
      B.Create (Owner, Parent, Size, Mode, Result);
      Check (Result);
      pragma Assert (B.Is_Open (Owner) and then B.Borrow (Owner) /= CL.Null_Mem, "owner not published");
      Memory_State (B.Borrow (Owner), 1);
   end New_Buffer;

   procedure Release (Owner : in out B.Buffer) is
      Result : R.Outcome;
      Item : constant CL.Mem := B.Borrow (Owner);
   begin
      Expect_Release (Item);
      B.Close (Owner, Result);
      Check (Result);
      Require (not B.Is_Open (Owner) and then B.Borrow (Owner) = CL.Null_Mem, "owner not cleared");
   end Release;

   procedure Put (Queue : Q.Command_Queue; Owner : B.Buffer; Offset : CL.Size_T;
                  Host : aliased in B.Byte_Array; Code : CL.Int := CL.Success) is
      Result : R.Outcome;
   begin
      Expect_IO (Q.Borrow (Queue), B.Borrow (Owner), Host (Host'First)'Address, Offset, Host'Length, 1, Code);
      B.Write (Queue, Owner, D.Byte_Count (Offset), Host, Result);
      if Code = CL.Success then Check (Result); else Check (Result, R.Runtime_Failure, (True, Code)); end if;
   end Put;

   procedure Get (Queue : Q.Command_Queue; Owner : B.Buffer; Offset : CL.Size_T;
                  Host : aliased in out B.Byte_Array; Code : CL.Int := CL.Success) is
      Result : R.Outcome;
   begin
      Expect_IO (Q.Borrow (Queue), B.Borrow (Owner), Host (Host'First)'Address, Offset, Host'Length, 2, Code);
      B.Read (Queue, Owner, D.Byte_Count (Offset), Host, Result);
      if Code = CL.Success then Check (Result); else Check (Result, R.Runtime_Failure, (True, Code)); end if;
   end Get;

   procedure Early_Exit (Parent : C.Context; Item : out CL.Mem) is
      Owner : B.Buffer;
   begin
      New_Buffer (Owner, Parent);
      Item := B.Borrow (Owner);
      Expect_Release (Item);
      return;
   end Early_Exit;

   procedure Ownership is
      Parent : C.Context;
      Owner : B.Buffer;
      Item : CL.Mem;
      Result : R.Outcome;
   begin
      B.Close (Owner, Result);
      Check (Result);
      B.Create (Owner, Parent, 8, B.Read_Write, Result);
      Check (Result, R.Invalid_Argument);
      pragma Assert (not B.Is_Open (Owner));
      Pass;
      New_Context (Parent);
      B.Create (Owner, Parent, 0, B.Read_Write, Result);
      Check (Result, R.Invalid_Argument);
      Pass;
      for Mode in U range 1 .. 4 loop
         Expect_Create (C.Borrow (Parent), CL.Mem_Read_Write, 8, Mode);
         B.Create (Owner, Parent, 8, B.Read_Write, Result);
         case Mode is
            when 1 => Check (Result, R.Runtime_Failure, (True, CL.Mem_Object_Allocation_Failure));
            when 2 => Check (Result, R.Inconsistent_Response, (True, CL.Success));
            when 3 => Check (Result, R.Inconsistent_Response, (True, CL.Invalid_Buffer_Size));
            when others => Check (Result, R.Inconsistent_Response);
         end case;
         Require (not B.Is_Open (Owner) and then B.Borrow (Owner) = CL.Null_Mem,
                  "published ownership after failed creation");
         Parent_State (C.Borrow (Parent), 1, 0, 0);
         Pass;
      end loop;
      New_Buffer (Owner, Parent);
      Item := B.Borrow (Owner);
      B.Create (Owner, Parent, 9, B.Read_Only, Result);
      Check (Result, R.Invalid_Argument);
      pragma Assert (B.Borrow (Owner) = Item, "replaced existing owner");
      Pass;
      Expect_Release (Item, CL.Out_Of_Resources);
      B.Close (Owner, Result);
      Check (Result, R.Runtime_Failure, (True, CL.Out_Of_Resources));
      pragma Assert (B.Is_Open (Owner) and then B.Borrow (Owner) = Item);
      Memory_State (Item, 1);
      Pass;
      Release (Owner);
      Memory_State (Item, 0);
      Parent_State (C.Borrow (Parent), 1, 0, 0);
      B.Close (Owner, Result);
      Check (Result);
      Pass;
      Early_Exit (Parent, Item);
      Memory_State (Item, 0);
      Pass;
      declare
         Temporary : B.Buffer;
      begin
         New_Buffer (Temporary, Parent);
         Item := B.Borrow (Temporary);
         Expect_Release (Item, CL.Out_Of_Host_Memory);
      end;
      Memory_State (Item, 1);
      Parent_State (C.Borrow (Parent), 1, 0, 1);
      Expect_Release (Item);
      pragma Assert (CL.Release_Mem_Object (Item) = CL.Success, "fixture recovery after failed finalization");
      Pass;
   end Ownership;

   procedure Attachments (Finalize_Parent : Boolean) is
      Queue : Q.Command_Queue;
      First, Second : B.Buffer;
      Parent_ID : CL.Context;
      Item : CL.Mem;
      Result : R.Outcome;
      Pattern : aliased constant B.Byte_Array := [-3 => 91, -2 => 32, -1 => 147, 0 => 2,
                                                  1 => 221, 2 => 77, 3 => 0, 4 => 24];
      Output : aliased B.Byte_Array := [55 .. 62 => 0];
   begin
      declare
         Parent : C.Context;
      begin
         New_Context (Parent);
         Parent_ID := C.Borrow (Parent);
         New_Queue (Queue, Parent);
         New_Buffer (First, Parent, Mode => B.Read_Only);
         New_Buffer (Second, Parent, Mode => B.Write_Only);
         pragma Assert (B.Borrow (First) /= B.Borrow (Second));
         Parent_State (Parent_ID, 1, 1, 2);
         if not Finalize_Parent then C.Close (Parent, Result); Check (Result); end if;
      end;
      Parent_State (Parent_ID, 0, 1, 2);
      pragma Assert (B.Associated_Context (First).Value = Parent_ID);
      Put (Queue, First, 0, Pattern);
      Get (Queue, First, 0, Output);
      pragma Assert (Output = Pattern, "data after parent closure");
      Pass;
      Item := B.Borrow (First);
      External_Reference;
      pragma Assert (CL.Retain_Mem_Object (Item) = CL.Success);
      pragma Assert (B.Reference_Count (First).Value = 2);
      Release (First);
      Memory_State (Item, 1);
      Parent_State (Parent_ID, 0, 1, 2);
      Expect_Release (Item);
      pragma Assert (CL.Release_Mem_Object (Item) = CL.Success);
      Parent_State (Parent_ID, 0, 1, 1);
      Pass;
      Q.Close (Queue, Result);
      Check (Result);
      Parent_State (Parent_ID, 0, 0, 1);
      pragma Assert (B.Associated_Context (Second).Value = Parent_ID);
      Release (Second);
      Parent_State (Parent_ID, 0, 0, 0);
      Pass;
   end Attachments;

   procedure Metadata is
      Parent : C.Context;
      Owner : B.Buffer;
      Item : CL.Mem;
      Large : constant CL.Size_T := CL.Size_T'Last / 2 + 1;
   begin
      pragma Assert (B.Size (Owner).Kind = R.Invalid_Argument and then B.Flags (Owner).Kind = R.Invalid_Argument
                     and then B.Object_Type (Owner).Kind = R.Invalid_Argument
                     and then B.Reference_Count (Owner).Kind = R.Invalid_Argument
                     and then B.Associated_Context (Owner).Kind = R.Invalid_Argument);
      Pass;
      New_Context (Parent);
      New_Buffer (Owner, Parent, D.Byte_Count (Large), B.Write_Only);
      Item := B.Borrow (Owner);
      pragma Assert (B.Size (Owner).Value = Large, "full native size");
      pragma Assert (B.Flags (Owner).Value = ((CL.Mem_Flags'Last / 2 + 1) or CL.Mem_Write_Only), "unknown flag bits");
      pragma Assert (B.Object_Type (Owner).Value = CL.Mem_Object_Buffer);
      pragma Assert (B.Reference_Count (Owner).Value = 1);
      pragma Assert (B.Associated_Context (Owner).Value = C.Borrow (Parent));
      Pass;
      for Mode in U range 1 .. 5 loop
         Expect_Memory_Info (Item, CL.Mem_Size, Mode);
         declare
            Info : constant B.Sizes.Result := B.Size (Owner);
         begin
            if Mode = 1 then Check ((Info.Kind, Info.Status), R.Runtime_Failure, (True, CL.Out_Of_Resources));
            else Check ((Info.Kind, Info.Status), R.Inconsistent_Response); end if;
         end;
         Pass;
      end loop;
      Expect_Memory_Info (Item, CL.Mem_Context, 4);
      pragma Assert (B.Associated_Context (Owner).Kind = R.Inconsistent_Response, "null associated context");
      Pass;
      pragma Assert (B.Size (Owner, Tiny).Kind = R.Resource_Limit and then B.Flags (Owner, Tiny).Kind = R.Resource_Limit
                     and then B.Object_Type (Owner, Tiny).Kind = R.Resource_Limit
                     and then B.Reference_Count (Owner, Tiny).Kind = R.Resource_Limit
                     and then B.Associated_Context (Owner, Tiny).Kind = R.Resource_Limit);
      Pass;
      Release (Owner);
   end Metadata;

   procedure Transfers is
      Parent, Foreign : C.Context;
      A, Z, Other, Closed : Q.Command_Queue;
      First, Second, Huge, Empty : B.Buffer;
      Full : aliased constant B.Byte_Array := [-5 => 12, -4 => 57, -3 => 204, -2 => 82,
                                               -1 => 14, 0 => 66, 1 => 94, 2 => 211];
      Patch : aliased constant B.Byte_Array := [17 => 252, 18 => 33, 19 => 99];
      Single : aliased B.Byte_Array := [201 => 194];
      Output : aliased B.Byte_Array := [55 .. 62 => 0];
      Partial : aliased B.Byte_Array := [-100 .. -98 => 0];
      Null_Array : aliased B.Byte_Array := [17 .. 16 => 0];
      Result : R.Outcome;
   begin
      New_Context (Parent);
      New_Context (Foreign);
      New_Queue (A, Parent);
      New_Queue (Z, Parent);
      New_Queue (Other, Foreign);
      New_Buffer (First, Parent);
      New_Buffer (Second, Parent, Mode => B.Write_Only);
      New_Buffer (Huge, Parent, D.Byte_Count (CL.Size_T'Last));

      Put (A, First, 0, Full);
      Get (A, First, 0, Output);
      pragma Assert (Output = Full, "full-buffer round trip");
      Pass;
      Put (Z, First, 2, Patch);
      Get (A, First, 0, Output);
      pragma Assert (Output = [12, 57, 252, 33, 99, 66, 94, 211], "partial write surroundings");
      Get (Z, First, 2, Partial);
      pragma Assert (Partial = Patch, "nonzero offset read");
      Pass;
      Put (A, First, 7, Single);
      Single (201) := 0;
      Get (Z, First, 7, Single);
      pragma Assert (Single = [194], "single-byte exact end");
      Pass;
      Put (Z, Second, 5, Patch);
      Get (A, Second, 0, Output);
      pragma Assert (Output = [166, 166, 166, 166, 166, 252, 33, 99], "independent buffer/exact end");
      Get (Z, First, 0, Output);
      pragma Assert (Output = [12, 57, 252, 33, 99, 66, 94, 194], "other buffer was modified");
      Pass;

      B.Write (Closed, First, 0, Full, Result); Check (Result, R.Invalid_Argument); Pass;
      B.Read (A, Empty, 0, Output, Result); Check (Result, R.Invalid_Argument); Pass;
      B.Write (A, First, 0, Null_Array, Result); Check (Result, R.Invalid_Argument); Pass;
      B.Read (A, First, 0, Null_Array, Result); Check (Result, R.Invalid_Argument); Pass;
      B.Write (A, First, 9, Full, Result); Check (Result, R.Invalid_Argument); Pass;
      B.Read (A, First, 1, Output, Result); Check (Result, R.Invalid_Argument); Pass;
      B.Read (A, Huge, D.Byte_Count (CL.Size_T'Last), Output, Result); Check (Result, R.Invalid_Argument); Pass;
      B.Write (A, Huge, D.Byte_Count (CL.Size_T'Last) - 2, Full, Result); Check (Result, R.Invalid_Argument); Pass;
      B.Read (A, First, 0, Output, Result, Max_Transfer_Bytes => 7); Check (Result, R.Resource_Limit); Pass;
      B.Write (A, First, 0, Full, Result, Max_Transfer_Bytes => 0); Check (Result, R.Resource_Limit); Pass;
      B.Write (Other, First, 0, Full, Result); Check (Result, R.Invalid_Argument); Pass;
      B.Read (A, First, 0, Output, Result, Budget => Tiny); Check (Result, R.Resource_Limit); Pass;
      Expect_Memory_Info (B.Borrow (First), CL.Mem_Size, 1);
      B.Read (A, First, 0, Output, Result); Check (Result, R.Runtime_Failure, (True, CL.Out_Of_Resources)); Pass;
      Expect_Queue_Info (Q.Borrow (A), CL.Queue_Context, 1);
      B.Read (A, First, 0, Output, Result); Check (Result, R.Runtime_Failure, (True, CL.Out_Of_Resources)); Pass;
      Expect_Memory_Info (B.Borrow (First), CL.Mem_Context, 1);
      B.Write (A, First, 0, Full, Result); Check (Result, R.Runtime_Failure, (True, CL.Out_Of_Resources)); Pass;
      Expect_Memory_Info (B.Borrow (First), CL.Mem_Context, 2);
      B.Write (A, First, 0, Full, Result); Check (Result, R.Inconsistent_Response); Pass;
      Expect_Queue_Info (Q.Borrow (A), CL.Queue_Context, 4);
      B.Read (A, First, 0, Output, Result); Check (Result, R.Inconsistent_Response); Pass;
      Put (A, First, 0, Full, CL.Out_Of_Host_Memory);
      Get (A, First, 0, Output, CL.Mem_Object_Allocation_Failure);
      pragma Assert (Output (55) = 16#35#, "failed read can modify the destination");
      Pass;
      for Cycle in 1 .. 4 loop
         Partial (-100) := B.Byte (Cycle);
         Put (A, First, 1, Partial);
         Get (Z, First, 0, Output);
         pragma Assert (Output = [12, B.Byte (Cycle), 33, 99, 99, 66, 94, 194]);
      end loop;
      Pass;
      Release (First);
      Release (Second);
      Release (Huge);
   end Transfers;

   procedure Concurrent_Transfers is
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
            Owner : B.Buffer;
            Pattern : aliased constant B.Byte_Array := [-1 => Seed, 0 => 140, 1 => 218, 2 => 1,
                                                        3 => 45, 4 => Seed, 5 => 78, 6 => 32];
            Actual : aliased B.Byte_Array := [100 .. 107 => 0];
         begin
            New_Context (Parent);
            New_Queue (Queue, Parent);
            New_Buffer (Owner, Parent);
            Meeting.Arrive;
            Meeting.Both_Ready;
            Rendezvous_Enqueue;
            Put (Queue, Owner, 0, Pattern);
            Get (Queue, Owner, 0, Actual);
            pragma Assert (Actual = Pattern, "independent concurrent buffer bytes");
            Release (Owner);
         end Exercise;
      begin
         Exercise;
         Done;
         Meeting.Passed;
      end Worker;
   begin
      declare
         Worker_A : Worker (42);
         Worker_B : Worker (89);
      begin
         null;
      end;
      pragma Assert (Meeting.Completed = 2, "concurrent workers did not pass");
      Pass;
   end Concurrent_Transfers;
begin
   Ownership; Done;
   Attachments (False); Done;
   Attachments (True); Done;
   Metadata; Done;
   Transfers; Done;
   Concurrent_Transfers;
   Ada.Text_IO.Put_Line ("PASS:" & Scenarios'Image & " deterministic buffer ownership, metadata and transfer scenarios");
   declare
      Commands : Natural := 0;
   begin
      Device_Commands.Run (Commands);
      Device_Commands.Concurrent (Commands);
      Ada.Text_IO.Put_Line ("PASS:" & Commands'Image & " deterministic synchronous copy and fill scenarios");
   end;
end Buffer_Mock;