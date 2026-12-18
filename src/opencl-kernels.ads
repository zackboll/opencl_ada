--  SPDX-License-Identifier: Apache-2.0

private with Ada.Finalization;
with OpenCL.Discovery;
with OpenCL.Programs;
with OpenCL.Raw;
with OpenCL.Results;

package OpenCL.Kernels is
   --  Named kernels and bounded metadata; no argument binding or execution.
   --  The caller must synchronize access, closure and finalization of the
   --  same owner, and keep input owners and borrowed devices live during calls.

   type Kernel is limited private;
   --  Initially empty. An open owner holds one native reference. A live
   --  native kernel keeps its program, and transitively its context, alive
   --  independently of the Ada owners. Closing an owner need not destroy
   --  the native object if another native reference remains.

   Default_Max_Name_Bytes : constant Discovery.Native_Size := 4_096;
   --  Maximum temporary native name storage, including the terminating NUL.

   procedure Create
     (Owner : in out Kernel; On_Program : Programs.Program; Name : String;
      Result : out Results.Outcome;
      Max_Name_Bytes : Discovery.Native_Size := Default_Max_Name_Bytes);
   --  Pass the exact nonempty name plus one terminating NUL; embedded NUL
   --  is invalid. The runtime validates the name and executable. No implicit
   --  build or Ada retain of the program or context occurs.
   --  @param Owner An empty kernel owner; unchanged on failure.
   --  @param On_Program An open managed program.
   --  @param Name The exact function name bytes, with any valid lower bound.
   --  @param Result The creation outcome and native status when available.
   --  @param Max_Name_Bytes The native storage budget, including the NUL.

   procedure Close (Owner : in out Kernel; Result : out Results.Outcome);
   --  Empty owners make no native call. Failure leaves the owner open for
   --  retry. Finalization attempts one best-effort release.
   --  @param Owner The kernel owner.
   --  @param Result The release outcome.

   function Is_Open (Owner : Kernel) return Boolean;
   --  Test owner state without a native call.
   --  @param Owner The kernel owner.
   --  @return Whether Owner holds a reference.

   function Borrow (Owner : Kernel) return Raw.Kernel;
   --  No retain or ownership transfer. Do not release a borrowed identity.
   --  @param Owner The kernel owner.
   --  @return The native identity, or null if empty.

   subtype Program_Identity is Raw.Program;
   --  A borrowed native program identity, not an Ada Program owner.
   package Program_Identities is new Results.Scalars (Program_Identity);
   --  Results carrying borrowed program identities.
   package Context_Identities renames Programs.Context_Identities;
   --  Results carrying borrowed context identities.
   package Counts renames Programs.Counts;
   --  Results carrying full-width native unsigned counts.
   package Sizes is new Results.Scalars (Discovery.Native_Size);
   --  Results carrying native size_t work-group values.
   package Memory_Sizes is new Results.Scalars (Discovery.Byte_Count);
   --  Results carrying full-width native cl_ulong byte counts.

   type Work_Group_Dimensions is array (Positive range 1 .. 3) of Discovery.Native_Size
     with Convention => C;
   --  Ordered X, Y, Z dimensions; all zero if no size is required.
   package Dimension_Results is new Results.Scalars (Work_Group_Dimensions);
   --  Results carrying the three native compile-time dimensions.

   function Function_Name (Owner : Kernel; Budget : Discovery.Limits := Discovery.Default_Limits)
                          return Results.Strings.Result;
   --  @param Owner An open kernel.
   --  @param Budget Bounds native bytes including NUL and retrieval attempts.
   --  @return The complete function name without its terminator, or a failure.

   function Number_Of_Arguments (Owner : Kernel; Budget : Discovery.Limits := Discovery.Default_Limits)
                                 return Counts.Result;
   --  @param Owner An open kernel.
   --  @param Budget Bounds native metadata storage.
   --  @return The full native argument count, including zero, or a failure.

   function Reference_Count (Owner : Kernel; Budget : Discovery.Limits := Discovery.Default_Limits)
                            return Counts.Result;
   --  The native count is an observation, not a synchronization primitive.
   --  @param Owner An open kernel.
   --  @param Budget Bounds native metadata storage.
   --  @return The native reference count, or a failure.

   function Associated_Context (Owner : Kernel; Budget : Discovery.Limits := Discovery.Default_Limits)
                               return Context_Identities.Result;
   --  @param Owner An open kernel, even after the original context owner closes.
   --  @param Budget Bounds native metadata storage.
   --  @return The borrowed native context identity, or a failure.

   function Associated_Program (Owner : Kernel; Budget : Discovery.Limits := Discovery.Default_Limits)
                               return Program_Identities.Result;
   --  @param Owner An open kernel, even after the original program owner closes.
   --  @param Budget Bounds native metadata storage.
   --  @return The borrowed native program identity, or a failure.

   function Attributes (Owner : Kernel; Budget : Discovery.Limits := Discovery.Default_Limits)
                        return Results.Strings.Result;
   --  OpenCL 1.2 selector. Runtime errors are returned without fallback.
   --  @param Owner An open kernel.
   --  @param Budget Bounds native bytes including NUL and retrieval attempts.
   --  @return The complete attribute string (possibly empty), or a failure.

   function Work_Group_Size
     (Owner : Kernel; Device : Discovery.Device; Budget : Discovery.Limits := Discovery.Default_Limits)
      return Sizes.Result;
   --  The kernel-specific limit is not the device-wide limit. None of these
   --  independent observations by itself establishes a valid NDRange.
   --  @param Owner An open kernel.
   --  @param Device The explicit non-null borrowed device identity.
   --  @param Budget Bounds native metadata storage.
   --  @return The kernel's maximum work-group size for Device, or a failure.

   function Compile_Work_Group_Size
     (Owner : Kernel; Device : Discovery.Device; Budget : Discovery.Limits := Discovery.Default_Limits)
      return Dimension_Results.Result;
   --  @param Owner An open kernel.
   --  @param Device The explicit non-null borrowed device identity.
   --  @param Budget Bounds native metadata storage.
   --  @return The three required dimensions (or three zeros), or a failure.

   function Local_Memory_Size
     (Owner : Kernel; Device : Discovery.Device; Budget : Discovery.Limits := Discovery.Default_Limits)
      return Memory_Sizes.Result;
   --  Implementation-dependent. Argument-dependent local memory needs
   --  separate treatment when kernel arguments are supported.
   --  @param Owner An open kernel.
   --  @param Device The explicit non-null borrowed device identity.
   --  @param Budget Bounds native metadata storage.
   --  @return Native local memory bytes, or a failure.

   function Preferred_Work_Group_Size_Multiple
     (Owner : Kernel; Device : Discovery.Device; Budget : Discovery.Limits := Discovery.Default_Limits)
      return Sizes.Result;
   --  OpenCL 1.1 query: an implementation-dependent performance hint, not an execution requirement.
   --  @param Owner An open kernel.
   --  @param Device The explicit non-null borrowed device identity.
   --  @param Budget Bounds native metadata storage.
   --  @return Native preferred size multiple, or a failure.

   function Private_Memory_Size
     (Owner : Kernel; Device : Discovery.Device; Budget : Discovery.Limits := Discovery.Default_Limits)
      return Memory_Sizes.Result;
   --  OpenCL 1.1 query: implementation-dependent minimum private memory per work-item.
   --  @param Owner An open kernel.
   --  @param Device The explicit non-null borrowed device identity.
   --  @param Budget Bounds native metadata storage.
   --  @return Native private memory bytes, or a failure.

private
   type Kernel is new Ada.Finalization.Limited_Controlled with record
      ID : Raw.Kernel := Raw.Null_Kernel;
   end record;

   overriding procedure Finalize (Owner : in out Kernel);
end OpenCL.Kernels;