--  SPDX-License-Identifier: Apache-2.0

with Ada.Environment_Variables;
with Ada.Text_IO;
with Interfaces.C;
with OpenCL.Contexts;
with OpenCL.Discovery.Borrowing;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Programs;
with OpenCL.Raw;
with OpenCL.Results;
with System;

procedure Program_Live is
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package DD renames D.Devices;
   package P renames OpenCL.Programs;
   package CL renames OpenCL.Raw;
   package R renames OpenCL.Results;
   package IC renames Interfaces.C;
   use Ada.Text_IO;
   use type CL.Context, CL.Device_ID, CL.Int, CL.Size_T, CL.Build_Status, D.Count, R.Outcome_Kind, P.Build_State;

   Valid_Source : constant String :=
     "__kernel void add(__global const int *a, __global const int *b, __global int *out) {" & ASCII.LF &
     "    size_t i = get_global_id(0); out[i] = a[i] + b[i];" & ASCII.LF & "}";
   Invalid_Source : constant String := "__kernel void broken(void) { int x = ; }";
   Options : constant String := "-cl-std=CL1.2";

   procedure Check (Label : String; Result : R.Outcome) is
   begin
      if Result.Kind /= R.Success then
         raise Program_Error with Label & ": " & Result.Kind'Image &
           (if Result.Status.Present then " OpenCL" & Result.Status.Code'Image else "");
      end if;
   end Check;

   procedure Metadata (Owner : P.Program; Parent : CL.Context; Device : D.Device) is
      Native : constant CL.Program := P.Borrow (Owner);
      Context : aliased CL.Context := CL.Null_Context;
      Dev : aliased CL.Device_ID := CL.Null_Device;
      Count, Refs : aliased CL.UInt := 0;
      Written : aliased CL.Size_T := 0;
      Typed_Context : constant P.Context_Identities.Result := P.Associated_Context (Owner);
      Typed_Refs : constant P.Counts.Result := P.Reference_Count (Owner);
      Typed_Count : constant P.Counts.Result := P.Number_Of_Devices (Owner);
      Typed_List : constant DD.Lists.Result := P.Associated_Devices (Owner);
   begin
      pragma Assert (CL.Get_Program_Info (Native, CL.Program_Context, Context'Size / 8, Context'Address,
                                          Written'Access) = CL.Success and then Written = Context'Size / 8);
      pragma Assert (CL.Get_Program_Info (Native, CL.Program_Reference_Count, Refs'Size / 8, Refs'Address,
                                          Written'Access) = CL.Success and then Written = Refs'Size / 8);
      pragma Assert (CL.Get_Program_Info (Native, CL.Program_Num_Devices, Count'Size / 8, Count'Address,
                                          Written'Access) = CL.Success and then Written = Count'Size / 8);
      pragma Assert (CL.Get_Program_Info (Native, CL.Program_Devices, Dev'Size / 8, Dev'Address,
                                          Written'Access) = CL.Success and then Written = Dev'Size / 8);
      pragma Assert (Typed_Context.Kind = R.Success and then Typed_Context.Value = Context and then Context = Parent);
      pragma Assert (Typed_Refs.Kind = R.Success and then Typed_Refs.Value = D.Count (Refs));
      pragma Assert (Typed_Count.Kind = R.Success and then Typed_Count.Value = D.Count (Count) and then
                       Typed_Count.Value = 1);
      pragma Assert (Typed_List.Kind = R.Success and then Typed_List.Length = 1 and then
                       D.Borrowing.Borrow (Typed_List.Value (1)) = Dev and then Dev = D.Borrowing.Borrow (Device));
   end Metadata;

   procedure Status (Owner : P.Program; Device : D.Device; Expected : P.Build_State; Code : CL.Build_Status) is
      Native : aliased CL.Build_Status := CL.Build_Success;
      Written : aliased CL.Size_T := 0;
      Typed : constant P.Build_Statuses.Result := P.Build_Status (Owner, Device);
   begin
      pragma Assert (CL.Get_Program_Build_Info
        (P.Borrow (Owner), D.Borrowing.Borrow (Device), CL.Program_Build_Status, Native'Size / 8,
         Native'Address, Written'Access) = CL.Success and then Written = Native'Size / 8);
      pragma Assert (Typed.Kind = R.Success and then Typed.Value.State = Expected and then
                       Typed.Value.Code = Native and then Native = Code);
   end Status;

   function Raw_String (Owner : P.Program; Device : D.Device; Selector : CL.Program_Build_Info) return String is
      ID : constant CL.Device_ID := D.Borrowing.Borrow (Device);
      Length, Written : aliased CL.Size_T := 0;
   begin
      pragma Assert (CL.Get_Program_Build_Info (P.Borrow (Owner), ID, Selector, 0, System.Null_Address,
                                                Length'Access) = CL.Success);
      pragma Assert (Length in 1 .. 65_536);
      declare
         Value : aliased IC.char_array (0 .. Length - 1);
      begin
         pragma Assert (CL.Get_Program_Build_Info (P.Borrow (Owner), ID, Selector, Length, Value (0)'Address,
                                                   Written'Access) = CL.Success and then Written = Length);
         return IC.To_Ada (Value);
      end;
   end Raw_String;

   procedure Compare_Strings (Owner : P.Program; Device : D.Device; Expect_Error : Boolean) is
      Typed_Options : constant R.Strings.Result := P.Build_Options (Owner, Device);
      Typed_Log : constant R.Strings.Result := P.Build_Log (Owner, Device);
   begin
      pragma Assert (Typed_Options.Kind = R.Success and then Typed_Options.Value = Options and then
                       Typed_Options.Value = Raw_String (Owner, Device, CL.Program_Build_Options));
      pragma Assert (Typed_Log.Kind = R.Success and then Typed_Log.Value = Raw_String (Owner, Device, CL.Program_Build_Log));
      if Expect_Error then
         pragma Assert (Typed_Log.Length > 0);
         declare
            Too_Small : constant R.Strings.Result := P.Build_Log
              (Owner, Device, (Max_Information_Bytes => CL.Size_T (Typed_Log.Length), others => <>));
            Exact : constant R.Strings.Result := P.Build_Log
              (Owner, Device, (Max_Information_Bytes => CL.Size_T (Typed_Log.Length) + 1, others => <>));
         begin
            pragma Assert (Too_Small.Kind = R.Resource_Limit and then Too_Small.Length = 0);
            pragma Assert (Exact.Kind = R.Success and then Exact.Value = Typed_Log.Value);
         end;
         Put_Line ("PoCL failed-build log:" & Typed_Log.Length'Image & " bytes; exact native budget" &
                   Natural'Image (Typed_Log.Length + 1) & " succeeds, one byte less rejected");
      else
         Put_Line ("PoCL successful-build log:" & Typed_Log.Length'Image & " bytes");
      end if;
   end Compare_Strings;

   procedure Cycle (Platform : D.Platform; Device : D.Device; Explicit : Boolean) is
      Good, Bad : P.Program;
      Context : CL.Context;
      Result : R.Outcome;
   begin
      declare
         Parent : C.Context;
      begin
         C.Create (Parent, Platform, [Device], Result); Check ("create context", Result);
         Context := C.Borrow (Parent);
         P.Create_From_Source (Good, Parent, Valid_Source, Result); Check ("create valid source", Result);
         P.Create_From_Source (Bad, Parent, Invalid_Source, Result); Check ("create invalid source", Result);
         if Explicit then
            C.Close (Parent, Result); Check ("close parent", Result);
         end if;
      end;
      Metadata (Good, Context, Device);
      Metadata (Bad, Context, Device);
      Status (Good, Device, P.None, CL.Build_None);
      Status (Bad, Device, P.None, CL.Build_None);
      Result := P.Build (Good, [Device], Options); Check ("build valid source", Result);
      pragma Assert (Result.Status.Present and then Result.Status.Code = CL.Success);
      Status (Good, Device, P.Success, CL.Build_Success);
      Compare_Strings (Good, Device, False);
      P.Close (Good, Result); Check ("close successful program", Result);
      pragma Assert (not P.Is_Open (Good) and then P.Is_Open (Bad));

      declare
         Compilation : constant R.Outcome := P.Build (Bad, [Device], Options);
      begin
         pragma Assert (Compilation.Kind = R.Runtime_Failure and then Compilation.Status.Present and then
                          Compilation.Status.Code = CL.Build_Program_Failure and then P.Is_Open (Bad));
         Status (Bad, Device, P.Error, CL.Build_Error);
         Compare_Strings (Bad, Device, True);
         Put_Line ("PoCL compilation return:" & Compilation.Status.Code'Image & " / build status:" & CL.Build_Error'Image);
      end;
      if Explicit then
         P.Close (Bad, Result); Check ("close failed program", Result);
      end if;
   end Cycle;

   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
begin
   Check ("platform discovery", (Platforms.Kind, Platforms.Status));
   for Platform of Platforms.Value loop
      declare
         Name : constant R.Strings.Result := D.Platforms.Name (Platform);
      begin
         Check ("platform name", (Name.Kind, Name.Status));
         if Name.Value = Ada.Environment_Variables.Value
           ("OPENCL_QUALIFICATION_PLATFORM", "Portable Computing Language")
         then
            declare
               Version : constant R.Strings.Result := D.Platforms.Version (Platform);
               Devices : constant DD.Lists.Result := DD.Enumerate (Platform, DD.CPU);
            begin
               Check ("PoCL CPU discovery", (Devices.Kind, Devices.Status));
               Check ("platform version", (Version.Kind, Version.Status));
               declare
                  Device : constant D.Device := Devices.Value (1);
                  Device_Name : constant R.Strings.Result := DD.Name (Device);
                  Driver : constant R.Strings.Result := DD.Driver_Version (Device);
               begin
                  Check ("device name", (Device_Name.Kind, Device_Name.Status));
                  Check ("driver version", (Driver.Kind, Driver.Status));
                  Put_Line ("Program PoCL platform: " & Name.Value & " / " & Version.Value);
                  Put_Line ("Program PoCL device: " & Device_Name.Value & " / driver " & Driver.Value);
                  for Repeat in 1 .. 4 loop
                     Cycle (Platform, Device, Explicit => Repeat mod 2 = 0);
                  end loop;
               end;
               Put_Line ("PASS: 4 native PoCL program cycles; 4 successful and 4 failed builds; no kernels created");
               return;
            end;
         end if;
      end;
   end loop;
   raise Program_Error with "No PoCL CPU device found";
end Program_Live;