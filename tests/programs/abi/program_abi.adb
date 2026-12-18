--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with Interfaces.C;
with OpenCL.Raw;
with Program_Callback; use Program_Callback;
with System;

procedure Program_ABI is
   package C renames Interfaces.C;
   package CL renames OpenCL.Raw;
   use type CL.Program, CL.Context, CL.Device_ID, CL.Int, CL.UInt, CL.Size_T, CL.Build_Status,
            CL.Source_Char_Pointer, C.unsigned, System.Address;

   type Slots is array (Positive range <>) of aliased CL.Source_Char_Pointer with Convention => C;
   type Lengths is array (Positive range <>) of aliased CL.Size_T with Convention => C;
   type IDs is array (Positive range <>) of aliased CL.Device_ID with Convention => C;

   procedure Layout (P, PA, I, IA, B, BA, S, SA, CP, CA, Stride, N, NA, U, UA : C.unsigned)
     with Import, Convention => C, External_Name => "program_layout";
   procedure Constants (P : CL.Program; Min, Good, None, Bad, Progress : CL.Build_Status;
                        Unavailable, Failure, Binary, Options, Invalid : CL.Int)
     with Import, Convention => C, External_Name => "program_constants";
   function Parent return CL.Context with Import, Convention => C, External_Name => "oracle_context";
   function Device (Index : C.unsigned) return CL.Device_ID
     with Import, Convention => C, External_Name => "oracle_device";
   function Replacement return CL.Source_Char_Pointer
     with Import, Convention => C, External_Name => "oracle_replacement";
   procedure Sources (A, B : CL.Source_Char_Pointer)
     with Import, Convention => C, External_Name => "oracle_sources";
   procedure Done with Import, Convention => C, External_Name => "program_abi_done";


   A : aliased C.char_array := C.To_C ("A" & ASCII.NUL & "z", Append_Nul => False);
   B : aliased C.char_array := C.To_C ("longer");
   Options : aliased C.char_array := C.To_C (" -D VALUE=7  ");
   Pointers : Slots := [A (0)'Unchecked_Access, B (0)'Unchecked_Access];
   Large : constant CL.Size_T := 2 ** (CL.Size_T'Size - 2);
   Sizes : constant Lengths := [Large + 3, Large + 7];
   Devices : constant IDs := [Device (1), Device (0)];
   Code : aliased CL.Int := CL.Invalid_Value;
   P : CL.Program;
   Written : aliased CL.Size_T := 0;
   Count : aliased CL.UInt := 0;
   Context : aliased CL.Context := CL.Null_Context;
   Associated : aliased IDs (1 .. 2) := [others => CL.Null_Device];
   Status : aliased CL.Build_Status := CL.Build_Success;
   Log : aliased C.char_array (0 .. 13) := [others => C.nul];
begin
   Layout (CL.Program'Object_Size, CL.Program'Alignment, CL.Program_Info'Object_Size, CL.Program_Info'Alignment,
           CL.Program_Build_Info'Object_Size, CL.Program_Build_Info'Alignment,
           CL.Build_Status'Object_Size, CL.Build_Status'Alignment,
           CL.Source_Char_Pointer'Object_Size, CL.Source_Char_Pointer'Alignment, Slots'Component_Size / 8,
           CL.Size_T'Object_Size, CL.Size_T'Alignment, CL.UInt'Object_Size, CL.UInt'Alignment);
   Constants (CL.Null_Program, CL.Build_Status'First, CL.Build_Success, CL.Build_None, CL.Build_Error,
              CL.Build_In_Progress, CL.Compiler_Not_Available, CL.Build_Program_Failure, CL.Invalid_Binary,
              CL.Invalid_Build_Options, CL.Invalid_Program);
   Sources (Pointers (1), Pointers (2));
   P := CL.Create_Program_With_Source
     (On_Context => Parent, Count => 2, Strings => Pointers (1)'Access,
      Lengths => Sizes (1)'Access, Errcode_Ret => Code'Access);
   pragma Assert (P = Expected and Code = CL.Success and Pointers (2) = Replacement, "return/status/slot write");
   Pointers (2) := B (0)'Unchecked_Access;
   pragma Assert (CL.Create_Program_With_Source (Parent, 2, Pointers (1)'Access, null, Code'Access) = CL.Null_Program
                  and then Code = CL.Invalid_Value, "nullable lengths/status result");
   pragma Assert (CL.Create_Program_With_Source (Parent, 16#F123_4567#, null, null, null) = CL.Null_Program);
   pragma Assert (CL.Retain_Program (P) = CL.Out_Of_Resources);
   pragma Assert (CL.Release_Program (P) = CL.Invalid_Program);
   pragma Assert (CL.Build_Program (P, 0, null, null, null, System.Null_Address) = CL.Success);
   pragma Assert (CL.Build_Program (Item => P, Num_Devices => 2, Device_List => Devices (1)'Access,
                                  Options => Options (0)'Access, Pfn_Notify => Notify'Access,
                                  User_Data => Token) = CL.Build_Program_Failure);
   pragma Assert (Calls = 1 and Arguments_OK, "callback argument order/convention");

   pragma Assert (CL.Get_Program_Info (P, CL.Program_Reference_Count, Count'Size / 8, Count'Address,
                                       Written'Access) = CL.Success);
   pragma Assert (Written = Count'Size / 8 and Count = 16#F000_0001#);
   pragma Assert (CL.Get_Program_Info (P, CL.Program_Context, Context'Size / 8, Context'Address,
                                       Written'Access) = CL.Success);
   pragma Assert (Written = Context'Size / 8 and Context = Parent);
   pragma Assert (CL.Get_Program_Info (P, CL.Program_Num_Devices, Count'Size / 8, Count'Address, null) = CL.Success);
   pragma Assert (Count = 2);
   pragma Assert (CL.Get_Program_Info (P, CL.Program_Devices, Associated'Size / 8, Associated (1)'Address,
                                       Written'Access) = CL.Success);
   pragma Assert (Written = Associated'Size / 8 and Associated = Devices);
   pragma Assert (CL.Get_Program_Build_Info (P, Device (1), CL.Program_Build_Status, Status'Size / 8,
                                             Status'Address, Written'Access) = CL.Success);
   pragma Assert (Written = Status'Size / 8 and Status = CL.Build_In_Progress);
   pragma Assert (CL.Get_Program_Build_Info (P, Device (0), CL.Program_Build_Options, Large + 17,
                                             System.Null_Address, Written'Access) = CL.Invalid_Value);
   pragma Assert (Written = Large + 19);
   pragma Assert (CL.Get_Program_Build_Info (P, Device (1), CL.Program_Build_Log, Log'Length,
                                             Log (0)'Address, Written'Access) = CL.Success);
   pragma Assert (Written = Log'Length and C.To_Ada (Log) = "line 1" & ASCII.LF & "line 2");
   pragma Assert (CL.Build_Program (P, 16#E123_4567#, null, null, null, System.Null_Address) = CL.Invalid_Value);
   Done;
   Ada.Text_IO.Put_Line ("PASS: program ABI (2 layout/constant probes, 15 scripted calls, 1 C callback)");
end Program_ABI;