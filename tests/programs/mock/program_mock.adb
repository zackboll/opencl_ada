--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with Ada.Unchecked_Conversion;
with Interfaces.C;
with OpenCL.Buffers;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Borrowing;
with OpenCL.Discovery.Devices;
with OpenCL.Programs;
with OpenCL.Raw;
with OpenCL.Results;
with System;

procedure Program_Mock is
   package T renames Interfaces.C;
   package B renames OpenCL.Buffers;
   package Q renames OpenCL.Command_Queues;
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package V renames D.Borrowing;
   package DD renames D.Devices;
   package P renames OpenCL.Programs;
   package CL renames OpenCL.Raw;
   package R renames OpenCL.Results;
   use type T.unsigned, CL.Size_T, CL.Context, CL.Program, CL.Int, CL.Build_Status, R.Outcome_Kind,
            P.Build_State, D.Count, DD.Device_List;

   function Platform return CL.Platform_ID with Import, Convention => C, External_Name => "fixture_platform";
   function View_Platform is new Ada.Unchecked_Conversion (CL.Platform_ID, D.Platform);
   function Dev (Index : T.unsigned) return CL.Device_ID
     with Import, Convention => C, External_Name => "fixture_device";
   type Category is (Create, Release, Build, Info, Build_Info, Retain) with Convention => C;
   function Calls (Kind : Category) return T.unsigned
     with Import, Convention => C, External_Name => "fixture_calls";
   function Attachments (ID : CL.Context) return T.unsigned
     with Import, Convention => C, External_Name => "fixture_attachments";
   function Context_Refs (ID : CL.Context) return T.unsigned
     with Import, Convention => C, External_Name => "fixture_context_refs";
   function Program_Refs (ID : CL.Program) return T.unsigned
     with Import, Convention => C, External_Name => "fixture_program_refs";
   procedure Expect_Source (Bytes : System.Address; Length : CL.Size_T; Mode : T.unsigned)
     with Import, Convention => C, External_Name => "fixture_expect_source";
   procedure Release_Error (ID : CL.Program) with Import, Convention => C, External_Name => "fixture_release_error";
   procedure Meta (ID : CL.Program; Mode : T.unsigned) with Import, Convention => C, External_Name => "fixture_meta";
   procedure Text (ID : CL.Program; Mode : T.unsigned) with Import, Convention => C, External_Name => "fixture_text";
   procedure State (ID : CL.Program; Index : T.unsigned; Code : CL.Build_Status)
     with Import, Convention => C, External_Name => "fixture_state";
   procedure Expect_Build (ID : CL.Program; Count : CL.UInt; First, Second : CL.Device_ID; Options : System.Address;
                           Code : CL.Int; Overlap : T.unsigned := 0)
     with Import, Convention => C, External_Name => "fixture_expect_build";
   procedure Done with Import, Convention => C, External_Name => "fixture_done";

   A : constant D.Device := V.View (Dev (0));
   Z : constant D.Device := V.View (Dev (1));
   Other : constant D.Device := V.View (Dev (2));
   Null_Device : D.Device;
   Source : constant String (12 .. 17) := "one" & ASCII.LF & "!!";
   Alternate : constant String := "distinct source";
   Option : constant String (5 .. 17) := " -D VALUE=7  ";
   Native_Option : constant T.char_array := T.To_C (Option);
   Other_Option : constant T.char_array := T.To_C ("-D OTHER=1");
   Scenarios : Natural := 0;

   procedure Check (Condition : Boolean; Label : String) is
   begin
      if not Condition then
         Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, "program mock assertion: " & Label);
         raise Program_Error with Label;
      end if;
   end Check;

   procedure Pass is
   begin
      Scenarios := Scenarios + 1;
   end Pass;

   procedure Outcome (Actual : R.Outcome; Kind : R.Outcome_Kind := R.Success;
                      Native : R.Runtime_Status := (Present => False)) is
   begin
      Check (Actual.Kind = Kind, "outcome " & Actual.Kind'Image & " expected " & Kind'Image);
      Check (Actual.Status.Present = Native.Present and then
               (not Native.Present or else Actual.Status.Code = Native.Code), "native outcome status");
   end Outcome;

   procedure New_Context (Parent : in out C.Context; Devices : DD.Device_List := [A, Z]) is
      Reply : R.Outcome;
   begin
      C.Create (Parent, View_Platform (Platform), Devices, Reply);
      Outcome (Reply);
   end New_Context;

   procedure New_Program (Owner : in out P.Program; Parent : C.Context; Value : String := Source;
                          Limit : D.Native_Size := P.Default_Max_Source_Bytes) is
      Reply : R.Outcome;
   begin
      Expect_Source (Value (Value'First)'Address, Value'Length, 0);
      P.Create_From_Source (Owner, Parent, Value, Reply, Limit);
      Outcome (Reply);
      Check (P.Is_Open (Owner), "successful creation not published");
   end New_Program;

   procedure Close (Owner : in out P.Program) is
      Reply : R.Outcome;
   begin
      P.Close (Owner, Reply);
      Outcome (Reply);
      Check (not P.Is_Open (Owner) and then P.Borrow (Owner) = CL.Null_Program, "owner not cleared");
   end Close;

   procedure Parent_Close (Parent : in out C.Context) is
      Reply : R.Outcome;
   begin
      C.Close (Parent, Reply);
      Outcome (Reply);
   end Parent_Close;

   procedure Creation is
      Parent : C.Context;
      Owner : P.Program;
      Reply : R.Outcome;
      Old : T.unsigned;

      procedure Reject (Value : String; Kind : R.Outcome_Kind;
                        Limit : D.Native_Size := P.Default_Max_Source_Bytes) is
         Before : constant T.unsigned := Calls (Create);
      begin
         P.Create_From_Source (Owner, Parent, Value, Reply, Limit);
         Outcome (Reply, Kind);
         Check (Calls (Create) = Before, "local rejection reached native creation");
         Pass;
      end Reject;
   begin
      Check (not P.Is_Open (Owner) and then P.Borrow (Owner) = CL.Null_Program, "initial state"); Pass;
      Old := Calls (Release); Close (Owner); Check (Calls (Release) = Old, "empty close called native"); Pass;
      Reject (Source, R.Invalid_Argument);
      New_Context (Parent);
      Reject ("", R.Invalid_Argument);
      Reject ("A" & ASCII.NUL & "B", R.Invalid_Argument);
      Reject (Source, R.Resource_Limit, Source'Length - 1);
      for Mode in T.unsigned range 1 .. 4 loop
         Expect_Source (Source (Source'First)'Address, Source'Length, Mode);
         P.Create_From_Source (Owner, Parent, Source, Reply);
         Check (not P.Is_Open (Owner), "published ownership after failed creation");
         case Mode is
            when 1 => Outcome (Reply, R.Inconsistent_Response, (True, CL.Success));
            when 2 => Outcome (Reply, R.Inconsistent_Response, (True, CL.Invalid_Value));
            when 3 => Outcome (Reply, R.Inconsistent_Response);
            when 4 => Outcome (Reply, R.Runtime_Failure, (True, CL.Out_Of_Host_Memory));
         end case;
         Pass;
      end loop;
      Old := Calls (Build);
      New_Program (Owner, Parent, Source, Source'Length);
      Check (Calls (Build) = Old and then Attachments (C.Borrow (Parent)) = 1, "implicit build or extra attachment");
      Pass;
      Reject (Alternate, R.Invalid_Argument);
      Old := Calls (Release);
      Release_Error (P.Borrow (Owner));
      P.Close (Owner, Reply);
      Outcome (Reply, R.Runtime_Failure, (True, CL.Out_Of_Resources));
      Check (P.Is_Open (Owner) and then Calls (Release) = Old + 1, "failed close lost ownership"); Pass;
      Close (Owner);
      Check (Calls (Release) = Old + 2 and then Attachments (C.Borrow (Parent)) = 0, "release retry/attachment"); Pass;
      Close (Owner); Check (Calls (Release) = Old + 2, "repeated close called native"); Pass;

      declare
         procedure Early is
            Child : P.Program;
         begin
            New_Program (Child, Parent);
            return;
         end Early;
      begin
         Early;
         Check (Attachments (C.Borrow (Parent)) = 0 and then Calls (Release) = Old + 3, "early finalization"); Pass;
      end;

      declare
         ID : CL.Program;
      begin
         declare
            Child : P.Program;
         begin
            New_Program (Child, Parent);
            ID := P.Borrow (Child);
            Release_Error (ID);
         end;
         Check (Calls (Release) = Old + 4 and then Program_Refs (ID) = 1, "one best-effort finalization"); Pass;
         Check (CL.Release_Program (ID) = CL.Success, "fixture cleanup after failed finalization");
      end;
      declare
         Exact : constant String (9 .. 8 + Natural (P.Default_Max_Source_Bytes)) := [others => Character'Val (233)];
      begin
         New_Program (Owner, Parent, Exact);
         Close (Owner); Pass;
      end;
   end Creation;

   procedure Attachments_And_References is
      X, Y : P.Program;
      Queue : Q.Command_Queue;
      Buffer : B.Buffer;
      Context : CL.Context;
      Ref : CL.Program;
      Reply : R.Outcome;
      Before : constant T.unsigned := Calls (Retain);
   begin
      declare
         Parent : C.Context;
      begin
         New_Context (Parent);
         Context := C.Borrow (Parent);
         New_Program (X, Parent);
         New_Program (Y, Parent, Alternate);
         Ref := P.Borrow (X);
         Check (Ref /= P.Borrow (Y) and then Program_Refs (Ref) = 1 and then Attachments (Context) = 2,
                "independent program identities"); Pass;
         Check (CL.Retain_Program (Ref) = CL.Success, "external retained reference");
         Check (P.Reference_Count (X).Value = 2, "native reference count"); Pass;
         Q.Create (Queue, Parent, A, (others => False), Q.Legacy, Reply); Outcome (Reply);
         B.Create (Buffer, Parent, 32, B.Read_Write, Reply); Outcome (Reply);
         Check (Context_Refs (Context) = 1 and then Attachments (Context) = 4, "independent native attachments"); Pass;
         Parent_Close (Parent);
         Check (Context_Refs (Context) = 0 and then P.Associated_Context (X).Value = Context,
                "program context after explicit parent close"); Pass;
      end;
      Close (X);
      Check (Program_Refs (Ref) = 1 and then Attachments (Context) = 4, "external retain did not survive close"); Pass;
      Check (CL.Release_Program (Ref) = CL.Success and then Attachments (Context) = 3, "external release"); Pass;
      B.Close (Buffer, Reply); Outcome (Reply);
      Q.Close (Queue, Reply); Outcome (Reply);
      Check (Attachments (Context) = 1 and then P.Associated_Context (Y).Value = Context, "independent child release");
      Pass;
      Expect_Build (P.Borrow (Y), 1, Dev (0), CL.Null_Device, System.Null_Address, CL.Success);
      Outcome (P.Build (Y, [A]), Native => (True, CL.Success)); Pass;
      Close (Y);
      Check (Attachments (Context) = 0 and then Context_Refs (Context) = 0, "final context attachment"); Pass;
      declare
         Parent : C.Context;
      begin
         New_Context (Parent); Context := C.Borrow (Parent);
         New_Program (Y, Parent);
      end;
      Check (Context_Refs (Context) = 0 and then Attachments (Context) = 1, "parent finalized before program use");
      Expect_Build (P.Borrow (Y), 1, Dev (1), CL.Null_Device, System.Null_Address, CL.Success);
      Outcome (P.Build (Y, [Z]), Native => (True, CL.Success)); Pass;
      Close (Y);
      Check (Calls (Retain) = Before + 1, "only explicit native program retain");
   end Attachments_And_References;

   procedure Builds_And_Diagnostics is
      Parent : C.Context;
      Owner : P.Program;
      ID : CL.Program;
      Empty : constant DD.Device_List (1 .. 0) := [];
      Failure_Log : constant String := "first error" & ASCII.LF & "second error";
      Build_Log : constant String := "built" & ASCII.LF & "notes";

      procedure Reject (Devices : DD.Device_List; Options : String; Kind : R.Outcome_Kind;
                        Budget : P.Build_Limits := P.Default_Build_Limits; Queries : Boolean := False;
                        Native : R.Runtime_Status := (Present => False)) is
         Before : constant T.unsigned := Calls (Build);
         Info_Before : constant T.unsigned := Calls (Info);
      begin
         Outcome (P.Build (Owner, Devices, Options, Budget), Kind, Native);
         Check (Calls (Build) = Before and then ((Calls (Info) /= Info_Before) = Queries), "local build rejection");
         Pass;
      end Reject;

      procedure Log (Mode : T.unsigned; Kind : R.Outcome_Kind; Value : String := "";
                     Budget : D.Limits := D.Default_Limits; Native : R.Runtime_Status := (Present => False);
                     Expected_Calls : T.unsigned := 2) is
         Before : constant T.unsigned := Calls (Build_Info);
      begin
         Text (ID, Mode);
         declare
            Reply : constant R.Strings.Result := P.Build_Log (Owner, A, Budget);
         begin
            Outcome ((Reply.Kind, Reply.Status), Kind, Native);
            if Kind = R.Success then
               Check (Reply.Value = Value, "diagnostic text");
            end if;
            Check (Calls (Build_Info) = Before + Expected_Calls, "bounded query call count");
         end;
         Pass;
      end Log;

      procedure Status (Native : CL.Build_Status; Meaning : P.Build_State) is
         Reply : constant P.Build_Statuses.Result := P.Build_Status (Owner, A);
      begin
         Outcome ((Reply.Kind, Reply.Status));
         Check (Reply.Value.Code = Native and then Reply.Value.State = Meaning, "signed compilation status"); Pass;
      end Status;
   begin
      Reject ([A], "", R.Invalid_Argument);
      declare
         Before : constant T.unsigned := Calls (Build_Info);
      begin
         Check (P.Build_Log (Owner, A).Kind = R.Invalid_Argument and then Calls (Build_Info) = Before,
                "closed diagnostic query"); Pass;
      end;
      New_Context (Parent);
      New_Program (Owner, Parent);
      ID := P.Borrow (Owner);
      Check (P.Number_Of_Devices (Owner).Value = 2 and then P.Associated_Devices (Owner).Value = [A, Z],
             "native device order/count"); Pass;
      Reject (Empty, "", R.Invalid_Argument);
      Reject ([Null_Device], "", R.Invalid_Argument);
      Reject ([A, A], "", R.Invalid_Argument);
      Reject ([Other], "", R.Invalid_Argument, Queries => True);
      Reject ([A, Z], "", R.Resource_Limit, (Max_Devices => 1, others => <>));
      Reject ([A], "", R.Resource_Limit, (Max_Device_Bytes => 1, others => <>));
      Reject ([A], Option, R.Resource_Limit, (Max_Option_Bytes => Option'Length - 1, others => <>));
      Reject ([A], "A" & ASCII.NUL, R.Invalid_Argument);
      Meta (ID, 1); Reject ([A], "", R.Runtime_Failure, Queries => True, Native => (True, CL.Out_Of_Resources));
      Meta (ID, 2); Reject ([A], "", R.Inconsistent_Response, Queries => True);
      Meta (ID, 3); Reject ([A], "", R.Inconsistent_Response, Queries => True);
      Meta (ID, 4); Reject ([A], "", R.Runtime_Failure, Queries => True, Native => (True, CL.Invalid_Program));
      Meta (ID, 5); Reject ([A], "", R.Inconsistent_Response, Queries => True);
      Meta (ID, 6); Reject ([A], "", R.Inconsistent_Response, Queries => True);
      Meta (ID, 7); Reject ([A], "", R.Inconsistent_Response, Queries => True);
      Meta (ID, 0); Reject ([A], "", R.Resource_Limit,
        (Information => (Max_Devices => 1, others => <>), others => <>), Queries => True);
      Meta (ID, 0);
      Status (CL.Build_None, P.None);
      Log (0, R.Success);
      Expect_Build (ID, 2, Dev (1), Dev (0), Native_Option (0)'Address, CL.Build_Program_Failure);
      Outcome (P.Build (Owner, [7 => Z, 8 => A], Option, (Max_Option_Bytes => Option'Length, others => <>)),
               R.Runtime_Failure, (True, CL.Build_Program_Failure));
      Check (P.Is_Open (Owner), "owner closed on failed compilation"); Pass;
      Status (CL.Build_Error, P.Error);
      Log (0, R.Success, Failure_Log);
      Expect_Build (ID, 1, Dev (0), CL.Null_Device, System.Null_Address, CL.Success);
      Outcome (P.Build (Owner, [A]), Native => (True, CL.Success)); Pass;
      Status (CL.Build_Success, P.Success);
      Check (P.Build_Options (Owner, A).Value = "" and then P.Build_Options (Owner, Z).Value = Option,
             "per-device options"); Pass;
      Check (P.Build_Log (Owner, A).Value = Build_Log and then P.Build_Log (Owner, Z).Value = Failure_Log,
             "per-device logs"); Pass;
      State (ID, 0, CL.Build_In_Progress); Status (CL.Build_In_Progress, P.In_Progress);
      State (ID, 0, -217); Status (-217, P.Unrecognized);
      Text (ID, 11);
      declare
         Malformed : constant P.Build_Statuses.Result := P.Build_Status (Owner, A);
      begin
         Outcome ((Malformed.Kind, Malformed.Status), R.Inconsistent_Response); Pass;
      end;
      declare
         Invalid : constant P.Build_Statuses.Result := P.Build_Status (Owner, Other);
         Before : constant T.unsigned := Calls (Build_Info);
      begin
         Outcome ((Invalid.Kind, Invalid.Status), R.Runtime_Failure, (True, CL.Invalid_Device)); Pass;
         Check (P.Build_Status (Owner, Null_Device).Kind = R.Invalid_Argument and then
                  P.Build_Options (Owner, Null_Device).Kind = R.Invalid_Argument and then Calls (Build_Info) = Before,
                "null device query reached native"); Pass;
      end;
      Log (1, R.Success, "grown", Expected_Calls => 4);
      Log (2, R.Success, "short", Expected_Calls => 3);
      Log (3, R.Inconsistent_Response);
      Log (4, R.Inconsistent_Response);
      Log (5, R.Retry_Exhausted, Native => (True, CL.Invalid_Value), Expected_Calls => 7);
      Log (6, R.Resource_Limit, Expected_Calls => 1);
      Log (7, R.Runtime_Failure, Native => (True, CL.Invalid_Program), Expected_Calls => 1);
      Log (8, R.Inconsistent_Response);
      Log (9, R.Inconsistent_Response, Expected_Calls => 1);
      Log (10, R.Runtime_Failure, Native => (True, CL.Out_Of_Resources));
      Log (0, R.Resource_Limit, Budget => (Max_Information_Bytes => Build_Log'Length, others => <>),
           Expected_Calls => 1);
      Log (0, R.Success, Build_Log, Budget => (Max_Information_Bytes => Build_Log'Length + 1, others => <>));
      Close (Owner);
   end Builds_And_Diagnostics;

   --  Build admits exactly the identities the program reports. The fixture
   --  stands for a root (0), two of its sub-devices (1, 2) and a sub-device
   --  of the first (3); any device query made to relate them aborts.
   procedure Sub_Device_Admission is
      Root : constant D.Device := A;
      First : constant D.Device := Z;
      Sibling : constant D.Device := Other;
      Nested : constant D.Device := V.View (Dev (3));

      --  The close-on-failure mutant requires a variable actual for Build.
      procedure Rejected (Owner : in out P.Program; Devices : DD.Device_List; Label : String) is
         Before : constant T.unsigned := Calls (Build);
      begin
         Outcome (P.Build (Owner, Devices), R.Invalid_Argument);
         Check (Calls (Build) = Before, Label & " reached the compiler"); Pass;
      end Rejected;
   begin
      declare
         Parent : C.Context;
         Owner : P.Program;
      begin
         New_Context (Parent, [First]);
         New_Program (Owner, Parent);
         Check (P.Associated_Devices (Owner).Value = [First], "associated sub-device");
         Rejected (Owner, [Sibling], "unlisted sibling");
         Rejected (Owner, [Root], "unlisted root");
         Rejected (Owner, [Nested], "unlisted nested sub-device");
         Rejected (Owner, [First, Sibling], "listed device with unlisted sibling");
         Expect_Build (P.Borrow (Owner), 1, Dev (1), CL.Null_Device, System.Null_Address, CL.Success);
         Outcome (P.Build (Owner, [First]), Native => (True, CL.Success)); Pass;
      end;
      declare
         Parent : C.Context;
         Owner : P.Program;
      begin
         New_Context (Parent, [First, Sibling]);
         New_Program (Owner, Parent);
         Expect_Build (P.Borrow (Owner), 2, Dev (2), Dev (1), System.Null_Address, CL.Success);
         Outcome (P.Build (Owner, [Sibling, First]), Native => (True, CL.Success)); Pass;
      end;
      --  A runtime reporting the root for a sub-device context (seen on PoCL).
      declare
         Parent : C.Context;
         Owner : P.Program;
      begin
         New_Context (Parent, [First]);
         New_Program (Owner, Parent);
         Meta (P.Borrow (Owner), 8);
         Check (P.Associated_Devices (Owner).Value = [Root], "reported root");
         Rejected (Owner, [First], "sub-device missing from the reported list");
         Expect_Build (P.Borrow (Owner), 1, Dev (0), CL.Null_Device, System.Null_Address, CL.Success);
         Outcome (P.Build (Owner, P.Associated_Devices (Owner).Value), Native => (True, CL.Success)); Pass;
      end;
   end Sub_Device_Admission;

   procedure Concurrent is
      Parent_A, Parent_Z : C.Context;
      X, Y : P.Program;
      Good, Bad : Boolean := False;
   begin
      New_Context (Parent_A, [A]); New_Context (Parent_Z, [Other]);
      New_Program (X, Parent_A); New_Program (Y, Parent_Z, Alternate);
      Expect_Build (P.Borrow (X), 1, Dev (0), CL.Null_Device, Native_Option (0)'Address, CL.Success, 1);
      Expect_Build (P.Borrow (Y), 1, Dev (2), CL.Null_Device, Other_Option (0)'Address, CL.Build_Program_Failure, 1);
      declare
         task First;
         task Second;
         task body First is
         begin
            Outcome (P.Build (X, [A], Option), Native => (True, CL.Success));
            Check (P.Build_Log (X, A).Value = "built" & ASCII.LF & "notes", "first concurrent log");
            Good := True;
         end First;
         task body Second is
         begin
            Outcome (P.Build (Y, [Other], "-D OTHER=1"), R.Runtime_Failure, (True, CL.Build_Program_Failure));
            Check (P.Build_Log (Y, Other).Value = "first error" & ASCII.LF & "second error", "second concurrent log");
            Bad := True;
         end Second;
      begin
         null;
      end;
      Check (Good and Bad, "independent concurrent builds and logs"); Pass;
      --  Closing one must leave the other open. Y is finalized on scope exit.
      Close (X);
      Check (P.Is_Open (Y) and then P.Associated_Devices (Y).Value = [Other], "independent owner after close"); Pass;
   end Concurrent;
begin
   Creation;
   Attachments_And_References;
   Builds_And_Diagnostics;
   Sub_Device_Admission;
   Concurrent;
   Done;
   Ada.Text_IO.Put_Line ("PASS:" & Scenarios'Image & " deterministic program scenarios");
end Program_Mock;