--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Environment_Variables;
with Ada.Text_IO;
with OpenCL.Buffers;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Images;
with OpenCL.Raw;
with OpenCL.Results;
with Raw_Images;

procedure Image_Live is
   --  Native qualification of managed images. Devices and formats are chosen
   --  only from capability and format discovery; an absent capability is
   --  reported as NOT_SUPPORTED and never credited as a pass.
   package I renames OpenCL.Images;
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package Q renames OpenCL.Command_Queues;
   package R renames OpenCL.Results;
   subtype Size is D.Native_Size;
   use type OpenCL.Raw.Context, I.Byte_Array, I.Image_Format, I.Transfer_State, R.Outcome_Kind, Size, D.Count;

   procedure Check (Label : String; Result : R.Outcome) is
   begin
      if Result.Kind /= R.Success then
         raise Program_Error with Label & ": " & Result.Kind'Image &
           (if Result.Status.Present then Result.Status.Code'Image else "");
      end if;
   end Check;

   procedure Check_Transfer (Label : String; Result : I.Transfer_Result) is
   begin
      if Result.State /= I.Completed then
         raise Program_Error with Label & ": " & Result.State'Image & " at " & Result.Rejected_At'Image &
           " " & Result.Validation.Kind'Image &
           (if Result.Transfer_Status.Present then Result.Transfer_Status.Code'Image else "");
      end if;
   end Check_Transfer;

   --  Independently generated pixel bytes: a function of format, position and seed only.
   function Pixels (Kind : I.Managed_Format; Count : Natural; Seed : Natural) return I.Byte_Array is
     ([for K in 1 .. Count =>
         (case Kind is
             --  Float channels use finite values (exponent byte kept in range).
             when I.RGBA_Float32 =>
               (if K mod 4 = 0 then OpenCL.Buffers.Byte (16#3C# + (K / 4 + Seed) mod 8)
                else OpenCL.Buffers.Byte'Mod (K * 29 + Seed * 7)),
             when others => OpenCL.Buffers.Byte'Mod (K * 13 + Seed * 5 + 3))]);

   procedure Exercise (Parent : in out C.Context; Queue : Q.Command_Queue; Kind : I.Managed_Format) is
      Format : constant I.Image_Format := I.To_Format (Kind);
      Element : constant Size := I.Managed_Element_Size (Format);
      W : constant Size := 13;
      H : constant Size := 7;
      Total : constant Natural := Natural (W * H * Element);
      Owner : I.Image;
      Result : R.Outcome;
      T : I.Transfer_Result;
      Initial : aliased constant I.Byte_Array := Pixels (Kind, Total, 1);
      Expected : I.Byte_Array := Initial;
      Readback : aliased I.Byte_Array := [1 .. Total => 16#C3#];
      --  A nontrivial interior rectangle, leaving untouched sentinels on every side.
      X0 : constant Size := 3;
      Y0 : constant Size := 2;
      SW : constant Size := 6;
      SH : constant Size := 4;
      Patch : aliased constant I.Byte_Array := Pixels (Kind, Natural (SW * SH * Element), 77);
   begin
      I.Create_2D (Owner, Parent, Format, W, H, I.Read_Write, Result);
      Check ("create " & Kind'Image, Result);
      pragma Assert (I.Width (Owner).Value = W and then I.Height (Owner).Value = H, "native dimensions");
      pragma Assert (I.Format (Owner).Value = Format, "native format identity");
      pragma Assert (I.Element_Size (Owner).Value = Element, "native element size equals the managed policy");
      pragma Assert (I.Reference_Count (Owner).Value = 1, "one owned reference");
      pragma Assert (I.Associated_Context (Owner).Value = C.Borrow (Parent), "associated context");

      I.Write (Queue, Owner, 0, 0, W, H, Initial, T);
      Check_Transfer ("full write", T);
      I.Read (Queue, Owner, 0, 0, W, H, Readback, T);
      Check_Transfer ("full read", T);
      pragma Assert (Readback = Initial, "every byte of the complete image");

      I.Write (Queue, Owner, X0, Y0, SW, SH, Patch, T);
      Check_Transfer ("subregion write", T);
      for Row in 0 .. Natural (SH) - 1 loop
         declare
            Image_Start : constant Natural := ((Natural (Y0) + Row) * Natural (W) + Natural (X0)) * Natural (Element);
            Patch_Start : constant Natural := Row * Natural (SW * Element);
            Span : constant Natural := Natural (SW * Element);
         begin
            Expected (Image_Start + 1 .. Image_Start + Span) := Patch (Patch_Start + 1 .. Patch_Start + Span);
         end;
      end loop;
      Readback := [others => 16#C3#];
      I.Read (Queue, Owner, 0, 0, W, H, Readback, T);
      Check_Transfer ("full readback", T);
      pragma Assert (Readback = Expected, "changed pixels and untouched sentinels");
      declare
         Region : aliased I.Byte_Array := [1 .. Natural (SW * SH * Element) => 0];
      begin
         I.Read (Queue, Owner, X0, Y0, SW, SH, Region, T);
         Check_Transfer ("subregion read", T);
         pragma Assert (Region = Patch, "subregion bytes");
      end;

      --  Ownership after the original context owner closes.
      C.Close (Parent, Result);
      Check ("close context owner", Result);
      pragma Assert (I.Width (Owner).Value = W, "metadata after the context owner closed");
      I.Read (Queue, Owner, 0, 0, W, H, Readback, T);
      Check_Transfer ("read after context owner closed", T);
      pragma Assert (Readback = Expected, "bytes after the context owner closed");
      I.Close (Owner, Result);
      Check ("close image", Result);
      Ada.Text_IO.Put_Line ("PASS: managed " & Kind'Image & " 13x7 image (" & Element'Image &
                            " bytes/pixel): full and 6x4@(3,2) transfers, sentinels, context-owner closure");
   end Exercise;

   --  Assert the source-confirmed Oclgrind 21.10 row-pitch deviation exactly.
   Oclgrind_21_10 : constant Boolean :=
     Ada.Command_Line.Argument_Count = 1 and then Ada.Command_Line.Argument (1) = "--oclgrind-21.10";
   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
   Wanted : constant String :=
     Ada.Environment_Variables.Value ("OPENCL_QUALIFICATION_PLATFORM", "Portable Computing Language");
begin
   pragma Assert (Ada.Command_Line.Argument_Count = Boolean'Pos (Oclgrind_21_10), "unexpected image test argument");
   Check ("platform discovery", R.Outcome'(Platforms.Kind, Platforms.Status));
   for Platform of Platforms.Value loop
      declare
         Name : constant R.Strings.Result := D.Platforms.Name (Platform);
      begin
         Check ("platform name", R.Outcome'(Name.Kind, Name.Status));
         if Name.Value = Wanted then
            declare
               Devices : constant D.Devices.Lists.Result := D.Devices.Enumerate (Platform, D.Devices.CPU);
               Device : constant D.Device := Devices.Value (1);
               Version : constant R.Strings.Result := D.Devices.Version (Device);
               Support : constant I.Flags.Result := I.Supports_Images (Device);
            begin
               Check ("CPU discovery", R.Outcome'(Devices.Kind, Devices.Status));
               Check ("image capability query", R.Outcome'(Support.Kind, Support.Status));
               Ada.Text_IO.Put_Line ("Image platform: " & Name.Value & "; device version: " & Version.Value);
               if not Support.Value then
                  --  An absent capability is not a failure and is not a pass.
                  Ada.Text_IO.Put_Line ("NOT_SUPPORTED: CL_DEVICE_IMAGE_SUPPORT is CL_FALSE; " &
                                        "managed and Raw image paths not executed");
                  return;
               end if;
               declare
                  Max : constant I.Extents.Result := I.Max_2D_Size (Device);
                  Parent : C.Context;
                  Queue : Q.Command_Queue;
                  Result : R.Outcome;
                  Executed : Natural := 0;
               begin
                  Check ("2D maxima", R.Outcome'(Max.Kind, Max.Status));
                  Ada.Text_IO.Put_Line ("Image support: TRUE; 2D maximum" & Max.Value.Width'Image & " x" &
                                        Max.Value.Height'Image);
                  pragma Assert (Max.Value.Width >= 13 and then Max.Value.Height >= 7, "test image fits");
                  C.Create (Parent, Platform, [Device], Result);
                  Check ("context", Result);
                  Q.Create (Queue, Parent, Device, (others => <>), Q.Legacy, Result);
                  Check ("queue", Result);
                  declare
                     Listed : constant I.Format_Lists.Result :=
                       I.Supported_Formats (Parent, I.Image_2D, I.Read_Write);
                  begin
                     Check ("supported formats", R.Outcome'(Listed.Kind, Listed.Status));
                     Ada.Text_IO.Put_Line ("Supported 2D READ_WRITE formats:" & Listed.Length'Image);
                     for Kind in I.Managed_Format loop
                        if (for some F of Listed.Value => F = I.To_Format (Kind)) then
                           declare
                              Own_Context : C.Context;
                           begin
                              --  Each format gets its own context owner, closed mid-test.
                              C.Create (Own_Context, Platform, [Device], Result);
                              Check ("format context", Result);
                              declare
                                 Own_Queue : Q.Command_Queue;
                              begin
                                 Q.Create (Own_Queue, Own_Context, Device, (others => <>), Q.Legacy, Result);
                                 Check ("format queue", Result);
                                 Exercise (Own_Context, Own_Queue, Kind);
                                 Q.Close (Own_Queue, Result);
                                 Check ("format queue close", Result);
                              end;
                           end;
                           Executed := Executed + 1;
                        else
                           Ada.Text_IO.Put_Line ("NOT_SUPPORTED: " & Kind'Image & " not listed for 2D READ_WRITE");
                        end if;
                     end loop;
                  end;
                  Raw_Images.Run (Parent, Queue, Device, Oclgrind_21_10);
                  Q.Close (Queue, Result);
                  Check ("queue close", Result);
                  C.Close (Parent, Result);
                  Check ("context close", Result);
                  Ada.Text_IO.Put_Line ("PASS:" & Executed'Image & " managed image formats qualified on " & Name.Value);
               end;
            end;
            return;
         end if;
      end;
   end loop;
   raise Program_Error with "Platform not found: " & Wanted;
end Image_Live;
