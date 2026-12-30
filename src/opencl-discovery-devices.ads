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

   type Partition_Property is new Raw.Device_Partition_Property;
   --  One native signed pointer-width partition property word. Query results
   --  preserve values unknown to this binding. The most negative word marks
   --  unwritten query storage and is reported as Inconsistent_Response.

   Equally : constant Partition_Property := Partition_Property (Raw.Device_Partition_Equally);
   --  CL_DEVICE_PARTITION_EQUALLY.
   By_Counts : constant Partition_Property := Partition_Property (Raw.Device_Partition_By_Counts);
   --  CL_DEVICE_PARTITION_BY_COUNTS.
   By_Affinity_Domain : constant Partition_Property :=
     Partition_Property (Raw.Device_Partition_By_Affinity_Domain);
   --  CL_DEVICE_PARTITION_BY_AFFINITY_DOMAIN.

   type Partition_Property_List is array (Positive range <>) of Partition_Property;
   --  One-based native property words in runtime order.

   type Affinity_Domain is new Interfaces.Unsigned_64;
   --  cl_device_affinity_domain bits. Combine or test with 'or' and 'and';
   --  query results may contain additional bits from the runtime.

   NUMA : constant Affinity_Domain := Affinity_Domain (Raw.Device_Affinity_NUMA);
   --  Compute units sharing a NUMA node.
   L4_Cache : constant Affinity_Domain := Affinity_Domain (Raw.Device_Affinity_L4_Cache);
   --  Compute units sharing a level 4 data cache.
   L3_Cache : constant Affinity_Domain := Affinity_Domain (Raw.Device_Affinity_L3_Cache);
   --  Compute units sharing a level 3 data cache.
   L2_Cache : constant Affinity_Domain := Affinity_Domain (Raw.Device_Affinity_L2_Cache);
   --  Compute units sharing a level 2 data cache.
   L1_Cache : constant Affinity_Domain := Affinity_Domain (Raw.Device_Affinity_L1_Cache);
   --  Compute units sharing a level 1 data cache.
   Next_Partitionable : constant Affinity_Domain :=
     Affinity_Domain (Raw.Device_Affinity_Next_Partitionable);
   --  The first level, from NUMA to L1, along which the device can be divided.

   type Lineage (Is_Root : Boolean := True) is record
      case Is_Root is
         when True  => null;
         when False => Parent : Device;
      end case;
   end record;
   --  Whether a device is a root device or a sub-device of another device.
   --  @field Is_Root True when the runtime reported a null parent.
   --  @field Parent Borrowed identity of the parent; no reference is taken.

   package Partition_Lists is new Results.Sequences (Partition_Property, Partition_Property_List);
   --  Result of querying a partition property list.
   package Domains is new Results.Scalars (Affinity_Domain);
   --  Result of querying affinity domain bits.
   package Lineages is new Results.Scalars (Lineage);
   --  Result of querying a device's parent.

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

   function Parent (Item : Device; Budget : Limits := Default_Limits) return Lineages.Result;
   --  Query CL_DEVICE_PARENT_DEVICE (OpenCL 1.2). A root device is a successful
   --  Lineage with Is_Root True, distinct from a failed query. A device
   --  reported as its own parent is Inconsistent_Response.
   --  @param Item A borrowed device identity.
   --  @param Budget Information byte bound; this scalar query does not retry.
   --  @return The lineage, or a failure with any native status.

   function Max_Sub_Devices (Item : Device; Budget : Limits := Default_Limits) return Counts.Result;
   --  Query CL_DEVICE_PARTITION_MAX_SUB_DEVICES (OpenCL 1.2). Zero is a valid
   --  observation for a device that cannot be divided.
   --  @param Item A borrowed device identity.
   --  @param Budget Information byte bound; this scalar query does not retry.
   --  @return The maximum sub-device count or a failure.

   function Partition_Properties (Item : Device; Budget : Limits := Default_Limits)
                                  return Partition_Lists.Result;
   --  Query the supported partition schemes (CL_DEVICE_PARTITION_PROPERTIES,
   --  OpenCL 1.2). An empty list means the device advertises no scheme, whether
   --  the runtime reported no bytes or a single zero. One final zero is
   --  accepted and removed; any other zero is Inconsistent_Response. Unknown
   --  values are preserved. A runtime version report is never consulted.
   --  @param Item A borrowed device identity.
   --  @param Budget Information byte bound and maximum fill attempts.
   --  @return The advertised schemes in runtime order, or a failure.

   function Partition_Affinity_Domains (Item : Device; Budget : Limits := Default_Limits)
                                        return Domains.Result;
   --  Query CL_DEVICE_PARTITION_AFFINITY_DOMAIN (OpenCL 1.2), preserving every
   --  bit. Zero means no domain is supported.
   --  @param Item A borrowed device identity.
   --  @param Budget Information byte bound; this scalar query does not retry.
   --  @return The full-width mask or a failure.

   function Partition_Type (Item : Device; Budget : Limits := Default_Limits)
                            return Partition_Lists.Result;
   --  Query the property list that created a sub-device
   --  (CL_DEVICE_PARTITION_TYPE, OpenCL 1.2). The words, including zero
   --  terminators, are returned as the runtime reported them; no bytes or a
   --  single zero (a root device) give an empty list. A nonempty list must end
   --  in zero, and a recognized scheme must have its specified shape, else
   --  Inconsistent_Response. A by-counts list may end in one or two zeros:
   --  some runtimes do not repeat the property-list terminator.
   --  @param Item A borrowed device identity.
   --  @param Budget Information byte bound and maximum fill attempts.
   --  @return The partition type words or a failure.

   function Reference_Count (Item : Device; Budget : Limits := Default_Limits) return Counts.Result;
   --  Query CL_DEVICE_REFERENCE_COUNT (OpenCL 1.2). A root device reports one.
   --  This is a runtime observation, not an ownership or synchronization
   --  decision; zero is Inconsistent_Response.
   --  @param Item A borrowed device identity.
   --  @param Budget Information byte bound; this scalar query does not retry.
   --  @return The positive native count or a failure.
end OpenCL.Discovery.Devices;