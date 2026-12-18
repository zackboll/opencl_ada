--  SPDX-License-Identifier: Apache-2.0
--  Registry definitions copyright 2013-2026 The Khronos Group Inc.
--  C header definitions copyright (c) 2008-2026 The Khronos Group Inc.
--  Generated Ada adaptation; do not edit. See docs/provenance.md.
--  Regenerate with: python3 tools/generate_bindings.py
--  OpenCL-Docs v3.1.2 (219be24fc8947c68ee45b4d25b55a92b8f799f29)
--  OpenCL-Headers v2026.05.29 (6fe718c31a45fe25151362a72ef041c3a1047cbd)

with Interfaces;
with System;

package OpenCL.Raw is
   pragma Linker_Options ("-lOpenCL");

   type Int is new Interfaces.Integer_32;
   type UInt is new Interfaces.Unsigned_32;
   type Device_Type is new Interfaces.Unsigned_64;

   type Platform_ID is private;
   type Device_ID is private;
   Null_Platform : constant Platform_ID;
   Null_Device : constant Device_ID;

   Success : constant Int := 0;
   Device_Not_Found : constant Int := -1;
   Platform_Not_Found_KHR : constant Int := -1001;
   Device_Type_All : constant Device_Type := 16#FFFF_FFFF#;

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

private
   type Platform_ID is new System.Address;
   type Device_ID is new System.Address;
   Null_Platform : constant Platform_ID := Platform_ID (System.Null_Address);
   Null_Device : constant Device_ID := Device_ID (System.Null_Address);
end OpenCL.Raw;
