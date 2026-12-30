--  SPDX-License-Identifier: Apache-2.0

package OpenCL.Programs.Compilation is
   --  Synchronous OpenCL 1.2 separate compilation and linking. Keep each
   --  borrowed owner and string alive and unchanged through the call. Exclude
   --  concurrent use, closure or finalization of the same owners. No Ada
   --  reference escapes. Resolve user-event dependencies before any release.

   type Header (Source : access constant Program := null;
                Name : access constant String := null) is limited null record;
   --  A borrowed in-memory header and its exact include spelling.
   --  @field Source Open program created from source in the target context.
   --  @field Name Nonempty, NUL-free logical name, not a filesystem lookup.

   type Header_List is array (Positive range <>) of Header;
   --  Ordered pairs. Duplicate names are rejected rather than shadowed.

   type Input (Source : access constant Program := null) is limited null record;
   --  A borrowed linker input.
   --  @field Source An open program kept alive through the call.

   type Program_List is array (Positive range <>) of Input;
   --  Borrowed input owners in linker order. Null references are rejected.

   type Output_Kind is (Executable, Library);
   --  Output selection, independent of other link options.
   --  @enum Executable Link a program suitable for kernel creation.
   --  @enum Library Request -create-library for a later link.

   type Limits is record
      Build             : Build_Limits := Default_Build_Limits;
      Max_Headers       : Natural := 256;
      Max_Inputs        : Natural := 1_024;
      Max_Name_Bytes    : Discovery.Native_Size := 4_096;
      Max_Total_Bytes   : Discovery.Native_Size := 1_048_576;
   end record;
   --  Per-call limits. Metadata has a separate Build.Information budget.
   --  @field Build Device, effective option and metadata bounds.
   --  @field Max_Headers Maximum number of embedded headers.
   --  @field Max_Inputs Maximum number of link inputs.
   --  @field Max_Name_Bytes Maximum logical bytes in each name.
   --  @field Max_Total_Bytes Combined native arrays and strings including NULs.

   Default_Limits : constant Limits := (others => <>);
   --  Default synchronous operation budgets.

   function Compile
     (Owner : Program; Devices : Discovery.Devices.Device_List;
      Headers : Header_List := []; Options : String := "";
      Budget : Limits := Default_Limits) return Results.Outcome;
   --  Compile without building or linking. Failure leaves Owner available
   --  for Build_Status and bounded Build_Log queries.
   --  @param Owner An open source program.
   --  @param Devices Distinct, non-null exact members of Owner's device list.
   --  @param Headers Ordered source headers; empty passes two null arrays.
   --  @param Options Exact NUL-free compiler options; empty passes null.
   --  @param Budget Input and metadata bounds.
   --  @return Local rejection, query failure or exact native compile outcome.

   procedure Link
     (Owner : in out Program; On_Context : Contexts.Context;
      Devices : Discovery.Devices.Device_List; Inputs : Program_List;
      Output : Output_Kind; Result : out Results.Outcome;
      Options : String := ""; Budget : Limits := Default_Limits);
   --  Acquire one independent program. Test Result, not Is_Open (Owner), for
   --  success. A runtime that began a link may return a program together with
   --  CL_LINK_PROGRAM_FAILURE. Result is then that failure and Owner holds the
   --  returned reference for diagnosis only: Is_Failed_Link (Owner) is True.
   --  Read Build_Status and Build_Log, then Close Owner before reusing it.
   --  Other runtimes return no program, and then no link log is available.
   --  Contradictory replies are Inconsistent_Response: no status, success
   --  without a program, a program with any other error, or an input returned
   --  as the result. Such a handle establishes no ownership, so it is neither
   --  adopted nor released. For each selected device all inputs must
   --  supply an object or library, or none (no output for that device).
   --  @param Owner Empty destination. Open afterwards on success or for a
   --         failed link that returned a program; otherwise unchanged.
   --  @param On_Context Open context shared by all inputs.
   --  @param Devices Nonempty selection of distinct exact context members.
   --  @param Inputs Nonempty ordered list of objects and/or libraries; a
   --         failed link is rejected.
   --  @param Output Library prefixes -create-library; Executable does not.
   --  @param Result Local rejection, query failure or native link outcome.
   --  @param Options Additional NUL-free options; -create-library is reserved.
   --  @param Budget Input and metadata bounds.
end OpenCL.Programs.Compilation;
