--  SPDX-License-Identifier: Apache-2.0
with Ada.Text_IO;
with Interfaces.C;
with OpenCL.Buffers;
with OpenCL.Contexts;
with OpenCL.Discovery.Borrowing;
with OpenCL.Discovery.Platforms;
with OpenCL.Kernels.Argument_Info;
with OpenCL.Programs;
with OpenCL.Raw;
with OpenCL.Results;

procedure Kernel_Argument_Info_Mock is
   package A renames OpenCL.Kernels.Argument_Info;
   package B renames OpenCL.Buffers;
   package C renames OpenCL.Contexts;
   package CL renames OpenCL.Raw;
   package D renames OpenCL.Discovery;
   package K renames OpenCL.Kernels;
   package P renames OpenCL.Programs;
   package R renames OpenCL.Results;
   subtype Unsigned is Interfaces.C.unsigned;
   use type CL.Int, CL.UInt, CL.Mem, D.Count, K.Binding_Kind, R.Outcome_Kind, Unsigned,
            A.Address_Info, A.Access_Info, CL.Kernel_Arg_Type_Qualifier;

   function Device return CL.Device_ID with Import, Convention => C, External_Name => "a_device";
   function Refs (M : CL.Mem) return Unsigned with Import, Convention => C, External_Name => "a_refs";
   function Mem_Releases (M : CL.Mem) return Unsigned with Import, Convention => C, External_Name => "a_mem_releases";
   function Calls (ID : CL.Kernel) return Unsigned with Import, Convention => C, External_Name => "a_calls";
   function Releases (ID : CL.Kernel) return Unsigned with Import, Convention => C, External_Name => "a_releases";
   function Kernel_Refs (ID : CL.Kernel) return Unsigned with Import, Convention => C, External_Name => "a_kernel_refs";
   function Slot_Buffer (ID : CL.Kernel; Index : CL.UInt) return CL.Mem
     with Import, Convention => C, External_Name => "a_slot_buffer";
   procedure Count (ID : CL.Kernel; N : CL.UInt) with Import, Convention => C, External_Name => "a_count";
   procedure Done with Import, Convention => C, External_Name => "a_done";
   procedure Expect
     (ID : CL.Kernel; Kind : Unsigned; Index : CL.UInt; Size : CL.Size_T; Alignment : Unsigned := 0;
      Bits : D.Byte_Count := 0; Memory : CL.Mem := CL.Null_Mem; Code : CL.Int := CL.Success;
      Clear : Unsigned := 0; Overlap : Unsigned := 0)
     with Import, Convention => C, External_Name => "a_expect";

   Dev : constant D.Device := D.Borrowing.View (Device);
   Plat : constant D.Platform := D.Platforms.Enumerate.Value (1);
   Passed : Natural := 0;

   procedure Check (Valid : Boolean; Label : String) is
   begin
      if not Valid then
         Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, Label);
         raise Program_Error with Label;
      end if;
      Passed := Passed + 1;
   end Check;

   procedure OK (Result : R.Outcome; Label : String) is
   begin
      Check (Result.Kind = R.Success, Label);
   end OK;

   procedure Setup (ID : CL.Kernel; Index, Test : CL.UInt; Bits : CL.ULong := 0)
     with Import, Convention => C, External_Name => "arg_setup";
   function Reads return CL.UInt with Import, Convention => C, External_Name => "arg_reads";
   function Fills return CL.UInt with Import, Convention => C, External_Name => "arg_fills";
   function Count_Calls return CL.UInt with Import, Convention => C, External_Name => "arg_counts";

   Context : C.Context;
   Program : P.Program;
   Owner : K.Kernel;
   Buffer : B.Buffer;
   ID : CL.Kernel;
   Result : R.Outcome;
   Bind : K.Assignment_Result;
   subtype Mask is CL.Kernel_Arg_Type_Qualifier;
   High : constant Mask := 16#8000_0001_0000_0008#;
   Exact : constant D.Limits := (Max_Information_Bytes => 9, others => <>);
   Small : constant D.Limits := (Max_Information_Bytes => 8, others => <>);
   Twice : constant D.Limits := (Max_Attempts => 2, others => <>);

   procedure Failure (Kind : R.Outcome_Kind; Status : R.Runtime_Status;
                      Expected : R.Failure_Kind; Label : String; Code : CL.Int := 0) is
   begin
      Check (Kind = Expected and then Status.Present = (Code /= 0) and then
             (Code = 0 or else Status.Code = Code), Label);
      Check (A.Is_Unavailable (Kind, Status) = (Code = -19), "unavailable classification");
   end Failure;

   procedure Text_Failure (Test : CL.UInt; Expected : R.Failure_Kind; Label : String;
                           Code : CL.Int := 0; Budget : D.Limits := D.Default_Limits) is
   begin
      Setup (ID, 1, Test);
      declare
         Reply : constant R.Strings.Result := A.Argument_Name (Owner, 1, Budget);
      begin
         Failure (Reply.Kind, Reply.Status, Expected, Label, Code);
         Check (Reply.Length = 0, "no partial string");
      end;
   end Text_Failure;

   procedure Fixed_Failure (Test : CL.UInt; Expected : R.Failure_Kind; Label : String;
                            Code : CL.Int := 0; Budget : D.Limits := D.Default_Limits) is
   begin
      Setup (ID, 1, Test);
      declare
         Reply : constant A.Qualifiers.Result := A.Type_Qualifiers (Owner, 1, Budget);
      begin
         Failure (Reply.Kind, Reply.Status, Expected, Label, Code);
      end;
   end Fixed_Failure;

   procedure Invalid (Index : CL.UInt) is
   begin
      Setup (ID, Index, 0);
      Check (A.Argument_Type_Name (Owner, Index).Kind = R.Invalid_Argument and then
             A.Access_Qualifier (Owner, Index).Kind = R.Invalid_Argument and then Reads = 0, "invalid index");
   end Invalid;

   procedure Test_Flags (Bits : Mask) is
   begin
      Setup (ID, 1, 0, CL.ULong (Bits));
      declare
         Info : constant A.Type_Info := A.Type_Qualifiers (Owner, 1, Small).Value;
      begin
         Check (Info.Native = Bits and then Info.Unknown_Bits = Bits - Bits mod 8, "complete mask");
         Check (Info.Is_Const = (Bits mod 2 = 1) and then Info.Is_Restrict = (Bits / 2 mod 2 = 1)
                and then Info.Is_Volatile = (Bits / 4 mod 2 = 1), "flag decoding");
      end;
   end Test_Flags;
begin
   C.Create (Context, Plat, [Dev], Result);
   OK (Result, "context");
   P.Create_From_Source (Program, Context, "fixture", Result);
   OK (Result, "program");
   K.Create (Owner, Program, "zero", Result);
   OK (Result, "kernel");
   ID := K.Borrow (Owner);
   Invalid (0);
   Count (ID, 2);
   Invalid (2);
   Invalid (CL.UInt'Last);
   Count (ID, CL.UInt'Last);
   Setup (ID, CL.UInt'Last - 1, 0);
   Check (A.Argument_Name (Owner, CL.UInt'Last - 1).Value = "field_42", "full index");
   Count (ID, 2);
   Check (K.Number_Of_Assigned_Arguments (Owner).Value = 0 and then Calls (ID) = 0, "initial state");
   B.Create (Buffer, Context, 257, B.Read_Write, Result);
   OK (Result, "buffer");
   Expect (ID, 2, 0, 8, 8, Memory => B.Borrow (Buffer));
   K.Set_Argument (Owner, 0, Buffer, Bind);
   OK (Bind.Assignment, "binding");
   Setup (ID, 0, 0);
   Check (A.Argument_Name (Owner, 0, Exact).Value = "field_42", "exact name");
   Check (A.Argument_Type_Name (Owner, 0).Value = "struct Pixel *", "exact type");
   for I in 0 .. 3 loop
      Setup (ID, 1, 0, CL.ULong (16#119B# + I));
      Check (A.Address_Qualifier (Owner, 1).Value =
               (A.Address_Space'Val (I), CL.Kernel_Arg_Address_Qualifier (16#119B# + I)), "address decoding");
      Setup (ID, 1, 0, CL.ULong (16#11A0# + I));
      Check (A.Access_Qualifier (Owner, 1).Value =
               (A.Access_Mode'Val (I), CL.Kernel_Arg_Access_Qualifier (16#11A0# + I)), "access decoding");
   end loop;
   Setup (ID, 1, 0, 16#FFFF_1234#);
   Check (A.Address_Qualifier (Owner, 1).Value = (A.Unknown_Address, 16#FFFF_1234#), "unknown address");
   Check (A.Access_Qualifier (Owner, 1).Value = (A.Unknown_Access, 16#FFFF_1234#), "unknown access");
   for I in Mask range 0 .. 7 loop
      Test_Flags (I);
      Test_Flags (I or High);
   end loop;
   Test_Flags (Mask'Last);
   Setup (ID, 1, 10);
   Check (A.Argument_Name (Owner, 1).Value = "", "NUL only");
   Setup (ID, 1, 11);
   Check (A.Argument_Name (Owner, 1).Value = "x", "one byte");
   Setup (ID, 1, 14);
   Check (A.Argument_Name (Owner, 1).Value = "field_42" and then Fills = 2, "confirmed growth");
   Setup (ID, 1, 15);
   Check (A.Argument_Type_Name (Owner, 1).Value = "struct Pixel *" and then Fills = 2, "confirm shrink");
   Text_Failure (16, R.Retry_Exhausted, "retry bound", -30, Twice);
   Check (Fills = 2, "attempt count");
   Text_Failure (17, R.Runtime_Failure, "stable invalid value", -30);
   Text_Failure (0, R.Resource_Limit, "string budget", Budget => Small);
   Check (Fills = 0, "no over-budget fill");
   Text_Failure (14, R.Resource_Limit, "growth budget", -30, Small);
   Text_Failure (12, R.Resource_Limit, "size_t last");
   Text_Failure (13, R.Resource_Limit, "wide size");
   Fixed_Failure (0, R.Resource_Limit, "word budget", Budget => (Max_Information_Bytes => 7, others => <>));
   Check (Reads = 0, "no over-budget word");
   Fixed_Failure (0, R.Resource_Limit, "count budget", Budget => (Max_Information_Bytes => 3, others => <>));
   Check (Count_Calls = 0, "no over-budget count");
   Text_Failure (5, R.Inconsistent_Response, "no probe size");
   for Test in CL.UInt range 18 .. 24 loop
      Text_Failure (Test, R.Inconsistent_Response, "malformed text" & Test'Image);
   end loop;
   for Test in CL.UInt range 5 .. 9 loop
      Fixed_Failure (Test, R.Inconsistent_Response, "malformed word" & Test'Image);
   end loop;
   Fixed_Failure (25, R.Inconsistent_Response, "partial word");
   Fixed_Failure (30, R.Runtime_Failure, "count status", -771);
   Check (Reads = 0, "failed count");
   Fixed_Failure (31, R.Inconsistent_Response, "unwritten count");
   Fixed_Failure (32, R.Inconsistent_Response, "no count size");
   Fixed_Failure (33, R.Runtime_Failure, "second count status", -48);
   Text_Failure (1, R.Runtime_Failure, "unavailable at probe", -19);
   Text_Failure (4, R.Runtime_Failure, "unavailable at fill", -19);
   Text_Failure (3, R.Runtime_Failure, "fill status", -733);
   Fixed_Failure (1, R.Runtime_Failure, "unavailable word", -19);
   Fixed_Failure (2, R.Runtime_Failure, "native index status", -49);
   Fixed_Failure (3, R.Runtime_Failure, "confirmation status", -733);
   Check (not A.Is_Unavailable (R.Invalid_Argument, (True, -19)), "classification requires failure");
   Setup (ID, 1, 0);
   Check (K.Argument_State (Owner, 0).Value.Kind = K.Buffer and then
          K.Argument_State (Owner, 1).Value.Kind = K.Unset and then
          K.Number_Of_Assigned_Arguments (Owner).Value = 1 and then not K.Arguments_Ready (Owner).Value
          and then not K.Has_Pending_Cleanup (Owner), "managed state preserved");
   Check (Calls (ID) = 1 and then Slot_Buffer (ID, 0) = B.Borrow (Buffer) and then
          Refs (B.Borrow (Buffer)) = 2 and then Mem_Releases (B.Borrow (Buffer)) = 0 and then
          Kernel_Refs (ID) = 1 and then Releases (ID) = 0, "native state preserved");
   Expect (ID, 1, 1, 4, 4, Bits => 42);
   K.Set_Argument (Owner, 1, CL.Int'(42), Bind);
   OK (Bind.Assignment, "assignment after unavailable");
   Fixed_Failure (1, R.Runtime_Failure, "ready but unavailable", -19);
   Check (K.Arguments_Ready (Owner).Value and then Calls (ID) = 2, "readiness preserved");
   K.Close (Owner, Result);
   OK (Result, "close");
   Invalid (0);
   Check (Count_Calls = 0 and then Releases (ID) = 1, "closed locally");
   B.Close (Buffer, Result);
   OK (Result, "close buffer");
   P.Close (Program, Result);
   OK (Result, "close program");
   C.Close (Context, Result);
   OK (Result, "close context");
   Done;
   Ada.Text_IO.Put_Line ("PASS: kernel argument metadata checks:" & Passed'Image);
end Kernel_Argument_Info_Mock;
