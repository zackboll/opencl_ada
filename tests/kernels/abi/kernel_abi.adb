--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with Interfaces.C;
with OpenCL.Kernels;
with OpenCL.Raw;
with System;

procedure Kernel_ABI is
   package C renames Interfaces.C;
   package CL renames OpenCL.Raw;
   package K renames OpenCL.Kernels;
   use type CL.Int, CL.Kernel, CL.Size_T, CL.ULong, CL.UInt, K.Work_Group_Dimensions;

   procedure Layout (KS, KA, KS_Bytes, KS_Align, WS, WA, SS, SA, MS, MA, DS, DA : CL.Size_T; Null_ID : CL.Kernel)
     with Import, Convention => C, External_Name => "k_abi_layout";
   procedure Constant_Value (Index, Value : CL.UInt)
     with Import, Convention => C, External_Name => "k_abi_constants";
   function Program return CL.Program with Import, Convention => C, External_Name => "k_abi_program";
   function Device return CL.Device_ID with Import, Convention => C, External_Name => "k_abi_device";
   function Kernel return CL.Kernel with Import, Convention => C, External_Name => "k_abi_kernel";
   procedure Complete with Import, Convention => C, External_Name => "k_abi_complete";
   Name : aliased constant C.char_array := C.To_C ("opencl_abi");
   Status : aliased CL.Int := 918;
   ID : CL.Kernel;
   Written, Size : aliased CL.Size_T := 0;
   Count : aliased CL.UInt := 0;
   Memory : aliased CL.ULong := 0;
   Dims : aliased K.Work_Group_Dimensions := [others => 0];
   Unit : constant := System.Storage_Unit;
   Large : constant CL.Size_T := 2 ** 40;
   Constants : constant array (CL.UInt range <>) of CL.UInt :=
     [CL.UInt'Mod (CL.Invalid_Program_Executable), CL.UInt'Mod (CL.Invalid_Kernel_Name),
      CL.UInt'Mod (CL.Invalid_Kernel_Definition), CL.UInt'Mod (CL.Invalid_Kernel),
      CL.UInt (CL.Kernel_Function_Name), CL.UInt (CL.Kernel_Num_Args), CL.UInt (CL.Kernel_Reference_Count),
      CL.UInt (CL.Kernel_Context), CL.UInt (CL.Kernel_Program), CL.UInt (CL.Kernel_Attributes),
      CL.UInt (CL.Kernel_Work_Group_Size), CL.UInt (CL.Kernel_Compile_Work_Group_Size),
      CL.UInt (CL.Kernel_Local_Mem_Size), CL.UInt (CL.Kernel_Preferred_Work_Group_Size_Multiple),
      CL.UInt (CL.Kernel_Private_Mem_Size)];
begin
   Layout (CL.Kernel'Object_Size / Unit, CL.Kernel'Alignment,
           CL.Kernel_Info'Object_Size / Unit, CL.Kernel_Info'Alignment,
           CL.Kernel_Work_Group_Info'Object_Size / Unit, CL.Kernel_Work_Group_Info'Alignment,
           CL.Size_T'Object_Size / Unit, CL.Size_T'Alignment, CL.ULong'Object_Size / Unit, CL.ULong'Alignment,
           Dims'Size / Unit, Dims'Alignment, CL.Null_Kernel);
   for Index in Constants'Range loop
      Constant_Value (Index - Constants'First, Constants (Index));
   end loop;
   ID := CL.Create_Kernel (On_Program => Program, Kernel_Name => Name (0)'Access, Errcode_Ret => Status'Access);
   pragma Assert (ID = CL.Null_Kernel and then Status = CL.Invalid_Kernel_Definition, "writable kernel creation status");
   ID := CL.Create_Kernel (Program, Name (0)'Access, null);
   pragma Assert (ID = Kernel and then ID /= CL.Null_Kernel, "non-null native kernel return");
   pragma Assert (CL.Retain_Kernel (ID) = CL.Success);
   pragma Assert (CL.Get_Kernel_Info (ID, CL.Kernel_Num_Args, 0, System.Null_Address, Written'Access) = CL.Success
                  and then Written = Count'Size / Unit);
   pragma Assert (CL.Get_Kernel_Info (ID, CL.Kernel_Num_Args, Written, Count'Address, null) = CL.Success
                  and then Count = 16#F123_4567#);
   pragma Assert (CL.Get_Kernel_Work_Group_Info
     (ID, Device, CL.Kernel_Work_Group_Size, Large + 37, Size'Address, Written'Access) = CL.Success
     and then Written = Size'Size / Unit and then Size = CL.Size_T'Last - 7);
   pragma Assert (CL.Get_Kernel_Work_Group_Info
     (ID, Device, CL.Kernel_Private_Mem_Size, Memory'Size / Unit, Memory'Address, null) = CL.Success
     and then Memory = CL.ULong'Mod (16#F123_4567_89AB_CDEF#), "full-width native memory");
   pragma Assert (CL.Get_Kernel_Work_Group_Info
     (ID, Device, CL.Kernel_Local_Mem_Size, Memory'Size / Unit, Memory'Address, Written'Access) = CL.Success
     and then Written = Memory'Size / Unit and then Memory = CL.ULong'Mod (16#EA98_7654_3210_ABCD#),
     "full-width native local memory");
   pragma Assert (CL.Get_Kernel_Work_Group_Info
     (ID, Device, CL.Kernel_Compile_Work_Group_Size, Dims'Size / Unit, Dims'Address, Written'Access) = CL.Success
     and then Written = Dims'Size / Unit and then Dims = [Large + 1, 31, CL.Size_T'Last - 2], "dimension order");
   pragma Assert (CL.Release_Kernel (ID) = CL.Invalid_Kernel);
   Complete;
   Ada.Text_IO.Put_Line ("PASS: kernel ABI: one layout check, 15 constant checks, ten wrapped calls");
end Kernel_ABI;