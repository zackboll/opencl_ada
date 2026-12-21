--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with Interfaces;
with OpenCL.Raw;
with System;

package body Raw_Images is
   package CL renames OpenCL.Raw;
   use type CL.Int, CL.Mem, CL.Size_T, CL.UInt, CL.Image_Format, Interfaces.Unsigned_8;

   type Bytes is array (Positive range <>) of aliased Interfaces.Unsigned_8 with Convention => C;
   type Geometry is array (1 .. 3) of aliased CL.Size_T with Convention => C;
   type Formats is array (Positive range <>) of aliased CL.Image_Format with Convention => C;

   procedure Require (Condition : Boolean; Label : String) is
   begin
      if not Condition then
         raise Program_Error with "Raw images: " & Label;
      end if;
   end Require;

   function Size_Info (Item : CL.Mem; Selector : CL.Image_Info) return CL.Size_T is
      Value : aliased CL.Size_T := 0;
      Written : aliased CL.Size_T := 0;
   begin
      Require (CL.Get_Image_Info (Item, Selector, Value'Size / 8, Value'Address, Written'Access) = CL.Success
               and then Written = Value'Size / 8, "size_t image query");
      return Value;
   end Size_Info;

   Deviation : Boolean := False;

   procedure Metadata (Item : CL.Mem; Format : CL.Image_Format; W, H, Depth, Element : CL.Size_T; Label : String) is
      Reported : aliased CL.Image_Format := (Image_Channel_Order => 0, Image_Channel_Data_Type => 0);
      Written : aliased CL.Size_T := 0;
   begin
      Require (CL.Get_Image_Info (Item, CL.Image_Format_Info, Reported'Size / 8, Reported'Address, Written'Access) =
               CL.Success and then Written = Reported'Size / 8, Label & " format query");
      Require (Reported = Format, Label & " format identity");
      Require (Size_Info (Item, CL.Image_Width) = W and then Size_Info (Item, CL.Image_Height) = H
               and then Size_Info (Item, CL.Image_Depth) = Depth, Label & " dimensions");
      Require (Size_Info (Item, CL.Image_Element_Size) = Element, Label & " element size");
      --  Specified (CL_IMAGE_ROW_PITCH): width times element size when created
      --  with a zero pitch. Oclgrind 21.10 returns the descriptor's zero instead
      --  (runtime.cpp L2120-2126); that exact deviation is asserted, not hidden.
      declare
         Row : constant CL.Size_T := Size_Info (Item, CL.Image_Row_Pitch);
      begin
         if Deviation then
            Require (Row = 0, Label & " row pitch (recorded Oclgrind 21.10 deviation)");
            Ada.Text_IO.Put_Line ("DEVIATION: " & Label & " CL_IMAGE_ROW_PITCH 0 (specified" &
                                  CL.Size_T'Image (W * Element) & ")");
         else
            Require (Row = W * Element, Label & " row pitch");
         end if;
      end;
   end Metadata;

   procedure Release (Item : CL.Mem; Label : String) is
   begin
      Require (CL.Release_Mem_Object (Item) = CL.Success, Label & " release");
   end Release;

   procedure Run (Parent : OpenCL.Contexts.Context; Queue : OpenCL.Command_Queues.Command_Queue;
                  Device : OpenCL.Discovery.Device; Oclgrind_21_10 : Boolean) is
      pragma Unreferenced (Device);
      Context : constant CL.Context := OpenCL.Contexts.Borrow (Parent);
      Queue_ID : constant CL.Command_Queue := OpenCL.Command_Queues.Borrow (Queue);
      RGBA8 : aliased constant CL.Image_Format :=
        (Image_Channel_Order => CL.Order_RGBA, Image_Channel_Data_Type => CL.Unsigned_Int8);
      Status : aliased CL.Int := CL.Int'First;
      Count : aliased CL.UInt := CL.UInt'Last;
   begin
      Deviation := Oclgrind_21_10;
      --  Raw enumeration: count query, then a fill of exactly that capacity.
      Require (CL.Get_Supported_Image_Formats (Context, CL.Mem_Read_Only, CL.Mem_Object_Image2D, 0, null,
                                               Count'Access) = CL.Success and then Count > 0, "Raw format count");
      declare
         Listed : Formats (1 .. Natural (Count)) := [others => (Image_Channel_Order => 0, Image_Channel_Data_Type => 0)];
         Again : aliased CL.UInt := 0;
      begin
         Require (CL.Get_Supported_Image_Formats (Context, CL.Mem_Read_Only, CL.Mem_Object_Image2D, Count,
                                                  Listed (1)'Unchecked_Access, Again'Access) = CL.Success
                  and then Again = Count, "Raw format list");
         Require ((for some F of Listed => F = RGBA8), "RGBA UNSIGNED_INT8 listed for READ_ONLY");
         Ada.Text_IO.Put_Line ("PASS: Raw clGetSupportedImageFormats READ_ONLY 2D:" & Count'Image & " formats");
      end;

      --  Modern constructor with padded host row pitches: a 6x4 RGBA8 image.
      declare
         W : constant CL.Size_T := 6;
         H : constant CL.Size_T := 4;
         Pitch : constant CL.Size_T := W * 4 + 8;   --  Eight padding bytes per host row.
         Desc : aliased constant CL.Image_Desc :=
           (Image_Type => CL.Mem_Object_Image2D, Image_Width => W, Image_Height => H, Image_Depth => 0,
            Image_Array_Size => 0, Image_Row_Pitch => 0, Image_Slice_Pitch => 0, Num_Mip_Levels => 0,
            Num_Samples => 0, Mem_Object => CL.Null_Mem);
         Item : constant CL.Mem := CL.Create_Image (Context, CL.Mem_Read_Write, RGBA8'Access, Desc'Access,
                                                    System.Null_Address, Status'Access);
         Source : Bytes (1 .. Natural (Pitch * H));
         Target : Bytes (1 .. Natural (Pitch * H)) := [others => 16#AB#];
         Origin : aliased constant Geometry := [0, 0, 0];
         Region : aliased constant Geometry := [W, H, 1];
         Sub_Origin : aliased constant Geometry := [2, 1, 0];
         Sub_Region : aliased constant Geometry := [3, 2, 1];
         Sub_Pitch : constant CL.Size_T := 3 * 4 + 5;
         Sub : Bytes (1 .. Natural (Sub_Pitch * 2)) := [others => 16#11#];
      begin
         Require (Item /= CL.Null_Mem and then Status = CL.Success, "Raw clCreateImage");
         Metadata (Item, RGBA8, W, H, 0, 4, "modern 2D");
         for K in Source'Range loop
            Source (K) := Interfaces.Unsigned_8'Mod (K * 7 + 1);
         end loop;
         Require (CL.Enqueue_Write_Image (Queue_ID, Item, CL.True_Value, Origin (1)'Access, Region (1)'Access, Pitch, 0,
                                          Source (1)'Address, 0, null, null) = CL.Success, "padded-pitch write");
         Require (CL.Enqueue_Read_Image (Queue_ID, Item, CL.True_Value, Origin (1)'Access, Region (1)'Access, Pitch, 0,
                                         Target (1)'Address, 0, null, null) = CL.Success, "padded-pitch read");
         for Row in 0 .. Natural (H) - 1 loop
            for Col in 1 .. Natural (W) * 4 loop
               Require (Target (Row * Natural (Pitch) + Col) = Source (Row * Natural (Pitch) + Col), "pitched pixel");
            end loop;
            for Pad in Natural (W) * 4 + 1 .. Natural (Pitch) loop
               Require (Target (Row * Natural (Pitch) + Pad) = 16#AB#, "host padding untouched by read");
            end loop;
         end loop;
         --  A 3x2 region at (2, 1), read with its own padded pitch.
         Require (CL.Enqueue_Read_Image (Queue_ID, Item, CL.True_Value, Sub_Origin (1)'Access, Sub_Region (1)'Access,
                                         Sub_Pitch, 0, Sub (1)'Address, 0, null, null) = CL.Success, "region read");
         for Row in 0 .. 1 loop
            for Col in 1 .. 12 loop
               Require (Sub (Row * Natural (Sub_Pitch) + Col) =
                          Source ((1 + Row) * Natural (Pitch) + 2 * 4 + Col), "region pixel");
            end loop;
         end loop;
         --  Write the region back modified, then read the whole image tightly.
         for K in Sub'Range loop
            Sub (K) := not Sub (K);
         end loop;
         Require (CL.Enqueue_Write_Image (Queue_ID, Item, CL.True_Value, Sub_Origin (1)'Access, Sub_Region (1)'Access,
                                          Sub_Pitch, 0, Sub (1)'Address, 0, null, null) = CL.Success, "region write");
         declare
            Tight : Bytes (1 .. Natural (W * H * 4)) := [others => 0];
         begin
            Require (CL.Enqueue_Read_Image (Queue_ID, Item, CL.True_Value, Origin (1)'Access, Region (1)'Access, 0, 0,
                                            Tight (1)'Address, 0, null, null) = CL.Success, "zero-pitch read");
            for Row in 0 .. Natural (H) - 1 loop
               for Col in 1 .. Natural (W) * 4 loop
                  declare
                     Inside : constant Boolean := Row in 1 .. 2 and then Col in 9 .. 20;
                     Want : constant Interfaces.Unsigned_8 :=
                       (if Inside then not Source (Row * Natural (Pitch) + Col) else Source (Row * Natural (Pitch) + Col));
                  begin
                     Require (Tight (Row * Natural (W) * 4 + Col) = Want, "modified region and sentinels");
                  end;
               end loop;
            end loop;
         end;
         Release (Item, "modern 2D");
         Ada.Text_IO.Put_Line ("PASS: Raw clCreateImage 6x4 RGBA8; padded pitches 32 and 17; 3x2@(2,1) region");
      end;

      --  Legacy OpenCL 1.0 constructors (deprecated by 1.2), where exported.
      declare
         Format : aliased constant CL.Image_Format :=
        (Image_Channel_Order => CL.Order_R, Image_Channel_Data_Type => CL.Unsigned_Int8);
         Item : CL.Mem;
         Origin : aliased constant Geometry := [0, 0, 0];
      begin
         Status := CL.Int'First;
         Item := CL.Create_Image_2D (Context, CL.Mem_Read_Write, Format'Access, 9, 5, 0, System.Null_Address,
                                     Status'Access);
         if Status = CL.Success and then Item /= CL.Null_Mem then
            Metadata (Item, Format, 9, 5, 0, 1, "legacy 2D");
            declare
               Region : aliased constant Geometry := [9, 5, 1];
               Data : Bytes (1 .. 45);
               Back : Bytes (1 .. 45) := [others => 0];
            begin
               for K in Data'Range loop
                  Data (K) := Interfaces.Unsigned_8 (K * 5 mod 256);
               end loop;
               Require (CL.Enqueue_Write_Image (Queue_ID, Item, CL.True_Value, Origin (1)'Access, Region (1)'Access,
                                                0, 0, Data (1)'Address, 0, null, null) = CL.Success, "legacy 2D write");
               Require (CL.Enqueue_Read_Image (Queue_ID, Item, CL.True_Value, Origin (1)'Access, Region (1)'Access,
                                               0, 0, Back (1)'Address, 0, null, null) = CL.Success
                        and then Back = Data, "legacy 2D bytes");
            end;
            Release (Item, "legacy 2D");
            Ada.Text_IO.Put_Line ("PASS: Raw clCreateImage2D 9x5 R/UNSIGNED_INT8 transfer");
         else
            Ada.Text_IO.Put_Line ("FAIL: Raw clCreateImage2D returned" & Status'Image);
            raise Program_Error with "legacy 2D constructor failed";
         end if;

         Status := CL.Int'First;
         Item := CL.Create_Image_3D (Context, CL.Mem_Read_Write, Format'Access, 4, 3, 2, 0, 0, System.Null_Address,
                                     Status'Access);
         if Status = CL.Success and then Item /= CL.Null_Mem then
            Metadata (Item, Format, 4, 3, 2, 1, "legacy 3D");
            declare
               Region : aliased constant Geometry := [4, 3, 2];
               Row : constant CL.Size_T := 4 + 3;
               Slice : constant CL.Size_T := Row * 3 + 2;
               Data : Bytes (1 .. Natural (Slice * 2)) := [others => 16#EE#];
               Back : Bytes (1 .. Natural (Slice * 2)) := [others => 16#DD#];
            begin
               for Z in 0 .. 1 loop
                  for Y in 0 .. 2 loop
                     for X in 1 .. 4 loop
                        Data (Z * Natural (Slice) + Y * Natural (Row) + X) := Interfaces.Unsigned_8 (Z * 64 + Y * 8 + X);
                     end loop;
                  end loop;
               end loop;
               Require (CL.Enqueue_Write_Image (Queue_ID, Item, CL.True_Value, Origin (1)'Access, Region (1)'Access,
                                                Row, Slice, Data (1)'Address, 0, null, null) = CL.Success,
                        "legacy 3D padded write");
               Require (CL.Enqueue_Read_Image (Queue_ID, Item, CL.True_Value, Origin (1)'Access, Region (1)'Access,
                                               Row, Slice, Back (1)'Address, 0, null, null) = CL.Success,
                        "legacy 3D padded read");
               for Z in 0 .. 1 loop
                  for Y in 0 .. 2 loop
                     for X in 1 .. 4 loop
                        Require (Back (Z * Natural (Slice) + Y * Natural (Row) + X) =
                                 Data (Z * Natural (Slice) + Y * Natural (Row) + X), "legacy 3D voxel");
                     end loop;
                  end loop;
               end loop;
               Require (Back (5) = 16#DD# and then Back (Natural (Slice)) = 16#DD#, "3D host padding untouched");
            end;
            Release (Item, "legacy 3D");
            Ada.Text_IO.Put_Line ("PASS: Raw clCreateImage3D 4x3x2 R/UNSIGNED_INT8; row 7 and slice 23 pitches");
         else
            --  Optional per-device 3D support; report the native status, not a pass.
            Ada.Text_IO.Put_Line ("NOT_SUPPORTED: Raw clCreateImage3D status" & Status'Image);
         end if;
      end;
   end Run;
end Raw_Images;
