--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with Interfaces.C;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Raw;
with OpenCL.Results;

procedure Queue_Mock is
   package Q renames OpenCL.Command_Queues;
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package CL renames OpenCL.Raw;
   package R renames OpenCL.Results;
   use type CL.Command_Queue, CL.Context, CL.Int, Q.Property_Mask, Q.Creation_Path,
            D.Count, D.Device, R.Outcome_Kind;

   subtype U is Interfaces.C.unsigned;
   use type U;
   Parent : constant := 1;
   Drop_Parent : constant := 2;
   Legacy : constant := 3;
   Modern : constant := 4;
   Drop : constant := 5;
   Retain : constant := 6;
   Context : constant := 7;
   Device : constant := 8;
   Count : constant := 9;
   Mask : constant := 10;
   Flush : constant := 11;
   Finish : constant := 12;
   procedure Expect (Op : U; Index : U := 0; Arg : U := 0; Mode : U := 0; Code : CL.Int := CL.Success)
     with Import, Convention => C, External_Name => "queue_expect";
   procedure Done with Import, Convention => C, External_Name => "queue_script_done";
   procedure No_Leaks with Import, Convention => C, External_Name => "queue_no_leaks";
   procedure Parent_State (Index, References, Attachments : U)
     with Import, Convention => C, External_Name => "queue_check_parent";
   procedure Failed_Finalizer with Import, Convention => C, External_Name => "queue_failed_finalizer";
   procedure Barrier (Enable : Interfaces.C.int) with Import, Convention => C, External_Name => "queue_barrier";

   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
   P : constant D.Platform := Platforms.Value (1);
   Devices : constant D.Devices.Lists.Result := D.Devices.Enumerate (P);
   Small : constant D.Limits := (Max_Information_Bytes => 1, others => <>);
   Scenarios : Natural := 0;

   procedure Check (Result : R.Outcome; Kind : R.Outcome_Kind := R.Success;
                    Status : R.Runtime_Status := (Present => False)) is
      use type R.Runtime_Status;
   begin
      pragma Assert (Result.Kind = Kind and then Result.Status = Status, "wrong outcome/status");
   end Check;

   procedure Passed is
   begin
      Done;
      No_Leaks;
      Scenarios := Scenarios + 1;
   end Passed;

   procedure Require (Condition : Boolean; Reason : String) is
   begin
      if not Condition then
         --  Report the first failure before unwinding can invoke a release
         --  while the ordered script still expects a different native call.
         Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, Reason);
         raise Program_Error with Reason;
      end if;
   end Require;

   procedure Open_Parent (Owner : in out C.Context; Index : U := 0; Which : U := 0) is
      Result : R.Outcome;
   begin
      Expect (Parent, Index, Which);
      C.Create (Owner, P, [Devices.Value (1 + Natural (Which))], Result);
      Check (Result);
   end Open_Parent;

   procedure Close_Parent (Owner : in out C.Context; Index : U := 0) is
      Result : R.Outcome;
   begin
      Expect (Drop_Parent, Index);
      C.Close (Owner, Result);
      Check (Result);
   end Close_Parent;

   procedure Close (Owner : in out Q.Command_Queue; Index : U := 0) is
      Result : R.Outcome;
   begin
      Expect (Drop, Index);
      Q.Close (Owner, Result);
      Check (Result);
      Require (not Q.Is_Open (Owner) and Q.Borrow (Owner) = CL.Null_Command_Queue, "owner not cleared");
   end Close;

   procedure Make (Owner : in out Q.Command_Queue; Source : C.Context; Index : U := 0;
                   Parent_Index : U := 0; Which : U := 0; Flags : U := 0;
                   Path : Q.Creation_Path := Q.With_Properties; Mode : U := 0; Code : CL.Int := CL.Success;
                   Kind : R.Outcome_Kind := R.Success) is
      Result : R.Outcome;
   begin
      Expect ((if Path = Q.Legacy then Legacy else Modern), Index, Flags + 4 * Parent_Index + 16 * Which, Mode, Code);
      Q.Create (Owner, Source, Devices.Value (1 + Natural (Which)),
                (Out_Of_Order => (Flags and 1) /= 0, Profiling => (Flags and 2) /= 0), Path, Result);
      Check (Result, Kind, (if Kind = R.Success or Mode in 3 .. 4 then (Present => False) else (True, Code)));
      Require (Q.Is_Open (Owner) = (Kind = R.Success), "published ownership after failed creation");
   end Make;

   procedure Identify (Owner : Q.Command_Queue; ID : CL.Context; Index : U := 0; Which : U := 0) is
   begin
      Expect (Context, Index);
      declare
         View : constant Q.Context_Identities.Result := Q.Associated_Context (Owner);
      begin
         Require (View.Kind = R.Success and then Q.Borrow (View.Value) = ID, "wrong associated context identity");
      end;
      Expect (Device, Index);
      declare
         View : constant Q.Device_Identities.Result := Q.Associated_Device (Owner);
      begin
         Require (View.Kind = R.Success and then View.Value = Devices.Value (1 + Natural (Which)),
                  "wrong associated device identity");
      end;
   end Identify;
begin
   for Path in Q.Creation_Path loop
      for Flags in U range 0 .. 3 loop
         declare
            Source : C.Context;
            Owner : Q.Command_Queue;
            Result : R.Outcome;
         begin
            Open_Parent (Source);
            Make (Owner, Source, Flags => Flags, Path => Path);
            Identify (Owner, C.Borrow (Source));
            Expect (Count);
            pragma Assert (Q.Reference_Count (Owner).Value = 1);
            Expect (Mask);
            pragma Assert (Q.Properties (Owner).Value = Q.Property_Mask (Flags));
            Q.Create (Owner, Source, Devices.Value (1), (others => <>), Path, Result);
            Check (Result, R.Invalid_Argument);
            Close (Owner);
            Parent_State (0, 1, 0);
            Close_Parent (Source);
         end;
         Passed;
      end loop;

      for Mode in U range 0 .. 7 loop
         declare
            Source : C.Context;
            Owner : Q.Command_Queue;
            Code : constant CL.Int := (case Mode is when 1 => CL.Success, when 2 => CL.Invalid_Value,
                  when 5 => CL.Invalid_Queue_Properties, when 6 => CL.Invalid_Device,
                  when 7 => CL.Invalid_Operation, when others => CL.Out_Of_Host_Memory);
         begin
            Open_Parent (Source);
            Make (Owner, Source, Which => (if Mode = 6 then 1 else 0), Flags => 3, Path => Path,
                  Mode => (if Mode in 1 .. 4 then Mode else 0), Code => Code,
                  Kind => (if Mode in 1 .. 4 then R.Inconsistent_Response else R.Runtime_Failure));
            Parent_State (0, 1, 0);
            Close_Parent (Source);
         end;
         Passed;
      end loop;
   end loop;

   declare
      Source : C.Context;
      Owner : Q.Command_Queue;
      Invalid : D.Device;
      Result : R.Outcome;
   begin
      Q.Create (Owner, Source, Devices.Value (1), (others => <>), Q.Legacy, Result);
      Check (Result, R.Invalid_Argument);
      Open_Parent (Source);
      Q.Create (Owner, Source, Invalid, (others => <>), Q.With_Properties, Result);
      Check (Result, R.Invalid_Argument);
      Q.Create (Owner, Source, Devices.Value (1), (others => <>), Q.With_Properties, Result, Small);
      Check (Result, R.Resource_Limit);
      Close_Parent (Source);
      Q.Close (Owner, Result);
      Check (Result);
      Q.Flush (Owner, Result);
      Check (Result, R.Invalid_Argument);
      Q.Finish (Owner, Result);
      Check (Result, R.Invalid_Argument);
      pragma Assert (Q.Reference_Count (Owner).Kind = R.Invalid_Argument and
                     Q.Properties (Owner).Kind = R.Invalid_Argument and
                     Q.Associated_Context (Owner).Kind = R.Invalid_Argument and
                     Q.Associated_Device (Owner).Kind = R.Invalid_Argument);
   end;
   Passed;

   declare
      Source : C.Context;
      First, Second, Other : Q.Command_Queue;
      Previous : CL.Context;
      Result : R.Outcome;
   begin
      Open_Parent (Source);
      Previous := C.Borrow (Source);
      Make (First, Source);
      Make (Second, Source, Index => 1, Path => Q.Legacy);
      Parent_State (0, 1, 2);
      Close_Parent (Source);
      Parent_State (0, 0, 2);
      Identify (First, Previous);
      Expect (Flush);
      Q.Flush (First, Result);
      Check (Result);
      Expect (Finish);
      Q.Finish (First, Result);
      Check (Result);
      Open_Parent (Source, Index => 1, Which => 1);
      pragma Assert (C.Borrow (Source) /= Previous);
      Make (Other, Source, Index => 2, Parent_Index => 1, Which => 1);
      Close (First);
      Parent_State (0, 0, 1);
      Identify (Second, Previous, Index => 1);
      Identify (Other, C.Borrow (Source), Index => 2, Which => 1);
      Close (Second, Index => 1);
      Parent_State (0, 0, 0);
      Close (Other, Index => 2);
      Close_Parent (Source, Index => 1);
   end;
   Passed;

   declare
      Owner : Q.Command_Queue;
      Previous : CL.Context;
   begin
      declare
         Source : C.Context;
      begin
         Open_Parent (Source);
         Previous := C.Borrow (Source);
         Make (Owner, Source);
         Expect (Drop_Parent);
      end;
      Parent_State (0, 0, 1);
      Identify (Owner, Previous);
      Expect (Drop);
   end;
   Passed;

   for Mode in 1 .. 3 loop
      declare
         Source : C.Context;
         Unwind : exception;
      begin
         Open_Parent (Source);
         begin
            declare
               Owner : Q.Command_Queue;
            begin
               Make (Owner, Source);
               Expect (Drop, Code => (if Mode = 3 then CL.Out_Of_Resources else CL.Success));
               if Mode = 2 then
                  raise Unwind;
               end if;
            end;
         exception
            when Unwind => null;
         end;
         if Mode = 3 then
            Parent_State (0, 1, 1);
            Expect (Drop);
            Failed_Finalizer;
         end if;
         Parent_State (0, 1, 0);
         Close_Parent (Source);
      end;
      Passed;
   end loop;

   declare
      Source : C.Context;
      Owner : Q.Command_Queue;
      Handle : CL.Command_Queue;
      Result : R.Outcome;
   begin
      Open_Parent (Source);
      Make (Owner, Source);
      Handle := Q.Borrow (Owner);
      Expect (Retain);
      pragma Assert (CL.Retain_Command_Queue (Handle) = CL.Success);
      Expect (Drop, Code => CL.Out_Of_Resources);
      Q.Close (Owner, Result);
      Check (Result, R.Runtime_Failure, (True, CL.Out_Of_Resources));
      pragma Assert (Q.Is_Open (Owner) and Q.Borrow (Owner) = Handle);
      Expect (Count);
      pragma Assert (Q.Reference_Count (Owner).Value = 2);
      Close (Owner);
      Close_Parent (Source);
      Parent_State (0, 0, 1);
      Expect (Drop);
      pragma Assert (CL.Release_Command_Queue (Handle) = CL.Success);
      Parent_State (0, 0, 0);
   end;
   Passed;

   declare
      Source : C.Context;
      Owner : Q.Command_Queue;
   begin
      Open_Parent (Source);
      Make (Owner, Source, Flags => 2);
      for Selector in U range Context .. Mask loop
         for Mode in U range 1 .. 6 loop
            if (Mode = 3 and Selector in Context .. Device) or (Mode = 4 and Selector in Count .. Mask) or
               Mode in 1 .. 2 | 5 .. 6
            then
               declare
                  Native : constant CL.Int := (if Mode = 5 then CL.Invalid_Command_Queue else CL.Success);
                  Kind : constant R.Outcome_Kind := (case Mode is when 4 => R.Success,
                     when 5 => R.Runtime_Failure, when others => R.Inconsistent_Response);
                  Status : constant R.Runtime_Status := (if Mode = 5 then (True, Native) else (Present => False));
               begin
                  Expect (Selector, Mode => Mode, Code => Native);
                  case Selector is
                     when Context =>
                        declare
                           View : constant Q.Context_Identities.Result := Q.Associated_Context (Owner);
                        begin
                           Check ((View.Kind, View.Status), Kind, Status);
                        end;
                     when Device =>
                        declare
                           View : constant Q.Device_Identities.Result := Q.Associated_Device (Owner);
                        begin
                           Check ((View.Kind, View.Status), Kind, Status);
                        end;
                     when Count =>
                        declare
                           View : constant Q.Counts.Result := Q.Reference_Count (Owner);
                        begin
                           Check ((View.Kind, View.Status), Kind, Status);
                           pragma Assert (Mode /= 4 or else View.Value = D.Count'Last);
                        end;
                     when others =>
                        declare
                           View : constant Q.Masks.Result := Q.Properties (Owner);
                        begin
                           Check ((View.Kind, View.Status), Kind, Status);
                           pragma Assert (Mode /= 4 or else View.Value = 2 ** 63 + 2);
                        end;
                  end case;
                  Scenarios := Scenarios + 1;
               end;
            end if;
         end loop;
      end loop;
      pragma Assert (Q.Associated_Context (Owner, Small).Kind = R.Resource_Limit and
                     Q.Associated_Device (Owner, Small).Kind = R.Resource_Limit and
                     Q.Reference_Count (Owner, Small).Kind = R.Resource_Limit and
                     Q.Properties (Owner, Small).Kind = R.Resource_Limit);
      Close (Owner);
      Close_Parent (Source);
   end;
   Passed;

   Barrier (1);
   declare
      task type Worker (Which : U) is
         entry Verify;
      end Worker;
      task body Worker is
         Source : C.Context;
         Owner : Q.Command_Queue;
         Result : R.Outcome;
         Failure : constant CL.Int := (if Which = 0 then CL.Out_Of_Host_Memory else CL.Out_Of_Resources);
      begin
         Open_Parent (Source, Which => Which);
         Make (Owner, Source, Which => Which, Flags => Which, Mode => 5);
         Identify (Owner, C.Borrow (Source), Which => Which);
         Expect (Flush, Code => Failure);
         Q.Flush (Owner, Result);
         Check (Result, R.Runtime_Failure, (True, Failure));
         Expect (Finish, Code => Failure);
         Q.Finish (Owner, Result);
         Check (Result, R.Runtime_Failure, (True, Failure));
         Expect (Drop, Mode => 5);
         Q.Close (Owner, Result);
         Check (Result);
         Close_Parent (Source);
         Done;
         accept Verify;
      end Worker;
      First : Worker (0);
      Second : Worker (1);
   begin
      First.Verify;
      Second.Verify;
   end;
   Barrier (0);
   Passed;
   Ada.Text_IO.Put_Line ("PASS:" & Scenarios'Image & " deterministic queue lifecycle scenarios");
end Queue_Mock;