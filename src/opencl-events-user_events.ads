--  SPDX-License-Identifier: Apache-2.0

private with Ada.Finalization;
with OpenCL.Contexts;

package OpenCL.Events.User_Events is
   --  Application-controlled events (OpenCL 1.1) that gate asynchronous
   --  commands. Borrow the identity into any dependency list, then signal the
   --  event once with Complete or Fail.
   --
   --  PENDING USER EVENTS RESTRICT RELEASE. While commands wait on an
   --  unsignaled user event, OpenCL leaves the behavior of releasing any
   --  non-event object undefined: queues, buffers, images, samplers, kernels,
   --  programs, contexts and sub-devices. That includes Close, scope exit, rollback after a
   --  rejected enqueue and argument replacement. Signal first. This package
   --  cannot detect or enforce that rule for other owners.
   --
   --  Some operations release inside the call. A rejected nonblocking transfer
   --  releases its queue reference unless it was given
   --  Transfers.Defer_Release. These have no such option and are UNSUPPORTED
   --  while any command waits on an unsignaled user event:
   --    * Buffers.Mapping.Map, whose failure releases the references it took;
   --    * launching a kernel that has sampler arguments: a rejected launch or
   --      sampler retain releases samplers, and Execution.Run releases them
   --      even on success;
   --    * closing or finalizing an event that holds samplers;
   --    * Kernels.Set_Argument when it replaces a buffer, image or sampler or
   --      an object assignment is rejected, and Kernels.Retry_Cleanup.
   --  Complete that work before gating, or after signaling.
   --
   --  Ada finalizes the objects of one declarative part in reverse declaration
   --  order. Declare a User_Event AFTER every owner whose commands may wait on
   --  it, so that its finalization runs before theirs. THIS ORDERS
   --  FINALIZATION ONLY; IT DOES NOT GUARANTEE THAT SIGNALING SUCCEEDS. If the
   --  native signal is refused, dependent work may stay blocked and the
   --  releases that follow are unsafe (undefined behavior). A
   --  Transfers.Transfer finalized while its command still waits on an
   --  unsignaled event waits forever.
   --
   --  WHILE AN EVENT IS UNSIGNALED, Events.Wait, Execution.Run, Finish and
   --  blocking transfers that depend on a gated command do not return unless
   --  another task signals. Some runtimes also block in Command_Queues.Flush
   --  (observed on Oclgrind 21.10). Where the application allows it, signal
   --  before submitting, or signal from a task that does neither.
   --
   --  Signaling resolves a dependency. It is not a host synchronization point,
   --  and Complete does not establish that any dependent command has run or
   --  succeeded: wait for that command's own event. A terminated command may
   --  leave its queue and context with implementation-defined behavior. Nothing
   --  here flushes, finishes or waits; submit producer queues explicitly as
   --  usual. Callers must synchronize creation, signaling and closure of one
   --  owner.

   type User_Event is limited private;
   --  Owns one native reference when open; starts closed and cannot be copied.
   --
   --  FINALIZATION TRIES TO FAIL AN UNSIGNALED EVENT. It signals
   --  Finalization_Status once. If the runtime accepts it, the waiting commands
   --  are terminated and the reference is released. It never signals success
   --  and never waits. If signaling fails, the reference is released only if
   --  one status query confirms a terminal status; otherwise it is deliberately
   --  abandoned (leaked), and commands still waiting on it may wait forever.
   --  Releasing other owners afterwards is then unsafe, and finalization cannot
   --  prevent it. A refused release at finalization also leaks. Use Complete or
   --  Fail, then Close, to observe failures.

   type Signal_State is (Closed, Unsignaled, Completed, Failed);
   --  Local knowledge of an owner; no native call is made to obtain it.
   --  @enum Closed No reference is owned.
   --  @enum Unsignaled Open, and no terminal status is established.
   --  @enum Completed CL_COMPLETE was accepted, or observed by Close.
   --  @enum Failed A negative status was accepted, or observed by Close.

   use type Raw.Int;
   Finalization_Status : constant Raw.Int := -20_020;
   --  The negative status that finalization gives an unsignaled event. It is a
   --  binding choice outside the pinned Khronos error codes, not a value
   --  reserved by OpenCL.

   procedure Create (Owner : in out User_Event; On_Context : Contexts.Context; Result : out Results.Outcome);
   --  Create one user event, whose initial execution status is CL_SUBMITTED.
   --  The native event keeps its context alive; no extra context retain or
   --  link to the Ada context owner is held.
   --  @param Owner Must be closed; acquires one reference only on validated success.
   --  @param On_Context Explicit open context owner, required only during Create.
   --  @param Result Outcome with the exact runtime status on native failure. A
   --         contradictory or unwritten native reply is Inconsistent_Response
   --         and transfers no ownership.

   function Is_Open (Owner : User_Event) return Boolean;
   --  Inspect the local owner state.
   --  @param Owner The user event owner.
   --  @return Whether the owner holds a reference, without a native call.

   function Borrow (Owner : User_Event) return Identity;
   --  Borrow the event without retaining it, for dependency lists, waits and
   --  queries. It reports command type CL_COMMAND_USER, no queue and no
   --  profiling data.
   --  @param Owner Keep this owner open or independently ensure native lifetime.
   --  @return The borrowed identity, null when the owner is closed.

   function State (Owner : User_Event) return Signal_State;
   --  Inspect the local owner state. A status set through Raw is not reflected
   --  until Close observes it.
   --  @param Owner The user event owner.
   --  @return The local state; no native call is made.

   function Execution_Status (Owner : User_Event; Budget : Discovery.Limits := Discovery.Default_Limits)
                              return Execution_Statuses.Result;
   --  Query the native execution status once without waiting or changing the
   --  owner.
   --  @param Owner An open user event owner.
   --  @param Budget Bounds the fixed native query buffer.
   --  @return The exact signed status, Invalid_Argument if closed, or the
   --          query failure.

   procedure Complete (Owner : in out User_Event; Result : out Results.Outcome);
   --  Signal CL_COMPLETE once, allowing waiting commands to proceed.
   --  @param Owner Must be Unsignaled, otherwise Invalid_Argument without a
   --         native call.
   --  @param Result The exact native status, including success. A failure
   --         leaves the owner Unsignaled; the caller may signal again.

   procedure Fail (Owner : in out User_Event; Status : Raw.Int; Result : out Results.Outcome);
   --  Signal an explicit negative status once, terminating waiting commands.
   --  Their own events need not report the same code.
   --  @param Owner Must be Unsignaled, otherwise Invalid_Argument without a
   --         native call.
   --  @param Status Any negative cl_int, forwarded exactly. Zero and positive
   --         values are Invalid_Argument without a native call.
   --  @param Result As for Complete.

   procedure Close (Owner : in out User_Event; Result : out Results.Outcome);
   --  Release the reference of a resolved event. Close never signals. For an
   --  Unsignaled owner it first queries the execution status once, to notice a
   --  status set through Raw: a nonterminal status changes nothing and returns
   --  Invalid_Argument, and a failed query changes nothing and returns that
   --  failure. Signal with Complete or Fail, then close.
   --  @param Owner Remains open on refusal or release failure, for retry. A
   --         closed owner is a no-op.
   --  @param Result Outcome preserving the original native failure.

private
   type User_Event is new Ada.Finalization.Limited_Controlled with record
      Item : Identity;
      Current : Signal_State := Closed;
   end record;

   overriding procedure Finalize (Owner : in out User_Event);
   --  @exclude
   --  @param Owner The user event owner leaving scope.
end OpenCL.Events.User_Events;
