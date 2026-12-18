--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with Ada.Unchecked_Conversion;
with OpenCL.Contexts;
with OpenCL.Discovery.Borrowing;
with OpenCL.Kernels;
with OpenCL.Programs;
with OpenCL.Raw;
with OpenCL.Results;

procedure Kernel_Mock is
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package K renames OpenCL.Kernels;
   package P renames OpenCL.Programs;
   package CL renames OpenCL.Raw;
   package R renames OpenCL.Results;
   package Views renames D.Borrowing;
   use type CL.Context, CL.Program, CL.Kernel, CL.UInt, CL.Int, CL.Size_T, D.Count, D.Byte_Count,
            K.Work_Group_Dimensions, R.Outcome_Kind;

   function Platform return CL.Platform_ID with Import, Convention => C, External_Name => "k_mock_platform";
   function View_Platform is new Ada.Unchecked_Conversion (CL.Platform_ID, D.Platform);
   function Device_ID (Index : CL.UInt) return CL.Device_ID
     with Import, Convention => C, External_Name => "k_mock_device";
   function Calls (Index : CL.UInt) return CL.UInt with Import, Convention => C, External_Name => "k_mock_calls";
   procedure Mode (Index : CL.UInt) with Import, Convention => C, External_Name => "k_mock_mode";
   procedure Concurrent (Enabled : CL.Int) with Import, Convention => C, External_Name => "k_mock_concurrent";
   function Attached (ID : CL.Program) return CL.UInt with Import, Convention => C, External_Name => "k_mock_attached";
   function Program_Refs (ID : CL.Program) return CL.UInt
     with Import, Convention => C, External_Name => "k_mock_program_refs";
   function Context_Refs (ID : CL.Context) return CL.UInt
     with Import, Convention => C, External_Name => "k_mock_context_refs";
   function Kernel_Refs (ID : CL.Kernel) return CL.UInt
     with Import, Convention => C, External_Name => "k_mock_kernel_refs";
   procedure Check_Fresh (ID : CL.Kernel) with Import, Convention => C, External_Name => "k_mock_fresh";
   function Overlaps return CL.UInt with Import, Convention => C, External_Name => "k_mock_overlaps";

   Create_Calls : constant := 0;
   Release_Calls : constant := 1;
   Retain_Calls : constant := 2;
   Info_Calls : constant := 3;
   Group_Calls : constant := 4;
   Program_Release_Calls : constant := 5;
   Build_Calls : constant := 7;
   Device : constant D.Device := Views.View (Device_ID (0));
   Other_Device : constant D.Device := Views.View (Device_ID (1));
   No_Device : D.Device;
   Tiny : constant D.Limits := (Max_Information_Bytes => 1, others => <>);
   Once : constant D.Limits := (Max_Attempts => 1, others => <>);
   Large : constant := 2 ** 40;
   Scenarios : Natural := 0;
   State : R.Outcome;

   procedure Check (Condition : Boolean; Label : String) is
   begin
      if not Condition then
         --  Emit the original assertion before unwinding owners: a faulty
         --  implementation under mutation can also fail during cleanup.
         Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, Label);
         raise Program_Error with Label;
      end if;
   end Check;

   procedure Scenario (Condition : Boolean; Label : String) is
   begin
      Check (Condition, Label);
      Scenarios := Scenarios + 1;
   end Scenario;

   procedure Status (Reply : R.Outcome; Expected : R.Outcome_Kind; Code : CL.Int; Label : String) is
   begin
      Check (Reply.Kind = Expected and then Reply.Status.Present and then Reply.Status.Code = Code, Label);
   end Status;

   procedure Parent (Context : in out C.Context; Program : in out P.Program; Dev : D.Device) is
      Reply : R.Outcome;
   begin
      C.Create (Context, View_Platform (Platform), [Dev], Reply);
      Check (Reply.Kind = R.Success, "create fixture context");
      P.Create_From_Source (Program, Context, "source", Reply);
      Check (Reply.Kind = R.Success, "create fixture program");
   end Parent;

   procedure Built (Program : P.Program; Dev : D.Device) is
   begin
      Status (P.Build (Program, [Dev]), R.Success, CL.Success, "build fixture program");
   end Built;

   procedure Create (Owner : in out K.Kernel; Program : P.Program; Name : String) is
      Reply : R.Outcome;
   begin
      K.Create (Owner, Program, Name, Reply);
      Status (Reply, R.Success, CL.Success, "create fixture kernel");
      Check (K.Is_Open (Owner) and then K.Borrow (Owner) /= CL.Null_Kernel, "publish created kernel");
      Check_Fresh (K.Borrow (Owner));
   end Create;

   procedure Close (Owner : in out K.Kernel) is
      Reply : R.Outcome;
   begin
      K.Close (Owner, Reply);
      Check (Reply.Kind = R.Success, "close fixture kernel");
      Check (not K.Is_Open (Owner) and then K.Borrow (Owner) = CL.Null_Kernel, "kernel owner not cleared");
   end Close;

   procedure Life (Explicit : Boolean) is
      A, B : K.Kernel;
      CID : CL.Context;
      PID : CL.Program;
      AID, BID : CL.Kernel;
      Drops : constant CL.UInt := Calls (Program_Release_Calls);
      Rels : constant CL.UInt := Calls (Release_Calls);
      Reply : R.Outcome;
   begin
      declare
         Context : C.Context;
      begin
         declare
            Program : P.Program;
         begin
            Parent (Context, Program, Device);
            CID := C.Borrow (Context);
            PID := P.Borrow (Program);
            Built (Program, Device);
            Create (A, Program, "alpha");
            Create (B, Program, "beta");
            AID := K.Borrow (A);
            BID := K.Borrow (B);
            Scenario (AID /= BID and then Kernel_Refs (AID) = 1 and then Kernel_Refs (BID) = 1 and then
                      Attached (PID) = 2 and then Program_Refs (PID) = 3 and then Context_Refs (CID) = 2,
                      "exact native attachment and sibling identities");
            Status (P.Build (Program, [Device]), R.Runtime_Failure, CL.Invalid_Operation, "native rebuild gate");
            Scenario (P.Is_Open (Program), "build error preserves program");
            if Explicit then
               P.Close (Program, Reply);
               Check (Reply.Kind = R.Success and then not P.Is_Open (Program), "explicit program close");
            end if;
         end;
         Scenario (K.Associated_Program (B).Value = PID and then Program_Refs (PID) = 2 and then
                   Attached (PID) = 2 and then Calls (Program_Release_Calls) = Drops + 1,
                   "program remains attached after Ada owner empties");
         if Explicit then
            C.Close (Context, Reply);
            Check (Reply.Kind = R.Success and then not C.Is_Open (Context), "explicit context close");
         end if;
      end;
      Scenario (K.Associated_Context (B).Value = CID and then Context_Refs (CID) = 1 and then
                K.Function_Name (A).Value = "alpha" and then K.Work_Group_Size (B, Device).Value = CL.Size_T'Last - 12,
                "transitive context attachment supports queries");
      Check (CL.Retain_Kernel (BID) = CL.Success, "external native kernel retain");
      Scenario (Kernel_Refs (BID) = 2 and then Attached (PID) = 2, "external retain does not add attachment");
      Close (A);
      Scenario (Kernel_Refs (AID) = 0 and then Kernel_Refs (BID) = 2 and then Attached (PID) = 1 and then
                Program_Refs (PID) = 1 and then Context_Refs (CID) = 1 and then
                K.Function_Name (B).Value = "beta", "sibling survives release");
      Close (A);
      Scenario (Calls (Release_Calls) = Rels + 1, "repeated close makes no native call");
      Close (B);
      Scenario (Calls (Release_Calls) = Rels + 2 and then Kernel_Refs (BID) = 1 and then Attached (PID) = 1,
                "external kernel reference survives owner close");
      Check (CL.Release_Kernel (BID) = CL.Success, "external native kernel release");
      Scenario (Calls (Program_Release_Calls) = Drops + 1 and then Kernel_Refs (BID) = 0 and then Attached (PID) = 0
                and then Program_Refs (PID) = 0 and then Context_Refs (CID) = 0,
                "final release removes both native attachments without Ada releases");
   end Life;

   procedure Metadata (A, B : K.Kernel; PID : CL.Program; CID : CL.Context) is
      function Name (Expected : String; Fill_Calls : CL.UInt) return Boolean is
         Before : constant CL.UInt := Calls (Info_Calls);
         Value : constant R.Strings.Result := K.Function_Name (A);
      begin
         return Value.Kind = R.Success and then Value.Value = Expected and then Calls (Info_Calls) = Before + Fill_Calls;
      end Name;

      procedure Bad_Name (Test : CL.UInt; Expected : R.Outcome_Kind; Label : String; Limit : D.Limits := D.Default_Limits)
      is
      begin
         Mode (Test);
         declare
            Reply : constant R.Strings.Result := K.Function_Name (A, Limit);
         begin
            Scenario (Reply.Kind = Expected and then Reply.Length = 0, Label);
         end;
         Mode (0);
      end Bad_Name;
      Before : CL.UInt;
   begin
      Scenario (Name ("alpha", 2) and then K.Function_Name (B).Value = "beta", "distinct function names");
      Scenario (K.Number_Of_Arguments (A).Value = 0, "zero arguments");
      Scenario (K.Number_Of_Arguments (B).Value = D.Count'Last, "full-width argument count");
      Scenario (K.Reference_Count (B).Value = D.Count'Last - 3, "full-width reference count");
      Scenario (K.Associated_Program (A).Value = PID, "exact borrowed program identity");
      Scenario (K.Associated_Context (A).Value = CID, "exact borrowed context identity");
      Scenario (K.Attributes (A).Value = "", "valid empty attributes");
      Scenario (K.Attributes (B).Value = "fixture attribute", "distinct attributes");
      Mode (11);
      Scenario (Name ("alpha", 4), "confirmed growth and retry");
      Mode (20);
      Scenario (Name ("alpha", 3), "confirmed shrinkage and retry");
      Bad_Name (9, R.Inconsistent_Response, "missing native terminator");
      Bad_Name (10, R.Inconsistent_Response, "oversized native string count");
      Bad_Name (17, R.Inconsistent_Response, "zero-byte string reply");
      Bad_Name (18, R.Inconsistent_Response, "empty function name");
      Bad_Name (21, R.Inconsistent_Response, "embedded native NUL");
      Bad_Name (12, R.Retry_Exhausted, "growth retry exhaustion", Once);
      Bad_Name (13, R.Resource_Limit, "unrepresentable native string size");
      Before := Calls (Info_Calls);
      Bad_Name (0, R.Resource_Limit, "string budget", Tiny);
      Scenario (Calls (Info_Calls) = Before + 1, "string budget blocks fill");
      Before := Calls (Info_Calls);
      Scenario (K.Associated_Program (A, Tiny).Kind = R.Resource_Limit and then Calls (Info_Calls) = Before,
                "fixed metadata budget blocks query");
      Mode (6);
      Scenario (K.Associated_Context (A).Kind = R.Inconsistent_Response, "null associated context");
      Mode (7);
      Scenario (K.Associated_Program (A).Kind = R.Inconsistent_Response, "null associated program");
      Mode (19);
      Scenario (K.Number_Of_Arguments (A).Kind = R.Inconsistent_Response, "short native count reply");
      Mode (8);
      declare
         Reply : constant K.Counts.Result := K.Reference_Count (A);
      begin
         Status ((Reply.Kind, Reply.Status), R.Runtime_Failure, CL.Invalid_Kernel, "native information error");
         Scenarios := Scenarios + 1;
      end;
      Mode (16);
      declare
         Reply : constant R.Strings.Result := K.Attributes (A);
      begin
         Status ((Reply.Kind, Reply.Status), R.Runtime_Failure, CL.Invalid_Value, "native unsupported attributes");
         Scenarios := Scenarios + 1;
      end;
      Mode (0);
   end Metadata;

   procedure Work_Groups (A, B : K.Kernel) is
      Before : CL.UInt;
   begin
      Scenario (K.Work_Group_Size (A, Device).Kind = R.Success and then
                K.Work_Group_Size (A, Device).Value = CL.Size_T'Last - 11, "exact device and full-width group size");
      Scenario (K.Work_Group_Size (B, Device).Value = CL.Size_T'Last - 12, "distinct kernel/device pair");
      Scenario (K.Preferred_Work_Group_Size_Multiple (B, Device).Value = Large + 2, "full-width preferred multiple");
      Scenario (K.Local_Memory_Size (A, Device).Value = 16#FEDC_BA98_7654_3211#, "full-width local memory");
      Scenario (K.Private_Memory_Size (A, Device).Value = D.Byte_Count'Last - 1, "full-width private memory");
      Scenario (K.Compile_Work_Group_Size (A, Device).Value = [0, 0, 0], "all-zero compile dimensions");
      Scenario (K.Compile_Work_Group_Size (B, Device).Value = [Large + 7, 23, 41], "ordered compile dimensions");
      Before := Calls (Group_Calls);
      Scenario (K.Work_Group_Size (A, No_Device).Kind = R.Invalid_Argument and then Calls (Group_Calls) = Before,
                "null device must not cross native boundary");
      Scenario (K.Compile_Work_Group_Size (B, Device, Tiny).Kind = R.Resource_Limit and then
                Calls (Group_Calls) = Before, "dimension budget blocks native query");
      declare
         Reply : constant K.Sizes.Result := K.Work_Group_Size (A, Other_Device);
      begin
         Status ((Reply.Kind, Reply.Status), R.Runtime_Failure, CL.Invalid_Device, "incompatible device status");
         Scenarios := Scenarios + 1;
      end;
      Mode (14);
      Scenario (K.Compile_Work_Group_Size (B, Device).Kind = R.Inconsistent_Response, "truncated compile dimensions");
      Mode (15);
      Scenario (K.Compile_Work_Group_Size (B, Device).Kind = R.Inconsistent_Response, "oversized compile dimensions");
      Mode (16);
      declare
         Reply : constant K.Memory_Sizes.Result := K.Private_Memory_Size (B, Device);
      begin
         Status ((Reply.Kind, Reply.Status), R.Runtime_Failure, CL.Invalid_Value, "native unsupported group selector");
         Scenarios := Scenarios + 1;
      end;
      Mode (0);
   end Work_Groups;

   Context : C.Context;
   Program, Empty_Program : P.Program;
   A, B : K.Kernel;
   PID : CL.Program;
   CID : CL.Context;
   Native : CL.Kernel;
   Before : CL.UInt;

   procedure Rejected (Name : String; Expected : R.Outcome_Kind; Label : String;
                       Budget : D.Native_Size := K.Default_Max_Name_Bytes) is
      Calls_Before : constant CL.UInt := Calls (Create_Calls);
   begin
      K.Create (A, Program, Name, State, Budget);
      Scenario (State.Kind = Expected and then not State.Status.Present and then Calls (Create_Calls) = Calls_Before,
                Label);
   end Rejected;
begin
   Scenario (not K.Is_Open (A) and then K.Borrow (A) = CL.Null_Kernel, "initial owner empty");
   Close (A);
   Scenario (Calls (Release_Calls) = 0, "empty close makes no native call");
   Scenario (K.Function_Name (A).Kind = R.Invalid_Argument and then K.Number_Of_Arguments (A).Kind = R.Invalid_Argument
             and then K.Work_Group_Size (A, Device).Kind = R.Invalid_Argument and then
             Calls (Info_Calls) = 0 and then Calls (Group_Calls) = 0, "empty query makes no native call");
   K.Create (A, Empty_Program, "alpha", State);
   Scenario (State.Kind = R.Invalid_Argument and then not State.Status.Present and then Calls (Create_Calls) = 0,
             "closed Program rejected locally");
   Parent (Context, Program, Device);
   PID := P.Borrow (Program);
   CID := C.Borrow (Context);
   Rejected ("", R.Invalid_Argument, "reject empty name locally");
   Rejected ("a" & ASCII.NUL & "b", R.Invalid_Argument, "reject embedded NUL locally");
   Rejected ("alpha", R.Resource_Limit, "name budget includes NUL", 5);
   Rejected ([1 .. 4_096 => 'x'], R.Resource_Limit, "default name budget rejects excess");
   K.Create (A, Program, "alpha", State);
   Status (State, R.Runtime_Failure, CL.Invalid_Program_Executable, "native missing executable status");
   Scenario (not K.Is_Open (A) and then Calls (Build_Calls) = 0, "no implicit build");
   Built (Program, Device);
   K.Create (A, Program, "!", State);
   Status (State, R.Runtime_Failure, CL.Invalid_Kernel_Name, "native invalid name status");
   Scenario (not K.Is_Open (A), "native invalid name leaves owner empty");
   Mode (5);
   K.Create (A, Program, "alpha", State);
   Status (State, R.Runtime_Failure, CL.Invalid_Kernel_Definition, "native definition status");
   Scenario (not K.Is_Open (A), "incompatible definition leaves owner empty");
   Before := Calls (Release_Calls);
   Mode (2);
   K.Create (A, Program, "alpha", State);
   Status (State, R.Inconsistent_Response, CL.Success, "null successful creation");
   Scenario (not K.Is_Open (A), "null success rejected");
   Mode (3);
   K.Create (A, Program, "alpha", State);
   Status (State, R.Inconsistent_Response, CL.Invalid_Kernel_Name, "nonnull failed creation");
   Scenario (not K.Is_Open (A), "published ownership after failed creation");
   Mode (4);
   K.Create (A, Program, "alpha", State);
   Scenario (State.Kind = R.Inconsistent_Response and then not State.Status.Present and then not K.Is_Open (A)
             and then Calls (Release_Calls) = Before and then Attached (PID) = 0, "unwritten status and no guessed release");
   Mode (0);
   declare
      Special : constant String (29 .. 32) := "v " & Character'Val (16#E9#) & " ";
   begin
      Create (A, Program, Special);
      Scenario (Kernel_Refs (K.Borrow (A)) = 1, "exact nondefault bounds and unmodified name bytes");
      Close (A);
      Check (Program_Refs (PID) > 0, "kernel cleanup released the owner's program reference");
   end;
   Create (A, Program, [1 .. 4_095 => 'x']);
   Scenario (Attached (PID) = 1, "exact 4096-byte storage boundary");
   Close (A);
   Create (A, Program, "alpha");
   Native := K.Borrow (A);
   Rejected ("beta", R.Invalid_Argument, "existing owner rejected locally");
   Scenario (Native = K.Borrow (A) and then Kernel_Refs (Native) = 1 and then Calls (Retain_Calls) = 0,
             "exactly one owned native reference");
   Create (B, Program, "beta");
   Metadata (A, B, PID, CID);
   Work_Groups (A, B);
   Mode (1);
   Before := Calls (Release_Calls);
   K.Close (A, State);
   Status (State, R.Runtime_Failure, CL.Out_Of_Resources, "failed kernel release status");
   Scenario (Calls (Release_Calls) = Before + 1 and then K.Borrow (A) = Native and then Kernel_Refs (Native) = 1,
             "failed release preserves ownership for retry");
   Mode (0);
   Close (A);
   Scenario (Calls (Release_Calls) = Before + 2 and then Kernel_Refs (Native) = 0, "release retry succeeds");
   Close (B);
   Before := Calls (Release_Calls);
   declare
      Scoped : K.Kernel;
   begin
      Create (Scoped, Program, "alpha");
      Native := K.Borrow (Scoped);
   end;
   Scenario (Calls (Release_Calls) = Before + 1 and then Kernel_Refs (Native) = 0, "scope finalization releases once");
   declare
      Early_Exit : exception;
   begin
      declare
         Scoped : K.Kernel;
      begin
         Create (Scoped, Program, "alpha");
         Native := K.Borrow (Scoped);
         raise Early_Exit;
      end;
   exception
      when Early_Exit =>
         Scenario (Calls (Release_Calls) = Before + 2 and then Kernel_Refs (Native) = 0, "early scope exit finalizes");
   end;
   declare
      Scoped : K.Kernel;
   begin
      Create (Scoped, Program, "alpha");
      Native := K.Borrow (Scoped);
      Mode (1);
   end;
   Scenario (Calls (Release_Calls) = Before + 3 and then Kernel_Refs (Native) = 1, "failed finalization tries only once");
   Mode (0);
   Check (CL.Release_Kernel (Native) = CL.Success, "fixture recovers injected failed release");
   Life (True);
   Life (False);

   declare
      Other_Context : C.Context;
      Other_Program : P.Program;
   begin
      Parent (Other_Context, Other_Program, Other_Device);
      Built (Other_Program, Other_Device);
      Create (A, Program, "alpha");
      Create (B, Other_Program, "beta");
      Scenario (K.Associated_Program (A).Value = PID and then
                K.Associated_Program (B).Value = P.Borrow (Other_Program) and then
                K.Work_Group_Size (B, Other_Device).Value = CL.Size_T'Last - 22, "separate programs and devices");
      Concurrent (1);
      declare
         task Name_Query is entry Join; end Name_Query;
         task Group_Query is entry Join; end Group_Query;
         task body Name_Query is
            Reply : constant R.Strings.Result := K.Function_Name (A);
         begin
            Check (Reply.Kind = R.Success and then Reply.Value = "alpha", "overlapping string result");
            accept Join;
         end Name_Query;
         task body Group_Query is
            Reply : constant K.Dimension_Results.Result := K.Compile_Work_Group_Size (B, Other_Device);
         begin
            Check (Reply.Kind = R.Success and then Reply.Value = [Large + 7, 23, 41], "overlapping dimension result");
            accept Join;
         end Group_Query;
      begin
         Name_Query.Join;
         Group_Query.Join;
      end;
      Concurrent (0);
      Scenario (Overlaps = 1, "deterministic concurrent string and work-group storage rendezvous");
      Close (A);
      Close (B);
   end;
   Ada.Text_IO.Put_Line ("PASS:" & Scenarios'Image & " deterministic kernel scenarios");
end Kernel_Mock;