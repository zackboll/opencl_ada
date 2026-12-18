--  SPDX-License-Identifier: Apache-2.0
with Ada.Text_IO;
with OpenCL.Contexts;
with OpenCL.Discovery.Borrowing;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Raw;
with OpenCL.Results;
with System;

procedure Context_Live is
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package DD renames D.Devices;
   package CL renames OpenCL.Raw;
   package R renames OpenCL.Results;
   use type CL.Context, CL.Device_ID, CL.Int, CL.Size_T, CL.UInt, D.Count, D.Device, D.Platform, R.Outcome_Kind;

   Available : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
   Platform : D.Platform;
   CPU : D.Device;
   Found : Boolean := False;
   Result : R.Outcome;

   procedure Inspect (Owner : C.Context; Single : Boolean) is
      Ref : constant C.Counts.Result := C.Reference_Count (Owner);
      Count : constant C.Counts.Result := C.Number_Of_Devices (Owner);
      Items : constant DD.Lists.Result := C.Associated_Devices (Owner);
      Prop : constant C.Platforms.Result := C.Platform_Property (Owner);
      Raw_Count : aliased CL.UInt := 0;
      Bytes : aliased CL.Size_T := 0;
      Seen : Boolean := False;
   begin
      pragma Assert (C.Is_Open (Owner) and then Count.Kind = R.Success and then Items.Kind = R.Success);
      pragma Assert (Ref.Kind = R.Success and then Ref.Value > 0, "PoCL reference count observation");
      pragma Assert (Prop.Kind = R.Success and then Prop.Value = Platform, "PoCL platform property");
      pragma Assert (CL.Get_Context_Info (C.Borrow (Owner), CL.Context_Num_Devices,
                                          Raw_Count'Size / System.Storage_Unit, Raw_Count'Address, Bytes'Access) = CL.Success);
      pragma Assert (Bytes = Raw_Count'Size / System.Storage_Unit and then
                     Count.Value = D.Count (Raw_Count) and then Raw_Count = CL.UInt (Items.Length));
      pragma Assert (CL.Get_Context_Info (C.Borrow (Owner), CL.Context_Reference_Count,
                                          Raw_Count'Size / System.Storage_Unit, Raw_Count'Address, Bytes'Access) = CL.Success);
      pragma Assert (Bytes = Raw_Count'Size / System.Storage_Unit and then Raw_Count > 0);
      --  Observations from separate calls need not have equal values.
      declare
         type IDs is array (Positive range <>) of aliased CL.Device_ID with Convention => C;
         Raw_Items : IDs (Items.Value'Range) := [others => CL.Null_Device];
         Capacity : constant CL.Size_T := CL.Size_T (Items.Length) * IDs'Component_Size / System.Storage_Unit;
      begin
         pragma Assert (CL.Get_Context_Info (C.Borrow (Owner), CL.Context_Devices, Capacity,
                                             Raw_Items (1)'Address, Bytes'Access) = CL.Success and then Bytes = Capacity);
         for I in Items.Value'Range loop
            pragma Assert (D.Borrowing.Borrow (Items.Value (I)) = Raw_Items (I), "PoCL device identity/order");
            Seen := Seen or else Items.Value (I) = CPU;
         end loop;
      end;
      pragma Assert (Seen and then (not Single or else Items.Length = 1));
   end Inspect;
begin
   pragma Assert (Available.Kind = R.Success, "PoCL platforms required");
   for P of Available.Value loop
      declare
         Devices : constant DD.Lists.Result := DD.Enumerate (P, DD.CPU);
      begin
         if Devices.Kind = R.Success and then Devices.Length > 0 then
            Platform := P;
            CPU := Devices.Value (1);
            Found := True;
            exit;
         end if;
      end;
   end loop;
   pragma Assert (Found, "PoCL CPU device required");

   declare
      First : C.Context;
      Second : C.Context;
      Invalid : D.Device;
      Status : aliased CL.Int := 0;
   begin
      C.Create (First, Platform, [Invalid], Result);
      pragma Assert (Result.Kind = R.Invalid_Argument);
      C.Create (First, Platform, DD.Device_Type'(0), Result);
      pragma Assert (Result.Kind = R.Invalid_Argument);
      pragma Assert (CL.Create_Context (null, 0, null, null, System.Null_Address, Status'Access) = CL.Null_Context
                       and then Status = CL.Invalid_Value, "safe native invalid arguments");
      C.Create (First, Platform, [CPU], Result);
      pragma Assert (Result.Kind = R.Success, "PoCL explicit device context");
      C.Create (Second, Platform, DD.CPU, Result);
      pragma Assert (Result.Kind = R.Success, "PoCL filter context");
      pragma Assert (C.Borrow (First) /= C.Borrow (Second));
      Inspect (First, Single => True);
      Inspect (Second, Single => False);
      C.Close (First, Result);
      pragma Assert (Result.Kind = R.Success and then not C.Is_Open (First));
      Inspect (Second, Single => False);
      --  Second is finalized automatically here without affecting First.
   end;
   for Iteration in 1 .. 12 loop
      declare
         Owner : C.Context;
      begin
         C.Create (Owner, Platform, [CPU], Result);
         pragma Assert (Result.Kind = R.Success);
         Inspect (Owner, Single => True);
         if Iteration mod 2 = 0 then
            C.Close (Owner, Result);
            pragma Assert (Result.Kind = R.Success and then not C.Is_Open (Owner));
         end if;
      end;
   end loop;
   Ada.Text_IO.Put_Line ("PASS: PoCL managed contexts, raw comparisons, repeated close and finalization");
end Context_Live;