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
with OpenCL.Programs.Binaries;
with OpenCL.Raw;
with OpenCL.Results;

procedure Compilation_Live is
   package B renames OpenCL.Buffers;
   package Q renames OpenCL.Command_Queues;
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package E renames OpenCL.Execution;
   package K renames OpenCL.Kernels;
   package P renames OpenCL.Programs;
   package PC renames OpenCL.Programs.Compilation;
   package R renames OpenCL.Results;
   package PB renames P.Binaries;
   package CL renames OpenCL.Raw;
   use type CL.Int, CL.Context, PB.Binary_Class;
   use Ada.Text_IO;
   Simulator : constant Boolean := Ada.Command_Line.Argument_Count = 1 and then
     Ada.Command_Line.Argument (1) = "--oclgrind-21.10";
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

   procedure Verify (Owner : P.Program; Device : D.Device; Expected : PB.Binary_Class) is
      Kind : constant PB.Binary_Types.Result := PB.Binary_Type (Owner, Device);
   begin
      Check ("binary type", (Kind.Kind, Kind.Status));
      Put_Line ("  Binary: " & Kind.Value.Class'Image);
      if Kind.Value.Class /= Expected then
         raise Program_Error with "expected " & Expected'Image;
      end if;
   end Verify;

   procedure Compute (Platform : D.Platform; Device : D.Device) is
      Compiler : constant D.Devices.Availability.Result := D.Devices.Compiler_Available (Device);
      Linker : constant D.Devices.Availability.Result := D.Devices.Linker_Available (Device);
      Name : constant R.Strings.Result := D.Devices.Name (Device);
      Context : C.Context;
      Queue : Q.Command_Queue;
      Header, Helper, Main, Library, Bad : aliased P.Program;
      Direct, Via_Library : P.Program;
      Identity : CL.Context;
      Result : R.Outcome;
      procedure Execute (Program : P.Program) is
         Kernel : K.Kernel;
         Output : B.Buffer;
         Host : aliased B.Byte_Array := [0 .. N - 1 => 0];
         Assigned : K.Assignment_Result;
      begin
         pragma Assert (P.Associated_Context (Program).Value = Identity, "context identity");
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
         Put_Line ("  256 bytes verified after input closure");
      end Execute;

   begin
      Check ("device name", (Name.Kind, Name.Status));
      Put_Line ("  Device: " & Name.Value);
      Check ("compiler query", (Compiler.Kind, Compiler.Status));
      Check ("linker query", (Linker.Kind, Linker.Status));
      Put_Line ("  Compiler " & Compiler.Value'Image & "; linker " & Linker.Value'Image);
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
      Identity := C.Borrow (Context);
      declare
         Headers : constant PC.Header_List := [(Header'Access, Header_Name'Access)];
         procedure Compile (Unit : P.Program) is
         begin
            Result := PC.Compile (Unit, [Device], Headers);
            if Result.Kind /= R.Success then
               Put_Line (Standard_Error, P.Build_Log (Unit, Device).Value);
            end if;
            Check ("compile", Result);
            Verify (Unit, Device, PB.Compiled_Object);
         end Compile;
      begin
         Compile (Helper);
         Compile (Main);
      end;
      PC.Link (Direct, Context, [Device], [(Source => Main'Access), (Source => Helper'Access)], PC.Executable, Result);
      Check ("direct link", Result);
      Verify (Direct, Device, PB.Executable);
      PC.Link (Library, Context, [Device], [(Source => Helper'Access)], PC.Library, Result);
      Check ("library link", Result);
      Verify (Library, Device, PB.Library);
      PC.Link (Via_Library, Context, [Device], [(Source => Main'Access), (Source => Library'Access)],
               PC.Executable, Result);
      Check ("library consumer", Result);
      Verify (Via_Library, Device, PB.Executable);
      P.Create_From_Source (Bad, Context, "int invalid( {", Result);
      Check ("invalid source", Result);
      Result := PC.Compile (Bad, [Device]);
      pragma Assert (Result.Kind = R.Runtime_Failure and then Result.Status.Code =
                     (if Simulator then CL.Build_Program_Failure else CL.Compile_Program_Failure), "compiler status");
      declare
         Log : constant R.Strings.Result := P.Build_Log (Bad, Device, (Max_Information_Bytes => 65_536, others => <>));
      begin
         pragma Assert (Log.Kind = R.Success and then Log.Length > 0, "compiler diagnostics");
         Put_Line ("  Expected invalid source:" & Result.Status.Code'Image & "; log bytes" & Log.Length'Image);
      end;
      P.Close (Bad, Result); Check ("close invalid source", Result);
      PC.Link (Bad, Context, [Device], [(Source => Main'Access)], PC.Executable, Result);
      Put_Line ("  Unresolved: " & Result.Kind'Image & Result.Status.Code'Image);
      if Simulator then
         pragma Assert (Result.Kind = R.Success and then Result.Status.Code = CL.Success and then P.Is_Open (Bad));
         Put_Line ("DEVIATION: Oclgrind 21.10 reports -11 on compile failure and accepts an unresolved external");
         P.Close (Bad, Result); Check ("close unresolved simulator program", Result);
      else
         pragma Assert (Result.Kind = R.Runtime_Failure and then Result.Status.Code = CL.Link_Program_Failure
                        and then P.Is_Open (Bad) = P.Is_Failed_Link (Bad), "unresolved external");
         --  The specification allows either reply. Record which one was seen.
         Put_Line ("  Failed link returned a program: " & P.Is_Open (Bad)'Image);
         if P.Is_Open (Bad) then
            declare
               Log : constant R.Strings.Result := P.Build_Log (Bad, Device, (Max_Information_Bytes => 65_536, others => <>));
            begin
               Check ("link log", (Log.Kind, Log.Status));
               Put_Line ("  Link log bytes" & Log.Length'Image);
            end;
            P.Close (Bad, Result); Check ("close failed link", Result);
         end if;
      end if;
      P.Close (Header, Result); Check ("close header", Result);
      P.Close (Helper, Result); Check ("close helper", Result);
      P.Close (Main, Result); Check ("close main", Result);
      P.Close (Library, Result); Check ("close library", Result);
      Q.Create (Queue, Context, Device, (others => <>), Q.Legacy, Result);
      Check ("create queue", Result);
      Execute (Direct);
      P.Close (Direct, Result); Check ("close direct", Result);
      Execute (Via_Library);
      Q.Close (Queue, Result); Check ("close queue", Result);
      C.Close (Context, Result); Check ("close context", Result);
      pragma Assert (P.Associated_Context (Via_Library).Value = Identity, "executable holds context");
      Verify (Via_Library, Device, PB.Executable);
      P.Close (Via_Library, Result); Check ("close linked library", Result);
      Put_Line ("PASS: separate compilation live");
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
end Compilation_Live;
