--  SPDX-License-Identifier: Apache-2.0

with OpenCL.Raw;
with System;

package body Raw_Graph is
   package CL renames OpenCL.Raw;
   package B renames OpenCL.Buffers;
   package I renames OpenCL.Images;
   use type CL.Int, CL.Float, I.Managed_Format;

   type Geometry is array (1 .. 3) of aliased CL.Size_T with Convention => C;
   type Unsigneds is array (1 .. 4) of aliased CL.UInt with Convention => C, Alignment => 16;
   type Floats is array (1 .. 4) of aliased CL.Float with Convention => C, Alignment => 16;

   procedure Require (Code : CL.Int; Label : String) is
   begin
      if Code /= CL.Success then
         raise Program_Error with "Raw graph " & Label & ":" & Code'Image;
      end if;
   end Require;

   function Run
     (Parent : OpenCL.Contexts.Context; Queue : OpenCL.Command_Queues.Command_Queue;
      Kind : I.Managed_Format; Data, First_Pixels, Second_Pixels : B.Byte_Array;
      Final_Length : Natural) return B.Byte_Array
   is
      Context : constant CL.Context := OpenCL.Contexts.Borrow (Parent);
      Q : constant CL.Command_Queue := OpenCL.Command_Queues.Borrow (Queue);
      Format : aliased constant CL.Image_Format :=
        (Image_Channel_Order => I.To_Format (Kind).Order, Image_Channel_Data_Type => I.To_Format (Kind).Data_Type);
      Source_Host : aliased constant B.Byte_Array := Data;
      First_Host : aliased constant B.Byte_Array := First_Pixels;
      Second_Host : aliased constant B.Byte_Array := Second_Pixels;
      Final : aliased B.Byte_Array := [1 .. Final_Length => 16#5D#];
      Words : aliased constant Unsigneds :=
        (if Kind = I.R_Unsigned_Int8 then [200, 1, 2, 3] else [17, 34, 51, 68]);
      Reals : aliased constant Floats :=
        (if Kind = I.RGBA_Unorm_Int8 then [1.0, 0.0, 0.2, 0.6] else [0.5, -2.0, 1024.25, 3.0]);
      Status : aliased CL.Int;

      function Image (W, H : CL.Size_T) return CL.Mem is
         Desc : aliased constant CL.Image_Desc :=
           (Image_Type => CL.Mem_Object_Image2D, Image_Width => W, Image_Height => H, Image_Depth => 0,
            Image_Array_Size => 0, Image_Row_Pitch => 0, Image_Slice_Pitch => 0, Num_Mip_Levels => 0,
            Num_Samples => 0, Mem_Object => CL.Null_Mem);
         Item : constant CL.Mem := CL.Create_Image
           (Context, CL.Mem_Read_Write, Format'Access, Desc'Access, System.Null_Address, Status'Access);
      begin
         Require (Status, "image");
         return Item;
      end Image;

      function Buffer (Bytes : Natural) return CL.Mem is
         Item : constant CL.Mem := CL.Create_Buffer
           (Context, CL.Mem_Read_Write, CL.Size_T (Bytes), System.Null_Address, Status'Access);
      begin
         Require (Status, "buffer");
         return Item;
      end Buffer;

      First : constant CL.Mem := Image (13, 7);
      Second : constant CL.Mem := Image (8, 6);
      Source : constant CL.Mem := Buffer (Data'Length);
      Destination : constant CL.Mem := Buffer (Final_Length);
      Zero : aliased constant Geometry := [0, 0, 0];
      All_A : aliased constant Geometry := [13, 7, 1];
      All_B : aliased constant Geometry := [8, 6, 1];
      One_One : aliased constant Geometry := [1, 1, 0];
      Loaded : aliased constant Geometry := [9, 5, 1];
      Fill_At : aliased constant Geometry := [3, 2, 0];
      Filled : aliased constant Geometry := [4, 3, 1];
      Copy_From : aliased constant Geometry := [2, 1, 0];
      Copied : aliased constant Geometry := [8, 5, 1];
      Save_From : aliased constant Geometry := [1, 0, 0];
      Saved : aliased constant Geometry := [7, 5, 1];

      --  Each step finishes, so the order also holds on out-of-order queues.
      procedure Step (Code : CL.Int; Label : String) is
      begin
         Require (Code, Label);
         Require (CL.Finish (Q), Label & " finish");
      end Step;
   begin
      Step (CL.Enqueue_Write_Image (Q, First, CL.True_Value, Zero (1)'Access, All_A (1)'Access, 0, 0,
                                    First_Host'Address, 0, null, null), "write first");
      Step (CL.Enqueue_Write_Image (Q, Second, CL.True_Value, Zero (1)'Access, All_B (1)'Access, 0, 0,
                                    Second_Host'Address, 0, null, null), "write second");
      Step (CL.Enqueue_Write_Buffer (Q, Source, CL.True_Value, 0, Data'Length, Source_Host'Address,
                                     0, null, null), "write source");
      Step (CL.Enqueue_Write_Buffer (Q, Destination, CL.True_Value, 0, CL.Size_T (Final_Length), Final'Address,
                                     0, null, null), "write destination");
      Step (CL.Enqueue_Copy_Buffer_To_Image (Q, Source, First, 5, One_One (1)'Access, Loaded (1)'Access,
                                             0, null, null), "buffer to image");
      Step (CL.Enqueue_Fill_Image
              (Q, First,
               (if Kind in I.R_Unsigned_Int8 | I.RGBA_Unsigned_Int8 then Words'Address else Reals'Address),
               Fill_At (1)'Access, Filled (1)'Access, 0, null, null), "fill");
      Step (CL.Enqueue_Copy_Image (Q, First, Second, Copy_From (1)'Access, Zero (1)'Access, Copied (1)'Access,
                                   0, null, null), "copy");
      Step (CL.Enqueue_Copy_Image_To_Buffer (Q, Second, Destination, Save_From (1)'Access, Saved (1)'Access,
                                             3, 0, null, null), "image to buffer");
      Step (CL.Enqueue_Read_Buffer (Q, Destination, CL.True_Value, 0, CL.Size_T (Final_Length), Final'Address,
                                    0, null, null), "read");
      Require (CL.Release_Mem_Object (First), "release first");
      Require (CL.Release_Mem_Object (Second), "release second");
      Require (CL.Release_Mem_Object (Source), "release source");
      Require (CL.Release_Mem_Object (Destination), "release destination");
      return Final;
   end Run;
end Raw_Graph;
