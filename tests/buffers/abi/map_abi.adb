--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with Interfaces.C;
with OpenCL.Raw;
with System;
with System.Storage_Elements;

procedure Map_ABI is
   package CL renames OpenCL.Raw;
   package C renames Interfaces.C;
   use type CL.Event, CL.Int, CL.Map_Flags, CL.Size_T, System.Address;
   use System.Storage_Elements;

   procedure Layout (Flag_Bits, Flag_Align, Address_Bits, Address_Align : C.unsigned)
     with Import, Convention => C, External_Name => "map_layout";
   procedure Constants (Read, Write, Invalidate : CL.Map_Flags; Count : CL.Mem_Info; Failure : CL.Int;
                        Map, Unmap : CL.Command_Type)
     with Import, Convention => C, External_Name => "map_constants";
   function Queue return CL.Command_Queue with Import, Convention => C, External_Name => "map_queue";
   function Memory return CL.Mem with Import, Convention => C, External_Name => "map_memory";
   function Event (Which : C.unsigned) return CL.Event
     with Import, Convention => C, External_Name => "map_event";
   function Storage return System.Address with Import, Convention => C, External_Name => "map_storage";
   procedure Addresses (Waits : access constant CL.Event; Output : access CL.Event; Status : access CL.Int)
     with Import, Convention => C, External_Name => "map_addresses";
   procedure Done with Import, Convention => C, External_Name => "map_done";

   Large : constant CL.Size_T := CL.Size_T'Last / 4 + 1;
   High : constant CL.Map_Flags := CL.Map_Flags'Last / 4 + 1;
   Waits : constant array (1 .. 2) of aliased CL.Event := [Event (0), Event (1)];
   Output : aliased CL.Event := CL.Null_Event;
   Status : aliased CL.Int := CL.Int'First;
   Mapped : System.Address;
begin
   Layout (CL.Map_Flags'Size, CL.Map_Flags'Alignment, System.Address'Size, System.Address'Alignment);
   Constants (CL.Map_Read, CL.Map_Write, CL.Map_Write_Invalidate_Region, CL.Mem_Map_Count, CL.Map_Failure,
              CL.Command_Map_Buffer, CL.Command_Unmap_Mem_Object);
   Addresses (Waits (1)'Access, Output'Access, Status'Access);

   Mapped := CL.Enqueue_Map_Buffer
     (Item => Queue, Buffer => Memory, Blocking_Map => CL.True_Value,
      Flags => High or CL.Map_Read or CL.Map_Write, Offset => Large + 41, Size => Large + 42,
      Num_Events_In_Wait_List => 2, Event_Wait_List => Waits (1)'Access, Event_Ret => Output'Access,
      Errcode_Ret => Status'Access);
   pragma Assert (Mapped = Storage and then Status = CL.Success, "mapped pointer/status return");
   pragma Assert (Output = Event (2), "map writable output event");
   Output := CL.Null_Event;

   Status := CL.Int'First;
   pragma Assert (CL.Enqueue_Map_Buffer
                    (Queue, Memory, CL.False_Value, CL.Map_Write_Invalidate_Region, Large + 43, Large + 44,
                     0, null, null, Status'Access) = System.Null_Address
                  and then Status = CL.Map_Failure, "null pointer and failure status return");
   pragma Assert (CL.Enqueue_Map_Buffer (Queue, Memory, CL.False_Value, CL.Map_Read, 0, 1, 0, null, null, null) =
                  Storage + 1, "pointer return without status storage");

   pragma Assert (CL.Enqueue_Unmap_Mem_Object
                    (Item => Queue, Memory => Memory, Mapped_Ptr => Mapped,
                     Num_Events_In_Wait_List => 2, Event_Wait_List => Waits (1)'Access,
                     Event_Ret => Output'Access) = CL.Invalid_Value, "unmap status return");
   pragma Assert (Output = Event (2), "unmap writable output event");
   Done;
   Ada.Text_IO.Put_Line ("PASS: map ABI: 2 layout/constant probes and 4 wrapped calls across both symbols");
end Map_ABI;
