--  SPDX-License-Identifier: Apache-2.0

with Interfaces;
with Interfaces.C;
with OpenCL.Raw;
with OpenCL.Versions;
with System;
with System.Storage_Elements;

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
      Word'Mod (CL.Platform_Not_Found_KHR),
      Word (CL.Platform_Numeric_Version), Word (CL.Platform_Numeric_Version_KHR),
      Word (CL.Platform_Extensions_With_Version), Word (CL.Platform_Extensions_With_Version_KHR),
      Word (CL.Device_Numeric_Version), Word (CL.Device_Numeric_Version_KHR),
      Word (CL.Device_Extensions_With_Version), Word (CL.Device_Extensions_With_Version_KHR),
      Word (CL.Device_Compiler_Available), Word (CL.Device_OpenCL_C_Version),
      Word (CL.Device_OpenCL_C_Numeric_Version_KHR), Word (CL.Device_OpenCL_C_All_Versions),
      Word (CL.Device_OpenCL_C_Features), Word (CL.Name_Version_Max_Name_Size),
      Word (CL.Name_Version_Max_Name_Size_KHR), Word (CL.Version_Major_Bits),
      Word (CL.Version_Minor_Bits), Word (CL.Version_Patch_Bits),
      Word (CL.Version_Major_Bits_KHR), Word (CL.Version_Minor_Bits_KHR), Word (CL.Version_Patch_Bits_KHR)];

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

   procedure Check_Versioning is
      package V renames OpenCL.Versions;
      use System.Storage_Elements;
      function Record_Layout (KHR : C.int; Bytes, Alignment, Ver, Name, Extent, Stride : C.size_t)
                              return C.int
        with Import, Convention => C, External_Name => "opencl_version_record_layout";
      function Decode (Packed : CL.Version_Number; Major, Minor, Patch : C.unsigned) return C.int
        with Import, Convention => C, External_Name => "opencl_version_decode";
      procedure Core_Layout is new Check_Layout (CL.Version_Number);
      procedure KHR_Layout is new Check_Layout (CL.Version_Number_KHR);
      Core : array (1 .. 2) of aliased CL.Name_Version;
      KHR : array (1 .. 2) of aliased CL.Name_Version_KHR;
      Cases : constant array (Positive range <>) of CL.Version_Number :=
        [0, 1, 16#FFF#, 16#1000#, 16#3F_FFFF#, 16#40_0000#, 16#8000_0000#, 16#FFFF_FFFF#];
   begin
      Core_Layout (15, "cl_version");
      KHR_Layout (16, "cl_version_khr");
      Check (Record_Layout (0, C.size_t (CL.Name_Version'Object_Size / System.Storage_Unit), CL.Name_Version'Alignment,
                           Core (1).Version'Position, Core (1).Name'Position,
                           C.size_t (Core (1).Name'Size / System.Storage_Unit),
                           C.size_t (Core (2)'Address - Core (1)'Address)) = 1, "cl_name_version record layout/stride");
      Check (Record_Layout (1, C.size_t (CL.Name_Version_KHR'Object_Size / System.Storage_Unit), CL.Name_Version_KHR'Alignment,
                           KHR (1).Version'Position, KHR (1).Name'Position,
                           C.size_t (KHR (1).Name'Size / System.Storage_Unit),
                           C.size_t (KHR (2)'Address - KHR (1)'Address)) = 1, "cl_name_version_khr record layout/stride");
      for Word_Value of Cases loop
         declare
            Fields : constant V.Version_Triple := V.Decode (Word_Value);
         begin
            Check (Decode (Word_Value, C.unsigned (Fields.Major), C.unsigned (Fields.Minor),
                           C.unsigned (Fields.Patch)) = 1, "packed version fields differ from pinned C macros");
         end;
      end loop;
   end Check_Versioning;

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
   Check_Versioning;
end Info_ABI;