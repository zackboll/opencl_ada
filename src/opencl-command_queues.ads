--  SPDX-License-Identifier: Apache-2.0

private with Ada.Finalization;
with OpenCL.Contexts;
with OpenCL.Discovery;
with OpenCL.Raw;
with OpenCL.Results;

package OpenCL.Command_Queues is
   --  Explicit ownership of one host command queue reference. Callers must
   --  synchronize use of an owner with creation, close and finalization of
   --  that owner. In particular, keep the context owner open during Create.

   type Command_Queue is limited private;
   --  Starts empty and cannot be copied. Finalization tries one best-effort
   --  release if open, suppressing failures and exceptions. It does not Finish.

   type Creation_Path is (Legacy, With_Properties);
   --  No fallback is attempted. Only the legacy symbol is required at link time.
   --  @enum Legacy OpenCL 1.0 clCreateCommandQueue (deprecated in 2.0).
   --  @enum With_Properties Resolve core OpenCL 2.0 clCreateCommandQueueWithProperties
   --                        in the linked Linux loader when requested.

   type Host_Properties is record
      Out_Of_Order : Boolean := False;
      Profiling    : Boolean := False;
   end record;
   --  Host queue options; defaults request in-order execution without profiling.
   --  @field Out_Of_Order Request out-of-order execution if supported.
   --  @field Profiling Request native queue profiling if supported.

   procedure Create
     (Owner : in out Command_Queue; On_Context : Contexts.Context;
      On_Device : Discovery.Device; Options : Host_Properties;
      Path : Creation_Path; Result : out Results.Outcome;
      Budget : Discovery.Limits := Discovery.Default_Limits);
   --  OpenCL checks context/device compatibility and requested capabilities.
   --  An unresolved modern entry point yields Entry_Point_Unavailable with no
   --  native status and leaves Owner empty; this is not a device capability check.
   --  The native queue keeps its context alive without a separate Ada retain.
   --  @param Owner Must be empty; acquires one reference only on validated success.
   --  @param On_Context Explicit open context owner, needed only during this call.
   --  @param On_Device Explicit borrowed device belonging to On_Context.
   --  @param Options Requested host queue options, never silently dropped.
   --  @param Path Explicit choice of native entry point.
   --  @param Result Outcome with the exact runtime status on native failure.
   --  @param Budget Bounds temporary native bytes for With_Properties only.

   procedure Close (Owner : in out Command_Queue; Result : out Results.Outcome);
   --  Closing an empty owner makes no native call. Native release implicitly
   --  flushes but this operation does not Finish. Other references or pending
   --  commands may keep the queue alive after release.
   --  @param Owner The queue owner; remains open if native release fails.
   --  @param Result Outcome with the exact runtime status on native failure.

   function Is_Open (Owner : Command_Queue) return Boolean;
   --  Inspect the Ada owner's state without making a native call.
   --  @param Owner The queue owner.
   --  @return Whether Owner holds a reference; not a native validity check.

   function Borrow (Owner : Command_Queue) return Raw.Command_Queue;
   --  No reference is acquired or transferred. Keep the owner open during use.
   --  @param Owner The queue owner.
   --  @return The exact native queue identity, or Raw.Null_Command_Queue.

   subtype Context_Identity is Raw.Context;
   --  Opaque borrowed identity, not ownership. Keep the issuing queue open
   --  while using it. The original Ada context owner need not still exist.

   function Borrow (Item : Context_Identity) return Raw.Context;
   --  No reference is acquired or transferred; do not release this view.
   --  @param Item A queue-associated context identity returned by a query.
   --  @return The exact borrowed native context handle.

   subtype Property_Mask is Raw.Command_Queue_Properties;
   --  Full native bitfield, including bits not recognized by Host_Properties.

   package Context_Identities is new Results.Scalars (Context_Identity);
   --  Result carrying a borrowed context identity.
   package Device_Identities is new Results.Scalars (Discovery.Device);
   --  Result carrying a borrowed device identity.
   package Counts is new Results.Scalars (Discovery.Count);
   --  Result carrying the full-width cl_uint count.
   package Masks is new Results.Scalars (Property_Mask);
   --  Result carrying the full-width native property mask.

   function Associated_Context
     (Owner : Command_Queue; Budget : Discovery.Limits := Discovery.Default_Limits)
      return Context_Identities.Result;
   --  Query the native queue's context without retaining it.
   --  @param Owner An open queue owner, even if its context owner was closed.
   --  @param Budget Bounds the native information buffer.
   --  @return The associated borrowed context identity or a failure.

   function Associated_Device
     (Owner : Command_Queue; Budget : Discovery.Limits := Discovery.Default_Limits)
      return Device_Identities.Result;
   --  Query the native queue's device without retaining it.
   --  @param Owner An open queue owner; keep it open while using the device view.
   --  @param Budget Bounds the native information buffer.
   --  @return The associated borrowed device identity or a failure.

   function Reference_Count
     (Owner : Command_Queue; Budget : Discovery.Limits := Discovery.Default_Limits)
      return Counts.Result;
   --  A runtime observation, not a synchronization or ownership decision.
   --  @param Owner An open queue owner.
   --  @param Budget Bounds the native information buffer.
   --  @return The complete native count or a failure.

   function Properties
     (Owner : Command_Queue; Budget : Discovery.Limits := Discovery.Default_Limits)
      return Masks.Result;
   --  Query the native bitfield without discarding unrecognized bits.
   --  @param Owner An open queue owner.
   --  @param Budget Bounds the native information buffer.
   --  @return The full native property bitfield or a failure.

   procedure Flush (Owner : Command_Queue; Result : out Results.Outcome);
   --  Issue previously queued work under the native clFlush contract; this
   --  does not wait for that work to complete.
   --  @param Owner An open queue owner.
   --  @param Result Outcome with the exact runtime status on native failure.

   procedure Finish (Owner : Command_Queue; Result : out Results.Outcome);
   --  Wait for previously queued commands under the native clFinish contract.
   --  May block for an implementation-dependent duration; no Ada cancellation
   --  or timeout guarantee is provided.
   --  @param Owner An open queue owner.
   --  @param Result Outcome with the exact runtime status on native failure.

private
   type Command_Queue is new Ada.Finalization.Limited_Controlled with record
      ID : Raw.Command_Queue := Raw.Null_Command_Queue;
   end record;
   overriding procedure Finalize (Owner : in out Command_Queue);
   --  @exclude
   --  @param Owner The owner leaving scope.

end OpenCL.Command_Queues;