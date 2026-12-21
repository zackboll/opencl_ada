--  SPDX-License-Identifier: Apache-2.0

private with Ada.Finalization;
private with System;

package OpenCL.Buffers.Mapping is
   --  Bounded host access to one blocking buffer mapping (core OpenCL 1.0;
   --  Write_Invalidate needs a core 1.2 runtime).
   --
   --  The mapped native address is never exposed. Bytes are copied between
   --  the region and caller arrays by Read and Write, which check the access
   --  mode, the region bounds and a per-call limit. Mapping is not claimed to
   --  be zero-copy, pinned or faster than Buffers.Read and Buffers.Write.
   --
   --  Each region retains its own native buffer and queue references before
   --  mapping, so after Map returns it does not depend on the Ada Buffer and
   --  Command_Queue owners; they may be closed or finalized. No Ada access
   --  value designating those owners is stored.
   --
   --  State           Meaning; permitted operations
   --  Empty           No resources. Map; Close is a no-op.
   --  Mapped          Blocking map succeeded. Read, Write (by mode), Unmap.
   --                  Close refuses: Unmap first.
   --  Unmap_Pending   Unmap accepted, completion not established. Host access
   --                  ended at acceptance. Synchronize; Close refuses.
   --  Unmapped        Unmap command completed and the queue finished. Close.
   --  Failed          Contradictory native response, failed unmap command or
   --                  missing completion information. No host access. Close.
   --  Cleanup_Debt    Only failed reference releases remain. Close retries.
   --
   --  Host access ends when an unmap is accepted, as the specification
   --  considers host reads and writes through the pointer complete at that
   --  point. An event status query alone is never treated as host
   --  synchronization. A rejected unmap enqueue creates no command, so the
   --  region stays Mapped and Unmap may be called again explicitly. Unmap is
   --  never resubmitted automatically. A failed clFinish or status query
   --  proves nothing, so the region stays Unmap_Pending and keeps every
   --  reference. After a successful clFinish, a failed unmap command, a
   --  nonterminal status or a missing event leaves the region Failed with its
   --  native mapping state unknown; its buffer reference is then deliberately
   --  abandoned rather than released, because no specified operation proves
   --  that the mapping ended. CL_MEM_MAP_COUNT is specified as immediately
   --  stale and for debugging only, so it is never used for decisions.
   --
   --  While a region is mapped for writing, no enqueued command may read or
   --  write the buffer, its sub-buffers or its parent; while mapped for
   --  reading, none may write them. The binding does not detect conflicting
   --  commands, aliasing owners or overlapping maps; the runtime may reject
   --  overlapping write maps with CL_INVALID_OPERATION.
   --
   --  Map blocks until the region is accessible. Synchronize calls clFinish,
   --  which waits for all earlier work on the queue. Neither has a timeout or
   --  cancellation. The caller must synchronize all use of one region.

   type Mapped_Region is limited private;
   --  Starts Empty and cannot be copied.
   --
   --  FINALIZATION MAY BLOCK INDEFINITELY. A Mapped region submits its single
   --  unmap, and an Unmap_Pending region calls clFinish once on the retained
   --  queue and then queries the unmap event, exactly as Synchronize does.
   --  The outcome decides what is released:
   --  * The unmap is rejected, or clFinish or the status query fails: the
   --    region stays Mapped or Unmap_Pending, and every reference it holds
   --    (unmap event, buffer and queue) is deliberately abandoned (leaked),
   --    because none can be released safely.
   --  * clFinish succeeds but the unmap command failed, its status is not
   --    terminal, or there is no event to query (or the map response was
   --    contradictory): the region is Failed and the native mapping state is
   --    unknown. As in Close, the buffer reference is deliberately abandoned,
   --    while the queue reference and an owned unmap event are released.
   --  Release failures at scope exit leak references. Exceptions are
   --  contained. Use Unmap, Synchronize and Close to observe outcomes.

   type Map_Mode is (Read_Only, Write_Only, Read_Write, Write_Invalidate);
   --  Host access requested for the mapped region.
   --  @enum Read_Only CL_MAP_READ: Read only.
   --  @enum Write_Only CL_MAP_WRITE: Write only.
   --  @enum Read_Write CL_MAP_READ and CL_MAP_WRITE: Read and Write.
   --  @enum Write_Invalidate CL_MAP_WRITE_INVALIDATE_REGION (core 1.2): the
   --        initial contents are not guaranteed, so Read is refused.

   subtype Map_Mask is Raw.Map_Flags;
   --  Full native map flag bitfield, for the flag-based Map.

   type Region_State is (Empty, Mapped, Unmap_Pending, Unmapped, Failed, Cleanup_Debt);
   --  Local owner classification; see the package description.
   --  @enum Empty No resources are owned.
   --  @enum Mapped Host access is permitted according to the map mode.
   --  @enum Unmap_Pending An unmap was accepted; completion is not established.
   --  @enum Unmapped The unmap command completed and the queue was finished.
   --  @enum Failed No host access; the native mapping state may be unknown.
   --  @enum Cleanup_Debt Only failed reference releases remain.

   Default_Max_Map_Bytes : constant Discovery.Native_Size := 1_048_576;
   --  Default one-MiB cap on the mapped region length.

   Default_Max_Access_Bytes : constant Discovery.Native_Size := 1_048_576;
   --  Default one-MiB cap on one Read or Write.

   type Limits is record
      Max_Map_Bytes    : Discovery.Native_Size := Default_Max_Map_Bytes;
      Max_Access_Bytes : Discovery.Native_Size := Default_Max_Access_Bytes;
      Information      : Discovery.Limits := Discovery.Default_Limits;
   end record;
   --  Bounds checked before any native mapping call.
   --  @field Max_Map_Bytes Maximum mapped length (zero disables mapping).
   --  @field Max_Access_Bytes Maximum bytes per Read or Write of the region.
   --  @field Information Bounds each native validation query.

   Default_Limits : constant Limits := (others => <>);
   --  Default mapping bounds.

   type Map_Step is
     (No_Rejection, Destination, Owners, Flags, Zero_Length, Representation, Map_Limit,
      Buffer_Range, Queue_Context, Buffer_Context, Memory_Reference, Queue_Reference, Dispatched);
   --  The step that stopped Map, in evaluation order, or Dispatched.
   --  @enum No_Rejection Map has not run.
   --  @enum Destination The destination region was not Empty.
   --  @enum Owners The queue or buffer owner was closed.
   --  @enum Flags The flag mask is zero, has unknown bits or combines
   --        CL_MAP_WRITE_INVALIDATE_REGION with CL_MAP_READ or CL_MAP_WRITE.
   --  @enum Zero_Length The length was zero.
   --  @enum Representation The offset or length does not fit native size_t
   --        or host address arithmetic.
   --  @enum Map_Limit The length exceeds Max_Map_Bytes.
   --  @enum Buffer_Range The size query failed or the region exceeds the buffer.
   --  @enum Queue_Context The queue context query failed.
   --  @enum Buffer_Context The buffer context query failed or differs from the queue's.
   --  @enum Memory_Reference The independent buffer retain failed.
   --  @enum Queue_Reference The independent queue retain failed.
   --  @enum Dispatched clEnqueueMapBuffer was called exactly once.

   type Map_State is (Not_Submitted, Retain_Failed, Map_Failed, Mapped, Inconsistent);
   --  Outcome of one Map call.
   --  @enum Not_Submitted Rejected before any retain or native map.
   --  @enum Retain_Failed A retain failed; acquired references were rolled back.
   --  @enum Map_Failed The native map reported an error and returned null.
   --  @enum Mapped Native success with a non-null address; the region is Mapped.
   --  @enum Inconsistent Success with a null address, failure with a non-null
   --        address, or no status written. The region is Failed.

   type Map_Result is record
      State           : Map_State := Not_Submitted;
      Rejected_At     : Map_Step := No_Rejection;
      Validation      : Results.Outcome;
      Memory_Retain   : Results.Outcome;
      Queue_Retain    : Results.Outcome;
      Map_Status      : Results.Runtime_Status;
      Memory_Rollback : Results.Outcome;
      Queue_Rollback  : Results.Outcome;
      Region          : Region_State := Empty;
   end record;
   --  A native status is present in a field exactly when that call ran.
   --  @field State Classified outcome.
   --  @field Rejected_At Step that stopped Map, or Dispatched.
   --  @field Validation Local rejection, preserved query failure, or success.
   --  @field Memory_Retain clRetainMemObject outcome, when called.
   --  @field Queue_Retain clRetainCommandQueue outcome, when called.
   --  @field Map_Status Exact errcode_ret of clEnqueueMapBuffer; absent if unwritten.
   --  @field Memory_Rollback clReleaseMemObject outcome of a rollback, when called.
   --  @field Queue_Rollback clReleaseCommandQueue outcome of a rollback, when called.
   --  @field Region Owner state after the call (Cleanup_Debt if a rollback failed).

   type Unmap_State is (Not_Submitted, Enqueue_Failed, Accepted, Inconsistent);
   --  Outcome of one Unmap call.
   --  @enum Not_Submitted The region was not Mapped; no native call was made.
   --  @enum Enqueue_Failed The enqueue failed without an event; still Mapped.
   --  @enum Accepted Accepted with an owned event; now Unmap_Pending.
   --  @enum Inconsistent Accepted without an event, or failed with an
   --        unexpected (never adopted) event. Host access ended; Unmap_Pending.

   type Unmap_Result is record
      State   : Unmap_State := Not_Submitted;
      Enqueue : Results.Outcome;
      Region  : Region_State := Empty;
   end record;
   --  Enqueue acceptance only; completion is reported by Synchronize.
   --  @field State Classified outcome.
   --  @field Enqueue Exact clEnqueueUnmapMemObject status, when called.
   --  @field Region Owner state after the call.

   type Synchronization_Result is record
      Finished : Boolean := False;
      Finish   : Results.Outcome;
      Queried  : Boolean := False;
      Query    : Results.Outcome;
      Command  : Results.Runtime_Status;
      Result   : Results.Outcome;
      Region   : Region_State := Empty;
   end record;
   --  Synchronization, query and command outcomes, kept separately.
   --  @field Finished Whether clFinish was called.
   --  @field Finish Exact clFinish outcome, when called.
   --  @field Queried Whether the unmap event status was queried after Finish.
   --  @field Query Event status query outcome, when queried.
   --  @field Command Exact signed unmap execution status, when observed.
   --  @field Result Success only when the unmap completed (Unmapped);
   --         Invalid_Argument if not Unmap_Pending; otherwise the failure.
   --  @field Region Owner state after the call.

   type Cleanup_Result is record
      Result           : Results.Outcome;
      Event_Release    : Results.Outcome;
      Memory_Release   : Results.Outcome;
      Queue_Release    : Results.Outcome;
      Memory_Abandoned : Boolean := False;
      Region           : Region_State := Empty;
   end record;
   --  Outcome of one Close call, with each native release kept separately.
   --  @field Result Success when the owner is now Empty; Invalid_Argument when
   --         Close refused; otherwise the first failed release.
   --  @field Event_Release clReleaseEvent outcome, when called.
   --  @field Memory_Release clReleaseMemObject outcome, when called.
   --  @field Queue_Release clReleaseCommandQueue outcome, when called.
   --  @field Memory_Abandoned The buffer reference was deliberately not
   --         released because the native mapping state is unknown.
   --  @field Region Owner state after the call.

   type Status_Report is record
      State           : Region_State := Empty;
      Mode            : Map_Mode := Read_Only;
      Offset          : Discovery.Byte_Count := 0;
      Length          : Discovery.Byte_Count := 0;
      Memory_Retained : Boolean := False;
      Queue_Retained  : Boolean := False;
      Event_Owned     : Boolean := False;
      Mapping_Unknown : Boolean := False;
   end record;
   --  Local snapshot; no native call is made.
   --  @field State Current state.
   --  @field Mode Mode of the current or last mapping.
   --  @field Offset Buffer offset of the current or last mapping.
   --  @field Length Length of the current or last mapping.
   --  @field Memory_Retained Whether the independent buffer reference is held.
   --  @field Queue_Retained Whether the independent queue reference is held.
   --  @field Event_Owned Whether an unmap event reference is held.
   --  @field Mapping_Unknown Whether the native mapping state cannot be established.

   procedure Map
     (Region : in out Mapped_Region; Queue : Command_Queues.Command_Queue; Owner : Buffer;
      Offset, Length : Discovery.Byte_Count; Mode : Map_Mode; Result : out Map_Result;
      Budget : Limits := Default_Limits);
   --  Validate, retain the buffer and then the queue, and call
   --  clEnqueueMapBuffer once with CL_TRUE, no wait list and no event.
   --  Never retries. Blocks until the region is accessible or the map fails.
   --  @param Region Empty destination; Mapped only on validated success.
   --  @param Queue Open host queue in the buffer's context.
   --  @param Owner Open buffer.
   --  @param Offset Byte offset in the buffer.
   --  @param Length Positive byte length within the buffer.
   --  @param Mode Requested host access.
   --  @param Result Validation, retain, map and rollback outcomes.
   --  @param Budget Mapping, access and query limits.

   procedure Map
     (Region : in out Mapped_Region; Queue : Command_Queues.Command_Queue; Owner : Buffer;
      Offset, Length : Discovery.Byte_Count; Flags : Map_Mask; Result : out Map_Result;
      Budget : Limits := Default_Limits);
   --  As the Map_Mode form, for a native flag mask. Exactly CL_MAP_READ,
   --  CL_MAP_WRITE, both, or CL_MAP_WRITE_INVALIDATE_REGION alone is
   --  accepted; any other mask, including zero, is rejected at Flags.
   --  @param Region Empty destination; Mapped only on validated success.
   --  @param Queue Open host queue in the buffer's context.
   --  @param Owner Open buffer.
   --  @param Offset Byte offset in the buffer.
   --  @param Length Positive byte length within the buffer.
   --  @param Flags Native map flags.
   --  @param Result Validation, retain, map and rollback outcomes.
   --  @param Budget Mapping, access and query limits.

   function Is_Mapped (Region : Mapped_Region) return Boolean;
   --  Inspect the local state.
   --  @param Region The region owner.
   --  @return Whether host access is currently permitted; no native call.

   function Length (Region : Mapped_Region) return Discovery.Byte_Count;
   --  Inspect the local state.
   --  @param Region The region owner.
   --  @return Mapped length while Mapped, otherwise zero.

   function Access_Mode (Region : Mapped_Region) return Map_Mode;
   --  Inspect the local state; meaningful while Is_Mapped.
   --  @param Region The region owner.
   --  @return Mode of the current or last mapping (Read_Only when never mapped).

   function State (Region : Mapped_Region) return Region_State;
   --  Inspect the local state.
   --  @param Region The region owner.
   --  @return The local state; no native call is made.

   function Status (Region : Mapped_Region) return Status_Report;
   --  Inspect the local state and the resources it holds.
   --  @param Region The region owner.
   --  @return A local snapshot; no native call is made.

   procedure Read
     (Region : Mapped_Region; Offset : Discovery.Byte_Count; Into : in out Byte_Array;
      Result : out Results.Outcome);
   --  Copy Into'Length bytes from the region starting at Offset. Only for
   --  Mapped Read_Only and Read_Write regions. A rejected call leaves Into
   --  unchanged. No native call is made.
   --  @param Region Mapped region.
   --  @param Offset Byte offset from the start of the region.
   --  @param Into Destination with any lower bound and a positive length.
   --  @param Result Success; Invalid_Argument for state, mode, empty or out of
   --         range; Resource_Limit above the region's Max_Access_Bytes.

   procedure Write
     (Region : in out Mapped_Region; Offset : Discovery.Byte_Count; From : Byte_Array;
      Result : out Results.Outcome);
   --  Copy From into the region at Offset. Only for Mapped Write_Only,
   --  Read_Write and Write_Invalidate regions. Kernels and transfers observe
   --  the bytes only after Unmap and a successful Synchronize. No native call.
   --  @param Region Mapped region.
   --  @param Offset Byte offset from the start of the region.
   --  @param From Source with any lower bound and a positive length.
   --  @param Result Success; Invalid_Argument for state, mode, empty or out of
   --         range; Resource_Limit above the region's Max_Access_Bytes.

   procedure Unmap (Region : in out Mapped_Region; Result : out Unmap_Result);
   --  Call clEnqueueUnmapMemObject once on the retained queue with the exact
   --  mapped address, no wait list and an event output. Host access ends on
   --  acceptance. Never flushes, finishes or waits. Applies only to Mapped
   --  regions, so an accepted unmap is never submitted again.
   --  @param Region Mapped region.
   --  @param Result Exact enqueue status and the resulting state.

   procedure Synchronize
     (Region : in out Mapped_Region; Result : out Synchronization_Result;
      Budget : Discovery.Limits := Discovery.Default_Limits);
   --  Call clFinish once on the retained queue (which waits for all earlier
   --  work on it), then query the unmap event: CL_COMPLETE gives Unmapped, a
   --  negative status gives Failed. A failed Finish or status query keeps
   --  Unmap_Pending so the caller may synchronize again; nothing is
   --  resubmitted. Without an event, or with a nonterminal status after
   --  Finish, completion cannot be established and the region is Failed.
   --  Applies only to Unmap_Pending regions.
   --  @param Region Unmap_Pending region.
   --  @param Result Separate Finish, query and command outcomes.
   --  @param Budget Bounds the event status query.

   procedure Close (Region : in out Mapped_Region; Result : out Cleanup_Result);
   --  Nonblocking cleanup. Empty: no-op success. Mapped or Unmap_Pending:
   --  refuse with Invalid_Argument without any native call. Unmapped, Failed
   --  or Cleanup_Debt: release the event, buffer and queue references; each
   --  failed release keeps exactly that reference as Cleanup_Debt. When the
   --  mapping state is unknown, the buffer reference is abandoned instead;
   --  an owned unmap event and the queue reference are still released.
   --  @param Region Region owner.
   --  @param Result Overall and per-reference release outcomes.

private
   type Mapped_Region is new Ada.Finalization.Limited_Controlled with record
      Current      : Region_State := Empty;
      Mode         : Map_Mode := Read_Only;
      Offset       : Discovery.Byte_Count := 0;
      Length       : Discovery.Byte_Count := 0;
      Access_Limit : Discovery.Byte_Count := 0;
      Address      : System.Address := System.Null_Address;
      Memory       : Raw.Mem := Raw.Null_Mem;
      Queue        : Raw.Command_Queue := Raw.Null_Command_Queue;
      Done         : Raw.Event := Raw.Null_Event;
      Unknown      : Boolean := False;
   end record;
   --  Address is non-null exactly while Current is Mapped. Memory and Queue
   --  are references retained by this region, never borrowed views.
   --  @exclude

   overriding procedure Finalize (Region : in out Mapped_Region);
   --  @exclude
   --  @param Region The region owner leaving scope.
end OpenCL.Buffers.Mapping;
