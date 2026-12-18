--  SPDX-License-Identifier: Apache-2.0

with Interfaces;
with Interfaces.C;
with OpenCL.Raw;
with OpenCL.Results;

package OpenCL.Discovery is
   --  Typed, stateless discovery over the system OpenCL loader.

   type Platform is private;
   --  Borrowed platform identity. A default-initialized identity is invalid.

   type Device is private;
   --  Borrowed device identity. A default-initialized identity is invalid.

   subtype Count is Interfaces.Unsigned_32;
   --  Full-width OpenCL unsigned count or identifier.

   subtype Byte_Count is Interfaces.Unsigned_64;
   --  Full-width OpenCL byte count (cl_ulong).

   subtype Native_Size is Interfaces.C.size_t;
   --  Native C size_t; no narrowing to Ada Natural.

   type Limits is record
      Max_Platforms         : Natural := 4_096;
      Max_Devices           : Natural := 4_096;
      Max_Information_Bytes : Native_Size := 1_048_576;
      Max_Attempts          : Positive := 3;
   end record;
   --  Per-call limits for discovery enumeration and information queries.
   --  @field Max_Platforms Maximum platform slots per enumeration.
   --  @field Max_Devices Maximum device slots per platform enumeration.
   --  @field Max_Information_Bytes Maximum C buffer bytes per information query.
   --  @field Max_Attempts Maximum retrieval attempts, including the first.

   Default_Limits : constant Limits := (others => <>);
   --  The default per-operation resource limits.

   package Strings renames Results.Strings;
   --  One-based Ada strings without the terminating C NUL.

private
   type Platform is record
      ID : Raw.Platform_ID := Raw.Null_Platform;
   end record;

   type Device is record
      ID : Raw.Device_ID := Raw.Null_Device;
   end record;
end OpenCL.Discovery;