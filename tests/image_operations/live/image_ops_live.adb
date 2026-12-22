--  SPDX-License-Identifier: Apache-2.0

with Ada.Environment_Variables;
with Ada.Text_IO;
with OpenCL.Buffers;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Images.Operations;
with OpenCL.Raw;
with OpenCL.Results;
with Raw_Graph;

procedure Image_Ops_Live is
   --  Native computation qualification of the managed image operations. Every
   --  expected byte is computed on the host from independently generated data.
   --  Capabilities are discovered; an unsupported one is reported as
   --  NOT_SUPPORTED and never credited as a computation.
   package B renames OpenCL.Buffers;
   package I renames OpenCL.Images;
   package O renames OpenCL.Images.Operations;
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package Q renames OpenCL.Command_Queues;
   package R renames OpenCL.Results;
   package CL renames OpenCL.Raw;
   subtype Size is D.Native_Size;
   use type B.Byte_Array, I.Managed_Format, I.Image_Format, I.Transfer_State, O.Command_State, O.Command_Step,
            R.Outcome_Kind, R.Runtime_Status, CL.Int, CL.Float, Size;

   procedure Check (Label : String; Result : R.Outcome) is
   begin
      if Result.Kind /= R.Success then
         raise Program_Error with Label & ": " & Result.Kind'Image &
           (if Result.Status.Present then Result.Status.Code'Image else "");
      end if;
   end Check;

   procedure Done (Label : String; Result : O.Command_Result) is
   begin
      if Result.State /= O.Completed or else Result.Finish_Status /= (True, CL.Success) then
         raise Program_Error with Label & ": " & Result.State'Image & " at " & Result.Rejected_At'Image &
           (if Result.Enqueue_Status.Present then Result.Enqueue_Status.Code'Image else "");
      end if;
   end Done;

   procedure Transferred (Label : String; Result : I.Transfer_Result) is
   begin
      if Result.State /= I.Completed then
         raise Program_Error with Label & ": " & Result.State'Image & " at " & Result.Rejected_At'Image;
      end if;
   end Transferred;

   --  Finite values in every float channel; arbitrary bytes otherwise.
   function Pixels (Kind : I.Managed_Format; Count : Natural; Seed : Natural) return B.Byte_Array is
     ([for K in 1 .. Count =>
         (case Kind is
             when I.RGBA_Float32 =>
               (if K mod 4 = 0 then B.Byte (16#3C# + (K / 4 + Seed) mod 8) else B.Byte'Mod (K * 29 + Seed * 7)),
             when others => B.Byte'Mod (K * 13 + Seed * 5 + 3))]);

   --  Rows runs of Row bytes between two strided views; zero-based bases.
   procedure Blit (From : B.Byte_Array; From_Base, From_Stride : Natural; To : in out B.Byte_Array;
                   To_Base, To_Stride, Row, Rows : Natural) is
   begin
      for Y in 0 .. Rows - 1 loop
         declare
            S : constant Integer := From'First + From_Base + Y * From_Stride;
            T : constant Integer := To'First + To_Base + Y * To_Stride;
         begin
            To (T .. T + Row - 1) := From (S .. S + Row - 1);
         end;
      end loop;
   end Blit;

   procedure Store (Queue : Q.Command_Queue; Image : I.Image; W, H : Size; Data : B.Byte_Array) is
      Host : aliased constant B.Byte_Array := Data;
      T : I.Transfer_Result;
   begin
      I.Write (Queue, Image, 0, 0, W, H, Host, T);
      Transferred ("image write", T);
   end Store;

   procedure Expect_Image (Queue : Q.Command_Queue; Image : I.Image; W, H : Size; Expected : B.Byte_Array;
                           Label : String) is
      Actual : aliased B.Byte_Array := [1 .. Expected'Length => 16#C3#];
      T : I.Transfer_Result;
   begin
      I.Read (Queue, Image, 0, 0, W, H, Actual, T);
      Transferred (Label & " read", T);
      if Actual /= Expected then
         raise Program_Error with Label & ": image bytes differ from the host calculation";
      end if;
   end Expect_Image;

   procedure Load (Queue : Q.Command_Queue; Buffer : B.Buffer; Data : B.Byte_Array) is
      Host : aliased constant B.Byte_Array := Data;
      Result : R.Outcome;
   begin
      B.Write (Queue, Buffer, 0, Host, Result);
      Check ("buffer write", Result);
   end Load;

   function Contents (Queue : Q.Command_Queue; Buffer : B.Buffer; Length : Natural) return B.Byte_Array is
      Actual : aliased B.Byte_Array := [1 .. Length => 16#C3#];
      Result : R.Outcome;
   begin
      B.Read (Queue, Buffer, 0, Actual, Result);
      Check ("buffer read", Result);
      return Actual;
   end Contents;

   procedure New_Image (Image : in out I.Image; Parent : C.Context; Kind : I.Managed_Format; W, H : Size) is
      Result : R.Outcome;
   begin
      I.Create_2D (Image, Parent, I.To_Format (Kind), W, H, I.Read_Write, Result);
      Check ("create image", Result);
   end New_Image;

   procedure New_Buffer (Buffer : in out B.Buffer; Parent : C.Context; Length : Natural) is
      Result : R.Outcome;
   begin
      B.Create (Buffer, Parent, D.Byte_Count (Length), B.Read_Write, Result);
      Check ("create buffer", Result);
   end New_Buffer;

   --  Asymmetric fill components with independently predictable storage.
   procedure Fill (Queue : Q.Command_Queue; Image : I.Image; Kind : I.Managed_Format;
                   X, Y, W, H : Size; Result : out O.Command_Result) is
   begin
      case Kind is
         when I.R_Unsigned_Int8 =>
            O.Fill (Queue, Image, O.Unsigned_Color'[200, 1, 2, 3], X, Y, W, H, Result);
         when I.RGBA_Unsigned_Int8 =>
            O.Fill (Queue, Image, O.Unsigned_Color'[17, 34, 51, 68], X, Y, W, H, Result);
         when I.RGBA_Unorm_Int8 =>
            --  Exact products of 255: every permitted rounding gives one value.
            O.Fill (Queue, Image, O.Float_Color'[1.0, 0.0, 0.2, 0.6], X, Y, W, H, Result);
         when I.RGBA_Float32 =>
            O.Fill (Queue, Image, O.Float_Color'[0.5, -2.0, 1024.25, 3.0], X, Y, W, H, Result);
      end case;
   end Fill;

   function Stored (Kind : I.Managed_Format) return B.Byte_Array is
     (case Kind is
         when I.R_Unsigned_Int8 => [200],
         when I.RGBA_Unsigned_Int8 => [17, 34, 51, 68],
         when I.RGBA_Unorm_Int8 => [255, 0, 51, 153],
         --  Little-endian binary32 of 0.5, -2.0, 1024.25 and 3.0.
         when I.RGBA_Float32 => [16#00#, 16#00#, 16#00#, 16#3F#, 16#00#, 16#00#, 16#00#, 16#C0#,
                                 16#00#, 16#08#, 16#80#, 16#44#, 16#00#, 16#00#, 16#40#, 16#40#]);

   procedure Paint (Data : in out B.Byte_Array; Stride : Natural; Kind : I.Managed_Format;
                    X, Y, W, H : Natural) is
      Value : constant B.Byte_Array := Stored (Kind);
   begin
      for Row in Y .. Y + H - 1 loop
         for Column in X .. X + W - 1 loop
            declare
               First : constant Integer := Data'First + Row * Stride + Column * Value'Length;
            begin
               Data (First .. First + Value'Length - 1) := Value;
            end;
         end loop;
      end loop;
   end Paint;

   procedure Exercise (Parent : C.Context; Queue : Q.Command_Queue; Kind : I.Managed_Format;
                       Out_Of_Order : Boolean) is
      E : constant Natural := Natural (I.Managed_Element_Size (I.To_Format (Kind)));
      W : constant := 13;
      H : constant := 7;
      Total : constant Natural := W * H * E;
      Stride : constant Natural := W * E;
      Mode : constant String := (if Out_Of_Order then "out-of-order" else "in-order");
      Result : O.Command_Result;
   begin
      --  A. Image to image, independently initialized, different dimensions.
      declare
         Source, Destination : I.Image;
         From : constant B.Byte_Array := Pixels (Kind, Total, 1);
         Expected : B.Byte_Array := Pixels (Kind, 11 * 8 * E, 2);
      begin
         New_Image (Source, Parent, Kind, W, H);
         New_Image (Destination, Parent, Kind, 11, 8);
         Store (Queue, Source, W, H, From);
         Store (Queue, Destination, 11, 8, Expected);
         O.Copy (Queue, Source, Destination, 3, 2, 4, 3, 6, 4, Result);
         Done ("A copy", Result);
         Blit (From, 2 * Stride + 3 * E, Stride, Expected, (3 * 11 + 4) * E, 11 * E, 6 * E, 4);
         Expect_Image (Queue, Destination, 11, 8, Expected, "A destination");
         Expect_Image (Queue, Source, W, H, From, "A source unchanged");

         --  Disjoint copy inside one image; overlap is refused locally.
         declare
            Within : B.Byte_Array := From;
         begin
            O.Copy (Queue, Source, Source, 0, 0, 5, 0, 5, 3, Result);
            Done ("A same-image copy", Result);
            Blit (From, 0, Stride, Within, 5 * E, Stride, 5 * E, 3);
            O.Copy (Queue, Source, Source, 0, 0, 4, 2, 5, 3, Result);
            if Result.State /= O.Not_Enqueued or else Result.Rejected_At /= O.Overlap then
               raise Program_Error with "overlapping same-image copy was not rejected";
            end if;
            Expect_Image (Queue, Source, W, H, Within, "A same image");
         end;
      end;

      --  B. Buffer to image subregion with an element-unaligned byte offset.
      declare
         Offset : constant := 5;
         Source : B.Buffer;
         Image : I.Image;
         Data : constant B.Byte_Array := Pixels (Kind, Offset + 6 * 4 * E + 9, 3);
         Expected : B.Byte_Array := Pixels (Kind, Total, 4);
      begin
         New_Buffer (Source, Parent, Data'Length);
         New_Image (Image, Parent, Kind, W, H);
         Load (Queue, Source, Data);
         Store (Queue, Image, W, H, Expected);
         O.Copy_From_Buffer (Queue, Source, Image, Offset, 3, 2, 6, 4, Result);
         Done ("B copy", Result);
         Blit (Data, Offset, 6 * E, Expected, 2 * Stride + 3 * E, Stride, 6 * E, 4);
         Expect_Image (Queue, Image, W, H, Expected, "B image");
      end;

      --  C. Image to buffer: nonzero origin and offset, both sentinels.
      declare
         Offset : constant := 11;
         Destination : B.Buffer;
         Image : I.Image;
         Data : constant B.Byte_Array := Pixels (Kind, Total, 5);
         Expected : B.Byte_Array := [1 .. Offset + 4 * 3 * E + 13 => 16#A7#];
      begin
         New_Buffer (Destination, Parent, Expected'Length);
         New_Image (Image, Parent, Kind, W, H);
         Load (Queue, Destination, Expected);
         Store (Queue, Image, W, H, Data);
         O.Copy_To_Buffer (Queue, Image, Destination, 5, 1, 4, 3, Offset, Result);
         Done ("C copy", Result);
         Blit (Data, Stride + 5 * E, Stride, Expected, Offset, 4 * E, 4 * E, 3);
         if Contents (Queue, Destination, Expected'Length) /= Expected then
            raise Program_Error with "C: buffer bytes differ from the host calculation";
         end if;
      end;

      --  D. Partial typed fill preserving surrounding pixels.
      declare
         Image : I.Image;
         Expected : B.Byte_Array := Pixels (Kind, Total, 6);
      begin
         New_Image (Image, Parent, Kind, W, H);
         Store (Queue, Image, W, H, Expected);
         Fill (Queue, Image, Kind, 2, 1, 7, 3, Result);
         Done ("D fill", Result);
         Paint (Expected, Stride, Kind, 2, 1, 7, 3);
         Expect_Image (Queue, Image, W, H, Expected, "D fill");
      end;

      --  E. Buffer to image, fill, image copy and back to a second buffer.
      declare
         Source, Destination : B.Buffer;
         First, Second : I.Image;
         Data : constant B.Byte_Array := Pixels (Kind, 5 + 9 * 5 * E + 4, 7);
         Image_A : B.Byte_Array := Pixels (Kind, Total, 8);
         Image_B : B.Byte_Array := Pixels (Kind, 8 * 6 * E, 9);
         Final : B.Byte_Array := [1 .. 3 + 7 * 5 * E + 6 => 16#5D#];
      begin
         New_Buffer (Source, Parent, Data'Length);
         New_Buffer (Destination, Parent, Final'Length);
         New_Image (First, Parent, Kind, W, H);
         New_Image (Second, Parent, Kind, 8, 6);
         Load (Queue, Source, [1 .. Data'Length => 0]);
         Load (Queue, Destination, Final);
         Store (Queue, First, W, H, Image_A);
         Store (Queue, Second, 8, 6, Image_B);

         --  On an out-of-order queue a nonblocking native write is ordered
         --  before the managed copy by an explicit barrier.
         declare
            Host : aliased constant B.Byte_Array := Data;
         begin
            if CL.Enqueue_Write_Buffer (Q.Borrow (Queue), B.Borrow (Source), CL.False_Value, 0, Data'Length,
                                        Host'Address, 0, null, null) /= CL.Success
              or else CL.Enqueue_Barrier_With_Wait_List (Q.Borrow (Queue), 0, null, null) /= CL.Success
            then
               raise Program_Error with "E: explicit dependency setup";
            end if;
            O.Copy_From_Buffer (Queue, Source, First, 5, 1, 1, 9, 5, Result);
            Done ("E buffer to image", Result);
         end;
         Blit (Data, 5, 9 * E, Image_A, Stride + E, Stride, 9 * E, 5);
         Fill (Queue, First, Kind, 3, 2, 4, 3, Result);
         Done ("E fill", Result);
         Paint (Image_A, Stride, Kind, 3, 2, 4, 3);
         O.Copy (Queue, First, Second, 2, 1, 0, 0, 8, 5, Result);
         Done ("E image copy", Result);
         Blit (Image_A, Stride + 2 * E, Stride, Image_B, 0, 8 * E, 8 * E, 5);
         O.Copy_To_Buffer (Queue, Second, Destination, 1, 0, 7, 5, 3, Result);
         Done ("E image to buffer", Result);
         Blit (Image_B, E, 8 * E, Final, 3, 7 * E, 7 * E, 5);

         Expect_Image (Queue, First, W, H, Image_A, "E first image");
         Expect_Image (Queue, Second, 8, 6, Image_B, "E second image");
         if Contents (Queue, Destination, Final'Length) /= Final then
            raise Program_Error with "E: final buffer differs from the host calculation";
         end if;
         --  The same graph through direct Raw commands on separate objects.
         if Raw_Graph.Run (Parent, Queue, Kind, Data, Pixels (Kind, Total, 8), Pixels (Kind, 8 * 6 * E, 9),
                           Final'Length) /= Final
         then
            raise Program_Error with "E: Raw graph differs from the managed graph";
         end if;
      end;
      Ada.Text_IO.Put_Line ("PASS: " & Kind'Image & " " & Mode &
                            ": A image copy, B buffer to image, C image to buffer, D fill, E graph and Raw graph");
   end Exercise;

   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
   Wanted : constant String :=
     Ada.Environment_Variables.Value ("OPENCL_QUALIFICATION_PLATFORM", "Portable Computing Language");
begin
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
               Device_Name : constant R.Strings.Result := D.Devices.Name (Device);
               Version : constant R.Strings.Result := D.Devices.Version (Device);
               Driver : constant R.Strings.Result := D.Devices.Driver_Version (Device);
               Support : constant I.Flags.Result := I.Supports_Images (Device);
               Unordered : constant D.Devices.Availability.Result := D.Devices.Supports_Out_Of_Order (Device);
               Executed : Natural := 0;
            begin
               Check ("CPU discovery", R.Outcome'(Devices.Kind, Devices.Status));
               Check ("image capability", R.Outcome'(Support.Kind, Support.Status));
               Check ("queue capability", R.Outcome'(Unordered.Kind, Unordered.Status));
               Ada.Text_IO.Put_Line ("Runtime: " & Name.Value & "; device version: " & Version.Value &
                                     "; driver: " & Driver.Value & "; device: " & Device_Name.Value);
               if not Support.Value then
                  Ada.Text_IO.Put_Line ("NOT_SUPPORTED: CL_DEVICE_IMAGE_SUPPORT is CL_FALSE; " &
                                        "no image computation was run");
                  return;
               end if;
               for Out_Of_Order in Boolean loop
                  if Out_Of_Order and then not Unordered.Value then
                     Ada.Text_IO.Put_Line ("NOT_SUPPORTED: out-of-order host queues");
                  else
                     declare
                        Parent : C.Context;
                        Queue : Q.Command_Queue;
                        Result : R.Outcome;
                     begin
                        C.Create (Parent, Platform, [Device], Result);
                        Check ("context", Result);
                        Q.Create (Queue, Parent, Device, (Out_Of_Order => Out_Of_Order, Profiling => False),
                                  Q.Legacy, Result);
                        Check ("queue", Result);
                        declare
                           Listed : constant I.Format_Lists.Result :=
                             I.Supported_Formats (Parent, I.Image_2D, I.Read_Write);
                        begin
                           Check ("formats", R.Outcome'(Listed.Kind, Listed.Status));
                           for Kind in I.Managed_Format loop
                              if (for some F of Listed.Value => F = I.To_Format (Kind)) then
                                 Exercise (Parent, Queue, Kind, Out_Of_Order);
                                 Executed := Executed + 1;
                              else
                                 Ada.Text_IO.Put_Line ("NOT_SUPPORTED: " & Kind'Image & " not listed");
                              end if;
                           end loop;
                        end;
                        Q.Close (Queue, Result);
                        Check ("queue close", Result);
                        C.Close (Parent, Result);
                        Check ("context close", Result);
                     end;
                  end if;
               end loop;
               Ada.Text_IO.Put_Line ("PASS:" & Executed'Image & " format and queue-mode computations on " &
                                     Device_Name.Value);
            end;
            return;
         end if;
      end;
   end loop;
   raise Program_Error with "Platform not found: " & Wanted;
end Image_Ops_Live;
