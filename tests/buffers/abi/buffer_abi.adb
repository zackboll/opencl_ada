--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with Interfaces.C;
with OpenCL.Buffers;
with Map_ABI;
with OpenCL.Raw;
with Region_ABI;
with System;
with System.Storage_Elements;

procedure Buffer_ABI is
   package CL renames OpenCL.Raw;
   package B renames OpenCL.Buffers;
   package C renames Interfaces.C;
   use System.Storage_Elements;
   use type CL.Context, CL.Event, CL.Int, CL.Mem, CL.Mem_Flags, CL.Mem_Object_Type, CL.Size_T, CL.UInt;
   use type B.Byte;

   procedure Layout (M, MA, E, EA, F, FA, S, SA, K, KA, N, NA, H, HA, Stride, Flag, Flag_A : C.unsigned)
     with Import, Convention => C, External_Name => "buffer_layout";
   procedure Constants (T, F, S, R, P : CL.Mem_Info; K : CL.Mem_Object_Type;
                        RW, RO, WO, Max : CL.Mem_Flags; Yes, No : CL.Bool)
     with Import, Convention => C, External_Name => "buffer_constants";
   procedure Errors (Allocation, Mem, Host, Size, Waits, Alignment, Execution : CL.Int)
     with Import, Convention => C, External_Name => "buffer_errors";
   procedure Nulls (Mem : CL.Mem; Ev : CL.Event)
     with Import, Convention => C, External_Name => "buffer_nulls";
   function Parent return CL.Context with Import, Convention => C, External_Name => "buffer_parent";
   function Queue return CL.Command_Queue with Import, Convention => C, External_Name => "buffer_queue";
   function Expected (Which : C.unsigned) return CL.Mem
     with Import, Convention => C, External_Name => "buffer_expected";
   function Event (Which : C.unsigned) return CL.Event
     with Import, Convention => C, External_Name => "buffer_event";
   procedure Addresses (Src, Dst : System.Address; Waits : access constant CL.Event; Ev : access CL.Event)
     with Import, Convention => C, External_Name => "buffer_addresses";
   procedure Done with Import, Convention => C, External_Name => "buffer_abi_done";

   Large : constant CL.Size_T := CL.Size_T'Last / 4 + 1;
   High : constant CL.Mem_Flags := CL.Mem_Flags'Last / 2 + 1;
   Mask : constant CL.Mem_Flags := High or CL.Mem_Read_Only;
   Src : B.Byte_Array (-3 .. -2) := [16#97#, 16#3C#];
   Dst : B.Byte_Array (70 .. 71) := [0, 0];
   Waits : constant array (1 .. 2) of aliased CL.Event := [Event (0), Event (1)];
   Output : aliased CL.Event := CL.Null_Event;
   Status : aliased CL.Int := CL.Int'First;
   Written : aliased CL.Size_T := 0;
   Size : aliased CL.Size_T := 0;
   Flags : aliased CL.Mem_Flags := 0;
   Kind : aliased CL.Mem_Object_Type := 0;
   Refs : aliased CL.UInt := 0;
   On_Context : aliased CL.Context := CL.Null_Context;
   Mem, Other : CL.Mem;
begin
   Layout (CL.Mem'Size, CL.Mem'Alignment, CL.Event'Size, CL.Event'Alignment,
           CL.Mem_Flags'Size, CL.Mem_Flags'Alignment, CL.Mem_Info'Size, CL.Mem_Info'Alignment,
           CL.Mem_Object_Type'Size, CL.Mem_Object_Type'Alignment, CL.Size_T'Size, CL.Size_T'Alignment,
           B.Byte_Array'Component_Size, B.Byte_Array'Alignment,
           C.unsigned (Dst (71)'Address - Dst (70)'Address), CL.Bool'Size, CL.Bool'Alignment);
   Constants (CL.Mem_Type, CL.Mem_Flags_Info, CL.Mem_Size, CL.Mem_Reference_Count, CL.Mem_Context,
              CL.Mem_Object_Buffer, CL.Mem_Read_Write, CL.Mem_Read_Only, CL.Mem_Write_Only,
              CL.Mem_Flags'Last, CL.True_Value, CL.False_Value);
   Errors (CL.Mem_Object_Allocation_Failure, CL.Invalid_Mem_Object, CL.Invalid_Host_Ptr, CL.Invalid_Buffer_Size,
           CL.Invalid_Event_Wait_List, CL.Misaligned_Sub_Buffer_Offset, CL.Exec_Status_Error_For_Events_In_Wait_List);
   Nulls (CL.Null_Mem, CL.Null_Event);
   Addresses (Src (-3)'Address, Dst (70)'Address, Waits (1)'Access, Output'Access);

   Mem := CL.Create_Buffer (Parent, Mask, Large + 5, Dst (70)'Address, Status'Access);
   pragma Assert (Mem = Expected (0) and Status = CL.Success, "memory handle/status return");
   Other := CL.Create_Buffer (Parent, Mask, Large + 5, System.Null_Address, null);
   pragma Assert (Other = Expected (1), "second memory handle return");
   pragma Assert (CL.Create_Buffer (Parent, Mask, Large + 5, System.Null_Address, Status'Access) = CL.Null_Mem
                  and then Status = CL.Invalid_Buffer_Size, "allocation failure status forwarding");
   pragma Assert (CL.Retain_Mem_Object (Other) = CL.Out_Of_Resources);
   pragma Assert (CL.Release_Mem_Object (Mem) = CL.Invalid_Mem_Object);

   pragma Assert (CL.Get_Mem_Object_Info (Other, CL.Mem_Size, Large + 9, System.Null_Address, Written'Access) =
                  CL.Invalid_Value and then Written = Large + 21, "full native written count");
   pragma Assert (CL.Get_Mem_Object_Info (Other, CL.Mem_Size, Size'Size / 8, Size'Address, Written'Access) = CL.Success
                  and then Size = Large + 22 and then Written = Size'Size / 8, "full native buffer size");
   pragma Assert (CL.Get_Mem_Object_Info (Other, CL.Mem_Flags_Info, Flags'Size / 8, Flags'Address, Written'Access) =
                  CL.Success and then Flags = Mask and then Written = Flags'Size / 8, "full native memory flags");
   pragma Assert (CL.Get_Mem_Object_Info (Other, CL.Mem_Type, Kind'Size / 8, Kind'Address, Written'Access) = CL.Success
                  and then Kind = CL.Mem_Object_Buffer and then Written = Kind'Size / 8, "memory object type");
   pragma Assert (CL.Get_Mem_Object_Info (Other, CL.Mem_Reference_Count, Refs'Size / 8, Refs'Address, Written'Access) =
                  CL.Success and then Refs = CL.UInt'Last - 2 and then Written = Refs'Size / 8, "full reference count");
   pragma Assert (CL.Get_Mem_Object_Info (Other, CL.Mem_Context, On_Context'Size / 8, On_Context'Address, null) =
                  CL.Success and then On_Context = Parent, "associated context result");

   pragma Assert (CL.Enqueue_Write_Buffer (Item => Queue, Buffer => Mem, Blocking_Write => CL.False_Value,
                                          Offset => Large + 17, Size => Large + 31, Ptr => Src (-3)'Address,
                                          Num_Events_In_Wait_List => 2, Event_Wait_List => Waits (1)'Access,
                                          Event_Ret => Output'Access) = CL.Invalid_Event_Wait_List);
   pragma Assert (Output = Event (2), "writable output event");
   pragma Assert (CL.Enqueue_Read_Buffer (Queue, Other, CL.True_Value, Large + 18, Large + 32, Dst (70)'Address,
                                         0, null, null) = CL.Success);
   pragma Assert (Dst (70) = 16#E1# and Dst (71) = 16#70#, "writable host address");
   Output := CL.Null_Event;
   pragma Assert (CL.Enqueue_Read_Buffer (Queue, Other, CL.True_Value, Large + 19, Large + 33, Dst (70)'Address,
                                         2, Waits (1)'Access, Output'Access) = CL.Success);
   pragma Assert (Output = Event (2), "read output event");
   Done;
   Ada.Text_IO.Put_Line ("PASS: buffer ABI: 4 layout/constant/null probes and 14 wrapped calls across all six symbols");
   Region_ABI;
   Map_ABI;
end Buffer_ABI;