--  SPDX-License-Identifier: Apache-2.0

package OpenCL.Discovery.Devices is
   --  Enumeration and typed information for borrowed device identities.

   type Device_Type is new Interfaces.Unsigned_64;
   --  Device type flags. Use 'or' to combine filters; query results may
   --  contain additional bits from the runtime.

   Default_Device : constant Device_Type := Device_Type (Raw.Device_Type_Default);
   --  Match the runtime's default device for the selected platform.
   CPU : constant Device_Type := Device_Type (Raw.Device_Type_CPU);
   --  Match CPU devices.
   GPU : constant Device_Type := Device_Type (Raw.Device_Type_GPU);
   --  Match GPU devices.
   Accelerator : constant Device_Type := Device_Type (Raw.Device_Type_Accelerator);
   --  Match dedicated accelerator devices.
   Custom : constant Device_Type := Device_Type (Raw.Device_Type_Custom);
   --  Match custom devices.
   All_Types : constant Device_Type := Device_Type (Raw.Device_Type_All);
   --  OpenCL's special mask for enumeration without type filtering.

   type Device_List is array (Positive range <>) of Device;
   --  One-based device identities in runtime enumeration order.

   type Work_Item_List is array (Positive range <>) of Native_Size;
   --  One native work-item limit per dimension; index 1 is OpenCL dimension 0.

   package Lists is new Results.Sequences (Device, Device_List);
   --  Result of enumerating devices for a selected platform.
   package Types is new Results.Scalars (Device_Type);
   --  Result of querying device type flags.
   package Counts is new Results.Scalars (Count);
   --  Result of querying an unsigned identifier or count.
   package Sizes is new Results.Scalars (Native_Size);
   --  Result of querying a native size_t value.
   package Bytes is new Results.Scalars (Byte_Count);
   --  Result of querying a full-width cl_ulong byte count.
   package Availability is new Results.Scalars (Boolean);
   --  Result of querying a validated OpenCL Boolean.
   package Work_Items is new Results.Sequences (Native_Size, Work_Item_List);
   --  Result of querying the per-dimension work-item limits.

   function Enumerate
     (On_Platform : Platform; Filter : Device_Type := All_Types;
      Budget : Limits := Default_Limits) return Lists.Result;
   --  Enumerate matching devices on On_Platform. Zero and unknown filter
   --  bits (except in All_Types) are rejected locally.

   function Name (Item : Device; Budget : Limits := Default_Limits)
                  return Strings.Result;
   --  Query the device name.
   function Vendor (Item : Device; Budget : Limits := Default_Limits)
                    return Strings.Result;
   --  Query the device vendor name.
   function Driver_Version (Item : Device; Budget : Limits := Default_Limits)
                            return Strings.Result;
   --  Query the device driver's version string.
   function Version (Item : Device; Budget : Limits := Default_Limits)
                     return Strings.Result;
   --  Query the device's OpenCL version string.
   function Profile (Item : Device; Budget : Limits := Default_Limits)
                     return Strings.Result;
   --  Query the device's OpenCL profile string.
   function Extensions (Item : Device; Budget : Limits := Default_Limits)
                        return Strings.Result;
   --  Query the space-separated extension string without parsing it.

   function Kind (Item : Device; Budget : Limits := Default_Limits) return Types.Result;
   --  Query the device's full-width type mask.
   function Vendor_ID (Item : Device; Budget : Limits := Default_Limits) return Counts.Result;
   --  Query the vendor-specific unsigned identifier.
   function Compute_Units (Item : Device; Budget : Limits := Default_Limits) return Counts.Result;
   --  Query the maximum compute-unit count.
   function Max_Work_Item_Dimensions (Item : Device; Budget : Limits := Default_Limits)
                                      return Counts.Result;
   --  Query the maximum number of work-item dimensions.
   function Max_Work_Group_Size (Item : Device; Budget : Limits := Default_Limits)
                                 return Sizes.Result;
   --  Query the maximum work-group size as a native size_t.
   function Max_Work_Item_Sizes (Item : Device; Budget : Limits := Default_Limits)
                                 return Work_Items.Result;
   --  Query and validate one native size_t limit per reported dimension.
   function Global_Memory_Size (Item : Device; Budget : Limits := Default_Limits)
                                return Bytes.Result;
   --  Query the number of global memory bytes without narrowing.
   function Available (Item : Device; Budget : Limits := Default_Limits)
                       return Availability.Result;
   --  Query availability; reject any cl_bool other than CL_FALSE or CL_TRUE.
end OpenCL.Discovery.Devices;