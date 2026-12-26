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
with OpenCL.Images;
with OpenCL.Kernels.Argument_Info;
with OpenCL.Programs;
with OpenCL.Raw;
with OpenCL.Results;

procedure OpenCL_Kernel_Argument_Info is
   package B renames OpenCL.Buffers;
   package Q renames OpenCL.Command_Queues;
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package E renames OpenCL.Execution;
   package K renames OpenCL.Kernels;
   package P renames OpenCL.Programs;
   package A renames K.Argument_Info;
   package R renames OpenCL.Results;
   use Ada.Text_IO;
   use type B.Byte, A.Address_Space, A.Access_Mode, OpenCL.Raw.Kernel_Arg_Type_Qualifier,
            E.Execution_State, R.Outcome_Kind, D.Count;

   N : constant := 256;
   Bias : constant := 11;
   Source : constant String :=
     "__kernel void mix_add(__global const uchar *restrict a, __constant const uchar *b," & ASCII.LF &
     "    __global volatile uchar *out, int bias, __local uchar *scratch) {" & ASCII.LF &
     "    size_t i = get_global_id(0), j = get_local_id(0);" & ASCII.LF &
     "    scratch[j] = a[i]; barrier(CLK_LOCAL_MEM_FENCE);" & ASCII.LF &
     "    out[i] = (uchar)(scratch[j] + 3 * b[i] + bias);" & ASCII.LF & "}" & ASCII.LF;
   Image_Source : constant String :=
     "__kernel void images(read_only image2d_t src, write_only image2d_t dst) {}";

   procedure Check (Label : String; Result : R.Outcome) is
   begin
      if Result.Kind /= R.Success then
         raise Program_Error with Label & ": " & Result.Kind'Image &
           (if Result.Status.Present then " (OpenCL" & Result.Status.Code'Image & ")" else "");
      end if;
   end Check;

   type Property_Counts is record
      Attempted, Verified, Unavailable, Capability_Skipped : Natural := 0;
   end record;

   procedure Inspect
     (Kernel : K.Kernel; Index : K.Argument_Index; Name, Spelling : String;
      Space : A.Address_Space; Bits : OpenCL.Raw.Kernel_Arg_Type_Qualifier;
      Counts : in out Property_Counts; Mode : A.Access_Mode := A.No_Access_Qualifier)
   is
      Arg : constant R.Strings.Result := A.Argument_Name (Kernel, Index);
      Typ : constant R.Strings.Result := A.Argument_Type_Name (Kernel, Index);
      Addr : constant A.Addresses.Result := A.Address_Qualifier (Kernel, Index);
      Acc : constant A.Modes.Result := A.Access_Qualifier (Kernel, Index);
      Flags : constant A.Qualifiers.Result := A.Type_Qualifiers (Kernel, Index);

      procedure Verify (Field : String; Result : R.Outcome; Matches : Boolean) is
      begin
         Counts.Attempted := Counts.Attempted + 1;
         if A.Is_Unavailable (Result.Kind, Result.Status) then
            Counts.Unavailable := Counts.Unavailable + 1;
            Put_Line ("    " & Name & ": " & Field & " unavailable (-19)");
         else
            Check (Field, Result);
            if not Matches then
               raise Program_Error with Name & ": unexpected " & Field;
            end if;
            Counts.Verified := Counts.Verified + 1;
         end if;
      end Verify;
   begin
      Put_Line ("  Argument" & Index'Image & ": " & (if Arg.Kind = R.Success then Arg.Value else "?") &
                " " & (if Typ.Kind = R.Success then Typ.Value else "?") &
                " " & (if Addr.Kind = R.Success then Addr.Value.Space'Image else "?") &
                " " & (if Acc.Kind = R.Success then Acc.Value.Mode'Image else "?") &
                " flags" & (if Flags.Kind = R.Success then Flags.Value.Native'Image else " ?"));
      Verify ("name", (Arg.Kind, Arg.Status), Arg.Kind = R.Success and then Arg.Value = Name);
      Verify ("type", (Typ.Kind, Typ.Status), Typ.Kind = R.Success and then Typ.Value = Spelling);
      Verify ("address", (Addr.Kind, Addr.Status), Addr.Kind = R.Success and then Addr.Value.Space = Space);
      Verify ("access", (Acc.Kind, Acc.Status), Acc.Kind = R.Success and then Acc.Value.Mode = Mode);
      Verify ("qualifiers", (Flags.Kind, Flags.Status), Flags.Kind = R.Success and then Flags.Value.Native = Bits);
   end Inspect;

   procedure Compute (Platform : D.Platform; Device : D.Device; Options : String) is
      Context : C.Context;
      Queue : Q.Command_Queue;
      Program : P.Program;
      Kernel : K.Kernel;
      Input, B_Input, Output : B.Buffer;
      Host_A : aliased constant B.Byte_Array := [for I in 0 .. N - 1 => B.Byte (I mod 256)];
      Host_B : aliased constant B.Byte_Array := [for I in 0 .. N - 1 => B.Byte ((7 * I + 5) mod 256)];
      Host_Out : aliased B.Byte_Array := [0 .. N - 1 => 0];
      Images : constant OpenCL.Images.Flags.Result := OpenCL.Images.Supports_Images (Device);
      Counts : Property_Counts;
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
      Put_Line (if Options = "" then "Without -cl-kernel-arg-info" else "With " & Options);
      Check ("image support", (Images.Kind, Images.Status));
      Put_Line ("  Image support: " & Images.Value'Image);
      P.Create_From_Source (Program, Context, Source & (if Images.Value then Image_Source else ""), Result);
      Check ("create program", Result);
      Check ("build", P.Build (Program, [Device], Options));
      K.Create (Kernel, Program, "mix_add", Result);
      Check ("create kernel", Result);
      if K.Number_Of_Arguments (Kernel).Value /= 5 then
         raise Program_Error with "argument count";
      end if;
      Inspect (Kernel, 0, "a", "uchar*", A.Global, 3, Counts);
      Inspect (Kernel, 1, "b", "uchar*", A.Constant_Space, 1, Counts);
      Inspect (Kernel, 2, "out", "uchar*", A.Global, 4, Counts);
      Inspect (Kernel, 3, "bias", "int", A.Private_Space, 0, Counts);
      Inspect (Kernel, 4, "scratch", "uchar*", A.Local, 0, Counts);
      if Counts.Attempted /= 25 then
         raise Program_Error with "incomplete mandatory argument observations";
      end if;
      if Images.Value then
         declare
            Image_Kernel : K.Kernel;
         begin
            K.Create (Image_Kernel, Program, "images", Result);
            Check ("create image kernel", Result);
            Inspect (Image_Kernel, 0, "src", "image2d_t", A.Global, 0, Counts, A.Read_Only);
            Inspect (Image_Kernel, 1, "dst", "image2d_t", A.Global, 0, Counts, A.Write_Only);
            K.Close (Image_Kernel, Result);
            Check ("close image kernel", Result);
         end;
      else
         Counts.Capability_Skipped := 10;
         Put_Line ("  Image support unavailable; skipped image arguments");
      end if;
      if Counts.Attempted /= (if Images.Value then 35 else 25)
        or else Counts.Attempted + Counts.Capability_Skipped /= 35
        or else Counts.Verified + Counts.Unavailable /= Counts.Attempted
      then
         raise Program_Error with "inconsistent metadata property counts";
      end if;
      Put_Line ("  Properties: attempted" & Counts.Attempted'Image &
                ", verified" & Counts.Verified'Image & ", unavailable" & Counts.Unavailable'Image &
                ", capability-skipped" & Counts.Capability_Skipped'Image);
      if Counts.Unavailable /= 0 then
         Put_Line ("  Introspection not fully qualified; unavailable properties:" & Counts.Unavailable'Image);
      elsif Counts.Capability_Skipped /= 0 then
         Put_Line ("  Introspection verified for non-image arguments only");
      else
         Put_Line ("  Introspection verified");
      end if;

      B.Create (Input, Context, N, B.Read_Only, Result);
      Check ("create input A", Result);
      B.Create (B_Input, Context, N, B.Read_Only, Result);
      Check ("create input B", Result);
      B.Create (Output, Context, N, B.Write_Only, Result);
      Check ("create output", Result);
      B.Write (Queue, Input, 0, Host_A, Result);
      Check ("write A", Result);
      B.Write (Queue, B_Input, 0, Host_B, Result);
      Check ("write B", Result);
      B.Write (Queue, Output, 0, Host_Out, Result);
      Check ("initialize output", Result);
      K.Set_Argument (Kernel, 0, Input, Assigned);
      Check ("bind A", Assigned.Assignment);
      K.Set_Argument (Kernel, 1, B_Input, Assigned);
      Check ("bind B", Assigned.Assignment);
      K.Set_Argument (Kernel, 2, Output, Assigned);
      Check ("bind output", Assigned.Assignment);
      K.Set_Argument (Kernel, 3, OpenCL.Raw.Int'(Bias), Assigned);
      Check ("bind bias", Assigned.Assignment);
      K.Set_Local_Argument (Kernel, 4, 8, Assigned);
      Check ("bind local", Assigned.Assignment);
      declare
         Launch : constant E.Execution_Result := E.Run (Queue, Kernel, [N], Local_Size => [8]);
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
      Put_Line ("  All 256 results match the CPU calculation");

      K.Close (Kernel, Result);
      Check ("close kernel", Result);
      B.Close (Output, Result);
      Check ("close output", Result);
      B.Close (B_Input, Result);
      Check ("close B", Result);
      B.Close (Input, Result);
      Check ("close A", Result);
      P.Close (Program, Result);
      Check ("close program", Result);
      Q.Close (Queue, Result);
      Check ("close queue", Result);
      C.Close (Context, Result);
      Check ("close context", Result);
      Put_Line ("Execution verified; every owner explicitly closed");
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
            Compute (Platform, Devices.Value (1), "");
            Compute (Platform, Devices.Value (1), "-cl-kernel-arg-info");
            return;
         end if;
      end;
   end loop;
   raise Program_Error with "no matching OpenCL device";
exception
   when Error : others =>
      Put_Line (Standard_Error, Ada.Exceptions.Exception_Message (Error));
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
end OpenCL_Kernel_Argument_Info;
