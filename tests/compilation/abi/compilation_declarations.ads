--  SPDX-License-Identifier: Apache-2.0
with Interfaces.C;
with OpenCL.Raw;
with System;

--  Independent restatement of the two native profiles. A renaming is legal
--  only if every parameter has the same type as the renamed declaration, so
--  this unit rejects a widened or signed count that a register would carry
--  unnoticed. The oracle checks separately that UInt represents cl_uint.
package Compilation_Declarations is
   package CL renames OpenCL.Raw;

   function Compile_Program
     (Item                 : CL.Program;
      Num_Devices          : CL.UInt;
      Device_List          : access constant CL.Device_ID;
      Options              : access constant Interfaces.C.char;
      Num_Input_Headers    : CL.UInt;
      Input_Headers        : access constant CL.Program;
      Header_Include_Names : access CL.Source_Char_Pointer;
      Pfn_Notify           : CL.Program_Notify;
      User_Data            : System.Address) return CL.Int renames CL.Compile_Program;

   function Link_Program
     (On_Context         : CL.Context;
      Num_Devices        : CL.UInt;
      Device_List        : access constant CL.Device_ID;
      Options            : access constant Interfaces.C.char;
      Num_Input_Programs : CL.UInt;
      Input_Programs     : access constant CL.Program;
      Pfn_Notify         : CL.Program_Notify;
      User_Data          : System.Address;
      Errcode_Ret        : access CL.Int) return CL.Program renames CL.Link_Program;
end Compilation_Declarations;
