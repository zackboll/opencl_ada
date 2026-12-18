--  SPDX-License-Identifier: Apache-2.0

with Interfaces;
with Interfaces.C;
with OpenCL.Raw;
with System;

procedure Info_ABI is
   package CL renames OpenCL.Raw;
   package C renames Interfaces.C;
   subtype Word is Interfaces.Unsigned_64;
   use type Word, C.int, CL.Int, CL.Long, CL.Size_T, CL.ULong;
   pragma Compile_Time_Error (System.Storage_Unit /= 8, "eight-bit Ada storage units required");

   procedure Check (Condition : Boolean; Message : String) is
   begin
      if not Condition then
         raise Program_Error with Message;
      end if;
   end Check;

   function Layout
     (Index : C.unsigned; Bits, Object_Bits, Alignment : C.size_t;
      Signed : C.int; First, Last : Word) return C.int
     with Import, Convention => C, External_Name => "opencl_info_layout";
   function Constant_Matches (Index : C.unsigned; Value : Word) return C.int
     with Import, Convention => C, External_Name => "opencl_info_constant";
   function Scalars (Signed_Wide : CL.Long; Unsigned_Wide : CL.ULong;
                     Flag : CL.Bool) return C.int
     with Import, Convention => C, External_Name => "opencl_info_scalars";

   generic
      type T is (<>);
   procedure Check_Layout (Index : C.unsigned; Name : String);

   procedure Check_Layout (Index : C.unsigned; Name : String) is
   begin
      Check (Layout (Index, T'Size, T'Object_Size, T'Alignment,
                     Boolean'Pos (T'Pos (T'First) < 0),
                     Word'Mod (T'Pos (T'First)), Word'Mod (T'Pos (T'Last))) = 1,
             Name & " layout/range differs from pinned C headers");
   end Check_Layout;

   procedure Char_Layout is new Check_Layout (CL.Char);
   procedure UChar_Layout is new Check_Layout (CL.UChar);
   procedure Short_Layout is new Check_Layout (CL.Short);
   procedure UShort_Layout is new Check_Layout (CL.UShort);
   procedure Int_Layout is new Check_Layout (CL.Int);
   procedure UInt_Layout is new Check_Layout (CL.UInt);
   procedure Long_Layout is new Check_Layout (CL.Long);
   procedure ULong_Layout is new Check_Layout (CL.ULong);
   procedure Bool_Layout is new Check_Layout (CL.Bool);
   procedure Bitfield_Layout is new Check_Layout (CL.Bitfield);
   procedure Mask_Layout is new Check_Layout (CL.Device_Type);
   procedure Platform_Selector_Layout is new Check_Layout (CL.Platform_Info);
   procedure Device_Selector_Layout is new Check_Layout (CL.Device_Info);
   procedure Size_Layout is new Check_Layout (CL.Size_T);

   --  These overloads cease to be legal if two selectors collapse to one
   --  Ada type (or to UInt). C's compatible typedefs cannot test this.
   function Selector_Identity (X : CL.Platform_Info) return Word is (Word (X));
   function Selector_Identity (X : CL.Device_Info) return Word is (Word (X));
   function Selector_Identity (X : CL.UInt) return Word is (Word (X));

   Expected : constant array (C.unsigned range <>) of Word :=
     [Selector_Identity (CL.Platform_Profile), Word (CL.Platform_Version),
      Word (CL.Platform_Name), Word (CL.Platform_Vendor), Word (CL.Platform_Extensions),
      Selector_Identity (CL.Device_Type_Info), Word (CL.Device_Vendor_ID),
      Word (CL.Device_Max_Compute_Units), Word (CL.Device_Max_Work_Item_Dimensions),
      Word (CL.Device_Max_Work_Group_Size), Word (CL.Device_Max_Work_Item_Sizes),
      Word (CL.Device_Global_Mem_Size), Word (CL.Device_Available), Word (CL.Device_Name),
      Word (CL.Device_Vendor), Word (CL.Driver_Version), Word (CL.Device_Profile),
      Word (CL.Device_Version), Word (CL.Device_Extensions), Word (CL.Device_Type_Default),
      Word (CL.Device_Type_CPU), Word (CL.Device_Type_GPU),
      Word (CL.Device_Type_Accelerator), Word (CL.Device_Type_Custom),
      Word (CL.Device_Type_All), Word (CL.False_Value), Word (CL.True_Value),
      Word'Mod (CL.Success), Word'Mod (CL.Device_Not_Found), Word'Mod (CL.Invalid_Value),
      Word'Mod (CL.Invalid_Platform), Word'Mod (CL.Invalid_Device),
      Word'Mod (CL.Platform_Not_Found_KHR)];

   procedure Check_Imports is
      function Begin_Probe
        (Value : System.Address; Written : access CL.Size_T; Device : access CL.Device_ID)
         return CL.Platform_ID
        with Import, Convention => C, External_Name => "opencl_info_begin";
      procedure End_Probe with Import, Convention => C, External_Name => "opencl_info_end";

      Platform_Size : constant CL.Size_T := CL.Size_T'Mod (16#C0FF_EE65_4321_9870#);
      Device_Size   : constant CL.Size_T := CL.Size_T'Mod (16#FEDC_BA87_6543_2019#);
      Output_Mask   : constant CL.Size_T := CL.Size_T'Mod (16#FF55_1122_3344_5566#);
      Payload : aliased CL.ULong := 0;
      Written : aliased CL.Size_T := 0;
      Device  : aliased CL.Device_ID := CL.Null_Device;
      Platform : constant CL.Platform_ID := Begin_Probe (Payload'Address, Written'Access, Device'Access);
      Platform_Selector : constant CL.Platform_Info := 16#CDEF_9801#;
      Device_Selector : constant CL.Device_Info := 16#8765_ABCD#;
   begin
      Check (CL.Get_Platform_Info
               (Platform => Platform, Param_Name => Platform_Selector,
                Param_Value_Size => Platform_Size, Param_Value => Payload'Address,
                Param_Value_Size_Ret => Written'Access) = -16#6123_4567#,
             "clGetPlatformInfo import disagrees with the C signature");
      Check (Word'Mod (Payload) = 16#87AB_CDEF_7654_3210# and then Written = (Platform_Size xor Output_Mask),
             "clGetPlatformInfo did not update both outputs");
      Check (CL.Get_Platform_Info
               (Platform => Platform, Param_Name => Platform_Selector, Param_Value_Size => 0,
                Param_Value => System.Null_Address, Param_Value_Size_Ret => null) = -16#6123_4567#,
             "clGetPlatformInfo null output pointers");
      Check (CL.Get_Device_Info
               (Device => Device, Param_Name => Device_Selector,
                Param_Value_Size => Device_Size, Param_Value => Payload'Address,
                Param_Value_Size_Ret => Written'Access) = -16#7165_4321#,
             "clGetDeviceInfo import disagrees with the C signature");
      Check (Word'Mod (Payload) = 16#BADC_AB1E_0123_4567# and then Written = (Device_Size xor Output_Mask),
             "clGetDeviceInfo did not update both outputs");
      Check (CL.Get_Device_Info
               (Device => Device, Param_Name => Device_Selector, Param_Value_Size => 0,
                Param_Value => System.Null_Address, Param_Value_Size_Ret => null) = -16#7165_4321#,
             "clGetDeviceInfo null output pointers");
      End_Probe;
   end Check_Imports;

begin
   Check (Constant_Matches (27, Selector_Identity (CL.UInt'(0))) = 1, "UInt selector identity control");
   Char_Layout (0, "cl_char");
   UChar_Layout (1, "cl_uchar");
   Short_Layout (2, "cl_short");
   UShort_Layout (3, "cl_ushort");
   Int_Layout (4, "cl_int");
   UInt_Layout (5, "cl_uint");
   Long_Layout (6, "cl_long");
   ULong_Layout (7, "cl_ulong");
   Bool_Layout (8, "cl_bool");
   Bitfield_Layout (9, "cl_bitfield");
   Mask_Layout (10, "cl_device_type");
   Platform_Selector_Layout (11, "cl_platform_info");
   Device_Selector_Layout (12, "cl_device_info");
   Size_Layout (13, "size_t");
   Check (Layout (14, System.Address'Size, System.Address'Object_Size,
                  System.Address'Alignment, 0, 0, 0) = 1, "void * layout");
   for Index in Expected'Range loop
      Check (Constant_Matches (Index, Expected (Index)) = 1,
             "discovery constant differs from C at index" & Index'Image);
   end loop;
   Check (Scalars (-16#0123_4567_89AB_CDEF#, CL.ULong'Last - 16#0123_4567_89AB_CDEF#,
                   CL.Bool'Mod (16#C0AB_CDEF#)) = 1, "cl_long/cl_ulong/cl_bool call ABI");
   Check_Imports;
end Info_ABI;