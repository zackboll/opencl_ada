--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Images;
with OpenCL.Results;

procedure OpenCL_Image_Objects is
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package I renames OpenCL.Images;
   package Q renames OpenCL.Command_Queues;
   package R renames OpenCL.Results;
   use Ada.Text_IO;
   use type I.Byte_Array, I.Image_Format, I.Transfer_State, D.Native_Size, R.Outcome_Kind;

   --  An 8x6 RGBA image of four unsigned 8-bit channels (4 bytes per pixel).
   Width : constant := 8;
   Height : constant := 6;
   Bytes_Per_Pixel : constant := 4;

   procedure Check (Step : String; Result : R.Outcome) is
   begin
      if Result.Kind /= R.Success then
         raise Program_Error with Step & ": " & Result.Kind'Image &
           (if Result.Status.Present then " (OpenCL" & Result.Status.Code'Image & ")" else "");
      end if;
   end Check;

   procedure Check_Transfer (Step : String; Result : I.Transfer_Result) is
   begin
      if Result.State /= I.Completed then
         raise Program_Error with Step & ": " & Result.State'Image & " at " & Result.Rejected_At'Image &
           (if Result.Transfer_Status.Present then " (OpenCL" & Result.Transfer_Status.Code'Image & ")" else "");
      end if;
   end Check_Transfer;

   --  Independent host calculation of every pixel byte.
   function Initial_Byte (Index : Positive) return I.Byte is (I.Byte ((Index * 7 + 3) mod 256));
   function Patch_Byte (Index : Positive) return I.Byte is (I.Byte (255 - Index));

   procedure Run (Platform : D.Platform; Device : D.Device; Format : I.Image_Format) is
      Context : C.Context;
      Queue : Q.Command_Queue;
      Image : I.Image;
      Result : R.Outcome;
      Transfer : I.Transfer_Result;
      Initial : aliased constant I.Byte_Array :=
        [for K in 1 .. Width * Height * Bytes_Per_Pixel => Initial_Byte (K)];
      --  A 3x2 rectangle at pixel (4, 2).
      Patch : aliased constant I.Byte_Array := [for K in 1 .. 3 * 2 * Bytes_Per_Pixel => Patch_Byte (K)];
      Readback : aliased I.Byte_Array := [1 .. Width * Height * Bytes_Per_Pixel => 0];
      Expected : I.Byte_Array := Initial;
   begin
      C.Create (Context, Platform, [Device], Result);
      Check ("context", Result);
      Q.Create (Queue, Context, Device, (others => <>), Q.Legacy, Result);
      Check ("queue", Result);

      I.Create_2D (Image, Context, Format, Width, Height, I.Read_Write, Result);
      Check ("image", Result);
      Put_Line ("  Created" & I.Width (Image).Value'Image & " x" & I.Height (Image).Value'Image &
                " image," & I.Element_Size (Image).Value'Image & " bytes per pixel");

      I.Write (Queue, Image, 0, 0, Width, Height, Initial, Transfer);
      Check_Transfer ("write", Transfer);
      I.Write (Queue, Image, 4, 2, 3, 2, Patch, Transfer);
      Check_Transfer ("partial write", Transfer);
      Put_Line ("  Wrote the full image, then a 3x2 region at pixel (4, 2)");

      I.Read (Queue, Image, 0, 0, Width, Height, Readback, Transfer);
      Check_Transfer ("read", Transfer);
      for Row in 0 .. 1 loop
         declare
            First : constant Positive := ((2 + Row) * Width + 4) * Bytes_Per_Pixel + 1;
            Span : constant Positive := 3 * Bytes_Per_Pixel;
         begin
            Expected (First .. First + Span - 1) := Patch (Row * Span + 1 .. Row * Span + Span);
         end;
      end loop;
      if Readback /= Expected then
         raise Program_Error with "image bytes differ from the host calculation";
      end if;
      Put_Line ("  All" & Readback'Length'Image & " image bytes match the independent host calculation");

      I.Close (Image, Result);
      Check ("image close", Result);
      Q.Close (Queue, Result);
      Check ("queue close", Result);
      C.Close (Context, Result);
      Check ("context close", Result);
      Put_Line ("Image transfer verified; every owner explicitly closed");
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
               begin
                  Check ("device name", R.Outcome'(Name.Kind, Name.Status));
                  Check ("image capability", R.Outcome'(Support.Kind, Support.Status));
                  Put_Line ("  Device: " & Name.Value);
                  if not Support.Value then
                     --  A capability limitation, reported and not treated as a result.
                     Put_Line ("  Images not supported by this device (CL_DEVICE_IMAGE_SUPPORT is false)");
                  else
                     declare
                        Max : constant I.Extents.Result := I.Max_2D_Size (Device);
                        Probe : C.Context;
                        Result : R.Outcome;
                     begin
                        Check ("2D limits", R.Outcome'(Max.Kind, Max.Status));
                        Put_Line ("  Images supported; maximum 2D size" & Max.Value.Width'Image & " x" &
                                  Max.Value.Height'Image);
                        C.Create (Probe, Platform, [Device], Result);
                        Check ("probe context", Result);
                        declare
                           Formats : constant I.Format_Lists.Result :=
                             I.Supported_Formats (Probe, I.Image_2D, I.Read_Write);
                        begin
                           Check ("formats", R.Outcome'(Formats.Kind, Formats.Status));
                           Put_Line ("  Supported 2D read/write formats:" & Formats.Length'Image);
                           C.Close (Probe, Result);
                           Check ("probe close", Result);
                           if (for some F of Formats.Value => F = Wanted)
                             and then Max.Value.Width >= Width and then Max.Value.Height >= Height
                           then
                              Put_Line ("  Selected format: RGBA, UNSIGNED_INT8");
                              Run (Platform, Device, Wanted);
                              return;
                           end if;
                           Put_Line ("  RGBA, UNSIGNED_INT8 is not available for this device");
                        end;
                     end;
                  end if;
               end;
            end loop;
         end if;
      end;
   end loop;
   Put_Line ("No device with image support and the RGBA, UNSIGNED_INT8 format; no image computation was run");
end OpenCL_Image_Objects;
