--  SPDX-License-Identifier: Apache-2.0
with Ada.Text_IO;
with Interfaces.C;
with OpenCL.Contexts;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Raw;
with OpenCL.Results;

procedure Context_Mock is
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package DD renames D.Devices;
   package R renames OpenCL.Results;
   package CL renames OpenCL.Raw;
   subtype Index is Positive range 1 .. 2;
   use type CL.Context, CL.Int, D.Platform, D.Count, DD.Device_List, DD.Device_Type,
            Interfaces.C.unsigned, R.Outcome_Kind;

   procedure Start (Platform, Creation, Info : Interfaces.C.unsigned)
     with Import, Convention => C, External_Name => "ctx_mock_start";
   procedure Finish (Creations, Releases, Retains : Interfaces.C.unsigned)
     with Import, Convention => C, External_Name => "ctx_mock_finish";
   procedure No_Leaks with Import, Convention => C, External_Name => "ctx_mock_no_leaks";
   procedure Accept_Failed_Finalizer with Import, Convention => C, External_Name => "ctx_mock_allow_failed_finalizer";
   procedure Threads (Enable : Interfaces.C.int)
     with Import, Convention => C, External_Name => "ctx_mock_threads";

   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
   type Device_Matrix is array (Index) of DD.Device_List (Index);
   Devices : Device_Matrix;
   Default_Platform : D.Platform;
   Default_Device : D.Device;
   Mask : constant DD.Device_Type := DD.CPU or DD.GPU;
   type Filters is array (Positive range <>) of DD.Device_Type;
   Tests : Natural := 0;

   procedure Pass (Name : String) is
   begin
      Tests := Tests + 1;
      Ada.Text_IO.Put_Line ("PASS: " & Name);
   end Pass;

   procedure Require (Condition : Boolean; Message : String) is
   begin
      if not Condition then
         --  Emit the violated invariant before a broken owner finalizes.
         Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, Message);
         raise Program_Error with Message;
      end if;
   end Require;

   procedure Check (Value : R.Outcome; Kind : R.Outcome_Kind;
                    Present : Boolean := False; Code : CL.Int := 0) is
   begin
      pragma Assert (Value.Kind = Kind and then Value.Status.Present = Present and then
                     (not Present or else Value.Status.Code = Code), "wrong context outcome/status");
   end Check;

   procedure New_Owner (Owner : in out C.Context; P : Index := 2; Explicit : Boolean := False) is
      Result : R.Outcome;
   begin
      if Explicit then
         C.Create (Owner, Platforms.Value (P), Devices (P), Result);
      else
         C.Create (Owner, Platforms.Value (P), Mask, Result);
      end if;
      Check (Result, R.Success);
      pragma Assert (C.Is_Open (Owner) and then C.Borrow (Owner) /= CL.Null_Context, "owner not open after create");
   end New_Owner;

   procedure Local_Rejections is
      Owner : C.Context;
      Result : R.Outcome;
   begin
      Start (1, 0, 0);
      C.Close (Owner, Result);
      Check (Result, R.Success);
      Pass ("empty close no-op");
      C.Create (Owner, Default_Platform, Devices (2), Result);
      Check (Result, R.Invalid_Argument);
      C.Create (Owner, Default_Platform, Mask, Result);
      Check (Result, R.Invalid_Argument);
      Pass ("default platform rejected by both overloads");
      C.Create (Owner, Platforms.Value (2), DD.Device_List'[], Result);
      Check (Result, R.Invalid_Argument);
      Pass ("empty list");
      C.Create (Owner, Platforms.Value (2), [Devices (2) (1), Default_Device], Result);
      Check (Result, R.Invalid_Argument);
      Pass ("default device");
      for Filter of Filters'[0, 2 ** 48] loop
         C.Create (Owner, Platforms.Value (2), Filter, Result);
         Check (Result, R.Invalid_Argument);
         Pass ("invalid filter" & Filter'Image);
      end loop;
      C.Create (Owner, Platforms.Value (2), Devices (2), Result, (Max_Devices => 1, others => <>));
      Check (Result, R.Resource_Limit);
      Pass ("creation device bound");
      C.Create (Owner, Platforms.Value (2), Devices (2), Result, (Max_Information_Bytes => 24, others => <>));
      Check (Result, R.Resource_Limit);
      C.Create (Owner, Platforms.Value (2), Mask, Result, (Max_Information_Bytes => 0, others => <>));
      Check (Result, R.Resource_Limit);
      Pass ("creation byte bounds");
      pragma Assert (C.Borrow (Owner) = CL.Null_Context and then C.Reference_Count (Owner).Kind = R.Invalid_Argument
                     and then C.Number_Of_Devices (Owner).Kind = R.Invalid_Argument
                     and then C.Associated_Devices (Owner).Kind = R.Invalid_Argument
                     and then C.Platform_Property (Owner).Kind = R.Invalid_Argument);
      Pass ("empty owner queries rejected without OpenCL");
      Finish (0, 0, 0);
   end Local_Rejections;

   procedure Creation_Failures is
   begin
      for Mode in Interfaces.C.unsigned range 1 .. 6 loop
         Start (1, Mode, 0);
         declare
            Owner : C.Context;
            Result : R.Outcome;
         begin
            C.Create (Owner, Platforms.Value (2), Mask, Result);
            pragma Assert (not C.Is_Open (Owner) and then C.Borrow (Owner) = CL.Null_Context,
                           "published ownership after failed creation");
            case Mode is
               when 1 => Check (Result, R.Runtime_Failure, True, CL.Invalid_Device);
               when 2 => Check (Result, R.Inconsistent_Response, True, CL.Success);
               when 3 => Check (Result, R.Inconsistent_Response, True, CL.Invalid_Device);
               when 4 | 5 => Check (Result, R.Inconsistent_Response);
               when 6 => Check (Result, R.No_Matching_Devices, True, CL.Device_Not_Found);
            end case;
         end;
         Finish (1, 0, 0);
         Pass ("creation failure/malformed status" & Mode'Image);
      end loop;
   end Creation_Failures;

   procedure Ownership is
      Boom : exception;
      Result : R.Outcome;
   begin
      Start (1, 0, 0);
      declare
         Owner : C.Context;
      begin
         New_Owner (Owner, Explicit => True);
         declare
            Before : constant CL.Context := C.Borrow (Owner);
            Items : constant DD.Lists.Result := C.Associated_Devices (Owner);
            Prop : constant C.Platforms.Result := C.Platform_Property (Owner);
         begin
            pragma Assert (C.Reference_Count (Owner).Value = 1 and then C.Number_Of_Devices (Owner).Value = 2);
            pragma Assert (Items.Kind = R.Success and then Items.Value = Devices (2), "associated device order");
            pragma Assert (Prop.Kind = R.Success and then Prop.Value = Platforms.Value (2), "queried platform");
            Pass ("explicit devices and all four queries");
            C.Create (Owner, Platforms.Value (2), Mask, Result);
            Check (Result, R.Invalid_Argument);
            C.Create (Owner, Platforms.Value (2), Devices (2), Result);
            Check (Result, R.Invalid_Argument);
            pragma Assert (C.Borrow (Owner) = Before, "owner overwritten");
            Pass ("reject overwrite by both overloads");
         end;
         C.Close (Owner, Result);
         Check (Result, R.Success);
         Require (not C.Is_Open (Owner) and then C.Borrow (Owner) = CL.Null_Context, "owner not cleared");
         C.Close (Owner, Result);
         Check (Result, R.Success);
      end;
      Finish (1, 1, 0);
      No_Leaks;
      Pass ("close, empty close and finalization do not double release");

      Start (1, 0, 0);
      declare
         Owner : C.Context;
      begin
         New_Owner (Owner);
         raise Boom;
      end;
   exception
      when Boom =>
         Finish (1, 1, 0);
         No_Leaks;
         Pass ("exception unwind finalizes the owner");
   end Ownership;

   procedure Release_Failures is
      Result : R.Outcome;
   begin
      Start (1, 0, 1);
      declare
         Owner : C.Context;
      begin
         New_Owner (Owner);
         C.Close (Owner, Result);
         Check (Result, R.Runtime_Failure, True, CL.Out_Of_Resources);
         pragma Assert (C.Is_Open (Owner) and then C.Reference_Count (Owner).Value = 1, "lost owner after failed close");
      end;
      Finish (1, 2, 0);
      No_Leaks;
      Pass ("failed close keeps reference; finalization retries once");

      Start (1, 0, 2);
      declare
         Owner : C.Context;
      begin
         New_Owner (Owner);
      end;
      Finish (1, 1, 0);
      Accept_Failed_Finalizer;
      Pass ("failing finalization neither retries nor claims release");

      Start (1, 0, 19);
      declare
         Owner : C.Context;
      begin
         New_Owner (Owner);
         pragma Assert (CL.Retain_Context (C.Borrow (Owner)) = CL.Out_Of_Resources);
         pragma Assert (C.Is_Open (Owner) and then C.Reference_Count (Owner).Value = 1);
      end;
      Finish (1, 1, 1);
      No_Leaks;
      Pass ("failed raw retain does not affect the managed reference");
   end Release_Failures;

   procedure Information is
   begin
      for Mode in Interfaces.C.unsigned range 3 .. 18 loop
         Start (1, 0, (if Mode = 6 then 5 else Mode));
         declare
            Owner : C.Context;
            Budget : D.Limits := D.Default_Limits;
         begin
            New_Owner (Owner);
            case Mode is
               when 3 | 4 | 7 | 18 =>
                  declare
                     Value : constant C.Counts.Result := C.Reference_Count (Owner);
                  begin
                     case Mode is
                        when 3 => pragma Assert (Value.Kind = R.Runtime_Failure and then Value.Status.Code = CL.Invalid_Context);
                        when 4 => pragma Assert (Value.Kind = R.Success and then Value.Value = 16#F123_4567#);
                                  pragma Assert (C.Number_Of_Devices (Owner).Value = Value.Value);
                        when 7 | 18 => pragma Assert (Value.Kind = R.Inconsistent_Response);
                        when others => raise Program_Error;
                     end case;
                  end;
               when 11 | 12 | 15 | 17 =>
                  pragma Assert (C.Platform_Property (Owner).Kind = R.Inconsistent_Response, "accepted malformed property list");
               when others =>
                  if Mode = 6 then
                     Budget.Max_Attempts := 1;
                  end if;
                  declare
                     Items : constant DD.Lists.Result := C.Associated_Devices (Owner, Budget);
                  begin
                     case Mode is
                        when 5 => pragma Assert (Items.Kind = R.Success and then Items.Value = Devices (2));
                        when 6 => pragma Assert (Items.Kind = R.Retry_Exhausted and then Items.Status.Code = CL.Invalid_Value);
                        when 10 => pragma Assert (Items.Kind = R.Resource_Limit);
                        when 14 => pragma Assert (Items.Kind = R.Runtime_Failure and then Items.Status.Code = CL.Out_Of_Host_Memory);
                        when others => pragma Assert (Items.Kind = R.Inconsistent_Response);
                     end case;
                     pragma Assert (Items.Kind = R.Success or else Items.Length = 0);
                  end;
            end case;
         end;
         Finish (1, 1, 0);
         Pass ("context query fixture mode" & Mode'Image);
      end loop;

      Start (1, 0, 0);
      declare
         Owner : C.Context;
      begin
         New_Owner (Owner);
         pragma Assert (C.Reference_Count (Owner, (Max_Information_Bytes => 3, others => <>)).Kind = R.Resource_Limit);
         pragma Assert (C.Associated_Devices (Owner, (Max_Devices => 1, others => <>)).Kind = R.Resource_Limit);
         pragma Assert (C.Platform_Property (Owner, (Max_Information_Bytes => 8, others => <>)).Kind = R.Resource_Limit);
      end;
      Finish (1, 1, 0);
      No_Leaks;
      Pass ("query budgets and normal finalization");

      Start (1, 0, 21);
      declare
         Owner : C.Context;
      begin
         New_Owner (Owner);
         pragma Assert (C.Associated_Devices (Owner).Value = DD.Device_List'[1 => Devices (2) (1)]);
      end;
      Finish (1, 1, 0);
      Pass ("consistent single-device report is accepted");
   end Information;

   procedure Independent is
      First, Second : C.Context;
      Result : R.Outcome;
      Keep : CL.Context;
   begin
      Start (1, 0, 0);
      New_Owner (First);
      New_Owner (Second, Explicit => True);
      pragma Assert (C.Borrow (First) /= C.Borrow (Second), "shared context identity");
      Keep := C.Borrow (Second);
      pragma Assert (CL.Retain_Context (Keep) = CL.Success);
      pragma Assert (C.Reference_Count (Second).Value = 2 and then C.Reference_Count (First).Value = 1);
      C.Close (Second, Result);
      Check (Result, R.Success);
      pragma Assert (not C.Is_Open (Second) and then C.Reference_Count (First).Value = 1);
      --  This raw reference was explicitly retained, not obtained by Borrow.
      pragma Assert (CL.Release_Context (Keep) = CL.Success);
      C.Close (First, Result);
      Check (Result, R.Success);
      Finish (2, 3, 1);
      No_Leaks;
      Pass ("independent owners and explicit native reference survive release ordering");
   end Independent;

   procedure Concurrent is
      type Identities is array (Index) of CL.Context;
      IDs : Identities := [others => CL.Null_Context];
      Success : array (Index) of Boolean := [others => False];
      task type Worker (P : Index);
      task body Worker is
         Owner : C.Context;
         Result : R.Outcome;
      begin
         Start (Interfaces.C.unsigned (P - 1), 0, 20);
         New_Owner (Owner, P, Explicit => P = 1);
         IDs (P) := C.Borrow (Owner);
         declare
            Ref : constant C.Counts.Result := C.Reference_Count (Owner);
            Items : constant DD.Lists.Result := C.Associated_Devices (Owner);
         begin
            if P = 1 then
               pragma Assert (Ref.Kind = R.Runtime_Failure and then Ref.Status.Code = CL.Invalid_Context);
               pragma Assert (Items.Kind = R.Runtime_Failure);
            else
               pragma Assert (Ref.Kind = R.Success and then Ref.Value = 16#F123_4567#);
               pragma Assert (Items.Kind = R.Success and then Items.Value = Devices (P));
            end if;
         end;
         C.Close (Owner, Result);
         Check (Result, R.Success);
         Finish (1, 1, 0);
         Success (P) := True;
      end Worker;
   begin
      Threads (1);
      declare
         First : Worker (1);
         Second : Worker (2);
      begin
         null;
      end;
      Threads (0);
      pragma Assert (Success (1) and then Success (2) and then IDs (1) /= IDs (2), "independent concurrent owners");
      No_Leaks;
      Pass ("concurrent create, query and close of distinct owners");
   end Concurrent;
begin
   pragma Assert (Platforms.Kind = R.Success and then Platforms.Length = 2);
   for P in Index loop
      declare
         List : constant DD.Lists.Result := DD.Enumerate (Platforms.Value (P));
      begin
         pragma Assert (List.Kind = R.Success and then List.Length = 2);
         Devices (P) := [List.Value (2), List.Value (1)];
      end;
   end loop;
   Local_Rejections;
   Creation_Failures;
   Ownership;
   Release_Failures;
   Information;
   Independent;
   Concurrent;
   Ada.Text_IO.Put_Line ("PASS:" & Tests'Image & " deterministic context lifecycle scenarios");
end Context_Mock;