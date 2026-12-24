--  SPDX-License-Identifier: Apache-2.0
--  Deterministic OPENCL-021 scenarios against partitioning_fixture.c.

with Ada.Text_IO;
with Interfaces.C;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Devices.Partitioning;
with OpenCL.Discovery.Borrowing;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Raw;
with OpenCL.Results;
with System;

procedure Partitioning_Mock is
   package C renames OpenCL.Contexts;
   package Q renames OpenCL.Command_Queues;
   package D renames OpenCL.Discovery;
   package DD renames D.Devices;
   package S renames OpenCL.Devices.Partitioning;
   package CL renames OpenCL.Raw;
   package R renames OpenCL.Results;
   use type CL.Int, CL.UInt, Interfaces.C.int, Interfaces.C.unsigned_long, R.Outcome_Kind,
            S.Partition_Stage, D.Count, D.Device, DD.Affinity_Domain, DD.Partition_Property,
            DD.Partition_Property_List;

   procedure Root_Capabilities (Units, Maximum : CL.UInt; Affinity : CL.ULong; Parts : CL.UInt)
     with Import, Convention => C, External_Name => "pm_root";
   procedure Script_Words (Key : CL.Device_Info; Words : System.Address; Length : CL.UInt)
     with Import, Convention => C, External_Name => "pm_script";
   procedure Query_Fault (Key : CL.Device_Info; Mode : CL.UInt; Code : CL.Int)
     with Import, Convention => C, External_Name => "pm_query";
   procedure Count_Control (Mode, Value : CL.UInt; Code : CL.Int)
     with Import, Convention => C, External_Name => "pm_count";
   procedure Create_Control (Mode : CL.UInt; Code : CL.Int)
     with Import, Convention => C, External_Name => "pm_create";
   procedure Refuse_Release (Number, Times : CL.UInt; Code : CL.Int)
     with Import, Convention => C, External_Name => "pm_refuse_release";
   procedure Refuse_Retain (Code : CL.Int) with Import, Convention => C, External_Name => "pm_refuse_retain";
   procedure Fail_Allocation (Phase : CL.UInt)
     with Import, Convention => C, External_Name => "pm_fail_allocation";
   procedure End_Window with Import, Convention => C, External_Name => "pm_end_window";
   procedure Arm (Mask : CL.UInt) with Import, Convention => C, External_Name => "pm_arm";
   function Number (Item : CL.Device_ID) return CL.UInt with Import, Convention => C, External_Name => "pm_number";
   function Live_Devices return CL.UInt with Import, Convention => C, External_Name => "pm_live_devices";
   function Native_Calls return Interfaces.C.unsigned_long
     with Import, Convention => C, External_Name => "pm_calls";
   function Creating_Calls return Interfaces.C.unsigned_long
     with Import, Convention => C, External_Name => "pm_creating_calls";
   function Ledger_Matches (Expected : Interfaces.C.char_array) return Interfaces.C.int
     with Import, Convention => C, External_Name => "pm_ledger_is";
   procedure Forget with Import, Convention => C, External_Name => "pm_forget";
   procedure Scenario_End (Abandoned : CL.UInt) with Import, Convention => C, External_Name => "pm_scenario_end";
   procedure Totals with Import, Convention => C, External_Name => "pm_totals";

   Deliberate : exception;
   Processed : Natural := 0;
   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
   Platform : constant D.Platform := Platforms.Value (1);
   Devices : constant DD.Lists.Result := DD.Enumerate (Platform, DD.CPU);
   Root : constant D.Device := Devices.Value (1);
   Invalid : D.Device;

   --  Report before unwinding: finalization of a defective owner can make the
   --  native model abort the process before the exception is ever printed.
   procedure Require (Condition : Boolean; Label : String) is
   begin
      if not Condition then
         Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, Label);
         Ada.Text_IO.Flush (Ada.Text_IO.Standard_Error);
         raise Program_Error with Label;
      end if;
   end Require;

   procedure Ledger (Expected : String; Label : String) is
   begin
      Require (Ledger_Matches (Interfaces.C.To_C (Expected)) = 1, "native ledger: " & Label);
   end Ledger;

   procedure Is_Outcome (Result : R.Outcome; Kind : R.Outcome_Kind; Label : String) is
   begin
      Require (Result.Kind = Kind and then not Result.Status.Present, Label & ": " & Result.Kind'Image);
   end Is_Outcome;

   procedure Is_Native (Result : R.Outcome; Kind : R.Outcome_Kind; Code : CL.Int; Label : String) is
   begin
      Require (Result.Kind = Kind and then Result.Status.Present and then Result.Status.Code = Code,
               Label & ": " & Result.Kind'Image
               & (if Result.Status.Present then Result.Status.Code'Image else " (no status)"));
   end Is_Native;

   procedure Expect
     (Result : S.Partition_Result; Stage : S.Partition_Stage; Kind : R.Outcome_Kind; Label : String) is
   begin
      Require (Result.Stage = Stage, Label & ": stage " & Result.Stage'Image);
      Is_Outcome (Result.Outcome, Kind, Label);
   end Expect;

   procedure Expect
     (Result : S.Partition_Result; Stage : S.Partition_Stage; Kind : R.Outcome_Kind; Code : CL.Int;
      Label : String) is
   begin
      Require (Result.Stage = Stage, Label & ": stage " & Result.Stage'Image);
      Is_Native (Result.Outcome, Kind, Code, Label);
   end Expect;

   function Native (Item : D.Device) return CL.Device_ID is (D.Borrowing.Borrow (Item));

   procedure Script (Key : CL.Device_Info; Words : DD.Partition_Property_List) is
   begin
      Script_Words (Key, Words'Address, Words'Length);
   end Script;

   procedure Created (Result : S.Partition_Result; Label : String) is
   begin
      End_Window;
      Expect (Result, S.Created, R.Success, Label);
   end Created;

   procedure Done (Abandoned : CL.UInt := 0) is
   begin
      Scenario_End (Abandoned);
      Processed := Processed + 1;
   end Done;

   procedure Words_Are (Reply : DD.Partition_Lists.Result; Words : DD.Partition_Property_List; Label : String) is
   begin
      Require (Reply.Kind = R.Success, Label & ": " & Reply.Kind'Image);
      Require (Reply.Value = Words, Label & ": words");
   end Words_Are;

   --  Typed queries --------------------------------------------------------

   procedure Root_Queries is
      Origin : constant DD.Lineages.Result := DD.Parent (Root);
      Maximum : constant DD.Counts.Result := DD.Max_Sub_Devices (Root);
      Domains : constant DD.Domains.Result := DD.Partition_Affinity_Domains (Root);
      References : constant DD.Counts.Result := DD.Reference_Count (Root);
      Before : Interfaces.C.unsigned_long;
   begin
      Require (Origin.Kind = R.Success and then Origin.Value.Is_Root, "root has no parent");
      Require (Maximum.Kind = R.Success and then Maximum.Value = 8, "maximum sub-devices");
      Words_Are (DD.Partition_Properties (Root), [DD.Equally, DD.By_Counts, DD.By_Affinity_Domain],
                 "root partition properties");
      Require (Domains.Kind = R.Success and then Domains.Value = (DD.NUMA or DD.L3_Cache or DD.Next_Partitionable),
               "affinity domains");
      Words_Are (DD.Partition_Type (Root), [], "root partition type");
      Require (References.Kind = R.Success and then References.Value = 1, "root reference count");

      Before := Native_Calls;
      Require (DD.Parent (Invalid).Kind = R.Invalid_Argument
                 and then DD.Max_Sub_Devices (Invalid).Kind = R.Invalid_Argument
                 and then DD.Partition_Properties (Invalid).Kind = R.Invalid_Argument
                 and then DD.Partition_Affinity_Domains (Invalid).Kind = R.Invalid_Argument
                 and then DD.Partition_Type (Invalid).Kind = R.Invalid_Argument
                 and then DD.Reference_Count (Invalid).Kind = R.Invalid_Argument,
               "invalid device queries");
      Require (Native_Calls = Before, "invalid queries stay local");
      Done;
   end Root_Queries;

   procedure Unknown_Values is
      Vendor : constant DD.Partition_Property := 16#4050#;
      High : constant DD.Affinity_Domain := 16#8000_0000_0000_0025#;
   begin
      Root_Capabilities (8, 0, CL.ULong (High), 2);
      Script (CL.Device_Partition_Properties, [DD.Equally, Vendor, -5, 0]);
      Words_Are (DD.Partition_Properties (Root), [DD.Equally, Vendor, -5], "unknown properties preserved");
      Script (CL.Device_Partition_Properties, [Vendor]);
      Words_Are (DD.Partition_Properties (Root), [Vendor], "unterminated property kept");
      Script (CL.Device_Partition_Properties, []);
      Words_Are (DD.Partition_Properties (Root), [], "no properties");
      Script (CL.Device_Partition_Properties, [0]);
      Words_Are (DD.Partition_Properties (Root), [], "single zero means none");
      Require (DD.Partition_Affinity_Domains (Root).Value = High, "all affinity bits preserved");
      Require (DD.Max_Sub_Devices (Root).Value = 0, "zero maximum is an observation");
      Done;
   end Unknown_Values;

   procedure Malformed_Lists is
      procedure Bad_Properties (Words : DD.Partition_Property_List; Label : String) is
      begin
         Script (CL.Device_Partition_Properties, Words);
         Require (DD.Partition_Properties (Root).Kind = R.Inconsistent_Response, Label);
      end Bad_Properties;
      procedure Bad_Type (Words : DD.Partition_Property_List; Label : String) is
      begin
         Script (CL.Device_Partition_Type, Words);
         Require (DD.Partition_Type (Root).Kind = R.Inconsistent_Response, Label);
      end Bad_Type;
      procedure Good_Type (Words : DD.Partition_Property_List; Label : String) is
      begin
         Script (CL.Device_Partition_Type, Words);
         Words_Are (DD.Partition_Type (Root), Words, Label);
      end Good_Type;
   begin
      Bad_Properties ([0, DD.Equally], "interior zero");
      Bad_Properties ([DD.Equally, 0, 0], "two terminators in the property list");
      Bad_Properties ([DD.Partition_Property'First], "reserved unwritten word");
      Bad_Type ([DD.Equally, 4], "missing terminator");
      Bad_Type ([DD.Equally, 0, 0], "equal partition of zero units");
      Bad_Type ([DD.Equally, 4, 4, 0], "long equal list");
      Bad_Type ([DD.By_Counts, 0], "empty count list");
      Bad_Type ([DD.By_Counts, 3, -1, 0, 0], "negative count");
      Bad_Type ([DD.By_Affinity_Domain, 0], "missing domain");
      Bad_Type ([0, 0], "terminators only");
      Good_Type ([DD.Equally, 4, 0], "equal type");
      Good_Type ([DD.By_Counts, 3, 1, 0, 0], "by counts, both terminators");
      Good_Type ([DD.By_Counts, 3, 1, 0], "by counts, single terminator");
      Good_Type ([DD.By_Affinity_Domain, 4, 0], "affinity type");
      Good_Type ([16#4050#, 7, 9, 0], "unknown scheme preserved");
      Done;
   end Malformed_Lists;

   procedure Changing_Lengths is
      Key : constant CL.Device_Info := CL.Device_Partition_Properties;
      All_Schemes : constant DD.Partition_Property_List := [DD.Equally, DD.By_Counts, DD.By_Affinity_Domain];
      function Query (Budget : D.Limits := D.Default_Limits) return DD.Partition_Lists.Result is
        (DD.Partition_Properties (Root, Budget));
   begin
      Query_Fault (Key, 5, 0);
      Words_Are (Query, All_Schemes, "grown list is retried");
      Query_Fault (Key, 7, 0);
      Words_Are (Query, All_Schemes, "shrunk list is re-probed");
      Query_Fault (Key, 6, 0);
      Is_Native ((Query.Kind, Query.Status), R.Retry_Exhausted, CL.Invalid_Value, "growth never settles");
      Query_Fault (Key, 3, 0);
      Require (Query.Kind = R.Inconsistent_Response, "partial word count");
      Query_Fault (Key, 4, 0);
      Require (Query.Kind = R.Inconsistent_Response, "unwritten words");
      Query_Fault (Key, 9, 0);
      Require (Query.Kind = R.Resource_Limit, "oversized list");
      Query_Fault (Key, 10, 0);
      Require (Query.Kind = R.Inconsistent_Response, "unwritten byte count");
      Query_Fault (Key, 0, 0);
      Require (Query ((Max_Information_Bytes => 23, others => <>)).Kind = R.Resource_Limit,
               "list above the byte bound");
      Words_Are (Query ((Max_Information_Bytes => 24, others => <>)), All_Schemes, "list at the byte bound");
      Done;
   end Changing_Lengths;

   procedure Query_Errors is
   begin
      Query_Fault (CL.Device_Partition_Properties, 1, -6);
      Is_Native ((DD.Partition_Properties (Root).Kind, DD.Partition_Properties (Root).Status),
                 R.Runtime_Failure, -6, "size query status");
      Query_Fault (CL.Device_Partition_Properties, 2, -5);
      Is_Native ((DD.Partition_Properties (Root).Kind, DD.Partition_Properties (Root).Status),
                 R.Runtime_Failure, -5, "fill status");
      Query_Fault (CL.Device_Partition_Type, 1, -30);
      Is_Native ((DD.Partition_Type (Root).Kind, DD.Partition_Type (Root).Status),
                 R.Runtime_Failure, -30, "type status");
      Query_Fault (CL.Device_Parent_Device, 1, -33);
      Is_Native ((DD.Parent (Root).Kind, DD.Parent (Root).Status), R.Runtime_Failure, -33,
                 "parent failure is not a root");
      Query_Fault (CL.Device_Partition_Max_Sub_Devices, 1, -2_147_483_647);
      Is_Native ((DD.Max_Sub_Devices (Root).Kind, DD.Max_Sub_Devices (Root).Status),
                 R.Runtime_Failure, -2_147_483_647, "maximum status");
      Query_Fault (CL.Device_Partition_Affinity_Domain, 1, -55);
      Is_Native ((DD.Partition_Affinity_Domains (Root).Kind, DD.Partition_Affinity_Domains (Root).Status),
                 R.Runtime_Failure, -55, "affinity status");
      Query_Fault (CL.Device_Reference_Count, 1, -36);
      Is_Native ((DD.Reference_Count (Root).Kind, DD.Reference_Count (Root).Status),
                 R.Runtime_Failure, -36, "reference count status");
      Query_Fault (CL.Device_Parent_Device, 8, 0);
      Require (DD.Parent (Root).Kind = R.Inconsistent_Response, "short parent reply");
      Query_Fault (CL.Device_Parent_Device, 4, 0);
      Require (DD.Parent (Root).Kind = R.Inconsistent_Response, "unwritten parent");
      Query_Fault (CL.Device_Partition_Affinity_Domain, 8, 0);
      Require (DD.Partition_Affinity_Domains (Root).Kind = R.Inconsistent_Response, "short affinity reply");
      Query_Fault (CL.Device_Reference_Count, 4, 0);
      Require (DD.Reference_Count (Root).Kind = R.Inconsistent_Response, "zero reference count");
      Done;
   end Query_Errors;

   --  Creation --------------------------------------------------------------

   procedure Equal_Partition is
   begin
      declare
         Owner : S.Sub_Devices;
         Result : S.Partition_Result;
         Before : Interfaces.C.unsigned_long;
      begin
         Require (not S.Is_Open (Owner) and then S.Length (Owner) = 0 and then S.Held_References (Owner) = 0
                    and then S.Borrow (Owner, 1) = Invalid and then S.Borrow_All (Owner)'Length = 0,
                  "empty owner");
         S.Partition_Equally (Owner, Root, 4, Result);
         Created (Result, "equal partition");
         Ledger ("N:r[4230,4,0]>2 C:r[4230,4,0]>s0,s1", "equal partition");
         Require (S.Is_Open (Owner) and then S.Length (Owner) = 2 and then S.Held_References (Owner) = 2,
                  "two held references");
         Require (Number (Native (S.Borrow (Owner, 1))) = 0 and then Number (Native (S.Borrow (Owner, 2))) = 1,
                  "identities in runtime order");
         Require (S.Borrow (Owner, 3) = Invalid, "index outside the collection");
         declare
            All_Devices : constant DD.Device_List := S.Borrow_All (Owner);
         begin
            Require (All_Devices'First = 1 and then All_Devices'Length = 2
                       and then All_Devices (1) = S.Borrow (Owner, 1)
                       and then All_Devices (2) = S.Borrow (Owner, 2), "all identities in order");
         end;
         for Index in 1 .. 2 loop
            declare
               Item : constant D.Device := S.Borrow (Owner, Index);
               Origin : constant DD.Lineages.Result := DD.Parent (Item);
            begin
               Require (Origin.Kind = R.Success and then not Origin.Value.Is_Root
                          and then Origin.Value.Parent = Root, "parent identity");
               Require (DD.Compute_Units (Item).Value = 4, "sub-device compute units");
               Words_Are (DD.Partition_Type (Item), [DD.Equally, 4, 0], "sub-device partition type");
               Require (DD.Reference_Count (Item).Value = 1, "borrowing acquires nothing");
            end;
         end loop;
         Ledger ("", "inspection releases and retains nothing");
         Before := Native_Calls;
         S.Partition_Equally (Owner, Root, 4, Result);
         Expect (Result, S.Request, R.Invalid_Argument, "open owner refuses another partition");
         Require (Native_Calls = Before and then S.Length (Owner) = 2, "open owner unchanged");
         declare
            Outcome : R.Outcome;
         begin
            S.Close (Owner, Outcome);
            Is_Outcome (Outcome, R.Success, "close");
            Ledger ("R:s0 R:s1", "close releases each reference once");
            Require (not S.Is_Open (Owner) and then S.Length (Owner) = 0
                       and then S.Borrow (Owner, 1) = Invalid, "closed owner");
            Before := Native_Calls;
            S.Close (Owner, Outcome);
            Is_Outcome (Outcome, R.Success, "repeated close");
            Require (Native_Calls = Before, "closed owner makes no call");
         end;
         --  A closed owner can be reused; the remainder of 8 by 3 is unused.
         S.Partition_Equally (Owner, Root, 3, Result);
         Created (Result, "remainder partition");
         Require (S.Length (Owner) = 2, "unused remainder");
         Forget;
      end;
      Ledger ("R:s2 R:s3", "finalization releases the reused owner");
      Done;
   end Equal_Partition;

   procedure Count_Partition is
      --  A slice which is not one-based.
      Counts : constant S.Compute_Unit_Counts (5 .. 6) := [3, 1];
   begin
      declare
         Owner : S.Sub_Devices;
         Result : S.Partition_Result;
      begin
         S.Partition_By_Counts (Owner, Root, Counts, Result);
         Created (Result, "partition by counts");
         Ledger ("N:r[4231,3,1,0,0]>2 C:r[4231,3,1,0,0]>s0,s1", "both terminators");
         Require (DD.Compute_Units (S.Borrow (Owner, 1)).Value = 3
                    and then DD.Compute_Units (S.Borrow (Owner, 2)).Value = 1, "counts in order");
         Words_Are (DD.Partition_Type (S.Borrow (Owner, 2)), [DD.By_Counts, 3, 1, 0, 0], "counts type");
      end;
      Ledger ("R:s0 R:s1", "scope exit");
      declare
         Owner : S.Sub_Devices;
         Result : S.Partition_Result;
      begin
         --  Exactly all compute units, as eight sub-devices.
         S.Partition_By_Counts (Owner, Root, [1, 1, 1, 1, 1, 1, 1, 1], Result);
         Created (Result, "maximum sub-devices");
         Require (S.Length (Owner) = 8, "eight sub-devices");
         Forget;
      end;
      Ledger ("R:s2 R:s3 R:s4 R:s5 R:s6 R:s7 R:s8 R:s9", "eight releases in order");
      Done;
   end Count_Partition;

   procedure Affinity_Partition is
      procedure One (Domain : DD.Affinity_Domain; Entry_Ledger : String) is
      begin
         declare
            Owner : S.Sub_Devices;
            Result : S.Partition_Result;
         begin
            S.Partition_By_Affinity_Domain (Owner, Root, Domain, Result);
            Created (Result, "affinity partition");
            Ledger (Entry_Ledger, "affinity list");
            Require (S.Length (Owner) = 2, "affinity sub-devices");
         end;
         Forget;
      end One;
   begin
      One (DD.NUMA, "N:r[4232,1,0]>2 C:r[4232,1,0]>s0,s1");
      One (DD.L3_Cache, "N:r[4232,4,0]>2 C:r[4232,4,0]>s2,s3");
      One (DD.Next_Partitionable, "N:r[4232,32,0]>2 C:r[4232,32,0]>s4,s5");
      Done;
   end Affinity_Partition;

   procedure Invalid_Requests is
      Owner : S.Sub_Devices;
      Result : S.Partition_Result;
      Before : constant Interfaces.C.unsigned_long := Native_Calls;
      Last : constant D.Count := D.Count'Last;
      procedure Rejected (Label : String) is
      begin
         Expect (Result, S.Request, R.Invalid_Argument, Label);
         Require (not S.Is_Open (Owner), Label & ": nothing owned");
      end Rejected;
   begin
      S.Partition_Equally (Owner, Invalid, 1, Result); Rejected ("invalid parent");
      S.Partition_By_Counts (Owner, Invalid, [1], Result); Rejected ("invalid parent by counts");
      S.Partition_By_Affinity_Domain (Owner, Invalid, DD.NUMA, Result); Rejected ("invalid parent by domain");
      S.Partition_Equally (Owner, Root, 0, Result); Rejected ("zero units");
      S.Partition_By_Counts (Owner, Root, [], Result); Rejected ("empty count list");
      S.Partition_By_Counts (Owner, Root, [0], Result); Rejected ("zero count");
      S.Partition_By_Counts (Owner, Root, [2, 0, 2], Result); Rejected ("embedded zero count");
      S.Partition_By_Counts (Owner, Root, [Last, 1], Result); Rejected ("aggregate overflow");
      S.Partition_By_Counts (Owner, Root, [2, Last - 1, 8], Result); Rejected ("wrapped aggregate");
      S.Partition_By_Affinity_Domain (Owner, Root, 0, Result); Rejected ("no domain");
      S.Partition_By_Affinity_Domain (Owner, Root, DD.NUMA or DD.L3_Cache, Result); Rejected ("two domains");
      S.Partition_By_Affinity_Domain (Owner, Root, 64, Result); Rejected ("unknown domain");
      Require (Native_Calls = Before, "invalid requests stay local");
      Done;
   end Invalid_Requests;

   procedure Capability_Rejection is
      Owner : S.Sub_Devices;
      Result : S.Partition_Result;
      procedure Rejected (Kind : R.Outcome_Kind; Label : String) is
      begin
         Expect (Result, S.Capability, Kind, Label);
         Ledger ("", Label & ": clCreateSubDevices not called");
         Require (not S.Is_Open (Owner), Label & ": nothing owned");
      end Rejected;
      procedure Query_Failed (Key : CL.Device_Info; Label : String) is
      begin
         Expect (Result, S.Capability, R.Runtime_Failure, -6, Label);
         Ledger ("", Label);
         Query_Fault (Key, 0, 0);
      end Query_Failed;
   begin
      Script (CL.Device_Partition_Properties, []);
      S.Partition_Equally (Owner, Root, 4, Result); Rejected (R.Invalid_Argument, "no scheme: equally");
      S.Partition_By_Counts (Owner, Root, [4], Result); Rejected (R.Invalid_Argument, "no scheme: counts");
      S.Partition_By_Affinity_Domain (Owner, Root, DD.NUMA, Result);
      Rejected (R.Invalid_Argument, "no scheme: domain");
      Script (CL.Device_Partition_Properties, [DD.Equally, 0]);
      S.Partition_By_Counts (Owner, Root, [4], Result); Rejected (R.Invalid_Argument, "no fallback from counts");
      S.Partition_By_Affinity_Domain (Owner, Root, DD.NUMA, Result);
      Rejected (R.Invalid_Argument, "no fallback from domain");
      Script (CL.Device_Partition_Properties, [DD.Equally, DD.By_Counts, DD.By_Affinity_Domain]);
      S.Partition_By_Affinity_Domain (Owner, Root, DD.L2_Cache, Result);
      Rejected (R.Invalid_Argument, "unadvertised domain");
      S.Partition_Equally (Owner, Root, 9, Result); Rejected (R.Invalid_Argument, "more units than the device");
      S.Partition_By_Counts (Owner, Root, [8, 1], Result);
      Rejected (R.Invalid_Argument, "aggregate above compute units");
      Root_Capabilities (8, 2, 37, 2);
      S.Partition_By_Counts (Owner, Root, [1, 1, 1], Result);
      Rejected (R.Invalid_Argument, "more sub-devices than the maximum");
      Root_Capabilities (0, 8, 37, 2);
      S.Partition_Equally (Owner, Root, 1, Result); Rejected (R.Inconsistent_Response, "zero compute units");
      Root_Capabilities (8, 8, 37, 2);

      Query_Fault (CL.Device_Partition_Properties, 1, -6);
      S.Partition_Equally (Owner, Root, 4, Result);
      Query_Failed (CL.Device_Partition_Properties, "property query failure");
      Query_Fault (CL.Device_Max_Compute_Units, 1, -6);
      S.Partition_Equally (Owner, Root, 4, Result);
      Query_Failed (CL.Device_Max_Compute_Units, "compute unit query failure");
      Query_Fault (CL.Device_Partition_Max_Sub_Devices, 1, -6);
      S.Partition_Equally (Owner, Root, 4, Result);
      Query_Failed (CL.Device_Partition_Max_Sub_Devices, "maximum query failure");
      Query_Fault (CL.Device_Partition_Affinity_Domain, 1, -6);
      S.Partition_By_Affinity_Domain (Owner, Root, DD.NUMA, Result);
      Query_Failed (CL.Device_Partition_Affinity_Domain, "affinity query failure");
      Done;
   end Capability_Rejection;

   procedure Resource_Limits is
      Owner : S.Sub_Devices;
      Result : S.Partition_Result;
      procedure Local (Label : String) is
      begin
         Expect (Result, S.Request, R.Resource_Limit, Label);
         Ledger ("", Label);
      end Local;
      procedure After_Count (Entry_Ledger, Label : String) is
      begin
         Expect (Result, S.Count_Query, R.Resource_Limit, Label);
         Ledger (Entry_Ledger, Label);
         Require (not S.Is_Open (Owner), Label & ": nothing owned");
      end After_Count;
      Before : constant Interfaces.C.unsigned_long := Native_Calls;
   begin
      S.Partition_Equally (Owner, Root, 4, Result, (Max_List_Bytes => 23, others => <>));
      Local ("equal list bound");
      S.Partition_By_Affinity_Domain (Owner, Root, DD.NUMA, Result, (Max_List_Bytes => 23, others => <>));
      Local ("affinity list bound");
      S.Partition_By_Counts (Owner, Root, [3, 1], Result, (Max_List_Bytes => 39, others => <>));
      Local ("count list bound");
      S.Partition_By_Counts (Owner, Root, [3, 1], Result, (Max_Sub_Devices => 1, others => <>));
      Local ("count entry bound");
      Require (Native_Calls = Before, "list bounds apply before any query");
      S.Partition_Equally (Owner, Root, 4, Result, (Max_Sub_Devices => 1, others => <>));
      After_Count ("N:r[4230,4,0]>2", "sub-device bound");
      S.Partition_Equally (Owner, Root, 4, Result, (Max_Sub_Devices => 0, others => <>));
      After_Count ("N:r[4230,4,0]>2", "zero sub-device bound");
      S.Partition_Equally (Owner, Root, 2, Result, (Max_List_Bytes => 31, others => <>));
      After_Count ("N:r[4230,2,0]>4", "handle array bound");
      S.Partition_Equally (Owner, Root, 4, Result, (Information => (Max_Information_Bytes => 8, others => <>),
                                                   others => <>));
      Expect (Result, S.Capability, R.Resource_Limit, "information bound");
      Ledger ("", "information bound");
      --  Each bound is inclusive.
      S.Partition_Equally (Owner, Root, 2, Result, (Max_Sub_Devices => 4, Max_List_Bytes => 32, others => <>));
      Created (Result, "at the bounds");
      Forget;
      declare
         Other : S.Sub_Devices;
      begin
         S.Partition_By_Counts (Other, Root, [3, 1], Result, (Max_List_Bytes => 40, others => <>));
         Created (Result, "count list at the bound");
         Forget;
      end;
      declare
         Outcome : R.Outcome;
      begin
         S.Close (Owner, Outcome);
         Is_Outcome (Outcome, R.Success, "close");
         Forget;
      end;
      Done;
   end Resource_Limits;

   procedure Allocation_Failures is
   begin
      declare
         Owner : S.Sub_Devices;
         Result : S.Partition_Result;
         Before : constant Interfaces.C.unsigned_long := Creating_Calls;
         procedure Failed (Stage : S.Partition_Stage; Entry_Ledger, Label : String) is
         begin
            Expect (Result, Stage, R.Resource_Limit, Label);
            Ledger (Entry_Ledger, Label);
            Require (not S.Is_Open (Owner), Label & ": nothing owned");
         end Failed;
      begin
         Fail_Allocation (2);
         S.Partition_Equally (Owner, Root, 4, Result);
         Failed (S.Capability, "", "capability storage");
         Fail_Allocation (2);
         S.Partition_By_Counts (Owner, Root, [3, 1], Result);
         Failed (S.Request, "", "property list storage");
         Fail_Allocation (1);
         S.Partition_Equally (Owner, Root, 4, Result);
         Failed (S.Creation, "N:r[4230,4,0]>2", "ownership storage");
         Require (Creating_Calls = Before, "storage precedes acquisition");
      end;
      Ledger ("", "nothing to finalize");
      Done;
   end Allocation_Failures;

   procedure Count_Anomalies is
      Owner : S.Sub_Devices;
      Result : S.Partition_Result;
      Before : constant Interfaces.C.unsigned_long := Creating_Calls;
      procedure Bad_Count (Mode, Value : CL.UInt; Label : String) is
      begin
         Count_Control (Mode, Value, 0);
         S.Partition_Equally (Owner, Root, 4, Result);
         Expect (Result, S.Count_Query, R.Inconsistent_Response, CL.Success, Label);
         Forget;
      end Bad_Count;
   begin
      Count_Control (1, 0, CL.Device_Partition_Failed);
      S.Partition_Equally (Owner, Root, 4, Result);
      Expect (Result, S.Count_Query, R.Runtime_Failure, CL.Device_Partition_Failed, "count query failure");
      Ledger ("N:r[4230,4,0]!-18", "count query failure");
      Count_Control (1, 0, CL.Invalid_Device_Partition_Count);
      S.Partition_By_Counts (Owner, Root, [3, 1], Result);
      Expect (Result, S.Count_Query, R.Runtime_Failure, CL.Invalid_Device_Partition_Count, "partition count");
      Ledger ("N:r[4231,3,1,0,0]!-68", "partition count");
      Bad_Count (2, 0, "unwritten count");
      Bad_Count (3, 0, "zero count");
      Bad_Count (3, 3, "more than the units allow");
      Bad_Count (3, 9, "above the maximum");
      Bad_Count (3, CL.UInt'Last - 1, "huge count");
      Count_Control (3, 1, 0);
      S.Partition_By_Counts (Owner, Root, [3, 1], Result);
      Expect (Result, S.Count_Query, R.Inconsistent_Response, CL.Success, "truncated count");
      Forget;
      Require (Creating_Calls = Before and then not S.Is_Open (Owner), "no creating call");
      --  The count grows between the calls: the runtime refuses the small array.
      S.Partition_Equally (Owner, Root, 4, Result);
      Expect (Result, S.Creation, R.Runtime_Failure, CL.Invalid_Value, "count grew between calls");
      Ledger ("N:r[4230,4,0]>1 C:r[4230,4,0]!-30", "count grew between calls");
      Require (not S.Is_Open (Owner), "nothing owned");
      Done;
   end Count_Anomalies;

   procedure Fewer_Devices is
   begin
      declare
         Owner : S.Sub_Devices;
         Result : S.Partition_Result;
      begin
         Create_Control (9, 0);
         S.Partition_Equally (Owner, Root, 2, Result);
         Created (Result, "consistent shorter reply");
         Require (S.Length (Owner) = 3, "own exactly the returned count");
         Forget;
      end;
      Ledger ("R:s0 R:s1 R:s2", "release exactly the returned identities");
      declare
         Owner : S.Sub_Devices;
         Result : S.Partition_Result;
      begin
         S.Partition_By_Counts (Owner, Root, [3, 1], Result);
         End_Window;
         Expect (Result, S.Creation, R.Inconsistent_Response, CL.Success, "truncated by-counts reply");
         Require (not S.Is_Open (Owner), "nothing owned");
      end;
      Ledger ("N:r[4231,3,1,0,0]>2 C:r[4231,3,1,0,0]>s3", "no release");
      Done (Abandoned => 1);
   end Fewer_Devices;

   procedure Contradictory_Replies is
      --  Each defective reply acquires two references which nothing may release.
      procedure One (Mode : CL.UInt; Code : CL.Int; Label : String) is
      begin
         declare
            Owner : S.Sub_Devices;
            Result : S.Partition_Result;
         begin
            Create_Control (Mode, Code);
            S.Partition_Equally (Owner, Root, 4, Result);
            Expect (Result, S.Creation, R.Inconsistent_Response, Code, Label);
            Require (not S.Is_Open (Owner) and then S.Length (Owner) = 0, Label & ": nothing owned");
         end;
         Ledger ("N:r[4230,4,0]>2 C:r[4230,4,0]>s0,s1", Label & ": no release");
         Done (Abandoned => 2);
      end One;
   begin
      One (2, CL.Out_Of_Host_Memory, "identities with an error");
      One (3, CL.Success, "zero returned count");
      One (4, CL.Success, "count above capacity");
      One (5, CL.Success, "null identity");
      One (6, CL.Success, "duplicate identity");
      One (7, CL.Success, "parent returned as a sub-device");
      One (8, CL.Success, "unwritten returned count");
      declare
         Owner : S.Sub_Devices;
         Result : S.Partition_Result;
      begin
         Create_Control (11, 0);
         S.Partition_Equally (Owner, Root, 2, Result);
         Expect (Result, S.Creation, R.Inconsistent_Response, CL.Success, "identity beyond the count");
      end;
      Ledger ("N:r[4230,2,0]>4 C:r[4230,2,0]>s0,s1,s2", "no release");
      Done (Abandoned => 3);
      declare
         Owner : S.Sub_Devices;
         Result : S.Partition_Result;
      begin
         Create_Control (1, CL.Device_Partition_Failed);
         S.Partition_Equally (Owner, Root, 4, Result);
         Expect (Result, S.Creation, R.Runtime_Failure, CL.Device_Partition_Failed, "clean failure");
         Require (not S.Is_Open (Owner), "nothing owned");
      end;
      Ledger ("N:r[4230,4,0]>2 C:r[4230,4,0]!-18", "clean failure");
      Done;
   end Contradictory_Replies;

   --  Release, retention and lifetime ---------------------------------------

   procedure Partial_Release is
      Owner : S.Sub_Devices;
      Result : S.Partition_Result;
      Outcome : R.Outcome;
   begin
      S.Partition_Equally (Owner, Root, 2, Result);
      Created (Result, "four sub-devices");
      Forget;
      Refuse_Release (1, 1, CL.Out_Of_Resources);
      Refuse_Release (3, 2, CL.Out_Of_Host_Memory);
      S.Close (Owner, Outcome);
      Is_Native (Outcome, R.Runtime_Failure, CL.Out_Of_Resources, "first failed release");
      Ledger ("R:s0 R:s1!-5 R:s2 R:s3!-6", "every reference attempted");
      Require (S.Is_Open (Owner) and then S.Length (Owner) = 4 and then S.Held_References (Owner) = 2,
               "two references remain");
      Require (S.Borrow (Owner, 1) = Invalid and then S.Borrow (Owner, 3) = Invalid,
               "released references are not borrowable");
      Require (Number (Native (S.Borrow (Owner, 2))) = 1 and then Number (Native (S.Borrow (Owner, 4))) = 3,
               "held references keep their positions");
      declare
         Held : constant DD.Device_List := S.Borrow_All (Owner);
      begin
         Require (Held'Length = 2 and then Number (Native (Held (1))) = 1
                    and then Number (Native (Held (2))) = 3, "held identities in order");
      end;
      S.Partition_Equally (Owner, Root, 2, Result);
      Expect (Result, S.Request, R.Invalid_Argument, "owner with cleanup debt");
      S.Close (Owner, Outcome);
      Is_Native (Outcome, R.Runtime_Failure, CL.Out_Of_Host_Memory, "exact retry");
      Ledger ("R:s1 R:s3!-6", "retry only what remains");
      Require (S.Held_References (Owner) = 1, "one reference remains");
      S.Close (Owner, Outcome);
      Is_Outcome (Outcome, R.Success, "final retry");
      Ledger ("R:s3", "last reference");
      Require (not S.Is_Open (Owner) and then S.Length (Owner) = 0, "closed");
      Done;
   end Partial_Release;

   procedure Finalization is
      Result : S.Partition_Result;
   begin
      declare
         Owner : S.Sub_Devices;
      begin
         S.Partition_Equally (Owner, Root, 4, Result);
         Created (Result, "finalized owner");
         Forget;
      end;
      Ledger ("R:s0 R:s1", "finalization releases");
      declare
         Owner : S.Sub_Devices;
      begin
         S.Partition_Equally (Owner, Root, 4, Result);
         Created (Result, "owner with a refused release");
         Forget;
         Refuse_Release (2, 1, CL.Out_Of_Resources);
      end;
      Ledger ("R:s2!-5 R:s3", "finalization makes one pass");
      Done (Abandoned => 1);
      begin
         declare
            Owner : S.Sub_Devices;
         begin
            S.Partition_By_Counts (Owner, Root, [3, 1], Result);
            Created (Result, "owner unwound by an exception");
            Forget;
            raise Deliberate;
         end;
      exception
         when Deliberate => Ledger ("R:s0 R:s1", "unwinding releases");
      end;
      Done;
   end Finalization;

   procedure Explicit_Retain is
   begin
      declare
         Keeper : S.Sub_Devices;
         Outcome : R.Outcome;
      begin
         declare
            Owner : S.Sub_Devices;
            Result : S.Partition_Result;
         begin
            S.Partition_Equally (Owner, Root, 4, Result);
            Created (Result, "creator");
            Forget;
            S.Retain (Keeper, S.Borrow (Owner, 2), Outcome);
            End_Window;
            Is_Outcome (Outcome, R.Success, "retain a sub-device");
            Ledger ("T:s1", "one retain");
            Require (S.Length (Keeper) = 1 and then S.Held_References (Keeper) = 1
                       and then S.Borrow (Keeper, 1) = S.Borrow (Owner, 2), "same identity");
            Require (DD.Reference_Count (S.Borrow (Keeper, 1)).Value = 2, "two references");
         end;
         Ledger ("R:s0 R:s1", "creator releases only its own references");
         Require (DD.Compute_Units (S.Borrow (Keeper, 1)).Value = 4, "retained device outlives its creator");
         Refuse_Release (1, 1, CL.Out_Of_Resources);
         S.Close (Keeper, Outcome);
         Is_Native (Outcome, R.Runtime_Failure, CL.Out_Of_Resources, "refused release of a retain");
         Require (S.Held_References (Keeper) = 1, "retained reference kept");
         Forget;
      end;
      Ledger ("R:s1", "finalization releases the retained reference");
      Done;
   end Explicit_Retain;

   procedure Refused_Retain is
      Owner, Keeper : S.Sub_Devices;
      Result : S.Partition_Result;
      Outcome : R.Outcome;
      Before : Interfaces.C.unsigned_long;
   begin
      S.Retain (Keeper, Invalid, Outcome);
      Is_Outcome (Outcome, R.Invalid_Argument, "retain an invalid identity");
      S.Retain (Keeper, Root, Outcome);
      Is_Outcome (Outcome, R.Invalid_Argument, "retain a root device");
      Ledger ("", "root devices are never retained");
      S.Partition_Equally (Owner, Root, 4, Result);
      Created (Result, "creator");
      Forget;
      Query_Fault (CL.Device_Parent_Device, 1, -33);
      S.Retain (Keeper, S.Borrow (Owner, 1), Outcome);
      Is_Native (Outcome, R.Runtime_Failure, -33, "parent query before retain");
      Query_Fault (CL.Device_Parent_Device, 0, 0);
      Refuse_Retain (CL.Out_Of_Host_Memory);
      S.Retain (Keeper, S.Borrow (Owner, 1), Outcome);
      Is_Native (Outcome, R.Runtime_Failure, CL.Out_Of_Host_Memory, "refused retain");
      Require (not S.Is_Open (Keeper), "refused retain owns nothing");
      Fail_Allocation (2);
      S.Retain (Keeper, S.Borrow (Owner, 1), Outcome);
      Is_Outcome (Outcome, R.Resource_Limit, "retain storage");
      Before := Native_Calls;
      S.Retain (Owner, S.Borrow (Owner, 1), Outcome);
      Is_Outcome (Outcome, R.Invalid_Argument, "retain into an open owner");
      Require (Native_Calls = Before, "open owner makes no call");
      Ledger ("T:s0!-6", "only the refused retain reached the runtime");
      S.Close (Owner, Outcome);
      Is_Outcome (Outcome, R.Success, "close");
      Forget;
      Done;
   end Refused_Retain;

   procedure Nested_Partitions is
      Result : S.Partition_Result;
   begin
      declare
         Parents, Children : S.Sub_Devices;
         Outcome : R.Outcome;
      begin
         S.Partition_Equally (Parents, Root, 4, Result);
         Created (Result, "parents");
         Forget;
         S.Partition_Equally (Children, S.Borrow (Parents, 1), 2, Result);
         Created (Result, "children");
         Ledger ("N:s0[4230,2,0]>2 C:s0[4230,2,0]>s2,s3", "partition a sub-device");
         Require (DD.Parent (S.Borrow (Children, 1)).Value.Parent = S.Borrow (Parents, 1), "immediate parent");
         Require (DD.Reference_Count (S.Borrow (Parents, 1)).Value = 1, "no parent reference is taken");
         S.Close (Parents, Outcome);
         Is_Outcome (Outcome, R.Success, "close parents first");
         Ledger ("R:s0 R:s1", "parents release only their own");
         Require (DD.Compute_Units (S.Borrow (Children, 2)).Value = 2, "child remains usable");
         S.Close (Children, Outcome);
         Is_Outcome (Outcome, R.Success, "close children");
         Ledger ("R:s2 R:s3", "children release their own");
      end;
      Done;
      declare
         Parents : S.Sub_Devices;
         Children : S.Sub_Devices;
      begin
         S.Partition_Equally (Parents, Root, 4, Result);
         Created (Result, "parents");
         S.Partition_Equally (Children, S.Borrow (Parents, 2), 2, Result);
         Created (Result, "children");
         Forget;
      end;
      Ledger ("R:s2 R:s3 R:s0 R:s1", "reverse declaration order");
      Done;
   end Nested_Partitions;

   procedure Attached_Objects is
      Context : C.Context;
      Queue : Q.Command_Queue;
      Outcome : R.Outcome;
      Result : S.Partition_Result;
   begin
      declare
         Owner : S.Sub_Devices;
      begin
         S.Partition_Equally (Owner, Root, 4, Result);
         Created (Result, "context devices");
         Forget;
         C.Create (Context, Platform, S.Borrow_All (Owner), Outcome);
         Is_Outcome (Outcome, R.Success, "context on sub-devices");
         Q.Create (Queue, Context, S.Borrow (Owner, 1), (others => <>), Q.Legacy, Outcome);
         Is_Outcome (Outcome, R.Success, "queue on a sub-device");
         Ledger ("+c0[s0,s1] +q0:s0", "context and queue");
      end;
      Ledger ("R:s0 R:s1", "originating owner released");
      Require (Live_Devices = 2, "attached sub-devices remain");
      declare
         Associated : constant DD.Lists.Result := C.Associated_Devices (Context);
         Selected : constant Q.Device_Identities.Result := Q.Associated_Device (Queue);
      begin
         Require (Associated.Kind = R.Success and then Associated.Length = 2
                    and then Number (Native (Associated.Value (2))) = 1, "context still reports them");
         Require (Selected.Kind = R.Success and then Selected.Value = Associated.Value (1),
                  "queue device identity");
         Require (DD.Compute_Units (Associated.Value (1)).Value = 4, "attached sub-device queried");
      end;
      Q.Close (Queue, Outcome);
      Is_Outcome (Outcome, R.Success, "queue close");
      C.Close (Context, Outcome);
      Is_Outcome (Outcome, R.Success, "context close");
      Ledger ("-q0 -c0", "attachments released");
      Require (Live_Devices = 0, "sub-devices deleted with their last attachment");
      Done;
   end Attached_Objects;

   --  Both tasks meet inside each native partition call, where the model
   --  requires distinct count storage, output arrays and property lists.
   procedure Concurrent_Requests is
      function Image (Value : CL.UInt) return String is
         Text : constant String := Value'Image;
      begin
         return Text (Text'First + 1 .. Text'Last);
      end Image;

      protected Failures is
         procedure Note;
         function Count return Natural;
      private
         Total : Natural := 0;
      end Failures;
      protected body Failures is
         procedure Note is
         begin
            Total := Total + 1;
         end Note;
         function Count return Natural is (Total);
      end Failures;
   begin
      Arm (3);
      declare
         task type Worker (By_Counts : Boolean);
         task body Worker is
            Owner : S.Sub_Devices;
            Result : S.Partition_Result;
            Outcome : R.Outcome;
            List : constant String := (if By_Counts then "[4231,3,1,0,0]" else "[4230,4,0]");
         begin
            if By_Counts then
               S.Partition_By_Counts (Owner, Root, [3, 1], Result);
            else
               S.Partition_Equally (Owner, Root, 4, Result);
            end if;
            Created (Result, "concurrent partition");
            declare
               First : constant String := Image (Number (Native (S.Borrow (Owner, 1))));
               Second : constant String := Image (Number (Native (S.Borrow (Owner, 2))));
            begin
               S.Close (Owner, Outcome);
               Is_Outcome (Outcome, R.Success, "concurrent close");
               Ledger ("N:r" & List & ">2 C:r" & List & ">s" & First & ",s" & Second
                         & " R:s" & First & " R:s" & Second, "independent request");
            end;
         exception
            when others => Failures.Note;
         end Worker;
         Equal : Worker (By_Counts => False);
         Counted : Worker (By_Counts => True);
      begin
         null;
      end;
      Require (Failures.Count = 0, "concurrent requests failed");
      Done;
   end Concurrent_Requests;

begin
   Forget;
   Root_Queries;
   Unknown_Values;
   Malformed_Lists;
   Changing_Lengths;
   Query_Errors;
   Equal_Partition;
   Count_Partition;
   Affinity_Partition;
   Invalid_Requests;
   Capability_Rejection;
   Resource_Limits;
   Allocation_Failures;
   Count_Anomalies;
   Fewer_Devices;
   Contradictory_Replies;
   Partial_Release;
   Finalization;
   Explicit_Retain;
   Refused_Retain;
   Nested_Partitions;
   Attached_Objects;
   Concurrent_Requests;
   Totals;
   Ada.Text_IO.Put_Line ("PASS: deterministic device partitioning:" & Processed'Image & " scenario accounts");
end Partitioning_Mock;
