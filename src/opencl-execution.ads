--  SPDX-License-Identifier: Apache-2.0

with OpenCL.Command_Queues;
with OpenCL.Discovery;
with OpenCL.Kernels;
with OpenCL.Results;

package OpenCL.Execution is
   --  Bounded, synchronous dispatch of a managed kernel on one host queue.

   subtype Work_Size is Discovery.Byte_Count;
   --  Unsigned geometry input, checked against both host and device size_t.

   type Work_Vector is array (Integer range <>) of Work_Size;
   --  Elements in increasing index order correspond to X, Y, Z. The global
   --  vector must have one to three elements. Optional vectors can be empty.

   No_Geometry : constant Work_Vector := [1 .. 0 => 0];
   --  Omitted offsets or local sizes.

   type Limits is record
      Max_Global_Work_Items : Work_Size := 16_777_216;
      Information : Discovery.Limits := Discovery.Default_Limits;
   end record;
   --  Bounds host preflight work, not the native runtime's execution time.
   --  @field Max_Global_Work_Items Maximum product of global extents.
   --  @field Information Bounds metadata retrieval, including work-item limits.

   Default_Limits : constant Limits := (others => <>);

   type Execution_State is (Not_Enqueued, Enqueue_Failed, Completed, Completion_Unknown);
   --  Completed means queue-wide native completion, not a per-command status.

   type Validation_Step is
     (No_Rejection, Owners, Cleanup, Arguments, Queue_Context, Kernel_Context,
      Context_Compatibility, Queue_Device, Kernel_Program, Device_Executable,
      Geometry, Device_Dimensions, Device_Address_Width, Global_Product,
      Local_Product, Local_Divisibility, Device_Item_Limits, Device_Group_Limit,
      Kernel_Group_Limit, Required_Group, Managed_Local_Memory,
      Native_Local_Memory, Device_Local_Memory, Local_Memory_Capacity, Sampler_Retention);
   --  Where preflight stopped, if it rejected the launch.
   --  @enum Sampler_Retention Preflight passed, but a sampler argument could
   --        not be retained; no enqueue was made.

   type Byte_Observation (Present : Boolean := False) is record
      case Present is
         when True  => Bytes : Discovery.Byte_Count;
         when False => null;
      end case;
   end record;
   --  A successfully obtained byte count, including zero, or no observation.
   --  @field Present Whether the count was obtained.
   --  @field Bytes The original count, when present.

   type Capacity_Decision is (Not_Checked, Within_Bound, Exceeds_Bound);
   --  Whether the conservative upper bound was checked and fits.

   type Local_Memory_Report is record
      Managed_Dynamic : Byte_Observation;
      Native_Kernel   : Byte_Observation;
      Device_Capacity : Byte_Observation;
      Decision        : Capacity_Decision := Not_Checked;
   end record;
   --  Separate preflight observations. The policy rejects native bytes plus
   --  managed dynamic bytes above capacity; this can double-count and reject
   --  valid launches. It is not a measurement or resource availability promise.
   --  @field Managed_Dynamic Dynamic bytes from known managed arguments.
   --  @field Native_Kernel Unmodified CL_KERNEL_LOCAL_MEM_SIZE observation.
   --  @field Device_Capacity Unmodified CL_DEVICE_LOCAL_MEM_SIZE observation.
   --  @field Decision Result of comparing the conservative bound to capacity.

   type Execution_Result is record
      State : Execution_State := Not_Enqueued;
      Rejected_At : Validation_Step := No_Rejection;
      Validation : Results.Outcome;
      Enqueue_Status : Results.Runtime_Status;
      Finish_Status  : Results.Runtime_Status;
      Local_Memory   : Local_Memory_Report;
      Sampler_Cleanup : Results.Outcome := (Kind => Results.Success, Status => <>);
      Abandoned_Samplers : Natural := 0;
   end record;
   --  Validation preserves native metadata errors; native phase codes are
   --  present only when the corresponding phase ran, including on success.
   --  @field State Result of the last phase reached.
   --  @field Rejected_At Preflight step that prevented enqueue, or No_Rejection.
   --  @field Validation Binding outcome and any original native query error.
   --  @field Enqueue_Status Exact status if enqueue was called.
   --  @field Finish_Status Exact status if Finish was called.
   --  @field Local_Memory Observations taken before enqueue or rejection.
   --  @field Sampler_Cleanup First refused release of a sampler reference that
   --         Run retained. State still describes the launch.
   --  @field Abandoned_Samplers Sampler references Run retained and will never
   --         release: all of them when completion is unknown, otherwise those
   --         whose release was refused.

   function Run
     (Queue : Command_Queues.Command_Queue; Item : Kernels.Kernel;
      Global_Size : Work_Vector; Global_Offset : Work_Vector := No_Geometry;
      Local_Size : Work_Vector := No_Geometry; Budget : Limits := Default_Limits)
       return Execution_Result;
   --  Validate, enqueue once without events, then Finish once on acceptance.
   --  The executable binary-type query requires OpenCL 1.2. No implicit build,
   --  Flush, retry, timeout or cancellation. Finish can wait indefinitely and
   --  includes unrelated prior work on this queue. For out-of-order queues,
   --  establish dependencies before calling; Finish does not create them.
   --  On Completion_Unknown, do not assume output is ready or resubmit. Keep
   --  the queue open and explicitly Finish it before conflicting operations.
   --  One reference to each sampler argument is retained before the enqueue; a
   --  refused retain prevents it (Sampler_Retention). They are released after a
   --  failed enqueue or a successful Finish. On Completion_Unknown they are
   --  never released, so that replacing or closing the kernel cannot free a
   --  sampler which the unfinished command may still read.
   --  Native release is not cancellation. Callers synchronize execution with
   --  argument mutation, closure, finalization and conflicting buffer use.
   --  @param Queue An open queue whose device has the kernel's executable.
   --  @param Item An open same-context kernel with known arguments and no cleanup debt.
   --  @param Global_Size Positive extents with one to three ordered dimensions.
   --  @param Global_Offset Empty for native null; otherwise matching ordered offsets.
   --  @param Local_Size Empty for runtime selection, or matching positive uniform sizes.
   --         A required compile-time work-group size needs explicit matching dimensions.
   --  @param Budget Bounds total global work-items and metadata retrieval.
   --  @return Validation, enqueue and completion outcomes and local-memory observations.
end OpenCL.Execution;