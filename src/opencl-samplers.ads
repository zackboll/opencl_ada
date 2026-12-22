--  SPDX-License-Identifier: Apache-2.0

private with Ada.Finalization;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery;
with OpenCL.Raw;
with OpenCL.Results;

package OpenCL.Samplers is
   --  Ownership of one native sampler reference and its bounded metadata.
   --
   --  Samplers belong to the optional image feature. A context in which no
   --  device supports images rejects creation with CL_INVALID_OPERATION; an
   --  OpenCL version report, including 3.x, says nothing about it. See
   --  OpenCL.Images.Supports_Images. A sampler that is valid to create is not
   --  thereby supported by every device or usable with every image read.
   --
   --  Creation uses clCreateSampler (core 1.0, deprecated in 2.0 but part of
   --  the OpenCL 1.2 API). No OpenCL 2.x entry point is used or tried.
   --  Callers must synchronize use of an owner with its creation, closure and
   --  finalization.

   type Sampler is limited private;
   --  Starts empty and cannot be copied. Finalization attempts one best-effort
   --  release if open, suppressing failures and exceptions. No queue is used.

   type Addressing is (None, Clamp_To_Edge, Clamp, Repeat, Mirrored_Repeat);
   --  Treatment of out-of-range image coordinates.
   --  @enum None CL_ADDRESS_NONE: the kernel guarantees coordinates are inside.
   --  @enum Clamp_To_Edge CL_ADDRESS_CLAMP_TO_EDGE.
   --  @enum Clamp CL_ADDRESS_CLAMP: out-of-range reads see the border color.
   --  @enum Repeat CL_ADDRESS_REPEAT; needs normalized coordinates.
   --  @enum Mirrored_Repeat CL_ADDRESS_MIRRORED_REPEAT (core 1.1); needs
   --        normalized coordinates.

   type Filtering is (Nearest, Linear);
   --  Image filtering applied by a sampled read.
   --  @enum Nearest CL_FILTER_NEAREST.
   --  @enum Linear CL_FILTER_LINEAR; integer image reads do not support it.

   package Counts is new Results.Scalars (Discovery.Count);
   --  Results carrying a full native count.
   package Flags is new Results.Scalars (Boolean);
   --  Results carrying a validated OpenCL Boolean.
   package Addressing_Modes is new Results.Scalars (Addressing);
   --  Results carrying a recognized addressing mode.
   package Filter_Modes is new Results.Scalars (Filtering);
   --  Results carrying a recognized filter mode.
   subtype Context_Identity is Command_Queues.Context_Identity;
   --  Borrowed native context identity. Keep the issuing sampler open while
   --  using it. Equality compares native identities, not Ada owners.
   package Context_Identities is new Results.Scalars (Context_Identity);
   --  Results carrying a borrowed context identity.

   procedure Create
     (Owner : in out Sampler; On_Context : Contexts.Context; Normalized : Boolean;
      Mode : Addressing; Filter : Filtering; Result : out Results.Outcome);
   --  Create a sampler. Repeat and Mirrored_Repeat without normalized
   --  coordinates are rejected locally, because OpenCL C defines those modes
   --  for normalized coordinates only. All other combinations are passed to
   --  the runtime, whose status is preserved. The native sampler keeps its
   --  context alive; no extra context retain or link to the Ada context owner
   --  is held.
   --  @param Owner Must be empty; acquires one reference only on validated success.
   --  @param On_Context Explicit open context owner, required only during Create.
   --  @param Normalized Whether kernels pass coordinates scaled to 0.0 .. 1.0.
   --  @param Mode Addressing mode.
   --  @param Filter Filter mode.
   --  @param Result Outcome with the exact runtime status on native failure.

   procedure Close (Owner : in out Sampler; Result : out Results.Outcome);
   --  Closing an empty owner makes no native call. No Flush or Finish is issued.
   --  @param Owner Sampler owner; remains open if native release fails, for retry.
   --  @param Result Outcome with the exact runtime status on native failure.

   function Is_Open (Owner : Sampler) return Boolean;
   --  Inspect only the Ada owner's state.
   --  @param Owner The sampler owner.
   --  @return Whether Owner holds a reference; not a native validity check.

   function Borrow (Owner : Sampler) return Raw.Sampler;
   --  No ownership is transferred. Keep the owner open while using the view.
   --  @param Owner The sampler owner.
   --  @return The exact native identity, or Raw.Null_Sampler.

   function Reference_Count (Owner : Sampler; Budget : Discovery.Limits := Discovery.Default_Limits)
                             return Counts.Result;
   --  Reference counts are observations, not synchronization guarantees.
   --  @param Owner An open sampler owner.
   --  @param Budget Bounds native information storage.
   --  @return The positive native reference count, or a failure.

   function Associated_Context (Owner : Sampler; Budget : Discovery.Limits := Discovery.Default_Limits)
                                return Context_Identities.Result;
   --  Does not retain the context and does not require the original Ada owner.
   --  @param Owner An open sampler owner.
   --  @param Budget Bounds native information storage.
   --  @return Associated non-null borrowed native context identity or a failure.

   function Normalized_Coordinates (Owner : Sampler; Budget : Discovery.Limits := Discovery.Default_Limits)
                                    return Flags.Result;
   --  Any cl_bool other than CL_FALSE or CL_TRUE is an inconsistent response.
   --  @param Owner An open sampler owner.
   --  @param Budget Bounds native information storage.
   --  @return Whether the sampler takes normalized coordinates, or a failure.

   function Addressing_Mode (Owner : Sampler; Budget : Discovery.Limits := Discovery.Default_Limits)
                             return Addressing_Modes.Result;
   --  A native value outside the five OpenCL 1.2 modes is reported as
   --  Inconsistent_Response and not converted. Use Raw.Get_Sampler_Info with
   --  Borrow to read the unrecognized value itself.
   --  @param Owner An open sampler owner.
   --  @param Budget Bounds native information storage.
   --  @return The recognized addressing mode, or a failure.

   function Filter_Mode (Owner : Sampler; Budget : Discovery.Limits := Discovery.Default_Limits)
                         return Filter_Modes.Result;
   --  A native value other than nearest or linear is reported as
   --  Inconsistent_Response, as for Addressing_Mode.
   --  @param Owner An open sampler owner.
   --  @param Budget Bounds native information storage.
   --  @return The recognized filter mode, or a failure.

private
   type Sampler is new Ada.Finalization.Limited_Controlled with record
      ID : Raw.Sampler := Raw.Null_Sampler;
   end record;
   --  @exclude
   overriding procedure Finalize (Owner : in out Sampler);
   --  Try to release the reference if it is still owned.
   --  @param Owner The owner leaving scope.
   --  @exclude
end OpenCL.Samplers;
