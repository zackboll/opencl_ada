--  SPDX-License-Identifier: Apache-2.0

private with Ada.Finalization;
with OpenCL.Buffers;
with OpenCL.Discovery;
with OpenCL.Images;
with OpenCL.Programs;
with OpenCL.Raw;
with OpenCL.Results;
with OpenCL.Samplers;

package OpenCL.Kernels is
   --  Named kernels, bounded metadata and typed arguments. See OpenCL.Execution
   --  for synchronous dispatch.
   --  The caller must synchronize access, closure and finalization of the
   --  same owner, and keep input owners and borrowed devices live during calls.

   type Kernel is limited private;
   --  Initially empty. An open owner holds one native reference. A live
   --  native kernel keeps its program, and transitively its context, alive
   --  independently of the Ada owners. Closing an owner need not destroy
   --  the native object if another native reference remains. Finalization
   --  attempts kernel release once. On failure it preserves potentially
   --  active argument references but attempts the independent pending release
   --  once, if present. After closure it tries each memory-object or sampler
   --  release at most twice. It contains exceptions; a refusing runtime may leave native
   --  references outstanding.

   Default_Max_Name_Bytes : constant Discovery.Native_Size := 4_096;
   --  Maximum temporary native name storage, including the terminating NUL.

   procedure Create
     (Owner : in out Kernel; On_Program : Programs.Program; Name : String;
      Result : out Results.Outcome;
      Max_Name_Bytes : Discovery.Native_Size := Default_Max_Name_Bytes);
   --  Pass the exact nonempty name plus one terminating NUL; embedded NUL
   --  is invalid. The runtime validates the name and executable. No implicit
   --  build or Ada retain of the program or context occurs.
   --  @param Owner An empty kernel owner; unchanged on failure.
   --  @param On_Program An open managed program, not a failed link.
   --  @param Name The exact function name bytes, with any valid lower bound.
   --  @param Result The creation outcome and native status when available.
   --  @param Max_Name_Bytes The native storage budget, including the NUL.

   procedure Close (Owner : in out Kernel; Result : out Results.Outcome);
   --  Kernel release failure leaves the owner open with all bindings intact.
   --  On kernel release success, the owner is closed even if an argument
   --  reference release fails. Call Close again or Retry_Cleanup to retry.
   --  An empty owner without cleanup obligations makes no native call.
   --  @param Owner The kernel owner.
   --  @param Result The release outcome.

   function Is_Open (Owner : Kernel) return Boolean;
   --  Test owner state without a native call.
   --  @param Owner The kernel owner.
   --  @return Whether Owner holds a reference.

   function Borrow (Owner : Kernel) return Raw.Kernel;
   --  No retain or ownership transfer. Do not release a borrowed identity.
   --  Independently retaining a kernel does not retain its argument objects.
   --  Raw users must maintain those lifetimes after managed closure. Direct
   --  Raw argument mutation invalidates managed bookkeeping assumptions.
   --  @param Owner The kernel owner.
   --  @return The native identity, or null if empty.

   subtype Program_Identity is Raw.Program;
   --  A borrowed native program identity, not an Ada Program owner.
   package Program_Identities is new Results.Scalars (Program_Identity);
   --  Results carrying borrowed program identities.
   package Context_Identities renames Programs.Context_Identities;
   --  Results carrying borrowed context identities.
   package Counts renames Programs.Counts;
   --  Results carrying full-width native unsigned counts.
   package Sizes is new Results.Scalars (Discovery.Native_Size);
   --  Results carrying native size_t work-group values.
   package Memory_Sizes is new Results.Scalars (Discovery.Byte_Count);
   --  Results carrying full-width native cl_ulong byte counts.

   subtype Argument_Index is Raw.UInt;
   --  Zero-based native cl_uint, checked against the native argument count.

   type Scalar_Representation is
     (Signed_8, Unsigned_8, Signed_16, Unsigned_16, Signed_32, Unsigned_32,
      Signed_64, Unsigned_64, Binary_32, Binary_64);
   type Binding_Kind is (Unset, Scalar, Buffer, Local_Memory, Uncertain, Image, Sampler);
   --  Image and Sampler follow the earlier literals, whose positions are
   --  unchanged. An exhaustive case statement over this type must add them.
   --  @enum Unset No managed assignment.
   --  @enum Scalar A typed scalar value.
   --  @enum Buffer A buffer memory object.
   --  @enum Local_Memory A dynamic local memory request.
   --  @enum Uncertain A resource failure left the native value unknown.
   --  @enum Image An image memory object.
   --  @enum Sampler A sampler object.
   type Binding_State (Kind : Binding_Kind := Unset) is record
      case Kind is
         when Scalar => Representation : Scalar_Representation;
         when Local_Memory => Bytes : Discovery.Byte_Count;
         when others => null;
      end case;
   end record;
   package Argument_States is new Results.Scalars (Binding_State);
   package Readiness is new Results.Scalars (Boolean);

   subtype Tracked_Entry_Limit is Natural range 0 .. 4_096;
   type Argument_Limits is record
      Max_Entries : Tracked_Entry_Limit := 128;
      Max_Local_Argument_Bytes : Discovery.Byte_Count := 1_048_576;
      Max_Local_Total_Bytes : Discovery.Byte_Count := 4_194_304;
      Metadata : Discovery.Limits := Discovery.Default_Limits;
   end record;
   --  Per-call limits. At most one entry allocation per assignment; existing
   --  entries stay allocated until close. A lower limit can reject replacement.
   --  Byte budgets are host policy, not device or kernel capacity checks.
   Default_Argument_Limits : constant Argument_Limits := (others => <>);

   type Assignment_Result is record
      Assignment : Results.Outcome;
      Cleanup : Results.Outcome := (Kind => Results.Success, Status => <>);
   end record;
   --  Assignment carries the validation, retain or native assignment outcome.
   --  Cleanup independently carries a failed candidate or superseded release.
   --  Assignment success stands even if Cleanup failed. While cleanup is
   --  pending, setters reject locally; use Retry_Cleanup and then retry.

   procedure Set_Argument
     (Owner : in out Kernel; Index : Argument_Index; Value : Raw.Char;
      Result : out Assignment_Result; Limits : Argument_Limits := Default_Argument_Limits);
   --  Assign a signed 8-bit scalar. Typed setters specify ABI representation,
   --  not the kernel signature; callers must match the OpenCL C parameter.
   procedure Set_Argument
     (Owner : in out Kernel; Index : Argument_Index; Value : Raw.UChar;
      Result : out Assignment_Result; Limits : Argument_Limits := Default_Argument_Limits);
   --  Assign an unsigned 8-bit scalar.
   procedure Set_Argument
     (Owner : in out Kernel; Index : Argument_Index; Value : Raw.Short;
      Result : out Assignment_Result; Limits : Argument_Limits := Default_Argument_Limits);
   --  Assign a signed 16-bit scalar.
   procedure Set_Argument
     (Owner : in out Kernel; Index : Argument_Index; Value : Raw.UShort;
      Result : out Assignment_Result; Limits : Argument_Limits := Default_Argument_Limits);
   --  Assign an unsigned 16-bit scalar.
   procedure Set_Argument
     (Owner : in out Kernel; Index : Argument_Index; Value : Raw.Int;
      Result : out Assignment_Result; Limits : Argument_Limits := Default_Argument_Limits);
   --  Assign a signed 32-bit scalar.
   procedure Set_Argument
     (Owner : in out Kernel; Index : Argument_Index; Value : Raw.UInt;
      Result : out Assignment_Result; Limits : Argument_Limits := Default_Argument_Limits);
   --  Assign an unsigned 32-bit scalar.
   procedure Set_Argument
     (Owner : in out Kernel; Index : Argument_Index; Value : Raw.Long;
      Result : out Assignment_Result; Limits : Argument_Limits := Default_Argument_Limits);
   --  Assign a signed 64-bit scalar.
   procedure Set_Argument
     (Owner : in out Kernel; Index : Argument_Index; Value : Raw.ULong;
      Result : out Assignment_Result; Limits : Argument_Limits := Default_Argument_Limits);
   --  Assign an unsigned 64-bit scalar.
   procedure Set_Argument
     (Owner : in out Kernel; Index : Argument_Index; Value : Raw.Float;
      Result : out Assignment_Result; Limits : Argument_Limits := Default_Argument_Limits);
   --  Assign an IEEE binary32 scalar on qualified targets.
   procedure Set_Argument
     (Owner : in out Kernel; Index : Argument_Index; Value : Raw.Double;
      Result : out Assignment_Result; Limits : Argument_Limits := Default_Argument_Limits);
   --  Assign an IEEE binary64 scalar on qualified targets; requires a matching
   --  executable, not universal device FP64 support.
   procedure Set_Argument
     (Owner : in out Kernel; Index : Argument_Index; Value : Buffers.Buffer;
      Result : out Assignment_Result; Limits : Argument_Limits := Default_Argument_Limits);
   --  On success hold one independent native reference per bound index.
   --  The managed Buffer owner is needed only during this call.
   procedure Set_Argument
     (Owner : in out Kernel; Index : Argument_Index; Value : Images.Image;
      Result : out Assignment_Result; Limits : Argument_Limits := Default_Argument_Limits);
   --  Pass the image's cl_mem handle. On success hold one independent native
   --  reference per bound index; the managed Image owner is needed only during
   --  this call. The kernel signature is not inspected: the parameter must be
   --  a compatible OpenCL C image type, and the image's kernel access mode
   --  must suit its access qualifier.
   --  @param Owner The kernel owner.
   --  @param Index Zero-based argument index.
   --  @param Value The open image to bind.
   --  @param Result Assignment and cleanup outcomes.
   --  @param Limits Per-call tracked-entry and metadata bounds.
   procedure Set_Argument
     (Owner : in out Kernel; Index : Argument_Index; Value : Samplers.Sampler;
      Result : out Assignment_Result; Limits : Argument_Limits := Default_Argument_Limits);
   --  Pass the sampler's cl_sampler handle for a sampler_t parameter, with the
   --  same ownership rules as for an image. The signature is not inspected.
   --  @param Owner The kernel owner.
   --  @param Index Zero-based argument index.
   --  @param Value The open sampler to bind.
   --  @param Result Assignment and cleanup outcomes.
   --  @param Limits Per-call tracked-entry and metadata bounds.
   procedure Set_Local_Argument
     (Owner : in out Kernel; Index : Argument_Index; Bytes : Discovery.Byte_Count;
      Result : out Assignment_Result; Limits : Argument_Limits := Default_Argument_Limits);
   --  Request positive dynamic local bytes, represented as native size_t.

   function Argument_State
     (Owner : Kernel; Index : Argument_Index; Budget : Discovery.Limits := Discovery.Default_Limits)
      return Argument_States.Result;
   --  Managed state at a valid index, including Unset and Uncertain.
   function Number_Of_Assigned_Arguments (Owner : Kernel) return Counts.Result;
   --  Number of known assigned indices. Does not count uncertain entries.
   function Arguments_Ready
     (Owner : Kernel; Budget : Discovery.Limits := Discovery.Default_Limits) return Readiness.Result;
   --  True if every native index has a known managed assignment (including
   --  the zero-argument case). Not a signature or execution check. Cleanup
   --  debt is reported separately and does not undo a committed assignment.
   function Bound_Local_Memory_Bytes (Owner : Kernel) return Memory_Sizes.Result;
   --  Sum of managed dynamic requests only. Fails if any state is uncertain.
   type Sampler_Identities is array (Positive range <>) of Raw.Sampler;
   --  Borrowed sampler identities; copying them retains nothing.

   function Bound_Samplers (Owner : Kernel) return Sampler_Identities;
   --  One borrowed identity for every index whose managed reference is a
   --  sampler, including a former sampler of an uncertain slot. No native
   --  call is made. Synchronize as for Argument_State.
   --  @param Owner The kernel owner.
   --  @return The identities in no particular order, possibly repeated.
   function Has_Pending_Cleanup (Owner : Kernel) return Boolean;
   --  Release debt, independent of whether the kernel is open.
   procedure Retry_Cleanup (Owner : in out Kernel; Result : out Results.Outcome);
   --  Retry only pending releases; when closed, attempt each remaining object
   --  once, with the release function of its own family. Returns the first error, preserving every failed obligation.

   type Work_Group_Dimensions is array (Positive range 1 .. 3) of Discovery.Native_Size
     with Convention => C;
   --  Ordered X, Y, Z dimensions; all zero if no size is required.
   package Dimension_Results is new Results.Scalars (Work_Group_Dimensions);
   --  Results carrying the three native compile-time dimensions.

   function Function_Name (Owner : Kernel; Budget : Discovery.Limits := Discovery.Default_Limits)
                          return Results.Strings.Result;
   --  @param Owner An open kernel.
   --  @param Budget Bounds native bytes including NUL and retrieval attempts.
   --  @return The complete function name without its terminator, or a failure.

   function Number_Of_Arguments (Owner : Kernel; Budget : Discovery.Limits := Discovery.Default_Limits)
                                 return Counts.Result;
   --  @param Owner An open kernel.
   --  @param Budget Bounds native metadata storage.
   --  @return The full native argument count, including zero, or a failure.

   function Reference_Count (Owner : Kernel; Budget : Discovery.Limits := Discovery.Default_Limits)
                            return Counts.Result;
   --  The native count is an observation, not a synchronization primitive.
   --  @param Owner An open kernel.
   --  @param Budget Bounds native metadata storage.
   --  @return The native reference count, or a failure.

   function Associated_Context (Owner : Kernel; Budget : Discovery.Limits := Discovery.Default_Limits)
                               return Context_Identities.Result;
   --  @param Owner An open kernel, even after the original context owner closes.
   --  @param Budget Bounds native metadata storage.
   --  @return The borrowed native context identity, or a failure.

   function Associated_Program (Owner : Kernel; Budget : Discovery.Limits := Discovery.Default_Limits)
                               return Program_Identities.Result;
   --  @param Owner An open kernel, even after the original program owner closes.
   --  @param Budget Bounds native metadata storage.
   --  @return The borrowed native program identity, or a failure.

   function Attributes (Owner : Kernel; Budget : Discovery.Limits := Discovery.Default_Limits)
                        return Results.Strings.Result;
   --  OpenCL 1.2 selector. Runtime errors are returned without fallback.
   --  @param Owner An open kernel.
   --  @param Budget Bounds native bytes including NUL and retrieval attempts.
   --  @return The complete attribute string (possibly empty), or a failure.

   function Work_Group_Size
     (Owner : Kernel; Device : Discovery.Device; Budget : Discovery.Limits := Discovery.Default_Limits)
      return Sizes.Result;
   --  The kernel-specific limit is not the device-wide limit. None of these
   --  independent observations by itself establishes a valid NDRange.
   --  @param Owner An open kernel.
   --  @param Device The explicit non-null borrowed device identity.
   --  @param Budget Bounds native metadata storage.
   --  @return The kernel's maximum work-group size for Device, or a failure.

   function Compile_Work_Group_Size
     (Owner : Kernel; Device : Discovery.Device; Budget : Discovery.Limits := Discovery.Default_Limits)
      return Dimension_Results.Result;
   --  @param Owner An open kernel.
   --  @param Device The explicit non-null borrowed device identity.
   --  @param Budget Bounds native metadata storage.
   --  @return The three required dimensions (or three zeros), or a failure.

   function Local_Memory_Size
     (Owner : Kernel; Device : Discovery.Device; Budget : Discovery.Limits := Discovery.Default_Limits)
      return Memory_Sizes.Result;
   --  Native query, including implementation requirements and (per spec)
   --  dynamic argument bytes. Do not add Bound_Local_Memory_Bytes to report
   --  actual consumption; execution may sum them as a conservative bound.
   --  @param Owner An open kernel.
   --  @param Device The explicit non-null borrowed device identity.
   --  @param Budget Bounds native metadata storage.
   --  @return Native local memory bytes, or a failure.

   function Preferred_Work_Group_Size_Multiple
     (Owner : Kernel; Device : Discovery.Device; Budget : Discovery.Limits := Discovery.Default_Limits)
      return Sizes.Result;
   --  OpenCL 1.1 query: an implementation-dependent performance hint, not an execution requirement.
   --  @param Owner An open kernel.
   --  @param Device The explicit non-null borrowed device identity.
   --  @param Budget Bounds native metadata storage.
   --  @return Native preferred size multiple, or a failure.

   function Private_Memory_Size
     (Owner : Kernel; Device : Discovery.Device; Budget : Discovery.Limits := Discovery.Default_Limits)
      return Memory_Sizes.Result;
   --  OpenCL 1.1 query: implementation-dependent minimum private memory per work-item.
   --  @param Owner An open kernel.
   --  @param Device The explicit non-null borrowed device identity.
   --  @param Budget Bounds native metadata storage.
   --  @return Native private memory bytes, or a failure.

private
   type Argument_Entry;
   type Entry_Access is access Argument_Entry;

   type Resource_Family is (No_Object, Memory_Object, Sampler_Object);
   --  One native reference owned by a slot or awaiting release.
   type Reference (Family : Resource_Family := No_Object) is record
      case Family is
         when No_Object      => null;
         when Memory_Object  => Memory : Raw.Mem;
         when Sampler_Object => Sampler : Raw.Sampler;
      end case;
   end record;

   type Argument_Entry is record
      Index : Argument_Index;
      State : Binding_State;
      Held : Reference;
      Local_Upper_Bound : Discovery.Byte_Count;
      Next : Entry_Access;
   end record;

   type Kernel is new Ada.Finalization.Limited_Controlled with record
      ID : Raw.Kernel := Raw.Null_Kernel;
      Entries : Entry_Access;
      Tracked : Tracked_Entry_Limit := 0;
      Pending : Reference;
   end record;

   overriding procedure Finalize (Owner : in out Kernel);
end OpenCL.Kernels;