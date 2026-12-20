--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Text_IO;
with Version_Comparison_Cases;
with Interfaces.C;
with OpenCL.Discovery.Platforms;
with OpenCL.Discovery.Devices;
with OpenCL.Raw;
with OpenCL.Results;
with Discovery_Capability_Cases;
with System;

procedure Discovery_Mock is
   package H renames OpenCL.Discovery;
   package P renames H.Platforms;
   package D renames H.Devices;
   package R renames OpenCL.Results;
   package CL renames OpenCL.Raw;
   package C renames Interfaces.C;
   use type R.Outcome_Kind, R.Runtime_Status, CL.Int, CL.ULong, H.Native_Size;
   use type CL.Device_Type, H.Count, H.Byte_Count, H.Platform, H.Device, D.Device_Type, D.Work_Item_List;
   use type P.Platform_List, D.Device_List;

   Platforms : constant C.int := 0;
   Devices : constant C.int := 1;
   Platform_Info : constant C.int := 2;
   Device_Info : constant C.int := 3;
   Omit_Last : constant C.int := 1;
   Null_Last : constant C.int := 2;
   Overlap : constant C.int := 3;
   Omit_First : constant C.int := 4;
   Omit_Count : constant C.int := 5;
   Error_Code : constant CL.Int := -5;
   U32 : constant H.Native_Size := CL.UInt'Object_Size / System.Storage_Unit;
   U64 : constant H.Native_Size := CL.ULong'Object_Size / System.Storage_Unit;
   Word : constant H.Native_Size := H.Native_Size'Object_Size / System.Storage_Unit;
   Name_Selector : constant CL.ULong := CL.ULong (CL.Platform_Name);
   Device_Name_Selector : constant CL.ULong := CL.ULong (CL.Device_Name);
   Units_Selector : constant CL.ULong := CL.ULong (CL.Device_Max_Compute_Units);
   Dimensions_Selector : constant CL.ULong := CL.ULong (CL.Device_Max_Work_Item_Dimensions);
   Sizes_Selector : constant CL.ULong := CL.ULong (CL.Device_Max_Work_Item_Sizes);
   All_Mask : constant CL.ULong := CL.ULong (CL.Device_Type_All);
   Pair_Mask : constant CL.ULong := CL.ULong (CL.Device_Type_CPU or CL.Device_Type_GPU);

   procedure Push (Op : C.int; Selector : CL.ULong; Capacity : H.Native_Size;
                   Code : CL.Int; Reported, Value : CL.ULong; Flag, Identity : C.int;
                   Round : C.unsigned)
     with Import, Convention => C, External_Name => "discovery_mock_push";
   procedure Finish with Import, Convention => C, External_Name => "discovery_mock_finish";
   procedure Begin_Overlap with Import, Convention => C, External_Name => "discovery_mock_begin_overlap";
   procedure End_Overlap with Import, Convention => C, External_Name => "discovery_mock_end_overlap";

   subtype Identity_Index is C.int range 0 .. 3;
   type Identity_List is array (Positive range <>) of Identity_Index;

   function Packed (Order : Identity_List) return CL.ULong is
      Value : CL.ULong := 0;
   begin
      for Index in reverse Order'Range loop
         Value := 4 * Value + CL.ULong (Order (Index));
      end loop;
      return Value;
   end Packed;

   Default_Order : constant CL.ULong := Packed ([0, 1, 2, 3]);
   use type C.int;

   procedure Step (Op : C.int; Selector : CL.ULong := 0; Capacity : H.Native_Size := 0;
                   Reported, Value : CL.ULong := 0; Code : CL.Int := CL.Success; Flag : C.int := 0;
                   Identity : Identity_Index := 0; Order : CL.ULong := Default_Order;
                   Round : C.unsigned := 0) is
   begin
      Push (Op, Selector, Capacity, Code, Reported,
            (if Op in Platforms | Devices then Order else Value), Flag,
            (if Op = Platforms then -1 else Identity), Round);
   end Step;

   Passed : Natural := 0;
   procedure Check (Condition : Boolean; Label : String) is
   begin
      if not Condition then
         raise Program_Error with Label;
      end if;
   end Check;

   procedure Pass (Condition : Boolean; Label : String) is
   begin
      Check (Condition, Label);
      Finish;
      Passed := Passed + 1;
      Ada.Text_IO.Put_Line ("PASS: " & Label);
   end Pass;

   function Status_Is (Status : R.Runtime_Status; Code : CL.Int) return Boolean is
     (Status = (Present => True, Code => Code));

   procedure Start_Lists is
   begin
      Step (Platforms, Reported => 1);
      Step (Platforms, Capacity => 1, Reported => 1);
      Step (Devices, All_Mask, Reported => 1);
      Step (Devices, All_Mask, 1, Reported => 1);
   end Start_Lists;

   procedure Platform_Cases is
      procedure Expect (Kind : R.Outcome_Kind; Label : String;
                        Code : R.Runtime_Status := (Present => False);
                        Budget : H.Limits := H.Default_Limits; Length : Natural := 0) is
         Result : constant P.Lists.Result := P.Enumerate (Budget);
         Invalid : H.Platform;
      begin
         Pass (Result.Kind = Kind and then Result.Length = Length and then Result.Status = Code
               and then (Kind /= R.Success or else
                 (Result.Value'First = 1 and then Result.Value (1) /= Invalid)), Label);
      end Expect;
   begin
      Step (Platforms, Reported => 2);
      Step (Platforms, Capacity => 2, Reported => 2);
      Expect (R.Success, "platform enumeration", Length => 2);
      Step (Platforms);
      Expect (R.No_Platforms, "platform successful zero count");
      Step (Platforms, Code => CL.Platform_Not_Found_KHR);
      Expect (R.No_Platforms, "platform ICD status", (True, CL.Platform_Not_Found_KHR));
      Step (Platforms, Reported => 1);
      Step (Platforms, Capacity => 1, Reported => 3);
      Step (Platforms, Capacity => 3, Reported => 2);
      Expect (R.Success, "platform growth then shrink", Length => 2);
      Step (Platforms, Reported => 2);
      Step (Platforms, Capacity => 2);
      Expect (R.No_Platforms, "platform shrink to zero");
      Step (Platforms, Reported => 1);
      for Capacity in H.Native_Size range 1 .. 3 loop
         Step (Platforms, Capacity => Capacity, Reported => CL.ULong (Capacity + 1));
      end loop;
      Expect (R.Retry_Exhausted, "platform default attempt exhaustion");
      Step (Platforms, Reported => 1);
      Step (Platforms, Capacity => 1, Reported => 2);
      Expect (R.Retry_Exhausted, "platform one-attempt budget", Budget => (Max_Attempts => 1, others => <>));
      Step (Platforms, Reported => 1);
      Step (Platforms, Capacity => 1, Reported => 1, Flag => Null_Last);
      Expect (R.Inconsistent_Response, "null platform handle");
      Step (Platforms, Reported => 5_000);
      Expect (R.Resource_Limit, "platform default count bound");
      Step (Platforms, Reported => 1);
      Step (Platforms, Capacity => 1, Reported => 2);
      Expect (R.Resource_Limit, "platform growth exceeds limit", Budget => (Max_Platforms => 1, others => <>));
      Step (Platforms, Reported => CL.ULong (Natural'Last));
      Expect (R.Resource_Limit, "platform allocation arithmetic bound",
              Budget => (Max_Platforms => Natural'Last, others => <>));
      Step (Platforms, Code => Error_Code);
      Expect (R.Runtime_Failure, "platform count failure", (True, Error_Code));
      Step (Platforms, Reported => 1);
      Step (Platforms, Capacity => 1, Code => CL.Invalid_Value);
      Expect (R.Runtime_Failure, "platform fill failure without retry", (True, CL.Invalid_Value));
      Step (Platforms, Flag => Omit_Count);
      Expect (R.Resource_Limit, "unwritten platform probe count fails closed");
   end Platform_Cases;

   procedure Device_Cases (Platform : H.Platform) is
      procedure Expect (Kind : R.Outcome_Kind; Label : String;
                        Code : R.Runtime_Status := (Present => False);
                        Budget : H.Limits := H.Default_Limits; Length : Natural := 0) is
         Result : constant D.Lists.Result := D.Enumerate (Platform, D.CPU or D.GPU, Budget);
      begin
         Pass (Result.Kind = Kind and then Result.Length = Length and then Result.Status = Code
               and then (Kind /= R.Success or else Result.Value'First = 1), Label);
      end Expect;
      Invalid : H.Platform;
   begin
      Step (Devices, Pair_Mask, Reported => 2);
      Step (Devices, Pair_Mask, 2, Reported => 2);
      Expect (R.Success, "combined device filter and enumeration", Length => 2);
      Step (Devices, Pair_Mask);
      Expect (R.No_Matching_Devices, "device successful zero count");
      Step (Devices, Pair_Mask, Code => CL.Device_Not_Found);
      Expect (R.No_Matching_Devices, "device not-found status", (True, CL.Device_Not_Found));
      Step (Devices, Pair_Mask, Reported => 1);
      Step (Devices, Pair_Mask, 1, Reported => 3);
      Step (Devices, Pair_Mask, 3, Reported => 2);
      Expect (R.Success, "device growth then shrink", Length => 2);
      Step (Devices, Pair_Mask, Reported => 1);
      Step (Devices, Pair_Mask, 1, Code => CL.Device_Not_Found);
      Expect (R.No_Matching_Devices, "device disappears at fill", (True, CL.Device_Not_Found));
      Step (Devices, Pair_Mask, Reported => 1);
      for Capacity in H.Native_Size range 1 .. 3 loop
         Step (Devices, Pair_Mask, Capacity, Reported => CL.ULong (Capacity + 1));
      end loop;
      Expect (R.Retry_Exhausted, "device default attempt exhaustion");
      Step (Devices, Pair_Mask, Reported => 2);
      Step (Devices, Pair_Mask, 2, Reported => 2, Flag => Omit_Last);
      Expect (R.Inconsistent_Response, "device unwritten handle slot");
      Step (Devices, Pair_Mask, Reported => 2);
      Expect (R.Resource_Limit, "device caller count bound", Budget => (Max_Devices => 1, others => <>));
      Step (Devices, Pair_Mask, Reported => 1);
      Step (Devices, Pair_Mask, 1, Code => CL.Invalid_Platform);
      Expect (R.Runtime_Failure, "device fill failure without retry", (True, CL.Invalid_Platform));
      Step (Devices, Pair_Mask, Reported => 1);
      Step (Devices, Pair_Mask, 1, Reported => 1, Flag => Omit_Count);
      Expect (R.Resource_Limit, "unwritten device fill count fails closed");
      Pass (D.Enumerate (Platform, 0).Kind = R.Invalid_Argument, "zero device filter rejected locally");
      Pass (D.Enumerate (Platform, 32).Kind = R.Invalid_Argument, "unknown filter rejected locally");
      Pass (D.Enumerate (Invalid).Kind = R.Invalid_Argument, "invalid platform rejected locally");
   end Device_Cases;

   procedure String_Cases (Platform : H.Platform; Device : H.Device) is
      procedure Expect (Kind : R.Outcome_Kind; Label : String; Value : String := "";
                        Status : R.Runtime_Status := (Present => False);
                        Budget : H.Limits := H.Default_Limits) is
         Result : constant H.Strings.Result := P.Name (Platform, Budget);
      begin
         Pass (Result.Kind = Kind and then Result.Status = Status
               and then (if Kind = R.Success then Result.Value = Value and Result.Value'First = 1
                         else Result.Length = 0), Label);
      end Expect;
      Invalid : H.Platform;
   begin
      Step (Platform_Info, Name_Selector, Reported => 4);
      Step (Platform_Info, Name_Selector, 4, 4);
      Expect (R.Success, "validated string", "Ada");
      Step (Device_Info, CL.ULong (CL.Driver_Version), Reported => 1);
      Step (Device_Info, CL.ULong (CL.Driver_Version), 1, 1, 1);
      declare
         Value : constant H.Strings.Result := D.Driver_Version (Device);
      begin
         Pass (Value.Kind = R.Success and then Value.Value = "", "empty device string");
      end;
      Step (Platform_Info, Name_Selector, Reported => 4);
      Step (Platform_Info, Name_Selector, 4, 4, 2);
      Expect (R.Inconsistent_Response, "missing NUL");
      Step (Platform_Info, Name_Selector, Reported => 4);
      Step (Platform_Info, Name_Selector, 4, 4, 3);
      Expect (R.Inconsistent_Response, "premature NUL");
      Step (Platform_Info, Name_Selector, Reported => 4);
      Step (Platform_Info, Name_Selector, 4, 4, Flag => Omit_Last);
      Expect (R.Inconsistent_Response, "unwritten NUL");
      Step (Platform_Info, Name_Selector, Reported => 4);
      Step (Platform_Info, Name_Selector, 4, 4, Flag => Omit_First);
      Expect (R.Inconsistent_Response, "unwritten string prefix byte");
      Step (Platform_Info, Name_Selector);
      Expect (R.Inconsistent_Response, "zero probed string size");
      Step (Platform_Info, Name_Selector, Reported => 4);
      Step (Platform_Info, Name_Selector, 4);
      Expect (R.Inconsistent_Response, "zero filled string size");
      Step (Platform_Info, Name_Selector, Reported => 3);
      Step (Platform_Info, Name_Selector, 3, 4);
      Expect (R.Inconsistent_Response, "successful string overreports capacity");
      Step (Platform_Info, Name_Selector, Reported => 5);
      Step (Platform_Info, Name_Selector, 5, 3, 4);
      Step (Platform_Info, Name_Selector, 3, 3, 4);
      Expect (R.Success, "string shrinks", "CL");
      Step (Platform_Info, Name_Selector, Reported => 5);
      Step (Platform_Info, Name_Selector, 5, 3, 4, Flag => Omit_Last);
      Step (Platform_Info, Name_Selector, 3, 3, 4, Flag => Omit_Last);
      Expect (R.Inconsistent_Response, "shrunk string with unwritten NUL rejected on exact fill");
      Step (Platform_Info, Name_Selector, Reported => 5);
      Step (Platform_Info, Name_Selector, 5, 3, 4);
      Expect (R.Retry_Exhausted, "string shrink needs a confirmation attempt",
              Budget => (Max_Attempts => 1, others => <>));
      Step (Platform_Info, Name_Selector, Reported => 1);
      Step (Platform_Info, Name_Selector, 1, Code => CL.Invalid_Value);
      Step (Platform_Info, Name_Selector, Reported => 4);
      Step (Platform_Info, Name_Selector, 4, 4);
      Expect (R.Success, "confirmed string growth", "Ada");
      Step (Platform_Info, Name_Selector, Reported => 1);
      for Capacity in H.Native_Size range 1 .. 3 loop
         Step (Platform_Info, Name_Selector, Capacity, Code => CL.Invalid_Value);
         Step (Platform_Info, Name_Selector, Reported => CL.ULong (Capacity + 1));
      end loop;
      Expect (R.Retry_Exhausted, "string growth exhausts retries", Status => (True, CL.Invalid_Value));
      Step (Platform_Info, Name_Selector, Reported => 1);
      Step (Platform_Info, Name_Selector, 1, Code => CL.Invalid_Value);
      Step (Platform_Info, Name_Selector, Reported => 1);
      Expect (R.Runtime_Failure, "invalid value without growth", Status => (True, CL.Invalid_Value));
      Step (Platform_Info, Name_Selector, Reported => 1);
      Step (Platform_Info, Name_Selector, 1, Code => CL.Invalid_Value);
      Step (Platform_Info, Name_Selector, Code => Error_Code);
      Expect (R.Runtime_Failure, "failed re-probe preserves fill status", Status => (True, CL.Invalid_Value));
      Step (Platform_Info, Name_Selector, Reported => 1);
      Step (Platform_Info, Name_Selector, 1, Code => Error_Code);
      Expect (R.Runtime_Failure, "unrelated fill failure without retry", Status => (True, Error_Code));
      Step (Platform_Info, Name_Selector, Code => Error_Code);
      Expect (R.Runtime_Failure, "string probe failure", Status => (True, Error_Code));
      Step (Platform_Info, Name_Selector, Reported => 4);
      Expect (R.Resource_Limit, "information byte budget", Budget => (Max_Information_Bytes => 3, others => <>));
      Step (Platform_Info, Name_Selector, Reported => CL.ULong (H.Native_Size'Last));
      Expect (R.Resource_Limit, "string native-size representability bound",
              Budget => (Max_Information_Bytes => H.Native_Size'Last, others => <>));
      Step (Platform_Info, Name_Selector, Reported => 1);
      Step (Platform_Info, Name_Selector, 1, Code => CL.Invalid_Value);
      Step (Platform_Info, Name_Selector, Reported => 5);
      Expect (R.Resource_Limit, "confirmed string growth exceeds byte budget",
              Status => (True, CL.Invalid_Value), Budget => (Max_Information_Bytes => 4, others => <>));
      Pass (P.Name (Invalid).Kind = R.Invalid_Argument, "invalid platform text rejected locally");
   end String_Cases;

   procedure Scalar_Cases (Device : H.Device) is
      Invalid : H.Device;
   begin
      Step (Device_Info, CL.ULong (CL.Device_Type_Info), U64, CL.ULong (U64), 16#8000_0000_0000_0002#);
      declare
         Value : constant D.Types.Result := D.Kind (Device);
      begin
         Pass (Value.Kind = R.Success and then Value.Value = 16#8000_0000_0000_0002#, "full-width device type");
      end;
      Step (Device_Info, CL.ULong (CL.Device_Vendor_ID), U32, CL.ULong (U32), 16#FFFF_FFFF#);
      declare
         Value : constant D.Counts.Result := D.Vendor_ID (Device);
      begin
         Pass (Value.Kind = R.Success and then Value.Value = H.Count'Last, "full-width uint");
      end;
      Step (Device_Info, CL.ULong (CL.Device_Global_Mem_Size), U64, CL.ULong (U64), CL.ULong'Last);
      declare
         Value : constant D.Bytes.Result := D.Global_Memory_Size (Device);
      begin
         Pass (Value.Kind = R.Success and then Value.Value = H.Byte_Count'Last, "full-width ulong");
      end;
      Step (Device_Info, CL.ULong (CL.Device_Max_Work_Group_Size), Word, CL.ULong (Word),
            CL.ULong (H.Native_Size'Last));
      declare
         Value : constant D.Sizes.Result := D.Max_Work_Group_Size (Device);
      begin
         Pass (Value.Kind = R.Success and then Value.Value = H.Native_Size'Last, "full-width native size_t");
      end;
      for Index in CL.ULong range 0 .. 1 loop
         Step (Device_Info, CL.ULong (CL.Device_Available), U32, CL.ULong (U32), Index);
         declare
            Value : constant D.Availability.Result := D.Available (Device);
         begin
            Pass (Value.Kind = R.Success and then Value.Value = (Index = 1), "Boolean conversion" & Index'Image);
         end;
      end loop;
      Step (Device_Info, CL.ULong (CL.Device_Available), U32, CL.ULong (U32), 2);
      Pass (D.Available (Device).Kind = R.Inconsistent_Response, "invalid cl_bool");
      Step (Device_Info, CL.ULong (CL.Device_Max_Compute_Units), U32, 2, 10);
      Pass (D.Compute_Units (Device).Kind = R.Inconsistent_Response, "short scalar byte count");
      Step (Device_Info, CL.ULong (CL.Device_Max_Compute_Units), U32, 9, 10);
      Pass (D.Compute_Units (Device).Kind = R.Inconsistent_Response, "oversized scalar byte count");
      Step (Device_Info, CL.ULong (CL.Device_Max_Compute_Units), U32, Code => CL.Invalid_Value);
      declare
         Value : constant D.Counts.Result := D.Compute_Units (Device);
      begin
         Pass (Value.Kind = R.Runtime_Failure and then Status_Is (Value.Status, CL.Invalid_Value),
               "scalar failure without retry");
      end;
      Pass (D.Compute_Units (Device, (Max_Information_Bytes => 0, others => <>)).Kind = R.Resource_Limit,
            "scalar byte limit without OpenCL call");
      Pass (D.Available (Invalid).Kind = R.Invalid_Argument, "invalid device scalar rejected locally");
   end Scalar_Cases;

   procedure Array_Cases (Device : H.Device) is
      procedure Shape (Count : CL.ULong) is
      begin
         Step (Device_Info, CL.ULong (CL.Device_Max_Work_Item_Dimensions), U32, CL.ULong (U32), Count);
      end Shape;
      procedure Probe (Bytes : H.Native_Size) is
      begin
         Step (Device_Info, Sizes_Selector, Reported => CL.ULong (Bytes));
      end Probe;
      procedure Fill (Capacity, Written : H.Native_Size; Value : CL.ULong := 42;
                      Code : CL.Int := CL.Success; Flag : C.int := 0) is
      begin
         Step (Device_Info, Sizes_Selector, Capacity, CL.ULong (Written), Value, Code, Flag);
      end Fill;
      procedure Expect (Kind : R.Outcome_Kind; Label : String; Length : Natural := 0;
                        Status : R.Runtime_Status := (Present => False);
                        Budget : H.Limits := H.Default_Limits) is
         Result : constant D.Work_Items.Result := D.Max_Work_Item_Sizes (Device, Budget);
      begin
         Pass (Result.Kind = Kind and then Result.Length = Length and then Result.Status = Status
               and then (Kind /= R.Success or else (Result.Value'First = 1
                 and then Result.Value = [for Index in 1 .. Length => H.Native_Size (41 + Index)])), Label);
      end Expect;
      Invalid : H.Device;
   begin
      for Length in H.Native_Size range 1 .. 4 loop
         Shape (CL.ULong (Length));
         Probe (Length * Word);
         Fill (Length * Word, Length * Word);
         Expect (R.Success, "native contiguous array length" & Length'Image, Natural (Length));
      end loop;
      Shape (1);
      Probe (Word);
      Fill (Word, Word, CL.ULong (H.Native_Size'Last));
      declare
         Value : constant D.Work_Items.Result := D.Max_Work_Item_Sizes (Device);
      begin
         Pass (Value.Kind = R.Success and then Value.Value (1) = H.Native_Size'Last,
               "full-width native array element");
      end;
      Shape (0);
      Expect (R.Inconsistent_Response, "zero dimensions rejected");
      Shape (2);
      Probe (Word + 1);
      Expect (R.Inconsistent_Response, "unaligned probed array byte count");
      Shape (2);
      Probe (2 * Word);
      Fill (2 * Word, Word + 1);
      Expect (R.Inconsistent_Response, "unaligned filled array byte count");
      Shape (2);
      Probe (Word);
      Shape (2);
      Expect (R.Inconsistent_Response, "array length disagrees with stable dimension count");
      Shape (1);
      Probe (Word);
      Fill (Word, 2 * Word);
      Expect (R.Inconsistent_Response, "successful array overreports capacity");
      Shape (2);
      Probe (2 * Word);
      Fill (2 * Word, 2 * Word, Flag => Omit_Last);
      Expect (R.Inconsistent_Response, "unwritten array element");
      Shape (2);
      Probe (2 * Word);
      Fill (2 * Word, Word);
      Shape (1);
      Shape (1);
      Probe (Word);
      Fill (Word, Word);
      Expect (R.Success, "confirmed dimension shrink", 1);
      Shape (1);
      Probe (Word);
      Fill (Word, 0, Code => CL.Invalid_Value);
      Probe (3 * Word);
      Shape (3);
      Probe (3 * Word);
      Fill (3 * Word, 3 * Word);
      Expect (R.Success, "confirmed array growth", 3);
      for Length in H.Native_Size range 1 .. 3 loop
         Shape (CL.ULong (Length));
         Probe (Length * Word);
         Fill (Length * Word, 0, Code => CL.Invalid_Value);
         Probe ((Length + 1) * Word);
      end loop;
      Expect (R.Retry_Exhausted, "array growth exhausts retries", Status => (True, CL.Invalid_Value));
      for Attempt in 1 .. 3 loop
         Shape (1);
         Probe (2 * Word);
         Shape (2);
      end loop;
      Expect (R.Retry_Exhausted, "persistent dimension changes exhaust retries");
      Shape (2);
      Expect (R.Resource_Limit, "dimension count exceeds byte budget before probing",
              Budget => (Max_Information_Bytes => Word, others => <>));
      Shape (CL.ULong (H.Count'Last));
      Expect (R.Resource_Limit, "dimension allocation arithmetic bound",
              Budget => (Max_Information_Bytes => H.Native_Size'Last, others => <>));
      Shape (1);
      Probe (H.Native_Size'Last - (Word - 1));
      Expect (R.Resource_Limit, "array byte representability bound",
              Budget => (Max_Information_Bytes => H.Native_Size'Last, others => <>));
      Shape (1);
      Probe (Word);
      Fill (Word, 0, Code => Error_Code);
      Expect (R.Runtime_Failure, "array failure without retry", Status => (True, Error_Code));
      Pass (D.Max_Work_Item_Sizes (Invalid).Kind = R.Invalid_Argument, "invalid device array rejected locally");
   end Array_Cases;

   procedure Concurrent_Cases is
      task type Caller (Good : Boolean) is
         entry Result (Passed : out Boolean);
      end Caller;
      task body Caller is
         OK : Boolean := False;
      begin
         begin
            if Good then
               Step (Platforms, Reported => 1, Flag => Overlap);
               Step (Platforms, Capacity => 1, Reported => 1);
               Step (Platform_Info, Name_Selector, Reported => 4, Flag => Overlap);
               Step (Platform_Info, Name_Selector, 4, 4);
               declare
                  List : constant P.Lists.Result := P.Enumerate;
                  Text : constant H.Strings.Result := P.Name (List.Value (1));
               begin
                  OK := List.Kind = R.Success and then List.Length = 1 and then not List.Status.Present
                    and then Text.Kind = R.Success and then Text.Value = "Ada";
               end;
            else
               Step (Platforms, Reported => 2, Flag => Overlap);
               Step (Platforms, Capacity => 2, Reported => 2);
               Step (Platform_Info, Name_Selector, Code => Error_Code, Flag => Overlap);
               declare
                  List : constant P.Lists.Result := P.Enumerate;
                  Text : constant H.Strings.Result := P.Name (List.Value (1));
               begin
                  OK := List.Kind = R.Success and List.Length = 2 and not List.Status.Present
                    and Text.Kind = R.Runtime_Failure and Status_Is (Text.Status, Error_Code);
               end;
            end if;
            Finish;
         exception
            when others => OK := False;
         end;
         accept Result (Passed : out Boolean) do
            Passed := OK;
         end Result;
      end Caller;
   begin
      Begin_Overlap;
      declare
         First : Caller (True);
         Second : Caller (False);
         A, B : Boolean;
      begin
         First.Result (A);
         Second.Result (B);
         Pass (A, "overlapping success caller retained its own results");
         Pass (B, "overlapping error caller retained its own results and status");
      end;
      End_Overlap;
   end Concurrent_Cases;

   procedure Concurrent_Fills (First_Platform, Second_Platform : H.Platform;
                               First_Device, Second_Device : H.Device) is
      type Case_Kind is (Platform_Text, Device_Text, Scalar, Work_Items, Runtime_Status, Limits, Retries);
      type Outcomes is array (Case_Kind) of Boolean;

      task type Caller (First : Boolean) is
         entry Result (Checks : out Outcomes);
      end Caller;

      task body Caller is
         Platform : constant H.Platform := (if First then First_Platform else Second_Platform);
         Device : constant H.Device := (if First then First_Device else Second_Device);
         Platform_ID : constant Identity_Index := (if First then 2 else 0);
         Device_ID : constant Identity_Index := (if First then 3 else 2);
         Platform_Name : constant String := (if First then "platform two" else "platform zero");
         Device_Name : constant String := (if First then "device three" else "device two");
         Platform_Value : constant CL.ULong := (if First then 5 else 6);
         Device_Value : constant CL.ULong := (if First then 7 else 8);
         Platform_Bytes : constant H.Native_Size := Platform_Name'Length + 1;
         Device_Bytes : constant H.Native_Size := Device_Name'Length + 1;
         Units : constant CL.ULong := (if First then 19 else 73);
         Dimensions : constant H.Native_Size := (if First then 2 else 3);
         Array_Bytes : constant H.Native_Size := Dimensions * Word;
         Base : constant H.Native_Size := (if First then 16 else 128);
         Error : constant CL.Int := (if First then Error_Code else CL.Invalid_Device);
         Budget : constant H.Limits := (Max_Information_Bytes => (if First then 16 else 24),
                                        Max_Attempts => (if First then 1 else 2), others => <>);
         OK : Outcomes := [others => False];
      begin
         Step (Platform_Info, Name_Selector, Reported => CL.ULong (Platform_Bytes), Identity => Platform_ID);
         Step (Platform_Info, Name_Selector, Platform_Bytes, CL.ULong (Platform_Bytes), Platform_Value,
               Identity => Platform_ID, Round => 1);
         Step (Device_Info, Device_Name_Selector, Reported => CL.ULong (Device_Bytes), Identity => Device_ID);
         Step (Device_Info, Device_Name_Selector, Device_Bytes, CL.ULong (Device_Bytes), Device_Value,
               Identity => Device_ID, Round => 2);
         Step (Device_Info, Units_Selector, U32, CL.ULong (U32), Units, Identity => Device_ID, Round => 3);
         Step (Device_Info, Dimensions_Selector, U32, CL.ULong (U32), CL.ULong (Dimensions), Identity => Device_ID);
         Step (Device_Info, Sizes_Selector, Reported => CL.ULong (Array_Bytes), Identity => Device_ID);
         Step (Device_Info, Sizes_Selector, Array_Bytes, CL.ULong (Array_Bytes), CL.ULong (Base),
               Identity => Device_ID, Round => 4);
         Step (Device_Info, Units_Selector, U32, Code => Error, Identity => Device_ID, Round => 5);
         --  The same 17-byte requirement exceeds only the first caller's cap.
         Step (Platform_Info, Name_Selector, Reported => 17, Flag => Overlap, Identity => Platform_ID);
         if not First then
            Step (Platform_Info, Name_Selector, 17, 17, 11, Identity => Platform_ID);
         end if;
         --  Both fills fail and confirm growth within their byte budget, but
         --  only the second caller has a remaining attempt.
         Step (Device_Info, Device_Name_Selector, Reported => 1, Identity => Device_ID);
         Step (Device_Info, Device_Name_Selector, 1, Code => CL.Invalid_Value, Identity => Device_ID, Round => 6);
         Step (Device_Info, Device_Name_Selector, Reported => CL.ULong (Device_Bytes), Identity => Device_ID);
         if not First then
            Step (Device_Info, Device_Name_Selector, Device_Bytes, CL.ULong (Device_Bytes), Device_Value,
                  Identity => Device_ID);
         end if;

         declare
            Platform_Result : constant H.Strings.Result := P.Name (Platform, Budget);
            Device_Result : constant H.Strings.Result := D.Name (Device, Budget);
            Units_Result : constant D.Counts.Result := D.Compute_Units (Device, Budget);
            Sizes_Result : constant D.Work_Items.Result := D.Max_Work_Item_Sizes (Device, Budget);
            Runtime_Error : constant D.Counts.Result := D.Compute_Units (Device, Budget);
            Limited_Result : constant H.Strings.Result := P.Name (Platform, Budget);
            Retry_Result : constant H.Strings.Result := D.Name (Device, Budget);
         begin
            OK (Platform_Text) := Platform_Result.Kind = R.Success and then not Platform_Result.Status.Present
              and then Platform_Result.Length = Platform_Name'Length and then Platform_Result.Value = Platform_Name;
            OK (Device_Text) := Device_Result.Kind = R.Success and then not Device_Result.Status.Present
              and then Device_Result.Length = Device_Name'Length and then Device_Result.Value = Device_Name;
            OK (Scalar) := Units_Result.Kind = R.Success and then not Units_Result.Status.Present
              and then Units_Result.Value = H.Count (Units);
            OK (Work_Items) := Sizes_Result.Kind = R.Success and then not Sizes_Result.Status.Present
              and then Sizes_Result.Length = Natural (Dimensions) and then Sizes_Result.Value =
                [for Index in 1 .. Natural (Dimensions) => Base + H.Native_Size (Index) - 1];
            OK (Runtime_Status) := Runtime_Error.Kind = R.Runtime_Failure
              and then Status_Is (Runtime_Error.Status, Error);
            OK (Limits) := not Limited_Result.Status.Present and then
              (if First then Limited_Result.Kind = R.Resource_Limit and then Limited_Result.Length = 0
               else Limited_Result.Kind = R.Success and then Limited_Result.Length = 16
                 and then Limited_Result.Value = "0123456789abcdef");
            OK (Retries) :=
              (if First then Retry_Result.Kind = R.Retry_Exhausted and then Retry_Result.Length = 0
                 and then Status_Is (Retry_Result.Status, CL.Invalid_Value)
               else Retry_Result.Kind = R.Success and then not Retry_Result.Status.Present
                 and then Retry_Result.Length = Device_Name'Length and then Retry_Result.Value = Device_Name);
         end;
         Finish;
         accept Result (Checks : out Outcomes) do
            Checks := OK;
         end Result;
      end Caller;
   begin
      Begin_Overlap;
      declare
         First : Caller (True);
         Second : Caller (False);
         A, B : Outcomes;
      begin
         First.Result (A);
         Second.Result (B);
         for Kind in Case_Kind loop
            Pass (A (Kind) and then B (Kind), "multi-identity concurrent " & Kind'Image);
         end loop;
      end;
      End_Overlap;
   end Concurrent_Fills;

   procedure Multi_Identity_Cases is
      function Platform_Handles (Order : Identity_List) return P.Lists.Result is
         Count : constant CL.ULong := Order'Length;
      begin
         Step (Platforms, Reported => Count);
         Step (Platforms, Capacity => H.Native_Size (Count), Reported => Count, Order => Packed (Order));
         return P.Enumerate;
      end Platform_Handles;

      function Device_Handles (Platform : H.Platform; Identity : Identity_Index;
                               Order : Identity_List) return D.Lists.Result is
         Count : constant CL.ULong := Order'Length;
      begin
         Step (Devices, All_Mask, Reported => Count, Identity => Identity);
         Step (Devices, All_Mask, H.Native_Size (Count), Count, Identity => Identity, Order => Packed (Order));
         return D.Enumerate (Platform);
      end Device_Handles;

      function Text_Matches (Result : H.Strings.Result; Expected : String) return Boolean is
        (Result.Kind = R.Success and then Result.Length = Expected'Length and then Result.Value = Expected);

      procedure Platform_Text (Item : H.Platform; ID : Identity_Index; Value : CL.ULong; Expected : String) is
         Bytes : constant H.Native_Size := Expected'Length + 1;
      begin
         Step (Platform_Info, Name_Selector, Reported => CL.ULong (Bytes), Identity => ID);
         Step (Platform_Info, Name_Selector, Bytes, CL.ULong (Bytes), Value, Identity => ID);
         Pass (Text_Matches (P.Name (Item), Expected), "forwarded platform identity: " & Expected);
      end Platform_Text;

      procedure Device_Text (Item : H.Device; ID : Identity_Index; Value : CL.ULong; Expected : String) is
         Bytes : constant H.Native_Size := Expected'Length + 1;
      begin
         Step (Device_Info, Device_Name_Selector, Reported => CL.ULong (Bytes), Identity => ID);
         Step (Device_Info, Device_Name_Selector, Bytes, CL.ULong (Bytes), Value, Identity => ID);
         Pass (Text_Matches (D.Name (Item), Expected), "forwarded device identity: " & Expected);
      end Device_Text;

      P0 : constant P.Lists.Result := Platform_Handles ([0]);
      P2 : constant P.Lists.Result := Platform_Handles ([2]);
      Both : constant P.Lists.Result := Platform_Handles ([2, 0]);
   begin
      Pass (P0.Kind = R.Success and then P2.Kind = R.Success and then P0.Value /= P2.Value
            and then Both.Kind = R.Success and then Both.Value = [P2.Value (1), P0.Value (1)],
            "platform enumeration preserves distinct identities in order");
      Platform_Text (Both.Value (1), 2, 5, "platform two");
      Platform_Text (Both.Value (2), 0, 6, "platform zero");
      declare
         D0 : constant D.Lists.Result := Device_Handles (Both.Value (2), 0, [0]);
         D1 : constant D.Lists.Result := Device_Handles (Both.Value (1), 2, [1]);
         D2 : constant D.Lists.Result := Device_Handles (Both.Value (2), 0, [2]);
         D3 : constant D.Lists.Result := Device_Handles (Both.Value (1), 2, [3]);
         On_Two : constant D.Lists.Result := Device_Handles (Both.Value (1), 2, [3, 1]);
         On_Zero : constant D.Lists.Result := Device_Handles (Both.Value (2), 0, [2, 0]);
      begin
         Check (D0.Kind = R.Success and then D1.Kind = R.Success and then D2.Kind = R.Success
                and then D3.Kind = R.Success, "singleton device references");
         declare
            Reference : constant D.Device_List := [D0.Value (1), D1.Value (1), D2.Value (1), D3.Value (1)];
         begin
            Pass ((for all I in Reference'Range =>
                    (for all J in I + 1 .. Reference'Last => Reference (I) /= Reference (J)))
                  and then On_Two.Kind = R.Success and then On_Two.Value = [Reference (4), Reference (2)]
                  and then On_Zero.Kind = R.Success and then On_Zero.Value = [Reference (3), Reference (1)],
                  "device enumeration preserves distinct platform-specific identities in order");
         end;
         Device_Text (On_Two.Value (1), 3, 7, "device three");
         Device_Text (On_Two.Value (2), 1, 9, "device one");
         Device_Text (On_Zero.Value (1), 2, 8, "device two");
         Device_Text (On_Zero.Value (2), 0, 10, "device zero");
         Concurrent_Fills (Both.Value (1), Both.Value (2), On_Two.Value (1), On_Zero.Value (1));
      end;
   end Multi_Identity_Cases;
   R1_Only : constant Boolean := Ada.Command_Line.Argument_Count = 1
     and then Ada.Command_Line.Argument (1) = "--r1";
begin
   if not R1_Only then
      Platform_Cases;
   end if;
   Start_Lists;
   declare
      Platform : constant P.Lists.Result := P.Enumerate;
      Device : constant D.Lists.Result := D.Enumerate (Platform.Value (1));
   begin
      Check (Device.Kind = R.Success and then Device.Length = 1, "setup device");
      Finish;
      if not R1_Only then
         Device_Cases (Platform.Value (1));
         String_Cases (Platform.Value (1), Device.Value (1));
         Scalar_Cases (Device.Value (1));
         Array_Cases (Device.Value (1));
         Multi_Identity_Cases;
         Concurrent_Cases;
      end if;
      Version_Comparison_Cases;
      Discovery_Capability_Cases (Platform.Value (1), Device.Value (1), R1_Only);
   end;
   if not R1_Only then
      Ada.Text_IO.Put_Line ("PASS:" & Passed'Image & " deterministic typed discovery scenarios");
   end if;
end Discovery_Mock;