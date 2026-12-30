--  SPDX-License-Identifier: Apache-2.0

private with Ada.Finalization;
private with System;

package OpenCL.Images.Mapping is
   --  Bounded host access to one blocking image mapping (core OpenCL 1.0;
   --  Write_Invalidate needs a core 1.2 runtime).
   --
   --  The mapped native address is never exposed. Bytes are copied between
   --  the region and caller arrays by Read and Write, which check the access
   --  mode, the region bounds and a per-call limit. Mapping is not claimed to
   --  be zero-copy, pinned or faster than Images.Read and Images.Write.
   --
   --  Coordinates and extents are in pixels. Read and Write use tightly packed
   --  arrays of Width * Height * Element_Size bytes, independent of native row
   --  pitch. Only the four Images.Managed_Format layouts are accepted.
   --
   --  Each region retains its own native image and queue references before
   --  mapping, so after Map returns it does not depend on the Ada Image and
   --  Command_Queue owners; they may be closed or finalized. No Ada access
   --  value designating those owners is stored.
   --
   --  State           Meaning; permitted operations
   --  Empty           No resources. Map; Close is a no-op.
   --  Mapped          Blocking map succeeded. Read, Write (by mode), Unmap.
   --                  Close refuses: Unmap first.
   --  Mapped_Inaccessible Valid map but unusable pitch/span. Unmap only.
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
   --  region retains its prior state and Unmap may be called again explicitly. Unmap is
   --  never resubmitted after acceptance. A failed clFinish or status query
   --  proves nothing, so the region stays Unmap_Pending and keeps every
   --  reference. After a successful clFinish, a failed unmap command, a
   --  nonterminal status or a missing event leaves the region Failed with its
   --  native mapping state unknown; its image reference is then deliberately
   --  abandoned rather than released, because no specified operation proves
   --  that the mapping ended. CL_MEM_MAP_COUNT is specified as immediately
   --  stale and for debugging only, so it is never used for decisions.
   --
   --  Callers must order outstanding commands (including dependencies on
   --  out-of-order queues), overlapping mappings and access to aliased images.
   --  No command may write a read-mapped image, or read or write a write-mapped
   --  image. No conflict detection, implicit dependency tracking, timeout or
   --  cancellation is provided. Serialize all use of one owner. Map and
   --  Synchronize may block indefinitely, including on unrelated queue work.

   type Mapped_Region is limited private;
   --  Starts Empty and cannot be copied.
   --
   --  FINALIZATION MAY BLOCK INDEFINITELY. Either mapped state submits an
   --  unmap, and an Unmap_Pending region calls clFinish once on the retained
   --  queue and then queries the unmap event, exactly as Synchronize does.
   --  The outcome decides what is released:
   --  * The unmap is rejected, or clFinish or the status query fails: the
   --    region stays mapped or Unmap_Pending, and every reference it holds
   --    (unmap event, image and queue) is deliberately abandoned (leaked),
   --    because none can be released safely.
   --  * clFinish succeeds but the unmap command failed, its status is not
   --    terminal, or there is no event to query (or the map response was
   --    contradictory): the region is Failed and the native mapping state is
   --    unknown. As in Close, the image reference is deliberately abandoned,
   --    while the queue reference and an owned unmap event are released.
   --  Release failures at scope exit leak references. Exceptions are
   --  contained. Use Unmap, Synchronize and Close to observe outcomes.

   type Map_Mode is (Read_Only, Write_Only, Read_Write, Write_Invalidate);
   --  Host access requested for the mapped region.
   --  @enum Read_Only CL_MAP_READ: Read only.
   --  @enum Write_Only CL_MAP_WRITE: Write only.
   --  @enum Read_Write CL_MAP_READ and CL_MAP_WRITE: Read and Write.
   --  @enum Write_Invalidate CL_MAP_WRITE_INVALIDATE_REGION (core 1.2): the
   --        initial contents are not guaranteed. Write every pixel; Read is refused.

   subtype Map_Mask is Raw.Map_Flags;
   --  Full native map flag bitfield, for the flag-based Map.

   type Region_State is
     (Empty, Mapped, Mapped_Inaccessible, Unmap_Pending, Unmapped, Failed, Cleanup_Debt);
   --  Local owner classification; see the package description.
   --  @enum Empty No resources are owned.
   --  @enum Mapped Host access is permitted according to the map mode.
   --  @enum Mapped_Inaccessible Known mapping; host access refused, Unmap required.
   --  @enum Unmap_Pending An unmap was accepted; completion is not established.
   --  @enum Unmapped The unmap command completed and the queue was finished.
   --  @enum Failed No host access; the native mapping state may be unknown.
   --  @enum Cleanup_Debt Only failed reference releases remain.

   Default_Max_Map_Bytes : constant Discovery.Native_Size := 1_048_576;
   --  Default one-MiB cap on the mapped region length.

   Default_Max_Span_Bytes : constant Discovery.Native_Size := 16_777_216;
   --  Maximum addressable span by default, including intervening padding.

   Default_Max_Access_Bytes : constant Discovery.Native_Size := 1_048_576;
   --  Default one-MiB cap on one Read or Write.

   type Limits is record
      Max_Map_Bytes    : Discovery.Native_Size := Default_Max_Map_Bytes;
      Max_Span_Bytes   : Discovery.Native_Size := Default_Max_Span_Bytes;
      Max_Access_Bytes : Discovery.Native_Size := Default_Max_Access_Bytes;
      Information      : Discovery.Limits := Discovery.Default_Limits;
   end record;
   --  Independent bounds. The native span is checked after mapping.
   --  @field Max_Map_Bytes Maximum logical pixel bytes (zero disables mapping).
   --  @field Max_Span_Bytes Maximum distance through the last pixel, including padding.
   --  @field Max_Access_Bytes Maximum bytes per Read or Write of the region.
   --  @field Information Bounds each native validation query.

   Default_Limits : constant Limits := (others => <>);
   --  Default mapping bounds.

   type Map_Step is
     (No_Rejection, Destination, Owners, Flags, Empty_Region, Image_Format_Query,
      Unsupported_Format, Element_Size_Query, Element_Size_Mismatch, Representation,
      Map_Limit, Image_Size_Query, Image_Bounds, Queue_Context, Image_Context, Memory_Reference, Queue_Reference, Dispatched);
   --  The step that stopped Map, in evaluation order, or Dispatched.
   --  @enum No_Rejection Map has not run.
   --  @enum Destination The destination region was not Empty.
   --  @enum Owners The queue or image owner was closed.
   --  @enum Flags The flag mask is zero, has unknown bits or combines
   --        CL_MAP_WRITE_INVALIDATE_REGION with CL_MAP_READ or CL_MAP_WRITE.
   --  @enum Empty_Region Zero width or height.
   --  @enum Image_Format_Query The actual format query failed.
   --  @enum Unsupported_Format Not one of the four managed formats.
   --  @enum Element_Size_Query The native pixel size query failed.
   --  @enum Element_Size_Mismatch Pixel size disagrees with the format.
   --  @enum Representation Pixel bytes cannot fit host or native offsets.
   --  @enum Map_Limit Logical bytes exceed Max_Map_Bytes.
   --  @enum Image_Size_Query A native dimension query failed.
   --  @enum Image_Bounds Rectangle exceeds native dimensions.
   --  @enum Queue_Context The queue context query failed.
   --  @enum Image_Context The image context query failed or differs from the queue's.
   --  @enum Memory_Reference The independent image retain failed.
   --  @enum Queue_Reference The independent queue retain failed.
   --  @enum Dispatched clEnqueueMapImage was called exactly once.

   type Map_State is (Not_Submitted, Retain_Failed, Map_Failed, Mapped, Mapped_Inaccessible, Inconsistent);
   --  Outcome of one Map call.
   --  @enum Not_Submitted Rejected before any retain or native map.
   --  @enum Retain_Failed A retain failed; acquired references were rolled back.
   --  @enum Map_Failed The native map reported an error and returned null.
   --  @enum Mapped Native success with a non-null address; the region is Mapped.
   --  @enum Mapped_Inaccessible Success but unsafe stride or span. Unmap required.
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
   --  @field Validation Local rejection, query failure, pitch/span rejection or success.
   --  @field Memory_Retain clRetainMemObject outcome, when called.
   --  @field Queue_Retain clRetainCommandQueue outcome, when called.
   --  @field Map_Status Exact errcode_ret of clEnqueueMapImage; absent if unwritten.
   --  @field Memory_Rollback clReleaseMemObject outcome of a rollback, when called.
   --  @field Queue_Rollback clReleaseCommandQueue outcome of a rollback, when called.
   --  @field Region Owner state after the call (Cleanup_Debt if a rollback failed).

   type Unmap_State is (Not_Submitted, Enqueue_Failed, Accepted, Inconsistent);
   --  Outcome of one Unmap call.
   --  @enum Not_Submitted The region had no known mapping; no native call was made.
   --  @enum Enqueue_Failed The enqueue failed without an event; state unchanged.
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
   --  @field Memory_Abandoned The image reference was deliberately not
   --         released because the native mapping state is unknown.
   --  @field Region Owner state after the call.

   type Status_Report is record
      State           : Region_State := Empty;
      Mode            : Map_Mode := Read_Only;
      Width           : Discovery.Native_Size := 0;
      Height          : Discovery.Native_Size := 0;
      Element_Size    : Discovery.Native_Size := 0;
      Row_Pitch       : Discovery.Native_Size := 0;
      Memory_Retained : Boolean := False;
      Queue_Retained  : Boolean := False;
      Event_Owned     : Boolean := False;
      Mapping_Unknown : Boolean := False;
   end record;
   --  Local snapshot; no native call is made.
   --  @field State Current state.
   --  @field Mode Mode of the current or last mapping.
   --  @field Width Mapped columns.
   --  @field Height Mapped rows.
   --  @field Element_Size Verified bytes per pixel.
   --  @field Row_Pitch Returned stride in bytes (zero if missing); may be unsafe.
   --  @field Memory_Retained Whether the independent image reference is held.
   --  @field Queue_Retained Whether the independent queue reference is held.
   --  @field Event_Owned Whether an unmap event reference is held.
   --  @field Mapping_Unknown Whether the native mapping state cannot be established.

   procedure Map
     (Region : in out Mapped_Region; Queue : Command_Queues.Command_Queue; Owner : Image;
      X, Y, Width, Height : Discovery.Native_Size; Mode : Map_Mode; Result : out Map_Result;
      Budget : Limits := Default_Limits);
   --  Validate, retain the image and then the queue, and call
   --  clEnqueueMapImage once with CL_TRUE, no wait list and no event.
   --  Never retries. Check Result.State: Mapped_Inaccessible still requires Unmap.
   --  @param Region Empty destination; Mapped only on validated success.
   --  @param Queue Open host queue in the image's context.
   --  @param Owner Open image.
   --  @param X Starting pixel column.
   --  @param Y Starting pixel row.
   --  @param Width Positive pixel columns.
   --  @param Height Positive pixel rows.
   --  @param Mode Requested host access.
   --  @param Result Validation, retain, map and rollback outcomes.
   --  @param Budget Mapping, access and query limits.

   procedure Map
     (Region : in out Mapped_Region; Queue : Command_Queues.Command_Queue; Owner : Image;
      X, Y, Width, Height : Discovery.Native_Size; Flags : Map_Mask; Result : out Map_Result;
      Budget : Limits := Default_Limits);
   --  As the Map_Mode form, for a native flag mask. Exactly CL_MAP_READ,
   --  CL_MAP_WRITE, both, or CL_MAP_WRITE_INVALIDATE_REGION alone is
   --  accepted; any other mask, including zero, is rejected at Flags.
   --  @param Region Empty destination; Mapped only on validated success.
   --  @param Queue Open host queue in the image's context.
   --  @param Owner Open image.
   --  @param X Starting pixel column.
   --  @param Y Starting pixel row.
   --  @param Width Positive pixel columns.
   --  @param Height Positive pixel rows.
   --  @param Flags Native map flags.
   --  @param Result Validation, retain, map and rollback outcomes.
   --  @param Budget Mapping, access and query limits.

   function Is_Mapped (Region : Mapped_Region) return Boolean;
   --  Inspect the local state.
   --  @param Region The region owner.
   --  @return Whether host access is currently permitted; no native call.

   function Width (Region : Mapped_Region) return Discovery.Native_Size;
   --  Inspect the accessible region.
   --  @param Region The region owner.
   --  @return Pixel columns while Mapped, otherwise zero.

   function Height (Region : Mapped_Region) return Discovery.Native_Size;
   --  Inspect the accessible region.
   --  @param Region The region owner.
   --  @return Pixel rows while Mapped, otherwise zero.

   function Element_Size (Region : Mapped_Region) return Discovery.Native_Size;
   --  Inspect the accessible region.
   --  @param Region The region owner.
   --  @return Bytes per pixel while Mapped, otherwise zero.

   function Row_Pitch (Region : Mapped_Region) return Discovery.Native_Size;
   --  Inspect the accessible region.
   --  @param Region The region owner.
   --  @return Native byte stride while Mapped, otherwise zero.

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
     (Region : Mapped_Region; X, Y, Width, Height : Discovery.Native_Size; Into : in out Byte_Array;
      Result : out Results.Outcome);
   --  Read tightly packed pixel rows without native padding. Only for
   --  Mapped Read_Only and Read_Write regions. A rejected call leaves Into
   --  unchanged. No native call is made.
   --  @param Region Mapped region.
   --  @param X Mapping-relative pixel column.
   --  @param Y Mapping-relative pixel row.
   --  @param Width Positive pixel columns.
   --  @param Height Positive pixel rows.
   --  @param Into Destination with any lower bound and exactly the requested bytes.
   --  @param Result Success; Invalid_Argument for state, mode, empty or out of
   --         range; Resource_Limit above the region's Max_Access_Bytes.

   procedure Write
     (Region : in out Mapped_Region; X, Y, Width, Height : Discovery.Native_Size; From : Byte_Array;
      Result : out Results.Outcome);
   --  Write tightly packed pixel rows without touching padding. Only for Mapped Write_Only,
   --  Read_Write and Write_Invalidate regions. Kernels and transfers observe
   --  the bytes only after Unmap and a successful Synchronize. No native call.
   --  @param Region Mapped region.
   --  @param X Mapping-relative pixel column.
   --  @param Y Mapping-relative pixel row.
   --  @param Width Positive pixel columns.
   --  @param Height Positive pixel rows.
   --  @param From Source with any lower bound and exactly the requested bytes.
   --  @param Result Success; Invalid_Argument for state, mode, empty or out of
   --         range; Resource_Limit above the region's Max_Access_Bytes.

   procedure Unmap (Region : in out Mapped_Region; Result : out Unmap_Result);
   --  Call clEnqueueUnmapMemObject once on the retained queue with the exact
   --  mapped address, no wait list and an event output. Host access ends on
   --  acceptance. Never flushes, finishes or waits. Applies to either mapped
   --  state, so an accepted unmap is never submitted again.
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
   --  Nonblocking cleanup. Empty: no-op success. Either mapped state or Unmap_Pending:
   --  refuse with Invalid_Argument without any native call. Unmapped, Failed
   --  or Cleanup_Debt: release the event, image and queue references; each
   --  failed release keeps exactly that reference as Cleanup_Debt. When the
   --  mapping state is unknown, the image reference is abandoned instead;
   --  an owned unmap event and the queue reference are still released.
   --  @param Region Region owner.
   --  @param Result Overall and per-reference release outcomes.

private
   type Mapped_Region is new Ada.Finalization.Limited_Controlled with record
      Current      : Region_State := Empty;
      Mode         : Map_Mode := Read_Only;
      Width, Height, Element_Size, Row_Pitch : Discovery.Native_Size := 0;
      Access_Limit : Discovery.Native_Size := 0;
      Address      : System.Address := System.Null_Address;
      Memory       : Raw.Mem := Raw.Null_Mem;
      Queue        : Raw.Command_Queue := Raw.Null_Command_Queue;
      Done         : Raw.Event := Raw.Null_Event;
      Unknown      : Boolean := False;
   end record;
   --  Address is non-null exactly while in either mapped state. Memory and Queue
   --  are references retained by this region, never borrowed views.
   --  @exclude

   overriding procedure Finalize (Region : in out Mapped_Region);
   --  @exclude
   --  @param Region The region owner leaving scope.
end OpenCL.Images.Mapping;
