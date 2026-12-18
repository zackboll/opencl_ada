--  SPDX-License-Identifier: Apache-2.0

private with Ada.Finalization;
with Interfaces;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery;
with OpenCL.Raw;
with OpenCL.Results;

package OpenCL.Buffers is
   --  Ownership of one native buffer reference and bounded blocking transfers.
   --  Callers must synchronize use with creation, closure and finalization of
   --  the same owners and synchronize overlapping access to host storage.

   type Buffer is limited private;
   --  Starts empty and cannot be copied. Finalization attempts one best-effort
   --  release if open, suppressing failures and exceptions. No queue is used.

   type Kernel_Access is (Read_Write, Read_Only, Write_Only);
   --  Kernel access only; none of these modes restricts host reads or writes.
   --  @enum Read_Write Kernels may read and write the buffer.
   --  @enum Read_Only Kernels may only read the buffer.
   --  @enum Write_Only Kernels may only write the buffer.

   procedure Create
     (Owner : in out Buffer; On_Context : Contexts.Context;
      Bytes : Discovery.Byte_Count; Mode : Kernel_Access; Result : out Results.Outcome);
   --  Passes a null host pointer; no USE_HOST_PTR, COPY_HOST_PTR, ALLOC_HOST_PTR
   --  or other arbitrary flags. The native attachment keeps the context alive;
   --  no extra context retain or link to the Ada context owner is held.
   --  @param Owner Must be empty; acquires one reference only on validated success.
   --  @param On_Context Explicit open context owner, required only during Create.
   --  @param Bytes Positive allocation size representable by native size_t.
   --  @param Mode Kernel access qualifier.
   --  @param Result Outcome with the exact runtime status on native failure.

   procedure Close (Owner : in out Buffer; Result : out Results.Outcome);
   --  Closing an empty owner makes no native call. No Flush or Finish is issued.
   --  @param Owner Buffer owner; remains open if native release fails.
   --  @param Result Outcome with the exact runtime status on native failure.

   function Is_Open (Owner : Buffer) return Boolean;
   --  Inspect only the Ada owner's state.
   --  @param Owner The buffer owner.
   --  @return Whether Owner holds a reference; not a native validity check.

   function Borrow (Owner : Buffer) return Raw.Mem;
   --  No ownership is transferred. Keep the owner open while using the view.
   --  @param Owner The buffer owner.
   --  @return The exact native identity, or Raw.Null_Mem.

   subtype Flag_Mask is Raw.Mem_Flags;
   --  Full native memory flag bitfield, including unknown bits.
   subtype Memory_Kind is Raw.Mem_Object_Type;
   --  Full native object type, without translating unrecognized values.
   subtype Context_Identity is Command_Queues.Context_Identity;
   --  Borrowed native context identity. Keep the issuing buffer open while
   --  using it. Equality compares native identities, not Ada owners.

   package Sizes is new Results.Scalars (Discovery.Native_Size);
   --  Results carrying the full native byte count.
   package Masks is new Results.Scalars (Flag_Mask);
   --  Results carrying the full native flag mask.
   package Kinds is new Results.Scalars (Memory_Kind);
   --  Results carrying the full native object type.
   package Counts is new Results.Scalars (Discovery.Count);
   --  Results carrying the full native count.
   package Context_Identities is new Results.Scalars (Context_Identity);
   --  Results carrying a borrowed context identity.

   function Size (Owner : Buffer; Budget : Discovery.Limits := Discovery.Default_Limits) return Sizes.Result;
   --  Query the allocation size in bytes.
   --  @param Owner An open buffer owner.
   --  @param Budget Bounds native information storage.
   --  @return Native allocation size or a failure.

   function Flags (Owner : Buffer; Budget : Discovery.Limits := Discovery.Default_Limits) return Masks.Result;
   --  Query flags without dropping unknown bits.
   --  @param Owner An open buffer owner.
   --  @param Budget Bounds native information storage.
   --  @return Full native flag mask or a failure.

   function Object_Type (Owner : Buffer; Budget : Discovery.Limits := Discovery.Default_Limits) return Kinds.Result;
   --  Query the native object kind.
   --  @param Owner An open buffer owner.
   --  @param Budget Bounds native information storage.
   --  @return Native object type or a failure.

   function Reference_Count (Owner : Buffer; Budget : Discovery.Limits := Discovery.Default_Limits)
                             return Counts.Result;
   --  Reference counts are observations, not synchronization guarantees.
   --  @param Owner An open buffer owner.
   --  @param Budget Bounds native information storage.
   --  @return Full native reference count or a failure.

   function Associated_Context (Owner : Buffer; Budget : Discovery.Limits := Discovery.Default_Limits)
                                return Context_Identities.Result;
   --  Does not retain the context and does not require the original Ada owner.
   --  @param Owner An open buffer owner.
   --  @param Budget Bounds native information storage.
   --  @return Associated non-null borrowed native context identity or a failure.

   subtype Byte is Interfaces.Unsigned_8;
   --  One unsigned octet, matching a native unsigned char on qualified targets.

   type Byte_Array is array (Integer range <>) of Byte
     with Component_Size => 8, Alignment => 1;
   --  Contiguous octets, any Integer lower bound. For a transfer actual use
   --  an aliased object of unconstrained nominal subtype, initialized by an
   --  aggregate (e.g. A : aliased Byte_Array := [10 .. 17 => 0];).
   --  This permits Ada's explicit by-reference parameter passing without copies.

   Default_Max_Transfer_Bytes : constant Discovery.Native_Size := 1_048_576;
   --  Default one-MiB transfer cap, independent of the information-query budget.

   procedure Write
     (Queue : Command_Queues.Command_Queue; Owner : Buffer; Offset : Discovery.Byte_Count;
      Host : aliased in Byte_Array; Result : out Results.Outcome;
      Max_Transfer_Bytes : Discovery.Native_Size := Default_Max_Transfer_Bytes;
      Budget : Discovery.Limits := Discovery.Default_Limits);
   --  On success the native write has completed. No timeout or cancellation
   --  is provided. Does not retain owners or issue Flush or Finish.
   --  @param Queue Open queue in the same native context as Owner.
   --  @param Owner Open destination buffer.
   --  @param Offset Byte offset from the start of the device buffer.
   --  @param Host Aliased contiguous source; its positive length is the byte count.
   --  @param Result Local rejection or exact native failure status, or success.
   --  @param Max_Transfer_Bytes Maximum bytes for this call (zero disables transfers).
   --  @param Budget Bounds each validation information query, not transfer bytes.

   procedure Read
     (Queue : Command_Queues.Command_Queue; Owner : Buffer; Offset : Discovery.Byte_Count;
      Host : aliased in out Byte_Array; Result : out Results.Outcome;
      Max_Transfer_Bytes : Discovery.Native_Size := Default_Max_Transfer_Bytes;
      Budget : Discovery.Limits := Discovery.Default_Limits);
   --  On success the native read has completed. No timeout or cancellation
   --  is provided. A native read failure may leave destination bytes changed.
   --  Does not retain owners or issue Flush or Finish.
   --  @param Queue Open queue in the same native context as Owner.
   --  @param Owner Open source buffer.
   --  @param Offset Byte offset from the start of the device buffer.
   --  @param Host Aliased contiguous destination; its positive length is the byte count.
   --  @param Result Local rejection or exact native failure status, or success.
   --  @param Max_Transfer_Bytes Maximum bytes for this call (zero disables transfers).
   --  @param Budget Bounds each validation information query, not transfer bytes.

private
   type Buffer is new Ada.Finalization.Limited_Controlled with record
      ID : Raw.Mem := Raw.Null_Mem;
   end record;
   --  @exclude
   overriding procedure Finalize (Owner : in out Buffer);
   --  Try to release the reference if it is still owned.
   --  @param Owner The owner leaving scope.
   --  @exclude
end OpenCL.Buffers;