--  SPDX-License-Identifier: Apache-2.0

private with Ada.Finalization;
with OpenCL.Contexts;
with OpenCL.Discovery.Devices;
with OpenCL.Raw;
with OpenCL.Results;

package OpenCL.Programs is
   --  Managed source programs and synchronous per-device compilation.
   --  Synchronize all builds, queries, closure and finalization of the same
   --  owner. Separate queries are not an atomic snapshot.

   type Program is limited private;
   --  Initially empty; holds exactly one native reference when open. The
   --  native program keeps the context alive independently of its Ada owner.

   Default_Max_Source_Bytes : constant Discovery.Native_Size := 1_048_576;
   --  One MiB of logical source by default.

   procedure Create_From_Source
     (Owner : in out Program; On_Context : Contexts.Context; Source : String;
      Result : out Results.Outcome;
      Max_Source_Bytes : Discovery.Native_Size := Default_Max_Source_Bytes);
   --  Create without compiling. A positive explicit native length describes
   --  exactly the supplied bytes. Empty and embedded-NUL source is rejected
   --  by this managed interface, not by the Raw representation.
   --  @param Owner An empty program owner.
   --  @param On_Context An open managed context; not retained by Ada.
   --  @param Source One OpenCL C source string, with any valid lower bound.
   --  @param Result The creation outcome; on failure Owner is unchanged.
   --  @param Max_Source_Bytes Maximum bytes of source and temporary character storage.

   procedure Close (Owner : in out Program; Result : out Results.Outcome);
   --  Release one reference, or do nothing if empty. A failed release leaves
   --  the owner open for retry. Finalization attempts one best-effort release.
   --  @param Owner The program owner.
   --  @param Result The release outcome.

   function Is_Open (Owner : Program) return Boolean;
   --  Whether the owner holds a native reference.
   --  @param Owner The program owner.
   --  @return The local owner state without a native call.

   function Is_Failed_Link (Owner : Program) return Boolean;
   --  Whether Owner holds a program that Compilation.Link returned together
   --  with CL_LINK_PROGRAM_FAILURE. Such an owner is open only for diagnosis:
   --  query Build_Status and Build_Log, then Close it. It is not an executable
   --  or library. Build, Compilation.Compile, use as a header or link input,
   --  and kernel creation are rejected without a native call. A refused Close
   --  keeps this state; a successful Close clears it.
   --  @param Owner The program owner.
   --  @return The local owner state without a native call; False if empty.

   function Borrow (Owner : Program) return Raw.Program;
   --  Borrow the handle without retaining it (null if empty). Do not release
   --  this reference or use the identity after the owner ceases to keep it live.
   --  @param Owner The program owner.
   --  @return The borrowed native identity.

   subtype Context_Identity is Raw.Context;
   --  A borrowed native context identity.

   package Context_Identities is new Results.Scalars (Context_Identity);
   --  Results carrying borrowed context identities.
   package Counts is new Results.Scalars (Discovery.Count);
   --  Results carrying full-width native counts.

   function Associated_Context (Owner : Program; Budget : Discovery.Limits := Discovery.Default_Limits)
                                return Context_Identities.Result;
   --  Query the borrowed context, even after the original Ada owner is closed.
   --  @param Owner An open program.
   --  @param Budget Bounds the metadata storage.
   --  @return The borrowed context identity, or a failure.

   function Reference_Count (Owner : Program; Budget : Discovery.Limits := Discovery.Default_Limits)
                             return Counts.Result;
   --  Query the native reference count. This is an observation, not a synchronization guarantee.
   --  @param Owner An open program.
   --  @param Budget Bounds the metadata storage.
   --  @return The reference count, or a failure.

   function Number_Of_Devices (Owner : Program; Budget : Discovery.Limits := Discovery.Default_Limits)
                               return Counts.Result;
   --  Query the native device count.
   --  @param Owner An open program.
   --  @param Budget Bounds the metadata storage.
   --  @return The device count, or a failure.

   function Associated_Devices (Owner : Program; Budget : Discovery.Limits := Discovery.Default_Limits)
                                return Discovery.Devices.Lists.Result;
   --  Query borrowed device identities in native order without retaining them.
   --  @param Owner An open program.
   --  @param Budget Bounds the native list, count and retrieval attempts.
   --  @return The one-based device list, or a failure.

   type Build_Limits is record
      Max_Devices      : Natural := 4_096;
      Max_Device_Bytes : Discovery.Native_Size := 65_536;
      Max_Option_Bytes : Discovery.Native_Size := 65_536;
      Information      : Discovery.Limits := Discovery.Default_Limits;
   end record;
   --  Per-build input and metadata limits.
   --  @field Max_Devices Maximum number of explicitly selected devices.
   --  @field Max_Device_Bytes Maximum bytes in the native build device list.
   --  @field Max_Option_Bytes Maximum logical option bytes (64 KiB by default).
   --         Nonempty options require one additional byte for NUL, checked separately.
   --  @field Information Bounds the associated-device metadata lookup.

   Default_Build_Limits : constant Build_Limits := (others => <>);
   --  The default limits for explicit synchronous builds.

   function Build
     (Owner : Program; Devices : Discovery.Devices.Device_List; Options : String := "";
      Budget : Build_Limits := Default_Build_Limits) return Results.Outcome;
   --  Compile synchronously for the given nonempty list, in its supplied
   --  order. Empty options pass null; otherwise the exact bytes plus one
   --  terminating NUL are passed. Embedded NUL is rejected. May block for
   --  an implementation-dependent duration; no timeout, cancellation or retry.
   --  The exact native build return status, including success, is present
   --  when compilation was called. Failure leaves the owner and diagnostics available.
   --  A failed link is Invalid_Argument without a native call, so its original
   --  status and log are not replaced.
   --  @param Owner An open program, independent of its original Ada context
   --         owner, for which Is_Failed_Link is False.
   --  @param Devices Distinct non-null borrowed identities associated with Owner.
   --  @param Options Compiler options, not parsed or rewritten.
   --  @param Budget Bounds input allocations and the membership query.
   --  @return The build outcome (not a build-info result).

   type Build_State is (None, Success, Error, In_Progress, Unrecognized);
   --  Interpretation of a per-device native compilation status.

   type Compilation_Status is record
      State : Build_State;
      Code  : Raw.Build_Status;
   end record;
   --  Interpretation and exact signed status, including unknown values.
   --  @field State Interpretation of the native status.
   --  @field Code The unmodified signed OpenCL build status.

   package Build_Statuses is new Results.Scalars (Compilation_Status);
   --  Result of the status query, distinct from the status being queried.

   function Build_Status
     (Owner : Program; Device : Discovery.Device; Budget : Discovery.Limits := Discovery.Default_Limits)
      return Build_Statuses.Result;
   --  Query compilation status for Device. Result.Kind describes the query;
   --  a successful query may report an unsuccessful build in Result.Value.
   --  @param Owner An open program.
   --  @param Device The explicit borrowed device identity.
   --  @param Budget Bounds the metadata storage.
   --  @return The typed signed compilation status, or a query failure.

   function Build_Options
     (Owner : Program; Device : Discovery.Device; Budget : Discovery.Limits := Discovery.Default_Limits)
      return Results.Strings.Result;
   --  Query the runtime's options for Device, without the terminating NUL.
   --  The byte limit includes the native terminator.
   --  @param Owner An open program.
   --  @param Device The explicit borrowed device identity.
   --  @param Budget Bounds native bytes and retrieval attempts.
   --  @return The complete options, or a query failure.

   function Build_Log
     (Owner : Program; Device : Discovery.Device; Budget : Discovery.Limits := Discovery.Default_Limits)
      return Results.Strings.Result;
   --  Query complete diagnostic text for Device, without rewriting or truncation.
   --  The byte limit includes the native terminator; an empty log is valid.
   --  @param Owner An open program.
   --  @param Device The explicit borrowed device identity.
   --  @param Budget Bounds native bytes and retrieval attempts.
   --  @return The complete log, or a query failure.

private
   type Program is new Ada.Finalization.Limited_Controlled with record
      ID : Raw.Program := Raw.Null_Program;
      From_Source : Boolean := False;
      Failed_Link : Boolean := False;
   end record;

   overriding procedure Finalize (Owner : in out Program);
end OpenCL.Programs;