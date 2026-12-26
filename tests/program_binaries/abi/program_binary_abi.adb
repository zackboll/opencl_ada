--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with Interfaces.C;
with OpenCL.Raw;
with System;

procedure Program_Binary_ABI is
   package C renames Interfaces.C;
   package CL renames OpenCL.Raw;
   use type CL.Program, CL.Int, CL.Size_T, CL.Program_Binary_Type, C.unsigned;

   type IDs is array (Positive range <>) of aliased CL.Device_ID with Convention => C;
   type Lengths is array (Positive range <>) of aliased CL.Size_T with Convention => C;
   type Slots is array (Positive range <>) of aliased CL.Binary_Byte_Pointer with Convention => C;
   type Statuses is array (Positive range <>) of aliased CL.Int with Convention => C;
   type Addresses is array (Positive range <>) of aliased System.Address with Convention => C;
   type Bytes is array (Positive range <>) of aliased C.unsigned_char with Convention => C;

   procedure Layout (N, NA, U, UA, I, IA, BP, BPA, Devices, Sizes, Pointers, States, T, TA : C.unsigned)
     with Import, Convention => C, External_Name => "binary_layout";
   procedure Constants (Sizes, Binaries : CL.Program_Info; Selector : CL.Program_Build_Info;
                        None, Object, Library, Executable : CL.Program_Binary_Type; Invalid, Minimum : CL.Int)
     with Import, Convention => C, External_Name => "binary_constants";
   function Expected return CL.Program with Import, Convention => C, External_Name => "binary_program";
   function Parent return CL.Context with Import, Convention => C, External_Name => "binary_context";
   function Device (Index : C.unsigned) return CL.Device_ID
     with Import, Convention => C, External_Name => "binary_device";
   procedure Done with Import, Convention => C, External_Name => "binary_abi_done";

   Large : constant CL.Size_T := 2 ** (CL.Size_T'Size - 2);
   First : aliased constant Bytes := [97, 0, 98];
   Second : aliased constant Bytes := [255];
   Third : aliased constant Bytes := [128];
   Devices : aliased constant IDs := [Device (2), Device (0), Device (1)];
   Sizes : aliased constant Lengths := [3, Large + 5, 1];
   Pointers : aliased Slots :=
     [First (1)'Unchecked_Access, Second (1)'Unchecked_Access, Third (1)'Unchecked_Access];
   States : aliased Statuses (1 .. 3) := [others => 99];
   Code : aliased CL.Int := 0;
   Queried : aliased Lengths (1 .. 3) := [others => 0];
   One, Three : aliased Bytes (1 .. 2) := [others => 1];
   Outputs : aliased Addresses := [One'Address, System.Null_Address, Three'Address];
   Written : aliased CL.Size_T := 0;
   Kind : aliased CL.Program_Binary_Type := 0;
   Created : CL.Program;
begin
   Layout (CL.Size_T'Object_Size, CL.Size_T'Alignment, CL.UInt'Object_Size, CL.UInt'Alignment,
           CL.Int'Object_Size, CL.Int'Alignment, CL.Binary_Byte_Pointer'Object_Size,
           CL.Binary_Byte_Pointer'Alignment, IDs'Component_Size / 8, Lengths'Component_Size / 8,
           Slots'Component_Size / 8, Statuses'Component_Size / 8, CL.Program_Binary_Type'Object_Size,
           CL.Program_Binary_Type'Alignment);
   Constants (CL.Program_Binary_Sizes, CL.Program_Binaries, CL.Program_Binary_Type_Info,
              CL.Program_Binary_Type_None, CL.Program_Binary_Type_Compiled_Object,
              CL.Program_Binary_Type_Library, CL.Program_Binary_Type_Executable, CL.Invalid_Binary,
              CL.Int'First);

   Created := CL.Create_Program_With_Binary
     (On_Context => Parent, Num_Devices => 3, Device_List => Devices (1)'Access, Lengths => Sizes (1)'Access,
      Binaries => Pointers (1)'Access, Binary_Status => States (1)'Access, Errcode_Ret => Code'Access);
   pragma Assert (Created = Expected, "creation result");
   pragma Assert (Code = -12_345, "signed creation status");
   pragma Assert (States = [CL.Success, CL.Invalid_Binary, CL.Int'First + 7], "binary status array");
   pragma Assert (CL.Create_Program_With_Binary (Parent, 16#F123_4567#, null, null, null, null, null)
                  = CL.Null_Program);

   pragma Assert (CL.Get_Program_Info (Expected, CL.Program_Binary_Sizes, Queried'Size / 8,
                                       Queried (1)'Address, Written'Access) = CL.Success);
   pragma Assert (Queried = [Large + 1, 0, 9] and Written = Queried'Size / 8, "size array");
   pragma Assert (CL.Get_Program_Info (Expected, CL.Program_Binaries, Outputs'Size / 8,
                                       Outputs (1)'Address, Written'Access) = -54_321);
   pragma Assert (One = [0, 254] and Three = [127, 1] and Written = Large + 3, "binary output");

   pragma Assert (CL.Get_Program_Build_Info (Expected, Device (0), CL.Program_Binary_Type_Info,
                                             Kind'Size / 8, Kind'Address, Written'Access) = CL.Success);
   pragma Assert (Kind = CL.Program_Binary_Type_Library);
   pragma Assert (CL.Get_Program_Build_Info (Expected, Device (1), CL.Program_Binary_Type_Info,
                                             Kind'Size / 8, Kind'Address, Written'Access) = CL.Success);
   pragma Assert (Kind = 16#F000_0001#, "unsigned binary type");
   Done;
   Ada.Text_IO.Put_Line ("PASS: program binary C/Ada ABI (layouts, constants, 6 scripted native calls)");
end Program_Binary_ABI;
