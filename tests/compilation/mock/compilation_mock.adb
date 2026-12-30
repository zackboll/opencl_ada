--  SPDX-License-Identifier: Apache-2.0
with Ada.Text_IO;
with Ada.Unchecked_Conversion;
with Interfaces.C;
with OpenCL.Buffers;
with OpenCL.Contexts;
with OpenCL.Discovery.Borrowing;
with OpenCL.Discovery.Devices;
with OpenCL.Kernels;
with OpenCL.Programs.Binaries;
with OpenCL.Programs.Compilation;
with OpenCL.Raw;
with OpenCL.Results;

procedure Compilation_Mock is
   package D renames OpenCL.Discovery;
   package C renames OpenCL.Contexts;
   package P renames OpenCL.Programs;
   package PC renames P.Compilation;
   package PB renames P.Binaries;
   package R renames OpenCL.Results;
   package CL renames OpenCL.Raw;
   subtype U is Interfaces.C.unsigned;
   type Codes is array (Positive range <>) of CL.Int;
   use type U, CL.Int, CL.Context, CL.Program, D.Count, R.Outcome_Kind, PB.Binary_Class, PB.Creation_State, P.Build_State;
   function Platform return CL.Platform_ID with Import, Convention => C, External_Name => "mock_platform";
   function View is new Ada.Unchecked_Conversion (CL.Platform_ID, D.Platform);
   function Native (Index : U) return CL.Device_ID with Import, Convention => C, External_Name => "mock_device";
   function Device (Index : U) return D.Device is (D.Borrowing.View (Native (Index)));
   procedure Lane (N : U) with Import, Convention => C, External_Name => "select_lane";
   procedure Scenario (N : CL.Int) with Import, Convention => C, External_Name => "scenario";
   procedure Refuse with Import, Convention => C, External_Name => "refuse";
   procedure Pair with Import, Convention => C, External_Name => "start_pair";
   procedure Audit (N, Compiled, Linked, Built, Acquired : U) with Import, Convention => C, External_Name => "audit";
   procedure Fail (N : U) with Import, Convention => C, External_Name => "fail_allocation";
   function Allocations return U with Import, Convention => C, External_Name => "allocation_count";
   function Issued return U with Import, Convention => C, External_Name => "issued";
   function Queries return U with Import, Convention => C, External_Name => "queries";
   function Release_Attempts return U with Import, Convention => C, External_Name => "release_attempts";
   function Attached return U with Import, Convention => C, External_Name => "attached";
   procedure Abandon (ID : CL.Program) with Import, Convention => C, External_Name => "abandon";
   procedure Subset (ID : CL.Program; Count, Second : U) with Import, Convention => C, External_Name => "subset";

   procedure Check (Condition : Boolean; Label : String) is
   begin
      if not Condition then
         Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, "REJECT: " & Label);
         raise Program_Error with Label;
      end if;
   end Check;

   procedure Exercise (N : U) is
      Context, Other, Closed : C.Context;
      A, B, H, G, Empty, Foreign, Library, Output : aliased P.Program;
      First : constant D.Device := Device (2 * N);
      Second : constant D.Device := Device (2 * N + 1);
      Child : constant D.Device := Device (8);
      Null_Device : D.Device;
      Devices : constant D.Devices.Device_List (7 .. 8) := [Second, First];
      One : aliased constant String := [5 => (if N = 2 then 'c' else 'a'), 6 => '.', 7 => 'h'];
      Two : aliased constant String := (if N = 2 then "d.h" else "b.h");
      Blank : aliased constant String := "";
      Broken : aliased constant String := "a" & ASCII.NUL & "b";
      Headers : constant PC.Header_List (9 .. 10) := [(H'Access, One'Access), (G'Access, Two'Access)];
      Inputs : constant PC.Program_List (4 .. 5) := [(Source => B'Access), (Source => A'Access)];
      Reply : R.Outcome;
      Before : U;
      Options : constant String (6 .. 9) := (if N = 2 then "-DBB" else "-DAA");

      procedure Source (Owner : in out P.Program; Parent : C.Context) is
      begin
         P.Create_From_Source (Owner, Parent, "source", Reply);
         Check (Reply.Kind = R.Success, "create source");
      end Source;
      function Compile (Budget : PC.Limits := PC.Default_Limits) return R.Outcome is
        (PC.Compile (A, Devices, Headers, Options, Budget));
      procedure Link (Mode : CL.Int; Budget : PC.Limits := PC.Default_Limits) is
      begin
         Scenario (Mode);
         PC.Link (Output, Context, Devices, Inputs, PC.Executable, Reply, Budget => Budget);
      end Link;
      procedure Rejected (Value : R.Outcome; Label : String; Expected : R.Outcome_Kind := R.Invalid_Argument) is
      begin
         Check (Value.Kind = Expected and then not Value.Status.Present and then Issued = Before, Label);
      end Rejected;
   begin
      Lane (N);
      C.Create (Context, View (Platform), [First, Second], Reply);
      Check (Reply.Kind = R.Success, "create context");
      Source (A, Context); Source (B, Context); Source (H, Context); Source (G, Context);
      Scenario (1);
      Reply := PC.Compile (B, Devices);
      Check (Reply.Kind = R.Success and then Reply.Status.Code = 0, "bare compile");
      Scenario (0);
      Reply := Compile;
      Check (Reply.Kind = R.Success and then Reply.Status.Code = 0, "compile with headers");
      if N /= 0 then
         Scenario (if N = 1 then 0 else -712);
         PC.Link (Output, Context, Devices, Inputs, PC.Executable, Reply, (if N = 1 then "-LAA" else "-LBB"));
         Check ((if N = 1 then Reply.Kind = R.Success and then Reply.Status.Code = 0 and then P.Is_Open (Output)
                 else Reply.Kind = R.Runtime_Failure and then Reply.Status.Code = -712 and then not P.Is_Open (Output)),
                "independent results");
         return;
      end if;
      Lane (3);
      C.Create (Other, View (Platform), [First, Second], Reply);
      Source (Foreign, Other);
      Lane (0);
      Before := Issued;
      Rejected (PC.Compile (Empty, Devices), "closed target");
      Rejected (PC.Compile (A, []), "empty devices");
      Rejected (PC.Compile (A, [Null_Device]), "null device");
      Rejected (PC.Compile (A, [First, First]), "duplicate devices");
      Rejected (PC.Compile (A, [Child]), "exact compile membership");
      Rejected (P.Build (A, [Child]), "exact build membership");
      Rejected (PC.Compile (A, Devices, Options => Broken), "NUL options");
      Rejected (PC.Compile (A, Devices, [(null, One'Access)]), "null header");
      Rejected (PC.Compile (A, Devices, [(Empty'Access, One'Access)]), "closed header");
      Rejected (PC.Compile (A, Devices, [(Foreign'Access, One'Access)]), "header context");
      Rejected (PC.Compile (A, Devices, [(H'Access, null)]), "null name");
      Rejected (PC.Compile (A, Devices, [(H'Access, Blank'Access)]), "empty name");
      Rejected (PC.Compile (A, Devices, [(H'Access, Broken'Access)]), "NUL name");
      Rejected (PC.Compile (A, Devices, [(H'Access, One'Access), (G'Access, One'Access)]), "duplicate names");
      Rejected (Compile ((Max_Headers => 1, others => <>)), "header limit", R.Resource_Limit);
      Rejected (Compile ((Max_Name_Bytes => 2, others => <>)), "name limit", R.Resource_Limit);
      Rejected (Compile ((Build => (Max_Option_Bytes => 3, others => <>), others => <>)), "options limit", R.Resource_Limit);
      Rejected (Compile ((Build => (Max_Devices => 1, others => <>), others => <>)), "device limit", R.Resource_Limit);
      Rejected (Compile ((Build => (Max_Device_Bytes => 15, others => <>), others => <>)), "device bytes", R.Resource_Limit);
      --  Two devices, two programs and two name pointers (LP64), five option bytes and eight name bytes.
      Rejected (Compile ((Max_Total_Bytes => 60, others => <>)), "aggregate limit", R.Resource_Limit);
      PC.Link (Output, Closed, Devices, Inputs, PC.Executable, Reply); Rejected (Reply, "closed context");
      PC.Link (Output, Context, Devices, [], PC.Executable, Reply); Rejected (Reply, "empty inputs");
      PC.Link (Output, Context, Devices, [(Source => null)], PC.Executable, Reply); Rejected (Reply, "null input");
      PC.Link (Output, Context, Devices, [(Source => Empty'Access)], PC.Executable, Reply); Rejected (Reply, "closed input");
      PC.Link (Output, Other, Devices, Inputs, PC.Executable, Reply); Rejected (Reply, "link context");
      PC.Link (Output, Context, [Child], Inputs, PC.Executable, Reply); Rejected (Reply, "exact link membership");
      PC.Link (Output, Context, Devices, Inputs, PC.Executable, Reply, Broken); Rejected (Reply, "link NUL");
      PC.Link (Output, Context, Devices, Inputs, PC.Executable, Reply, "-create-library"); Rejected (Reply, "reserved flag");
      Link (0, (Max_Inputs => 1, others => <>)); Rejected (Reply, "input limit", R.Resource_Limit);
      Link (0, (Max_Total_Bytes => 31, others => <>)); Rejected (Reply, "link bytes", R.Resource_Limit);
      Link (7);
      Check (Reply.Kind = R.Runtime_Failure and then Reply.Status.Code = -729 and then Issued = Before,
             "metadata failure");
      Scenario (0);
      --  Count allocations on a successful compile and a native link error,
      --  then fail every allocation in turn before the native operation.
      for Is_Link in Boolean loop
         Fail (0);
         if Is_Link then
            Link (-17);
         else
            Reply := Compile;
         end if;
         declare
            Count : constant U := Allocations;
         begin
            Check (Count >= 2 and then Issued = Before + 1, "allocation probe");
            Before := Issued;
            for Index in 1 .. Count loop
               Fail (Index);
               if Is_Link then
                  Link (-17);
               else
                  Reply := Compile;
               end if;
               Fail (0);
               Rejected (Reply, "allocation failure" & Index'Image, R.Resource_Limit);
               Check (not P.Is_Open (Output), "acquisition after storage failure");
            end loop;
         end;
      end loop;
      for Code of Codes'[-15, -66, -811] loop
         Scenario (Code);
         Reply := Compile;
         Check (Reply.Kind = R.Runtime_Failure and then Reply.Status.Code = Code, "compiler failure status");
         Check (P.Is_Open (A) and then P.Build_Log (A, First).Value = "bad source", "retained log");
      end loop;
      Scenario (0);
      Reply := Compile ((Max_Total_Bytes => 61, others => <>));
      Check (Reply.Kind = R.Success, "exact budget");
      Before := Issued;
      Subset (P.Borrow (B), 2, 1);
      Link (0); Rejected (Reply, "partial coverage");
      Subset (P.Borrow (B), 1, 0);
      for Code of Codes'[-17, -67, -813] loop
         Link (Code);
         Check (Reply.Kind = R.Runtime_Failure and then Reply.Status.Code = Code and then not P.Is_Open (Output),
                "linker failure status");
      end loop;
      for Mode of Codes'[-911, 4, 5, 6] loop
         Link (Mode);
         Check (not P.Is_Open (Output), "contradictory adoption");
         Check (Reply.Kind = R.Inconsistent_Response and then
                  (if Mode = 4 then not Reply.Status.Present else Reply.Status.Code = CL.Int'Min (Mode, 0)),
                "contradictory status");
      end loop;
      Scenario (2);
      PC.Link (Library, Context, Devices, Inputs, PC.Library, Reply, "-enable-link-options");
      Check (Reply.Kind = R.Success and then PB.Binary_Type (Library, First).Value.Class = PB.Library, "library");
      Scenario (3);
      PC.Link (Output, Context, Devices, [(Source => B'Access), (Source => A'Access), (Source => Library'Access)],
               PC.Executable, Reply, Budget => (Max_Total_Bytes => D.Native_Size'Last, others => <>));
      Check (Reply.Kind = R.Success and then Reply.Status.Code = 0, "mixed link");
      Before := Issued;
      Link (0); Rejected (Reply, "open destination");
      PC.Link (Empty, Context, Devices, [(Source => Output'Access)], PC.Executable, Reply);
      Rejected (Reply, "executable input");
      Rejected (PC.Compile (Output, Devices), "non-source target");
      Rejected (PC.Compile (A, Devices, [(Library'Access, One'Access)]), "non-source header");
      P.Close (A, Reply); P.Close (B, Reply); P.Close (Library, Reply);
      C.Close (Context, Reply);
      Check (PB.Binary_Type (Output, First).Value.Class = PB.Executable, "independent executable");
      Refuse;
      P.Close (Output, Reply);
      Check (Reply.Kind = R.Runtime_Failure and then Reply.Status.Code = -815 and then P.Is_Open (Output), "retryable");
      P.Close (Output, Reply);
      Check (Reply.Kind = R.Success and then not P.Is_Open (Output), "release retry");
      P.Close (Output, Reply);
   end Exercise;

   --  A context with two compiled inputs, alone in its lane.
   procedure Prepare (N : U; Context : in out C.Context; A, B : in out P.Program) is
      Reply : R.Outcome;
   begin
      Lane (N);
      C.Create (Context, View (Platform), [Device (2 * N), Device (2 * N + 1)], Reply);
      Check (Reply.Kind = R.Success, "create context");
      Scenario (12);
      P.Create_From_Source (A, Context, "source", Reply);
      Check (PC.Compile (A, [Device (2 * N + 1), Device (2 * N)]).Kind = R.Success, "compile first input");
      P.Create_From_Source (B, Context, "source", Reply);
      Check (PC.Compile (B, [Device (2 * N + 1), Device (2 * N)]).Kind = R.Success, "compile second input");
   end Prepare;

   procedure Failed_Links (N : U) is
      Context : C.Context;
      A, B : aliased P.Program;
      Output : aliased P.Program;
      First : constant D.Device := Device (2 * N);
      Devices : constant D.Devices.Device_List := [Device (2 * N + 1), First];
      Inputs : constant PC.Program_List := [(Source => B'Access), (Source => A'Access)];
      Name : aliased constant String := "a.h";
      Linked, Cleanup, Reply : R.Outcome;
      Kernel : OpenCL.Kernels.Kernel;
      Parent : CL.Context;
      Before : U;
      Abandoned : CL.Program;

      procedure Link (Owner : in out P.Program; Mode : CL.Int) is
      begin
         Scenario (Mode);
         PC.Link (Owner, Context, Devices, Inputs, PC.Executable, Linked);
      end Link;
      procedure Check_Inputs is
      begin
         Check (P.Is_Open (A) and then P.Is_Open (B) and then P.Reference_Count (A).Value = 1
                and then P.Reference_Count (B).Value = 1, "input references unchanged");
      end Check_Inputs;
      procedure Check_Failed (Owner : P.Program) is
         Status : constant P.Build_Statuses.Result := P.Build_Status (Owner, First);
         Log : constant R.Strings.Result := P.Build_Log (Owner, First, (Max_Information_Bytes => 64, others => <>));
      begin
         Check (Linked.Kind = R.Runtime_Failure and then Linked.Status.Present
                and then Linked.Status.Code = CL.Link_Program_Failure, "failed link classification");
         Check (P.Is_Open (Owner), "failed link reference owned");
         Check (P.Is_Failed_Link (Owner), "failed link identified");
         Check (Status.Kind = R.Success and then Status.Value.State = P.Error, "failed link build status");
         Check (Log.Kind = R.Success and then Log.Value = "undefined: transform", "failed link log");
         Check (P.Build_Log (Owner, First, (Max_Information_Bytes => 4, others => <>)).Kind = R.Resource_Limit,
                "failed link log bound");
         Check (P.Reference_Count (Owner).Value = 1, "failed link reference count");
         Check (P.Associated_Context (Owner).Value = Parent, "failed link context");
      end Check_Failed;
      procedure Rejected (Value : R.Outcome; Label : String) is
      begin
         Check (Value.Kind = R.Invalid_Argument and then not Value.Status.Present and then Issued = Before, Label);
      end Rejected;
      --  The fixture itself rejects a native build of a failed link.
      procedure Reject_Build (Owner : P.Program; Options : String := "") is
         ID : constant CL.Program := P.Borrow (Owner);
         Calls : constant U := Issued;
         Asked : constant U := Queries;
         Released : constant U := Release_Attempts;
         Held : constant U := Attached;
         Value : constant R.Outcome := P.Build (Owner, Devices, Options);
      begin
         Check (Value.Kind = R.Invalid_Argument, "failed link build rejection");
         Check (not Value.Status.Present, "failed link build has no native status");
         Check (Issued = Calls, "failed link build dispatch");
         Check (Queries = Asked, "failed link build metadata query");
         Check (Release_Attempts = Released and then Attached = Held, "failed link build references");
         Check (P.Borrow (Owner) = ID, "failed link build identity");
         Check_Failed (Owner);
      end Reject_Build;
   begin
      Prepare (N, Context, A, B);
      Parent := C.Borrow (Context);
      Link (Output, CL.Link_Program_Failure);
      Check (Linked.Kind = R.Runtime_Failure and then Linked.Status.Code = CL.Link_Program_Failure,
             "null failed link status");
      Check (not P.Is_Open (Output) and then not P.Is_Failed_Link (Output) and then Attached = 2,
             "null failed link owns nothing");
      Link (Output, 9);
      Check (Linked.Kind = R.Inconsistent_Response and then not Linked.Status.Present and then not P.Is_Open (Output),
             "unwritten status with null program");
      for Mode of Codes'[6, 10] loop
         Link (Output, Mode);
         Check (Linked.Kind = R.Inconsistent_Response and then Linked.Status.Present
                and then Linked.Status.Code = (if Mode = 6 then CL.Success else CL.Link_Program_Failure)
                and then not P.Is_Open (Output) and then not P.Is_Failed_Link (Output), "returned input alias");
         Check_Inputs;
      end loop;
      Check (Attached = 2, "no reference from contradictory replies");

      Link (Output, 8);
      Check_Failed (Output);
      Check (Attached = 3, "failed link attachment");
      Reject_Build (Output);
      Reject_Build (Output, "-DCC");
      Check_Inputs;
      Before := Issued;
      PC.Link (Output, Context, Devices, Inputs, PC.Executable, Reply); Rejected (Reply, "open failed destination");
      declare
         Target : P.Program;
      begin
         PC.Link (Target, Context, Devices, [(Source => Output'Access)], PC.Executable, Reply);
         Rejected (Reply, "failed link input");
      end;
      Rejected (PC.Compile (Output, Devices), "failed link target");
      Rejected (PC.Compile (A, Devices, [(Output'Access, Name'Access)]), "failed link header");
      OpenCL.Kernels.Create (Kernel, Output, "main", Reply);
      Rejected (Reply, "failed link kernel");
      Check (not OpenCL.Kernels.Is_Open (Kernel), "failed link kernel published");
      Refuse;
      P.Close (Output, Cleanup);
      Check (Cleanup.Kind = R.Runtime_Failure and then Cleanup.Status.Code = -815, "refused cleanup status");
      Check_Failed (Output);
      Check (Attached = 3, "refused cleanup keeps attachment");
      Reject_Build (Output);
      P.Close (Output, Cleanup);
      Check (Cleanup.Kind = R.Success and then not P.Is_Open (Output) and then Attached = 2, "cleanup retry");
      Check (not P.Is_Failed_Link (Output), "failed link state cleared");
      Check (Linked.Status.Code = CL.Link_Program_Failure, "original link status");
      Check_Inputs;

      Link (Output, 0);
      Check (Linked.Kind = R.Success and then P.Is_Open (Output) and then not P.Is_Failed_Link (Output)
             and then PB.Binary_Type (Output, First).Value.Class = PB.Executable, "destination reuse");
      Scenario (14);
      Reply := P.Build (Output, Devices);
      Check (Reply.Kind = R.Success and then Reply.Status.Present and then Reply.Status.Code = CL.Success,
             "build after destination reuse");
      P.Close (Output, Cleanup);
      declare
         Local : P.Program;
      begin
         Link (Local, 8);
         Check_Failed (Local);
      end;
      Check (Attached = 2, "failed link reference reclaimed");
      Check_Inputs;
      declare
         Local : P.Program;
      begin
         Link (Local, 8);
         C.Close (Context, Cleanup);
         Check (Cleanup.Kind = R.Success, "close context");
         Check_Failed (Local);
         Check (Attached = 3, "attachment after context closure");
         Reject_Build (Local);
         Abandoned := P.Borrow (Local);
         Refuse;
      end;
      Abandon (Abandoned);
      Check (Attached = 3, "abandoned reference accounted");
   end Failed_Links;

   procedure Provenance (N : U) is
      Context : C.Context;
      A, B : aliased P.Program;
      Owner : P.Program;
      Devices : constant D.Devices.Device_List := [Device (2 * N + 1), Device (2 * N)];
      Reply : R.Outcome;
      Import : PB.Creation_Result;
      Before : U;

      procedure Accepted (Label : String) is
      begin
         Scenario (12);
         Check (PC.Compile (Owner, Devices).Kind = R.Success, Label);
      end Accepted;
      procedure Rejected (Label : String) is
      begin
         --  The fixture would accept this call, so only the binding rejects it.
         Scenario (12);
         Before := Issued;
         Reply := PC.Compile (Owner, Devices);
         Check (Reply.Kind = R.Invalid_Argument and then not Reply.Status.Present and then Issued = Before, Label);
      end Rejected;
      --  Ordinary owners still reach the native build, whatever their origin.
      procedure Builds (Label : String) is
         ID : constant CL.Program := P.Borrow (Owner);
         Asked : constant U := Queries;
      begin
         Before := Issued;
         for Mode of Codes'[14, 15, CL.Build_Program_Failure] loop
            Scenario (Mode);
            Reply := P.Build (Owner, Devices, (if Mode = 14 then "" else "-DCC"));
            Check (Reply.Kind = (if Mode > 0 then R.Success else R.Runtime_Failure) and then Reply.Status.Present
                   and then Reply.Status.Code = CL.Int'Min (Mode, 0), Label & " status");
         end loop;
         Check (Issued = Before + 3 and then Queries > Asked, Label & " native calls");
         Check (P.Borrow (Owner) = ID and then not P.Is_Failed_Link (Owner)
                and then P.Reference_Count (Owner).Value = 1, Label & " owner");
      end Builds;
      procedure Refused_Close is
      begin
         Refuse;
         P.Close (Owner, Reply);
         Check (Reply.Kind = R.Runtime_Failure and then P.Is_Open (Owner), "refused close keeps owner");
      end Refused_Close;
      procedure Close is
      begin
         P.Close (Owner, Reply);
         Check (Reply.Kind = R.Success and then not P.Is_Open (Owner), "close reused owner");
      end Close;
      procedure Source is
      begin
         P.Create_From_Source (Owner, Context, "source", Reply);
         Check (Reply.Kind = R.Success, "create reused owner");
      end Source;
   begin
      Prepare (N, Context, A, B);
      Source;
      Accepted ("source target");
      Builds ("source build");
      Refused_Close;
      Accepted ("refused close keeps provenance");
      Close;
      Rejected ("closed source target");
      Scenario (0);
      PC.Link (Owner, Context, Devices, [(Source => B'Access), (Source => A'Access)], PC.Executable, Reply);
      Check (Reply.Kind = R.Success, "link into reused owner");
      Rejected ("linked program as source target");
      Builds ("linked build");
      Refused_Close;
      Rejected ("linked program after refused close");
      Close;
      Scenario (13);
      PB.Create_From_Binary (Owner, Context, Device (2 * N), OpenCL.Buffers.Byte_Array'[1, 2, 3], Import);
      Check (Import.State = PB.Created, "import into reused owner");
      Rejected ("imported program as source target");
      Builds ("imported build");
      Close;
      Source;
      Accepted ("recreated source target");
      Close;
   end Provenance;

   Completed : array (1 .. 2) of Boolean := [others => False] with Independent_Components;
begin
   Check (not D.Devices.Compiler_Available (Device (0)).Value and then D.Devices.Linker_Available (Device (0)).Value,
          "independent linker availability");
   Exercise (0);
   Audit (0, 7, 10, 0, 6);
   Audit (3, 0, 0, 0, 1);
   Failed_Links (5);
   Audit (5, 2, 8, 1, 6);
   Provenance (6);
   Audit (6, 5, 1, 9, 6);
   Pair;
   declare
      task type Caller (N : Positive);
      task body Caller is
      begin
         Exercise (U (N));
         Completed (N) := True;
      end Caller;
      One : Caller (1);
      Two : Caller (2);
   begin
      null;
   end;
   Check (Completed = [True, True], "concurrent callers completed");
   Audit (1, 2, 1, 0, 5);
   Audit (2, 2, 1, 0, 4);
   Ada.Text_IO.Put_Line ("PASS: separate compilation forwarding, concurrency and ownership");
end Compilation_Mock;
