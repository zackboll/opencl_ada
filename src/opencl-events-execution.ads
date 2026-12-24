--  SPDX-License-Identifier: Apache-2.0

with OpenCL.Execution;
with OpenCL.Kernels;

package OpenCL.Events.Execution is
   --  Validated asynchronous NDRange dispatch with an owned completion event.
   --  Enqueue acceptance does not establish successful command execution.

   type Submission_State is
     (Validation_Rejected, Metadata_Failed, Enqueue_Failed, Accepted,
      Accepted_Without_Event, Failure_With_Event);
   --  Classification of the last phase reached; no state means completed execution.
   --  @enum Validation_Rejected No enqueue; local check or unusable metadata without a native error.
   --  @enum Metadata_Failed No enqueue; a native preflight query or sampler retain
   --        returned an error (see Phase).
   --  @enum Enqueue_Failed Native enqueue failed without returning an event.
   --  @enum Accepted Native enqueue succeeded with a non-null event; the destination owns its reference.
   --  @enum Accepted_Without_Event Native enqueue succeeded but no event was returned.
   --  @enum Failure_With_Event Native enqueue failed and wrote an unowned event identity.

   type Preflight_Phase is
     (Destination, Dependency_List, Launch, Dependency_Marshalling, Validated, Sampler_Retention);
   --  Identifies which preflight phase last ran.
   --  @enum Destination Check that the destination event is closed.
   --  @enum Dependency_List Check the dependency identities and count bounds.
   --  @enum Launch Check owners, arguments, geometry and native launch metadata.
   --  @enum Dependency_Marshalling Allocate the native list and check event contexts.
   --  @enum Validated All preflight checks passed and native enqueue was called.
   --  @enum Sampler_Retention Preflight passed, but a sampler argument could
   --        not be retained; no enqueue was made.

   type Submission_Result is record
      State : Submission_State := Validation_Rejected;
      Phase : Preflight_Phase := Destination;
      Rejected_At : OpenCL.Execution.Validation_Step := OpenCL.Execution.No_Rejection;
      Validation : Results.Outcome;
      Local_Memory : OpenCL.Execution.Local_Memory_Report;
      Acquisition : Results.Outcome;
      Sampler_Cleanup : Results.Outcome := (Kind => Results.Success, Status => <>);
      Abandoned_Samplers : Natural := 0;
   end record;
   --  Preflight and acquisition outcomes are independent of command execution.
   --  @field State Last phase outcome, including inconsistent native event output.
   --  @field Phase Preflight phase that stopped progress, or Validated.
   --  @field Rejected_At Specific shared launch check that rejected the input, if any.
   --  @field Validation Binding outcome and original native query error, when present.
   --  @field Local_Memory Observations gathered during launch validation.
   --  @field Acquisition Event acquisition outcome; Status is present exactly when
   --         native enqueue ran and carries its original code, including success.
   --         Before enqueue this field has no status and should not be interpreted.
   --  @field Sampler_Cleanup First failed sampler release while undoing a
   --         launch that was not accepted; retry with Events.Close.
   --  @field Abandoned_Samplers Sampler references deliberately never released
   --         because the command may be pending without a usable event. A
   --         successful Sampler_Cleanup says nothing about these.

   procedure Enqueue
     (Queue : Command_Queues.Command_Queue; Item : Kernels.Kernel;
      Global_Size : OpenCL.Execution.Work_Vector; After : Dependencies; Owner : in out Event;
      Result : out Submission_Result;
      Global_Offset : OpenCL.Execution.Work_Vector := OpenCL.Execution.No_Geometry;
      Local_Size : OpenCL.Execution.Work_Vector := OpenCL.Execution.No_Geometry;
      Launch_Budget : OpenCL.Execution.Limits := OpenCL.Execution.Default_Limits;
      Dependency_Budget : Limits := Default_Limits);
   --  Validate, then enqueue once without waiting, polling or submitting queues.
   --  One reference to each sampler bound by the kernel is retained before the
   --  enqueue and, when the command is accepted with an event, held by Owner
   --  until that event is closed after the command has finished. A launch that
   --  is not accepted releases them. A launch without a usable event, including
   --  a native failure that nevertheless wrote one, may have been accepted: the
   --  references stay unreleased and are counted in Abandoned_Samplers.
   --  Explicitly Flush producer queues as needed for cross-queue progress.
   --  After acceptance, use Wait and Execution_Status on the returned event.
   --  For Accepted_Without_Event, the command was accepted but cannot be
   --  tracked individually; keep the same queue and explicitly synchronize it
   --  with Finish before conflicting operations. Do not resubmit. An unexpected
   --  event on native failure is never acquired or released by this operation.
   --  Keep owners and borrowed identities valid throughout the call. Synchronize
   --  against concurrent argument changes, closure and conflicting buffer use.
   --  After enqueue returns, sequential argument changes affect only later
   --  enqueues. Native release is not cancellation. For user events, from
   --  OpenCL.Events.User_Events or the borrowing bridge, satisfy pending
   --  user-event waits before releasing non-event OpenCL objects, as required
   --  by OpenCL. That includes the sampler rollback of a rejected launch.
   --  @param Queue Open host queue whose device has a compatible executable.
   --  @param Item Open same-context kernel with known arguments and no cleanup debt.
   --  @param Global_Size Positive extents in one to three ordered dimensions.
   --  @param After Live same-context dependencies, in native forwarding order, or empty.
   --  @param Owner Closed destination holding no samplers; opens only when
   --         native success returns an event.
   --  @param Result Preflight, local-memory and completion-event acquisition details.
   --  @param Global_Offset Empty for native null, or matching ordered offsets.
   --  @param Local_Size Empty for runtime selection, or matching uniform sizes.
   --         Required compile-time work-group sizes must be supplied explicitly.
   --  @param Launch_Budget Bounds total global work-items and launch metadata retrieval.
   --  @param Dependency_Budget Bounds dependency count and event context retrieval.
end OpenCL.Events.Execution;