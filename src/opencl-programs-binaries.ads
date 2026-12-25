--  SPDX-License-Identifier: Apache-2.0

with OpenCL.Buffers;
with OpenCL.Contexts;
with OpenCL.Discovery;
with OpenCL.Raw;
with OpenCL.Results;

package OpenCL.Programs.Binaries is
   --  Device-specific program binaries: native sizes, export of one selected
   --  device's binary, and managed creation from a previously obtained binary.
   --
   --  BINARIES ARE NOT PORTABLE. Do not assume a binary is accepted by another
   --  device, implementation, driver version, compiler version or
   --  architecture. Keep the source and fall back to it on rejection.
   --
   --  Bytes are opaque. Nothing here interprets, rewrites, compresses or
   --  validates them; only the runtime judges a binary. This package keeps no
   --  cache and defines no serialization format.
   --
   --  A created program is not yet built: call OpenCL.Programs.Build before
   --  creating kernels. Synchronize these operations with builds, closure and
   --  finalization of the same program owner. The native retrieval call takes
   --  no per-binary capacity, so a concurrent build could overrun a buffer.

   Default_Max_Binary_Bytes : constant Discovery.Native_Size := 67_108_864;
   --  64 MiB for any single binary by default.

   Default_Max_Total_Bytes : constant Discovery.Native_Size := 268_435_456;
   --  256 MiB of temporary binary storage for one operation by default.

   type Binary_Limits is record
      Max_Binary_Bytes : Discovery.Native_Size := Default_Max_Binary_Bytes;
      Max_Total_Bytes  : Discovery.Native_Size := Default_Max_Total_Bytes;
      Information      : Discovery.Limits := Discovery.Default_Limits;
   end record;
   --  Allocation limits for export and creation.
   --  @field Max_Binary_Bytes Largest single binary that is allocated.
   --  @field Max_Total_Bytes Largest sum of temporary binary bytes. An export
   --         counts every available binary of the program, plus a second copy
   --         of the selected one.
   --  @field Information Bounds device counts, metadata bytes and attempts.

   Default_Binary_Limits : constant Binary_Limits := (others => <>);
   --  The default export and creation limits.

   type Device_Binary is record
      Device : Discovery.Device;
      Size   : Discovery.Native_Size := 0;
   end record;
   --  One associated device and the size of its binary.
   --  @field Device Borrowed identity associated with the program.
   --  @field Size Binary bytes; zero means no binary is available.

   type Device_Binary_List is array (Positive range <>) of Device_Binary;
   --  Associated devices in the runtime's CL_PROGRAM_DEVICES order.

   package Size_Lists is new Results.Sequences (Device_Binary, Device_Binary_List);
   --  Result carrying every associated device and its binary size.

   function Binary_Sizes (Owner : Program; Budget : Discovery.Limits := Discovery.Default_Limits)
                          return Size_Lists.Result;
   --  Query binary sizes in native device order. Some runtimes reject this
   --  query (for example with CL_INVALID_PROGRAM) before any successful
   --  build; that status is preserved. The device list is read again after the
   --  sizes: if it changed, the whole query is retried within
   --  Budget.Max_Attempts and then reported as Retry_Exhausted. A change that
   --  is undone between those two reads cannot be detected.
   --  @param Owner An open program.
   --  @param Budget Bounds devices, metadata bytes and retrieval attempts.
   --  @return Every associated device with its size, or a failure.

   package Sizes is new Results.Scalars (Discovery.Native_Size);
   --  Result carrying one native binary size.

   function Binary_Size
     (Owner : Program; Device : Discovery.Device; Budget : Discovery.Limits := Discovery.Default_Limits)
      return Sizes.Result;
   --  Query binary availability for one associated device. A successful zero
   --  means the runtime has no binary for that device. The size is taken from
   --  the same confirmed device list as Binary_Sizes, matched by identity.
   --  @param Owner An open program.
   --  @param Device A borrowed identity associated with Owner.
   --  @param Budget Bounds devices, metadata bytes and retrieval attempts.
   --  @return The binary size in bytes, or a failure.

   type Binary_Class is (No_Binary, Compiled_Object, Library, Executable, Unrecognized);
   --  Interpretation of CL_PROGRAM_BINARY_TYPE (OpenCL 1.2).
   --  @enum No_Binary No binary is associated with the device.
   --  @enum Compiled_Object A compiled object, not linked.
   --  @enum Library A library of compiled objects.
   --  @enum Executable An executable. It does not mean that this program has
   --                   been built.
   --  @enum Unrecognized A value this binding does not name.

   type Binary_Type_Information is record
      Class : Binary_Class;
      Code  : Raw.Program_Binary_Type;
   end record;
   --  Interpretation and exact native value.
   --  @field Class Interpretation of the native value.
   --  @field Code The unmodified native binary type.

   package Binary_Types is new Results.Scalars (Binary_Type_Information);
   --  Result of the binary type query.

   function Binary_Type
     (Owner : Program; Device : Discovery.Device; Budget : Discovery.Limits := Discovery.Default_Limits)
      return Binary_Types.Result;
   --  Query the binary type for one associated device (OpenCL 1.2).
   --  @param Owner An open program.
   --  @param Device A borrowed identity associated with Owner.
   --  @param Budget Bounds devices, metadata bytes and retrieval attempts.
   --  @return The type and its exact native value, or a failure.

   type Export_State is (Export_Rejected, Export_Query_Failed, Binary_Unavailable, Exported);
   --  How far an export progressed.
   --  @enum Export_Rejected Rejected by the binding: owner, device or a limit,
   --                        including a destination that is too small.
   --  @enum Export_Query_Failed A metadata or retrieval query failed, returned
   --                            an inconsistent response or exceeded a
   --                            metadata bound or the attempt limit.
   --  @enum Binary_Unavailable Queries succeeded and the runtime reports no
   --                           binary for the device. Outcome.Kind is Success.
   --  @enum Exported The complete binary is in the destination.

   type Export_Result is record
      State   : Export_State := Export_Rejected;
      Outcome : Results.Outcome;
      Length  : Natural := 0;
   end record;
   --  Result of an export. Test State, not Outcome alone, before using bytes.
   --  @field State How far the export progressed.
   --  @field Outcome Binding classification and original native status, if any.
   --  @field Length Bytes written; zero unless State is Exported.

   procedure Export_Binary
     (Owner : Program; Device : Discovery.Device; Into : in out Buffers.Byte_Array;
      Result : out Export_Result; Budget : Binary_Limits := Default_Binary_Limits);
   --  Copy the complete binary of one associated device into the first Length
   --  elements of Into. Into is unchanged unless State is Exported, and its
   --  remaining elements are never changed. Use Binary_Size to size it; put
   --  large binaries on the heap.
   --
   --  Binaries are requested from the runtime for every device that has one,
   --  because some runtimes do not skip null destinations. The selected binary
   --  is retrieved twice. Device order and sizes are confirmed before
   --  Binary_Unavailable is reported or anything is allocated, again between
   --  the two retrievals and again after the second. A change is retried within
   --  the attempt limit and then reported as Retry_Exhausted. With unchanged
   --  metadata, bytes the runtime left unwritten, or that differ between the
   --  two retrievals, are reported as Inconsistent_Response, so a runtime whose
   --  binary differs between two consecutive retrievals cannot be exported.
   --  Retrieval has no capacity argument, so these checks cannot contain a
   --  runtime that writes more than it reported.
   --  @param Owner An open program.
   --  @param Device A borrowed identity associated with Owner.
   --  @param Into Destination with any valid lower bound.
   --  @param Result State, outcome and written length.
   --  @param Budget Bounds allocations, metadata and attempts.

   type Creation_State is
     (Creation_Rejected, Context_Query_Failed, Creation_Failed, Binary_Rejected, Contradictory_Response, Created);
   --  How far creation from a binary progressed.
   --  @enum Creation_Rejected Rejected by the binding before creation.
   --  @enum Context_Query_Failed The device membership query failed.
   --  @enum Creation_Failed The native creation call failed for a reason other
   --                        than the binary.
   --  @enum Binary_Rejected The creation status or the device's binary status
   --                        is CL_INVALID_BINARY.
   --  @enum Contradictory_Response Success was reported without a program or
   --                               a successful binary status, or no
   --                               creation status was written.
   --  @enum Created The owner holds the new, unbuilt program.

   type Creation_Result is record
      State         : Creation_State := Creation_Rejected;
      Outcome       : Results.Outcome;
      Binary_Status : Results.Runtime_Status;
      Cleanup       : Results.Outcome := (Kind => Results.Success, Status => <>);
   end record;
   --  Result of creation, with the two native statuses kept apart.
   --  @field State How far creation progressed.
   --  @field Outcome Binding classification and exact creation status, if any.
   --  @field Binary_Status The exact per-device load status, present only if
   --         the runtime wrote it.
   --  @field Cleanup Release of a native reference that was returned but not
   --         published. Its status is present exactly when a release was tried.
   --         A refused release is not retried and leaves that reference behind.

   procedure Create_From_Binary
     (Owner : in out Program; On_Context : Contexts.Context; Device : Discovery.Device;
      Binary : Buffers.Byte_Array; Result : out Creation_Result;
      Budget : Binary_Limits := Default_Binary_Limits);
   --  Create a program for one explicitly selected device from a previously
   --  obtained binary, without building it. The bytes are copied for the
   --  duration of the call. On any failure Owner is unchanged. Some runtimes
   --  return a program together with an error status (observed on AMD with
   --  CL_INVALID_BINARY). Every non-null handle that is returned but not
   --  published, whatever the statuses say, is released exactly once and
   --  reported in Result.Cleanup.
   --  @param Owner An empty program owner.
   --  @param On_Context An open managed context; not retained by Ada.
   --  @param Device A borrowed identity belonging to On_Context.
   --  @param Binary Opaque nonempty bytes, with any valid lower bound.
   --  @param Result State, native statuses and cleanup.
   --  @param Budget Bounds allocations and the membership query.

end OpenCL.Programs.Binaries;
