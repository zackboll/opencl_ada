--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Exceptions;
with Ada.Text_IO;
with OpenCL.Buffers;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Execution;
with OpenCL.Kernels;
with OpenCL.Programs.Compilation;
with OpenCL.Raw;
with OpenCL.Results;

procedure OpenCL_Separate_Compilation is
   package B renames OpenCL.Buffers;
   package Q renames OpenCL.Command_Queues;
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package E renames OpenCL.Execution;
   package K renames OpenCL.Kernels;
   package P renames OpenCL.Programs;
   package PC renames OpenCL.Programs.Compilation;
   package R renames OpenCL.Results;
   use Ada.Text_IO;
   use type B.Byte, E.Execution_State, R.Outcome_Kind;
   N : constant := 256;
   Header_Name : aliased constant String := "transform.h";
   Declaration : constant String := "int transform(int, int);";
   Include : constant String := "#include ""transform.h""" & ASCII.LF;
   Implementation : constant String := Include & "int transform(int x, int b) { return x*7+b; }";
   Source : constant String := Include &
     "__kernel void map_bytes(__global uchar *out, int bias) { int i=get_global_id(0);" &
     " out[i]=(uchar)transform(i,bias); }";

   procedure Check (Label : String; Result : R.Outcome) is
   begin
      if Result.Kind /= R.Success then
         raise Program_Error with Label & ": " & Result.Kind'Image &
           (if Result.Status.Present then " (OpenCL" & Result.Status.Code'Image & ")" else "");
      end if;
   end Check;

   procedure Compute (Platform : D.Platform; Device : D.Device) is
      Compiler : constant D.Devices.Availability.Result := D.Devices.Compiler_Available (Device);
      Linker : constant D.Devices.Availability.Result := D.Devices.Linker_Available (Device);
      Name : constant R.Strings.Result := D.Devices.Name (Device);
      Context : C.Context;
      Queue : Q.Command_Queue;
      Header, Helper, Main : aliased P.Program;
      Program : P.Program;
      Kernel : K.Kernel;
      Output : B.Buffer;
      Host : aliased B.Byte_Array := [0 .. N - 1 => 0];
      Result : R.Outcome;
      Assigned : K.Assignment_Result;
   begin
      Check ("device name", (Name.Kind, Name.Status));
      Put_Line ("  Device: " & Name.Value);
      Check ("compiler query", (Compiler.Kind, Compiler.Status));
      Check ("linker query", (Linker.Kind, Linker.Status));
      if not Compiler.Value or else not Linker.Value then
         raise Program_Error with "compiler and linker required";
      end if;
      C.Create (Context, Platform, [Device], Result);
      Check ("create context", Result);
      P.Create_From_Source (Header, Context, Declaration, Result);
      Check ("header", Result);
      P.Create_From_Source (Helper, Context, Implementation, Result);
      Check ("implementation", Result);
      P.Create_From_Source (Main, Context, Source, Result);
      Check ("kernel source", Result);
      Check ("compile helper", PC.Compile (Helper, [Device], [(Header'Access, Header_Name'Access)]));
      Check ("compile kernel", PC.Compile (Main, [Device], [(Header'Access, Header_Name'Access)]));
      PC.Link (Program, Context, [Device], [(Source => Main'Access), (Source => Helper'Access)], PC.Executable, Result);
      Check ("link", Result);
      P.Close (Header, Result); Check ("close header", Result);
      P.Close (Helper, Result); Check ("close helper", Result);
      P.Close (Main, Result); Check ("close main", Result);

      Q.Create (Queue, Context, Device, (others => <>), Q.Legacy, Result);
      Check ("create queue", Result);
      K.Create (Kernel, Program, "map_bytes", Result);
      Check ("create kernel", Result);
      B.Create (Output, Context, N, B.Write_Only, Result);
      Check ("create output", Result);
      K.Set_Argument (Kernel, 0, Output, Assigned);
      Check ("bind output", Assigned.Assignment);
      K.Set_Argument (Kernel, 1, OpenCL.Raw.Int'(11), Assigned);
      Check ("bind bias", Assigned.Assignment);
      declare
         Launch : constant E.Execution_Result := E.Run (Queue, Kernel, [N]);
      begin
         if Launch.State /= E.Completed then
            raise Program_Error with "execution did not complete: " & Launch.State'Image;
         end if;
      end;
      B.Read (Queue, Output, 0, Host, Result);
      Check ("read", Result);
      for I in Host'Range loop
         if Host (I) /= B.Byte ((7 * I + 11) mod 256) then
            raise Program_Error with "mismatch at index" & I'Image;
         end if;
      end loop;
      K.Close (Kernel, Result); Check ("close kernel", Result);
      B.Close (Output, Result); Check ("close buffer", Result);
      P.Close (Program, Result); Check ("close executable", Result);
      Q.Close (Queue, Result); Check ("close queue", Result);
      C.Close (Context, Result); Check ("close context", Result);
      Put_Line ("Separate compilation verified: 256 bytes; owners closed");
   end Compute;

   --  Pass --gpu to select a GPU instead of a CPU.
   Wanted : constant D.Devices.Device_Type :=
     (if Ada.Command_Line.Argument_Count = 1 and then Ada.Command_Line.Argument (1) = "--gpu"
      then D.Devices.GPU else D.Devices.CPU);
   Available : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
begin
   Check ("enumerate platforms", (Available.Kind, Available.Status));
   for Platform of Available.Value loop
      declare
         Devices : constant D.Devices.Lists.Result := D.Devices.Enumerate (Platform, Wanted);
      begin
         if Devices.Kind /= R.No_Matching_Devices then
            Check ("enumerate devices", (Devices.Kind, Devices.Status));
            Compute (Platform, Devices.Value (1));
            return;
         end if;
      end;
   end loop;
   raise Program_Error with "no matching OpenCL device";
exception
   when Error : others =>
      Put_Line (Standard_Error, Ada.Exceptions.Exception_Message (Error));
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
end OpenCL_Separate_Compilation;
