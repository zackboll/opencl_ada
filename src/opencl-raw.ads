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
   Null_Platform : constant Platform_ID;
   Null_Device : constant Device_ID;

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

private
   type Platform_ID is new System.Address;
   type Device_ID is new System.Address;
   Null_Platform : constant Platform_ID := Platform_ID (System.Null_Address);
   Null_Device : constant Device_ID := Device_ID (System.Null_Address);
end OpenCL.Raw;
