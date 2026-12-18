--  SPDX-License-Identifier: Apache-2.0

private with Ada.Finalization;
with OpenCL.Discovery.Devices;
with OpenCL.Raw;
with OpenCL.Results;

package OpenCL.Contexts is
   --  Explicit ownership of one OpenCL context reference. Independent owners
   --  do not share Ada state; callers must synchronize use of the same owner.

   type Context is limited private;
   --  Starts empty; cannot be copied. Finalization attempts one best-effort
   --  release if still open, suppressing failures and exceptions. It cannot
   --  guarantee cleanup if the runtime refuses the release.

   procedure Create
     (Owner : in out Context; On_Platform : Discovery.Platform;
      Devices : Discovery.Devices.Device_List; Result : out Results.Outcome;
      Budget : Discovery.Limits := Discovery.Default_Limits);
   --  Create without a callback, forwarding the exact supplied identities in
   --  order. OpenCL checks platform/device compatibility.
   --  @param Owner Must be empty; acquires one reference only on success.
   --  @param On_Platform Explicit borrowed platform.
   --  @param Devices Nonempty collection of borrowed device identities.
   --  @param Result Outcome and exact native error code, when available.
   --  @param Budget Bounds device count and native temporary bytes.

   procedure Create
     (Owner : in out Context; On_Platform : Discovery.Platform;
      Filter : Discovery.Devices.Device_Type; Result : out Results.Outcome;
      Budget : Discovery.Limits := Discovery.Default_Limits);
   --  Create without a callback using the explicit platform and type mask.
   --  @param Owner Must be empty; acquires one reference only on success.
   --  @param On_Platform Explicit borrowed platform.
   --  @param Filter Nonzero mask of known types or the special All_Types mask.
   --  @param Result Outcome and exact native error code, when available.
   --  @param Budget Bounds native property storage, not runtime device selection.

   procedure Close (Owner : in out Context; Result : out Results.Outcome);
   --  Release once. Closing an empty owner succeeds without calling OpenCL.
   --  On failure the owner keeps its reference and may be closed again.
   --  @param Owner The sole Ada owner of this reference.
   --  @param Result Outcome; a failed native release preserves its status.

   function Is_Open (Owner : Context) return Boolean;
   --  @param Owner The context owner.
   --  @return Whether Owner holds a reference (not a fresh native validity check).

   function Borrow (Owner : Context) return Raw.Context;
   --  Does not retain or authorize release. Caller must keep the owner open
   --  during use and synchronize against closing or finalization.
   --  @param Owner The context owner.
   --  @return The exact native identity, or Raw.Null_Context for an empty owner.

   package Counts is new Results.Scalars (Discovery.Count);
   --  Results carrying a full-width cl_uint observation.

   package Platforms is new Results.Scalars (Discovery.Platform);
   --  Results carrying a borrowed platform identity.

   function Reference_Count (Owner : Context; Budget : Discovery.Limits := Discovery.Default_Limits)
                             return Counts.Result;
   --  A runtime observation, not a synchronization or ownership decision.
   --  @param Owner An open context owner.
   --  @param Budget Bound on the native information buffer.
   --  @return The complete runtime count or a failure.

   function Number_Of_Devices (Owner : Context; Budget : Discovery.Limits := Discovery.Default_Limits)
                                return Counts.Result;
   --  @param Owner An open context owner.
   --  @param Budget Bound on the native information buffer.
   --  @return The full-width, nonzero device count or a failure.

   function Associated_Devices (Owner : Context; Budget : Discovery.Limits := Discovery.Default_Limits)
                                 return Discovery.Devices.Lists.Result;
   --  @param Owner An open context owner; keep it open while using the views.
   --  @param Budget Bounds native bytes, device slots and retrieval attempts.
   --  @return Borrowed identities in runtime order, or a failure without values.

   function Platform_Property (Owner : Context; Budget : Discovery.Limits := Discovery.Default_Limits)
                                return Platforms.Result;
   --  Query and validate the supported terminated property list. Unknown keys,
   --  missing termination and a different platform are inconsistent responses.
   --  @param Owner An open context owner.
   --  @param Budget Bounds native bytes and retrieval attempts.
   --  @return The borrowed platform explicitly used at creation, or a failure.

private
   type Context is new Ada.Finalization.Limited_Controlled with record
      ID       : Raw.Context := Raw.Null_Context;
      Platform : Discovery.Platform;
   end record;
   overriding procedure Finalize (Owner : in out Context);
end OpenCL.Contexts;