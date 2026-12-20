--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with OpenCL.Buffers;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Borrowing;
with OpenCL.Raw;
with OpenCL.Results;

package body Region_Live is
   package B renames OpenCL.Buffers;
   package C renames OpenCL.Contexts;
   package CL renames OpenCL.Raw;
   package D renames OpenCL.Discovery;
   package Q renames OpenCL.Command_Queues;
   package R renames OpenCL.Results;
   use type B.Byte_Array, B.Command_State, B.Command_Step, CL.Int, CL.Mem, CL.Size_T,
            CL.UInt, R.Outcome_Kind, R.Runtime_Status;

   Sentinel : constant B.Byte := 16#5A#;

   procedure Check (Label : String; Result : R.Outcome) is
   begin
      if Result.Kind /= R.Success then
         raise Program_Error with Label & ": " & Result.Kind'Image &
           (if Result.Status.Present then Result.Status.Code'Image else "");
      end if;
   end Check;

   procedure Require (Condition : Boolean; Label : String) is
   begin
      if not Condition then
         raise Program_Error with Label;
      end if;
   end Require;

   procedure Native (Label : String; Code : CL.Int; Expected : CL.Int := CL.Success) is
   begin
      Require (Code = Expected, Label & ": native status" & Code'Image & ", expected" & Expected'Image);
   end Native;

   function Image (Status : R.Runtime_Status) return String is
     (if Status.Present then Status.Code'Image else " absent");

   procedure Completed (Label : String; Result : B.Command_Result) is
   begin
      Require (Result.State = B.Completed and then Result.Validation.Kind = R.Success
               and then Result.Enqueue_Status = (True, CL.Success)
               and then Result.Finish_Status = (True, CL.Success),
               Label & ": " & Result.State'Image & " at " & Result.Rejected_At'Image & " enqueue" &
                 Image (Result.Enqueue_Status) & " finish" & Image (Result.Finish_Status));
   end Completed;

   procedure Rejected (Label : String; Result : B.Command_Result; Step : B.Command_Step) is
   begin
      Require (Result.State = B.Not_Enqueued and then Result.Rejected_At = Step
               and then not Result.Enqueue_Status.Present and then not Result.Finish_Status.Present,
               Label & ": expected local rejection at " & Step'Image & ", got " & Result.State'Image &
                 " at " & Result.Rejected_At'Image);
   end Rejected;


   --  CL_DEVICE_MEM_BASE_ADDR_ALIGN is in bits; sub-buffer origins use bytes.
   function Base_Alignment (Device : D.Device) return CL.Size_T is
      Bits : aliased CL.UInt := 0;
      Written : aliased CL.Size_T := 0;
   begin
      Native ("base address alignment", CL.Get_Device_Info
                (D.Borrowing.Borrow (Device), CL.Device_Mem_Base_Addr_Align, Bits'Size / 8, Bits'Address,
                 Written'Access));
      Require (Written = Bits'Size / 8 and then Bits >= 8 and then Bits mod 8 = 0, "base alignment value");
      return CL.Size_T (Bits / 8);
   end Base_Alignment;

   function Sub_Buffer (Parent : CL.Mem; Origin, Size : CL.Size_T; Label : String) return CL.Mem is
      Region : aliased CL.Buffer_Region := (Origin => Origin, Size => Size);
      Status : aliased CL.Int := CL.Int'First;
      Item : constant CL.Mem := CL.Create_Sub_Buffer
        (Parent, CL.Mem_Read_Write, CL.Buffer_Create_Type_Region, Region'Address, Status'Access);
   begin
      Native (Label, Status);
      Require (Item /= CL.Null_Mem, Label & ": null sub-buffer on success");
      return Item;
   end Sub_Buffer;

   --  Two distinct owners can alias one parent. The managed overlap check is
   --  per owner, so only the runtime can reject this; preserve its status.
   procedure Aliased_Overlap (Queue : Q.Command_Queue; Parent : B.Buffer; Device : D.Device;
                              Oclgrind_21_10 : Boolean) is
      Align : constant CL.Size_T := Base_Alignment (Device);
   begin
      if 2 * Align > B.Size (Parent).Value then
         Ada.Text_IO.Put_Line ("NOT_EXECUTED: aliased sub-buffer overlap; base alignment" & Align'Image &
                                 " bytes exceeds half the parent");
         return;
      end if;
      declare
         --  Parent bytes [A, 2A) are both First (A .. 2A - 1) and Second (0 .. A - 1).
         First : constant CL.Mem := Sub_Buffer (B.Borrow (Parent), 0, 2 * Align, "first aliased sub-buffer");
         Second : constant CL.Mem := Sub_Buffer (B.Borrow (Parent), Align, Align, "second aliased sub-buffer");
         Code : constant CL.Int := CL.Enqueue_Copy_Buffer
           (Q.Borrow (Queue), First, Second, Align, 0, Align, 0, null, null);
      begin
         if Oclgrind_21_10 then
            --  runtime.cpp compares only src_buffer == dst_buffer. Synchronize the accepted copy.
            Native ("Oclgrind 21.10 aliased sub-buffer copy", Code, CL.Success);
            Native ("finish after accepted aliased copy", CL.Finish (Q.Borrow (Queue)));
            Ada.Text_IO.Put_Line ("FAIL: Oclgrind 21.10 accepts an overlapping aliased sub-buffer copy " &
                                    "(native 0, specified CL_MEM_COPY_OVERLAP -8)");
         else
            Native ("aliased sub-buffer copy", Code, CL.Mem_Copy_Overlap);
            Ada.Text_IO.Put_Line ("PASS: runtime rejected aliased sub-buffer copy with CL_MEM_COPY_OVERLAP (-8)");
         end if;
         Native ("release first aliased sub-buffer", CL.Release_Mem_Object (First));
         Native ("release second aliased sub-buffer", CL.Release_Mem_Object (Second));
      end;
   end Aliased_Overlap;

   procedure Managed_Commands (Platform : D.Platform; Device : D.Device; Oclgrind_21_10 : Boolean) is
      Size : constant := 1536;
      Parent, Foreign : C.Context;
      Queue, Foreign_Queue : Q.Command_Queue;
      Target, Source, Alien : B.Buffer;
      Result : R.Outcome;
      Command : B.Command_Result;
      Initial : aliased constant B.Byte_Array := [0 .. Size - 1 => Sentinel];
      Actual : aliased B.Byte_Array := [0 .. Size - 1 => 0];
      Expected : B.Byte_Array (0 .. Size - 1) := [others => Sentinel];
      Three : aliased constant B.Byte_Array := [1, 2, 3];
      Four : aliased constant B.Byte_Array := [1, 2, 3, 4];
      Offset : Natural := 0;
   begin
      C.Create (Parent, Platform, [Device], Result); Check ("context", Result);
      C.Create (Foreign, Platform, [Device], Result); Check ("foreign context", Result);
      Q.Create (Queue, Parent, Device, (others => <>), Q.Legacy, Result); Check ("queue", Result);
      Q.Create (Foreign_Queue, Foreign, Device, (others => <>), Q.Legacy, Result); Check ("foreign queue", Result);
      B.Create (Target, Parent, Size, B.Read_Write, Result); Check ("target", Result);
      B.Create (Source, Parent, Size, B.Read_Write, Result); Check ("source", Result);
      B.Create (Alien, Foreign, Size, B.Read_Write, Result); Check ("foreign buffer", Result);
      B.Write (Queue, Target, 0, Initial, Result); Check ("target sentinels", Result);

      --  Every native pattern size; each region is aligned and followed by an untouched gap.
      for Exponent in 0 .. 7 loop
         declare
            Width : constant Positive := 2 ** Exponent;
            Pattern : aliased constant B.Byte_Array :=
              [for I in 0 .. Width - 1 => B.Byte ((I * 29 + Width * 3 + 1) mod 256)];
            Start : constant Natural := ((Offset + Width - 1) / Width + 1) * Width;
            Length : constant Natural := Width * 2;
         begin
            B.Fill (Queue, Target, Pattern, D.Byte_Count (Start), D.Byte_Count (Length), Command);
            Completed ("fill width" & Width'Image, Command);
            for I in 0 .. Length - 1 loop
               Expected (Start + I) := Pattern (I mod Width);
            end loop;
            Offset := Start + Length;
         end;
      end loop;
      Require (Offset <= 800, "fill layout overlaps the copy region");
      B.Read (Queue, Target, 0, Actual, Result); Check ("fill readback", Result);
      Require (Actual = Expected, "fill bytes or sentinels differ from the CPU calculation");
      Ada.Text_IO.Put_Line ("PASS: native fill for all 8 pattern sizes (1 .. 128 bytes) with sentinels; last byte" &
                              Natural'Image (Offset - 1));

      declare
         Data : aliased constant B.Byte_Array := [for I in 0 .. Size - 1 => B.Byte ((I * 31 + 7) mod 256)];
      begin
         B.Write (Queue, Source, 0, Data, Result); Check ("source data", Result);
         B.Copy (Queue, Source, Target, 13, 800, 211, Command); Completed ("partial copy", Command);
         Expected (800 .. 1010) := Data (13 .. 223);
         B.Copy (Queue, Target, Target, 800, 1100, 64, Command); Completed ("same-buffer copy", Command);
         Expected (1100 .. 1163) := Expected (800 .. 863);
         B.Read (Queue, Target, 0, Actual, Result); Check ("copy readback", Result);
         Require (Actual = Expected, "copied bytes or sentinels differ from the CPU calculation");
      end;
      Ada.Text_IO.Put_Line ("PASS: partial inter-buffer and same-buffer native copies match the CPU calculation");

      B.Copy (Queue, Target, Target, 0, 10, 20, Command); Rejected ("overlap", Command, B.Overlap);
      --  One byte past the end of the source (Size - 24 + 25).
      B.Copy (Queue, Source, Target, 1512, 0, 25, Command); Rejected ("source range", Command, B.Source_Range);
      B.Copy (Queue, Source, Alien, 0, 0, 4, Command);
      Rejected ("foreign destination", Command, B.Destination_Context);
      B.Copy (Foreign_Queue, Source, Target, 0, 0, 4, Command); Rejected ("foreign queue", Command, B.Source_Context);
      B.Fill (Queue, Target, Three, 0, 3, Command); Rejected ("pattern size", Command, B.Pattern_Size);
      B.Fill (Queue, Target, Four, 2, 4, Command); Rejected ("alignment", Command, B.Alignment);
      B.Read (Queue, Target, 0, Actual, Result); Check ("rejection readback", Result);
      Require (Actual = Expected, "a rejected command changed device bytes");
      Ada.Text_IO.Put_Line ("PASS: 6 local copy/fill rejections made no native change");

      Aliased_Overlap (Queue, Target, Device, Oclgrind_21_10);
      B.Close (Target, Result); Check ("close target", Result);
      B.Close (Source, Result); Check ("close source", Result);
      B.Close (Alien, Result); Check ("close foreign buffer", Result);
      Q.Close (Queue, Result); Check ("close queue", Result);
      Q.Close (Foreign_Queue, Result); Check ("close foreign queue", Result);
   end Managed_Commands;


   type Triple is array (0 .. 2) of aliased CL.Size_T with Convention => C;

   --  Independent CPU model of the OpenCL rectangular address formula:
   --  offset = origin(0) + origin(1) * row_pitch + origin(2) * slice_pitch,
   --  then (x, y, z) within Region at the same pitches.
   procedure Model_Copy
     (From : B.Byte_Array; From_Origin : Triple; From_Row, From_Slice : Natural;
      To : in out B.Byte_Array; To_Origin : Triple; To_Row, To_Slice : Natural; Region : Triple) is
   begin
      for Z in 0 .. Natural (Region (2)) - 1 loop
         for Y in 0 .. Natural (Region (1)) - 1 loop
            for X in 0 .. Natural (Region (0)) - 1 loop
               To (To'First + Natural (To_Origin (0)) + X + (Natural (To_Origin (1)) + Y) * To_Row
                   + (Natural (To_Origin (2)) + Z) * To_Slice) :=
                 From (From'First + Natural (From_Origin (0)) + X + (Natural (From_Origin (1)) + Y) * From_Row
                       + (Natural (From_Origin (2)) + Z) * From_Slice);
            end loop;
         end loop;
      end loop;
   end Model_Copy;


   procedure Sub_Buffers (Parent : C.Context; Queue : Q.Command_Queue; Owner : in out B.Buffer;
                          Device : D.Device; Oclgrind_21_10 : Boolean) is
      Align : constant CL.Size_T := Base_Alignment (Device);
      Size : constant CL.Size_T := 4 * Align;
      Result : R.Outcome;
      Status : aliased CL.Int := CL.Int'First;
      Pattern : aliased B.Byte_Array := [0 .. Natural (Size) - 1 => 0];
      Region : aliased CL.Buffer_Region := (Origin => 1, Size => 8);
   begin
      for I in Pattern'Range loop
         Pattern (I) := B.Byte ((I * 13 + 1) mod 256);
      end loop;
      B.Create (Owner, Parent, OpenCL.Discovery.Byte_Count (Size), B.Read_Write, Result); Check ("sub parent", Result);
      B.Write (Queue, Owner, 0, Pattern, Result); Check ("sub parent data", Result);

      --  A misaligned origin is rejected natively and yields no handle.
      declare
         Item : constant CL.Mem := CL.Create_Sub_Buffer
           (B.Borrow (Owner), CL.Mem_Read_Write, CL.Buffer_Create_Type_Region, Region'Address, Status'Access);
      begin
         Require (Align > 1, "origin 1 is aligned on this device; misalignment not exercised");
         if Oclgrind_21_10 then
            --  runtime.cpp never consults the base address alignment.
            Native ("Oclgrind 21.10 misaligned sub-buffer", Status, CL.Success);
            Require (Item /= CL.Null_Mem, "Oclgrind 21.10 misaligned sub-buffer handle");
            Native ("release misaligned sub-buffer", CL.Release_Mem_Object (Item));
            Ada.Text_IO.Put_Line ("FAIL: Oclgrind 21.10 creates a misaligned sub-buffer " &
                                    "(native 0, specified CL_MISALIGNED_SUB_BUFFER_OFFSET -13)");
         else
            Require (Item = CL.Null_Mem, "misaligned sub-buffer returned a handle");
            Native ("misaligned sub-buffer", Status, CL.Misaligned_Sub_Buffer_Offset);
         end if;
      end;

      declare
         Origin : constant CL.Size_T := 2 * Align;
         Child : constant CL.Mem := Sub_Buffer (B.Borrow (Owner), Origin, Align, "aligned sub-buffer");
         Associated : aliased CL.Mem := CL.Null_Mem;
         Offset, Child_Size : aliased CL.Size_T := 0;
         Written : aliased CL.Size_T := 0;
         View : aliased B.Byte_Array := [0 .. Natural (Align) - 1 => 0];
         Parent_ID : constant CL.Mem := B.Borrow (Owner);
         Refs : aliased CL.UInt := 0;
      begin
         Native ("associated memobject", CL.Get_Mem_Object_Info
                   (Child, CL.Mem_Associated_Memobject, Associated'Size / 8, Associated'Address, Written'Access));
         Require (Associated = Parent_ID, "sub-buffer parent attachment");
         Native ("sub-buffer offset", CL.Get_Mem_Object_Info
                   (Child, CL.Mem_Offset, Offset'Size / 8, Offset'Address, Written'Access));
         Native ("sub-buffer size", CL.Get_Mem_Object_Info
                   (Child, CL.Mem_Size, Child_Size'Size / 8, Child_Size'Address, Written'Access));
         Require (Offset = Origin and then Child_Size = Align, "sub-buffer offset/size");

         --  The parent survives its Ada owner because the child is attached.
         B.Close (Owner, Result); Check ("close sub parent owner", Result);
         Native ("parent after owner close", CL.Get_Mem_Object_Info
                   (Parent_ID, CL.Mem_Reference_Count, Refs'Size / 8, Refs'Address, Written'Access));
         Require (Refs >= 1, "parent kept alive by its sub-buffer");
         Native ("read through sub-buffer", CL.Enqueue_Read_Buffer
                   (Q.Borrow (Queue), Child, CL.True_Value, 0, Align, View (0)'Address, 0, null, null));
         Require (View = Pattern (Natural (Origin) .. Natural (Origin + Align) - 1), "sub-buffer aliases parent bytes");
         Native ("release sub-buffer", CL.Release_Mem_Object (Child));
      end;
      Ada.Text_IO.Put_Line ("PASS: Raw sub-buffer:" & Align'Image & "-byte base alignment" &
                              (if Oclgrind_21_10 then "" else ", misaligned origin rejected") &
                              ", parent attachment, offset, aliasing and parent lifetime");
   end Sub_Buffers;

   procedure Raw_Regions (Platform : D.Platform; Device : D.Device; Oclgrind_21_10 : Boolean) is
      --  Device buffer: 4 slices of 6 rows of 16 bytes (pitches 16 and 96).
      --  Host image: 3 slices of 5 rows of 20 bytes (pitches 20 and 100),
      --  i.e. padded differently from the device so pitch errors are visible.
      Dev_Row : constant := 16;
      Dev_Slice : constant := 96;
      Dev_Size : constant := 4 * Dev_Slice;
      Host_Row : constant := 20;
      Host_Slice : constant := 100;
      Host_Size : constant := 3 * Host_Slice;
      Parent : C.Context;
      Queue : Q.Command_Queue;
      Device_Buffer, Copy_Target, Parent_Buffer : B.Buffer;
      Result : R.Outcome;
      Host : aliased B.Byte_Array := [for I in 0 .. Host_Size - 1 => B.Byte ((I * 17 + 3) mod 251)];
      Image : B.Byte_Array (0 .. Dev_Size - 1) := [others => Sentinel];
      Fresh : aliased constant B.Byte_Array := [0 .. Dev_Size - 1 => Sentinel];
      Actual : aliased B.Byte_Array := [0 .. Dev_Size - 1 => 0];
      Back : aliased B.Byte_Array := [0 .. Host_Size - 1 => Sentinel];
      Back_Model : B.Byte_Array (0 .. Host_Size - 1) := [others => Sentinel];
      Region : aliased constant Triple := [5, 3, 2];     --  5 bytes x 3 rows x 2 slices.
      Host_Origin : aliased constant Triple := [2, 1, 1];
      Dev_Origin : aliased constant Triple := [7, 2, 1];
      Copy_Origin : aliased constant Triple := [1, 3, 2];
      Read_Origin : aliased constant Triple := [9, 0, 0];
   begin
      C.Create (Parent, Platform, [Device], Result); Check ("rect context", Result);
      Q.Create (Queue, Parent, Device, (others => <>), Q.Legacy, Result); Check ("rect queue", Result);
      B.Create (Device_Buffer, Parent, Dev_Size, B.Read_Write, Result); Check ("rect buffer", Result);
      B.Create (Copy_Target, Parent, Dev_Size, B.Read_Write, Result); Check ("rect copy target", Result);
      B.Write (Queue, Device_Buffer, 0, Fresh, Result); Check ("rect sentinels", Result);
      B.Write (Queue, Copy_Target, 0, Fresh, Result); Check ("rect copy sentinels", Result);

      Native ("write rect", CL.Enqueue_Write_Buffer_Rect
                (Q.Borrow (Queue), B.Borrow (Device_Buffer), CL.True_Value, Dev_Origin (0)'Access,
                 Host_Origin (0)'Access, Region (0)'Access, Dev_Row, Dev_Slice, Host_Row, Host_Slice,
                 Host (0)'Address, 0, null, null));
      Model_Copy (Host, Host_Origin, Host_Row, Host_Slice, Image, Dev_Origin, Dev_Row, Dev_Slice, Region);
      B.Read (Queue, Device_Buffer, 0, Actual, Result); Check ("write rect readback", Result);
      Require (Actual = Image, "rectangular write bytes, padding or sentinels differ from the CPU model");
      Ada.Text_IO.Put_Line ("PASS: Raw rectangular write (5x3x2, origin 7/2/1, pitches 16/96 from 20/100)");

      Native ("read rect", CL.Enqueue_Read_Buffer_Rect
                (Q.Borrow (Queue), B.Borrow (Device_Buffer), CL.True_Value, Dev_Origin (0)'Access,
                 Read_Origin (0)'Access, Region (0)'Access, Dev_Row, Dev_Slice, Host_Row, Host_Slice,
                 Back (0)'Address, 0, null, null));
      Model_Copy (Image, Dev_Origin, Dev_Row, Dev_Slice, Back_Model, Read_Origin, Host_Row, Host_Slice, Region);
      Require (Back = Back_Model, "rectangular read bytes or host sentinels differ from the CPU model");
      Ada.Text_IO.Put_Line ("PASS: Raw rectangular read into padded host storage with untouched sentinels");

      declare
         Copy_Model : B.Byte_Array (0 .. Dev_Size - 1) := [others => Sentinel];
      begin
         Native ("copy rect", CL.Enqueue_Copy_Buffer_Rect
                   (Q.Borrow (Queue), B.Borrow (Device_Buffer), B.Borrow (Copy_Target), Dev_Origin (0)'Access,
                    Copy_Origin (0)'Access, Region (0)'Access, Dev_Row, Dev_Slice, 12, 48, 0, null, null));
         Native ("finish rect copy", CL.Finish (Q.Borrow (Queue)));
         Model_Copy (Image, Dev_Origin, Dev_Row, Dev_Slice, Copy_Model, Copy_Origin, 12, 48, Region);
         B.Read (Queue, Copy_Target, 0, Actual, Result); Check ("copy rect readback", Result);
         Require (Actual = Copy_Model, "rectangular copy with repacked pitches differs from the CPU model");
      end;
      Ada.Text_IO.Put_Line ("PASS: Raw rectangular copy repacking pitches 16/96 to 12/48 with sentinels");

      Sub_Buffers (Parent, Queue, Parent_Buffer, Device, Oclgrind_21_10);
      B.Close (Device_Buffer, Result); Check ("close rect buffer", Result);
      B.Close (Copy_Target, Result); Check ("close rect copy target", Result);
      Q.Close (Queue, Result); Check ("close rect queue", Result);
   end Raw_Regions;
end Region_Live;

