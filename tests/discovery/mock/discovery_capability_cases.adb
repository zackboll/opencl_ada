--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with Interfaces.C;
with OpenCL.Discovery.Platforms;
with OpenCL.Discovery.Devices;
with OpenCL.Raw;
with OpenCL.Results;
with OpenCL.Versions;

procedure Discovery_Capability_Cases
  (Platform : OpenCL.Discovery.Platform; Device : OpenCL.Discovery.Device; R1_Only : Boolean := False)
is
   package H renames OpenCL.Discovery;
   package P renames H.Platforms;
   package D renames H.Devices;
   package V renames OpenCL.Versions;
   package R renames OpenCL.Results;
   package CL renames OpenCL.Raw;
   package C renames Interfaces.C;
   use type R.Outcome_Kind, R.Runtime_Status, CL.Size_T, CL.ULong;
   use type V.Version_Source, V.Inventory_Source, V.Version_Triple, V.Match_Kind;

   Platform_Info : constant C.int := 2;
   Device_Info : constant C.int := 3;
   UInt_Bytes : constant := 4;
   Record_Bytes : constant := 68;
   PV : constant CL.ULong := 16#0901#;
   PE : constant CL.ULong := 16#0904#;
   PN : constant CL.ULong := 16#0906#;
   PEV : constant CL.ULong := 16#0907#;
   DV : constant CL.ULong := 16#102F#;
   DE : constant CL.ULong := 16#1030#;
   DN : constant CL.ULong := 16#105E#;
   DC : constant CL.ULong := 16#103D#;
   DCN : constant CL.ULong := 16#105F#;
   DCV : constant CL.ULong := 16#1066#;
   DCF : constant CL.ULong := 16#106F#;
   Compiler : constant CL.ULong := 16#1028#;
   Omit_Last : constant C.int := 1;
   Unterminated : constant C.int := 4;
   Omit_Count : constant C.int := 5;
   Cases : Natural := 0;

   procedure Push (Op : C.int; Selector : CL.ULong; Capacity : H.Native_Size;
                   Code : CL.Int; Reported, Value : CL.ULong; Flag, Identity : C.int;
                   Round : C.unsigned)
     with Import, Convention => C, External_Name => "discovery_mock_push";
   procedure Finish with Import, Convention => C, External_Name => "discovery_mock_finish";
   procedure Allow_Mutation_Tail
     with Import, Convention => C, External_Name => "discovery_mock_allow_mutation_tail";
   procedure Begin_Overlap with Import, Convention => C, External_Name => "discovery_mock_begin_overlap";
   procedure End_Overlap with Import, Convention => C, External_Name => "discovery_mock_end_overlap";

   procedure Step (Op : C.int; Selector : CL.ULong; Capacity : H.Native_Size := 0;
                   Reported, Data : CL.ULong := 0; Code : CL.Int := CL.Success;
                   Flag : C.int := 0; Round : C.unsigned := 0; Identity : C.int := 0) is
   begin
      Push (Op, Selector, Capacity, Code, Reported, Data, Flag, Identity, Round);
   end Step;

   procedure Check (Condition : Boolean; Label : String) is
   begin
      if not Condition then
         raise Program_Error with Label;
      end if;
      Finish;
   end Check;

   procedure Pass (Condition : Boolean; Label : String) is
   begin
      Check (Condition, Label);
      Cases := Cases + 1;
      Ada.Text_IO.Put_Line ("PASS: " & Label);
   end Pass;

   procedure Str (Op : C.int; Selector : CL.ULong; Data : Natural; Text : String) is
      Bytes : constant H.Native_Size := H.Native_Size (Text'Length + 1);
   begin
      Step (Op, Selector, Reported => CL.ULong (Bytes));
      Step (Op, Selector, Bytes, CL.ULong (Bytes), CL.ULong (Data));
   end Str;

   procedure Device_Modern (Identity : C.int := 0) is
      Text : constant String := "OpenCL 3.0 vendor";
      Bytes : constant := Text'Length + 1;
   begin
      Step (Device_Info, DV, Reported => Bytes, Identity => Identity);
      Step (Device_Info, DV, Bytes, Bytes, 14, Identity => Identity);
   end Device_Modern;

   procedure Number (Op : C.int; Sel, Major, Minor, Patch : CL.ULong; Reported : CL.ULong := UInt_Bytes) is
   begin
      Step (Op, Sel, UInt_Bytes, Reported, Major * 2 ** 22 + Minor * 2 ** 12 + Patch);
   end Number;

   procedure Entries (Op : C.int; Sel : CL.ULong; Count : Positive; Data : CL.ULong;
                      Flag : C.int := 0; Round : C.unsigned := 0; Identity : C.int := 0) is
      Bytes : constant H.Native_Size := H.Native_Size (Count * Record_Bytes);
   begin
      Step (Op, Sel, Reported => CL.ULong (Bytes), Identity => Identity);
      Step (Op, Sel, Bytes, CL.ULong (Bytes), Data, Flag => Flag, Round => Round, Identity => Identity);
   end Entries;

   function Status_Is (Status : R.Runtime_Status; Code : CL.Int) return Boolean is
     (Status = (Present => True, Code => Code));

   procedure Legacy_Cases is
   begin
      Str (Platform_Info, PV, 12, "OpenCL 1.0 vendor 9.9");
      Str (Platform_Info, PE, 21, "cl_khr_extended_versioning_fake");
      declare
         Value : constant V.Reports.Result := P.Runtime_Version (Platform);
      begin
         Pass (Value.Kind = R.Success and then Value.Value.Source = V.Legacy_Text and then
                 Value.Value.Major = 1 and then Value.Value.Minor = 0,
               "legacy platform ignores suffix and extension substring");
      end;
      Str (Device_Info, DV, 12, "OpenCL 1.0 vendor 9.9");
      Str (Device_Info, DE, 1, "");
      declare
         Value : constant V.Reports.Result := D.OpenCL_C_Version (Device);
      begin
         Pass (Value.Kind = R.Success and then Value.Value.Source = V.Unavailable,
               "OpenCL 1.0 without KHR never queries the absent language selector");
      end;
      Str (Device_Info, DV, 13, "OpenCL 1.2 vendor");
      Str (Device_Info, DC, 16, "OpenCL C 1.2 vendor");
      Str (Device_Info, DE, 1, "");
      declare
         Value : constant V.Reports.Result := D.OpenCL_C_Version (Device);
      begin
         Pass (Value.Kind = R.Success and then Value.Value.Source = V.Legacy_Text and then Value.Value.Minor = 2,
               "legacy language version has no patch");
      end;
   end Legacy_Cases;

   procedure Runtime_Cases is
   begin
      Str (Platform_Info, PV, 15, "OpenCL 2.1 vendor");
      Str (Platform_Info, PE, 22, "cl_khr_extended_versioning cl_demo");
      Number (Platform_Info, PN, 2, 1, 0);
      declare
         Value : constant V.Reports.Result := P.Runtime_Version (Platform);
      begin
         Pass (Value.Kind = R.Success and then Value.Value.Source = V.KHR_Query and then
                 Value.Value.Version = (2, 1, 0), "KHR platform preserves reported zero patch");
      end;
      Str (Device_Info, DV, 12, "OpenCL 1.0 vendor 9.9");
      Str (Device_Info, DE, 22, "cl_khr_extended_versioning cl_demo");
      Number (Device_Info, DCN, 1, 0, 23);
      declare
         Value : constant V.Reports.Result := D.OpenCL_C_Version (Device);
      begin
         Pass (Value.Kind = R.Success and then Value.Value.Source = V.KHR_Query and then
                 Value.Value.Version = (1, 0, 23), "KHR numeric OpenCL C is independently available on 1.0");
      end;
      Device_Modern;
      Number (Device_Info, DN, 3, 0, 4095);
      declare
         Value : constant V.Reports.Result := D.Runtime_Version (Device);
      begin
         Pass (Value.Kind = R.Success and then Value.Value.Source = V.Core_Query and then
                 Value.Value.Version = (3, 0, 4095), "core runtime reports numeric patch");
      end;
      Device_Modern;
      Number (Device_Info, DN, 3, 1, 0);
      Pass (D.Runtime_Version (Device).Kind = R.Inconsistent_Response, "numeric/text runtime contradiction");
      Device_Modern;
      Number (Device_Info, DN, 3, 0, 0, Reported => 3);
      Pass (D.Runtime_Version (Device).Kind = R.Inconsistent_Response, "wrong numeric runtime size");
      declare
         Errors : constant array (Positive range <>) of CL.Int := [CL.Invalid_Value, CL.Out_Of_Resources];
      begin
         for Code of Errors loop
            Device_Modern;
            Step (Device_Info, DN, UInt_Bytes, Code => Code);
            declare
               Value : constant V.Reports.Result := D.Runtime_Version (Device);
            begin
               Pass (Value.Kind = R.Runtime_Failure and then Status_Is (Value.Status, Code),
                     "advertised runtime selector error is not a fallback");
            end;
         end loop;
      end;
      Str (Platform_Info, PV, 18, "OpenCL 3.0.42 vendor");
      Pass (P.Runtime_Version (Platform).Kind = R.Inconsistent_Response, "text version rejects an apparent patch");
      Str (Platform_Info, PV, 19, "OpenCL 1024.0 vendor");
      Pass (P.Runtime_Version (Platform).Kind = R.Inconsistent_Response, "text version overflow rejected");
   end Runtime_Cases;

   procedure Extension_Cases is
   begin
      Str (Platform_Info, PV, 13, "OpenCL 1.2 vendor");
      Str (Platform_Info, PE, 20, "cl_demo  cl_demo_plus ");
      declare
         List : constant V.Inventory := P.Extension_Inventory (Platform);
      begin
         Pass (List.Kind = R.Success and then List.Source = V.Legacy_List and then List.Length = 2 and then
                 List.Value (1).Version.Source = V.Unavailable and then
                 V.Find (List, "cl_demo") = V.Found and then V.Find (List, "CL_DEMO") = V.Not_Found and then
                 V.Find (List, "cl_dem") = V.Not_Found, "legacy extension list exact case and token matching");
      end;
      Str (Platform_Info, PV, 14, "OpenCL 3.0 vendor");
      Str (Platform_Info, PE, 20, "cl_demo  cl_demo_plus ");
      Entries (Platform_Info, PEV, 2, 1);
      declare
         List : constant V.Inventory := P.Extension_Inventory (Platform);
      begin
         Pass (List.Kind = R.Success and then List.Source = V.Core_List and then List.Length = 2 and then
                 V.Image (List.Value (1).Name) = "cl_demo_plus" and then
                 List.Value (1).Version.Version = (2, 1, 9) and then List.Value (2).Version.Version = (0, 0, 0),
               "core extension set ignores order and preserves zero version");
      end;
      Str (Platform_Info, PV, 15, "OpenCL 2.1 vendor");
      Str (Platform_Info, PE, 22, "cl_khr_extended_versioning cl_demo");
      Entries (Platform_Info, PEV, 2, 2);
      declare
         List : constant V.Inventory := P.Extension_Inventory (Platform);
      begin
         Pass (List.Kind = R.Success and then List.Source = V.KHR_List and then List.Length = 2 and then
                 List.Value (1).Version.Source = V.KHR_Query, "KHR versioned platform extensions");
      end;
      Device_Modern;
      Str (Device_Info, DE, 25, "cl_demo");
      Entries (Device_Info, 16#1060#, 2, 0);
      Pass (D.Extension_Inventory (Device).Kind = R.Inconsistent_Response, "extension inventory set contradiction");
      Device_Modern;
      Str (Device_Info, DE, 23, "cl_demo cl_demo");
      Pass (D.Extension_Inventory (Device).Kind = R.Inconsistent_Response, "duplicate legacy extensions");
   end Extension_Cases;

   procedure Language_Cases is
   begin
      Device_Modern;
      Str (Device_Info, DC, 16, "OpenCL C 1.2 vendor");
      Entries (Device_Info, DCV, 2, 3);
      declare
         Value : constant V.Reports.Result := D.OpenCL_C_Version (Device);
      begin
         Pass (Value.Kind = R.Success and then Value.Value.Source = V.Core_Query and then
                 Value.Value.Version = (1, 2, 7), "OpenCL C selects text revision, not the maximum");
      end;
      Device_Modern;
      Str (Device_Info, DC, 16, "OpenCL C 1.2 vendor");
      Entries (Device_Info, DCV, 2, 3);
      declare
         List : constant V.Inventory := D.OpenCL_C_Versions (Device);
      begin
         Pass (List.Kind = R.Success and then List.Source = V.Core_List and then List.Length = 2 and then
                 List.Value (1).Version.Version = (3, 0, 4) and then List.Value (2).Version.Version = (1, 2, 7),
               "all OpenCL C revisions are retained");
      end;
      Device_Modern;
      Str (Device_Info, DC, 17, "OpenCL C 2.0 vendor");
      Entries (Device_Info, DCV, 2, 3);
      Pass (D.OpenCL_C_Versions (Device).Kind = R.Inconsistent_Response, "legacy OpenCL C revision missing from list");
      Device_Modern;
      Str (Device_Info, DC, 16, "OpenCL C 1.2 vendor");
      Entries (Device_Info, DCV, 2, 6);
      Pass (D.OpenCL_C_Versions (Device).Kind = R.Inconsistent_Response, "duplicate OpenCL C revision");
      Device_Modern;
      Str (Device_Info, DC, 16, "OpenCL C 1.2 vendor");
      Entries (Device_Info, DCV, 1, 7);
      Pass (D.OpenCL_C_Versions (Device).Kind = R.Inconsistent_Response, "wrong OpenCL C record name");
      Device_Modern;
      Str (Device_Info, DC, 1, "");
      Step (Device_Info, DCV);
      declare
         List : constant V.Inventory := D.OpenCL_C_Versions (Device);
      begin
         Pass (List.Kind = R.Success and then List.Source = V.Core_List and then List.Length = 0 and then
                 V.Find (List, "OpenCL C") = V.Not_Found, "compilerless core has an available empty language list");
      end;
      Number (Device_Info, Compiler, 0, 0, 1);
      declare
         Flag : constant D.Availability.Result := D.Compiler_Available (Device);
      begin
         Check (Flag.Kind = R.Success and then Flag.Value, "native compiler flag true");
      end;
      Device_Modern;
      Str (Device_Info, DC, 1, "");
      Step (Device_Info, DCV);
      declare
         Value : constant V.Reports.Result := D.OpenCL_C_Version (Device);
      begin
         Pass (Value.Kind = R.Success and then Value.Value.Source = V.Unavailable,
               "compiler flag does not imply an OpenCL C source version");
      end;
      Number (Device_Info, Compiler, 0, 0, 2);
      Pass (D.Compiler_Available (Device).Kind = R.Inconsistent_Response, "invalid compiler flag");
   end Language_Cases;

   procedure Feature_Cases is
   begin
      Str (Device_Info, DV, 13, "OpenCL 1.2 vendor");
      declare
         List : constant V.Inventory := D.OpenCL_C_Features (Device);
      begin
         Pass (List.Kind = R.Success and then List.Length = 0 and then
                 V.Find (List, "__opencl_c_images") = V.Inventory_Unavailable, "legacy feature list is unavailable");
      end;
      Device_Modern;
      Step (Device_Info, DCF);
      declare
         List : constant V.Inventory := D.OpenCL_C_Features (Device);
      begin
         Pass (List.Kind = R.Success and then List.Source = V.Core_List and then List.Length = 0 and then
                 V.Find (List, "__opencl_c_images") = V.Not_Found, "core empty feature list is not an inferred capability");
      end;
      Device_Modern;
      Entries (Device_Info, DCF, 2, 4);
      declare
         List : constant V.Inventory := D.OpenCL_C_Features (Device);
      begin
         Pass (List.Kind = R.Success and then List.Length = 2 and then
                 V.Find (List, "__opencl_c_fp64") = V.Found, "feature macros and native array stride preserved");
      end;
      Device_Modern;
      Entries (Device_Info, DCF, 2, 5);
      Pass (D.OpenCL_C_Features (Device).Kind = R.Inconsistent_Response, "duplicate feature name");
      Device_Modern;
      Entries (Device_Info, DCF, 1, 4, Flag => Unterminated);
      Pass (D.OpenCL_C_Features (Device).Kind = R.Inconsistent_Response, "unterminated native feature name");
      Device_Modern;
      Entries (Device_Info, DCF, 2, 4, Flag => Omit_Last);
      Pass (D.OpenCL_C_Features (Device).Kind = R.Inconsistent_Response, "unwritten native entry");
      Device_Modern;
      Entries (Device_Info, DCF, 1, 8);
      declare
         List : constant V.Inventory := D.OpenCL_C_Features (Device);
      begin
         Pass (List.Kind = R.Success and then V.Image (List.Value (1).Name)'Length = 63,
               "maximum native name length");
      end;
   end Feature_Cases;

   procedure Bounds_Cases is
      procedure Bad_Array (Kind : R.Failure_Kind; Label : String; Budget : H.Limits := H.Default_Limits) is
         List : constant V.Inventory := D.OpenCL_C_Features (Device, Budget);
      begin
         Pass (List.Kind = Kind and then List.Length = 0 and then V.Find (List, "x") = V.Inventory_Failed, Label);
      end Bad_Array;
   begin
      Device_Modern;
      Step (Device_Info, DCF, Reported => Record_Bytes + 1);
      Bad_Array (R.Inconsistent_Response, "versioned size probe must be a stride multiple");
      Device_Modern;
      Step (Device_Info, DCF, Flag => Omit_Count);
      Bad_Array (R.Inconsistent_Response, "missing size probe output is not an empty inventory");
      Device_Modern;
      Entries (Device_Info, DCF, 1, 4, Flag => Omit_Count);
      Bad_Array (R.Inconsistent_Response, "missing fill count is not an empty inventory");
      Device_Modern;
      Step (Device_Info, DCF, Reported => Record_Bytes);
      Step (Device_Info, DCF, Record_Bytes, Reported => 2 * Record_Bytes, Data => 4);
      Bad_Array (R.Inconsistent_Response, "successful versioned fill cannot exceed capacity");
      Device_Modern;
      Step (Device_Info, DCF, Reported => 2 * Record_Bytes);
      Bad_Array (R.Resource_Limit, "array byte limit before allocation",
                 (Max_Information_Bytes => Record_Bytes, others => <>));
      Device_Modern;
      Step (Device_Info, DCF, Reported => Record_Bytes);
      Step (Device_Info, DCF, Record_Bytes, Code => CL.Invalid_Value);
      Step (Device_Info, DCF, Reported => Record_Bytes);
      declare
         List : constant V.Inventory := D.OpenCL_C_Features (Device);
      begin
         Pass (List.Kind = R.Runtime_Failure and then Status_Is (List.Status, CL.Invalid_Value),
               "unchanged probe preserves invalid-value failure");
      end;
      Device_Modern;
      Step (Device_Info, DCF, Reported => Record_Bytes);
      Step (Device_Info, DCF, Record_Bytes, Code => CL.Invalid_Value);
      Step (Device_Info, DCF, Reported => 2 * Record_Bytes);
      Entries (Device_Info, DCF, 2, 4);
      Pass (D.OpenCL_C_Features (Device).Length = 2, "confirmed versioned growth retries");
      Device_Modern;
      Step (Device_Info, DCF, Reported => Record_Bytes);
      Step (Device_Info, DCF, Record_Bytes, Code => CL.Invalid_Value);
      Step (Device_Info, DCF, Reported => 2 * Record_Bytes);
      Bad_Array (R.Retry_Exhausted, "versioned growth exhausts retry budget", (Max_Attempts => 1, others => <>));
      Device_Modern;
      Step (Device_Info, DCF, Reported => 2 * Record_Bytes);
      Step (Device_Info, DCF, 2 * Record_Bytes, Reported => Record_Bytes, Data => 4);
      --  A stale short fill would report one; only the final observation is returned.
      Entries (Device_Info, DCF, 2, 4);
      Pass (D.OpenCL_C_Features (Device).Length = 2, "short versioned fill requires a fresh probe");
      Device_Modern;
      Step (Device_Info, DCF, Code => CL.Invalid_Value);
      declare
         List : constant V.Inventory := D.OpenCL_C_Features (Device);
      begin
         Pass (List.Kind = R.Runtime_Failure and then Status_Is (List.Status, CL.Invalid_Value),
               "core feature probe rejection is not unavailability");
      end;
   end Bounds_Cases;

   procedure Concurrent_Case (Other : H.Device) is
      task type Worker (First : Boolean) is
         entry Result (OK : out Boolean);
      end Worker;
      task body Worker is
         Passed : Boolean := False;
      begin
         begin
            Device_Modern (Boolean'Pos (not First));
            Entries (Device_Info, DCF, (if First then 2 else 1), (if First then 4 else 8),
                     Round => 8, Identity => Boolean'Pos (not First));
            declare
               List : constant V.Inventory := D.OpenCL_C_Features (if First then Device else Other);
            begin
               Passed := List.Kind = R.Success and then
                 (if First then List.Length = 2 and then V.Find (List, "__opencl_c_fp64") = V.Found
                  else List.Length = 1 and then V.Image (List.Value (1).Name)'Length = 63);
            end;
            Finish;
         exception
            when others => Passed := False;
         end;
         accept Result (OK : out Boolean) do
            OK := Passed;
         end Result;
      end Worker;
      First, Second : Boolean;
   begin
      Begin_Overlap;
      declare
         A : Worker (True);
         B : Worker (False);
      begin
         A.Result (First);
         B.Result (Second);
      end;
      End_Overlap;
      Pass (First and then Second, "concurrent versioned fills own disjoint storage and byte counts");
   end Concurrent_Case;

   procedure Boundary_Cases is
      procedure Text_1_0 is
      begin
         Str (Device_Info, DV, 12, "OpenCL 1.0 vendor 9.9");
      end Text_1_0;
      procedure Text_1_1 is
      begin
         Str (Device_Info, DV, 27, "OpenCL 1.1 vendor");
      end Text_1_1;
      procedure Expect_Legacy (Reply : V.Reports.Result; Minor : V.Minor_Number; Label : String) is
      begin
         Pass (Reply.Kind = R.Success and then Reply.Value.Source = V.Legacy_Text and then
                 Reply.Value.Major = 1 and then Reply.Value.Minor = Minor, Label);
      end Expect_Legacy;
      procedure Expect_Unavailable (List : V.Inventory; Label : String) is
      begin
         Pass (List.Kind = R.Success and then List.Source = V.Unavailable and then List.Length = 0 and then
                 V.Find (List, "OpenCL C") = V.Inventory_Unavailable, Label);
      end Expect_Unavailable;
   begin
      Text_1_0;
      Str (Device_Info, DE, 1, "");
      Expect_Legacy (D.Runtime_Version (Device), 0, "1.0 device runtime is legacy text");
      Text_1_0;
      Str (Device_Info, DE, 1, "");
      declare
         Reply : constant V.Reports.Result := D.OpenCL_C_Version (Device);
      begin
         Pass (Reply.Kind = R.Success and then Reply.Value.Source = V.Unavailable, "1.0 OpenCL C version is unavailable");
      end;
      Text_1_0;
      Str (Device_Info, DE, 1, "");
      declare
         List : constant V.Inventory := D.Extension_Inventory (Device);
      begin
         Pass (List.Kind = R.Success and then List.Source = V.Legacy_List and then List.Length = 0,
               "1.0 has a legacy extension list, not a versioned array");
      end;
      Text_1_0;
      Expect_Unavailable (D.OpenCL_C_Versions (Device), "1.0 core language inventory is unavailable");
      Text_1_0;
      Expect_Unavailable (D.OpenCL_C_Features (Device), "1.0 core feature inventory is unavailable");

      Str (Platform_Info, PV, 27, "OpenCL 1.1 vendor");
      Str (Platform_Info, PE, 1, "");
      Expect_Legacy (P.Runtime_Version (Platform), 1, "1.1 platform runtime is legacy text");
      Text_1_1;
      Str (Device_Info, DE, 29, "cl_demo_plus");
      Expect_Legacy (D.Runtime_Version (Device), 1, "1.1 device runtime is legacy text");
      Text_1_1;
      Str (Device_Info, DC, 28, "OpenCL C 1.1 vendor");
      Str (Device_Info, DE, 29, "cl_demo_plus");
      Expect_Legacy (D.OpenCL_C_Version (Device), 1, "1.1 OpenCL C version is legacy text with unknown patch");
      Text_1_1;
      Str (Device_Info, DE, 29, "cl_demo_plus");
      declare
         List : constant V.Inventory := D.Extension_Inventory (Device);
      begin
         Check (List.Kind = R.Success and then List.Source = V.Legacy_List and then List.Length = 1,
                "1.1 legacy extension inventory");
         Pass (V.Find (List, "cl_demo") = V.Not_Found and then V.Find (List, "cl_demo_plus") = V.Found,
               "1.1 extension lookup rejects substrings");
         Pass (List.Value (1).Version.Source = V.Unavailable, "1.1 extension version is not fabricated");
      end;
      Text_1_1;
      Expect_Unavailable (D.OpenCL_C_Versions (Device), "1.1 core language inventory is unavailable");
      Text_1_1;
      Expect_Unavailable (D.OpenCL_C_Features (Device), "1.1 core feature inventory is unavailable");
   end Boundary_Cases;

   procedure Scope_Cases is
      DEV : constant CL.ULong := 16#1060#;
      procedure Platform_2_1 (Advertised : Boolean) is
      begin
         Str (Platform_Info, PV, 15, "OpenCL 2.1 vendor");
         if Advertised then
            Str (Platform_Info, PE, 22, "cl_khr_extended_versioning cl_demo");
         else
            Str (Platform_Info, PE, 25, "cl_demo");
         end if;
      end Platform_2_1;
      procedure Device_2_1 (Advertised : Boolean) is
      begin
         Str (Device_Info, DV, 15, "OpenCL 2.1 vendor");
         if Advertised then
            Str (Device_Info, DE, 22, "cl_khr_extended_versioning cl_demo");
         else
            Str (Device_Info, DE, 25, "cl_demo");
         end if;
      end Device_2_1;
   begin
      Platform_2_1 (True);
      Entries (Platform_Info, PEV, 2, 2);
      declare
         List : constant V.Inventory := P.Extension_Inventory (Platform);
      begin
         Pass (List.Kind = R.Success and then List.Source = V.KHR_List, "platform-only KHR advertisement is honored on platform");
      end;
      Device_2_1 (False);
      Allow_Mutation_Tail;
      Entries (Device_Info, DEV, 1, 0);
      declare
         List : constant V.Inventory := D.Extension_Inventory (Device);
      begin
         Pass (List.Kind = R.Success and then List.Source = V.Legacy_List,
               "platform-only KHR advertisement does not authorize a device array");
      end;
      Device_2_1 (True);
      Entries (Device_Info, DEV, 2, 2);
      declare
         List : constant V.Inventory := D.Extension_Inventory (Device);
      begin
         Pass (List.Kind = R.Success and then List.Source = V.KHR_List and then List.Length = 2 and then
                 List.Value (1).Version.Source = V.KHR_Query and then List.Value (1).Version.Version = (1, 0, 0),
               "pre-3.0 device versioned extension array");
      end;
      Platform_2_1 (False);
      declare
         List : constant V.Inventory := P.Extension_Inventory (Platform);
      begin
         Pass (List.Kind = R.Success and then List.Source = V.Legacy_List,
               "device-only KHR advertisement does not authorize a platform array");
      end;
      Device_2_1 (True);
      Number (Device_Info, DN, 2, 1, 31);
      declare
         Reply : constant V.Reports.Result := D.Runtime_Version (Device);
      begin
         Pass (Reply.Kind = R.Success and then Reply.Value.Source = V.KHR_Query and then
                 Reply.Value.Version = (2, 1, 31), "pre-3.0 device numeric runtime");
      end;
      Device_2_1 (True);
      Step (Device_Info, DN, UInt_Bytes, Code => CL.Out_Of_Resources);
      declare
         Reply : constant V.Reports.Result := D.Runtime_Version (Device);
      begin
         Pass (Reply.Kind = R.Runtime_Failure and then Status_Is (Reply.Status, CL.Out_Of_Resources),
               "advertised KHR numeric device failure retains status");
      end;
      Device_2_1 (True);
      Step (Device_Info, DEV, Code => CL.Invalid_Value);
      declare
         Reply : constant V.Inventory := D.Extension_Inventory (Device);
      begin
         Pass (Reply.Kind = R.Runtime_Failure and then Status_Is (Reply.Status, CL.Invalid_Value),
               "advertised KHR device array failure retains status");
      end;
   end Scope_Cases;

   procedure Independent_Features is
      procedure Check_Feature (Expected : V.Match_Kind) is
         List : constant V.Inventory := D.OpenCL_C_Features (Device);
      begin
         Pass (List.Kind = R.Success and then List.Source = V.Core_List and then
                 V.Find (List, "__opencl_c_fp64") = Expected, "3.0 feature decisions follow the inventory: " & Expected'Image);
      end Check_Feature;
   begin
      Device_Modern;
      Step (Device_Info, DCF);
      Check_Feature (V.Not_Found);
      Device_Modern;
      Entries (Device_Info, DCF, 2, 4);
      Check_Feature (V.Found);
   end Independent_Features;

   procedure Bounded_Mutation_Cases is
   begin
      Device_Modern;
      Step (Device_Info, DCF, Reported => 2 * Record_Bytes);
      Allow_Mutation_Tail;
      Step (Device_Info, DCF, 2 * Record_Bytes, 2 * Record_Bytes, 4);
      declare
         Reply : constant V.Inventory := D.OpenCL_C_Features (Device, (Max_Information_Bytes => Record_Bytes, others => <>));
      begin
         Pass (Reply.Kind = R.Resource_Limit and then Reply.Length = 0, "R1 array allocation limit");
      end;
      Device_Modern;
      Step (Device_Info, DCF, Reported => Record_Bytes);
      Step (Device_Info, DCF, Record_Bytes, Code => CL.Invalid_Value);
      Step (Device_Info, DCF, Reported => 2 * Record_Bytes);
      Allow_Mutation_Tail;
      Entries (Device_Info, DCF, 2, 4);
      declare
         Reply : constant V.Inventory := D.OpenCL_C_Features (Device, (Max_Attempts => 1, others => <>));
      begin
         Pass (Reply.Kind = R.Retry_Exhausted and then Reply.Length = 0 and then Status_Is (Reply.Status, CL.Invalid_Value),
               "R1 versioned retry limit");
      end;
   end Bounded_Mutation_Cases;

begin
   if not R1_Only then
      Legacy_Cases;
      Runtime_Cases;
      Extension_Cases;
      Language_Cases;
      Feature_Cases;
      Bounds_Cases;
      Step (1, 16#FFFF_FFFF#, Reported => 2);
      Step (1, 16#FFFF_FFFF#, 2, 2, 4); --  packed fixture identities [0, 1]
      declare
         Both : constant D.Lists.Result := D.Enumerate (Platform);
      begin
         Check (Both.Kind = R.Success and then Both.Length = 2, "capability concurrency setup");
         Concurrent_Case (Both.Value (2));
      end;
   end if;
   Boundary_Cases;
   Scope_Cases;
   Independent_Features;
   Bounded_Mutation_Cases;
   Ada.Text_IO.Put_Line ("PASS:" & Cases'Image & " deterministic capability scenarios");
end Discovery_Capability_Cases;