--  SPDX-License-Identifier: Apache-2.0

private with Ada.Finalization;
with OpenCL.Command_Queues;
with OpenCL.Discovery;
with OpenCL.Raw;
with OpenCL.Results;

package OpenCL.Events is
   --  Command-specific completion and profiling. Keep borrowed references
   --  live through every use and synchronize against concurrent release.

   type Event is limited private;
   --  Owns one reference when open; starts closed and cannot be copied.
   --  Finalization attempts one release if open and contains exceptions.
   --  Neither Close nor finalization waits, flushes, finishes, or cancels.
   --
   --  An event from OpenCL.Events.Execution.Enqueue whose kernel had sampler
   --  arguments also owns one reference to each of those samplers, because
   --  some runtimes do not keep a released sampler alive for a pending
   --  command. They are released only after the command is observed finished.

   type Identity is private;
   --  A copyable borrowed event identity. The default value is null.
   --  Copying it does not acquire a reference or extend native lifetime.

   function Is_Open (Owner : Event) return Boolean;
   --  Inspect the local owner state.
   --  @param Owner The event owner.
   --  @return Whether the owner holds a reference, without a native call.

   function Borrow (Owner : Event) return Identity;
   --  Borrow the owner's event without retaining it.
   --  @param Owner Keep this owner open or independently ensure native lifetime.
   --  @return The borrowed identity, null when the owner is closed.

   function Holds_Samplers (Owner : Event) return Boolean;
   --  Inspect the local owner state.
   --  @param Owner The event owner.
   --  @return Whether sampler references are still held, without a native call.

   procedure Close (Owner : in out Event; Result : out Results.Outcome);
   --  Release one owned native reference if open. If sampler references are
   --  held for this command, first query its execution status once. While the
   --  command has neither completed nor terminated, Close changes nothing and
   --  returns Invalid_Argument: wait for the event, then close it. A failed
   --  status query also changes nothing.
   --
   --  Sampler cleanup can make partial progress. Every held reference is tried;
   --  successful releases are committed and never repeated, refused ones stay
   --  held, the first failure is returned, and the event, if open, stays open.
   --  Calling Close again retries only what remains. If every sampler is
   --  released but the event release fails, the event stays open and holds no
   --  samplers. Finalization makes one attempt and never waits: references it
   --  cannot release, including those of a command not observed finished, stay
   --  unreleased permanently.
   --  @param Owner Remains open on release failure; a closed owner is a no-op
   --         unless a failed launch left sampler releases to retry.
   --  @param Result Outcome preserving the original native failure.

   type Dependencies is array (Integer range <>) of Identity;
   --  Ordered borrowed identities, possibly from different queues in one
   --  context. Null identities are rejected. Repeated identities are forwarded
   --  as given; they are not removed or reordered. Bounds need not start at 1.

   No_Dependencies : constant Dependencies (1 .. 0);
   --  Empty wait list for enqueue operations, not for Wait.

   subtype Event_Limit is Natural range 0 .. 65_536;
   --  Hard ceiling on per-call list processing and scratch space. The native
   --  event array uses at most 512 KiB on the qualified 64-bit hosts.

   Default_Max_Events : constant Event_Limit := 64;
   --  Default maximum number of events per wait or enqueue.

   type Limits is record
      Max_Events : Event_Limit := Default_Max_Events;
      Information : Discovery.Limits := Discovery.Default_Limits;
   end record;
   --  Per-operation limits for dependency validation and marshalling.
   --  @field Max_Events Element limit applied before any metadata query or allocation.
   --  @field Information Limits for native context queries during validation.

   Default_Limits : constant Limits := (others => <>);
   --  Default bounds for waiting and enqueuing.

   package Context_Identities is new Results.Scalars (Raw.Context);
   --  Borrowed event context; never null on success.
   package Queue_Identities is new Results.Scalars (Raw.Command_Queue);
   --  Borrowed queue, or Raw.Null_Command_Queue on success if absent.
   package Command_Types is new Results.Scalars (Raw.Command_Type);
   --  Full native command identifier, including unrecognized values.
   package Counts is new Results.Scalars (Raw.UInt);
   --  Full native reference count; not a lifetime or synchronization guarantee.

   type Execution_State is (Queued, Submitted, Running, Complete, Failed, Unrecognized);
   --  Classification of a successfully queried command execution status.
   --  @enum Queued Native CL_QUEUED.
   --  @enum Submitted Native CL_SUBMITTED.
   --  @enum Running Native CL_RUNNING.
   --  @enum Complete Native CL_COMPLETE (successful completion).
   --  @enum Failed A negative native command status, not a query failure.
   --  @enum Unrecognized An unknown nonnegative native command status.

   type Execution_Observation is record
      State : Execution_State;
      Code  : Raw.Int;
   end record;
   --  The classification and exact signed command status.
   --  @field State Interpreted execution state.
   --  @field Code Original signed cl_int, even if unrecognized or negative.

   package Execution_Statuses is new Results.Scalars (Execution_Observation);
   --  Query outcome; a successful observation may report a failed command.

   function Associated_Context (Item : Identity; Budget : Discovery.Limits := Discovery.Default_Limits)
                                return Context_Identities.Result;
   --  Query the native context without retaining it.
   --  @param Item Live borrowed event.
   --  @param Budget Bounds the fixed native query buffer.
   --  @return Borrowed context, valid while the event keeps it alive.

   function Associated_Queue (Item : Identity; Budget : Discovery.Limits := Discovery.Default_Limits)
                              return Queue_Identities.Result;
   --  Query the native command queue without retaining it.
   --  @param Item Live borrowed event.
   --  @param Budget Bounds the fixed native query buffer.
   --  @return Borrowed queue identity, or null if no queue is associated.

   function Command_Type (Item : Identity; Budget : Discovery.Limits := Discovery.Default_Limits)
                           return Command_Types.Result;
   --  Query the native command type without classifying unknown values.
   --  @param Item Live borrowed event.
   --  @param Budget Bounds the fixed native query buffer.
   --  @return The original native command type or query failure.

   function Execution_Status (Item : Identity; Budget : Discovery.Limits := Discovery.Default_Limits)
                               return Execution_Statuses.Result;
   --  Observe the signed execution status, not the result of waiting.
   --  @param Item Live borrowed event.
   --  @param Budget Bounds the fixed native query buffer.
   --  @return Execution observation or query failure; does not wait.

   function Reference_Count (Item : Identity; Budget : Discovery.Limits := Discovery.Default_Limits)
                              return Counts.Result;
   --  Query the native reference count without acquiring a reference.
   --  @param Item Live borrowed event.
   --  @param Budget Bounds the fixed native query buffer.
   --  @return An instantaneous native reference count or query failure.

   type Profiling_Stage is (Queued, Submitted, Start, Ended);
   --  The four initial OpenCL command profiling selectors.
   --  @enum Queued Time the command was enqueued.
   --  @enum Submitted Time the command was submitted to the device.
   --  @enum Start Time the command started execution on the device.
   --  @enum Ended Time the command finished execution on the device.

   subtype Timestamp is Raw.ULong;
   --  Unsigned nanoseconds in the device timer domain. Timestamps from
   --  different devices are not assumed comparable. Zero is a valid value.

   package Timestamps is new Results.Scalars (Timestamp);
   --  Native timestamp on success; otherwise no value is provided.

   function Profiling (Item : Identity; Stage : Profiling_Stage;
                       Budget : Discovery.Limits := Discovery.Default_Limits) return Timestamps.Result;
   --  No implicit wait. Profiling can be unavailable even for a live event.
   --  @param Item Live borrowed event.
   --  @param Stage Selects one native timestamp.
   --  @param Budget Bounds the fixed native query buffer.
   --  @return Timestamp or original native error, including profiling unavailable.

   procedure Wait (Items : Dependencies; Result : out Results.Outcome; Budget : Limits := Default_Limits);
   --  May block indefinitely. This is not cancellation, a timeout, or Finish.
   --  No automatic retry or release. Query individual status to diagnose failure.
   --  @param Items A nonempty list of live same-context borrowed events.
   --  @param Result Successful native wait, local rejection, or original native failure.
   --  @param Budget Limits list length and context-query storage.

   procedure Wait (Item : Identity; Result : out Results.Outcome; Budget : Limits := Default_Limits);
   --  Wait for a single borrowed event.
   --  @param Item Live borrowed event.
   --  @param Result As for the list overload.
   --  @param Budget The same limits as for a one-element wait list.

   procedure Wait (Owner : Event; Result : out Results.Outcome; Budget : Limits := Default_Limits);
   --  Wait for the command identified by an owned event.
   --  @param Owner Open event owner, which stays open.
   --  @param Result As for the list overload.
   --  @param Budget The same limits as for a one-element wait list.

   procedure Enqueue_Marker
     (Queue : Command_Queues.Command_Queue; After : Dependencies; Owner : in out Event;
      Result : out Results.Outcome; Budget : Limits := Default_Limits);
   --  An empty list waits on all earlier commands on Queue; a nonempty list
   --  specifies explicit dependencies. Unlike a barrier, a marker does not
   --  impose additional ordering on later commands in an out-of-order queue.
   --  The caller must submit producer queues (e.g. with Flush) as required
   --  for cross-queue progress. This operation neither flushes nor waits.
   --  @param Queue Open managed queue.
   --  @param After Live borrowed events from the context of Queue, or empty.
   --  @param Owner Closed destination, opened only on validated native success.
   --  @param Result Exact native enqueue status if called, or preflight outcome.
   --  @param Budget Limits list length and context-query storage.

   procedure Enqueue_Barrier
     (Queue : Command_Queues.Command_Queue; After : Dependencies; Owner : in out Event;
      Result : out Results.Outcome; Budget : Limits := Default_Limits);
   --  Like the marker, dependencies are explicit if nonempty, otherwise all
   --  earlier commands on Queue. Unlike the marker, the barrier prevents
   --  all following commands on Queue from executing before it completes.
   --  The caller is responsible for cross-queue submission as with the marker.
   --  @param Queue Open managed queue.
   --  @param After Live borrowed events from the context of Queue, or empty.
   --  @param Owner Closed destination, opened only on validated native success.
   --  @param Result Exact native enqueue status if called, or preflight outcome.
   --  @param Budget Limits list length and context-query storage.

private
   type Identity is record
      ID : Raw.Event := Raw.Null_Event;
   end record;

   No_Dependencies : constant Dependencies (1 .. 0) := [];

   --  Sampler references retained for one launch; null entries are released.
   type Sampler_Holds is array (Positive range <>) of Raw.Sampler;
   type Sampler_Holds_Access is access Sampler_Holds;

   type Event is new Ada.Finalization.Limited_Controlled with record
      ID : Raw.Event := Raw.Null_Event;
      Held : Sampler_Holds_Access;
   end record;

   procedure Release_Holds (Held : in out Sampler_Holds_Access; Result : out Results.Outcome);
   --  Release every held reference. Stops nothing on failure: each refused
   --  reference stays held and the first failure is returned.
   --  @param Held The references; freed and set to null once all are released.
   --  @param Result Success, or the first native release failure.

   procedure Abandon_Holds (Held : in out Sampler_Holds_Access);
   --  Forget the references without releasing them: only Ada storage is freed.
   --  @param Held The references to abandon; null afterwards.

   overriding procedure Finalize (Owner : in out Event);
   --  @exclude
   --  @param Owner The event owner leaving scope.

   procedure Acquire
     (Owner : in out Event; Enqueue : not null access function (Output : access Raw.Event) return Raw.Int;
      Result : out Results.Outcome);
   --  Private transaction for native enqueues with an event output. The callback
   --  must implement the native ownership contract and must not retain Output.
   --  @exclude
   --  @param Owner Closed event destination.
   --  @param Enqueue Internal native enqueue callback.
   --  @param Result Native or validation outcome.

   function List_Preflight (Items : Dependencies; Budget : Limits) return Results.Outcome;
   --  @exclude

   procedure With_List
     (Items : Dependencies; Parent : Raw.Context; Budget : Limits;
      Dispatch : not null access procedure
        (Count : Raw.UInt; First : access constant Raw.Event; Result : out Results.Outcome);
      Result : out Results.Outcome);
   --  @exclude
end OpenCL.Events;