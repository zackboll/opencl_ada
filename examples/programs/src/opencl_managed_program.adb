--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Text_IO;
with OpenCL.Contexts;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Programs;
with OpenCL.Results;

procedure OpenCL_Managed_Program is
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package P renames OpenCL.Programs;
   package R renames OpenCL.Results;
   use Ada.Text_IO;
   use type P.Build_State, R.Outcome_Kind;

   procedure Fail (Message : String) is
   begin
      Put_Line (Standard_Error, Message);
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   end Fail;

   function OK (Action : String; Result : R.Outcome) return Boolean is
   begin
      if Result.Kind = R.Success then
         return True;
      end if;
      Fail (Action & ": " & Result.Kind'Image &
              (if Result.Status.Present then " (OpenCL" & Result.Status.Code'Image & ")" else ""));
      return False;
   end OK;

   procedure Demonstrate (Platform : D.Platform; CPU : D.Device) is
      Parent : C.Context;
      Valid, Invalid : P.Program;
      Result : R.Outcome;
      Name : constant R.Strings.Result := D.Devices.Name (CPU);
      Source : constant String :=
        "__kernel void add(__global const int *a, __global const int *b, __global int *out) {" & ASCII.LF &
        "    size_t i = get_global_id(0); out[i] = a[i] + b[i];" & ASCII.LF & "}";
   begin
      if not OK ("read CPU name", (Name.Kind, Name.Status)) then return; end if;
      Put_Line ("  Device: " & Name.Value);
      C.Create (Parent, Platform, [CPU], Result);
      if not OK ("create context", Result) then return; end if;
      P.Create_From_Source (Valid, Parent, Source, Result);
      if not OK ("create valid program", Result) then return; end if;
      P.Create_From_Source (Invalid, Parent, "__kernel void broken(void) { int x = ; }", Result);
      if not OK ("create invalid program", Result) then return; end if;
      C.Close (Parent, Result);
      if not OK ("close context", Result) then return; end if;

      if not OK ("build valid program", P.Build (Valid, [CPU], "-cl-std=CL1.2")) then return; end if;
      declare
         Status : constant P.Build_Statuses.Result := P.Build_Status (Valid, CPU);
      begin
         if not OK ("query successful build status", (Status.Kind, Status.Status)) then return; end if;
         if Status.Value.State /= P.Success then Fail ("unexpected successful build state"); return; end if;
         Put_Line ("Synchronous CPU compilation succeeded");
      end;

      declare
         Build : constant R.Outcome := P.Build (Invalid, [CPU]);
      begin
         if Build.Kind /= R.Runtime_Failure or else not Build.Status.Present or else not P.Is_Open (Invalid) then
            Fail ("expected native compilation failure with open owner");
            return;
         end if;
         Put_Line ("Deliberate compilation failure: OpenCL" & Build.Status.Code'Image);
      end;
      declare
         Status : constant P.Build_Statuses.Result := P.Build_Status (Invalid, CPU);
         Log : constant R.Strings.Result := P.Build_Log (Invalid, CPU);
      begin
         if not OK ("query failed build status", (Status.Kind, Status.Status)) then return; end if;
         if Status.Value.State /= P.Error then Fail ("unexpected failed build state"); return; end if;
         if not OK ("read compiler log", (Log.Kind, Log.Status)) then return; end if;
         Put_Line ("Compiler log (" & Log.Length'Image & " bytes):");
         Put_Line (Log.Value);
      end;

      P.Close (Invalid, Result);
      if not OK ("close failed program", Result) then return; end if;
      P.Close (Valid, Result);
      if not OK ("close successful program", Result) then return; end if;
      Put_Line ("Programs and context explicitly closed");
   end Demonstrate;

   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
begin
   if not OK ("enumerate platforms", (Platforms.Kind, Platforms.Status)) then return; end if;
   for Platform of Platforms.Value loop
      declare
         CPUs : constant D.Devices.Lists.Result := D.Devices.Enumerate (Platform, D.Devices.CPU);
      begin
         if CPUs.Kind = R.Success then
            Demonstrate (Platform, CPUs.Value (1));
            return;
         elsif CPUs.Kind /= R.No_Matching_Devices then
            if not OK ("enumerate CPUs", (CPUs.Kind, CPUs.Status)) then return; end if;
         end if;
      end;
   end loop;
   Fail ("No OpenCL CPU device found");
end OpenCL_Managed_Program;