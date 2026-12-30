--  SPDX-License-Identifier: Apache-2.0
with Ada.Text_IO;
with Ada.Unchecked_Conversion;
with Compilation_Declarations;
pragma Unreferenced (Compilation_Declarations);
with Interfaces.C;
with OpenCL.Raw;
with System;

procedure Compilation_ABI is
   package CL renames OpenCL.Raw;
   package C renames Interfaces.C;
   use type CL.Int, CL.Program, C.size_t;
   function ID (I : C.unsigned) return System.Address with Import, Convention => C, External_Name => "oracle_id";
   function Device is new Ada.Unchecked_Conversion (System.Address, CL.Device_ID);
   function Program is new Ada.Unchecked_Conversion (System.Address, CL.Program);
   function Context is new Ada.Unchecked_Conversion (System.Address, CL.Context);
   procedure Constants (Compiler, Linker : CL.Device_Info; No_Compiler, No_Linker, Compile_Error, Link_Error : CL.Int)
     with Import, Convention => C, External_Name => "oracle_constants";
   procedure Layout (D, P, N, S : System.Address; DS, PS, NS : C.size_t)
     with Import, Convention => C, External_Name => "oracle_layout";
   procedure Count (Bits, Alignment : C.size_t; Last : C.unsigned_long_long)
     with Import, Convention => C, External_Name => "oracle_count";
   D : array (3 .. 4) of aliased CL.Device_ID := [Device (ID (1)), Device (ID (2))];
   P : array (7 .. 8) of aliased CL.Program := [Program (ID (3)), Program (ID (4))];
   A : aliased constant C.char_array := C.To_C ("one");
   B : aliased constant C.char_array := C.To_C ("two.h");
   N : array (8 .. 9) of aliased CL.Source_Char_Pointer := [A (0)'Unchecked_Access, B (0)'Unchecked_Access];
   Code : aliased CL.Int := 0;
   Result : CL.Program;
begin
   Constants (CL.Device_Compiler_Available, CL.Device_Linker_Available, CL.Compiler_Not_Available,
              CL.Linker_Not_Available, CL.Compile_Program_Failure, CL.Link_Program_Failure);
   Layout (D'Address, P'Address, N'Address, Code'Address,
           D'Component_Size / 8, P'Component_Size / 8, N'Component_Size / 8);
   Count (CL.UInt'Object_Size, CL.UInt'Alignment, C.unsigned_long_long (CL.UInt'Last));
   Code := CL.Compile_Program (Program (ID (5)), 16#FEDCBA98#, D (3)'Access, null,
                               16#81234567#, P (7)'Access, N (8)'Access, null, System.Null_Address);
   pragma Assert (Code = CL.Invalid_Compiler_Options, "signed compiler status");
   Result := CL.Link_Program (Context (ID (6)), 16#FEDCBA98#, D (3)'Access, null,
                              16#81234567#, P (7)'Access, null, System.Null_Address, Code'Access);
   pragma Assert (Result = Program (ID (7)), "returned program");
   pragma Assert (Code = CL.Invalid_Linker_Options, "signed linker status");
   Ada.Text_IO.Put_Line ("PASS: separate compilation pinned-header ABI");
end Compilation_ABI;
