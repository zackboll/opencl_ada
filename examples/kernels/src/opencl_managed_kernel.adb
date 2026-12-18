--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Exceptions;
with Ada.Text_IO;
with OpenCL.Contexts;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Kernels;
with OpenCL.Programs;
with OpenCL.Results;

procedure OpenCL_Managed_Kernel is
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package DD renames D.Devices;
   package K renames OpenCL.Kernels;
   package P renames OpenCL.Programs;
   package R renames OpenCL.Results;
   use Ada.Text_IO;
   use type R.Outcome_Kind;

   Operation_Failed : exception;
   procedure Require (Label : String; Result : R.Outcome) is
   begin
      if Result.Kind /= R.Success then
         raise Operation_Failed with Label & ": " & Result.Kind'Image &
           (if Result.Status.Present then " OpenCL" & Result.Status.Code'Image else "");
      end if;
   end Require;

   procedure Show (Platform : D.Platform; Device : D.Device) is
      Context : C.Context;
      Program : P.Program;
      Kernel : K.Kernel;
      Result : R.Outcome;
      Device_Name : constant R.Strings.Result := DD.Name (Device);
   begin
      Require ("device name", (Device_Name.Kind, Device_Name.Status));
      Put_Line ("  Device: " & Device_Name.Value);
      C.Create (Context, Platform, [Device], Result);
      Require ("create context", Result);
      P.Create_From_Source (Program, Context, "__kernel void example(void) {}", Result);
      Require ("create program", Result);
      Result := P.Build (Program, [Device]);
      if Result.Kind /= R.Success then
         declare
            Log : constant R.Strings.Result := P.Build_Log (Program, Device);
         begin
            if Log.Kind = R.Success then
               Put_Line (Standard_Error, Log.Value);
            end if;
         end;
      end if;
      Require ("build program", Result);
      K.Create (Kernel, Program, "example", Result);
      Require ("create kernel", Result);
      P.Close (Program, Result);
      Require ("close program owner", Result);
      declare
         Name : constant R.Strings.Result := K.Function_Name (Kernel);
         Count : constant K.Counts.Result := K.Number_Of_Arguments (Kernel);
         Size : constant K.Sizes.Result := K.Work_Group_Size (Kernel, Device);
         Preferred : constant K.Sizes.Result := K.Preferred_Work_Group_Size_Multiple (Kernel, Device);
         Local : constant K.Memory_Sizes.Result := K.Local_Memory_Size (Kernel, Device);
      begin
         Require ("function name", (Name.Kind, Name.Status));
         Require ("argument count", (Count.Kind, Count.Status));
         Require ("work-group size", (Size.Kind, Size.Status));
         Require ("preferred multiple", (Preferred.Kind, Preferred.Status));
         Require ("local memory", (Local.Kind, Local.Status));
         Put_Line ("  Kernel still usable after program owner closed: " & Name.Value);
         Put_Line ("  Arguments:" & Count.Value'Image);
         Put_Line ("  Kernel work-group size:" & Size.Value'Image);
         Put_Line ("  Preferred multiple:" & Preferred.Value'Image);
         Put_Line ("  Local memory bytes:" & Local.Value'Image);
      end;
      K.Close (Kernel, Result);
      Require ("close kernel", Result);
      C.Close (Context, Result);
      Require ("close context", Result);
      Put_Line ("Kernel, program and context explicitly closed");
   end Show;

   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
begin
   Require ("platform discovery", (Platforms.Kind, Platforms.Status));
   for Platform of Platforms.Value loop
      declare
         Devices : constant DD.Lists.Result := DD.Enumerate (Platform, DD.CPU);
      begin
         if Devices.Kind /= R.No_Matching_Devices then
            Require ("CPU device discovery", (Devices.Kind, Devices.Status));
            Show (Platform, Devices.Value (1));
            return;
         end if;
      end;
   end loop;
   raise Operation_Failed with "No CPU OpenCL device found";
exception
   when Error : Operation_Failed =>
      Put_Line (Standard_Error, Ada.Exceptions.Exception_Message (Error));
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
end OpenCL_Managed_Kernel;