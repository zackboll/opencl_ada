--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with OpenCL.Buffers;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Execution;
with OpenCL.Images;
with OpenCL.Kernels;
with OpenCL.Programs;
with OpenCL.Results;
with OpenCL.Samplers;

procedure OpenCL_Image_Kernels is
   package B renames OpenCL.Buffers;
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package I renames OpenCL.Images;
   package K renames OpenCL.Kernels;
   package P renames OpenCL.Programs;
   package Q renames OpenCL.Command_Queues;
   package R renames OpenCL.Results;
   package S renames OpenCL.Samplers;
   package X renames OpenCL.Execution;
   use Ada.Text_IO;
   use type B.Byte_Array, I.Image_Format, I.Transfer_State, R.Outcome_Kind, X.Execution_State;

   --  A 4x4 RGBA image of unsigned 8-bit channels, read over an 8x8 range so
   --  that half of the coordinates fall outside it.
   Side : constant := 4;
   Pixel : constant := 4;
   Span : constant := 8;
   Image_Bytes : constant := Side * Side * Pixel;
   Output_Bytes : constant := Span * Span * Pixel;

   Source : constant String :=
     "__kernel void shifted(read_only image2d_t image, sampler_t sampler, __global uchar *out) {" &
     "  int2 at = (int2)(get_global_id(0), get_global_id(1));" &
     "  uint4 value = read_imageui(image, sampler, at - (int2)(2, 2));" &
     "  vstore4(convert_uchar4(value), at.y * get_global_size(0) + at.x, out);" &
     "}";

   procedure Check (Step : String; Result : R.Outcome) is
   begin
      if Result.Kind /= R.Success then
         raise Program_Error with Step & ": " & Result.Kind'Image &
           (if Result.Status.Present then " (OpenCL" & Result.Status.Code'Image & ")" else "");
      end if;
   end Check;

   --  An assignment and its independent cleanup both have to succeed.
   procedure Check_Argument (Step : String; Result : K.Assignment_Result) is
   begin
      Check (Step, Result.Assignment);
      Check (Step & " cleanup", Result.Cleanup);
   end Check_Argument;

   --  Independent host model of CL_ADDRESS_CLAMP_TO_EDGE and nearest reads.
   function Expected (Pixels : B.Byte_Array) return B.Byte_Array is
      Result : B.Byte_Array (0 .. Output_Bytes - 1);
   begin
      for Y in 0 .. Span - 1 loop
         for X in 0 .. Span - 1 loop
            declare
               Column : constant Natural := Integer'Max (0, Integer'Min (X - 2, Side - 1));
               Row : constant Natural := Integer'Max (0, Integer'Min (Y - 2, Side - 1));
               From : constant Natural := Pixels'First + (Row * Side + Column) * Pixel;
               To : constant Natural := (Y * Span + X) * Pixel;
            begin
               Result (To .. To + Pixel - 1) := Pixels (From .. From + Pixel - 1);
            end;
         end loop;
      end loop;
      return Result;
   end Expected;

   procedure Run (Platform : D.Platform; Device : D.Device) is
      Context : C.Context;
      Queue : Q.Command_Queue;
      Output : B.Buffer;
      Program : P.Program;
      Kernel : K.Kernel;
      Result : R.Outcome;
      Pixels : aliased constant B.Byte_Array := [for N in 1 .. Image_Bytes => B.Byte ((N * 11 + 5) mod 256)];
      Actual : aliased B.Byte_Array := [0 .. Output_Bytes - 1 => 0];
   begin
      C.Create (Context, Platform, [Device], Result);
      Check ("context", Result);
      Q.Create (Queue, Context, Device, (others => <>), Q.Legacy, Result);
      Check ("queue", Result);
      B.Create (Output, Context, Output_Bytes, B.Write_Only, Result);
      Check ("output buffer", Result);
      P.Create_From_Source (Program, Context, Source, Result);
      Check ("program", Result);
      Check ("build", P.Build (Program, [Device]));
      K.Create (Kernel, Program, "shifted", Result);
      Check ("kernel", Result);

      declare
         Image : I.Image;
         Sampler : S.Sampler;
         Transfer : I.Transfer_Result;
         Argument : K.Assignment_Result;
      begin
         I.Create_2D (Image, Context, I.To_Format (I.RGBA_Unsigned_Int8), Side, Side, I.Read_Only, Result);
         Check ("image", Result);
         I.Write (Queue, Image, 0, 0, Side, Side, Pixels, Transfer);
         if Transfer.State /= I.Completed then
            raise Program_Error with "image write: " & Transfer.State'Image;
         end if;
         --  Unnormalized coordinates with edge clamping and nearest filtering:
         --  the only filtering that integer image reads support.
         S.Create (Sampler, Context, Normalized => False, Mode => S.Clamp_To_Edge, Filter => S.Nearest,
                   Result => Result);
         Check ("sampler", Result);

         K.Set_Argument (Kernel, 0, Image, Argument);
         Check_Argument ("image argument", Argument);
         K.Set_Argument (Kernel, 1, Sampler, Argument);
         Check_Argument ("sampler argument", Argument);
         K.Set_Argument (Kernel, 2, Output, Argument);
         Check_Argument ("buffer argument", Argument);

         --  The kernel holds its own reference to each assigned object, so the
         --  original owners can be released before the launch.
         I.Close (Image, Result);
         Check ("image close", Result);
         S.Close (Sampler, Result);
         Check ("sampler close", Result);
      end;
      Put_Line ("  Bound the image and sampler, then closed their owners");

      declare
         Report : constant X.Execution_Result := X.Run (Queue, Kernel, [Span, Span]);
      begin
         if Report.State /= X.Completed then
            raise Program_Error with "execution: " & Report.State'Image & " at " & Report.Rejected_At'Image;
         end if;
      end;
      B.Read (Queue, Output, 0, Actual, Result);
      Check ("output read", Result);
      if Actual /= Expected (Pixels) then
         raise Program_Error with "kernel output differs from the host calculation";
      end if;
      Put_Line ("  All" & Actual'Length'Image & " output bytes match the host calculation");

      --  Closing the kernel releases the image and sampler it still held.
      K.Close (Kernel, Result);
      Check ("kernel close", Result);
      P.Close (Program, Result);
      Check ("program close", Result);
      B.Close (Output, Result);
      Check ("output close", Result);
      Q.Close (Queue, Result);
      Check ("queue close", Result);
      C.Close (Context, Result);
      Check ("context close", Result);
      Put_Line ("Image kernel verified; every owner released");
   end Run;

   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
   Wanted : constant I.Image_Format := I.To_Format (I.RGBA_Unsigned_Int8);
begin
   Check ("platforms", R.Outcome'(Platforms.Kind, Platforms.Status));
   for Platform of Platforms.Value loop
      declare
         Devices : constant D.Devices.Lists.Result := D.Devices.Enumerate (Platform);
      begin
         if Devices.Kind = R.Success then
            for Device of Devices.Value loop
               declare
                  Name : constant R.Strings.Result := D.Devices.Name (Device);
                  Support : constant I.Flags.Result := I.Supports_Images (Device);
                  Probe : C.Context;
                  Result : R.Outcome;
               begin
                  Check ("device name", R.Outcome'(Name.Kind, Name.Status));
                  Check ("image capability", R.Outcome'(Support.Kind, Support.Status));
                  Put_Line ("  Device: " & Name.Value);
                  --  Image support and each format are optional capabilities.
                  if Support.Value then
                     C.Create (Probe, Platform, [Device], Result);
                     Check ("probe context", Result);
                     declare
                        Formats : constant I.Format_Lists.Result :=
                          I.Supported_Formats (Probe, I.Image_2D, I.Read_Only);
                     begin
                        Check ("formats", R.Outcome'(Formats.Kind, Formats.Status));
                        C.Close (Probe, Result);
                        Check ("probe close", Result);
                        if (for some F of Formats.Value => F = Wanted) then
                           Put_Line ("  Selected format: RGBA, UNSIGNED_INT8");
                           Run (Platform, Device);
                           return;
                        end if;
                     end;
                  end if;
               end;
            end loop;
         end if;
      end;
   end loop;
   Put_Line ("No device with image support and the RGBA, UNSIGNED_INT8 format; no image kernel was run");
end OpenCL_Image_Kernels;
