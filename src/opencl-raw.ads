--  SPDX-License-Identifier: Apache-2.0
--  Registry definitions copyright 2013-2026 The Khronos Group Inc.
--  C header definitions copyright (c) 2008-2026 The Khronos Group Inc.
--  Generated Ada adaptation; do not edit. See docs/provenance.md.
--  Regenerate with: python3 tools/generate_bindings.py
--  OpenCL-Docs v3.1.2 (219be24fc8947c68ee45b4d25b55a92b8f799f29)
--  OpenCL-Headers v2026.05.29 (6fe718c31a45fe25151362a72ef041c3a1047cbd)

with Interfaces;
with Interfaces.C;
with System;

package OpenCL.Raw is
   pragma Linker_Options ("-lOpenCL");

   type Int is new Interfaces.Integer_32;
   type UInt is new Interfaces.Unsigned_32;
   type ULong is new Interfaces.Unsigned_64;
   type Bitfield is new Interfaces.Unsigned_64;
   type Device_Type is new Interfaces.Unsigned_64;
   type Char is new Interfaces.Integer_8;
   type UChar is new Interfaces.Unsigned_8;
   type Short is new Interfaces.Integer_16;
   type UShort is new Interfaces.Unsigned_16;
   type Long is new Interfaces.Integer_64;
   type Bool is new Interfaces.Unsigned_32;
   type Platform_Info is new Interfaces.Unsigned_32;
   type Device_Info is new Interfaces.Unsigned_32;
   subtype Size_T is Interfaces.C.size_t;

   type Platform_ID is private;
   type Device_ID is private;
   type Context is private;
   --  Opaque context identity. Copying this value does not retain it.

   subtype Intptr_T is Interfaces.C.ptrdiff_t;
   --  Native signed pointer-sized integer on the qualified GNAT/Linux ABI.
   type Context_Properties is new Intptr_T;
   --  One native signed element of a context property list.
   type Context_Info is new Interfaces.Unsigned_32;
   --  Selector for the type and layout of context information.

   type Command_Queue is private;
   --  Opaque queue identity. Copying this value does not retain it.

   type Command_Queue_Info is new Interfaces.Unsigned_32;
   --  Selector for the type and layout of queue information.
   type Command_Queue_Properties is new Interfaces.Unsigned_64;
   --  Full-width queue property bitfield, not a list element.
   type Property_Word is new Interfaces.Unsigned_64;
   --  Unsigned cl_ulong-based property word in the pinned headers.
   type Queue_Properties is new Interfaces.Unsigned_64;
   --  Unsigned element of a command queue property list.

   type Mem is private;
   --  Opaque memory identity. Copying this value does not retain it.

   type Mem_Flags is new Interfaces.Unsigned_64;
   --  Full-width unsigned memory flag bitfield.
   type Mem_Info is new Interfaces.Unsigned_32;
   --  Selector for the type and layout of memory information.
   type Mem_Object_Type is new Interfaces.Unsigned_32;
   --  Native memory object kind.

   type Event is private;
   --  Opaque event identity. Copying this value does not retain it.
   type Program is private;
   --  Opaque program identity. Copying this value does not retain it.

   type Program_Info is new Interfaces.Unsigned_32;
   --  Selector for the type and layout of program information.
   type Program_Build_Info is new Interfaces.Unsigned_32;
   --  Selector for per-device build information.
   type Build_Status is new Interfaces.Integer_32;
   --  Signed compilation status, distinct from a query's return status.

   type Kernel is private;
   --  Opaque kernel identity. Copying this value does not retain it.

   type Kernel_Info is new Interfaces.Unsigned_32;
   --  Selector for the type and layout of kernel information.
   type Kernel_Arg_Info is new Interfaces.Unsigned_32;
   --  Selector for one kernel argument's metadata.
   type Kernel_Arg_Address_Qualifier is new Interfaces.Unsigned_32;
   --  Native argument address space.
   type Kernel_Arg_Access_Qualifier is new Interfaces.Unsigned_32;
   --  Native argument access qualifier.
   type Kernel_Arg_Type_Qualifier is new Interfaces.Unsigned_64;
   --  Full native bitfield of argument type qualifiers.
   type Kernel_Work_Group_Info is new Interfaces.Unsigned_32;
   --  Selector for per-device kernel work-group information.
   type Float is new Interfaces.C.C_float;
   type Double is new Interfaces.C.double;
   type Program_Binary_Type is new Interfaces.Unsigned_32;
   type Device_FP_Config is new Interfaces.Unsigned_64;
   type Event_Info is new Interfaces.Unsigned_32;
   --  Selector for the type and layout of event information.
   type Command_Type is new Interfaces.Unsigned_32;
   --  Full-width unsigned command identifier.
   type Profiling_Info is new Interfaces.Unsigned_32;
   --  Selector for a device timestamp returned as cl_ulong.
   type Version_Number is new Interfaces.Unsigned_32;
   type Version_Number_KHR is new Interfaces.Unsigned_32;

   type Name_Version is record
      Version : Version_Number;
      Name    : Interfaces.C.char_array (0 .. 63);
   end record with Convention => C;
   --  Native version and inline NUL-terminated C name buffer.

   type Name_Version_KHR is record
      Version : Version_Number_KHR;
      Name    : Interfaces.C.char_array (0 .. 63);
   end record with Convention => C;
   --  Native version and inline NUL-terminated C name buffer.
   type Buffer_Create_Type is new Interfaces.Unsigned_32;
   --  Selector for the layout of sub-buffer creation information.

   type Buffer_Region is record
      Origin : Size_T;
      Size   : Size_T;
   end record with Convention => C;
   --  Sub-buffer origin and size in bytes, both native size_t (core 1.1).
   --  @field Origin Byte offset in the parent, aligned to the device base alignment.
   --  @field Size Positive byte length of the region.
   type Map_Flags is new Interfaces.Unsigned_64;
   --  Full-width unsigned map flag bitfield (core 1.0).
   type Channel_Order is new Interfaces.Unsigned_32;
   --  Native image channel order, including values unknown to this binding.
   type Channel_Type is new Interfaces.Unsigned_32;
   --  Native image channel data type, including values unknown to this binding.
   type Image_Info is new Interfaces.Unsigned_32;
   --  Selector for the type and layout of image information.

   type Image_Format is record
      Image_Channel_Order     : Channel_Order;
      Image_Channel_Data_Type : Channel_Type;
   end record with Convention => C;
   --  Image channel order and data type (core 1.0).
   --  @field Image_Channel_Order Native cl_channel_order value.
   --  @field Image_Channel_Data_Type Native cl_channel_type value.

   type Image_Desc is record
      Image_Type        : Mem_Object_Type;
      Image_Width       : Size_T;
      Image_Height      : Size_T;
      Image_Depth       : Size_T;
      Image_Array_Size  : Size_T;
      Image_Row_Pitch   : Size_T;
      Image_Slice_Pitch : Size_T;
      Num_Mip_Levels    : UInt;
      Num_Samples       : UInt;
      Mem_Object        : Mem;
   end record;
   --  Image type and dimensions for Create_Image (core 1.2). The pinned cl.h
   --  declares the final member as `buffer`, or as an anonymous union of
   --  `buffer` and `mem_object` (OpenCL 2.0); every form is one cl_mem.
   --  @field Image_Type An image Mem_Object_Type value.
   --  @field Image_Width Width in pixels.
   --  @field Image_Height Height in pixels (2D, 2D array and 3D images).
   --  @field Image_Depth Depth in pixels (3D images).
   --  @field Image_Array_Size Number of images (image arrays).
   --  @field Image_Row_Pitch Row pitch in bytes; zero without a host pointer.
   --  @field Image_Slice_Pitch Slice pitch in bytes; zero without a host pointer.
   --  @field Num_Mip_Levels Must be zero in core OpenCL.
   --  @field Num_Samples Must be zero.
   --  @field Mem_Object Null, or the buffer or image providing storage.

   type Sampler is private;
   --  Opaque sampler identity. Copying this value does not retain it.

   type Sampler_Info is new Interfaces.Unsigned_32;
   --  Selector for the type and layout of sampler information.
   type Addressing_Mode is new Interfaces.Unsigned_32;
   --  Treatment of out-of-range image coordinates.
   type Filter_Mode is new Interfaces.Unsigned_32;
   --  Image sampling filter.
   type Device_Partition_Property is new Intptr_T;
   --  One native signed element of a partition property list (core 1.2).
   type Device_Affinity_Domain is new Interfaces.Unsigned_64;
   --  Full-width unsigned affinity domain bitfield (core 1.2).
   Null_Platform : constant Platform_ID;
   Null_Device : constant Device_ID;
   Null_Context : constant Context;
   --  No native context identity.
   Null_Command_Queue : constant Command_Queue;
   --  No native queue identity.
   Null_Mem : constant Mem;
   --  No native memory or event identity.
   Null_Event : constant Event;
   --  No native memory or event identity.
   Null_Program : constant Program;
   --  No native program identity.
   Null_Kernel : constant Kernel;
   --  No native kernel identity.
   Null_Sampler : constant Sampler;
   --  No native sampler identity.

   Success : constant Int := 0;
   Device_Not_Found : constant Int := -1;
   Platform_Not_Found_KHR : constant Int := -1001;
   Device_Type_All : constant Device_Type := 16#FFFF_FFFF#;
   Invalid_Value : constant Int := -30;
   Invalid_Platform : constant Int := -32;
   Invalid_Device : constant Int := -33;
   False_Value : constant Bool := 0;
   True_Value : constant Bool := 1;
   Device_Type_Default : constant Device_Type := 16#1#;
   Device_Type_CPU : constant Device_Type := 16#2#;
   Device_Type_GPU : constant Device_Type := 16#4#;
   Device_Type_Accelerator : constant Device_Type := 16#8#;
   Device_Type_Custom : constant Device_Type := 16#10#;
   Platform_Profile : constant Platform_Info := 16#900#;
   Platform_Version : constant Platform_Info := 16#901#;
   Platform_Name : constant Platform_Info := 16#902#;
   Platform_Vendor : constant Platform_Info := 16#903#;
   Platform_Extensions : constant Platform_Info := 16#904#;
   Device_Type_Info : constant Device_Info := 16#1000#;
   Device_Vendor_ID : constant Device_Info := 16#1001#;
   Device_Max_Compute_Units : constant Device_Info := 16#1002#;
   Device_Max_Work_Item_Dimensions : constant Device_Info := 16#1003#;
   Device_Max_Work_Group_Size : constant Device_Info := 16#1004#;
   Device_Max_Work_Item_Sizes : constant Device_Info := 16#1005#;
   Device_Global_Mem_Size : constant Device_Info := 16#101F#;
   Device_Available : constant Device_Info := 16#1027#;
   Device_Name : constant Device_Info := 16#102B#;
   Device_Vendor : constant Device_Info := 16#102C#;
   Driver_Version : constant Device_Info := 16#102D#;
   Device_Profile : constant Device_Info := 16#102E#;
   Device_Version : constant Device_Info := 16#102F#;
   Device_Extensions : constant Device_Info := 16#1030#;
   Context_Reference_Count : constant Context_Info := 16#1080#;
   --  Khronos CL_CONTEXT_REFERENCE_COUNT.
   Context_Devices : constant Context_Info := 16#1081#;
   --  Khronos CL_CONTEXT_DEVICES.
   Context_Properties_Info : constant Context_Info := 16#1082#;
   --  Khronos CL_CONTEXT_PROPERTIES.
   Context_Num_Devices : constant Context_Info := 16#1083#;
   --  Khronos CL_CONTEXT_NUM_DEVICES.
   Context_Platform : constant Context_Properties := 16#1084#;
   --  Khronos CL_CONTEXT_PLATFORM.
   Invalid_Context : constant Int := -34;
   --  Khronos CL_INVALID_CONTEXT.
   Invalid_Property : constant Int := -64;
   --  Khronos CL_INVALID_PROPERTY.
   Invalid_Device_Type : constant Int := -31;
   --  Khronos CL_INVALID_DEVICE_TYPE.
   Invalid_Operation : constant Int := -59;
   --  Khronos CL_INVALID_OPERATION.
   Out_Of_Resources : constant Int := -5;
   --  Khronos CL_OUT_OF_RESOURCES.
   Out_Of_Host_Memory : constant Int := -6;
   --  Khronos CL_OUT_OF_HOST_MEMORY.
   Queue_Context : constant Command_Queue_Info := 16#1090#;
   --  Khronos CL_QUEUE_CONTEXT.
   Queue_Device : constant Command_Queue_Info := 16#1091#;
   --  Khronos CL_QUEUE_DEVICE.
   Queue_Reference_Count : constant Command_Queue_Info := 16#1092#;
   --  Khronos CL_QUEUE_REFERENCE_COUNT.
   Queue_Properties_Info : constant Command_Queue_Info := 16#1093#;
   --  Khronos CL_QUEUE_PROPERTIES.
   Queue_Out_Of_Order_Exec_Mode_Enable : constant Command_Queue_Properties := 16#1#;
   --  Khronos CL_QUEUE_OUT_OF_ORDER_EXEC_MODE_ENABLE.
   Queue_Profiling_Enable : constant Command_Queue_Properties := 16#2#;
   --  Khronos CL_QUEUE_PROFILING_ENABLE.
   Invalid_Command_Queue : constant Int := -36;
   --  Khronos CL_INVALID_COMMAND_QUEUE.
   Invalid_Queue_Properties : constant Int := -35;
   --  Khronos CL_INVALID_QUEUE_PROPERTIES.
   Mem_Type : constant Mem_Info := 16#1100#;
   Mem_Flags_Info : constant Mem_Info := 16#1101#;
   Mem_Size : constant Mem_Info := 16#1102#;
   Mem_Reference_Count : constant Mem_Info := 16#1105#;
   Mem_Context : constant Mem_Info := 16#1106#;
   Mem_Object_Buffer : constant Mem_Object_Type := 16#10F0#;
   Mem_Read_Write : constant Mem_Flags := 16#1#;
   Mem_Write_Only : constant Mem_Flags := 16#2#;
   Mem_Read_Only : constant Mem_Flags := 16#4#;
   Mem_Object_Allocation_Failure : constant Int := -4;
   Invalid_Mem_Object : constant Int := -38;
   Invalid_Host_Ptr : constant Int := -37;
   Invalid_Buffer_Size : constant Int := -61;
   Invalid_Event_Wait_List : constant Int := -57;
   Misaligned_Sub_Buffer_Offset : constant Int := -13;
   Exec_Status_Error_For_Events_In_Wait_List : constant Int := -14;
   Program_Reference_Count : constant Program_Info := 16#1160#;
   Program_Context : constant Program_Info := 16#1161#;
   Program_Num_Devices : constant Program_Info := 16#1162#;
   Program_Devices : constant Program_Info := 16#1163#;
   Program_Build_Status : constant Program_Build_Info := 16#1181#;
   Program_Build_Options : constant Program_Build_Info := 16#1182#;
   Program_Build_Log : constant Program_Build_Info := 16#1183#;
   Build_Success : constant Build_Status := 0;
   Build_None : constant Build_Status := -1;
   Build_Error : constant Build_Status := -2;
   Build_In_Progress : constant Build_Status := -3;
   Compiler_Not_Available : constant Int := -3;
   Device_Linker_Available : constant Device_Info := 16#103E#;
   Compile_Program_Failure : constant Int := -15;
   Link_Program_Failure : constant Int := -17;
   Linker_Not_Available : constant Int := -16;
   Invalid_Compiler_Options : constant Int := -66;
   Invalid_Linker_Options : constant Int := -67;
   Build_Program_Failure : constant Int := -11;
   Invalid_Binary : constant Int := -42;
   Invalid_Build_Options : constant Int := -43;
   Invalid_Program : constant Int := -44;
   Invalid_Program_Executable : constant Int := -45;
   Invalid_Kernel_Name : constant Int := -46;
   Invalid_Kernel_Definition : constant Int := -47;
   Invalid_Kernel : constant Int := -48;
   Kernel_Function_Name : constant Kernel_Info := 16#1190#;
   Kernel_Num_Args : constant Kernel_Info := 16#1191#;
   Kernel_Reference_Count : constant Kernel_Info := 16#1192#;
   Kernel_Context : constant Kernel_Info := 16#1193#;
   Kernel_Program : constant Kernel_Info := 16#1194#;
   Kernel_Arg_Info_Not_Available : constant Int := -19;
   Kernel_Arg_Address_Qualifier_Info : constant Kernel_Arg_Info := 16#1196#;
   Kernel_Arg_Access_Qualifier_Info : constant Kernel_Arg_Info := 16#1197#;
   Kernel_Arg_Type_Name : constant Kernel_Arg_Info := 16#1198#;
   Kernel_Arg_Type_Qualifier_Info : constant Kernel_Arg_Info := 16#1199#;
   Kernel_Arg_Name : constant Kernel_Arg_Info := 16#119A#;
   Kernel_Arg_Address_Global : constant Kernel_Arg_Address_Qualifier := 16#119B#;
   Kernel_Arg_Address_Local : constant Kernel_Arg_Address_Qualifier := 16#119C#;
   Kernel_Arg_Address_Constant : constant Kernel_Arg_Address_Qualifier := 16#119D#;
   Kernel_Arg_Address_Private : constant Kernel_Arg_Address_Qualifier := 16#119E#;
   Kernel_Arg_Access_Read_Only : constant Kernel_Arg_Access_Qualifier := 16#11A0#;
   Kernel_Arg_Access_Write_Only : constant Kernel_Arg_Access_Qualifier := 16#11A1#;
   Kernel_Arg_Access_Read_Write : constant Kernel_Arg_Access_Qualifier := 16#11A2#;
   Kernel_Arg_Access_None : constant Kernel_Arg_Access_Qualifier := 16#11A3#;
   Kernel_Arg_Type_None : constant Kernel_Arg_Type_Qualifier := 0;
   Kernel_Arg_Type_Const : constant Kernel_Arg_Type_Qualifier := 16#1#;
   Kernel_Arg_Type_Restrict : constant Kernel_Arg_Type_Qualifier := 16#2#;
   Kernel_Arg_Type_Volatile : constant Kernel_Arg_Type_Qualifier := 16#4#;
   Kernel_Attributes : constant Kernel_Info := 16#1195#;
   Kernel_Work_Group_Size : constant Kernel_Work_Group_Info := 16#11B0#;
   Kernel_Compile_Work_Group_Size : constant Kernel_Work_Group_Info := 16#11B1#;
   Kernel_Local_Mem_Size : constant Kernel_Work_Group_Info := 16#11B2#;
   Kernel_Preferred_Work_Group_Size_Multiple : constant Kernel_Work_Group_Info := 16#11B3#;
   Kernel_Private_Mem_Size : constant Kernel_Work_Group_Info := 16#11B4#;
   Invalid_Arg_Index : constant Int := -49;
   Invalid_Arg_Value : constant Int := -50;
   Invalid_Arg_Size : constant Int := -51;
   Invalid_Kernel_Args : constant Int := -52;
   Invalid_Work_Dimension : constant Int := -53;
   Invalid_Work_Group_Size : constant Int := -54;
   Invalid_Work_Item_Size : constant Int := -55;
   Invalid_Global_Offset : constant Int := -56;
   Invalid_Global_Work_Size : constant Int := -63;
   Device_Local_Mem_Size : constant Device_Info := 16#1023#;
   Device_Address_Bits : constant Device_Info := 16#100D#;
   Device_Double_FP_Config : constant Device_Info := 16#1032#;
   Device_Queue_Properties : constant Device_Info := 16#102A#;
   Program_Binary_Type_Info : constant Program_Build_Info := 16#1184#;
   Program_Binary_Type_Executable : constant Program_Binary_Type := 16#4#;
   Program_Binary_Sizes : constant Program_Info := 16#1165#;
   Program_Binaries : constant Program_Info := 16#1166#;
   Program_Binary_Type_None : constant Program_Binary_Type := 16#0#;
   Program_Binary_Type_Compiled_Object : constant Program_Binary_Type := 16#1#;
   Program_Binary_Type_Library : constant Program_Binary_Type := 16#2#;
   Event_Command_Queue : constant Event_Info := 16#11D0#;
   Event_Command_Type : constant Event_Info := 16#11D1#;
   Event_Reference_Count : constant Event_Info := 16#11D2#;
   Event_Command_Execution_Status : constant Event_Info := 16#11D3#;
   Event_Context : constant Event_Info := 16#11D4#;
   Command_ND_Range_Kernel : constant Command_Type := 16#11F0#;
   Command_Read_Buffer : constant Command_Type := 16#11F3#;
   Command_Write_Buffer : constant Command_Type := 16#11F4#;
   Command_Marker : constant Command_Type := 16#11FE#;
   Command_Barrier : constant Command_Type := 16#1205#;
   Queued : constant Int := 16#3#;
   Submitted : constant Int := 16#2#;
   Running : constant Int := 16#1#;
   Complete : constant Int := 16#0#;
   Invalid_Event : constant Int := -58;
   Profiling_Info_Not_Available : constant Int := -7;
   Profiling_Command_Queued : constant Profiling_Info := 16#1280#;
   Profiling_Command_Submit : constant Profiling_Info := 16#1281#;
   Profiling_Command_Start : constant Profiling_Info := 16#1282#;
   Profiling_Command_End : constant Profiling_Info := 16#1283#;
   Platform_Numeric_Version : constant Platform_Info := 16#906#;
   Platform_Numeric_Version_KHR : constant Platform_Info := 16#906#;
   Platform_Extensions_With_Version : constant Platform_Info := 16#907#;
   Platform_Extensions_With_Version_KHR : constant Platform_Info := 16#907#;
   Device_Numeric_Version : constant Device_Info := 16#105E#;
   Device_Numeric_Version_KHR : constant Device_Info := 16#105E#;
   Device_Extensions_With_Version : constant Device_Info := 16#1060#;
   Device_Extensions_With_Version_KHR : constant Device_Info := 16#1060#;
   Device_Compiler_Available : constant Device_Info := 16#1028#;
   Device_OpenCL_C_Version : constant Device_Info := 16#103D#;
   Device_OpenCL_C_Numeric_Version_KHR : constant Device_Info := 16#105F#;
   Device_OpenCL_C_All_Versions : constant Device_Info := 16#1066#;
   Device_OpenCL_C_Features : constant Device_Info := 16#106F#;
   Name_Version_Max_Name_Size : constant UInt := 64;
   Name_Version_Max_Name_Size_KHR : constant UInt := 64;
   Version_Major_Bits : constant UInt := 10;
   Version_Minor_Bits : constant UInt := 10;
   Version_Patch_Bits : constant UInt := 12;
   Version_Major_Bits_KHR : constant UInt := 10;
   Version_Minor_Bits_KHR : constant UInt := 10;
   Version_Patch_Bits_KHR : constant UInt := 12;
   Mem_Copy_Overlap : constant Int := -8;
   Mem_Associated_Memobject : constant Mem_Info := 16#1107#;
   Mem_Offset : constant Mem_Info := 16#1108#;
   Device_Mem_Base_Addr_Align : constant Device_Info := 16#1019#;
   Buffer_Create_Type_Region : constant Buffer_Create_Type := 16#1220#;
   Command_Copy_Buffer : constant Command_Type := 16#11F5#;
   Command_Read_Buffer_Rect : constant Command_Type := 16#1201#;
   Command_Write_Buffer_Rect : constant Command_Type := 16#1202#;
   Command_Copy_Buffer_Rect : constant Command_Type := 16#1203#;
   Command_Fill_Buffer : constant Command_Type := 16#1207#;
   Map_Read : constant Map_Flags := 16#1#;
   Map_Write : constant Map_Flags := 16#2#;
   Map_Write_Invalidate_Region : constant Map_Flags := 16#4#;
   Mem_Map_Count : constant Mem_Info := 16#1104#;
   Map_Failure : constant Int := -12;
   Command_Map_Buffer : constant Command_Type := 16#11FB#;
   Command_Map_Image : constant Command_Type := 16#11FC#;
   Command_Unmap_Mem_Object : constant Command_Type := 16#11FD#;
   Order_R : constant Channel_Order := 16#10B0#;
   Order_A : constant Channel_Order := 16#10B1#;
   Order_RG : constant Channel_Order := 16#10B2#;
   Order_RA : constant Channel_Order := 16#10B3#;
   Order_RGB : constant Channel_Order := 16#10B4#;
   Order_RGBA : constant Channel_Order := 16#10B5#;
   Order_BGRA : constant Channel_Order := 16#10B6#;
   Order_ARGB : constant Channel_Order := 16#10B7#;
   Order_Intensity : constant Channel_Order := 16#10B8#;
   Order_Luminance : constant Channel_Order := 16#10B9#;
   Order_Rx : constant Channel_Order := 16#10BA#;
   Order_RGx : constant Channel_Order := 16#10BB#;
   Order_RGBx : constant Channel_Order := 16#10BC#;
   Snorm_Int8 : constant Channel_Type := 16#10D0#;
   Snorm_Int16 : constant Channel_Type := 16#10D1#;
   Unorm_Int8 : constant Channel_Type := 16#10D2#;
   Unorm_Int16 : constant Channel_Type := 16#10D3#;
   Unorm_Short_565 : constant Channel_Type := 16#10D4#;
   Unorm_Short_555 : constant Channel_Type := 16#10D5#;
   Unorm_Int_101010 : constant Channel_Type := 16#10D6#;
   Signed_Int8 : constant Channel_Type := 16#10D7#;
   Signed_Int16 : constant Channel_Type := 16#10D8#;
   Signed_Int32 : constant Channel_Type := 16#10D9#;
   Unsigned_Int8 : constant Channel_Type := 16#10DA#;
   Unsigned_Int16 : constant Channel_Type := 16#10DB#;
   Unsigned_Int32 : constant Channel_Type := 16#10DC#;
   Half_Float : constant Channel_Type := 16#10DD#;
   Float_Channel : constant Channel_Type := 16#10DE#;
   Mem_Object_Image2D : constant Mem_Object_Type := 16#10F1#;
   Mem_Object_Image3D : constant Mem_Object_Type := 16#10F2#;
   Mem_Object_Image2D_Array : constant Mem_Object_Type := 16#10F3#;
   Mem_Object_Image1D : constant Mem_Object_Type := 16#10F4#;
   Mem_Object_Image1D_Array : constant Mem_Object_Type := 16#10F5#;
   Mem_Object_Image1D_Buffer : constant Mem_Object_Type := 16#10F6#;
   Image_Format_Info : constant Image_Info := 16#1110#;
   Image_Element_Size : constant Image_Info := 16#1111#;
   Image_Row_Pitch : constant Image_Info := 16#1112#;
   Image_Slice_Pitch : constant Image_Info := 16#1113#;
   Image_Width : constant Image_Info := 16#1114#;
   Image_Height : constant Image_Info := 16#1115#;
   Image_Depth : constant Image_Info := 16#1116#;
   Image_Array_Size : constant Image_Info := 16#1117#;
   Image_Buffer : constant Image_Info := 16#1118#;
   Image_Num_Mip_Levels : constant Image_Info := 16#1119#;
   Image_Num_Samples : constant Image_Info := 16#111A#;
   Device_Image_Support : constant Device_Info := 16#1016#;
   Device_Image2D_Max_Width : constant Device_Info := 16#1011#;
   Device_Image2D_Max_Height : constant Device_Info := 16#1012#;
   Device_Image3D_Max_Width : constant Device_Info := 16#1013#;
   Device_Image3D_Max_Height : constant Device_Info := 16#1014#;
   Device_Image3D_Max_Depth : constant Device_Info := 16#1015#;
   Device_Image_Max_Buffer_Size : constant Device_Info := 16#1040#;
   Device_Image_Max_Array_Size : constant Device_Info := 16#1041#;
   Device_Max_Read_Image_Args : constant Device_Info := 16#100E#;
   Device_Max_Write_Image_Args : constant Device_Info := 16#100F#;
   Image_Format_Not_Supported : constant Int := -10;
   Invalid_Image_Format_Descriptor : constant Int := -39;
   Invalid_Image_Size : constant Int := -40;
   Invalid_Image_Descriptor : constant Int := -65;
   Command_Read_Image : constant Command_Type := 16#11F6#;
   Command_Write_Image : constant Command_Type := 16#11F7#;
   Image_Format_Mismatch : constant Int := -9;
   Command_Copy_Image : constant Command_Type := 16#11F8#;
   Command_Copy_Image_To_Buffer : constant Command_Type := 16#11F9#;
   Command_Copy_Buffer_To_Image : constant Command_Type := 16#11FA#;
   Command_Fill_Image : constant Command_Type := 16#1208#;
   Invalid_Sampler : constant Int := -41;
   Address_None : constant Addressing_Mode := 16#1130#;
   Address_Clamp_To_Edge : constant Addressing_Mode := 16#1131#;
   Address_Clamp : constant Addressing_Mode := 16#1132#;
   Address_Repeat : constant Addressing_Mode := 16#1133#;
   Address_Mirrored_Repeat : constant Addressing_Mode := 16#1134#;
   Filter_Nearest : constant Filter_Mode := 16#1140#;
   Filter_Linear : constant Filter_Mode := 16#1141#;
   Sampler_Reference_Count : constant Sampler_Info := 16#1150#;
   Sampler_Context : constant Sampler_Info := 16#1151#;
   Sampler_Normalized_Coords : constant Sampler_Info := 16#1152#;
   Sampler_Addressing_Mode : constant Sampler_Info := 16#1153#;
   Sampler_Filter_Mode : constant Sampler_Info := 16#1154#;
   Command_User : constant Command_Type := 16#1204#;
   Device_Parent_Device : constant Device_Info := 16#1042#;
   Device_Partition_Max_Sub_Devices : constant Device_Info := 16#1043#;
   Device_Partition_Properties : constant Device_Info := 16#1044#;
   Device_Partition_Affinity_Domain : constant Device_Info := 16#1045#;
   Device_Partition_Type : constant Device_Info := 16#1046#;
   Device_Reference_Count : constant Device_Info := 16#1047#;
   Device_Partition_Equally : constant Device_Partition_Property := 16#1086#;
   Device_Partition_By_Counts : constant Device_Partition_Property := 16#1087#;
   Device_Partition_By_Counts_List_End : constant Device_Partition_Property := 16#0#;
   Device_Partition_By_Affinity_Domain : constant Device_Partition_Property := 16#1088#;
   Device_Affinity_NUMA : constant Device_Affinity_Domain := 16#1#;
   Device_Affinity_L4_Cache : constant Device_Affinity_Domain := 16#2#;
   Device_Affinity_L3_Cache : constant Device_Affinity_Domain := 16#4#;
   Device_Affinity_L2_Cache : constant Device_Affinity_Domain := 16#8#;
   Device_Affinity_L1_Cache : constant Device_Affinity_Domain := 16#10#;
   Device_Affinity_Next_Partitionable : constant Device_Affinity_Domain := 16#20#;
   Device_Partition_Failed : constant Int := -18;
   Invalid_Device_Partition_Count : constant Int := -68;
   Queue_Properties_Key : constant Queue_Properties := 16#1093#;
   --  Khronos CL_QUEUE_PROPERTIES as a property-list key.

   type Source_Char_Pointer is access constant Interfaces.C.char
     with Convention => C;
   --  A thin pointer to read-only source bytes. The native pointer slots
   --  themselves are not const in the pinned declaration.

   type Binary_Byte_Pointer is access constant Interfaces.C.unsigned_char
     with Convention => C;
   --  A thin pointer to read-only opaque binary bytes. The native
   --  pointer slots themselves are not const in the pinned declaration.

   type Context_Notify is access procedure
     (Errinfo      : access constant Interfaces.C.char;
      Private_Info : System.Address;
      Cb           : Size_T;
      User_Data    : System.Address)
     with Convention => C;
   --  Nullable C callback; the runtime may invoke it asynchronously.
   --  Keep the callback and User_Data valid for the context lifetime.
   --  A release need not destroy the context. Contain all Ada exceptions
   --  before returning to C. Nested callbacks/trampolines are not qualified.

   type Program_Notify is access procedure
     (Item      : Program;
      User_Data : System.Address)
     with Convention => C;
   --  Nullable C build notification. Keep the callback and User_Data
   --  valid through notification; contain Ada exceptions before returning to C.

   --  Pass zero and null for a count query. For a list query, the caller
   --  supplies at least Num_Entries contiguous aliased elements, passing
   --  access to the first one. OpenCL writes the total count if requested.
   function Get_Platform_IDs
     (Num_Entries   : UInt;
      Platforms     : access Platform_ID;
      Num_Platforms : access UInt) return Int
     with Import, Convention => C, External_Name => "clGetPlatformIDs";

   --  The same storage and count rules apply to Devices.
   function Get_Device_IDs
     (Platform    : Platform_ID;
      Kind        : Device_Type;
      Num_Entries : UInt;
      Devices     : access Device_ID;
      Num_Devices : access UInt) return Int
     with Import, Convention => C, External_Name => "clGetDeviceIDs";

   --  For a size query, pass zero and System.Null_Address and request the
   --  byte count via Param_Value_Size_Ret. For a value query, supply writable
   --  storage of at least Param_Value_Size bytes with the required alignment
   --  and lifetime. The caller interprets the bytes according to Param_Name.
   --  Param_Value_Size_Ret can be null when the byte count is not needed.
   function Get_Platform_Info
     (Platform             : Platform_ID;
      Param_Name           : Platform_Info;
      Param_Value_Size     : Size_T;
      Param_Value          : System.Address;
      Param_Value_Size_Ret : access Size_T) return Int
     with Import, Convention => C, External_Name => "clGetPlatformInfo";

   --  For a size query, pass zero and System.Null_Address and request the
   --  byte count via Param_Value_Size_Ret. For a value query, supply writable
   --  storage of at least Param_Value_Size bytes with the required alignment
   --  and lifetime. The caller interprets the bytes according to Param_Name.
   --  Param_Value_Size_Ret can be null when the byte count is not needed.
   function Get_Device_Info
     (Device               : Device_ID;
      Param_Name           : Device_Info;
      Param_Value_Size     : Size_T;
      Param_Value          : System.Address;
      Param_Value_Size_Ret : access Size_T) return Int
     with Import, Convention => C, External_Name => "clGetDeviceInfo";

   --  Create one owned reference on success. Pass thin pointers to the first
   --  elements of the terminated property list and Num_Devices device IDs.
   --  Errcode_Ret is optional; Pfn_Notify may be null.
   function Create_Context
     (Properties  : access constant Context_Properties;
      Num_Devices : UInt;
      Devices     : access constant Device_ID;
      Pfn_Notify  : Context_Notify;
      User_Data   : System.Address;
      Errcode_Ret : access Int) return Context
     with Import, Convention => C, External_Name => "clCreateContext";

   --  Create one owned reference for a device-type mask. Properties,
   --  Pfn_Notify and Errcode_Ret are nullable.
   function Create_Context_From_Type
     (Properties  : access constant Context_Properties;
      Kind        : Device_Type;
      Pfn_Notify  : Context_Notify;
      User_Data   : System.Address;
      Errcode_Ret : access Int) return Context
     with Import, Convention => C, External_Name => "clCreateContextFromType";

   --  Acquire one additional native reference on success.
   function Retain_Context
     (Item : Context) return Int
     with Import, Convention => C, External_Name => "clRetainContext";

   --  Release one native reference; other references may keep Item alive.
   function Release_Context
     (Item : Context) return Int
     with Import, Convention => C, External_Name => "clReleaseContext";

   --  For a size query, pass zero and System.Null_Address and request the
   --  byte count via Param_Value_Size_Ret. For a value query, supply writable
   --  storage of at least Param_Value_Size bytes with the required alignment
   --  and lifetime. The caller interprets the bytes according to Param_Name.
   --  Param_Value_Size_Ret can be null when the byte count is not needed.
   function Get_Context_Info
     (Item                 : Context;
      Param_Name           : Context_Info;
      Param_Value_Size     : Size_T;
      Param_Value          : System.Address;
      Param_Value_Size_Ret : access Size_T) return Int
     with Import, Convention => C, External_Name => "clGetContextInfo";

   function Create_Command_Queue
     (On_Context  : Context;
      Device      : Device_ID;
      Flags       : Command_Queue_Properties;
      Errcode_Ret : access Int) return Command_Queue
     with Import, Convention => C, External_Name => "clCreateCommandQueue";
   --  Create a host queue (core 1.0, deprecated in 2.0).
   --  @param On_Context The native parent context.
   --  @param Device The selected device in that context.
   --  @param Flags The native host queue property bitfield.
   --  @param Errcode_Ret Optional writable status storage.
   --  @return An owned queue reference on success; null on failure.

   function Create_Command_Queue_With_Properties
     (On_Context    : Context;
      Device        : Device_ID;
      Property_List : access constant Queue_Properties;
      Errcode_Ret   : access Int) return Command_Queue
     with Import, Convention => C, External_Name => "clCreateCommandQueueWithProperties";
   --  Create a queue with a property list (core 2.0).
   --  @param On_Context The native parent context.
   --  @param Device The selected device in that context.
   --  @param Property_List Null or a pointer to the first of the terminated queue words.
   --  @param Errcode_Ret Optional writable status storage.
   --  @return An owned queue reference on success; null on failure.

   function Retain_Command_Queue
     (Item : Command_Queue) return Int
     with Import, Convention => C, External_Name => "clRetainCommandQueue";
   --  Acquire one additional native reference on success.
   --  @param Item A live native queue.
   --  @return The native OpenCL status.

   function Release_Command_Queue
     (Item : Command_Queue) return Int
     with Import, Convention => C, External_Name => "clReleaseCommandQueue";
   --  Release one reference and implicitly flush; not a Finish.
   --  @param Item A live native queue.
   --  @return The native OpenCL status.

   function Get_Command_Queue_Info
     (Item                 : Command_Queue;
      Param_Name           : Command_Queue_Info;
      Param_Value_Size     : Size_T;
      Param_Value          : System.Address;
      Param_Value_Size_Ret : access Size_T) return Int
     with Import, Convention => C, External_Name => "clGetCommandQueueInfo";
   --  For a size query, pass zero and System.Null_Address and request the
   --  byte count via Param_Value_Size_Ret. For a value query, supply writable
   --  storage of at least Param_Value_Size bytes with the required alignment
   --  and lifetime. The caller interprets the bytes according to Param_Name.
   --  Param_Value_Size_Ret can be null when the byte count is not needed.
   --  @param Item A live native queue.
   --  @param Param_Name Selector determining the native value layout.
   --  @param Param_Value_Size Capacity in bytes (zero for a size query).
   --  @param Param_Value Writable aligned storage or System.Null_Address.
   --  @param Param_Value_Size_Ret Optional writable byte count.
   --  @return The native OpenCL status.

   function Flush
     (Item : Command_Queue) return Int
     with Import, Convention => C, External_Name => "clFlush";
   --  Issue previously queued commands; does not wait for completion.
   --  @param Item A live native queue.
   --  @return The native OpenCL status.

   function Finish
     (Item : Command_Queue) return Int
     with Import, Convention => C, External_Name => "clFinish";
   --  Wait for all previously queued commands to complete.
   --  @param Item A live native queue.
   --  @return The native OpenCL status.

   function Create_Buffer
     (On_Context  : Context;
      Flags       : Mem_Flags;
      Size        : Size_T;
      Host_Ptr    : System.Address;
      Errcode_Ret : access Int) return Mem
     with Import, Convention => C, External_Name => "clCreateBuffer";
   --  Create one owned memory reference on success.
   --  @param On_Context The native parent context.
   --  @param Flags Native creation flags, subject to the OpenCL contract.
   --  @param Size Allocation size in native bytes.
   --  @param Host_Ptr Null or host storage per the selected flags.
   --  @param Errcode_Ret Optional writable status storage.
   --  @return The memory handle, or null on failure.

   function Retain_Mem_Object
     (Item : Mem) return Int
     with Import, Convention => C, External_Name => "clRetainMemObject";
   --  Acquire one additional native memory reference on success.
   --  @param Item A live native memory object.
   --  @return The native OpenCL status.

   function Release_Mem_Object
     (Item : Mem) return Int
     with Import, Convention => C, External_Name => "clReleaseMemObject";
   --  Release one native memory reference.
   --  @param Item A live native memory object.
   --  @return The native OpenCL status.

   function Get_Mem_Object_Info
     (Item                 : Mem;
      Param_Name           : Mem_Info;
      Param_Value_Size     : Size_T;
      Param_Value          : System.Address;
      Param_Value_Size_Ret : access Size_T) return Int
     with Import, Convention => C, External_Name => "clGetMemObjectInfo";
   --  For a size query, pass zero and System.Null_Address and request the
   --  byte count via Param_Value_Size_Ret. For a value query, supply writable
   --  storage of at least Param_Value_Size bytes with the required alignment
   --  and lifetime. The caller interprets the bytes according to Param_Name.
   --  Param_Value_Size_Ret can be null when the byte count is not needed.
   --  @param Item A live native memory object.
   --  @param Param_Name Selector determining the native value layout.
   --  @param Param_Value_Size Capacity in bytes (zero for a size query).
   --  @param Param_Value Writable aligned storage or System.Null_Address.
   --  @param Param_Value_Size_Ret Optional writable byte count.
   --  @return The native OpenCL status.

   function Enqueue_Read_Buffer
     (Item                    : Command_Queue;
      Buffer                  : Mem;
      Blocking_Read           : Bool;
      Offset                  : Size_T;
      Size                    : Size_T;
      Ptr                     : System.Address;
      Num_Events_In_Wait_List : UInt;
      Event_Wait_List         : access constant Event;
      Event_Ret               : access Event) return Int
     with Import, Convention => C, External_Name => "clEnqueueReadBuffer";
   --  Enqueue a buffer transfer under the native OpenCL lifetime rules.
   --  @param Item A live native command queue.
   --  @param Buffer A live buffer in the same native context.
   --  @param Blocking_Read CL_TRUE or CL_FALSE.
   --  @param Offset Offset in buffer bytes.
   --  @param Size Number of bytes to transfer.
   --  @param Ptr Writable destination; must remain valid until completion.
   --  @param Num_Events_In_Wait_List Length of the native wait list.
   --  @param Event_Wait_List Null or access to the first contiguous event handle.
   --  @param Event_Ret Optional writable event handle storage.
   --  @return The native OpenCL status.

   function Enqueue_Write_Buffer
     (Item                    : Command_Queue;
      Buffer                  : Mem;
      Blocking_Write          : Bool;
      Offset                  : Size_T;
      Size                    : Size_T;
      Ptr                     : System.Address;
      Num_Events_In_Wait_List : UInt;
      Event_Wait_List         : access constant Event;
      Event_Ret               : access Event) return Int
     with Import, Convention => C, External_Name => "clEnqueueWriteBuffer";
   --  Enqueue a buffer transfer under the native OpenCL lifetime rules.
   --  @param Item A live native command queue.
   --  @param Buffer A live buffer in the same native context.
   --  @param Blocking_Write CL_TRUE or CL_FALSE.
   --  @param Offset Offset in buffer bytes.
   --  @param Size Number of bytes to transfer.
   --  @param Ptr Read-only source; must remain valid until completion.
   --  @param Num_Events_In_Wait_List Length of the native wait list.
   --  @param Event_Wait_List Null or access to the first contiguous event handle.
   --  @param Event_Ret Optional writable event handle storage.
   --  @return The native OpenCL status.

   function Create_Program_With_Source
     (On_Context  : Context;
      Count       : UInt;
      Strings     : access Source_Char_Pointer;
      Lengths     : access constant Size_T;
      Errcode_Ret : access Int) return Program
     with Import, Convention => C, External_Name => "clCreateProgramWithSource";
   --  Create one owned program reference without compiling.
   --  Strings points to Count contiguous source pointers.
   --  Lengths is null or points to Count contiguous native size_t values.
   --  A null Lengths or zero element selects NUL-terminated input.
   --  Errcode_Ret is optional; keep all storage live through the call.

   function Retain_Program
     (Item : Program) return Int
     with Import, Convention => C, External_Name => "clRetainProgram";
   --  Acquire one native program reference on success.

   function Create_Program_With_Binary
     (On_Context    : Context;
      Num_Devices   : UInt;
      Device_List   : access constant Device_ID;
      Lengths       : access constant Size_T;
      Binaries      : access Binary_Byte_Pointer;
      Binary_Status : access Int;
      Errcode_Ret   : access Int) return Program
     with Import, Convention => C, External_Name => "clCreateProgramWithBinary";
   --  Create one program reference from device-specific binaries (core 1.0).
   --  Device_List, Lengths and Binaries each address Num_Devices contiguous
   --  elements in the same order. Binaries are opaque bytes, not C strings.
   --  Binary_Status is null or addresses Num_Devices writable statuses.
   --  Errcode_Ret is optional. The specification returns null on failure, but
   --  some runtimes return a live reference with an error; release it.
   --  @param On_Context The native parent context.
   --  @param Num_Devices Number of devices, at least 1.
   --  @param Device_List Access to the first of Num_Devices identities.
   --  @param Lengths Access to the first of Num_Devices native byte counts.
   --  @param Binaries Access to the first of Num_Devices binary pointers.
   --  @param Binary_Status Optional per-device load statuses.
   --  @param Errcode_Ret Optional writable status storage.
   --  @return The program handle, or null on failure.

   function Release_Program
     (Item : Program) return Int
     with Import, Convention => C, External_Name => "clReleaseProgram";
   --  Release one native program reference.

   function Build_Program
     (Item        : Program;
      Num_Devices : UInt;
      Device_List : access constant Device_ID;
      Options     : access constant Interfaces.C.char;
      Pfn_Notify  : Program_Notify;
      User_Data   : System.Address) return Int
     with Import, Convention => C, External_Name => "clBuildProgram";
   --  Device_List and Options are nullable under the native contract.
   --  A null Pfn_Notify selects synchronous compilation.

   function Compile_Program
     (Item                 : Program;
      Num_Devices          : UInt;
      Device_List          : access constant Device_ID;
      Options              : access constant Interfaces.C.char;
      Num_Input_Headers    : UInt;
      Input_Headers        : access constant Program;
      Header_Include_Names : access Source_Char_Pointer;
      Pfn_Notify           : Program_Notify;
      User_Data            : System.Address) return Int
     with Import, Convention => C, External_Name => "clCompileProgram";
   --  Pair each source header with one NUL-terminated include name.
   --  With zero headers pass null for both arrays. Null notification waits.
   --  @param Item Target source program.
   --  @param Num_Devices Number of devices, zero for null Device_List.
   --  @param Device_List First borrowed device identity, or null.
   --  @param Options NUL-terminated compiler options, or null.
   --  @param Num_Input_Headers Number of elements in each header array.
   --  @param Input_Headers First source program handle, or null.
   --  @param Header_Include_Names First pointer slot, or null.
   --  @param Pfn_Notify Optional notification callback.
   --  @param User_Data Callback data; null without notification.
   --  @return Signed compilation status.

   function Link_Program
     (On_Context         : Context;
      Num_Devices        : UInt;
      Device_List        : access constant Device_ID;
      Options            : access constant Interfaces.C.char;
      Num_Input_Programs : UInt;
      Input_Programs     : access constant Program;
      Pfn_Notify         : Program_Notify;
      User_Data          : System.Address;
      Errcode_Ret        : access Int) return Program
     with Import, Convention => C, External_Name => "clLinkProgram";
   --  Link compiled objects or libraries. Null notification waits.
   --  Check both the returned program and Errcode_Ret before claiming ownership.
   --  @param On_Context Common input context.
   --  @param Num_Devices Number of devices, zero for null Device_List.
   --  @param Device_List First borrowed context device identity, or null.
   --  @param Options NUL-terminated linker options, or null.
   --  @param Num_Input_Programs Positive number of programs to link.
   --  @param Input_Programs First handle in the ordered input array.
   --  @param Pfn_Notify Optional notification callback.
   --  @param User_Data Callback data; null without notification.
   --  @param Errcode_Ret Optional writable native status.
   --  @return The native program identity or null.

   function Get_Program_Info
     (Item                 : Program;
      Param_Name           : Program_Info;
      Param_Value_Size     : Size_T;
      Param_Value          : System.Address;
      Param_Value_Size_Ret : access Size_T) return Int
     with Import, Convention => C, External_Name => "clGetProgramInfo";
   --  For a size query, pass zero and System.Null_Address and request the
   --  byte count via Param_Value_Size_Ret. For a value query, supply writable
   --  storage of at least Param_Value_Size bytes with the required alignment
   --  and lifetime. The caller interprets the bytes according to Param_Name.
   --  Param_Value_Size_Ret can be null when the byte count is not needed.

   function Get_Program_Build_Info
     (Item                 : Program;
      On_Device            : Device_ID;
      Param_Name           : Program_Build_Info;
      Param_Value_Size     : Size_T;
      Param_Value          : System.Address;
      Param_Value_Size_Ret : access Size_T) return Int
     with Import, Convention => C, External_Name => "clGetProgramBuildInfo";
   --  For a size query, pass zero and System.Null_Address and request the
   --  byte count via Param_Value_Size_Ret. For a value query, supply writable
   --  storage of at least Param_Value_Size bytes with the required alignment
   --  and lifetime. The caller interprets the bytes according to Param_Name.
   --  Param_Value_Size_Ret can be null when the byte count is not needed.

   function Create_Kernel
     (On_Program  : Program;
      Kernel_Name : access constant Interfaces.C.char;
      Errcode_Ret : access Int) return Kernel
     with Import, Convention => C, External_Name => "clCreateKernel";
   --  Create one owned kernel reference from an executable program.
   --  Keep the read-only NUL-terminated Kernel_Name live through the call.
   --  Errcode_Ret is nullable and receives the native creation status.

   function Retain_Kernel
     (Item : Kernel) return Int
     with Import, Convention => C, External_Name => "clRetainKernel";
   --  Acquire one native kernel reference on success.

   function Release_Kernel
     (Item : Kernel) return Int
     with Import, Convention => C, External_Name => "clReleaseKernel";
   --  Release one native kernel reference.

   function Get_Kernel_Info
     (Item                 : Kernel;
      Param_Name           : Kernel_Info;
      Param_Value_Size     : Size_T;
      Param_Value          : System.Address;
      Param_Value_Size_Ret : access Size_T) return Int
     with Import, Convention => C, External_Name => "clGetKernelInfo";
   --  For a size query, pass zero and System.Null_Address and request the
   --  byte count via Param_Value_Size_Ret. For a value query, supply writable
   --  storage of at least Param_Value_Size bytes with the required alignment
   --  and lifetime. The caller interprets the bytes according to Param_Name.
   --  Param_Value_Size_Ret can be null when the byte count is not needed.

   function Get_Kernel_Arg_Info
     (Item                 : Kernel;
      Arg_Index            : UInt;
      Param_Name           : Kernel_Arg_Info;
      Param_Value_Size     : Size_T;
      Param_Value          : System.Address;
      Param_Value_Size_Ret : access Size_T) return Int
     with Import, Convention => C, External_Name => "clGetKernelArgInfo";
   --  Zero-based argument index. Metadata may be unavailable even on OpenCL 1.2.
   --  For a size query, pass zero and System.Null_Address and request the
   --  byte count via Param_Value_Size_Ret. For a value query, supply writable
   --  storage of at least Param_Value_Size bytes with the required alignment
   --  and lifetime. The caller interprets the bytes according to Param_Name.
   --  Param_Value_Size_Ret can be null when the byte count is not needed.

   function Get_Kernel_Work_Group_Info
     (Item                 : Kernel;
      On_Device            : Device_ID;
      Param_Name           : Kernel_Work_Group_Info;
      Param_Value_Size     : Size_T;
      Param_Value          : System.Address;
      Param_Value_Size_Ret : access Size_T) return Int
     with Import, Convention => C, External_Name => "clGetKernelWorkGroupInfo";
   --  For a size query, pass zero and System.Null_Address and request the
   --  byte count via Param_Value_Size_Ret. For a value query, supply writable
   --  storage of at least Param_Value_Size bytes with the required alignment
   --  and lifetime. The caller interprets the bytes according to Param_Name.
   --  Param_Value_Size_Ret can be null when the byte count is not needed.

   function Set_Kernel_Arg
     (Item      : Kernel;
      Arg_Index : UInt;
      Arg_Size  : Size_T;
      Arg_Value : System.Address) return Int
     with Import, Convention => C, External_Name => "clSetKernelArg";
   --  Zero-based index, native byte size, and address of read-only argument storage.
   --  Pass System.Null_Address where allowed (e.g. local memory). Argument bytes
   --  are copied during the call; the kernel does not retain memory objects.

   function Enqueue_ND_Range_Kernel
     (Item                    : Command_Queue;
      On_Kernel               : Kernel;
      Work_Dim                : UInt;
      Global_Work_Offset      : access constant Size_T;
      Global_Work_Size        : access constant Size_T;
      Local_Work_Size         : access constant Size_T;
      Num_Events_In_Wait_List : UInt;
      Event_Wait_List         : access constant Event;
      Event_Ret               : access Event) return Int
     with Import, Convention => C, External_Name => "clEnqueueNDRangeKernel";
   --  Enqueue without waiting for completion. Geometry pointers, when
   --  supplied, address Work_Dim contiguous native size_t values.
   --  Offsets, local sizes, wait list and event output may be null
   --  under the native contract. No Ada array descriptors are passed.

   function Retain_Event
     (Item : Event) return Int
     with Import, Convention => C, External_Name => "clRetainEvent";
   --  Acquire one additional event reference on success (core 1.0).
   --  @param Item A live event.
   --  @return The native OpenCL status.

   function Release_Event
     (Item : Event) return Int
     with Import, Convention => C, External_Name => "clReleaseEvent";
   --  Release one event reference; not cancellation (core 1.0).
   --  @param Item An event with an owned reference.
   --  @return The native OpenCL status.

   function Get_Event_Info
     (Item                 : Event;
      Param_Name           : Event_Info;
      Param_Value_Size     : Size_T;
      Param_Value          : System.Address;
      Param_Value_Size_Ret : access Size_T) return Int
     with Import, Convention => C, External_Name => "clGetEventInfo";
   --  Event metadata query (core 1.0).
   --  For a size query, pass zero and System.Null_Address and request the
   --  byte count via Param_Value_Size_Ret. For a value query, supply writable
   --  storage of at least Param_Value_Size bytes with the required alignment
   --  and lifetime. The caller interprets the bytes according to Param_Name.
   --  Param_Value_Size_Ret can be null when the byte count is not needed.
   --  @param Item A live event.
   --  @param Param_Name Selector determining the native value layout.
   --  @param Param_Value_Size Capacity in bytes (zero for a size query).
   --  @param Param_Value Writable aligned storage or System.Null_Address.
   --  @param Param_Value_Size_Ret Optional writable byte count.
   --  @return The native OpenCL status.

   function Wait_For_Events
     (Num_Events : UInt;
      Event_List : access constant Event) return Int
     with Import, Convention => C, External_Name => "clWaitForEvents";
   --  Host wait for a nonempty contiguous list of same-context events (core 1.0).
   --  @param Num_Events Number of elements in Event_List.
   --  @param Event_List Access to the first of Num_Events live event identities.
   --  @return The native OpenCL status.

   function Get_Event_Profiling_Info
     (Item                 : Event;
      Param_Name           : Profiling_Info;
      Param_Value_Size     : Size_T;
      Param_Value          : System.Address;
      Param_Value_Size_Ret : access Size_T) return Int
     with Import, Convention => C, External_Name => "clGetEventProfilingInfo";
   --  Event profiling query (core 1.0).
   --  For a size query, pass zero and System.Null_Address and request the
   --  byte count via Param_Value_Size_Ret. For a value query, supply writable
   --  storage of at least Param_Value_Size bytes with the required alignment
   --  and lifetime. The caller interprets the bytes according to Param_Name.
   --  Param_Value_Size_Ret can be null when the byte count is not needed.
   --  @param Item A live event.
   --  @param Param_Name Selector determining the native value layout.
   --  @param Param_Value_Size Capacity in bytes (zero for a size query).
   --  @param Param_Value Writable aligned storage or System.Null_Address.
   --  @param Param_Value_Size_Ret Optional writable byte count.
   --  @return The native OpenCL status.

   function Enqueue_Marker_With_Wait_List
     (Item                    : Command_Queue;
      Num_Events_In_Wait_List : UInt;
      Event_Wait_List         : access constant Event;
      Event_Ret               : access Event) return Int
     with Import, Convention => C, External_Name => "clEnqueueMarkerWithWaitList";
   --  Enqueue a marker (core 1.2). A nonempty list points to its first
   --  contiguous event; pass zero and null for an empty list.
   --  Optional writable Event_Ret must not alias the wait list.
   --  @param Item A live native queue.
   --  @param Num_Events_In_Wait_List Length of the native wait list.
   --  @param Event_Wait_List Null or access to the first contiguous event handle.
   --  @param Event_Ret Optional writable storage for the resulting owned event.
   --  @return The native OpenCL status.

   function Enqueue_Barrier_With_Wait_List
     (Item                    : Command_Queue;
      Num_Events_In_Wait_List : UInt;
      Event_Wait_List         : access constant Event;
      Event_Ret               : access Event) return Int
     with Import, Convention => C, External_Name => "clEnqueueBarrierWithWaitList";
   --  Enqueue a barrier (core 1.2), which also orders subsequent commands.
   --  Wait-list and output pointers follow the marker contract.
   --  @param Item A live native queue.
   --  @param Num_Events_In_Wait_List Length of the native wait list.
   --  @param Event_Wait_List Null or access to the first contiguous event handle.
   --  @param Event_Ret Optional writable storage for the resulting owned event.
   --  @return The native OpenCL status.

   function Create_Sub_Buffer
     (Buffer      : Mem;
      Flags       : Mem_Flags;
      Create_Type : Buffer_Create_Type;
      Create_Info : System.Address;
      Errcode_Ret : access Int) return Mem
     with Import, Convention => C, External_Name => "clCreateSubBuffer";
   --  Create one owned sub-buffer reference on success (core 1.1). The native
   --  sub-buffer keeps its parent alive; no separate Ada retain is implied.
   --  @param Buffer A live parent buffer, not itself a sub-buffer.
   --  @param Flags Native flags; access must be compatible with the parent.
   --  @param Create_Type The layout of Create_Info, e.g. Buffer_Create_Type_Region.
   --  @param Create_Info Address of a Buffer_Region for the region create type.
   --     Origin must be aligned to the device's CL_DEVICE_MEM_BASE_ADDR_ALIGN bits.
   --  @param Errcode_Ret Optional writable status storage.
   --  @return The sub-buffer handle, or null on failure.

   function Enqueue_Copy_Buffer
     (Item                    : Command_Queue;
      Src_Buffer              : Mem;
      Dst_Buffer              : Mem;
      Src_Offset              : Size_T;
      Dst_Offset              : Size_T;
      Size                    : Size_T;
      Num_Events_In_Wait_List : UInt;
      Event_Wait_List         : access constant Event;
      Event_Ret               : access Event) return Int
     with Import, Convention => C, External_Name => "clEnqueueCopyBuffer";
   --  Enqueue a device copy between buffers (core 1.0). Overlapping regions of
   --  one buffer are rejected natively with CL_MEM_COPY_OVERLAP.
   --  @param Item A live native command queue.
   --  @param Src_Buffer A live source buffer in the queue's context.
   --  @param Dst_Buffer A live destination buffer in the queue's context.
   --  @param Src_Offset Source byte offset.
   --  @param Dst_Offset Destination byte offset.
   --  @param Size Number of bytes to copy.
   --  @param Num_Events_In_Wait_List Length of the native wait list.
   --  @param Event_Wait_List Null or access to the first contiguous event handle.
   --  @param Event_Ret Optional writable event handle storage.
   --  @return The native OpenCL status.

   function Enqueue_Fill_Buffer
     (Item                    : Command_Queue;
      Buffer                  : Mem;
      Pattern                 : System.Address;
      Pattern_Size            : Size_T;
      Offset                  : Size_T;
      Size                    : Size_T;
      Num_Events_In_Wait_List : UInt;
      Event_Wait_List         : access constant Event;
      Event_Ret               : access Event) return Int
     with Import, Convention => C, External_Name => "clEnqueueFillBuffer";
   --  Enqueue a repeated-pattern device fill (core 1.2). The pattern bytes are
   --  copied during the call; Offset and Size must be multiples of Pattern_Size.
   --  @param Item A live native command queue.
   --  @param Buffer A live buffer in the queue's context.
   --  @param Pattern Address of Pattern_Size read-only bytes.
   --  @param Pattern_Size One of 1, 2, 4, 8, 16, 32, 64 or 128 bytes.
   --  @param Offset Byte offset of the filled region.
   --  @param Size Number of bytes to fill.
   --  @param Num_Events_In_Wait_List Length of the native wait list.
   --  @param Event_Wait_List Null or access to the first contiguous event handle.
   --  @param Event_Ret Optional writable event handle storage.
   --  @return The native OpenCL status.

   function Enqueue_Read_Buffer_Rect
     (Item                    : Command_Queue;
      Buffer                  : Mem;
      Blocking_Read           : Bool;
      Buffer_Origin           : access constant Size_T;
      Host_Origin             : access constant Size_T;
      Region                  : access constant Size_T;
      Buffer_Row_Pitch        : Size_T;
      Buffer_Slice_Pitch      : Size_T;
      Host_Row_Pitch          : Size_T;
      Host_Slice_Pitch        : Size_T;
      Ptr                     : System.Address;
      Num_Events_In_Wait_List : UInt;
      Event_Wait_List         : access constant Event;
      Event_Ret               : access Event) return Int
     with Import, Convention => C, External_Name => "clEnqueueReadBufferRect";
   --  Enqueue a rectangular buffer read (core 1.1).
   --  Origins and Region address three contiguous native size_t values each.
   --  Region is in bytes, rows and slices; zero pitches select the tight default.
   --  @param Item A live native command queue.
   --  @param Buffer A live buffer in the queue's context.
   --  @param Blocking_Read CL_TRUE or CL_FALSE.
   --  @param Buffer_Origin Byte, row and slice origin within the buffer.
   --  @param Host_Origin Byte, row and slice origin within host memory.
   --  @param Region Width in bytes, height in rows and depth in slices.
   --  @param Buffer_Row_Pitch Buffer bytes per row, or zero.
   --  @param Buffer_Slice_Pitch Buffer bytes per slice, or zero.
   --  @param Host_Row_Pitch Host bytes per row, or zero.
   --  @param Host_Slice_Pitch Host bytes per slice, or zero.
   --  @param Ptr Writable destination; must remain valid until completion.
   --  @param Num_Events_In_Wait_List Length of the native wait list.
   --  @param Event_Wait_List Null or access to the first contiguous event handle.
   --  @param Event_Ret Optional writable event handle storage.
   --  @return The native OpenCL status.

   function Enqueue_Write_Buffer_Rect
     (Item                    : Command_Queue;
      Buffer                  : Mem;
      Blocking_Write          : Bool;
      Buffer_Origin           : access constant Size_T;
      Host_Origin             : access constant Size_T;
      Region                  : access constant Size_T;
      Buffer_Row_Pitch        : Size_T;
      Buffer_Slice_Pitch      : Size_T;
      Host_Row_Pitch          : Size_T;
      Host_Slice_Pitch        : Size_T;
      Ptr                     : System.Address;
      Num_Events_In_Wait_List : UInt;
      Event_Wait_List         : access constant Event;
      Event_Ret               : access Event) return Int
     with Import, Convention => C, External_Name => "clEnqueueWriteBufferRect";
   --  Enqueue a rectangular buffer write (core 1.1).
   --  Origins and Region address three contiguous native size_t values each.
   --  Region is in bytes, rows and slices; zero pitches select the tight default.
   --  @param Item A live native command queue.
   --  @param Buffer A live buffer in the queue's context.
   --  @param Blocking_Write CL_TRUE or CL_FALSE.
   --  @param Buffer_Origin Byte, row and slice origin within the buffer.
   --  @param Host_Origin Byte, row and slice origin within host memory.
   --  @param Region Width in bytes, height in rows and depth in slices.
   --  @param Buffer_Row_Pitch Buffer bytes per row, or zero.
   --  @param Buffer_Slice_Pitch Buffer bytes per slice, or zero.
   --  @param Host_Row_Pitch Host bytes per row, or zero.
   --  @param Host_Slice_Pitch Host bytes per slice, or zero.
   --  @param Ptr Read-only source; must remain valid until completion.
   --  @param Num_Events_In_Wait_List Length of the native wait list.
   --  @param Event_Wait_List Null or access to the first contiguous event handle.
   --  @param Event_Ret Optional writable event handle storage.
   --  @return The native OpenCL status.

   function Enqueue_Copy_Buffer_Rect
     (Item                    : Command_Queue;
      Src_Buffer              : Mem;
      Dst_Buffer              : Mem;
      Src_Origin              : access constant Size_T;
      Dst_Origin              : access constant Size_T;
      Region                  : access constant Size_T;
      Src_Row_Pitch           : Size_T;
      Src_Slice_Pitch         : Size_T;
      Dst_Row_Pitch           : Size_T;
      Dst_Slice_Pitch         : Size_T;
      Num_Events_In_Wait_List : UInt;
      Event_Wait_List         : access constant Event;
      Event_Ret               : access Event) return Int
     with Import, Convention => C, External_Name => "clEnqueueCopyBufferRect";
   --  Enqueue a rectangular device copy (core 1.1).
   --  Origins and Region address three contiguous native size_t values each.
   --  Region is in bytes, rows and slices; zero pitches select the tight default.
   --  @param Item A live native command queue.
   --  @param Src_Buffer A live source buffer in the queue's context.
   --  @param Dst_Buffer A live destination buffer in the queue's context.
   --  @param Src_Origin Byte, row and slice origin within the source.
   --  @param Dst_Origin Byte, row and slice origin within the destination.
   --  @param Region Width in bytes, height in rows and depth in slices.
   --  @param Src_Row_Pitch Source bytes per row, or zero.
   --  @param Src_Slice_Pitch Source bytes per slice, or zero.
   --  @param Dst_Row_Pitch Destination bytes per row, or zero.
   --  @param Dst_Slice_Pitch Destination bytes per slice, or zero.
   --  @param Num_Events_In_Wait_List Length of the native wait list.
   --  @param Event_Wait_List Null or access to the first contiguous event handle.
   --  @param Event_Ret Optional writable event handle storage.
   --  @return The native OpenCL status.

   function Enqueue_Map_Buffer
     (Item                    : Command_Queue;
      Buffer                  : Mem;
      Blocking_Map            : Bool;
      Flags                   : Map_Flags;
      Offset                  : Size_T;
      Size                    : Size_T;
      Num_Events_In_Wait_List : UInt;
      Event_Wait_List         : access constant Event;
      Event_Ret               : access Event;
      Errcode_Ret             : access Int) return System.Address
     with Import, Convention => C, External_Name => "clEnqueueMapBuffer";
   --  Enqueue a buffer map (core 1.0) and return the mapped host address. A
   --  blocking map returns after the region is accessible; a nonblocking map's
   --  address must not be used until the map command completes. Access stops
   --  once a matching unmap is enqueued. The result is null on failure.
   --  @param Item A live host command queue.
   --  @param Buffer A live buffer in the queue's context.
   --  @param Blocking_Map CL_TRUE or CL_FALSE.
   --  @param Flags Map_Read, Map_Write, both, or Map_Write_Invalidate_Region alone.
   --  @param Offset Byte offset of the mapped region.
   --  @param Size Positive number of bytes to map.
   --  @param Num_Events_In_Wait_List Length of the native wait list.
   --  @param Event_Wait_List Null or access to the first contiguous event handle.
   --  @param Event_Ret Optional writable event handle storage.
   --  @param Errcode_Ret Optional writable status storage.
   --  @return The mapped host address, or System.Null_Address on failure.

   function Enqueue_Map_Image
     (Item                    : Command_Queue;
      Image                   : Mem;
      Blocking_Map            : Bool;
      Flags                   : Map_Flags;
      Origin                  : access constant Size_T;
      Region                  : access constant Size_T;
      Image_Row_Pitch         : access Size_T;
      Image_Slice_Pitch       : access Size_T;
      Num_Events_In_Wait_List : UInt;
      Event_Wait_List         : access constant Event;
      Event_Ret               : access Event;
      Errcode_Ret             : access Int) return System.Address
     with Import, Convention => C, External_Name => "clEnqueueMapImage";
   --  Enqueue an image map (core 1.0) and return the mapped host address. A
   --  blocking map returns after the region is accessible; a nonblocking map's
   --  address must not be used until the map command completes. Access stops
   --  once a matching unmap is enqueued. The result is null on failure.
   --  @param Item A live host command queue.
   --  @param Image A live image in the queue's context.
   --  @param Blocking_Map CL_TRUE or CL_FALSE.
   --  @param Flags Map_Read, Map_Write, both, or Map_Write_Invalidate_Region alone.
   --  @param Origin First of three native coordinates.
   --  @param Region First of three native extents in pixels.
   --  @param Image_Row_Pitch Required writable byte stride output.
   --  @param Image_Slice_Pitch Writable slice stride; optional for ordinary 2D images.
   --  @param Num_Events_In_Wait_List Length of the native wait list.
   --  @param Event_Wait_List Null or access to the first contiguous event handle.
   --  @param Event_Ret Optional writable event handle storage.
   --  @param Errcode_Ret Optional writable status storage.
   --  @return The mapped host address, or System.Null_Address on failure.

   function Enqueue_Unmap_Mem_Object
     (Item                    : Command_Queue;
      Memory                  : Mem;
      Mapped_Ptr              : System.Address;
      Num_Events_In_Wait_List : UInt;
      Event_Wait_List         : access constant Event;
      Event_Ret               : access Event) return Int
     with Import, Convention => C, External_Name => "clEnqueueUnmapMemObject";
   --  Enqueue an unmap (core 1.0) of an address returned by a map of Memory.
   --  Success means the command was accepted, not that the unmap completed.
   --  @param Item A live host command queue.
   --  @param Memory The mapped live memory object in the queue's context.
   --  @param Mapped_Ptr The exact address returned by the matching map.
   --  @param Num_Events_In_Wait_List Length of the native wait list.
   --  @param Event_Wait_List Null or access to the first contiguous event handle.
   --  @param Event_Ret Optional writable event handle storage.
   --  @return The native OpenCL status.

   function Create_Image
     (On_Context  : Context;
      Flags       : Mem_Flags;
      Format      : access constant Image_Format;
      Descriptor  : access constant Image_Desc;
      Host_Ptr    : System.Address;
      Errcode_Ret : access Int) return Mem
     with Import, Convention => C, External_Name => "clCreateImage";
   --  Create an image object (core 1.2). Fails with CL_INVALID_OPERATION if no
   --  device in the context supports images; a version report is not proof.
   --  @param On_Context The native parent context.
   --  @param Flags Native memory flags; zero selects CL_MEM_READ_WRITE.
   --  @param Format Address of one Image_Format, read during the call.
   --  @param Descriptor Address of one Image_Desc; Num_Mip_Levels and Num_Samples
   --     must be zero and Mem_Object null except for image-from-memory types.
   --  @param Host_Ptr Null, or host storage only with USE_HOST_PTR or COPY_HOST_PTR.
   --  @param Errcode_Ret Optional writable status storage.
   --  @return One owned image reference, or Null_Mem on failure.

   function Create_Image_2D
     (On_Context      : Context;
      Flags           : Mem_Flags;
      Format          : access constant Image_Format;
      Image_Width     : Size_T;
      Image_Height    : Size_T;
      Image_Row_Pitch : Size_T;
      Host_Ptr        : System.Address;
      Errcode_Ret     : access Int) return Mem
     with Import, Convention => C, External_Name => "clCreateImage2D";
   --  Create a 2D image (OpenCL 1.0; deprecated by 1.2 in favor of Create_Image).
   --  @param On_Context The native parent context.
   --  @param Flags Native memory flags; zero selects CL_MEM_READ_WRITE.
   --  @param Format Address of one Image_Format, read during the call.
   --  @param Image_Width Width in pixels, at least 1.
   --  @param Image_Height Height in pixels, at least 1.
   --  @param Image_Row_Pitch Zero when Host_Ptr is null; otherwise zero or a
   --     multiple of the element size at least width times element size.
   --  @param Host_Ptr Null, or host storage only with USE_HOST_PTR or COPY_HOST_PTR.
   --  @param Errcode_Ret Optional writable status storage.
   --  @return One owned image reference, or Null_Mem on failure.

   function Create_Image_3D
     (On_Context        : Context;
      Flags             : Mem_Flags;
      Format            : access constant Image_Format;
      Image_Width       : Size_T;
      Image_Height      : Size_T;
      Image_Depth       : Size_T;
      Image_Row_Pitch   : Size_T;
      Image_Slice_Pitch : Size_T;
      Host_Ptr          : System.Address;
      Errcode_Ret       : access Int) return Mem
     with Import, Convention => C, External_Name => "clCreateImage3D";
   --  Create a 3D image (OpenCL 1.0; deprecated by 1.2 in favor of Create_Image).
   --  @param On_Context The native parent context.
   --  @param Flags Native memory flags; zero selects CL_MEM_READ_WRITE.
   --  @param Format Address of one Image_Format, read during the call.
   --  @param Image_Width Width in pixels, at least 1.
   --  @param Image_Height Height in pixels, at least 1.
   --  @param Image_Depth Depth in pixels, greater than 1.
   --  @param Image_Row_Pitch Zero when Host_Ptr is null; else zero or a valid row pitch.
   --  @param Image_Slice_Pitch Zero when Host_Ptr is null; else zero or a multiple
   --     of the row pitch at least row pitch times height.
   --  @param Host_Ptr Null, or host storage only with USE_HOST_PTR or COPY_HOST_PTR.
   --  @param Errcode_Ret Optional writable status storage.
   --  @return One owned image reference, or Null_Mem on failure.

   function Get_Supported_Image_Formats
     (On_Context        : Context;
      Flags             : Mem_Flags;
      Image_Type        : Mem_Object_Type;
      Num_Entries       : UInt;
      Image_Formats     : access Image_Format;
      Num_Image_Formats : access UInt) return Int
     with Import, Convention => C, External_Name => "clGetSupportedImageFormats";
   --  List the union of formats supported by all devices in the context for
   --  one image type and access mode (core 1.0). Presence does not prove that
   --  every device in a multi-device context supports the format. The list is
   --  empty when no device supports images.
   --  @param On_Context The native context.
   --  @param Flags Kernel access to query, e.g. CL_MEM_READ_WRITE.
   --  @param Image_Type An image Mem_Object_Type value.
   --  @param Num_Entries Capacity of Image_Formats; zero for a count query.
   --  @param Image_Formats Null, or access to the first of Num_Entries records.
   --  @param Num_Image_Formats Optional writable total count.
   --  @return The native OpenCL status.

   function Get_Image_Info
     (Item                 : Mem;
      Param_Name           : Image_Info;
      Param_Value_Size     : Size_T;
      Param_Value          : System.Address;
      Param_Value_Size_Ret : access Size_T) return Int
     with Import, Convention => C, External_Name => "clGetImageInfo";
   --  Image-specific metadata query (core 1.0). CL_IMAGE_FORMAT returns one
   --  Image_Format; the size and pitch selectors return native size_t.
   --  For a size query, pass zero and System.Null_Address and request the
   --  byte count via Param_Value_Size_Ret. For a value query, supply writable
   --  storage of at least Param_Value_Size bytes with the required alignment
   --  and lifetime. The caller interprets the bytes according to Param_Name.
   --  Param_Value_Size_Ret can be null when the byte count is not needed.
   --  @param Item A live native image.
   --  @param Param_Name Selector determining the native value layout.
   --  @param Param_Value_Size Capacity in bytes (zero for a size query).
   --  @param Param_Value Writable aligned storage or System.Null_Address.
   --  @param Param_Value_Size_Ret Optional writable byte count.
   --  @return The native OpenCL status.

   function Enqueue_Read_Image
     (Item                    : Command_Queue;
      Image                   : Mem;
      Blocking_Read           : Bool;
      Origin                  : access constant Size_T;
      Region                  : access constant Size_T;
      Row_Pitch               : Size_T;
      Slice_Pitch             : Size_T;
      Ptr                     : System.Address;
      Num_Events_In_Wait_List : UInt;
      Event_Wait_List         : access constant Event;
      Event_Ret               : access Event) return Int
     with Import, Convention => C, External_Name => "clEnqueueReadImage";
   --  Enqueue an image read (core 1.0). Origin and Region each address
   --  three contiguous native size_t values, in pixels (and slices or layers).
   --  For a 2D image Origin (2) must be 0 and Region (2) must be 1.
   --  A blocking call returns only after host memory may be reused or read.
   --  @param Item A live host command queue in the image's context.
   --  @param Image A live image.
   --  @param Blocking_Read CL_TRUE or CL_FALSE.
   --  @param Origin Pixel origin X, Y, Z (or array index).
   --  @param Region Width, height and depth in pixels; none may be zero.
   --  @param Row_Pitch Host bytes per row, or zero for width times element size.
   --  @param Slice_Pitch Host bytes per slice; must be zero for 1D and 2D images.
   --  @param Ptr Writable destination; must remain valid until completion.
   --  @param Num_Events_In_Wait_List Length of the native wait list.
   --  @param Event_Wait_List Null or access to the first contiguous event handle.
   --  @param Event_Ret Optional writable event handle storage.
   --  @return The native OpenCL status.

   function Enqueue_Write_Image
     (Item                    : Command_Queue;
      Image                   : Mem;
      Blocking_Write          : Bool;
      Origin                  : access constant Size_T;
      Region                  : access constant Size_T;
      Input_Row_Pitch         : Size_T;
      Input_Slice_Pitch       : Size_T;
      Ptr                     : System.Address;
      Num_Events_In_Wait_List : UInt;
      Event_Wait_List         : access constant Event;
      Event_Ret               : access Event) return Int
     with Import, Convention => C, External_Name => "clEnqueueWriteImage";
   --  Enqueue an image write (core 1.0). Origin and Region each address
   --  three contiguous native size_t values, in pixels (and slices or layers).
   --  For a 2D image Origin (2) must be 0 and Region (2) must be 1.
   --  A blocking call returns only after host memory may be reused or read.
   --  @param Item A live host command queue in the image's context.
   --  @param Image A live image.
   --  @param Blocking_Write CL_TRUE or CL_FALSE.
   --  @param Origin Pixel origin X, Y, Z (or array index).
   --  @param Region Width, height and depth in pixels; none may be zero.
   --  @param Input_Row_Pitch Host bytes per row, or zero for width times element size.
   --  @param Input_Slice_Pitch Host bytes per slice; must be zero for 1D and 2D images.
   --  @param Ptr Read-only source; must remain valid until completion.
   --  @param Num_Events_In_Wait_List Length of the native wait list.
   --  @param Event_Wait_List Null or access to the first contiguous event handle.
   --  @param Event_Ret Optional writable event handle storage.
   --  @return The native OpenCL status.

   function Enqueue_Copy_Image
     (Item                    : Command_Queue;
      Src_Image               : Mem;
      Dst_Image               : Mem;
      Src_Origin              : access constant Size_T;
      Dst_Origin              : access constant Size_T;
      Region                  : access constant Size_T;
      Num_Events_In_Wait_List : UInt;
      Event_Wait_List         : access constant Event;
      Event_Ret               : access Event) return Int
     with Import, Convention => C, External_Name => "clEnqueueCopyImage";
   --  Enqueue a device copy between images (core 1.0). Both images must have
   --  exactly the same image format; overlapping regions of one image are
   --  rejected natively with CL_MEM_COPY_OVERLAP.
   --  Each origin and Region addresses three contiguous native size_t values in
   --  pixels (and slices or layers). For a 2D image the third origin value must
   --  be 0 and Region (2) must be 1.
   --  @param Item A live host command queue in the images' context.
   --  @param Src_Image A live source image.
   --  @param Dst_Image A live destination image.
   --  @param Src_Origin Pixel origin within the source.
   --  @param Dst_Origin Pixel origin within the destination.
   --  @param Region Width, height and depth in pixels; none may be zero.
   --  @param Num_Events_In_Wait_List Length of the native wait list.
   --  @param Event_Wait_List Null or access to the first contiguous event handle.
   --  @param Event_Ret Optional writable event handle storage.
   --  @return The native OpenCL status.

   function Enqueue_Copy_Image_To_Buffer
     (Item                    : Command_Queue;
      Src_Image               : Mem;
      Dst_Buffer              : Mem;
      Src_Origin              : access constant Size_T;
      Region                  : access constant Size_T;
      Dst_Offset              : Size_T;
      Num_Events_In_Wait_List : UInt;
      Event_Wait_List         : access constant Event;
      Event_Ret               : access Event) return Int
     with Import, Convention => C, External_Name => "clEnqueueCopyImageToBuffer";
   --  Enqueue a device copy from an image to a buffer (core 1.0). Pixels are
   --  written tightly packed, width times height times depth times element size.
   --  Each origin and Region addresses three contiguous native size_t values in
   --  pixels (and slices or layers). For a 2D image the third origin value must
   --  be 0 and Region (2) must be 1.
   --  @param Item A live host command queue in the objects' context.
   --  @param Src_Image A live source image.
   --  @param Dst_Buffer A live destination buffer.
   --  @param Src_Origin Pixel origin within the source.
   --  @param Region Width, height and depth in pixels; none may be zero.
   --  @param Dst_Offset Destination byte offset.
   --  @param Num_Events_In_Wait_List Length of the native wait list.
   --  @param Event_Wait_List Null or access to the first contiguous event handle.
   --  @param Event_Ret Optional writable event handle storage.
   --  @return The native OpenCL status.

   function Enqueue_Copy_Buffer_To_Image
     (Item                    : Command_Queue;
      Src_Buffer              : Mem;
      Dst_Image               : Mem;
      Src_Offset              : Size_T;
      Dst_Origin              : access constant Size_T;
      Region                  : access constant Size_T;
      Num_Events_In_Wait_List : UInt;
      Event_Wait_List         : access constant Event;
      Event_Ret               : access Event) return Int
     with Import, Convention => C, External_Name => "clEnqueueCopyBufferToImage";
   --  Enqueue a device copy from a buffer to an image (core 1.0). The buffer
   --  bytes are tightly packed, width times height times depth times element size.
   --  Each origin and Region addresses three contiguous native size_t values in
   --  pixels (and slices or layers). For a 2D image the third origin value must
   --  be 0 and Region (2) must be 1.
   --  @param Item A live host command queue in the objects' context.
   --  @param Src_Buffer A live source buffer.
   --  @param Dst_Image A live destination image.
   --  @param Src_Offset Source byte offset.
   --  @param Dst_Origin Pixel origin within the destination.
   --  @param Region Width, height and depth in pixels; none may be zero.
   --  @param Num_Events_In_Wait_List Length of the native wait list.
   --  @param Event_Wait_List Null or access to the first contiguous event handle.
   --  @param Event_Ret Optional writable event handle storage.
   --  @return The native OpenCL status.

   function Enqueue_Fill_Image
     (Item                    : Command_Queue;
      Image                   : Mem;
      Fill_Color              : System.Address;
      Origin                  : access constant Size_T;
      Region                  : access constant Size_T;
      Num_Events_In_Wait_List : UInt;
      Event_Wait_List         : access constant Event;
      Event_Ret               : access Event) return Int
     with Import, Convention => C, External_Name => "clEnqueueFillImage";
   --  Enqueue a device fill of an image region with one color (core 1.2). The
   --  color is four 32-bit components in R, G, B, A order: cl_float for
   --  normalized and floating-point channel types, cl_uint for unnormalized
   --  unsigned and cl_int for unnormalized signed types (one cl_float for
   --  CL_DEPTH). It is converted to the image format by the runtime.
   --  Each origin and Region addresses three contiguous native size_t values in
   --  pixels (and slices or layers). For a 2D image the third origin value must
   --  be 0 and Region (2) must be 1.
   --  @param Item A live host command queue in the image's context.
   --  @param Image A live destination image.
   --  @param Fill_Color Address of the read-only color in the representation above.
   --  @param Origin Pixel origin of the filled region.
   --  @param Region Width, height and depth in pixels; none may be zero.
   --  @param Num_Events_In_Wait_List Length of the native wait list.
   --  @param Event_Wait_List Null or access to the first contiguous event handle.
   --  @param Event_Ret Optional writable event handle storage.
   --  @return The native OpenCL status.

   function Create_Sampler
     (On_Context        : Context;
      Normalized_Coords : Bool;
      Addressing        : Addressing_Mode;
      Filtering         : Filter_Mode;
      Errcode_Ret       : access Int) return Sampler
     with Import, Convention => C, External_Name => "clCreateSampler";
   --  Create one owned sampler reference on success (core 1.0). Deprecated in
   --  OpenCL 2.0, which is not removal: it remains the OpenCL 1.2 constructor.
   --  @param On_Context The native parent context.
   --  @param Normalized_Coords CL_TRUE or CL_FALSE.
   --  @param Addressing One of the Address_* values.
   --  @param Filtering Filter_Nearest or Filter_Linear.
   --  @param Errcode_Ret Optional writable status storage.
   --  @return The sampler handle, or null on failure.

   function Retain_Sampler
     (Item : Sampler) return Int
     with Import, Convention => C, External_Name => "clRetainSampler";
   --  Acquire one additional sampler reference on success (core 1.0).
   --  @param Item A live sampler.
   --  @return The native OpenCL status.

   function Release_Sampler
     (Item : Sampler) return Int
     with Import, Convention => C, External_Name => "clReleaseSampler";
   --  Release one sampler reference (core 1.0).
   --  @param Item A sampler with an owned reference.
   --  @return The native OpenCL status.

   function Get_Sampler_Info
     (Item                 : Sampler;
      Param_Name           : Sampler_Info;
      Param_Value_Size     : Size_T;
      Param_Value          : System.Address;
      Param_Value_Size_Ret : access Size_T) return Int
     with Import, Convention => C, External_Name => "clGetSamplerInfo";
   --  Sampler metadata query (core 1.0).
   --  For a size query, pass zero and System.Null_Address and request the
   --  byte count via Param_Value_Size_Ret. For a value query, supply writable
   --  storage of at least Param_Value_Size bytes with the required alignment
   --  and lifetime. The caller interprets the bytes according to Param_Name.
   --  Param_Value_Size_Ret can be null when the byte count is not needed.
   --  @param Item A live sampler.
   --  @param Param_Name Selector determining the native value layout.
   --  @param Param_Value_Size Capacity in bytes (zero for a size query).
   --  @param Param_Value Writable aligned storage or System.Null_Address.
   --  @param Param_Value_Size_Ret Optional writable byte count.
   --  @return The native OpenCL status.

   function Create_User_Event
     (On_Context  : Context;
      Errcode_Ret : access Int) return Event
     with Import, Convention => C, External_Name => "clCreateUserEvent";
   --  Create one owned user event (core 1.1). Its initial execution status is
   --  CL_SUBMITTED. Errcode_Ret is optional; the result is null on failure.
   --  @param On_Context A live context.
   --  @param Errcode_Ret Optional writable status storage.
   --  @return One owned event reference, or Null_Event on failure.

   function Set_User_Event_Status
     (Item             : Event;
      Execution_Status : Int) return Int
     with Import, Convention => C, External_Name => "clSetUserEventStatus";
   --  Set the execution status of a user event once (core 1.1) to CL_COMPLETE or
   --  a negative error value, which terminates commands waiting on it. Set waited-on
   --  user events before releasing any non-event OpenCL object.
   --  @param Item A live user event.
   --  @param Execution_Status CL_COMPLETE or negative.
   --  @return The native OpenCL status.

   function Create_Sub_Devices
     (In_Device       : Device_ID;
      Properties      : access constant Device_Partition_Property;
      Num_Devices     : UInt;
      Out_Devices     : access Device_ID;
      Num_Devices_Ret : access UInt) return Int
     with Import, Convention => C, External_Name => "clCreateSubDevices";
   --  Partition a device (core 1.2). Pass zero and null Out_Devices for a count
   --  query. A creating call supplies at least as many elements as the count and
   --  yields one owned reference per sub-device.
   --  @param In_Device The device to partition; it may itself be a sub-device.
   --  @param Properties Access to the first word of the zero-terminated list. A
   --     by-counts list also ends its counts with Device_Partition_By_Counts_List_End.
   --  @param Num_Devices Capacity of Out_Devices.
   --  @param Out_Devices Null, or access to the first of Num_Devices identities.
   --  @param Num_Devices_Ret Optional writable sub-device count.
   --  @return The native OpenCL status.

   function Retain_Device
     (Item : Device_ID) return Int
     with Import, Convention => C, External_Name => "clRetainDevice";
   --  Acquire one reference to a sub-device (core 1.2). A root device's count is
   --  unchanged and the call still succeeds.
   --  @param Item A live device.
   --  @return The native OpenCL status.

   function Release_Device
     (Item : Device_ID) return Int
     with Import, Convention => C, External_Name => "clReleaseDevice";
   --  Release one owned sub-device reference (core 1.2). A root device's count is
   --  unchanged. Releasing a reference that was not obtained is undefined.
   --  @param Item A sub-device with an owned reference.
   --  @return The native OpenCL status.

private
   type Platform_ID is new System.Address;
   type Device_ID is new System.Address;
   type Context is new System.Address;
   type Command_Queue is new System.Address;
   type Mem is new System.Address;
   type Event is new System.Address;
   type Program is new System.Address;
   type Kernel is new System.Address;
   type Sampler is new System.Address;
   Null_Platform : constant Platform_ID := Platform_ID (System.Null_Address);
   Null_Device : constant Device_ID := Device_ID (System.Null_Address);
   Null_Context : constant Context := Context (System.Null_Address);
   Null_Command_Queue : constant Command_Queue := Command_Queue (System.Null_Address);
   Null_Mem : constant Mem := Mem (System.Null_Address);
   Null_Event : constant Event := Event (System.Null_Address);
   Null_Program : constant Program := Program (System.Null_Address);
   Null_Kernel : constant Kernel := Kernel (System.Null_Address);
   Null_Sampler : constant Sampler := Sampler (System.Null_Address);
   pragma Convention (C, Image_Desc);
end OpenCL.Raw;
