--  SPDX-License-Identifier: Apache-2.0
--  Report Ada layouts and call each generated OPENCL-019 import; C decides.
with Ada.Text_IO;
with Interfaces.C;
with OpenCL.Raw;
with System;

procedure Sampler_ABI is
   package C renames Interfaces.C;
   package CL renames OpenCL.Raw;
   use type CL.Int, CL.Bool, CL.Addressing_Mode, CL.Filter_Mode, CL.Size_T, CL.Sampler, CL.UInt;

   function Context_Identity (N : C.unsigned) return CL.Context
     with Import, Convention => C, External_Name => "abi_identity";
   function Sampler_Identity (N : C.unsigned) return CL.Sampler
     with Import, Convention => C, External_Name => "abi_identity";
   function Kernel_Identity (N : C.unsigned) return CL.Kernel
     with Import, Convention => C, External_Name => "abi_identity";
   function Mem_Identity (N : C.unsigned) return CL.Mem
     with Import, Convention => C, External_Name => "abi_identity";
   procedure Layout (Which, Size, Alignment : C.unsigned) with Import, Convention => C, External_Name => "abi_layout";
   procedure Signedness (Status, Boolean_Type, Mode, Filter : C.int)
     with Import, Convention => C, External_Name => "abi_signedness";
   procedure Constant_Value (Which : C.unsigned; Value : C.long_long)
     with Import, Convention => C, External_Name => "abi_constant";
   procedure Null_Value (Item : access constant CL.Sampler) with Import, Convention => C, External_Name => "abi_null";
   procedure Complete with Import, Convention => C, External_Name => "abi_complete";

   Large : constant CL.Size_T := 16#F123_4567_89AB_CDEF#;
   Context : constant CL.Context := Context_Identity (1);
   Sampler : constant CL.Sampler := Sampler_Identity (2);
   Kernel : constant CL.Kernel := Kernel_Identity (3);
   Image : aliased constant CL.Mem := Mem_Identity (4);
   Null_Image : aliased constant CL.Mem := CL.Null_Mem;
   Sampler_Storage : aliased constant CL.Sampler := Sampler;
   Null_Storage : aliased constant CL.Sampler := CL.Null_Sampler;
   Status : aliased CL.Int := 0;
   Value : aliased CL.Filter_Mode := 0;
   Written : aliased CL.Size_T := 0;
   Base : constant CL.UInt := 16#8000_0000#;

   procedure Check (Valid : Boolean; Label : String) is
   begin
      if not Valid then
         raise Program_Error with "sampler ABI " & Label;
      end if;
   end Check;
begin
   Layout (0, CL.Sampler'Size, CL.Sampler'Alignment);
   Layout (1, CL.Bool'Size, CL.Bool'Alignment);
   Layout (2, CL.Addressing_Mode'Size, CL.Addressing_Mode'Alignment);
   Layout (3, CL.Filter_Mode'Size, CL.Filter_Mode'Alignment);
   Layout (4, CL.Sampler_Info'Size, CL.Sampler_Info'Alignment);
   Layout (5, CL.Int'Size, CL.Int'Alignment);
   Layout (6, CL.Mem'Size, CL.Mem'Alignment);
   Layout (7, CL.UInt'Size, CL.UInt'Alignment);
   Layout (8, CL.Context'Size, CL.Context'Alignment);
   Signedness (Boolean'Pos (CL.Int'First < 0), Boolean'Pos (CL.Bool'First < 0),
               Boolean'Pos (CL.Addressing_Mode'First < 0), Boolean'Pos (CL.Filter_Mode'First < 0));
   Constant_Value (0, C.long_long (CL.False_Value));
   Constant_Value (1, C.long_long (CL.True_Value));
   Constant_Value (2, C.long_long (CL.Invalid_Sampler));
   Constant_Value (3, C.long_long (CL.Address_None));
   Constant_Value (4, C.long_long (CL.Address_Clamp_To_Edge));
   Constant_Value (5, C.long_long (CL.Address_Clamp));
   Constant_Value (6, C.long_long (CL.Address_Repeat));
   Constant_Value (7, C.long_long (CL.Address_Mirrored_Repeat));
   Constant_Value (8, C.long_long (CL.Filter_Nearest));
   Constant_Value (9, C.long_long (CL.Filter_Linear));
   Constant_Value (10, C.long_long (CL.Sampler_Reference_Count));
   Constant_Value (11, C.long_long (CL.Sampler_Context));
   Constant_Value (12, C.long_long (CL.Sampler_Normalized_Coords));
   Constant_Value (13, C.long_long (CL.Sampler_Addressing_Mode));
   Constant_Value (14, C.long_long (CL.Sampler_Filter_Mode));
   Null_Value (Null_Storage'Access);

   Check (CL.Create_Sampler (Context, CL.True_Value, CL.Address_Mirrored_Repeat, CL.Filter_Linear,
                             Status'Access) = Sampler and then Status = CL.Invalid_Sampler, "create result");
   Check (CL.Create_Sampler (Context, CL.False_Value, CL.Address_None, CL.Filter_Nearest, null) = Sampler,
          "create without status");
   Check (CL.Retain_Sampler (Sampler) = CL.Out_Of_Resources, "retain status");
   Check (CL.Release_Sampler (Sampler) = CL.Out_Of_Host_Memory, "release status");
   Check (CL.Get_Sampler_Info (Sampler, CL.Sampler_Filter_Mode, Large, Value'Address, Written'Access)
            = CL.Invalid_Sampler and then Value = CL.Filter_Linear and then Written = Large - 1, "information outputs");
   Check (CL.Set_Kernel_Arg (Kernel, Base, Image'Size / 8, Image'Address) = CL.Success, "image argument");
   Check (CL.Set_Kernel_Arg (Kernel, Base + 1, Sampler_Storage'Size / 8, Sampler_Storage'Address) = CL.Success,
          "sampler argument");
   Check (CL.Set_Kernel_Arg (Kernel, Base + 2, Null_Image'Size / 8, Null_Image'Address) = CL.Success,
          "null handle argument");
   Check (CL.Set_Kernel_Arg (Kernel, Base + 3, Large, System.Null_Address) = CL.Success, "null pointer argument");
   Complete;
   Ada.Text_IO.Put_Line ("Sampler ABI checks passed against the pinned headers");
end Sampler_ABI;
