--  SPDX-License-Identifier: Apache-2.0
with Ada.Text_IO;
with Interfaces.C;
with OpenCL.Buffers;
with OpenCL.Contexts;
with OpenCL.Discovery.Borrowing;
with OpenCL.Discovery.Platforms;
with OpenCL.Kernels;
with OpenCL.Programs;
with OpenCL.Raw;
with OpenCL.Results;

procedure Argument_Mock is
   package B renames OpenCL.Buffers;
   package C renames OpenCL.Contexts;
   package CL renames OpenCL.Raw;
   package D renames OpenCL.Discovery;
   package K renames OpenCL.Kernels;
   package P renames OpenCL.Programs;
   package R renames OpenCL.Results;
   subtype Unsigned is Interfaces.C.unsigned;
   use type CL.Char, CL.Short, CL.Int, CL.UInt, CL.Long, CL.Float, CL.Mem, D.Count, D.Byte_Count, K.Binding_Kind,
            K.Scalar_Representation,
            R.Outcome_Kind, Unsigned;

   function Device return CL.Device_ID with Import, Convention => C, External_Name => "a_device";
   function Refs (M : CL.Mem) return Unsigned with Import, Convention => C, External_Name => "a_refs";
   function Mem_Releases (M : CL.Mem) return Unsigned with Import, Convention => C, External_Name => "a_mem_releases";
   function Calls (ID : CL.Kernel) return Unsigned with Import, Convention => C, External_Name => "a_calls";
   function Releases (ID : CL.Kernel) return Unsigned with Import, Convention => C, External_Name => "a_releases";
   function Kernel_Refs (ID : CL.Kernel) return Unsigned with Import, Convention => C, External_Name => "a_kernel_refs";
   function Overlaps return Unsigned with Import, Convention => C, External_Name => "a_overlaps";
   function Slot (ID : CL.Kernel; Index : CL.UInt) return Unsigned
     with Import, Convention => C, External_Name => "a_slot";
   function Slot_Buffer (ID : CL.Kernel; Index : CL.UInt) return CL.Mem
     with Import, Convention => C, External_Name => "a_slot_buffer";
   procedure Count (ID : CL.Kernel; N : CL.UInt) with Import, Convention => C, External_Name => "a_count";
   procedure Fail_Kernel (ID : CL.Kernel) with Import, Convention => C, External_Name => "a_fail_kernel";
   procedure Fail_Release (M : CL.Mem; Attempts : Unsigned) with Import, Convention => C,
     External_Name => "a_fail_release";
   procedure Fail_Retain (M : CL.Mem) with Import, Convention => C, External_Name => "a_fail_retain";
   procedure Fail_Info (M : CL.Mem) with Import, Convention => C, External_Name => "a_fail_info";
   procedure Fail_Kernel_Info (ID : CL.Kernel) with Import, Convention => C, External_Name => "a_fail_kernel_info";
   procedure Done with Import, Convention => C, External_Name => "a_done";
   procedure Expect
     (ID : CL.Kernel; Kind : Unsigned; Index : CL.UInt; Size : CL.Size_T; Alignment : Unsigned := 0;
      Bits : D.Byte_Count := 0; Memory : CL.Mem := CL.Null_Mem; Code : CL.Int := CL.Success;
      Clear : Unsigned := 0; Overlap : Unsigned := 0)
     with Import, Convention => C, External_Name => "a_expect";

   S : constant Unsigned := 1;
   M : constant Unsigned := 2;
   L : constant Unsigned := 3;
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

   function Native (Result : R.Outcome; Code : CL.Int) return Boolean is
     (Result.Kind = (if Code = CL.Success then R.Success else R.Runtime_Failure) and then
      Result.Status.Present and then Result.Status.Code = Code);

   procedure Assigned (Result : K.Assignment_Result; Label : String) is
   begin
      Check (Native (Result.Assignment, CL.Success) and then Result.Cleanup.Kind = R.Success, Label);
   end Assigned;

   procedure Make (Owner : in out B.Buffer; Context : C.Context) is
      Result : R.Outcome;
   begin
      B.Create (Owner, Context, 257, B.Read_Write, Result);
      OK (Result, "buffer creation");
   end Make;

   procedure Open_Kernel (Owner : in out K.Kernel; Program : P.Program; Name : String := "arguments") is
      Result : R.Outcome;
   begin
      K.Create (Owner, Program, Name, Result);
      OK (Result, "kernel creation");
   end Open_Kernel;

   procedure Set_Buffer
     (Owner : in out K.Kernel; Index : CL.UInt; Value : B.Buffer; Result : out K.Assignment_Result;
      Code : CL.Int := CL.Success; Clear : Unsigned := 0; Overlap : Unsigned := 0) is
   begin
      Expect (K.Borrow (Owner), M, Index, 8, 8, Memory => B.Borrow (Value), Code => Code,
              Clear => Clear, Overlap => Overlap);
      K.Set_Argument (Owner, Index, Value, Result);
   end Set_Buffer;

   procedure Scalars (Program : P.Program) is
      Kernel : K.Kernel;
      Reply : K.Assignment_Result;
      ID : CL.Kernel;
      generic
         type T is private;
         with procedure Set (Owner : in out K.Kernel; Index : CL.UInt; Value : T;
                             Result : out K.Assignment_Result; Limits : K.Argument_Limits);
      procedure Probe (Index : CL.UInt; Value : T; Size : CL.Size_T; Bits : D.Byte_Count;
                       Representation : K.Scalar_Representation);
      procedure Probe (Index : CL.UInt; Value : T; Size : CL.Size_T; Bits : D.Byte_Count;
                       Representation : K.Scalar_Representation) is
      begin
         Expect (ID, S, Index, Size, Unsigned (Size), Bits);
         Set (Kernel, Index, Value, Reply, K.Default_Argument_Limits);
         Assigned (Reply, "scalar native success");
         declare
            State : constant K.Binding_State := K.Argument_State (Kernel, Index).Value;
         begin
            Check (State.Kind = K.Scalar and then State.Representation = Representation, "scalar metadata");
         end;
      end Probe;
      procedure Char is new Probe (CL.Char, K.Set_Argument);
      procedure UChar is new Probe (CL.UChar, K.Set_Argument);
      procedure Short is new Probe (CL.Short, K.Set_Argument);
      procedure UShort is new Probe (CL.UShort, K.Set_Argument);
      procedure Int is new Probe (CL.Int, K.Set_Argument);
      procedure UInt is new Probe (CL.UInt, K.Set_Argument);
      procedure Long is new Probe (CL.Long, K.Set_Argument);
      procedure ULong is new Probe (CL.ULong, K.Set_Argument);
      procedure Float is new Probe (CL.Float, K.Set_Argument);
      procedure Double is new Probe (CL.Double, K.Set_Argument);
   begin
      K.Set_Argument (Kernel, 0, CL.Int'(0), Reply);
      Check (Reply.Assignment.Kind = R.Invalid_Argument, "closed kernel rejected");
      Open_Kernel (Kernel, Program);
      ID := K.Borrow (Kernel);
      Count (ID, 10);
      Check (K.Argument_State (Kernel, 0).Value.Kind = K.Unset, "initial unset");
      Char (0, -89, 1, 16#A7#, K.Signed_8);
      Check (not K.Arguments_Ready (Kernel).Value and then K.Number_Of_Assigned_Arguments (Kernel).Value = 1,
             "partial readiness");
      UChar (1, 16#FF#, 1, 16#FF#, K.Unsigned_8);
      Short (2, 12_345, 2, 16#3039#, K.Signed_16);
      UShort (3, 16#FEDC#, 2, 16#FEDC#, K.Unsigned_16);
      Int (4, -123_456_789, 4, 16#F8A4_32EB#, K.Signed_32);
      UInt (5, 16#F1E2_D3C4#, 4, 16#F1E2_D3C4#, K.Unsigned_32);
      Long (6, -16#123_4567_89AB_CDEF#, 8, 16#FEDC_BA98_7654_3211#, K.Signed_64);
      ULong (7, 16#FEDC_BA98_7654_3210#, 8, 16#FEDC_BA98_7654_3210#, K.Unsigned_64);
      Float (8, -16#1.3C0832#, 4, 16#BF9E_0419#, K.Binary_32);
      Double (9, 16#3.243F6A8885A30#, 8, 16#4009_21FB_5444_2D18#, K.Binary_64);
      Check (K.Arguments_Ready (Kernel).Value, "fully assigned");
      K.Set_Argument (Kernel, 10, CL.Int'(0), Reply);
      Check (Reply.Assignment.Kind = R.Invalid_Argument and then Calls (ID) = 10, "index rejected locally");
      Expect (ID, S, 0, 4, 4, 32, Code => CL.Invalid_Arg_Size);
      K.Set_Argument (Kernel, 0, CL.Int'(32), Reply);
      Check (Native (Reply.Assignment, CL.Invalid_Arg_Size) and then K.Arguments_Ready (Kernel).Value
             and then K.Argument_State (Kernel, 0).Value.Representation = K.Signed_8, "native size failure preserves scalar");
      Expect (ID, S, 0, 4, 4, 32, Code => CL.Invalid_Arg_Value);
      K.Set_Argument (Kernel, 0, CL.Int'(32), Reply);
      Check (Native (Reply.Assignment, CL.Invalid_Arg_Value), "exact native value failure");
      Char (0, 89, 1, 16#59#, K.Signed_8);
      Short (2, -12_345, 2, 16#CFC7#, K.Signed_16);
      Int (4, 123_456_789, 4, 16#075B_CD15#, K.Signed_32);
      Long (6, 16#123_4567_89AB_CDEF#, 8, 16#0123_4567_89AB_CDEF#, K.Signed_64);
   end Scalars;

   procedure Local (Program : P.Program) is
      Kernel, Zero : K.Kernel;
      ID : CL.Kernel;
      Reply : K.Assignment_Result;
      Limits : K.Argument_Limits := (Max_Entries => 2, Max_Local_Argument_Bytes => 128,
                                     Max_Local_Total_Bytes => 200, others => <>);
      High : constant CL.UInt := CL.UInt'Last - 1;
      procedure Bind (Index : CL.UInt; Bytes : D.Byte_Count) is
      begin
         Expect (ID, L, Index, CL.Size_T (Bytes));
         K.Set_Local_Argument (Kernel, Index, Bytes, Reply, Limits);
         Assigned (Reply, "local native success");
      end Bind;
   begin
      Open_Kernel (Zero, Program, "zero");
      Check (K.Arguments_Ready (Zero).Value and then K.Number_Of_Assigned_Arguments (Zero).Value = 0,
             "zero argument readiness");
      Open_Kernel (Kernel, Program);
      ID := K.Borrow (Kernel);
      Count (ID, CL.UInt'Last);
      Check (K.Number_Of_Arguments (Kernel).Value = D.Count'Last, "full-width count");
      K.Set_Local_Argument (Kernel, 0, 0, Reply, Limits);
      Check (Reply.Assignment.Kind = R.Invalid_Argument and then Calls (ID) = 0, "zero local bytes");
      K.Set_Local_Argument (Kernel, 0, 129, Reply, Limits);
      Check (Reply.Assignment.Kind = R.Resource_Limit and then Calls (ID) = 0, "per-argument limit");
      Bind (High, 100);
      K.Set_Local_Argument (Kernel, 0, 101, Reply, Limits);
      Check (Reply.Assignment.Kind = R.Resource_Limit and then Calls (ID) = 1, "aggregate local limit");
      Bind (0, 90);
      Bind (High, 105);
      Check (K.Bound_Local_Memory_Bytes (Kernel).Value = 195
             and then K.Argument_State (Kernel, High).Value.Bytes = 105, "local replacement accounting");
      Check (K.Local_Memory_Size (Kernel, Dev).Value = 212, "native local includes other memory");
      K.Set_Argument (Kernel, 1, CL.Int'(5), Reply, Limits);
      Check (Reply.Assignment.Kind = R.Resource_Limit and then Calls (ID) = 3, "sparse bookkeeping bound");
      Limits.Max_Local_Argument_Bytes := D.Byte_Count'Last;
      Limits.Max_Local_Total_Bytes := D.Byte_Count'Last;
      K.Set_Local_Argument (Kernel, High, D.Byte_Count'Last, Reply, Limits);
      Check (Reply.Assignment.Kind = R.Resource_Limit and then Calls (ID) = 3, "aggregate overflow rejected");
      Bind (0, D.Byte_Count'Last - 105);
      Check (K.Bound_Local_Memory_Bytes (Kernel).Value = D.Byte_Count'Last, "size_t and aggregate high boundary");
      Expect (ID, L, High, 5, Code => CL.Out_Of_Resources);
      K.Set_Local_Argument (Kernel, High, 5, Reply, Limits);
      Check (Native (Reply.Assignment, CL.Out_Of_Resources)
             and then K.Bound_Local_Memory_Bytes (Kernel).Kind = R.Inconsistent_Response, "uncertain local total");
      K.Set_Local_Argument (Kernel, 0, D.Byte_Count'Last - 5, Reply, Limits);
      Check (Reply.Assignment.Kind = R.Resource_Limit and then Calls (ID) = 5, "uncertain upper bound budget");
      Bind (High, 5);
      Check (K.Bound_Local_Memory_Bytes (Kernel).Value = D.Byte_Count'Last - 100, "restored local total");
   end Local;

   procedure Lifetime (Context, Foreign_Context : C.Context; Program : P.Program) is
      Kernel, Peer : K.Kernel;
      A, Second, Foreign_Buffer, Closed : B.Buffer;
      ID : CL.Kernel;
      A_ID, B_ID, Scope_ID : CL.Mem;
      Reply : K.Assignment_Result;
      Outcome : R.Outcome;
      Before : Unsigned;
   begin
      Open_Kernel (Kernel, Program);
      ID := K.Borrow (Kernel);
      Count (ID, 2);
      Open_Kernel (Peer, Program);
      Make (A, Context);
      Make (Second, Context);
      Make (Foreign_Buffer, Foreign_Context);
      A_ID := B.Borrow (A);
      B_ID := B.Borrow (Second);
      K.Set_Argument (Kernel, 0, Closed, Reply);
      Check (Reply.Assignment.Kind = R.Invalid_Argument, "closed buffer rejected");
      K.Set_Argument (Kernel, 0, Foreign_Buffer, Reply);
      Check (Reply.Assignment.Kind = R.Invalid_Argument, "foreign context rejected");
      Fail_Info (A_ID);
      K.Set_Argument (Kernel, 0, A, Reply);
      Check (Native (Reply.Assignment, CL.Out_Of_Host_Memory), "buffer context query status");
      Fail_Kernel_Info (ID);
      K.Set_Argument (Kernel, 0, A, Reply);
      Check (Native (Reply.Assignment, CL.Out_Of_Host_Memory), "kernel context query status");
      Check (Calls (ID) = 0 and then Refs (A_ID) = 1, "validation never assigns or retains");
      Set_Buffer (Kernel, 0, A, Reply);
      Assigned (Reply, "first buffer binding");
      Set_Buffer (Kernel, 1, A, Reply);
      Assigned (Reply, "multi-index buffer binding");
      Set_Buffer (Peer, 0, A, Reply);
      Assigned (Reply, "multi-kernel buffer binding");
      Set_Buffer (Kernel, 0, A, Reply);
      Check (Native (Reply.Assignment, CL.Success) and then Refs (A_ID) = 4, "same-slot retain/release balance");
      B.Close (A, Outcome);
      OK (Outcome, "original buffer owner closes");
      Check (Refs (A_ID) = 3 and then K.Arguments_Ready (Kernel).Value, "three independent retained bindings");

      Fail_Retain (B_ID);
      Before := Calls (ID);
      K.Set_Argument (Kernel, 0, Second, Reply);
      Check (Native (Reply.Assignment, CL.Out_Of_Resources) and then Calls (ID) = Before
             and then Refs (A_ID) = 3 and then Refs (B_ID) = 1, "retain failure is inert");
      Set_Buffer (Kernel, 0, Second, Reply, CL.Invalid_Mem_Object);
      Check (Native (Reply.Assignment, CL.Invalid_Mem_Object) and then Refs (B_ID) = 1 and then Refs (A_ID) = 3
             and then K.Arguments_Ready (Kernel).Value, "candidate rollback preserves old binding");
      Fail_Release (B_ID, 2);
      Set_Buffer (Kernel, 0, Second, Reply, CL.Invalid_Arg_Size);
      Check (Native (Reply.Assignment, CL.Invalid_Arg_Size) and then Native (Reply.Cleanup, CL.Out_Of_Host_Memory)
             and then K.Has_Pending_Cleanup (Kernel) and then Refs (B_ID) = 2, "failed candidate cleanup kept");
      Before := Calls (ID);
      K.Set_Local_Argument (Kernel, 0, 1, Reply);
      Check (Reply.Assignment.Kind = R.Resource_Limit and then Calls (ID) = Before, "pending cleanup blocks assignment");
      K.Retry_Cleanup (Kernel, Outcome);
      Check (Native (Outcome, CL.Out_Of_Host_Memory) and then K.Has_Pending_Cleanup (Kernel), "retry failure kept");
      K.Retry_Cleanup (Kernel, Outcome);
      Check (Outcome.Kind = R.Success and then not K.Has_Pending_Cleanup (Kernel) and then Refs (B_ID) = 1,
             "candidate cleanup retry releases exactly once");

      Set_Buffer (Kernel, 0, Second, Reply, CL.Out_Of_Resources);
      Check (Native (Reply.Assignment, CL.Out_Of_Resources) and then Slot (ID, 0) = M
             and then K.Argument_State (Kernel, 0).Value.Kind = K.Uncertain and then Refs (A_ID) = 3
             and then Refs (B_ID) = 1, "resource failure old buffer kept");
      Check (not K.Arguments_Ready (Kernel).Value and then K.Number_Of_Assigned_Arguments (Kernel).Value = 1,
             "uncertain assignment not ready");
      Set_Buffer (Kernel, 0, Second, Reply, CL.Out_Of_Host_Memory, Clear => 1);
      Check (Native (Reply.Assignment, CL.Out_Of_Host_Memory) and then Slot (ID, 0) = 0
             and then K.Argument_State (Kernel, 0).Value.Kind = K.Uncertain and then Refs (A_ID) = 3,
             "resource failure old buffer unset but reference retained");
      Fail_Release (A_ID, 1);
      Set_Buffer (Kernel, 0, Second, Reply);
      Check (Native (Reply.Assignment, CL.Success) and then Native (Reply.Cleanup, CL.Out_Of_Host_Memory)
             and then K.Has_Pending_Cleanup (Kernel) and then K.Arguments_Ready (Kernel).Value,
             "committed replacement with release failure");
      K.Retry_Cleanup (Kernel, Outcome);
      Check (Outcome.Kind = R.Success and then Refs (A_ID) = 2, "superseded release retried");

      Expect (ID, S, 0, 4, 4, 12);
      K.Set_Argument (Kernel, 0, CL.Int'(12), Reply);
      Check (Reply.Assignment.Kind = R.Success and then Refs (B_ID) = 1, "buffer to scalar");
      Expect (ID, L, 0, 11);
      K.Set_Local_Argument (Kernel, 0, 11, Reply);
      Assigned (Reply, "scalar to local");
      Set_Buffer (Kernel, 0, Second, Reply);
      Check (Reply.Assignment.Kind = R.Success and then K.Bound_Local_Memory_Bytes (Kernel).Value = 0,
             "local to buffer");
      Expect (ID, L, 0, 12);
      K.Set_Local_Argument (Kernel, 0, 12, Reply);
      Check (Reply.Assignment.Kind = R.Success and then Refs (B_ID) = 1, "buffer to local");
      Expect (ID, S, 0, 4, 4, 12);
      K.Set_Argument (Kernel, 0, CL.Int'(12), Reply);
      Check (Reply.Assignment.Kind = R.Success and then K.Bound_Local_Memory_Bytes (Kernel).Value = 0,
             "local to scalar");
      declare
         In_Scope : B.Buffer;
      begin
         Make (In_Scope, Context);
         Scope_ID := B.Borrow (In_Scope);
         Set_Buffer (Kernel, 0, In_Scope, Reply);
         Assigned (Reply, "scalar to buffer");
      end;
      Check (Refs (Scope_ID) = 1, "original buffer finalizes independently");
      Fail_Kernel (ID);
      K.Close (Kernel, Outcome);
      Check (Native (Outcome, CL.Out_Of_Resources) and then K.Is_Open (Kernel) and then Refs (Scope_ID) = 1
             and then K.Arguments_Ready (Kernel).Value, "kernel release failure keeps bindings");
      Fail_Release (Scope_ID, 1);
      Fail_Release (A_ID, 1);
      K.Close (Kernel, Outcome);
      Check (Native (Outcome, CL.Out_Of_Host_Memory) and then not K.Is_Open (Kernel)
             and then K.Has_Pending_Cleanup (Kernel) and then Refs (Scope_ID) = 1 and then Refs (A_ID) = 2,
             "closed kernel retains every failed release obligation");
      K.Create (Kernel, Program, "arguments", Outcome);
      Check (Outcome.Kind = R.Invalid_Argument, "reuse blocked until closed cleanup completes");
      K.Close (Kernel, Outcome);
      Check (Outcome.Kind = R.Success and then Releases (ID) = 2 and then Refs (Scope_ID) = 0 and then Refs (A_ID) = 1
             and then not K.Has_Pending_Cleanup (Kernel), "closed cleanup without second successful kernel release");
      K.Close (Kernel, Outcome);
      Check (Outcome.Kind = R.Success and then Releases (ID) = 2, "idempotent close");
      K.Close (Peer, Outcome);
      Check (Outcome.Kind = R.Success and then Refs (A_ID) = 0, "last shared attachment released");
      Open_Kernel (Kernel, Program);
      Set_Buffer (Kernel, 0, Second, Reply);
      Assigned (Reply, "usable after retry");
      Fail_Release (B_ID, 1); -- finalization retries a closed owner's debt
      --  Buffer owner Second finalizes before Kernel, so arrange its explicit closure.
      B.Close (Second, Outcome);
      Check (Native (Outcome, CL.Out_Of_Host_Memory), "buffer release failure injected");
      B.Close (Second, Outcome);
      OK (Outcome, "buffer explicit retry");
      Fail_Release (B_ID, 1);
   end Lifetime;

   type Pending_Case is (Candidate, Superseded, Persistent_Candidate);

   procedure Finalize_With_Pending (Context : C.Context; Program : P.Program; Scenario : Pending_Case) is
      Label : constant String := "finalization " & Scenario'Image & ": ";
      Old, New_Buffer : B.Buffer;
      ID : CL.Kernel;
      Old_ID, New_ID, Pending_ID, Slot_Zero : CL.Mem;
      Old_Before, New_Before : Unsigned;
      Replaced : constant Boolean := Scenario = Superseded;
      Persistent : constant Boolean := Scenario = Persistent_Candidate;
      Reply : K.Assignment_Result;
      Outcome : R.Outcome;
   begin
      Make (Old, Context);
      Make (New_Buffer, Context);
      Old_ID := B.Borrow (Old);
      New_ID := B.Borrow (New_Buffer);
      Pending_ID := (if Replaced then Old_ID else New_ID);
      Slot_Zero := (if Replaced then New_ID else Old_ID);
      declare
         Owner : K.Kernel;
      begin
         Open_Kernel (Owner, Program);
         ID := K.Borrow (Owner);
         Count (ID, 2);
         Set_Buffer (Owner, 0, Old, Reply);
         Assigned (Reply, Label & "initial slot");
         Set_Buffer (Owner, 1, Old, Reply);
         Assigned (Reply, Label & "shared slot");
         --  If replaced, the debt and the live slot 1 have the same native
         --  identity, but own separate references.
         Fail_Release (Pending_ID, 1);
         declare
            Code : constant CL.Int := (if Replaced then CL.Success else CL.Invalid_Arg_Value);
         begin
            Set_Buffer (Owner, 0, New_Buffer, Reply, Code => Code);
            Check (Native (Reply.Assignment, Code) and then Native (Reply.Cleanup, CL.Out_Of_Host_Memory) and then
                   K.Has_Pending_Cleanup (Owner) and then K.Arguments_Ready (Owner).Value,
                   Label & "independent pending reference");
         end;
         B.Close (Old, Outcome);
         OK (Outcome, Label & "close original buffer");
         B.Close (New_Buffer, Outcome);
         OK (Outcome, Label & "close candidate buffer owner");
         Check (Refs (Old_ID) = 2 and then Refs (New_ID) = 1 and then Releases (ID) = 0,
                Label & "only kernel-owned references remain");
         Old_Before := Mem_Releases (Old_ID);
         New_Before := Mem_Releases (New_ID);
         if Persistent then
            Fail_Release (Pending_ID, Unsigned'Last);
         end if;
         Fail_Kernel (ID);
      end;
      --  Observe the native objects before any artificial fixture recovery.
      Check (Releases (ID) = 1 and then Kernel_Refs (ID) = 1, Label & "one failed kernel release");
      Check (Mem_Releases (Old_ID) = Old_Before + (if Replaced then 1 else 0) and then
             Mem_Releases (New_ID) = New_Before + (if Replaced then 0 else 1),
             Label & "exactly one pending release attempt and no active releases");
      Check (Slot_Buffer (ID, 0) = Slot_Zero and then Slot_Buffer (ID, 1) = Old_ID and then
             Refs (Old_ID) = (if Replaced then 1 else 2) and then
             Refs (New_ID) = (if Replaced or else Persistent then 1 else 0),
             Label & "active references intact and pending reference released unless refused");

      --  Only the fixture takes over the deliberately unreleased references.
      Check (CL.Release_Kernel (ID) = CL.Success and then Releases (ID) = 2 and then Kernel_Refs (ID) = 0,
             Label & "recover native kernel before its active references");
      Check (CL.Release_Mem_Object (Slot_Zero) = CL.Success, Label & "recover slot 0 reference");
      Check (CL.Release_Mem_Object (Old_ID) = CL.Success, Label & "recover slot 1 reference");
      if Persistent then
         Fail_Release (Pending_ID, 0);
         Check (CL.Release_Mem_Object (Pending_ID) = CL.Success, Label & "recover refused pending reference");
      end if;
      Check (Refs (Old_ID) = 0 and then Refs (New_ID) = 0, Label & "native buffers recovered");
   end Finalize_With_Pending;

   procedure Reservation (Context : C.Context; Program : P.Program) is
      Owner : K.Kernel;
      Value : B.Buffer;
      Reply : K.Assignment_Result;
      ID : CL.Kernel;
      Native_Memory : CL.Mem;
      Limits : K.Argument_Limits := (Max_Entries => 0, others => <>);
   begin
      Open_Kernel (Owner, Program);
      ID := K.Borrow (Owner);
      Count (ID, 2);
      Make (Value, Context);
      Native_Memory := B.Borrow (Value);
      K.Set_Argument (Owner, 0, Value, Reply, Limits);
      Check (Reply.Assignment.Kind = R.Resource_Limit and then Calls (ID) = 0 and then
             Refs (Native_Memory) = 1, "no retain or publish without a reservation");
      Limits.Max_Entries := 1;
      Expect (ID, M, 0, 8, 8, Memory => Native_Memory, Code => CL.Invalid_Arg_Value);
      K.Set_Argument (Owner, 0, Value, Reply, Limits);
      Check (Native (Reply.Assignment, CL.Invalid_Arg_Value) and then
             K.Argument_State (Owner, 0).Value.Kind = K.Unset and then Refs (Native_Memory) = 1,
             "ordinary first failure discards reservation");
      Expect (ID, M, 1, 8, 8, Memory => Native_Memory, Code => CL.Out_Of_Resources, Clear => 1);
      K.Set_Argument (Owner, 1, Value, Reply, Limits);
      Check (Native (Reply.Assignment, CL.Out_Of_Resources) and then
             K.Argument_State (Owner, 1).Value.Kind = K.Uncertain and then Refs (Native_Memory) = 1,
             "resource first failure reserves only uncertainty");
      K.Set_Argument (Owner, 0, Value, Reply, Limits);
      Check (Reply.Assignment.Kind = R.Resource_Limit and then Calls (ID) = 2 and then Refs (Native_Memory) = 1,
             "uncertain slot consumes tracked entry budget");
      Expect (ID, M, 1, 8, 8, Memory => Native_Memory);
      K.Set_Argument (Owner, 1, Value, Reply, Limits);
      Check (Native (Reply.Assignment, CL.Success) and then Refs (Native_Memory) = 2,
             "reassignment reuses reservation at limit");
   end Reservation;

   procedure Concurrent (Context : C.Context; Program : P.Program) is
      type Owner_Array is array (1 .. 2) of K.Kernel;
      type Buffer_Array is array (1 .. 2) of B.Buffer;
      Owners : Owner_Array;
      Buffers : Buffer_Array;
      type Reply_Array is array (1 .. 2) of Boolean;
      Replies : Reply_Array := [others => False];
   begin
      for I in Owners'Range loop
         Open_Kernel (Owners (I), Program);
         Count (K.Borrow (Owners (I)), 3);
         Make (Buffers (I), Context);
      end loop;
      Fail_Release (B.Borrow (Buffers (1)), 1);
      declare
         task type Worker (I : Positive);
         task body Worker is
            ID : constant CL.Kernel := K.Borrow (Owners (I));
            Reply : K.Assignment_Result;
            One, Two, Three : Boolean;
         begin
            Expect (ID, S, 0, 4, 4, D.Byte_Count (I), Overlap => 1);
            K.Set_Argument (Owners (I), 0, CL.Int (I), Reply);
            One := Native (Reply.Assignment, CL.Success);
            Expect (ID, L, 1, CL.Size_T (I * 3), Overlap => 1);
            K.Set_Local_Argument (Owners (I), 1, D.Byte_Count (I * 3), Reply);
            Two := Native (Reply.Assignment, CL.Success);
            Set_Buffer (Owners (I), 2, Buffers (I), Reply,
                        Code => (if I = 1 then CL.Invalid_Arg_Value else CL.Success), Overlap => 1);
            Three := K.Bound_Local_Memory_Bytes (Owners (I)).Value = D.Byte_Count (I * 3) and then
              (if I = 1 then Native (Reply.Assignment, CL.Invalid_Arg_Value) and then
                 Native (Reply.Cleanup, CL.Out_Of_Host_Memory) and then K.Has_Pending_Cleanup (Owners (I))
               else Native (Reply.Assignment, CL.Success) and then K.Arguments_Ready (Owners (I)).Value
                 and then not K.Has_Pending_Cleanup (Owners (I)));
            Replies (I) := One and Two and Three;
         end Worker;
         First : Worker (1);
         Second : Worker (2);
      begin
         null;
      end;
      Check (Replies = [True, True] and then Overlaps = 3, "independent overlapping assignments and failures");
   end Concurrent;

   Context, Foreign_Context : C.Context;
   Program : P.Program;
   Result : R.Outcome;
begin
   C.Create (Context, Plat, [Dev], Result);
   OK (Result, "context creation");
   C.Create (Foreign_Context, Plat, [Dev], Result);
   OK (Result, "foreign context creation");
   P.Create_From_Source (Program, Context, "fixture", Result);
   OK (Result, "program creation");
   Scalars (Program);
   Local (Program);
   Lifetime (Context, Foreign_Context, Program);
   Reservation (Context, Program);
   Concurrent (Context, Program);
   for Scenario in Pending_Case loop
      Finalize_With_Pending (Context, Program, Scenario);
   end loop;
   P.Close (Program, Result);
   OK (Result, "program closure");
   C.Close (Context, Result);
   OK (Result, "context closure");
   C.Close (Foreign_Context, Result);
   OK (Result, "foreign context closure");
   Done;
   Ada.Text_IO.Put_Line ("Argument mock checks passed:" & Passed'Image & "; final native attachments cleared");
end Argument_Mock;