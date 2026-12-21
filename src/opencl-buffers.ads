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

   --  Synchronous device-side operations. Each validates locally and through
   --  native metadata, enqueues one native command without events, and only
   --  if the enqueue was accepted calls clFinish once on the same queue.
   --  Finish waits for all prior work on that queue, not just this command,
   --  and can block indefinitely. There is no Flush, retry, resubmission,
   --  timeout or cancellation, and no asynchronous form is provided.

   type Command_State is (Not_Enqueued, Enqueue_Failed, Completed, Completion_Unknown);
   --  Phase reached by a synchronous buffer command.
   --  @enum Not_Enqueued Validation rejected the request; no command was enqueued.
   --  @enum Enqueue_Failed Native enqueue returned an error; Finish was not called.
   --  @enum Completed Enqueue was accepted and the following clFinish succeeded.
   --  @enum Completion_Unknown Enqueue was accepted but clFinish failed. The
   --        command may still be running or may have finished; do not reuse the
   --        affected bytes or resubmit until the queue is synchronized again.

   type Command_Step is
     (No_Rejection, Owners, Zero_Length, Pattern_Size, Representation, Alignment,
      Transfer_Limit, Overlap, Source_Range, Destination_Range, Queue_Context,
      Source_Context, Destination_Context);
   --  Validation step that rejected the request, in evaluation order.
   --  @enum No_Rejection Validation succeeded.
   --  @enum Owners A queue or buffer owner was closed.
   --  @enum Zero_Length The byte count was zero.
   --  @enum Pattern_Size The fill pattern length is not a native pattern size.
   --  @enum Representation An offset or length does not fit native size_t.
   --  @enum Alignment A fill offset or length is not a multiple of the pattern size.
   --  @enum Transfer_Limit The byte count exceeds Max_Transfer_Bytes.
   --  @enum Overlap A copy within one buffer owner has overlapping regions.
   --  @enum Source_Range The source size query failed or the range exceeds it.
   --  @enum Destination_Range The destination size query failed or the range exceeds it.
   --  @enum Queue_Context The queue context query failed.
   --  @enum Source_Context The source context query failed or differs from the queue's.
   --  @enum Destination_Context The destination context query failed or differs.

   type Command_Result is record
      State          : Command_State := Not_Enqueued;
      Rejected_At    : Command_Step := No_Rejection;
      Validation     : Results.Outcome;
      Enqueue_Status : Results.Runtime_Status;
      Finish_Status  : Results.Runtime_Status;
   end record;
   --  Enqueue and completion statuses are kept separately and are present
   --  only when the corresponding native call was made, including success.
   --  @field State Phase reached; only Completed means the bytes are ready.
   --  @field Rejected_At Validation step that prevented enqueue, or No_Rejection.
   --  @field Validation Local rejection, preserved native query failure, or success.
   --  @field Enqueue_Status Exact native enqueue status, if enqueue was called.
   --  @field Finish_Status Exact native clFinish status, if Finish was called.

   procedure Copy
     (Queue : Command_Queues.Command_Queue; Source, Destination : Buffer;
      Source_Offset, Destination_Offset, Length : Discovery.Byte_Count;
      Result : out Command_Result;
      Max_Transfer_Bytes : Discovery.Native_Size := Default_Max_Transfer_Bytes;
      Budget : Discovery.Limits := Discovery.Default_Limits);
   --  Copy bytes between device buffers with clEnqueueCopyBuffer (core 1.0),
   --  then clFinish. All three owners stay owned by the caller.
   --  Overlap is detected only between regions of the same native buffer
   --  owner. Distinct owners whose storage aliases (for example sub-buffers
   --  of one parent created through Raw) are not detected; the native status,
   --  such as CL_MEM_COPY_OVERLAP, is then preserved in Enqueue_Status.
   --  @param Queue Open queue in the same native context as both buffers.
   --  @param Source Open source buffer owner.
   --  @param Destination Open destination buffer owner; may be Source.
   --  @param Source_Offset Byte offset in Source.
   --  @param Destination_Offset Byte offset in Destination.
   --  @param Length Positive byte count, checked against both buffer sizes.
   --  @param Result Validation, enqueue and completion outcomes.
   --  @param Max_Transfer_Bytes Maximum bytes for this call (zero disables copies).
   --  @param Budget Bounds each validation information query.

   procedure Fill
     (Queue : Command_Queues.Command_Queue; Owner : Buffer; Pattern : aliased in Byte_Array;
      Offset, Length : Discovery.Byte_Count; Result : out Command_Result;
      Max_Transfer_Bytes : Discovery.Native_Size := Default_Max_Transfer_Bytes;
      Budget : Discovery.Limits := Discovery.Default_Limits);
   --  Fill a region by repeating Pattern with native clEnqueueFillBuffer
   --  (core 1.2), then clFinish. The pattern is never emulated with host
   --  writes. The native call copies the pattern bytes before returning.
   --  @param Queue Open queue in the same native context as Owner.
   --  @param Owner Open destination buffer owner.
   --  @param Pattern 1, 2, 4, 8, 16, 32, 64 or 128 bytes, in native byte order.
   --  @param Offset Byte offset, a multiple of Pattern'Length.
   --  @param Length Positive byte count, a multiple of Pattern'Length.
   --  @param Result Validation, enqueue and completion outcomes.
   --  @param Max_Transfer_Bytes Maximum bytes for this call (zero disables fills).
   --  @param Budget Bounds each validation information query.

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