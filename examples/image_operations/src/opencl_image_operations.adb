--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with OpenCL.Buffers;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Images.Operations;
with OpenCL.Results;

procedure OpenCL_Image_Operations is
   package B renames OpenCL.Buffers;
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package I renames OpenCL.Images;
   package O renames OpenCL.Images.Operations;
   package Q renames OpenCL.Command_Queues;
   package R renames OpenCL.Results;
   use Ada.Text_IO;
   use type B.Byte_Array, I.Image_Format, I.Transfer_State, O.Command_State, R.Outcome_Kind;

   --  Two 8x6 RGBA images of unsigned 8-bit channels (4 bytes per pixel).
   Width : constant := 8;
   Height : constant := 6;
   Pixel : constant := 4;
   Image_Bytes : constant := Width * Height * Pixel;
   --  A 3x2 patch that starts at byte 4 of the input buffer.
   Patch_Offset : constant := 4;
   Patch_Bytes : constant := 3 * 2 * Pixel;
   --  The output buffer keeps 8 sentinel bytes on each side of one image.
   Output_Offset : constant := 8;
   Output_Bytes : constant := Image_Bytes + 2 * Output_Offset;

   subtype Image_Data is B.Byte_Array (0 .. Image_Bytes - 1);

   procedure Check (Step : String; Result : R.Outcome) is
   begin
      if Result.Kind /= R.Success then
         raise Program_Error with Step & ": " & Result.Kind'Image &
           (if Result.Status.Present then " (OpenCL" & Result.Status.Code'Image & ")" else "");
      end if;
   end Check;

   --  Only Completed means the command finished. After Completion_Unknown the
   --  queue must be synchronized before the objects are used again.
   procedure Check_Command (Step : String; Result : O.Command_Result) is
   begin
      if Result.State /= O.Completed then
         raise Program_Error with Step & ": " & Result.State'Image & " at " & Result.Rejected_At'Image &
           (if Result.Enqueue_Status.Present then " (enqueue" & Result.Enqueue_Status.Code'Image & ")" else "") &
           (if Result.Finish_Status.Present then " (finish" & Result.Finish_Status.Code'Image & ")" else "");
      end if;
   end Check_Command;

   --  Independent host model: set every pixel of a rectangle to one color.
   procedure Paint (Data : in out Image_Data; X, Y, W, H : Natural; Color : B.Byte_Array) is
   begin
      for Row in Y .. Y + H - 1 loop
         for Column in X .. X + W - 1 loop
            declare
               First : constant Natural := (Row * Width + Column) * Pixel;
            begin
               Data (First .. First + Pixel - 1) := Color;
            end;
         end loop;
      end loop;
   end Paint;

   procedure Verify_Image (Queue : Q.Command_Queue; Image : I.Image; Expected : Image_Data) is
      Actual : aliased B.Byte_Array := [1 .. Image_Bytes => 16#EE#];
      Transfer : I.Transfer_Result;
   begin
      I.Read (Queue, Image, 0, 0, Width, Height, Actual, Transfer);
      if Transfer.State /= I.Completed or else Actual /= Expected then
         raise Program_Error with "image bytes differ from the host calculation";
      end if;
   end Verify_Image;

   procedure Run (Platform : D.Platform; Device : D.Device; Format : I.Image_Format) is
      Context : C.Context;
      Queue : Q.Command_Queue;
      Source, Target : I.Image;
      Input, Output : B.Buffer;
      Result : R.Outcome;
      Command : O.Command_Result;
      Patch : aliased constant B.Byte_Array :=
        [for K in 1 .. Patch_Offset + Patch_Bytes => B.Byte ((K * 7 + 3) mod 256)];
      Sentinels : aliased constant B.Byte_Array := [1 .. Output_Bytes => 16#A5#];
      Actual : aliased B.Byte_Array := [0 .. Output_Bytes - 1 => 0];
      Expected_Source, Expected_Target : Image_Data := [others => 0];
      Expected_Output : B.Byte_Array (0 .. Output_Bytes - 1) := [others => 16#A5#];
   begin
      C.Create (Context, Platform, [Device], Result);
      Check ("context", Result);
      Q.Create (Queue, Context, Device, (others => <>), Q.Legacy, Result);
      Check ("queue", Result);
      I.Create_2D (Source, Context, Format, Width, Height, I.Read_Write, Result);
      Check ("source image", Result);
      I.Create_2D (Target, Context, Format, Width, Height, I.Read_Write, Result);
      Check ("target image", Result);
      B.Create (Input, Context, Patch'Length, B.Read_Only, Result);
      Check ("input buffer", Result);
      B.Create (Output, Context, Output_Bytes, B.Read_Write, Result);
      Check ("output buffer", Result);
      B.Write (Queue, Input, 0, Patch, Result);
      Check ("input write", Result);
      B.Write (Queue, Output, 0, Sentinels, Result);
      Check ("output sentinels", Result);

      --  Typed native fills: four cl_uint components for an unsigned format.
      O.Fill (Queue, Source, O.Unsigned_Color'[10, 20, 30, 40], 0, 0, Width, Height, Command);
      Check_Command ("fill source", Command);
      O.Fill (Queue, Target, O.Unsigned_Color'[0, 0, 0, 0], 0, 0, Width, Height, Command);
      Check_Command ("fill target", Command);
      Put_Line ("  Filled both images with typed colors");

      --  Packed buffer bytes into a 3x2 rectangle at pixel (1, 1).
      O.Copy_From_Buffer (Queue, Input, Source, Patch_Offset, 1, 1, 3, 2, Command);
      Check_Command ("buffer to image", Command);
      Put_Line ("  Copied a 3x2 patch from the input buffer into the source image");

      --  A 5x4 rectangle moves to pixel (2, 1); then a partial fill.
      O.Copy (Queue, Source, Target, 0, 0, 2, 1, 5, 4, Command);
      Check_Command ("image copy", Command);
      O.Fill (Queue, Target, O.Unsigned_Color'[200, 150, 100, 50], 6, 4, 2, 2, Command);
      Check_Command ("partial fill", Command);
      Put_Line ("  Copied a 5x4 rectangle between the images and filled a 2x2 corner");

      O.Copy_To_Buffer (Queue, Target, Output, 0, 0, Width, Height, Output_Offset, Command);
      Check_Command ("image to buffer", Command);
      Put_Line ("  Copied the whole target image into the output buffer");

      Paint (Expected_Source, 0, 0, Width, Height, [10, 20, 30, 40]);
      for Row in 0 .. 1 loop
         declare
            First : constant Natural := ((1 + Row) * Width + 1) * Pixel;
            From : constant Positive := Patch_Offset + Row * 3 * Pixel + 1;
         begin
            Expected_Source (First .. First + 3 * Pixel - 1) := Patch (From .. From + 3 * Pixel - 1);
         end;
      end loop;
      for Row in 0 .. 3 loop
         declare
            First : constant Natural := ((1 + Row) * Width + 2) * Pixel;
            From : constant Natural := Row * Width * Pixel;
         begin
            Expected_Target (First .. First + 5 * Pixel - 1) := Expected_Source (From .. From + 5 * Pixel - 1);
         end;
      end loop;
      Paint (Expected_Target, 6, 4, 2, 2, [200, 150, 100, 50]);
      Expected_Output (Output_Offset .. Output_Offset + Image_Bytes - 1) := Expected_Target;

      B.Read (Queue, Output, 0, Actual, Result);
      Check ("output read", Result);
      if Actual /= Expected_Output then
         raise Program_Error with "output buffer differs from the host calculation";
      end if;
      Verify_Image (Queue, Source, Expected_Source);
      Verify_Image (Queue, Target, Expected_Target);
      Put_Line ("  All" & Actual'Length'Image & " output buffer bytes and both images match the host calculation");

      B.Close (Output, Result);
      Check ("output close", Result);
      B.Close (Input, Result);
      Check ("input close", Result);
      I.Close (Target, Result);
      Check ("target close", Result);
      I.Close (Source, Result);
      Check ("source close", Result);
      Q.Close (Queue, Result);
      Check ("queue close", Result);
      C.Close (Context, Result);
      Check ("context close", Result);
      Put_Line ("Image operations verified; every owner explicitly closed");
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
                          I.Supported_Formats (Probe, I.Image_2D, I.Read_Write);
                     begin
                        Check ("formats", R.Outcome'(Formats.Kind, Formats.Status));
                        C.Close (Probe, Result);
                        Check ("probe close", Result);
                        if (for some F of Formats.Value => F = Wanted) then
                           Put_Line ("  Selected format: RGBA, UNSIGNED_INT8");
                           Run (Platform, Device, Wanted);
                           return;
                        end if;
                     end;
                  end if;
               end;
            end loop;
         end if;
      end;
   end loop;
   Put_Line ("No device with image support and the RGBA, UNSIGNED_INT8 format; no image computation was run");
end OpenCL_Image_Operations;
