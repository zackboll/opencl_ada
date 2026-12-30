--  SPDX-License-Identifier: Apache-2.0
with Ada.Text_IO;
with OpenCL.Raw; use OpenCL.Raw;

procedure Kernel_Argument_Info_ABI is
   use type Size_T;
   function Oracle (Values : access constant ULong; N : Size_T) return Int
     with Import, Convention => C, External_Name => "arg_abi";
   function Token return Kernel with Import, Convention => C, External_Name => "arg_token";
   type Vector is array (Positive range <>) of aliased ULong with Convention => C;
   Values : constant Vector :=
     [UInt'Size / 8, UInt'Alignment, ULong (UInt'Last),
      Kernel_Arg_Info'Size / 8, Kernel_Arg_Info'Alignment, ULong (Kernel_Arg_Info'Last),
      Kernel_Arg_Address_Qualifier'Size / 8, Kernel_Arg_Address_Qualifier'Alignment,
      ULong (Kernel_Arg_Address_Qualifier'Last),
      Kernel_Arg_Access_Qualifier'Size / 8, Kernel_Arg_Access_Qualifier'Alignment,
      ULong (Kernel_Arg_Access_Qualifier'Last),
      Kernel_Arg_Type_Qualifier'Size / 8, Kernel_Arg_Type_Qualifier'Alignment,
      ULong (Kernel_Arg_Type_Qualifier'Last), Size_T'Size / 8, Size_T'Alignment, ULong (Size_T'Last),
      ULong'Mod (Invalid_Arg_Index), ULong'Mod (Kernel_Arg_Info_Not_Available),
      ULong (Kernel_Arg_Address_Qualifier_Info), ULong (Kernel_Arg_Access_Qualifier_Info),
      ULong (Kernel_Arg_Type_Name), ULong (Kernel_Arg_Type_Qualifier_Info), ULong (Kernel_Arg_Name),
      ULong (Kernel_Arg_Address_Global), ULong (Kernel_Arg_Address_Local), ULong (Kernel_Arg_Address_Constant),
      ULong (Kernel_Arg_Address_Private), ULong (Kernel_Arg_Access_Read_Only), ULong (Kernel_Arg_Access_Write_Only),
      ULong (Kernel_Arg_Access_Read_Write), ULong (Kernel_Arg_Access_None), ULong (Kernel_Arg_Type_None),
      ULong (Kernel_Arg_Type_Const), ULong (Kernel_Arg_Type_Restrict), ULong (Kernel_Arg_Type_Volatile)];
   Data : aliased ULong := 123;
   Written : aliased Size_T := 0;
   Status : Int;
begin
   if Oracle (Values (1)'Access, Values'Length) /= 1 then
      raise Program_Error with "argument layouts or constants";
   end if;
   Status := Get_Kernel_Arg_Info (Token, 16#F1234567#, Kernel_Arg_Name, Size_T'Last - 3, Data'Address, Written'Access);
   if Status /= Kernel_Arg_Info_Not_Available or else
     Written /= Size_T'Last - 7 or else Data /= ULong'Last - 9
   then
      raise Program_Error with "argument status or outputs";
   end if;
   Ada.Text_IO.Put_Line ("PASS: kernel argument ABI");
end Kernel_Argument_Info_ABI;
