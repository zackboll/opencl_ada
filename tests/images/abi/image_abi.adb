--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with Interfaces.C;
with OpenCL.Images.Operations;
with OpenCL.Raw;
with System;
with System.Storage_Elements;

procedure Image_ABI is
   package CL renames OpenCL.Raw;
   package C renames Interfaces.C;
   package Ops renames OpenCL.Images.Operations;
   use type System.Address, CL.Event, CL.Int, CL.Mem, CL.Size_T, CL.UInt, CL.Channel_Order, CL.Channel_Type, CL.Mem_Flags, CL.Float;

   type Unsigneds is array (Positive range <>) of aliased C.unsigned with Convention => C;
   type Orders is array (Positive range <>) of aliased CL.Channel_Order with Convention => C;
   type Types is array (Positive range <>) of aliased CL.Channel_Type with Convention => C;
   type Kinds is array (Positive range <>) of aliased CL.Mem_Object_Type with Convention => C;
   type Infos is array (Positive range <>) of aliased CL.Image_Info with Convention => C;
   type Devices is array (Positive range <>) of aliased CL.Device_Info with Convention => C;
   type Errors is array (Positive range <>) of aliased CL.Int with Convention => C;
   type Format_Array is array (Positive range <>) of aliased CL.Image_Format with Convention => C;
   type Geometry is array (1 .. 3) of aliased CL.Size_T with Convention => C;

   procedure Format_Layout (Bits, Align, Order_Offset, Type_Offset, Order_Bits, Type_Bits, Stride, Array_Align :
                              C.unsigned)
     with Import, Convention => C, External_Name => "image_format_layout";
   procedure Desc_Layout (Bits, Align : C.unsigned; Offsets, Widths : access constant C.unsigned)
     with Import, Convention => C, External_Name => "image_desc_layout";
   procedure Scalars (OB, OA, TB, TA, IB, IA : C.unsigned)
     with Import, Convention => C, External_Name => "image_scalars";
   procedure Constants (O : access constant CL.Channel_Order; T : access constant CL.Channel_Type;
                        K : access constant CL.Mem_Object_Type; I : access constant CL.Image_Info;
                        D : access constant CL.Device_Info; E : access constant CL.Int;
                        Read, Write : CL.Command_Type)
     with Import, Convention => C, External_Name => "image_constants";
   function Context return CL.Context with Import, Convention => C, External_Name => "image_context";
   function Queue return CL.Command_Queue with Import, Convention => C, External_Name => "image_queue";
   function Object (Which : C.unsigned) return CL.Mem
     with Import, Convention => C, External_Name => "image_object";
   function Event (Which : C.unsigned) return CL.Event
     with Import, Convention => C, External_Name => "image_event";
   procedure Addresses (Input, Output_Host : System.Address; Waits : access constant CL.Event;
                        Output : access CL.Event; Status : access CL.Int; Count : access CL.UInt;
                        Formats : access CL.Image_Format; Origin, Region : access constant CL.Size_T)
     with Import, Convention => C, External_Name => "image_addresses";
   procedure Done with Import, Convention => C, External_Name => "image_done";
   --  OPENCL-018 copy and fill probes.
   procedure Color_Layout (Unsigned_Bits, Unsigned_Align : C.unsigned; Unsigned_Offsets : access constant C.unsigned;
                           Float_Bits, Float_Align : C.unsigned; Float_Offsets : access constant C.unsigned)
     with Import, Convention => C, External_Name => "image_color_layout";
   procedure Operation_Constants (Mismatch, Overlap, Misaligned : CL.Int;
                                  Copy, To_Buffer, From_Buffer, Fill : CL.Command_Type)
     with Import, Convention => C, External_Name => "image_operation_constants";
   procedure Operation_Addresses (Destination : access constant CL.Size_T; Float_Value, Unsigned_Value : System.Address)
     with Import, Convention => C, External_Name => "image_operation_addresses";
   function Operation_Object (Which : C.unsigned) return CL.Mem
     with Import, Convention => C, External_Name => "image_operation_object";

   Large : constant CL.Size_T := CL.Size_T'Last / 4 + 1;
   High : constant CL.Mem_Flags := CL.Mem_Flags'Last / 4 + 1;
   Sample : constant CL.Image_Desc := (Image_Type => 0, Mem_Object => CL.Null_Mem, Num_Mip_Levels | Num_Samples => 0,
                                       others => 0);
   Pair : constant Format_Array (1 .. 2) := [others => (Image_Channel_Order => 0, Image_Channel_Data_Type => 0)];
   Waits : constant array (1 .. 2) of aliased CL.Event := [Event (0), Event (1)];
   Output : aliased CL.Event := CL.Null_Event;
   Status : aliased CL.Int := CL.Int'First;
   Count : aliased CL.UInt := 0;
   Listed : Format_Array (1 .. 3) := [others => (Image_Channel_Order => 0, Image_Channel_Data_Type => 0)];
   Origin : aliased constant Geometry := [Large + 41, Large + 42, Large + 43];
   Region : aliased constant Geometry := [Large + 44, Large + 45, Large + 46];
   Source : aliased constant Unsigneds := [1, 2, 3];
   Target : aliased Unsigneds := [0, 0, 0, 0, 0, 0, 0, 0];
   Created : CL.Mem;
   Destination : aliased constant Geometry := [Large + 51, Large + 52, Large + 53];
   Float_Fill : aliased constant Ops.Float_Color := [0.125, -2.5, 1_048_576.0, 0.75];
   Unsigned_Fill : aliased constant Ops.Unsigned_Color :=
     [16#8000_0001#, 16#9000_0002#, 16#A000_0003#, 16#FFFF_FFFE#];
   Element : aliased CL.Size_T := 0;
   Written : aliased CL.Size_T := 0;
begin
   Format_Layout (CL.Image_Format'Size, CL.Image_Format'Alignment,
                  C.unsigned (Pair (1).Image_Channel_Order'Position),
                  C.unsigned (Pair (1).Image_Channel_Data_Type'Position),
                  C.unsigned (Pair (1).Image_Channel_Order'Size), C.unsigned (Pair (1).Image_Channel_Data_Type'Size),
                  C.unsigned (Format_Array'Component_Size), C.unsigned (Format_Array'Alignment));
   declare
      Offsets : aliased constant Unsigneds :=
        [C.unsigned (Sample.Image_Type'Position), C.unsigned (Sample.Image_Width'Position),
         C.unsigned (Sample.Image_Height'Position), C.unsigned (Sample.Image_Depth'Position),
         C.unsigned (Sample.Image_Array_Size'Position), C.unsigned (Sample.Image_Row_Pitch'Position),
         C.unsigned (Sample.Image_Slice_Pitch'Position), C.unsigned (Sample.Num_Mip_Levels'Position),
         C.unsigned (Sample.Num_Samples'Position), C.unsigned (Sample.Mem_Object'Position)];
      Widths : aliased constant Unsigneds :=
        [C.unsigned (Sample.Image_Type'Size), C.unsigned (Sample.Image_Width'Size),
         C.unsigned (Sample.Image_Height'Size), C.unsigned (Sample.Image_Depth'Size),
         C.unsigned (Sample.Image_Array_Size'Size), C.unsigned (Sample.Image_Row_Pitch'Size),
         C.unsigned (Sample.Image_Slice_Pitch'Size), C.unsigned (Sample.Num_Mip_Levels'Size),
         C.unsigned (Sample.Num_Samples'Size), C.unsigned (Sample.Mem_Object'Size)];
   begin
      Desc_Layout (CL.Image_Desc'Size, CL.Image_Desc'Alignment, Offsets (1)'Access, Widths (1)'Access);
   end;
   Scalars (CL.Channel_Order'Size, CL.Channel_Order'Alignment, CL.Channel_Type'Size, CL.Channel_Type'Alignment,
            CL.Image_Info'Size, CL.Image_Info'Alignment);
   declare
      O : aliased constant Orders := [CL.Order_R, CL.Order_A, CL.Order_RG, CL.Order_RA, CL.Order_RGB, CL.Order_RGBA,
                                      CL.Order_BGRA, CL.Order_ARGB, CL.Order_Intensity, CL.Order_Luminance,
                                      CL.Order_Rx, CL.Order_RGx, CL.Order_RGBx];
      T : aliased constant Types := [CL.Snorm_Int8, CL.Snorm_Int16, CL.Unorm_Int8, CL.Unorm_Int16,
                                     CL.Unorm_Short_565, CL.Unorm_Short_555, CL.Unorm_Int_101010, CL.Signed_Int8,
                                     CL.Signed_Int16, CL.Signed_Int32, CL.Unsigned_Int8, CL.Unsigned_Int16,
                                     CL.Unsigned_Int32, CL.Half_Float, CL.Float_Channel];
      K : aliased constant Kinds := [CL.Mem_Object_Image2D, CL.Mem_Object_Image3D, CL.Mem_Object_Image2D_Array,
                                     CL.Mem_Object_Image1D, CL.Mem_Object_Image1D_Array,
                                     CL.Mem_Object_Image1D_Buffer];
      I : aliased constant Infos := [CL.Image_Format_Info, CL.Image_Element_Size, CL.Image_Row_Pitch,
                                     CL.Image_Slice_Pitch, CL.Image_Width, CL.Image_Height, CL.Image_Depth,
                                     CL.Image_Array_Size, CL.Image_Buffer, CL.Image_Num_Mip_Levels,
                                     CL.Image_Num_Samples];
      D : aliased constant Devices := [CL.Device_Image_Support, CL.Device_Image2D_Max_Width,
                                       CL.Device_Image2D_Max_Height, CL.Device_Image3D_Max_Width,
                                       CL.Device_Image3D_Max_Height, CL.Device_Image3D_Max_Depth,
                                       CL.Device_Image_Max_Buffer_Size, CL.Device_Image_Max_Array_Size,
                                       CL.Device_Max_Read_Image_Args, CL.Device_Max_Write_Image_Args];
      E : aliased constant Errors := [CL.Image_Format_Not_Supported, CL.Invalid_Image_Format_Descriptor,
                                      CL.Invalid_Image_Size, CL.Invalid_Image_Descriptor];
   begin
      Constants (O (1)'Access, T (1)'Access, K (1)'Access, I (1)'Access, D (1)'Access, E (1)'Access,
                 CL.Command_Read_Image, CL.Command_Write_Image);
   end;
   Addresses (Source (1)'Address, Target (1)'Address, Waits (1)'Access, Output'Access, Status'Access, Count'Access,
              Listed (1)'Unchecked_Access, Origin (1)'Access, Region (1)'Access);

   --  clCreateImage: every descriptor field distinct, full width, nonzero.
   declare
      Format : aliased constant CL.Image_Format :=
        (Image_Channel_Order => CL.Order_RGBA, Image_Channel_Data_Type => CL.Float_Channel);
      Desc : aliased constant CL.Image_Desc :=
        (Image_Type => CL.Mem_Object_Image2D, Image_Width => Large + 1, Image_Height => Large + 2,
         Image_Depth => Large + 3, Image_Array_Size => Large + 4, Image_Row_Pitch => Large + 5,
         Image_Slice_Pitch => Large + 6, Num_Mip_Levels => CL.UInt'Last - 8, Num_Samples => CL.UInt'Last - 7,
         Mem_Object => Object (1));
   begin
      Created := CL.Create_Image (On_Context => Context, Flags => High or CL.Mem_Read_Only,
                                  Format => Format'Access, Descriptor => Desc'Access,
                                  Host_Ptr => Target (1)'Address, Errcode_Ret => Status'Access);
      pragma Assert (Created = Object (0) and then Status = CL.Success, "image handle/status return");
      Status := CL.Int'First;
      pragma Assert (CL.Create_Image (Context, 0, Format'Access, Desc'Access, System.Null_Address, Status'Access) =
                     CL.Null_Mem and then Status = CL.Invalid_Image_Descriptor, "create failure status");
   end;

   --  Legacy constructors: distinct width, height, depth and pitch values.
   declare
      Format_2D : aliased constant CL.Image_Format :=
        (Image_Channel_Order => CL.Order_R, Image_Channel_Data_Type => CL.Unsigned_Int8);
      Format_3D : aliased constant CL.Image_Format :=
        (Image_Channel_Order => CL.Order_BGRA, Image_Channel_Data_Type => CL.Unorm_Int8);
   begin
      Status := CL.Int'First;
      pragma Assert (CL.Create_Image_2D (On_Context => Context, Flags => CL.Mem_Write_Only, Format => Format_2D'Access,
                                         Image_Width => Large + 11, Image_Height => Large + 12,
                                         Image_Row_Pitch => Large + 13, Host_Ptr => Target (1)'Address,
                                         Errcode_Ret => Status'Access) = Object (2)
                     and then Status = CL.Success, "legacy 2D handle/status return");
      pragma Assert (CL.Create_Image_3D (On_Context => Context, Flags => CL.Mem_Read_Write, Format => Format_3D'Access,
                                         Image_Width => Large + 21, Image_Height => Large + 22,
                                         Image_Depth => Large + 23, Image_Row_Pitch => Large + 24,
                                         Image_Slice_Pitch => Large + 25, Host_Ptr => System.Null_Address,
                                         Errcode_Ret => null) = Object (3), "legacy 3D handle return");
   end;

   --  Supported formats: count query, array storage, and a failure status.
   Count := 0;
   pragma Assert (CL.Get_Supported_Image_Formats (On_Context => Context, Flags => High or CL.Mem_Write_Only,
                                                  Image_Type => CL.Mem_Object_Image1D_Array, Num_Entries => 0,
                                                  Image_Formats => null, Num_Image_Formats => Count'Access) =
                  CL.Success and then Count = CL.UInt'Last - 12, "full-width format count");
   pragma Assert (CL.Get_Supported_Image_Formats (Context, CL.Mem_Read_Only, CL.Mem_Object_Image2D, 3,
                                                  Listed (1)'Unchecked_Access, Count'Access) = CL.Success
                  and then Count = 3, "format list status/count");
   for N in Listed'Range loop
      pragma Assert (Listed (N).Image_Channel_Order = 16#8000_0000# + CL.Channel_Order (N)
                     and then Listed (N).Image_Channel_Data_Type = 16#9000_0000# + CL.Channel_Type (N),
                     "format array element order and representation");
   end loop;
   pragma Assert (CL.Get_Supported_Image_Formats (Context, 0, 0, 0, null, null) = CL.Invalid_Context,
                  "signed format query status");

   --  Image information: full-width capacity, value and written size.
   pragma Assert (CL.Get_Image_Info (Item => Created, Param_Name => CL.Image_Element_Size,
                                     Param_Value_Size => Large + 31, Param_Value => Target (1)'Address,
                                     Param_Value_Size_Ret => Written'Access) = CL.Success, "image info status");
   declare
      Value : CL.Size_T with Import, Address => Target (1)'Address;
   begin
      Element := Value;
   end;
   pragma Assert (Element = Large + 32 and then Written = Large + 33, "full-width image info value and size");

   --  Rectangular transfers: forwarded origin/region pointers and full-width pitches.
   pragma Assert (CL.Enqueue_Read_Image (Item => Queue, Image => Created, Blocking_Read => CL.False_Value,
                                         Origin => Origin (1)'Access, Region => Region (1)'Access,
                                         Row_Pitch => Large + 47, Slice_Pitch => Large + 48,
                                         Ptr => Target (1)'Address, Num_Events_In_Wait_List => 2,
                                         Event_Wait_List => Waits (1)'Access, Event_Ret => Output'Access) =
                  CL.Exec_Status_Error_For_Events_In_Wait_List, "read image status return");
   pragma Assert (Output = Event (2), "read image writable output event");
   pragma Assert (CL.Enqueue_Write_Image (Item => Queue, Image => Created, Blocking_Write => CL.True_Value,
                                          Origin => Origin (1)'Access, Region => Region (1)'Access,
                                          Input_Row_Pitch => Large + 49, Input_Slice_Pitch => Large + 50,
                                          Ptr => Source (1)'Address, Num_Events_In_Wait_List => 0,
                                          Event_Wait_List => null, Event_Ret => null) = CL.Invalid_Image_Size,
                  "write image status return");

   --  OPENCL-018: component offsets of both fill colors and the new constants.
   declare
      function Offset (Component, Start : System.Address) return C.unsigned is
        (C.unsigned (System.Storage_Elements."-" (Component, Start)));
      Unsigned_Offsets : aliased constant Unsigneds :=
        [for K in 1 .. 4 =>
           Offset (Unsigned_Fill (Ops.Color_Channel'Val (K - 1))'Address, Unsigned_Fill'Address)];
      Float_Offsets : aliased constant Unsigneds :=
        [for K in 1 .. 4 =>
           Offset (Float_Fill (Ops.Color_Channel'Val (K - 1))'Address, Float_Fill'Address)];
   begin
      Color_Layout (Ops.Unsigned_Color'Size, Ops.Unsigned_Color'Alignment, Unsigned_Offsets (1)'Access,
                    Ops.Float_Color'Size, Ops.Float_Color'Alignment, Float_Offsets (1)'Access);
   end;
   Operation_Constants (CL.Image_Format_Mismatch, CL.Mem_Copy_Overlap, CL.Misaligned_Sub_Buffer_Offset,
                        CL.Command_Copy_Image, CL.Command_Copy_Image_To_Buffer, CL.Command_Copy_Buffer_To_Image,
                        CL.Command_Fill_Image);
   Operation_Addresses (Destination (1)'Access, Float_Fill'Address, Unsigned_Fill'Address);

   --  Copies and fills: distinct handles, origins, region and byte offsets.
   Output := CL.Null_Event;
   pragma Assert (CL.Enqueue_Copy_Image (Item => Queue, Src_Image => Created, Dst_Image => Operation_Object (0),
                                         Src_Origin => Origin (1)'Access, Dst_Origin => Destination (1)'Access,
                                         Region => Region (1)'Access, Num_Events_In_Wait_List => 2,
                                         Event_Wait_List => Waits (1)'Access, Event_Ret => Output'Access) =
                  CL.Mem_Copy_Overlap and then Output = Event (2), "copy image status/event");
   Output := CL.Null_Event;
   pragma Assert (CL.Enqueue_Copy_Image_To_Buffer
                    (Item => Queue, Src_Image => Created, Dst_Buffer => Operation_Object (1),
                     Src_Origin => Origin (1)'Access, Region => Region (1)'Access, Dst_Offset => Large + 61,
                     Num_Events_In_Wait_List => 2, Event_Wait_List => Waits (1)'Access, Event_Ret => Output'Access) =
                  CL.Misaligned_Sub_Buffer_Offset and then Output = Event (2), "copy to buffer status/event");
   pragma Assert (CL.Enqueue_Copy_Buffer_To_Image
                    (Item => Queue, Src_Buffer => Operation_Object (1), Dst_Image => Operation_Object (0),
                     Src_Offset => Large + 62, Dst_Origin => Destination (1)'Access, Region => Region (1)'Access,
                     Num_Events_In_Wait_List => 0, Event_Wait_List => null, Event_Ret => null) =
                  CL.Image_Format_Mismatch, "copy from buffer status");
   Output := CL.Null_Event;
   pragma Assert (CL.Enqueue_Fill_Image (Item => Queue, Image => Operation_Object (0),
                                         Fill_Color => Float_Fill'Address, Origin => Origin (1)'Access,
                                         Region => Region (1)'Access, Num_Events_In_Wait_List => 2,
                                         Event_Wait_List => Waits (1)'Access, Event_Ret => Output'Access) =
                  CL.Success and then Output = Event (2), "float fill status/event");
   pragma Assert (CL.Enqueue_Fill_Image (Item => Queue, Image => Operation_Object (0),
                                         Fill_Color => Unsigned_Fill'Address, Origin => Origin (1)'Access,
                                         Region => Region (1)'Access, Num_Events_In_Wait_List => 0,
                                         Event_Wait_List => null, Event_Ret => null) =
                  CL.Image_Format_Not_Supported, "unsigned fill status");
   Done;
   Ada.Text_IO.Put_Line
     ("PASS: image ABI: 7 layout/constant probes and 15 wrapped calls across all eleven symbols");
end Image_ABI;
