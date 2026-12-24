--  SPDX-License-Identifier: Apache-2.0

private with Ada.Finalization;
private with OpenCL.Raw;
with OpenCL.Discovery.Devices;
with OpenCL.Results;

package OpenCL.Devices.Partitioning is
   --  Partition a device into sub-devices (OpenCL 1.2) and own the references
   --  that creation returns. Borrowed identities are ordinary
   --  OpenCL.Discovery.Device values: use them with contexts, queues,
   --  programs, kernels, device queries and further partitioning.
   --
   --  OWNERSHIP. An owner holds exactly the native references it obtained: one
   --  per sub-device of a validated creation, or the single reference added by
   --  Retain. It never retains, releases or owns a parent, and it
   --  never releases an identity it did not acquire. Borrowing transfers
   --  nothing. Root devices are never retained, owned or released.
   --
   --  LIFETIME. A sub-device is deleted only after its references are released
   --  and the objects attached to it, such as command queues, are released. No
   --  Ada value extends a native lifetime by being held: after Close, do not use
   --  an identity borrowed here unless an object that is still open supplies it,
   --  or another owner acquired its own reference with Retain. Whether a
   --  runtime also keeps a parent alive for its sub-devices is not specified:
   --  keep the parent's owner open while you use the parent identity, and
   --  declare a child owner after its parent owner.
   --
   --  PENDING USER EVENTS RESTRICT RELEASE. A sub-device is a non-event
   --  object. While any command waits on an unsignaled user event, OpenCL
   --  leaves the behavior of releasing it undefined, whether by Close or by
   --  finalization. Signal first. Declaration order fixes the order of
   --  finalization only; it does not make a release safe. Nothing here
   --  signals, waits, flushes, finishes or starts a task.
   --
   --  Independent owners share no Ada state. Callers must synchronize use of
   --  one owner with its partitioning, closure and finalization.

   type Sub_Devices is limited private;
   --  Starts empty and cannot be copied. FINALIZATION MAKES ONE RELEASE PASS
   --  over the references still held. A reference whose release fails then is
   --  abandoned (leaked). Use Close to observe failures and to retry.

   type Compute_Unit_Counts is array (Positive range <>) of Discovery.Count;
   --  Requested compute units of each sub-device, in creation order.

   type Limits is record
      Max_Sub_Devices : Natural := 4_096;
      Max_List_Bytes  : Discovery.Native_Size := 65_536;
      Information     : Discovery.Limits := Discovery.Default_Limits;
   end record;
   --  Host resource bounds for one partition request.
   --  @field Max_Sub_Devices Maximum count entries and returned sub-devices.
   --  @field Max_List_Bytes Maximum bytes of the native property list, and
   --        separately of the returned handle array.
   --  @field Information Bounds the capability queries.

   Default_Limits : constant Limits := (others => <>);
   --  The default per-request bounds.

   type Partition_Stage is (Request, Capability, Count_Query, Creation, Created);
   --  The last step a partition request reached.
   --  @enum Request Local argument validation; no native call was made.
   --  @enum Capability Querying the parent's partition capabilities, or
   --        finding that they do not cover the request. clCreateSubDevices
   --        was not called.
   --  @enum Count_Query The count-only clCreateSubDevices call.
   --  @enum Creation The creating clCreateSubDevices call, or allocation of
   --        its storage.
   --  @enum Created The owner holds the new references.

   type Partition_Result is record
      Stage   : Partition_Stage := Request;
      Outcome : Results.Outcome;
   end record;
   --  Where a partition request stopped, and why.
   --  @field Stage The last step reached.
   --  @field Outcome Success only at Created. Invalid_Argument at Capability
   --        means the device does not advertise what was requested; no OpenCL
   --        status accompanies it. Native failures keep their exact status.

   procedure Partition_Equally
     (Owner : in out Sub_Devices; Parent : Discovery.Device;
      Units_Per_Device : Discovery.Count; Result : out Partition_Result;
      Budget : Limits := Default_Limits);
   --  Create as many sub-devices as possible with the same number of compute
   --  units (CL_DEVICE_PARTITION_EQUALLY). Remaining units are not used.
   --
   --  All three partition procedures behave alike. They check the parent's
   --  advertised schemes and limits, make one count query and at most one
   --  creating call, and never try another scheme. A version report is not
   --  consulted. References are taken only from a consistent reply: success,
   --  a count between one and the queried count, that many distinct non-null
   --  identities other than the parent, and no other identity written. Any
   --  other reply is Inconsistent_Response; nothing is then owned or released,
   --  so a defective runtime may leak objects.
   --  @param Owner Must be empty; acquires references only at Created.
   --  @param Parent A borrowed root device or sub-device.
   --  @param Units_Per_Device Positive compute units for each sub-device.
   --  @param Result The stage reached and its outcome.
   --  @param Budget Host resource bounds.

   procedure Partition_By_Counts
     (Owner : in out Sub_Devices; Parent : Discovery.Device;
      Counts : Compute_Unit_Counts; Result : out Partition_Result;
      Budget : Limits := Default_Limits);
   --  Create one sub-device per element of Counts
   --  (CL_DEVICE_PARTITION_BY_COUNTS). The number of sub-devices must equal the
   --  number of elements. See Partition_Equally for the shared behavior.
   --  @param Owner Must be empty; acquires references only at Created.
   --  @param Parent A borrowed root device or sub-device.
   --  @param Counts Nonempty, each positive, with a sum representable in
   --        cl_uint. Order is preserved in the native list.
   --  @param Result The stage reached and its outcome.
   --  @param Budget Host resource bounds.

   procedure Partition_By_Affinity_Domain
     (Owner : in out Sub_Devices; Parent : Discovery.Device;
      Domain : Discovery.Devices.Affinity_Domain; Result : out Partition_Result;
      Budget : Limits := Default_Limits);
   --  Create sub-devices whose compute units share part of the memory
   --  hierarchy (CL_DEVICE_PARTITION_BY_AFFINITY_DOMAIN). See
   --  Partition_Equally for the shared behavior.
   --  @param Owner Must be empty; acquires references only at Created.
   --  @param Parent A borrowed root device or sub-device.
   --  @param Domain Exactly one of the six named domain bits.
   --  @param Result The stage reached and its outcome.
   --  @param Budget Host resource bounds.

   procedure Retain
     (Owner : in out Sub_Devices; Item : Discovery.Device; Result : out Results.Outcome;
      Budget : Discovery.Limits := Discovery.Default_Limits);
   --  Acquire one additional native reference to a live sub-device, so that it
   --  outlives the owner that created it. The parent query comes first: a root
   --  device, whose native count never changes, is Invalid_Argument and is not
   --  retained. The owner then holds a collection of one.
   --  @param Owner Must be empty; acquires one reference only on success.
   --  @param Item A live borrowed sub-device identity.
   --  @param Result Outcome with the exact status of a failed query or retain.
   --  @param Budget Bounds the parent query.

   procedure Close (Owner : in out Sub_Devices; Result : out Results.Outcome);
   --  Release each held reference once, in creation order. A successful
   --  release is committed at once; a failed one stays held, and the others are
   --  still attempted. Calling Close again retries only what remains. Closing
   --  an empty owner makes no native call. See the package restriction on
   --  pending user events.
   --  @param Owner Empty after every reference has been released.
   --  @param Result Success, or the first failed release with its status.

   function Is_Open (Owner : Sub_Devices) return Boolean;
   --  Inspect only the Ada owner's state.
   --  @param Owner The sub-device owner.
   --  @return Whether any reference is still held.

   function Length (Owner : Sub_Devices) return Natural;
   --  The number of sub-devices in the collection, including any already released by a
   --  partly successful Close. Zero when the owner is empty.
   --  @param Owner The sub-device owner.
   --  @return The collection size.

   function Held_References (Owner : Sub_Devices) return Natural;
   --  The number of references not yet released.
   --  @param Owner The sub-device owner.
   --  @return A count between zero and Length.

   function Borrow (Owner : Sub_Devices; Index : Positive) return Discovery.Device;
   --  Borrow the identity at its position in the runtime's creation order.
   --  Nothing is retained.
   --  @param Owner Keep it open while the identity is used.
   --  @param Index A position from 1 to Length.
   --  @return The identity, or an invalid default identity if Index is outside
   --          the collection or that reference has been released.

   function Borrow_All (Owner : Sub_Devices) return Discovery.Devices.Device_List;
   --  Borrow every identity still held, in creation order. Nothing is retained.
   --  @param Owner Keep it open while the identities are used.
   --  @return The held identities; empty for an empty owner.

private
   type Native_Devices is array (Positive range <>) of aliased Raw.Device_ID
     with Convention => C;
   type Held_Flags is array (Positive range <>) of Boolean;

   --  Allocated before the creating call, so that no allocation can fail
   --  between acquiring references and recording them.
   type Block (Capacity : Natural) is record
      IDs  : Native_Devices (1 .. Capacity);
      Held : Held_Flags (1 .. Capacity);
   end record;
   type Block_Access is access Block;

   type Sub_Devices is new Ada.Finalization.Limited_Controlled with record
      Items  : Block_Access;
      Length : Natural := 0;
   end record;

   overriding procedure Finalize (Owner : in out Sub_Devices);
   --  @exclude
   --  @param Owner The owner leaving scope.
end OpenCL.Devices.Partitioning;
