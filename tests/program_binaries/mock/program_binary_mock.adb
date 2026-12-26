--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with Ada.Unchecked_Conversion;
with Ada.Unchecked_Deallocation;
with Interfaces.C;
with OpenCL.Buffers;
with OpenCL.Contexts;
with OpenCL.Discovery.Borrowing;
with OpenCL.Discovery.Devices;
with OpenCL.Kernels;
with OpenCL.Programs.Binaries;
with OpenCL.Raw;
with OpenCL.Results;
with System;
with System.Storage_Elements;

procedure Program_Binary_Mock is
   package T renames Interfaces.C;
   package B renames OpenCL.Buffers;
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package V renames D.Borrowing;
   package DD renames D.Devices;
   package K renames OpenCL.Kernels;
   package P renames OpenCL.Programs;
   package PB renames OpenCL.Programs.Binaries;
   package CL renames OpenCL.Raw;
   package R renames OpenCL.Results;
   use type T.unsigned, T.size_t, T.int, CL.Program, CL.Int, CL.Program_Binary_Type, B.Byte, B.Byte_Array,
            R.Outcome_Kind, PB.Binary_Class, PB.Export_State, PB.Creation_State, D.Device, P.Build_State;

   function Platform return CL.Platform_ID with Import, Convention => C, External_Name => "pb_platform";
   function View_Platform is new Ada.Unchecked_Conversion (CL.Platform_ID, D.Platform);
   function Dev (Index : T.unsigned) return CL.Device_ID
     with Import, Convention => C, External_Name => "pb_device";
   function Bogus is new Ada.Unchecked_Conversion (System.Address, CL.Device_ID);

   type Category is (Create, Release, Sizes, Binaries, Kind_Of, Context_Info, Device_Info, Build) with Convention => C;
   --  Keep the literals in step with the fixture ledger.
   function Calls (Item : Category) return T.unsigned with Import, Convention => C, External_Name => "pb_calls";
   function Refs (ID : CL.Program) return T.unsigned
     with Import, Convention => C, External_Name => "pb_program_refs";
   function Attachments (ID : CL.Context) return T.unsigned
     with Import, Convention => C, External_Name => "pb_attachments";
   function Last_Program return CL.Program with Import, Convention => C, External_Name => "pb_last_program";

   type Knob is (Size_Reply, Size_Skip, Size_Change, Order_Change, Fill_Mode, Fill_Fail, Query_Fail, Release_Fail,
                 Build_Fail, Type_Reply, Size_Zero, Count_Change, Fill_Change) with Convention => C;
   procedure Set (ID : CL.Program; Item : Knob; Value : T.unsigned)
     with Import, Convention => C, External_Name => "pb_knob";
   procedure Context_Fail (Mode : T.unsigned) with Import, Convention => C, External_Name => "pb_context_fail";
   procedure Set_Type (ID : CL.Program; Value : CL.Program_Binary_Type)
     with Import, Convention => C, External_Name => "pb_type";
   procedure Order (ID : CL.Program; Count : T.unsigned; First, Second, Third : CL.Device_ID)
     with Import, Convention => C, External_Name => "pb_order";
   procedure Native_Binary (ID : CL.Program; Slot : T.unsigned; Bytes : System.Address; Length : T.size_t)
     with Import, Convention => C, External_Name => "pb_binary";
   procedure Claim (ID : CL.Program; Slot : T.unsigned; Length : T.size_t)
     with Import, Convention => C, External_Name => "pb_claim";
   procedure Expect (Parent : CL.Context; Device : CL.Device_ID; Bytes : System.Address; Length : T.size_t;
                     Handle, Write_Code : T.int; Code : CL.Int; Write_Status : T.int; Status : CL.Int)
     with Import, Convention => C, External_Name => "pb_expect_create";
   procedure Refuse_Next_Release with Import, Convention => C, External_Name => "pb_refuse_release";
   procedure Done with Import, Convention => C, External_Name => "pb_done";

   A : constant D.Device := V.View (Dev (0));
   M : constant D.Device := V.View (Dev (1));
   Z : constant D.Device := V.View (Dev (2));
   Unrelated : constant D.Device := V.View (Dev (3));
   Invalid : constant D.Device := V.View (Bogus (System.Storage_Elements.To_Address (16#DEAD#)));
   Null_Device : D.Device;

   --  Nonstandard lower bounds, embedded and trailing zero bytes, all values.
   Image_A : constant B.Byte_Array (7 .. 306) := [for I in 7 .. 306 => B.Byte ((I * 7) mod 256)];
   Image_Z : constant B.Byte_Array (-40 .. 39) :=
     [for I in -40 .. 39 => (if I mod 5 = 0 or else I = 39 then 0 else B.Byte ((I + 200) mod 256))];

   Scenarios : Natural := 0;

   procedure Check (Condition : Boolean; Label : String) is
   begin
      if not Condition then
         Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, "program binary mock assertion: " & Label);
         raise Program_Error with Label;
      end if;
   end Check;

   procedure Pass is
   begin
      Scenarios := Scenarios + 1;
   end Pass;

   function Same (Left : R.Runtime_Status; Present : Boolean; Code : CL.Int := 0) return Boolean is
     (Left.Present = Present and then (not Present or else Left.Code = Code));

   procedure Outcome (Actual : R.Outcome; Kind : R.Outcome_Kind; Label : String; Present : Boolean := False;
                      Code : CL.Int := 0) is
   begin
      Check (Actual.Kind = Kind, Label & ": outcome " & Actual.Kind'Image & " expected " & Kind'Image);
      Check (Same (Actual.Status, Present, Code), Label & ": native status");
   end Outcome;

   procedure New_Context (Parent : in out C.Context; Devices : DD.Device_List := [A, M, Z]) is
      Reply : R.Outcome;
   begin
      C.Create (Parent, View_Platform (Platform), Devices, Reply);
      Outcome (Reply, R.Success, "create context");
   end New_Context;

   procedure Close (Owner : in out P.Program) is
      Reply : R.Outcome;
   begin
      P.Close (Owner, Reply);
      Outcome (Reply, R.Success, "close program");
      Check (not P.Is_Open (Owner), "owner not cleared");
   end Close;

   procedure Close (Parent : in out C.Context) is
      Reply : R.Outcome;
   begin
      C.Close (Parent, Reply);
      Outcome (Reply, R.Success, "close context");
   end Close;

   --  A source program whose native order is Z, A, M; M has no binary.
   procedure Associated (Owner : in out P.Program; Parent : C.Context) is
      Reply : R.Outcome;
   begin
      P.Create_From_Source (Owner, Parent, "source", Reply);
      Outcome (Reply, R.Success, "create source");
      Order (P.Borrow (Owner), 3, Dev (2), Dev (0), Dev (1));
      Native_Binary (P.Borrow (Owner), 0, Image_Z'Address, Image_Z'Length);
      Native_Binary (P.Borrow (Owner), 1, Image_A'Address, Image_A'Length);
      Native_Binary (P.Borrow (Owner), 2, System.Null_Address, 0);
   end Associated;

   --  Export into a sentinel destination; verify bytes, padding and state.
   procedure Export_Is (Owner : P.Program; Device : D.Device; Expected : B.Byte_Array; Lower : Integer;
                        Label : String; Budget : PB.Binary_Limits := PB.Default_Binary_Limits) is
      Into : B.Byte_Array (Lower .. Lower + Expected'Length + 2) := [others => 16#A5#];
      Result : PB.Export_Result;
   begin
      begin
         PB.Export_Binary (Owner, Device, Into, Result, Budget);
      exception
         when others => Check (False, Label & ": export raised");
      end;
      Check (Result.State = PB.Exported, Label & ": state " & Result.State'Image & " " & Result.Outcome.Kind'Image);
      Outcome (Result.Outcome, R.Success, Label);
      Check (Result.Length = Expected'Length, Label & ": length");
      Check (Into (Lower .. Lower + Expected'Length - 1) = Expected, Label & ": exact bytes");
      Check ((for all I in Lower + Expected'Length .. Into'Last => Into (I) = 16#A5#), Label & ": padding");
   end Export_Is;

   procedure Export_Fails (Owner : P.Program; Device : D.Device; State : PB.Export_State; Kind : R.Outcome_Kind;
                           Label : String; Present : Boolean := False; Code : CL.Int := 0;
                           Budget : PB.Binary_Limits := PB.Default_Binary_Limits; Capacity : Natural := 600) is
      Into : B.Byte_Array (11 .. 10 + Capacity) := [others => 16#A5#];
      Result : PB.Export_Result;
   begin
      begin
         PB.Export_Binary (Owner, Device, Into, Result, Budget);
      exception
         when others => Check (False, Label & ": export raised");
      end;
      Check (Result.State = State, Label & ": state " & Result.State'Image & " " & Result.Outcome.Kind'Image);
      Outcome (Result.Outcome, Kind, Label, Present, Code);
      Check (Result.Length = 0, Label & ": length on failure");
      Check ((for all Byte of Into => Byte = 16#A5#), Label & ": destination written on failure");
   end Export_Fails;

   procedure Queries is
      Parent : C.Context;
      Owner, Closed : P.Program;
   begin
      New_Context (Parent);
      Associated (Owner, Parent);
      declare
         List : constant PB.Size_Lists.Result := PB.Binary_Sizes (Owner);
      begin
         Outcome ((List.Kind, List.Status), R.Success, "sizes");
         Check (List.Length = 3 and then List.Value (1).Device = Z and then List.Value (2).Device = A
                and then List.Value (3).Device = M, "native device order");
         Check (List.Value (1).Size = 80 and then List.Value (2).Size = 300 and then List.Value (3).Size = 0,
                "per-device sizes");
         Pass;
      end;
      declare
         One : constant PB.Sizes.Result := PB.Binary_Size (Owner, A);
         None : constant PB.Sizes.Result := PB.Binary_Size (Owner, M);
      begin
         Check (One.Kind = R.Success and then One.Value = 300, "selected size");
         Check (None.Kind = R.Success and then None.Value = 0, "unavailable size");
         Pass;
      end;
      Export_Is (Owner, A, Image_A, -100, "export A"); Pass;
      Export_Is (Owner, Z, Image_Z, 1_000, "export Z"); Pass;
      Export_Is (Owner, A, Image_A, Integer'First, "export at first index"); Pass;
      Export_Is (Owner, Z, Image_Z, Integer'Last - 82, "export at last index"); Pass;
      Export_Fails (Owner, M, PB.Binary_Unavailable, R.Success, "unavailable binary"); Pass;

      for Device of DD.Device_List'[Null_Device, Invalid, Unrelated] loop
         declare
            Size : constant PB.Sizes.Result := PB.Binary_Size (Owner, Device);
            Kind : constant PB.Binary_Types.Result := PB.Binary_Type (Owner, Device);
            Before : constant T.unsigned := Calls (Sizes) + Calls (Binaries) + Calls (Kind_Of);
         begin
            Check (Size.Kind = R.Invalid_Argument and then Same (Size.Status, False), "device size membership");
            Check (Kind.Kind = R.Invalid_Argument and then Same (Kind.Status, False), "device type membership");
            Export_Fails (Owner, Device, PB.Export_Rejected, R.Invalid_Argument, "device membership");
            Check (Calls (Sizes) + Calls (Binaries) + Calls (Kind_Of) = Before, "membership reached native");
            Pass;
         end;
      end loop;

      declare
         Size : constant PB.Sizes.Result := PB.Binary_Size (Closed, A);
         List : constant PB.Size_Lists.Result := PB.Binary_Sizes (Closed);
         Kind : constant PB.Binary_Types.Result := PB.Binary_Type (Closed, A);
      begin
         Check (Size.Kind = R.Invalid_Argument and then List.Kind = R.Invalid_Argument
                and then Kind.Kind = R.Invalid_Argument, "closed program queries");
         declare
            Before : constant T.unsigned := Calls (Device_Info);
         begin
            Export_Fails (Closed, A, PB.Export_Rejected, R.Invalid_Argument, "closed program export");
            Check (Calls (Device_Info) = Before, "closed export reached native");
         end;
         Pass;
      end;

      for Code in CL.Program_Binary_Type range 0 .. 5 loop
         declare
            Value : constant CL.Program_Binary_Type := (if Code = 5 then 16#F000_0001# else Code);
            Expected : constant PB.Binary_Class :=
              (case Value is
                  when 0 => PB.No_Binary, when 1 => PB.Compiled_Object, when 2 => PB.Library,
                  when 4 => PB.Executable, when others => PB.Unrecognized);
         begin
            Set_Type (P.Borrow (Owner), Value);
            declare
               Reply : constant PB.Binary_Types.Result := PB.Binary_Type (Owner, A);
            begin
               Check (Reply.Kind = R.Success and then Reply.Value.Code = Value
                      and then Reply.Value.Class = Expected, "binary type" & Value'Image);
               Pass;
            end;
         end;
      end loop;
      Set (P.Borrow (Owner), Type_Reply, 1);
      Check (PB.Binary_Type (Owner, A).Kind = R.Inconsistent_Response, "short binary type"); Pass;
      Close (Owner);
      declare
         Before : constant T.unsigned := Calls (Device_Info);
      begin
         Check (PB.Binary_Size (Owner, A).Kind = R.Invalid_Argument
                and then PB.Binary_Type (Owner, A).Kind = R.Invalid_Argument, "closed after use");
         Export_Fails (Owner, A, PB.Export_Rejected, R.Invalid_Argument, "export after close");
         Check (Calls (Device_Info) = Before, "closed program reached native");
         Pass;
      end;
      Close (Parent);
   end Queries;

   --  Each defect gets a fresh program so knobs never leak between scenarios.
   procedure Metadata is
      Parent : C.Context;

      procedure Case_Of (Item : Knob; Value : T.unsigned; State : PB.Export_State; Kind : R.Outcome_Kind;
                         Label : String; Present : Boolean := False; Code : CL.Int := 0) is
         Owner : P.Program;
      begin
         Associated (Owner, Parent);
         Set (P.Borrow (Owner), Item, Value);
         Export_Fails (Owner, A, State, Kind, Label, Present, Code);
         Pass;
      end Case_Of;
   begin
      New_Context (Parent);
      Case_Of (Size_Reply, 1, PB.Export_Query_Failed, R.Inconsistent_Response, "short size count");
      Case_Of (Size_Reply, 2, PB.Export_Query_Failed, R.Inconsistent_Response, "long size count");
      Case_Of (Size_Reply, 3, PB.Export_Query_Failed, R.Inconsistent_Response, "unwritten size count");
      Case_Of (Size_Skip, 1, PB.Export_Query_Failed, R.Inconsistent_Response, "unwritten first size");
      Case_Of (Size_Skip, 3, PB.Export_Query_Failed, R.Inconsistent_Response, "unwritten last size");
      Case_Of (Fill_Mode, 1, PB.Export_Query_Failed, R.Inconsistent_Response, "truncated binary");
      Case_Of (Fill_Mode, 2, PB.Export_Query_Failed, R.Inconsistent_Response, "bytes changed between fills");
      Case_Of (Fill_Mode, 3, PB.Export_Query_Failed, R.Inconsistent_Response, "short pointer count");
      Case_Of (Fill_Mode, 4, PB.Export_Query_Failed, R.Inconsistent_Response, "rewritten pointer slot");
      Case_Of (Fill_Mode, 5, PB.Export_Query_Failed, R.Inconsistent_Response, "unwritten pointer count");
      Case_Of (Fill_Fail, 1, PB.Export_Query_Failed, R.Runtime_Failure, "first fill status", True, -9003);
      Case_Of (Fill_Fail, 2, PB.Export_Query_Failed, R.Runtime_Failure, "second fill status", True, -9003);
      Case_Of (Query_Fail, 1, PB.Export_Query_Failed, R.Runtime_Failure, "device count status", True, -9101);
      Case_Of (Query_Fail, 2, PB.Export_Query_Failed, R.Runtime_Failure, "device list status", True, -9102);
      Case_Of (Query_Fail, 3, PB.Export_Query_Failed, R.Runtime_Failure, "size status", True, -9103);
      Case_Of (Size_Change, 99, PB.Export_Query_Failed, R.Retry_Exhausted, "sizes never settle");

      declare
         Owner : P.Program;
      begin
         Associated (Owner, Parent);
         Set (P.Borrow (Owner), Query_Fail, 3);
         declare
            List : constant PB.Size_Lists.Result := PB.Binary_Sizes (Owner);
            One : constant PB.Sizes.Result := PB.Binary_Size (Owner, A);
         begin
            Outcome ((List.Kind, List.Status), R.Runtime_Failure, "size list status", True, -9103);
            Outcome ((One.Kind, One.Status), R.Runtime_Failure, "one size status", True, -9103);
         end;
         Set (P.Borrow (Owner), Query_Fail, 4);
         declare
            Reply : constant PB.Binary_Types.Result := PB.Binary_Type (Owner, A);
         begin
            Outcome ((Reply.Kind, Reply.Status), R.Runtime_Failure, "type status", True, -9104);
         end;
         Pass;
      end;

      --  One change is retried: the complete, current binary is returned. The
      --  second size query falls between the retrievals, the third after them.
      --  Size queries 2, 3 and 4 of an attempt precede the first retrieval,
      --  separate the two, and follow the second.
      for Query in T.unsigned range 2 .. 4 loop
         declare
            Owner : P.Program;
            Grown : constant B.Byte_Array := Image_Z & B.Byte_Array'[16#5C#];
            Before : T.unsigned;
         begin
            Associated (Owner, Parent);
            Set (P.Borrow (Owner), Size_Change, Query);
            Before := Calls (Binaries);
            Export_Is (Owner, Z, Grown, 3, "retry after size change" & Query'Image);
            Check (Calls (Binaries) - Before = Query, "retrievals around size change" & Query'Image);
            Pass;
         end;
      end loop;
      declare
         Owner : P.Program;
         Before : T.unsigned;
      begin
         Associated (Owner, Parent);
         Set (P.Borrow (Owner), Order_Change, 1);
         Before := Calls (Binaries);
         Export_Is (Owner, A, Image_A, 3, "retry after device reorder");
         Check (Calls (Binaries) - Before = 4, "reorder retried");
         Pass;
      end;
      --  Equal sizes: only the device list shows that the slots moved.
      declare
         Owner : P.Program;
         Mirrored : constant B.Byte_Array (0 .. 79) := [for I in 0 .. 79 => Image_Z (39 - I)];
      begin
         Associated (Owner, Parent);
         Order (P.Borrow (Owner), 2, Dev (2), Dev (0), Dev (0));
         Native_Binary (P.Borrow (Owner), 0, Image_Z'Address, Image_Z'Length);
         Native_Binary (P.Borrow (Owner), 1, Mirrored'Address, Mirrored'Length);
         Set (P.Borrow (Owner), Order_Change, 2);
         Export_Is (Owner, A, Mirrored, 3, "reorder of equal sizes");
         Pass;
      end;
      declare
         Owner : P.Program;
         Before : T.unsigned;
      begin
         Associated (Owner, Parent);
         Set (P.Borrow (Owner), Size_Change, 3);
         Before := Calls (Binaries);
         Export_Fails (Owner, A, PB.Export_Query_Failed, R.Retry_Exhausted, "single attempt",
                       Budget => (Information => (Max_Attempts => 1, others => <>), others => <>));
         Check (Calls (Binaries) - Before = 1, "attempt bound");
         Pass;
      end;
      Close (Parent);
   end Metadata;

   --  Metadata that moves between the device list, the sizes and the two
   --  retrievals. Native order starts as Z, A, M.
   procedure Consistency is
      Parent : C.Context;
      Once : constant PB.Binary_Limits := (Information => (Max_Attempts => 1, others => <>), others => <>);

      procedure Start (Owner : in out P.Program; Item : Knob; Value : T.unsigned) is
      begin
         Associated (Owner, Parent);
         Set (P.Borrow (Owner), Item, Value);
      end Start;

      procedure List_Is (List : PB.Size_Lists.Result; Expected : DD.Device_List; Label : String) is
      begin
         Outcome ((List.Kind, List.Status), R.Success, Label);
         Check (List.Length = Expected'Length, Label & ": device count");
         for Index in 1 .. List.Length loop
            Check (List.Value (Index).Device = Expected (Expected'First + Index - 1), Label & ": device order");
            Check (List.Value (Index).Size =
                     (if List.Value (Index).Device = Z then 80 elsif List.Value (Index).Device = A then 300 else 0),
                   Label & ": size of its device");
         end loop;
      end List_Is;

      --  Export must succeed with exactly Expected after Retrievals native calls.
      procedure Retried (Item : Knob; Value : T.unsigned; Device : D.Device; Expected : B.Byte_Array;
                         Retrievals : T.unsigned; Label : String) is
         Owner : P.Program;
         Before : T.unsigned;
      begin
         Start (Owner, Item, Value);
         Before := Calls (Binaries);
         Export_Is (Owner, Device, Expected, 5, Label);
         Check (Calls (Binaries) - Before = Retrievals, Label & ": retrieval count");
         Pass;
      end Retried;

      procedure Refused (Item : Knob; Value : T.unsigned; Device : D.Device; State : PB.Export_State;
                         Kind : R.Outcome_Kind; Retrievals : T.unsigned; Label : String; Present : Boolean := False;
                         Code : CL.Int := 0; Budget : PB.Binary_Limits := PB.Default_Binary_Limits) is
         Owner : P.Program;
         Before : T.unsigned;
      begin
         Start (Owner, Item, Value);
         Before := Calls (Binaries);
         Export_Fails (Owner, Device, State, Kind, Label, Present, Code, Budget);
         Check (Calls (Binaries) - Before = Retrievals, Label & ": retrieval count");
         Pass;
      end Refused;
   begin
      New_Context (Parent);

      declare
         Owner : P.Program;
      begin
         Start (Owner, Order_Change, 2);
         List_Is (PB.Binary_Sizes (Owner), [A, Z, M], "sizes after reorder");
         Pass;
      end;
      declare
         Owner : P.Program;
      begin
         Start (Owner, Order_Change, 2);
         declare
            One : constant PB.Sizes.Result := PB.Binary_Size (Owner, A);
         begin
            Check (One.Kind = R.Success and then One.Value = 300, "size after reorder");
            Pass;
         end;
      end;
      declare
         Owner : P.Program;
      begin
         Start (Owner, Count_Change, 1);
         List_Is (PB.Binary_Sizes (Owner), [Z, A], "sizes after a device left");
         Pass;
      end;
      declare
         Owner : P.Program;
      begin
         Start (Owner, Count_Change, 2);
         Order (P.Borrow (Owner), 2, Dev (2), Dev (0), Dev (1));
         List_Is (PB.Binary_Sizes (Owner), [Z, A, M], "sizes after a device joined");
         Pass;
      end;
      declare
         Owner : P.Program;
      begin
         Start (Owner, Count_Change, 1);
         declare
            Gone : constant PB.Sizes.Result := PB.Binary_Size (Owner, M);
         begin
            Check (Gone.Kind = R.Invalid_Argument and then Same (Gone.Status, False), "size of a departed device");
            Pass;
         end;
      end;

      --  Bounded: three attempts, or one, each with a single size query.
      declare
         Owner : P.Program;
         Before : T.unsigned;
      begin
         Start (Owner, Order_Change, 5);
         Before := Calls (Sizes);
         declare
            List : constant PB.Size_Lists.Result := PB.Binary_Sizes (Owner);
         begin
            Outcome ((List.Kind, List.Status), R.Retry_Exhausted, "size list never settles");
            Check (Calls (Sizes) - Before = 3, "size list attempt bound");
         end;
         declare
            One : constant PB.Sizes.Result := PB.Binary_Size (Owner, A);
         begin
            Outcome ((One.Kind, One.Status), R.Retry_Exhausted, "one size never settles");
         end;
         Pass;
      end;
      declare
         Owner : P.Program;
         Before : T.unsigned;
      begin
         Start (Owner, Order_Change, 2);
         Before := Calls (Sizes);
         declare
            List : constant PB.Size_Lists.Result := PB.Binary_Sizes (Owner, Once.Information);
         begin
            Outcome ((List.Kind, List.Status), R.Retry_Exhausted, "single size attempt");
            Check (Calls (Sizes) - Before = 1, "single size attempt bound");
         end;
         Pass;
      end;
      declare
         Owner : P.Program;
      begin
         Start (Owner, Query_Fail, 5);
         declare
            List : constant PB.Size_Lists.Result := PB.Binary_Sizes (Owner);
         begin
            Outcome ((List.Kind, List.Status), R.Runtime_Failure, "device list recheck status", True, -9105);
            Pass;
         end;
      end;

      --  Binary_Unavailable is reported only from a confirmed snapshot.
      Retried (Order_Change, 4, A, Image_A, 2, "available binary at a moved slot");
      Retried (Size_Zero, 2, A, Image_A, 2, "transient zero size");
      --  The size query fails or is short for the old count: retried, not reported.
      Retried (Count_Change, 1, A, Image_A, 2, "device left during export");
      Refused (Order_Change, 4, M, PB.Binary_Unavailable, R.Success, 0, "missing binary at a moved slot");
      Refused (Order_Change, 5, M, PB.Export_Query_Failed, R.Retry_Exhausted, 0, "unavailability never settles");
      Refused (Query_Fail, 5, M, PB.Export_Query_Failed, R.Runtime_Failure, 0, "unconfirmed unavailability",
               True, -9105);

      --  Between the retrievals: the second never reuses a stale snapshot.
      Retried (Order_Change, 3, A, Image_A, 3, "reorder between retrievals");
      Retried (Fill_Change, 1, A, Image_A, 3, "growth between retrievals");
      --  Equal sizes: only the device list shows that the slots moved.
      declare
         Owner : P.Program;
         Mirrored : constant B.Byte_Array (0 .. 79) := [for I in 0 .. 79 => Image_Z (39 - I)];
         Before : T.unsigned;
      begin
         Start (Owner, Order_Change, 3);
         Order (P.Borrow (Owner), 2, Dev (2), Dev (0), Dev (0));
         Native_Binary (P.Borrow (Owner), 0, Image_Z'Address, Image_Z'Length);
         Native_Binary (P.Borrow (Owner), 1, Mirrored'Address, Mirrored'Length);
         Before := Calls (Binaries);
         Export_Is (Owner, A, Mirrored, 5, "equal sizes reordered between retrievals");
         Check (Calls (Binaries) - Before = 3, "equal-size reorder retrieval count");
         Pass;
      end;
      Refused (Fill_Change, 3, A, PB.Binary_Unavailable, R.Success, 1, "binary withdrawn between retrievals");
      Refused (Fill_Change, 2, A, PB.Export_Query_Failed, R.Retry_Exhausted, 3, "growth after every retrieval");
      Refused (Order_Change, 3, A, PB.Export_Query_Failed, R.Retry_Exhausted, 1, "single attempt reorder",
               Budget => Once);
      Close (Parent);
   end Consistency;

   type Size_Array is array (Positive range <>) of T.size_t;

   procedure Budgets is
      Parent : C.Context;
      Owner : P.Program;

      --  Rejected before any binary is allocated or retrieved.
      procedure Over_Budget (Budget : PB.Binary_Limits; Label : String; Capacity : Natural := 600;
                         State : PB.Export_State := PB.Export_Rejected) is
         Before : constant T.unsigned := Calls (Binaries);
      begin
         Export_Fails (Owner, A, State, R.Resource_Limit, Label, Budget => Budget, Capacity => Capacity);
         Check (Calls (Binaries) = Before, Label & ": retrieval after rejection");
         Pass;
      end Over_Budget;
   begin
      New_Context (Parent);
      Associated (Owner, Parent);
      Over_Budget ((Max_Binary_Bytes => 299, others => <>), "per-binary limit");
      --  80 + 300 retrieved, plus the second copy of the selected 300.
      Over_Budget ((Max_Total_Bytes => 679, others => <>), "aggregate limit");
      Over_Budget ((Max_Total_Bytes => 379, others => <>), "aggregate without verification copy");
      Over_Budget (PB.Default_Binary_Limits, "destination one byte short", Capacity => 299);
      Over_Budget (PB.Default_Binary_Limits, "empty destination", Capacity => 0);
      Over_Budget ((Information => (Max_Information_Bytes => 23, others => <>), others => <>), "metadata bytes",
               State => PB.Export_Query_Failed);
      Over_Budget ((Information => (Max_Devices => 2, others => <>), others => <>), "device bound",
               State => PB.Export_Query_Failed);
      Export_Is (Owner, A, Image_A, 1, "exact limits", (Max_Binary_Bytes => 300, Max_Total_Bytes => 680,
                                                       others => <>));
      Pass;
      Close (Owner);

      --  Conversion boundaries: claimed sizes have no storage behind them.
      for Claimed of Size_Array'[T.size_t (Natural'Last) + 1, 2 ** 32, 2 ** 32 + 300, 2 ** 63, T.size_t'Last - 1] loop
         for Slot in T.unsigned range 0 .. 1 loop
            Associated (Owner, Parent);
            Claim (P.Borrow (Owner), Slot, Claimed);
            Over_Budget ((Max_Binary_Bytes => T.size_t'Last, Max_Total_Bytes => T.size_t'Last, others => <>),
                     "native size boundary" & Claimed'Image);
            declare
               Reported : constant PB.Size_Lists.Result := PB.Binary_Sizes (Owner);
            begin
               Check (Reported.Kind = R.Success and then Reported.Value (Natural (Slot) + 1).Size = Claimed,
                      "full-width size");
            end;
            Close (Owner);
         end loop;
      end loop;
      Close (Parent);
   end Budgets;

   type Shape is record
      Handle, Write_Code : T.int;
      Code : CL.Int;
      Write_Status : T.int;
      Status : CL.Int;
   end record;

   procedure Creation is
      Parent : C.Context;

      procedure Attempt (Native : Shape; State : PB.Creation_State; Kind : R.Outcome_Kind; Label : String) is
         Owner : P.Program;
         Result : PB.Creation_Result;
         Before_Release : constant T.unsigned := Calls (Release);
         Released : constant Boolean := Native.Handle /= 0 and then State /= PB.Created;
      begin
         Expect (C.Borrow (Parent), Dev (1), Image_A'Address, Image_A'Length,
                 Native.Handle, Native.Write_Code, Native.Code, Native.Write_Status, Native.Status);
         begin
            PB.Create_From_Binary (Owner, Parent, M, Image_A, Result);
         exception
            when others => Check (False, Label & ": import raised");
         end;
         Check (Result.State = State, Label & ": state " & Result.State'Image);
         Outcome (Result.Outcome, Kind, Label, Native.Write_Code /= 0, Native.Code);
         Check (Same (Result.Binary_Status, Native.Write_Status /= 0, Native.Status), Label & ": binary status");
         Check (P.Is_Open (Owner) = (State = PB.Created), Label & ": ownership");
         Check (Calls (Release) - Before_Release = (if Released then 1 else 0), Label & ": release count");
         if Released then
            Outcome (Result.Cleanup, R.Success, Label & ": cleanup", True, CL.Success);
            Check (Refs (Last_Program) = 0, Label & ": leaked reference");
         else
            Outcome (Result.Cleanup, R.Success, Label & ": no cleanup");
         end if;
         if State = PB.Created then
            Check (P.Borrow (Owner) = Last_Program and then Refs (P.Borrow (Owner)) = 1, Label & ": published");
            Close (Owner);
            Close (Owner);
            Check (Calls (Release) - Before_Release = 1, Label & ": single release");
         end if;
         Pass;
      end Attempt;
   begin
      New_Context (Parent);
      Attempt ((1, 1, CL.Success, 1, CL.Success), PB.Created, R.Success, "success");
      --  Native rejection, with and without the nonconforming live handle.
      Attempt ((0, 1, CL.Invalid_Binary, 1, CL.Invalid_Binary), PB.Binary_Rejected, R.Runtime_Failure, "rejected");
      Attempt ((1, 1, CL.Invalid_Binary, 1, CL.Invalid_Binary), PB.Binary_Rejected, R.Runtime_Failure,
               "rejected with handle");
      Attempt ((0, 1, CL.Invalid_Binary, 0, 0), PB.Binary_Rejected, R.Runtime_Failure, "rejected, no status");
      Attempt ((0, 1, -30, 1, CL.Invalid_Binary), PB.Binary_Rejected, R.Runtime_Failure, "status-only rejection");
      Attempt ((0, 1, -6, 0, 0), PB.Creation_Failed, R.Runtime_Failure, "host memory");
      Attempt ((0, 1, -33, 1, CL.Success), PB.Creation_Failed, R.Runtime_Failure, "failure, loaded status");
      Attempt ((0, 1, -12345, 1, -23456), PB.Creation_Failed, R.Runtime_Failure, "exact statuses");
      Attempt ((1, 1, -5, 1, CL.Success), PB.Creation_Failed, R.Runtime_Failure, "failure with handle");
      --  Contradictions never publish.
      Attempt ((0, 1, CL.Success, 1, CL.Success), PB.Contradictory_Response, R.Inconsistent_Response,
               "success without handle");
      Attempt ((1, 1, CL.Success, 1, CL.Invalid_Binary), PB.Contradictory_Response, R.Inconsistent_Response,
               "success with rejected binary");
      Attempt ((1, 1, CL.Success, 1, -7777), PB.Contradictory_Response, R.Inconsistent_Response,
               "success with unknown binary status");
      Attempt ((1, 1, CL.Success, 0, 0), PB.Contradictory_Response, R.Inconsistent_Response,
               "success without binary status");
      Attempt ((1, 0, 0, 1, CL.Success), PB.Contradictory_Response, R.Inconsistent_Response,
               "unwritten creation status with handle");
      Attempt ((0, 0, 0, 0, 0), PB.Contradictory_Response, R.Inconsistent_Response, "nothing written");
      Close (Parent);
   end Creation;

   procedure Local_Rejection is
      Parent, Closed_Parent : C.Context;
      Owner : P.Program;
      Empty : constant B.Byte_Array (5 .. 4) := [others => 0];

      procedure Reject (On : C.Context; Device : D.Device; Bytes : B.Byte_Array; Kind : R.Outcome_Kind;
                        Label : String; Budget : PB.Binary_Limits := PB.Default_Binary_Limits;
                        State : PB.Creation_State := PB.Creation_Rejected; Present : Boolean := False;
                        Code : CL.Int := 0) is
         Result : PB.Creation_Result;
         Before : constant T.unsigned := Calls (Create);
         Opened : constant Boolean := P.Is_Open (Owner);
         Queried : constant T.unsigned := Calls (Context_Info);
         Local : constant Boolean := Bytes'Length = 0 or else Device = Null_Device or else Opened
           or else Budget.Max_Binary_Bytes < Bytes'Length or else Budget.Max_Total_Bytes < Bytes'Length;
      begin
         PB.Create_From_Binary (Owner, On, Device, Bytes, Result, Budget);
         Check (Result.State = State, Label & ": state " & Result.State'Image);
         Outcome (Result.Outcome, Kind, Label, Present, Code);
         Check (Same (Result.Binary_Status, False) and then Calls (Create) = Before, Label & ": reached native");
         Check (P.Is_Open (Owner) = Opened, Label & ": owner changed");
         Check (not Local or else Calls (Context_Info) = Queried, Label & ": context queried");
         Pass;
      end Reject;
   begin
      Reject (Closed_Parent, A, Image_A, R.Invalid_Argument, "closed context");
      New_Context (Parent, [A, Z]);
      Reject (Parent, Null_Device, Image_A, R.Invalid_Argument, "null device");
      Reject (Parent, Invalid, Image_A, R.Invalid_Argument, "invalid device");
      Reject (Parent, Unrelated, Image_A, R.Invalid_Argument, "unrelated device");
      Reject (Parent, M, Image_A, R.Invalid_Argument, "device outside context");
      Reject (Parent, A, Empty, R.Invalid_Argument, "empty binary");
      Reject (Parent, A, Image_A, R.Resource_Limit, "binary limit", (Max_Binary_Bytes => 299, others => <>));
      Reject (Parent, A, Image_A, R.Resource_Limit, "total limit", (Max_Total_Bytes => 299, others => <>));
      Reject (Parent, A, Image_A, R.Resource_Limit, "membership metadata",
              (Information => (Max_Devices => 1, others => <>), others => <>), PB.Context_Query_Failed);
      Context_Fail (1);
      Reject (Parent, A, Image_A, R.Runtime_Failure, "membership status",
              State => PB.Context_Query_Failed, Present => True, Code => -9001);
      Context_Fail (0);
      declare
         Result : PB.Creation_Result;
      begin
         Expect (C.Borrow (Parent), Dev (0), Image_A'Address, Image_A'Length, 1, 1, CL.Success, 1, CL.Success);
         PB.Create_From_Binary (Owner, Parent, A, Image_A, Result,
                                (Max_Binary_Bytes => 300, Max_Total_Bytes => 300, others => <>));
         Check (Result.State = PB.Created, "exact creation limits");
         Pass;
      end;
      Reject (Parent, A, Image_A, R.Invalid_Argument, "occupied owner");
      Close (Owner);
      Close (Parent);
      Reject (Parent, A, Image_A, R.Invalid_Argument, "context closed after use");
   end Local_Rejection;

   --  A refused cleanup of an unpublished reference is reported, not retried.
   procedure Refused_Cleanup is
      Parent : C.Context;
      Owner : P.Program;
      Result : PB.Creation_Result;
      Before : constant T.unsigned := Calls (Release);
   begin
      New_Context (Parent);
      Expect (C.Borrow (Parent), Dev (0), Image_A'Address, Image_A'Length, 1, 1, CL.Invalid_Binary,
              1, CL.Invalid_Binary);
      Refuse_Next_Release;
      PB.Create_From_Binary (Owner, Parent, A, Image_A, Result);
      Check (Result.State = PB.Binary_Rejected, "refused cleanup state");
      Outcome (Result.Outcome, R.Runtime_Failure, "refused cleanup", True, CL.Invalid_Binary);
      Outcome (Result.Cleanup, R.Runtime_Failure, "refused cleanup status", True, -9002);
      Check (not P.Is_Open (Owner) and then Calls (Release) - Before = 1, "refused cleanup retried");
      --  The reference stays behind by contract; the test reclaims it.
      Check (Refs (Last_Program) = 1, "refused cleanup reference");
      Check (CL.Release_Program (Last_Program) = CL.Success, "test reclaim");
      Pass;
      Close (Parent);
   end Refused_Cleanup;

   --  A refused release is reported once and never retried or double released.
   procedure Refused_Release is
      Parent : C.Context;
      Owner : P.Program;
      Reply : R.Outcome;
   begin
      New_Context (Parent);
      P.Create_From_Source (Owner, Parent, "source", Reply);
      Outcome (Reply, R.Success, "refused setup");
      Set (P.Borrow (Owner), Release_Fail, 1);
      declare
         Before : constant T.unsigned := Calls (Release);
      begin
         P.Close (Owner, Reply);
         Outcome (Reply, R.Runtime_Failure, "refused close", True, -9002);
         Check (P.Is_Open (Owner), "owner kept for retry");
         Close (Owner);
         Close (Owner);
         Check (Calls (Release) - Before = 2, "retry release count");
      end;
      Pass;
      Close (Parent);
   end Refused_Release;

   --  Round trip through the managed API, lifetime, build and kernels.
   procedure Imported is
      Parent : C.Context;
      Context_ID : CL.Context;
      Result : PB.Creation_Result;
      Releases : T.unsigned;
   begin
      declare
         Scoped : P.Program;
      begin
         declare
            Short_Lived : C.Context;
         begin
            New_Context (Short_Lived);
            Context_ID := C.Borrow (Short_Lived);
            Expect (Context_ID, Dev (2), Image_Z'Address, Image_Z'Length, 1, 1, CL.Success, 1, CL.Success);
            PB.Create_From_Binary (Scoped, Short_Lived, Z, Image_Z, Result);
            Check (Result.State = PB.Created, "scoped import");
            Close (Short_Lived);
         end;
         Check (Attachments (Context_ID) = 1, "imported program keeps its context");
         Export_Is (Scoped, Z, Image_Z, -7, "re-export of imported bytes");
         declare
            Kernel : K.Kernel;
            Reply : R.Outcome;
         begin
            K.Create (Kernel, Scoped, "run", Reply);
            Outcome (Reply, R.Runtime_Failure, "kernel before build", True, CL.Invalid_Program_Executable);
            declare
               Before : constant T.unsigned := Calls (Build);
            begin
               Outcome (P.Build (Scoped, [Z]), R.Success, "build imported", True, CL.Success);
               Check (Calls (Build) = Before + 1, "one native build");
            end;
            K.Create (Kernel, Scoped, "run", Reply);
            Outcome (Reply, R.Success, "kernel from import", True, CL.Success);
            K.Close (Kernel, Reply);
            Outcome (Reply, R.Success, "close kernel");
         end;
         Releases := Calls (Release);
         Pass;
      end;
      Check (Calls (Release) = Releases + 1 and then Attachments (Context_ID) = 0, "scope-exit finalization");
      Pass;

      --  A failed build leaves the owner and its diagnostics available.
      declare
         Owner : P.Program;
      begin
         New_Context (Parent);
         Expect (C.Borrow (Parent), Dev (0), Image_A'Address, Image_A'Length, 1, 1, CL.Success, 1, CL.Success);
         PB.Create_From_Binary (Owner, Parent, A, Image_A, Result);
         Check (Result.State = PB.Created, "import for failed build");
         Set (P.Borrow (Owner), Build_Fail, 1);
         Outcome (P.Build (Owner, [A]), R.Runtime_Failure, "failed build", True, CL.Build_Program_Failure);
         Check (P.Is_Open (Owner), "owner after failed build");
         declare
            Status : constant P.Build_Statuses.Result := P.Build_Status (Owner, A);
            Log : constant R.Strings.Result := P.Build_Log (Owner, A);
         begin
            Check (Status.Kind = R.Success and then Status.Value.State = P.Error, "failed status");
            Check (Log.Kind = R.Success and then Log.Value = "imported binary: unresolved symbol", "failed log");
         end;
         Pass;
      end;
      Close (Parent);
   end Imported;

   --  A binary larger than a default stack: no stack-sized temporaries.
   procedure Large is
      type Bytes_Access is access B.Byte_Array;
      procedure Free is new Ada.Unchecked_Deallocation (B.Byte_Array, Bytes_Access);
      Size : constant := 24 * 1_048_576;
      Source : Bytes_Access := new B.Byte_Array (1 .. Size);
      Into : Bytes_Access := new B.Byte_Array'(-5 .. Size - 6 => 0);
      Parent : C.Context;
      Owner, Imported_Owner : P.Program;
      Result : PB.Export_Result;
      Creation : PB.Creation_Result;
   begin
      for I in Source'Range loop
         Source (I) := B.Byte (I mod 251);
      end loop;
      New_Context (Parent);
      Associated (Owner, Parent);
      Native_Binary (P.Borrow (Owner), 1, Source (Source'First)'Address, Size);
      PB.Export_Binary (Owner, A, Into.all, Result);
      Check (Result.State = PB.Exported and then Result.Length = Size and then Into.all = Source.all, "large export");
      Expect (C.Borrow (Parent), Dev (0), Source (Source'First)'Address, Size, 1, 1, CL.Success, 1, CL.Success);
      PB.Create_From_Binary (Imported_Owner, Parent, A, Into.all, Creation);
      Check (Creation.State = PB.Created, "large import");
      Pass;
      Close (Imported_Owner);
      Close (Owner);
      Close (Parent);
      Free (Source);
      Free (Into);
   end Large;

begin
   Queries;
   Metadata;
   Consistency;
   Budgets;
   Creation;
   Local_Rejection;
   Refused_Release;
   Refused_Cleanup;
   Imported;
   Large;
   Done;
   Ada.Text_IO.Put_Line ("PASS: program binary mock scenarios:" & Scenarios'Image);
end Program_Binary_Mock;
