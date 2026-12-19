--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with OpenCL.Discovery.Borrowing;
with OpenCL.Discovery.Devices;
with OpenCL.Raw;
with OpenCL.Results;

procedure Execution_ABI is
   package CL renames OpenCL.Raw;
   package D renames OpenCL.Discovery;
   use type CL.Event, CL.Int, CL.Size_T, D.Byte_Count, OpenCL.Results.Outcome_Kind;
   function Queue return CL.Command_Queue with Import, Convention => C, External_Name => "abi_queue";
   function Kernel return CL.Kernel with Import, Convention => C, External_Name => "abi_kernel";
   function Event (I : CL.UInt) return CL.Event with Import, Convention => C, External_Name => "abi_event";
   function Device return CL.Device_ID with Import, Convention => C, External_Name => "abi_device";
   function Expected (I : CL.UInt) return CL.Int with Import, Convention => C, External_Name => "abi_constant";
   function Layout (I : CL.UInt) return CL.Size_T with Import, Convention => C, External_Name => "abi_size";
   function Capacity return CL.ULong with Import, Convention => C, External_Name => "abi_capacity";
   function Status (I : CL.UInt) return CL.Int with Import, Convention => C, External_Name => "abi_status";
   function NDRange_Type return CL.Command_Type with Import, Convention => C, External_Name => "abi_ndrange_type";
   use type CL.Command_Type;

   Constants : constant array (CL.UInt range 0 .. 19) of CL.Int :=
     [CL.Invalid_Kernel_Args, CL.Invalid_Work_Dimension, CL.Invalid_Work_Group_Size, CL.Invalid_Work_Item_Size,
      CL.Invalid_Global_Offset, CL.Invalid_Global_Work_Size, CL.Int (CL.Device_Local_Mem_Size),
      CL.Int (CL.Device_Address_Bits), CL.Int (CL.Device_Double_FP_Config), CL.Int (CL.Device_Queue_Properties),
      CL.Int (CL.Program_Binary_Type_Info), CL.Int (CL.Program_Binary_Type_Executable),
      CL.Int (CL.Device_Max_Work_Item_Dimensions), CL.Int (CL.Device_Max_Work_Item_Sizes),
      CL.Int (CL.Device_Max_Work_Group_Size), CL.Invalid_Program_Executable, CL.Invalid_Event_Wait_List,
      CL.Out_Of_Resources, CL.Out_Of_Host_Memory, CL.Mem_Object_Allocation_Failure];
   type Sizes is array (1 .. 3) of aliased CL.Size_T with Convention => C;
   Global : constant Sizes := [16#1300000007#, 16#210000000F#, 16#FF00000005#];
   Offset : constant Sizes := [16#1200000005#, 16#2300000003#, 9];
   Local  : constant Sizes := [11, 16#3300000005#, 16#4400000007#];
   Waits : constant array (1 .. 2) of aliased CL.Event := [Event (0), Event (1)];
   Out_Event : aliased CL.Event := CL.Null_Event;
   Code : CL.Int;
   Observation : constant D.Devices.Bytes.Result := D.Devices.Local_Memory_Size (D.Borrowing.View (Device));
begin
   for I in Constants'Range loop
      pragma Assert (Constants (I) = Expected (I), "pinned C execution constant");
   end loop;
   pragma Assert (CL.Size_T'Size = Layout (0) * 8 and then CL.Size_T'Alignment = Layout (1), "size_t layout");
   pragma Assert (Observation.Kind = OpenCL.Results.Success and then Observation.Value = D.Byte_Count (Capacity),
                  "device capacity value");
   Code := CL.Enqueue_ND_Range_Kernel (Queue, Kernel, 3, null, Global (1)'Access, null, 0, null, null);
   pragma Assert (Code = Status (0), "null-pointer call exact status");
   Code := CL.Enqueue_ND_Range_Kernel
     (Queue, Kernel, 16#FEDCBA03#, Offset (1)'Access, Global (1)'Access, Local (1)'Access,
      16#89ABC002#, Waits (1)'Access, Out_Event'Access);
   pragma Assert (Code = Status (1), "full-pointer call exact status");
   pragma Assert (Out_Event = Event (2), "writable event output");
   pragma Assert (CL.Command_ND_Range_Kernel = NDRange_Type, "NDRange command type");
   Out_Event := CL.Null_Event;
   Code := CL.Enqueue_ND_Range_Kernel (Queue, Kernel, 3, null, Global (1)'Access, null, 0, null, Out_Event'Access);
   pragma Assert (Code = CL.Success and then Out_Event = Event (2), "empty asynchronous dispatch and output");
   Ada.Text_IO.Put_Line ("PASS: execution ABI: 21 constants, layout, capacity, three calls and writable event output");
end Execution_ABI;