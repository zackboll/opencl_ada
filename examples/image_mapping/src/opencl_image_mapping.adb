--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Images.Mapping;
with OpenCL.Results;

procedure OpenCL_Image_Mapping is
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package I renames OpenCL.Images;
   package M renames I.Mapping;
   use type M.Map_State, M.Unmap_State;
   package Q renames OpenCL.Command_Queues;
   package R renames OpenCL.Results;
   use Ada.Text_IO;
   use type I.Byte_Array, I.Image_Format, I.Transfer_State, D.Native_Size, R.Outcome_Kind;

   Width : constant := 11;
   Height : constant := 7;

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

   procedure Run (Platform : D.Platform; Device : D.Device; Kind : I.Managed_Format) is
      Context : C.Context;
      Queue : Q.Command_Queue;
      Image : I.Image;
      Result : R.Outcome;
      Transfer : I.Transfer_Result;
      Region : M.Mapped_Region;
      Mapped : M.Map_Result;
      --  Independent byte layout, not derived from the binding's size queries.
      P : constant Positive := (case Kind is when I.R_Unsigned_Int8 => 1, when I.RGBA_Float32 => 16,
                               when others => 4);
      function Pixel (X, Y, B : Natural; Changed : Boolean) return I.Byte is
        (I.Byte ((X * 7 + Y * 31 + B * 13 + I.Managed_Format'Pos (Kind) * 5 +
          (if Changed and X in 4 .. 6 and Y in 3 .. 4 then 83 else 0)) mod 127));
      function Rectangle (X, Y, W, H : Natural; Changed : Boolean) return I.Byte_Array is
        [for J in 0 .. W * H * P - 1 => Pixel (X + J / P mod W, Y + J / P / W, J mod P, Changed)];
      Initial : aliased constant I.Byte_Array := Rectangle (0, 0, Width, Height, False);
      Expected : constant I.Byte_Array := Rectangle (0, 0, Width, Height, True);
      Readback : aliased I.Byte_Array := [Initial'Range => 0];
      Section : I.Byte_Array (-5 .. 6 * 4 * P - 6);
      Patch : constant I.Byte_Array := Rectangle (4, 3, 3, 2, True);
      Pitch : D.Native_Size;

      procedure Finish is
         U : M.Unmap_Result;
         S : M.Synchronization_Result;
         K : M.Cleanup_Result;
      begin
         M.Unmap (Region, U);
         if U.State /= M.Accepted then
            raise Program_Error with "unmap: " & U.State'Image;
         end if;
         M.Synchronize (Region, S);
         Check ("completion", S.Result);
         M.Close (Region, K);
         Check ("close", K.Result);
      end Finish;

      procedure Verify is
      begin
         I.Read (Queue, Image, 0, 0, Width, Height, Readback, Transfer);
         Check_Transfer ("full read", Transfer);
         if Readback /= Expected then
            raise Program_Error with "full image mismatch";
         end if;
      end Verify;
   begin
      C.Create (Context, Platform, [Device], Result);
      Check ("context", Result);
      Q.Create (Queue, Context, Device, (others => <>), Q.Legacy, Result);
      Check ("queue", Result);
      I.Create_2D (Image, Context, I.To_Format (Kind), Width, Height, I.Read_Write, Result);
      Check ("image", Result);
      I.Write (Queue, Image, 0, 0, Width, Height, Initial, Transfer);
      Check_Transfer ("initialize", Transfer);

      M.Map (Region, Queue, Image, 2, 1, 6, 4, M.Read_Write, Mapped);
      if Mapped.State /= M.Mapped then
         raise Program_Error with "map: " & Mapped.State'Image;
      end if;
      Pitch := M.Row_Pitch (Region);
      M.Read (Region, 0, 0, 6, 4, Section, Result);
      Check ("mapped read", Result);
      if Section /= Rectangle (2, 1, 6, 4, False) then
         raise Program_Error with "partial read mismatch";
      end if;
      M.Write (Region, 2, 2, 3, 2, Patch, Result);
      Check ("mapped write", Result);
      Finish;
      Verify;

      --  Repeat from the original bytes, this time relying on scope cleanup.
      I.Write (Queue, Image, 0, 0, Width, Height, Initial, Transfer);
      Check_Transfer ("reset", Transfer);
      declare
         Temporary : M.Mapped_Region;
      begin
         M.Map (Temporary, Queue, Image, 2, 1, 6, 4, M.Write_Only, Mapped);
         M.Write (Temporary, 2, 2, 3, 2, Patch, Result);
         Check ("scope write", Result);
      end;
      Verify;

      M.Map (Region, Queue, Image, 2, 1, 6, 4, M.Read_Only, Mapped);
      I.Close (Image, Result);
      Check ("image close", Result);
      Q.Close (Queue, Result);
      Check ("queue close", Result);
      M.Read (Region, 0, 0, 6, 4, Section, Result);
      Check ("retained read", Result);
      if Section /= Rectangle (2, 1, 6, 4, True) then
         raise Program_Error with "retained read mismatch";
      end if;
      Finish;
      C.Close (Context, Result);
      Check ("context close", Result);
      Put_Line ("PASS: image mapping " & Kind'Image & " pitch" & Pitch'Image & " row" & Integer'Image (6 * P));
   end Run;

   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
   Ran : Boolean := False;
begin
   Check ("platforms", R.Outcome'(Platforms.Kind, Platforms.Status));
   for Platform of Platforms.Value loop
      declare
         Devices : constant D.Devices.Lists.Result := D.Devices.Enumerate (Platform, D.Devices.CPU);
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
                           if Max.Value.Width >= Width and Max.Value.Height >= Height then
                              for Kind in I.Managed_Format loop
                                 if (for some F of Formats.Value => F = I.To_Format (Kind)) then
                                    Run (Platform, Device, Kind);
                                    Ran := True;
                                 else
                                    Put_Line ("NOT_SUPPORTED: " & Kind'Image);
                                 end if;
                              end loop;
                              if Ran then
                                 return;
                              end if;
                           end if;
                        end;
                     end;
                  end if;
               end;
            end loop;
         elsif Devices.Kind /= R.No_Matching_Devices then
            Check ("CPU discovery", (Devices.Kind, Devices.Status));
         end if;
      end;
   end loop;
   Put_Line ("NOT_SUPPORTED: no suitable CPU image profile executed");
end OpenCL_Image_Mapping;
