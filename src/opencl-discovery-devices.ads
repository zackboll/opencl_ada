--  SPDX-License-Identifier: Apache-2.0

with OpenCL.Discovery.Versions;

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
   --  @param On_Platform The explicit borrowed platform to enumerate.
   --  @param Filter The types to match, or All_Types for no filtering.
   --  @param Budget Count bound and maximum number of fill attempts.
   --  @return The borrowed devices, No_Matching_Devices, or another failure.

   function Name (Item : Device; Budget : Limits := Default_Limits)
                  return Strings.Result;
   --  Query the device name.
   --  @param Item A borrowed device identity.
   --  @param Budget Information byte bound and maximum fill attempts.
   --  @return The validated name or a failure.
   function Vendor (Item : Device; Budget : Limits := Default_Limits)
                    return Strings.Result;
   --  Query the device vendor name.
   --  @param Item A borrowed device identity.
   --  @param Budget Information byte bound and maximum fill attempts.
   --  @return The validated vendor name or a failure.
   function Driver_Version (Item : Device; Budget : Limits := Default_Limits)
                            return Strings.Result;
   --  Query the device driver's version string.
   --  @param Item A borrowed device identity.
   --  @param Budget Information byte bound and maximum fill attempts.
   --  @return The validated driver version string or a failure.
   function Version (Item : Device; Budget : Limits := Default_Limits)
                     return Strings.Result;
   --  Query the device's OpenCL version string.
   --  @param Item A borrowed device identity.
   --  @param Budget Information byte bound and maximum fill attempts.
   --  @return The validated OpenCL version string or a failure.
   function Profile (Item : Device; Budget : Limits := Default_Limits)
                     return Strings.Result;
   --  Query the device's OpenCL profile string.
   --  @param Item A borrowed device identity.
   --  @param Budget Information byte bound and maximum fill attempts.
   --  @return The validated profile string or a failure.
   function Extensions (Item : Device; Budget : Limits := Default_Limits)
                        return Strings.Result;
   --  Query the space-separated extension string without parsing it.
   --  @param Item A borrowed device identity.
   --  @param Budget Information byte bound and maximum fill attempts.
   --  @return The validated extension string or a failure.

   function Kind (Item : Device; Budget : Limits := Default_Limits) return Types.Result;
   --  Query the device's full-width type mask.
   --  @param Item A borrowed device identity.
   --  @param Budget Information byte bound; this scalar query does not retry.
   --  @return The type mask, including any unknown flag bits, or a failure.

   function Vendor_ID (Item : Device; Budget : Limits := Default_Limits) return Counts.Result;
   --  Query the vendor-specific unsigned identifier.
   --  @param Item A borrowed device identity.
   --  @param Budget Information byte bound; this scalar query does not retry.
   --  @return The vendor ID or a failure.

   function Compute_Units (Item : Device; Budget : Limits := Default_Limits) return Counts.Result;
   --  Query the maximum compute-unit count.
   --  @param Item A borrowed device identity.
   --  @param Budget Information byte bound; this scalar query does not retry.
   --  @return The compute-unit count or a failure.

   function Max_Work_Item_Dimensions (Item : Device; Budget : Limits := Default_Limits)
                                      return Counts.Result;
   --  Query the maximum number of work-item dimensions.
   --  @param Item A borrowed device identity.
   --  @param Budget Information byte bound; this scalar query does not retry.
   --  @return The nonzero dimension count or a failure.

   function Max_Work_Group_Size (Item : Device; Budget : Limits := Default_Limits)
                                 return Sizes.Result;
   --  Query the maximum work-group size as a native size_t.
   --  @param Item A borrowed device identity.
   --  @param Budget Information byte bound; this scalar query does not retry.
   --  @return The native work-group limit or a failure.

   function Max_Work_Item_Sizes (Item : Device; Budget : Limits := Default_Limits)
                                 return Work_Items.Result;
   --  Query and validate one native size_t limit per reported dimension.
   --  @param Item A borrowed device identity.
   --  @param Budget Information byte bound and maximum dimension/array attempts.
   --  @return The one-based native size limits or a failure.

   function Global_Memory_Size (Item : Device; Budget : Limits := Default_Limits)
                                return Bytes.Result;
   --  Query the number of global memory bytes without narrowing.
   --  @param Item A borrowed device identity.
   --  @param Budget Information byte bound; this scalar query does not retry.
   --  @return The full-width memory byte count or a failure.

   function Local_Memory_Size (Item : Device; Budget : Limits := Default_Limits)
                               return Bytes.Result;
   --  Query CL_DEVICE_LOCAL_MEM_SIZE as a full-width cl_ulong byte count.

   function Address_Bits (Item : Device; Budget : Limits := Default_Limits)
                          return Counts.Result;
   --  Return 32 or 64, the width of the device address space.

   function Double_Precision (Item : Device; Budget : Limits := Default_Limits)
                               return Availability.Result;
   --  Whether the native double-precision configuration has any bits set.
   --  This OpenCL 1.2 query does not establish a particular language feature.

   function Supports_Out_Of_Order (Item : Device; Budget : Limits := Default_Limits)
                                   return Availability.Result;
   --  Whether the device advertises out-of-order host command queues.

   function Available (Item : Device; Budget : Limits := Default_Limits)
                       return Availability.Result;
   --  Query availability; reject any cl_bool other than CL_FALSE or CL_TRUE.
   --  @param Item A borrowed device identity.
   --  @param Budget Information byte bound; this scalar query does not retry.
   --  @return Ada Boolean availability or a failure.
   function Runtime_Version (Item : Device; Budget : Limits := Default_Limits)
                             return Versions.Reports.Result;
   --  Query the runtime version, independently of the OpenCL C compiler.
   --  @param Item A borrowed device identity.
   --  @param Budget Per-query byte and retry bounds.
   --  @return The observed version and its provenance, or a failure.

   function Extension_Inventory (Item : Device; Budget : Limits := Default_Limits)
                                 return Versions.Inventory;
   --  Report exact device extension names, with versions when available.
   --  Versioned replies must agree with the legacy extension name set.
   --  @param Item A borrowed device identity.
   --  @param Budget Per-query byte and retry bounds.
   --  @return A validated inventory or a failure.

   function Linker_Available (Item : Device; Budget : Limits := Default_Limits)
                              return Availability.Result;
   --  Query linker support independently of compiler support and version.
   --  @param Item A live device.
   --  @param Budget Bounds metadata storage.
   --  @return The validated OpenCL 1.2 linker flag or a query failure.

   function Compiler_Available (Item : Device; Budget : Limits := Default_Limits)
                                 return Availability.Result;
   --  Query the device's native compiler-availability flag for source or IL.
   --  @param Item A borrowed device identity.
   --  @param Budget Information byte bound; this scalar query does not retry.
   --  @return The validated flag or a failure.

   function OpenCL_C_Version (Item : Device; Budget : Limits := Default_Limits)
                              return Versions.Reports.Result;
   --  Report the backwards-compatible OpenCL C version, not the runtime version
   --  or the greatest entry in the compiler's supported version list.
   --  @param Item A borrowed device identity.
   --  @param Budget Per-query byte and retry bounds.
   --  @return The observed version (possibly unavailable) or a failure.

   function OpenCL_C_Versions (Item : Device; Budget : Limits := Default_Limits)
                               return Versions.Inventory;
   --  Query the OpenCL C version set, without synthesizing implied entries.
   --  @param Item A borrowed device identity.
   --  @param Budget Per-query byte and retry bounds.
   --  @return The validated inventory, an unavailable observation, or a failure.

   function OpenCL_C_Features (Item : Device; Budget : Limits := Default_Limits)
                               return Versions.Inventory;
   --  Report the optional feature macros explicitly returned by the device.
   --  @param Item A borrowed device identity.
   --  @param Budget Per-query byte and retry bounds.
   --  @return The validated inventory, an unavailable observation, or a failure.
end OpenCL.Discovery.Devices;