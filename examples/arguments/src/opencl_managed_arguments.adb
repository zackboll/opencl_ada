--  SPDX-License-Identifier: Apache-2.0
with Ada.Command_Line;
with Ada.Exceptions;
with Ada.Text_IO;
with OpenCL.Buffers;
with OpenCL.Contexts;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Kernels;
with OpenCL.Programs;
with OpenCL.Raw;
with OpenCL.Results;

procedure OpenCL_Managed_Arguments is
   package B renames OpenCL.Buffers;
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package DD renames D.Devices;
   package K renames OpenCL.Kernels;
   package P renames OpenCL.Programs;
   package R renames OpenCL.Results;
   use Ada.Text_IO;
   use type D.Byte_Count, R.Outcome_Kind;
   Operation_Failed : exception;

   procedure Require (Label : String; Result : R.Outcome) is
   begin
      if Result.Kind /= R.Success then
         raise Operation_Failed with Label & ": " & Result.Kind'Image &
           (if Result.Status.Present then " OpenCL" & Result.Status.Code'Image else "");
      end if;
   end Require;

   procedure Demonstrate (Platform : D.Platform; Device : D.Device) is
      Context : C.Context;
      Program : P.Program;
      Kernel : K.Kernel;
      Buffer : B.Buffer;
      Result : R.Outcome;
      Reply : K.Assignment_Result;
      Name : constant R.Strings.Result := DD.Name (Device);

      procedure Check_Assignment (Label : String) is
      begin
         if Reply.Cleanup.Kind /= R.Success then
            Put_Line (Standard_Error, Label & " cleanup status:" & Reply.Cleanup.Status.Code'Image);
            K.Retry_Cleanup (Kernel, Result);
            Require ("retry " & Label & " cleanup", Result);
         end if;
         Require (Label, Reply.Assignment);
      end Check_Assignment;
   begin
      Require ("device name", (Name.Kind, Name.Status));
      Put_Line ("  Device: " & Name.Value);
      C.Create (Context, Platform, [Device], Result);
      Require ("create context", Result);
      P.Create_From_Source (Program, Context,
        "__kernel void example(int x, __global int *out, __local int *tile) { tile[0] = x; out[0] = tile[0]; }",
        Result);
      Require ("create source", Result);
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
      Require ("compile", Result);
      K.Create (Kernel, Program, "example", Result);
      Require ("create kernel", Result);
      B.Create (Buffer, Context, 256, B.Read_Write, Result);
      Require ("create buffer", Result);
      K.Set_Argument (Kernel, 0, OpenCL.Raw.Int'(42), Reply);
      Check_Assignment ("bind int");
      K.Set_Argument (Kernel, 1, Buffer, Reply);
      Check_Assignment ("bind buffer");
      B.Close (Buffer, Result);
      Require ("close original buffer", Result);
      K.Set_Local_Argument (Kernel, 2, 64, Reply);
      Check_Assignment ("bind local memory");
      declare
         Ready : constant K.Readiness.Result := K.Arguments_Ready (Kernel);
         Bytes : constant K.Memory_Sizes.Result := K.Bound_Local_Memory_Bytes (Kernel);
      begin
         Require ("readiness", (Ready.Kind, Ready.Status));
         Require ("dynamic bytes", (Bytes.Kind, Bytes.Status));
         if not Ready.Value or else Bytes.Value /= 64 then
            raise Operation_Failed with "unexpected managed argument state";
         end if;
         Put_Line ("Arguments ready after original buffer owner closed");
         Put_Line ("  Managed dynamic local bytes:" & Bytes.Value'Image);
      end;
      P.Close (Program, Result);
      Require ("close program", Result);
      C.Close (Context, Result);
      Require ("close context", Result);
      K.Close (Kernel, Result);
      Require ("close kernel and its buffer reference", Result);
      Put_Line ("All owners closed; kernel not executed");
   end Demonstrate;
begin
   declare
      Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
   begin
      Require ("platform discovery", (Platforms.Kind, Platforms.Status));
      for Platform of Platforms.Value loop
         declare
            Devices : constant DD.Lists.Result := DD.Enumerate (Platform, DD.CPU);
         begin
            if Devices.Kind /= R.No_Matching_Devices then
               Require ("CPU device discovery", (Devices.Kind, Devices.Status));
               Demonstrate (Platform, Devices.Value (1));
               return;
            end if;
         end;
      end loop;
   end;
   raise Operation_Failed with "no OpenCL CPU device found";
exception
   when Error : Operation_Failed =>
      Put_Line (Standard_Error, Ada.Exceptions.Exception_Message (Error));
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
end OpenCL_Managed_Arguments;