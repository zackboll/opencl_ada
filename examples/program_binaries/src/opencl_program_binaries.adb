--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Exceptions;
with Ada.Text_IO;
with Ada.Unchecked_Deallocation;
with OpenCL.Buffers;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Execution;
with OpenCL.Kernels;
with OpenCL.Programs.Binaries;
with OpenCL.Raw;
with OpenCL.Results;

procedure OpenCL_Program_Binaries is
   package B renames OpenCL.Buffers;
   package Q renames OpenCL.Command_Queues;
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package E renames OpenCL.Execution;
   package K renames OpenCL.Kernels;
   package P renames OpenCL.Programs;
   package PB renames OpenCL.Programs.Binaries;
   package R renames OpenCL.Results;
   use Ada.Text_IO;
   use type B.Byte, D.Native_Size, E.Execution_State, PB.Binary_Class, PB.Creation_State, PB.Export_State,
            R.Outcome_Kind;

   N : constant := 256;
   Bias : constant := 11;
   Source : constant String :=
     "__kernel void mix_add(__global const uchar *a, __global const uchar *b, __global uchar *out, int bias) {" &
     ASCII.LF & "    size_t i = get_global_id(0); out[i] = (uchar)(a[i] + 3 * b[i] + bias);" & ASCII.LF & "}";

   --  Binaries can be large, so they live on the heap.
   type Binary_Access is access B.Byte_Array;
   procedure Free is new Ada.Unchecked_Deallocation (B.Byte_Array, Binary_Access);

   procedure Check (Label : String; Result : R.Outcome) is
   begin
      if Result.Kind /= R.Success then
         raise Program_Error with Label & ": " & Result.Kind'Image &
           (if Result.Status.Present then " (OpenCL" & Result.Status.Code'Image & ")" else "");
      end if;
   end Check;

   procedure Build (Program : P.Program; Device : D.Device) is
      Result : constant R.Outcome := P.Build (Program, [Device]);
   begin
      if Result.Kind /= R.Success then
         declare
            Log : constant R.Strings.Result := P.Build_Log (Program, Device);
         begin
            if Log.Kind = R.Success then
               Put_Line (Standard_Error, Log.Value);
            end if;
         end;
      end if;
      Check ("build program", Result);
   end Build;

   --  Compile from source, then take an owned copy of the device's binary.
   function Compile_And_Export (Context : C.Context; Device : D.Device) return Binary_Access is
      Program : P.Program;
      Result : R.Outcome;
   begin
      P.Create_From_Source (Program, Context, Source, Result);
      Check ("create source program", Result);
      Build (Program, Device);
      declare
         Size : constant PB.Sizes.Result := PB.Binary_Size (Program, Device);
         Kind : constant PB.Binary_Types.Result := PB.Binary_Type (Program, Device);
      begin
         Check ("query binary size", (Size.Kind, Size.Status));
         Check ("query binary type", (Kind.Kind, Kind.Status));
         if Size.Value = 0 then
            raise Program_Error with "NOT_SUPPORTED: the runtime offers no binary for this device";
         end if;
         Put_Line ("  Binary:" & Size.Value'Image & " bytes, type " & Kind.Value.Class'Image);
         if Kind.Value.Class /= PB.Executable then
            raise Program_Error with "a built program did not report an executable binary";
         end if;
         return Binary : constant Binary_Access := new B.Byte_Array (1 .. Integer (Size.Value)) do
            declare
               Export : PB.Export_Result;
            begin
               PB.Export_Binary (Program, Device, Binary.all, Export);
               if Export.State /= PB.Exported or else Export.Length /= Binary'Length then
                  raise Program_Error with "export: " & Export.State'Image & " " & Export.Outcome.Kind'Image;
               end if;
            end;
            P.Close (Program, Result);
            Check ("close source program", Result);
            Put_Line ("  Exported the binary and closed the source program");
         end return;
      end;
   end Compile_And_Export;

   procedure Compute (Platform : D.Platform; Device : D.Device) is
      Context : C.Context;
      Queue : Q.Command_Queue;
      Program : P.Program;
      Kernel : K.Kernel;
      A, B_Input, Output : B.Buffer;
      Host_A : aliased constant B.Byte_Array := [for I in 0 .. N - 1 => B.Byte (I mod 256)];
      Host_B : aliased constant B.Byte_Array := [for I in 0 .. N - 1 => B.Byte ((7 * I + 5) mod 256)];
      Host_Out : aliased B.Byte_Array := [0 .. N - 1 => 0];
      Binary : Binary_Access;
      Result : R.Outcome;
      Assigned : K.Assignment_Result;
      Name : constant R.Strings.Result := D.Devices.Name (Device);
   begin
      Check ("device name", (Name.Kind, Name.Status));
      Put_Line ("  Device: " & Name.Value);
      C.Create (Context, Platform, [Device], Result);
      Check ("create context", Result);
      Q.Create (Queue, Context, Device, (others => <>), Q.Legacy, Result);
      Check ("create queue", Result);
      Binary := Compile_And_Export (Context, Device);

      declare
         Creation : PB.Creation_Result;
      begin
         PB.Create_From_Binary (Program, Context, Device, Binary.all, Creation);
         Free (Binary);
         if Creation.State /= PB.Created then
            raise Program_Error with "import: " & Creation.State'Image & " " & Creation.Outcome.Kind'Image &
              (if Creation.Outcome.Status.Present then " (OpenCL" & Creation.Outcome.Status.Code'Image & ")"
               else "");
         end if;
      end;
      Put_Line ("  Created a new program from the binary");
      Build (Program, Device);
      K.Create (Kernel, Program, "mix_add", Result);
      Check ("create kernel", Result);

      B.Create (A, Context, N, B.Read_Only, Result);
      Check ("create input A", Result);
      B.Create (B_Input, Context, N, B.Read_Only, Result);
      Check ("create input B", Result);
      B.Create (Output, Context, N, B.Write_Only, Result);
      Check ("create output", Result);
      B.Write (Queue, A, 0, Host_A, Result);
      Check ("write A", Result);
      B.Write (Queue, B_Input, 0, Host_B, Result);
      Check ("write B", Result);
      B.Write (Queue, Output, 0, Host_Out, Result);
      Check ("initialize output", Result);
      K.Set_Argument (Kernel, 0, A, Assigned);
      Check ("bind A", Assigned.Assignment);
      K.Set_Argument (Kernel, 1, B_Input, Assigned);
      Check ("bind B", Assigned.Assignment);
      K.Set_Argument (Kernel, 2, Output, Assigned);
      Check ("bind output", Assigned.Assignment);
      K.Set_Argument (Kernel, 3, OpenCL.Raw.Int'(Bias), Assigned);
      Check ("bind bias", Assigned.Assignment);
      declare
         Launch : constant E.Execution_Result := E.Run (Queue, Kernel, [N]);
      begin
         if Launch.State /= E.Completed then
            raise Program_Error with "execution did not complete: " & Launch.State'Image;
         end if;
      end;
      B.Read (Queue, Output, 0, Host_Out, Result);
      Check ("read output", Result);
      for I in Host_Out'Range loop
         --  Independent host calculation of the kernel.
         if Host_Out (I) /= B.Byte ((Integer (Host_A (I)) + 3 * Integer (Host_B (I)) + Bias) mod 256) then
            raise Program_Error with "mismatch at index" & I'Image;
         end if;
      end loop;
      Put_Line ("  All 256 results from the imported program match the CPU calculation");

      K.Close (Kernel, Result);
      Check ("close kernel", Result);
      B.Close (Output, Result);
      Check ("close output", Result);
      B.Close (B_Input, Result);
      Check ("close B", Result);
      B.Close (A, Result);
      Check ("close A", Result);
      P.Close (Program, Result);
      Check ("close program", Result);
      Q.Close (Queue, Result);
      Check ("close queue", Result);
      C.Close (Context, Result);
      Check ("close context", Result);
      Put_Line ("Program binary round trip verified; every owner explicitly closed");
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
end OpenCL_Program_Binaries;
