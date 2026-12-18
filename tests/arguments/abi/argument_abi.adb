--  SPDX-License-Identifier: Apache-2.0
with Ada.Text_IO;
with Interfaces.C;
with OpenCL.Raw;
with System;

procedure Argument_ABI is
   package CL renames OpenCL.Raw;
   package C renames Interfaces.C;
   use type CL.Int, CL.UInt, C.size_t;
   function Kernel return CL.Kernel with Import, Convention => C, External_Name => "arg_kernel";
   function Memory return CL.Mem with Import, Convention => C, External_Name => "arg_memory";
   function Layout (Index, Part : C.unsigned) return CL.Size_T
     with Import, Convention => C, External_Name => "arg_layout";
   function Error (Index : C.unsigned) return CL.Int
     with Import, Convention => C, External_Name => "arg_error";

   Unit : constant := System.Storage_Unit;
   Base : constant CL.UInt := 16#FEDC_BA00#;
   Passed : Natural := 0;

   procedure Check (Valid : Boolean; Label : String) is
   begin
      if not Valid then
         Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, Label);
         raise Program_Error with Label;
      end if;
      Passed := Passed + 1;
   end Check;

   procedure Check_Layout (Index : C.unsigned; Bits, Alignment : CL.Size_T) is
   begin
      Check (Bits = Unit * Layout (Index, 0) and then Alignment = Layout (Index, 1),
             "argument ABI layout" & Index'Image);
   end Check_Layout;

   generic
      type Scalar is private;
      Value : Scalar;
      Index : CL.UInt;
   procedure Probe;
   procedure Probe is
      Data : aliased constant Scalar := Value;
   begin
      Check_Layout (C.unsigned (Index), Data'Size, Data'Alignment);
      Check (CL.Set_Kernel_Arg (Kernel, Base + Index, Data'Size / Unit, Data'Address) = CL.Success,
             "argument ABI bytes/forwarding" & Index'Image);
   end Probe;

   procedure Probe_Char is new Probe (CL.Char, -89, 0);
   procedure Probe_UChar is new Probe (CL.UChar, 16#D3#, 1);
   procedure Probe_Short is new Probe (CL.Short, -12_345, 2);
   procedure Probe_UShort is new Probe (CL.UShort, 16#FEDC#, 3);
   procedure Probe_Int is new Probe (CL.Int, -123_456_789, 4);
   procedure Probe_UInt is new Probe (CL.UInt, 16#F1E2_D3C4#, 5);
   procedure Probe_Long is new Probe (CL.Long, -16#123_4567_89AB_CDEF#, 6);
   procedure Probe_ULong is new Probe (CL.ULong, 16#FEDC_BA98_7654_3210#, 7);
   procedure Probe_Float is new Probe (CL.Float, -16#1.3C0832#, 8);
   procedure Probe_Double is new Probe (CL.Double, 16#3.243F6A8885A30#, 9);
   procedure Probe_Mem is new Probe (CL.Mem, Memory, 10);

   Codes : constant array (C.unsigned range 0 .. 7) of CL.Int :=
     [CL.Invalid_Arg_Index, CL.Invalid_Arg_Value, CL.Invalid_Arg_Size, CL.Out_Of_Resources,
      CL.Out_Of_Host_Memory, CL.Invalid_Mem_Object, CL.Invalid_Kernel, CL.Invalid_Context];
begin
   Check_Layout (11, CL.Size_T'Object_Size, CL.Size_T'Alignment);
   Check_Layout (12, CL.Kernel'Object_Size, CL.Kernel'Alignment);
   Probe_Char;
   Probe_UChar;
   Probe_Short;
   Probe_UShort;
   Probe_Int;
   Probe_UInt;
   Probe_Long;
   Probe_ULong;
   Probe_Float;
   Probe_Double;
   Probe_Mem;
   Check (CL.Char'Pos (CL.Char'First) = -128 and CL.UChar'Pos (CL.UChar'First) = 0 and
          CL.Short'Pos (CL.Short'First) = -32_768 and CL.UShort'Pos (CL.UShort'First) = 0 and
          CL.Int'Pos (CL.Int'First) = -2 ** 31 and CL.UInt'Pos (CL.UInt'First) = 0 and
          CL.Long'Pos (CL.Long'First) = -2 ** 63 and CL.ULong'Pos (CL.ULong'First) = 0,
          "argument ABI integer signedness");
   Check (CL.Set_Kernel_Arg (Kernel, Base + 11, 16#1234_5678_9ABC_DEF0#, System.Null_Address)
          = CL.Out_Of_Host_Memory, "argument ABI null pointer, native size and status");
   for Index in Codes'Range loop
      Check (Codes (Index) = Error (Index), "argument ABI error constants" & Index'Image);
   end loop;
   Ada.Text_IO.Put_Line ("Argument ABI checks passed:" & Passed'Image);
end Argument_ABI;