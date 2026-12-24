--  SPDX-License-Identifier: Apache-2.0

private with Ada.Finalization;
with OpenCL.Buffers;

package OpenCL.Events.Transfers is
   --  Nonblocking buffer reads and writes through binding-owned staging memory.
   --
   --  Caller storage is never forwarded to a nonblocking native transfer. A
   --  write copies the caller's bytes into private staging before enqueue, so
   --  the caller may modify or discard its array once Enqueue_Write returns.
   --  A read targets private staging; bytes reach the caller only through
   --  Copy_Result after successful completion is established. This costs one
   --  extra host copy per transfer; the API is deliberately not zero-copy.
   --
   --  For possibly accepted work, reclaim only after host synchronization:
   --  successful clWaitForEvents, a single-event wait returning -14 with negative
   --  execution confirmed, or successful clFinish of the retained queue. A query
   --  is never a host synchronization point. Termination alone permits neither
   --  reclamation nor publication. Failed reads never expose bytes.
   --
   --  State         Meaning; permitted operations
   --  Empty         Initial or closed. Enqueue_*; Close is a no-op.
   --  Pending       Accepted with an owned event. Poll, Wait, Synchronize,
   --                Borrow. Close refuses without releasing anything.
   --  Unknown       Accepted with an owned event; the last observation was
   --                inconclusive (failed wait/query). As for Pending.
   --  Untracked     Native success without an event, or native failure with
   --                an unexpected (never adopted) event. Staging may still be
   --                accessed. Synchronize only; Close refuses.
   --  Needs_Sync    Poll saw CL_COMPLETE. Wait or Synchronize before host use.
   --  Failed_Needs_Sync  Negative terminal status. Wait or Synchronize;
   --                Close refuses and preserves staging and both references.
   --  Completed     Synchronized success. Copy_Result (reads), Borrow, Close.
   --  Failed        Synchronized failure. Borrow, Close.
   --                No read data is ever exposed.
   --  Queue_Finished  clFinish succeeded without an exact per-command status.
   --                Close. No read data is exposed.
   --  Cleanup_Debt  Staging reclaimed; an event and/or queue release failed, or
   --                a rejected enqueue deferred its queue release. Close
   --                releases exactly the outstanding references.
   --
   --  Transitions: Empty -> Pending | Untracked on acceptance; Empty ->
   --  Empty on rejection, or Cleanup_Debt if the rollback queue release
   --  failed or was deferred. Poll: Pending/Unknown -> Pending | Unknown | Needs_Sync |
   --  Failed_Needs_Sync. Wait or Synchronize: see below; failed Finish
   --  preserves state and known failure is irreversible. Untracked -> Queue_Finished
   --  via Synchronize. Completed | Failed | Queue_Finished | Cleanup_Debt ->
   --  Empty | Cleanup_Debt via Close.
   --
   --  The caller must synchronize all access to one Transfer owner. Device
   --  buffer access conflicts are not made safe automatically; order them
   --  with explicit dependencies. Submit producer queues (e.g. Flush) where
   --  cross-queue progress requires it. Event release does not cancel a
   --  transfer and queue release may implicitly submit work. Satisfy any
   --  waited-on user events before non-event releases (including
   --  enqueue failure rollback and finalization). While any command waits on
   --  an unsignaled user event, pass On_Rejection => Defer_Release so that a
   --  rejected enqueue releases nothing. Wait,
   --  Synchronize and finalization may block indefinitely; there is no
   --  timeout or cancellation. Raw callers remain responsible for any host
   --  storage they pass directly to OpenCL.

   type Transfer is limited private;
   --  Starts Empty and cannot be copied. Owns at most one private staging
   --  allocation, one completion-event reference and one independent native
   --  queue reference retained for recovery.
   --
   --  FINALIZATION MAY BLOCK INDEFINITELY. Without host synchronization,
   --  even after negative termination, it waits on the owned event if any,
   --  then finishes the retained queue if necessary. If unresolved, the staging
   --  allocation and queue reference are deliberately abandoned (leaked)
   --  instead of freed; the Event component still attempts release. Native
   --  release failures at scope exit can leak references. Exceptions are
   --  contained. This is an exceptional fail-closed path. Use Wait,
   --  Synchronize and Close explicitly to observe cleanup failures. A queue
   --  reference deferred by Defer_Release is never released by finalization:
   --  without an explicit successful Close it is abandoned (leaked).

   type Direction is (To_Device, From_Device);
   --  Transfer direction.
   --  @enum To_Device Nonblocking write from a staging snapshot to the buffer.
   --  @enum From_Device Nonblocking read from the buffer into staging.

   type Transfer_State is
     (Empty, Pending, Unknown, Untracked, Needs_Sync, Failed_Needs_Sync,
      Completed, Failed, Queue_Finished, Cleanup_Debt);
   --  Local owner classification; see the package description.
   --  @enum Empty No resources are owned.
   --  @enum Pending Accepted with an owned event; completion not established.
   --  @enum Unknown Accepted with an owned event; last observation inconclusive.
   --  @enum Untracked Possibly accepted without a usable event; needs Synchronize.
   --  @enum Needs_Sync Successful status observed without host synchronization.
   --  @enum Failed_Needs_Sync Negative execution observed without host synchronization.
   --  @enum Completed Successful command completion and host synchronization established.
   --  @enum Failed Negative terminal command status and host synchronization established.
   --  @enum Queue_Finished Native access ended through clFinish; status unknown.
   --  @enum Cleanup_Debt Only failed or deferred native reference releases remain.

   type Rejection_Policy is (Release_Reference, Defer_Release);
   --  What a rejected native enqueue does with the recovery queue reference.
   --  @enum Release_Reference Release it inside the call. Undefined behavior if
   --        any command waits on an unsignaled user event.
   --  @enum Defer_Release Release nothing: keep the reference as Cleanup_Debt
   --        until the caller calls Close. The binding cannot tell when that is
   --        safe; call Close only after every waited-on user event has a status.

   Default_Max_Staging_Bytes : constant Discovery.Native_Size := Buffers.Default_Max_Transfer_Bytes;
   --  Default per-transfer staging allocation budget (one MiB).

   type Limits is record
      Max_Transfer_Bytes : Discovery.Native_Size := Buffers.Default_Max_Transfer_Bytes;
      Max_Staging_Bytes  : Discovery.Native_Size := Default_Max_Staging_Bytes;
      Dependencies       : Events.Limits := Events.Default_Limits;
   end record;
   --  Bounds checked before any staging allocation or native transfer.
   --  @field Max_Transfer_Bytes Transfer cap shared with blocking transfers.
   --  @field Max_Staging_Bytes Staging allocation budget for one transfer.
   --  @field Dependencies Dependency count bound; its Information budget also
   --         bounds the buffer and queue validation queries.

   Default_Limits : constant Limits := (others => <>);
   --  Default nonblocking transfer bounds.

   type Submission_State is
     (Validation_Rejected, Metadata_Failed, Retain_Failed, Enqueue_Failed,
      Accepted, Accepted_Without_Event, Failure_With_Event);
   --  Outcome of one enqueue request.
   --  @enum Validation_Rejected No transfer; local rejection or staging allocation failure.
   --  @enum Metadata_Failed No transfer; a native validation query failed.
   --  @enum Retain_Failed No transfer; the recovery queue retain failed.
   --  @enum Enqueue_Failed Native enqueue failed without returning an event.
   --  @enum Accepted Native success with an owned completion event (Pending).
   --  @enum Accepted_Without_Event Native success without an event (Untracked).
   --  @enum Failure_With_Event Native failure with an unexpected, unowned event (Untracked).

   type Preflight_Phase is
     (Destination, Dependency_List, Transfer_Range, Staging_Budget, Dependency_Marshalling,
      Staging, Queue_Reference, Dispatched);
   --  The phase that stopped progress, or Dispatched after native enqueue.
   --  @enum Destination The destination owner must be Empty.
   --  @enum Dependency_List Dependency count bound and null identities.
   --  @enum Transfer_Range Owners, length, transfer cap, size_t, range and context.
   --  @enum Staging_Budget Staging byte budget and Ada array representability.
   --  @enum Dependency_Marshalling Native list allocation and event contexts.
   --  @enum Staging Staging allocation; Resource_Limit on failure.
   --  @enum Queue_Reference Independent recovery queue retain.
   --  @enum Dispatched The native enqueue was called exactly once.

   type Submission_Result is record
      State       : Submission_State := Validation_Rejected;
      Phase       : Preflight_Phase := Destination;
      Validation  : Results.Outcome;
      Retain      : Results.Outcome;
      Acquisition : Results.Outcome;
      Rollback    : Results.Outcome;
      Rollback_Deferred : Boolean := False;
   end record;
   --  A native status is present in a field exactly when that call ran.
   --  @field State Classified submission outcome.
   --  @field Phase Last phase reached.
   --  @field Validation Preflight outcome; Success once dispatched.
   --  @field Retain clRetainCommandQueue outcome, when called.
   --  @field Acquisition Exact clEnqueue*Buffer status and event acquisition.
   --  @field Rollback clReleaseCommandQueue outcome when a rejected enqueue
   --         released the recovery reference; failure leaves Cleanup_Debt.
   --  @field Rollback_Deferred A rejected enqueue kept the reference under
   --         Defer_Release; no release was called.

   type Observation is record
      Waited          : Boolean := False;
      Wait            : Results.Outcome;
      Queried         : Boolean := False;
      Query           : Results.Outcome;
      Observed        : Boolean := False;
      Execution       : Execution_Observation := (Queued, 0);
      Finished        : Boolean := False;
      Finish          : Results.Outcome;
   end record;
   --  Native statuses of one completion operation, kept independent.
   --  @field Waited Whether clWaitForEvents was called.
   --  @field Wait Exact native wait outcome, when called.
   --  @field Queried Whether the execution status was queried.
   --  @field Query Query outcome with its native error, when queried.
   --  @field Observed Execution holds a successfully queried status. A known
   --         negative is preserved across recovery with Queried False.
   --  @field Execution Exact signed command execution status, when observed.
   --  @field Finished Whether clFinish was called.
   --  @field Finish Exact native clFinish outcome, when called.

   type Completion_Result is record
      State  : Transfer_State := Empty;
      Detail : Observation;
      Result : Results.Outcome;
   end record;
   --  Outcome of one Poll, Wait or Synchronize call.
   --  @field State Owner state after the operation.
   --  @field Detail Native observations made by this operation.
   --  @field Result Success for a recognized poll or established synchronization,
   --         not necessarily command success. Invalid_Argument if inapplicable,
   --         Inconsistent_Response for contradictory observations, otherwise
   --         the native or query failure. Always check State.

   type Cleanup_Result is record
      Result        : Results.Outcome;
      Event_Release : Results.Outcome;
      Queue_Release : Results.Outcome;
      Remaining     : Transfer_State := Empty;
   end record;
   --  Outcome of one Close call, with each native release kept separately.
   --  @field Result Success when the owner is now Empty; Invalid_Argument when
   --         Close refused because native access may continue; otherwise the
   --         first native release failure.
   --  @field Event_Release clReleaseEvent outcome, when called.
   --  @field Queue_Release clReleaseCommandQueue outcome, when called.
   --  @field Remaining Owner state after the call.

   type Status_Report is record
      State          : Transfer_State := Empty;
      Kind           : Direction := To_Device;
      Bytes          : Discovery.Byte_Count := 0;
      Submission     : Submission_Result;
      Last           : Observation;
      Staging_Held   : Boolean := False;
      Event_Owned    : Boolean := False;
      Queue_Retained : Boolean := False;
   end record;
   --  Local snapshot; no native call is made.
   --  @field State Current state.
   --  @field Kind Direction of the current or last submission.
   --  @field Bytes Requested byte count of the current or last submission.
   --  @field Submission Result of the enqueue that opened the owner.
   --  @field Last Most recent completion observation.
   --  @field Staging_Held Whether a private staging allocation is held.
   --  @field Event_Owned Whether a completion-event reference is held.
   --  @field Queue_Retained Whether the recovery queue reference is held.

   procedure Enqueue_Write
     (Queue : Command_Queues.Command_Queue; Target : Buffers.Buffer; Offset : Discovery.Byte_Count;
      Source : Buffers.Byte_Array; After : Dependencies; Owner : in out Transfer;
      Result : out Submission_Result; Budget : Limits := Default_Limits;
      On_Rejection : Rejection_Policy := Release_Reference);
   --  Snapshot Source into staging and call clEnqueueWriteBuffer once with
   --  CL_FALSE. Never waits, flushes, finishes, polls or retries. Source may
   --  be modified or discarded once this returns.
   --  @param Queue Open managed host queue.
   --  @param Target Open device buffer in the queue's context.
   --  @param Offset Destination byte offset.
   --  @param Source Bytes to write, any lower bound; its positive length is the count.
   --  @param After Live same-context dependencies in forwarding order, or empty.
   --  @param Owner Empty destination; Pending or Untracked when accepted.
   --  @param Result Submission details with exact native statuses.
   --  @param Budget Transfer, staging and dependency limits.
   --  @param On_Rejection Whether a rejected enqueue releases or keeps the
   --         recovery queue reference.

   procedure Enqueue_Read
     (Queue : Command_Queues.Command_Queue; Source : Buffers.Buffer; Offset : Discovery.Byte_Count;
      Length : Discovery.Byte_Count; After : Dependencies; Owner : in out Transfer;
      Result : out Submission_Result; Budget : Limits := Default_Limits;
      On_Rejection : Rejection_Policy := Release_Reference);
   --  Call clEnqueueReadBuffer once with CL_FALSE into private staging. Never
   --  waits, flushes, finishes, polls or retries. Data is available only
   --  through Copy_Result after successful completion.
   --  @param Queue Open managed host queue.
   --  @param Source Open device buffer in the queue's context.
   --  @param Offset Source byte offset.
   --  @param Length Positive byte count.
   --  @param After Live same-context dependencies in forwarding order, or empty.
   --  @param Owner Empty destination; Pending or Untracked when accepted.
   --  @param Result Submission details with exact native statuses.
   --  @param Budget Transfer, staging and dependency limits.
   --  @param On_Rejection Whether a rejected enqueue releases or keeps the
   --         recovery queue reference.

   function Is_Open (Owner : Transfer) return Boolean;
   --  Inspect the local owner state.
   --  @param Owner The transfer owner.
   --  @return Whether Owner is not Empty; no native call is made.

   function State (Owner : Transfer) return Transfer_State;
   --  Inspect the local owner state.
   --  @param Owner The transfer owner.
   --  @return The local state; no native call is made.

   function Status (Owner : Transfer) return Status_Report;
   --  Inspect the local owner state and its recorded native outcomes.
   --  @param Owner The transfer owner.
   --  @return A local snapshot of state, submission and observations.

   function Borrow (Owner : Transfer) return Identity;
   --  Borrow the owned completion event for dependencies, status queries and
   --  profiling. Ownership stays with Owner, which must stay open while the
   --  identity is used. No separately closable event owner exists, so the
   --  reference that proves staging safety cannot be released independently.
   --  @param Owner The transfer owner.
   --  @return The completion event identity, or null when none is owned.

   procedure Poll (Owner : in out Transfer; Result : out Completion_Result;
                   Budget : Discovery.Limits := Discovery.Default_Limits);
   --  Query the command execution status once without waiting. CL_COMPLETE
   --  gives Needs_Sync (not a host synchronization point, so use Wait or
   --  Synchronize next), a negative status gives Failed_Needs_Sync, a queued, submitted or
   --  running status leaves Pending, and a query failure or unrecognized
   --  status gives Unknown. Applies to Pending and Unknown owners only.
   --  @param Owner Transfer with an owned completion event.
   --  @param Result Native observations and the resulting state.
   --  @param Budget Bounds the event information query.

   procedure Wait (Owner : in out Transfer; Result : out Completion_Result;
                   Budget : Discovery.Limits := Discovery.Default_Limits);
   --  Call clWaitForEvents once for the owned event; may block indefinitely.
   --  Applies to Pending, Unknown, Needs_Sync and Failed_Needs_Sync.
   --  Native success establishes Completed unless a known failure contradicts
   --  it (Failed, Inconsistent_Response). On native error, query execution
   --  unless already negative. Only CL_EXEC_STATUS_ERROR_FOR_EVENTS_IN_WAIT_LIST
   --  with confirmed negative execution establishes Failed. Other wait errors
   --  with negative execution give Failed_Needs_Sync. Without confirmation,
   --  errors give Unknown (Inconsistent_Response for CL_COMPLETE).
   --  @param Owner Transfer with an owned completion event.
   --  @param Result Native wait and query observations and the resulting state.
   --  @param Budget Bounds the event information query.

   procedure Synchronize (Owner : in out Transfer; Result : out Completion_Result;
                          Budget : Discovery.Limits := Discovery.Default_Limits);
   --  Explicit recovery: call clFinish once on the retained native queue
   --  reference, which stays valid after the original queue owner closes. May
   --  block indefinitely. Success permits reclamation, not publication by
   --  itself. Known negative execution gives Failed without another query;
   --  otherwise query the owned event for Completed or Failed, falling back
   --  to Queue_Finished without reliable evidence. Failure preserves state.
   --  Never resubmits. Applies to Pending, Unknown, Needs_Sync,
   --  Failed_Needs_Sync and Untracked owners only.
   --  @param Owner Transfer with a retained queue reference.
   --  @param Result Native finish and query observations and the resulting state.
   --  @param Budget Bounds the event information query.

   procedure Copy_Result (Owner : Transfer; Destination : in out Buffers.Byte_Array;
                          Result : out Results.Outcome);
   --  Copy exactly the requested bytes of a Completed read. Repeatable until
   --  Close. Destination is in out, so a rejected call leaves every byte
   --  unchanged. Invalid_Argument for writes, for every state other than
   --  Completed, and when Destination'Length differs from the byte count.
   --  @param Owner Read transfer owner.
   --  @param Destination Any lower bound; length equal to the requested count.
   --  @param Result Success or Invalid_Argument.

   procedure Close (Owner : in out Transfer; Result : out Cleanup_Result);
   --  Nonblocking cleanup. Empty: no-op success. Completed, Failed,
   --  Queue_Finished or Cleanup_Debt: reclaim staging, then release the owned
   --  event and queue references; a failed release keeps exactly that
   --  reference as retryable Cleanup_Debt. Pending, Unknown, Needs_Sync,
   --  Failed_Needs_Sync or Untracked:
   --  refuse with Invalid_Argument without any native call, keeping every
   --  resource needed for completion or recovery. Releasing the queue
   --  reference releases a non-event object: as for every owner, first
   --  satisfy user events that queued commands still wait on.
   --  @param Owner Transfer owner.
   --  @param Result Overall and per-reference release outcomes.

private
   type Staging_Access is access Buffers.Byte_Array;
   --  Deliberately not a controlled owner: only explicit, justified paths
   --  deallocate, so no subobject finalization can free in-flight staging.
   --  @exclude

   type Transfer is new Ada.Finalization.Limited_Controlled with record
      Current    : Transfer_State := Empty;
      Kind       : Direction := To_Device;
      Bytes      : Discovery.Byte_Count := 0;
      Staging    : Staging_Access;
      Completion : Event;
      Queue      : Raw.Command_Queue := Raw.Null_Command_Queue;
      Submission : Submission_Result;
      Last       : Observation;
   end record;
   --  @exclude

   overriding procedure Finalize (Owner : in out Transfer);
   --  @exclude
   --  @param Owner The transfer owner leaving scope.
end OpenCL.Events.Transfers;
