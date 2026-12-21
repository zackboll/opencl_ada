--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with Interfaces.C;
with OpenCL.Buffers;
with OpenCL.Raw;
with System;

procedure Region_ABI is
   package CL renames OpenCL.Raw;
   package B renames OpenCL.Buffers;
   package C renames Interfaces.C;
   use type CL.Event, CL.Int, CL.Mem, CL.Mem_Flags, CL.Size_T;
   use type B.Byte;

   procedure Layout (Bits, Align, Origin_Offset, Size_Offset, Origin_Bits, Size_Bits, Type_Bits, Type_Align : C.unsigned)
     with Import, Convention => C, External_Name => "region_layout";
   procedure Constants (Region : CL.Buffer_Create_Type; Overlap : CL.Int; Associated, Offset : CL.Mem_Info;
                        Align : CL.Device_Info; Copy, Read_Rect, Write_Rect, Copy_Rect, Fill : CL.Command_Type)
     with Import, Convention => C, External_Name => "region_constants";
   function Queue return CL.Command_Queue with Import, Convention => C, External_Name => "region_queue";
   function Memory (Which : C.unsigned) return CL.Mem
     with Import, Convention => C, External_Name => "region_memory";
   function Event (Which : C.unsigned) return CL.Event
     with Import, Convention => C, External_Name => "region_event";
   procedure Addresses (Pattern, Source, Destination : System.Address; Waits : access constant CL.Event;
                        Output : access CL.Event; A, B, R : access constant CL.Size_T)
     with Import, Convention => C, External_Name => "region_addresses";
   procedure Done with Import, Convention => C, External_Name => "region_done";

   type Triple is array (1 .. 3) of aliased CL.Size_T with Convention => C;

   Large : constant CL.Size_T := CL.Size_T'Last / 4 + 1;
   Flags : constant CL.Mem_Flags := (CL.Mem_Flags'Last / 4 + 1) or CL.Mem_Read_Only;
   Region : aliased CL.Buffer_Region := (Origin => Large + 64, Size => Large + 96);
   Pattern : aliased constant B.Byte_Array := [7 => 16#D1#, 8 => 16#02#, 9 => 16#E3#, 10 => 16#44#];
   Source : aliased constant B.Byte_Array := [-2 => 16#3E#, -1 => 0];
   Target : aliased B.Byte_Array := [40 .. 41 => 0];
   First : aliased constant Triple := [Large + 1, Large + 2, Large + 3];
   Second : aliased constant Triple := [Large + 4, Large + 5, Large + 6];
   Extent : aliased constant Triple := [Large + 7, Large + 8, Large + 9];
   Waits : constant array (1 .. 2) of aliased CL.Event := [Event (0), Event (1)];
   Output : aliased CL.Event := CL.Null_Event;
   Status : aliased CL.Int := CL.Int'First;

   procedure Reset is
   begin
      pragma Assert (Output = Event (2), "writable output event");
      Output := CL.Null_Event;
   end Reset;
begin
   Layout (CL.Buffer_Region'Size, CL.Buffer_Region'Alignment,
           C.unsigned (Region.Origin'Position), C.unsigned (Region.Size'Position),
           Region.Origin'Size, Region.Size'Size, CL.Buffer_Create_Type'Size, CL.Buffer_Create_Type'Alignment);
   Constants (CL.Buffer_Create_Type_Region, CL.Mem_Copy_Overlap, CL.Mem_Associated_Memobject, CL.Mem_Offset,
              CL.Device_Mem_Base_Addr_Align, CL.Command_Copy_Buffer, CL.Command_Read_Buffer_Rect,
              CL.Command_Write_Buffer_Rect, CL.Command_Copy_Buffer_Rect, CL.Command_Fill_Buffer);
   Addresses (Pattern (7)'Address, Source (-2)'Address, Target (40)'Address, Waits (1)'Access, Output'Access,
              First (1)'Access, Second (1)'Access, Extent (1)'Access);

   pragma Assert (CL.Create_Sub_Buffer (Memory (0), Flags, CL.Buffer_Create_Type_Region, Region'Address,
                                        Status'Access) = Memory (1)
                  and then Status = CL.Misaligned_Sub_Buffer_Offset, "sub-buffer handle/status return");
   pragma Assert (CL.Enqueue_Copy_Buffer
                    (Item => Queue, Src_Buffer => Memory (0), Dst_Buffer => Memory (2),
                     Src_Offset => Large + 21, Dst_Offset => Large + 22, Size => Large + 23,
                     Num_Events_In_Wait_List => 2, Event_Wait_List => Waits (1)'Access,
                     Event_Ret => Output'Access) = CL.Mem_Copy_Overlap, "copy status return");
   Reset;
   pragma Assert (CL.Enqueue_Fill_Buffer
                    (Item => Queue, Buffer => Memory (1), Pattern => Pattern (7)'Address,
                     Pattern_Size => Pattern'Length, Offset => Large + 32, Size => Large + 48,
                     Num_Events_In_Wait_List => 2, Event_Wait_List => Waits (1)'Access,
                     Event_Ret => Output'Access) = CL.Invalid_Value, "fill status return");
   Reset;
   pragma Assert (CL.Enqueue_Read_Buffer_Rect
                    (Item => Queue, Buffer => Memory (2), Blocking_Read => CL.True_Value,
                     Buffer_Origin => First (1)'Access, Host_Origin => Second (1)'Access,
                     Region => Extent (1)'Access, Buffer_Row_Pitch => Large + 11,
                     Buffer_Slice_Pitch => Large + 12, Host_Row_Pitch => Large + 13,
                     Host_Slice_Pitch => Large + 14, Ptr => Target (40)'Address,
                     Num_Events_In_Wait_List => 2, Event_Wait_List => Waits (1)'Access,
                     Event_Ret => Output'Access) = CL.Success, "read rect status return");
   pragma Assert (Target (40) = 16#6B#, "read rect writable host address");
   Reset;
   pragma Assert (CL.Enqueue_Write_Buffer_Rect
                    (Queue, Memory (0), CL.False_Value, First (1)'Access, Second (1)'Access, Extent (1)'Access,
                     Large + 11, Large + 12, Large + 13, Large + 14, Source (-2)'Address,
                     2, Waits (1)'Access, Output'Access) = CL.Out_Of_Resources, "write rect status return");
   Reset;
   pragma Assert (CL.Enqueue_Copy_Buffer_Rect
                    (Queue, Memory (1), Memory (2), First (1)'Access, Second (1)'Access, Extent (1)'Access,
                     Large + 11, Large + 12, Large + 13, Large + 14,
                     2, Waits (1)'Access, Output'Access) = CL.Mem_Copy_Overlap, "copy rect status return");
   Reset;
   Done;
   Ada.Text_IO.Put_Line ("PASS: buffer region ABI: 2 layout/constant probes and 6 wrapped calls across all six symbols");
end Region_ABI;
