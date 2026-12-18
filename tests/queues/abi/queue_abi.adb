--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with Interfaces;
with Interfaces.C;
with OpenCL.Raw;
with System;

procedure Queue_ABI is
   package CL renames OpenCL.Raw;
   subtype U is Interfaces.C.unsigned;
   use type CL.Command_Queue, CL.Command_Queue_Properties, CL.Int, CL.Size_T,
            CL.Queue_Properties, CL.Property_Word, CL.Context_Properties, U, Interfaces.Unsigned_64;

   procedure Layout (H, HA, S, SA, M, MA, W, WA, P, PA, C, CA : U)
     with Import, Convention => C, External_Name => "queue_layout";
   procedure Constants (C, D, R, P : CL.Command_Queue_Info; Key : CL.Queue_Properties;
                         Unordered, Profile : CL.Command_Queue_Properties; Bad, Bad_Flags : CL.Int)
     with Import, Convention => C, External_Name => "queue_constants";
   function Parent return CL.Context with Import, Convention => C, External_Name => "queue_context";
   function Device return CL.Device_ID with Import, Convention => C, External_Name => "queue_device";
   function Expected (Which : U) return CL.Command_Queue
     with Import, Convention => C, External_Name => "queue_expected";
   procedure Done with Import, Convention => C, External_Name => "queue_abi_done";

   Handle : CL.Command_Queue;
   Status : aliased CL.Int := CL.Int'First;
   Written : aliased CL.Size_T := 0;
   Large : constant CL.Size_T := 2 ** (CL.Size_T'Size - 2);
   function Full_Mask return Interfaces.Unsigned_64 is (2 ** 63 + 3);
   type Words is array (1 .. 3) of aliased CL.Queue_Properties with Convention => C;
   Byte : constant := System.Storage_Unit;
begin
   Layout (Handle'Size / Byte, CL.Command_Queue'Alignment,
           CL.Command_Queue_Info'Object_Size / Byte, CL.Command_Queue_Info'Alignment,
           CL.Command_Queue_Properties'Object_Size / Byte, CL.Command_Queue_Properties'Alignment,
           CL.Queue_Properties'Object_Size / Byte, CL.Queue_Properties'Alignment,
           CL.Property_Word'Object_Size / Byte, CL.Property_Word'Alignment,
           CL.Context_Properties'Object_Size / Byte, CL.Context_Properties'Alignment);
   pragma Assert (CL.Queue_Properties'First = 0 and CL.Property_Word'First = 0 and
                  CL.Command_Queue_Properties'First = 0 and CL.Context_Properties'First < 0,
                  "queue ABI: word signedness");
   Constants (CL.Queue_Context, CL.Queue_Device, CL.Queue_Reference_Count, CL.Queue_Properties_Info,
              CL.Queue_Properties_Key, CL.Queue_Out_Of_Order_Exec_Mode_Enable, CL.Queue_Profiling_Enable,
              CL.Invalid_Command_Queue, CL.Invalid_Queue_Properties);
   declare
      --  Reach the header-derived layout checks before constructing the
      --  large operands. Width mutations must not fail during elaboration.
      Mask : constant CL.Command_Queue_Properties := CL.Command_Queue_Properties (Full_Mask);
      List : constant Words := [CL.Queue_Properties_Key, CL.Queue_Properties (Mask), 0];
   begin
      Handle := CL.Create_Command_Queue
        (On_Context => Parent, Device => Device, Flags => Mask, Errcode_Ret => Status'Access);
      pragma Assert (Handle = CL.Null_Command_Queue and Status = CL.Invalid_Queue_Properties);
      Handle := CL.Create_Command_Queue
        (On_Context => Parent, Device => Device, Flags => Mask, Errcode_Ret => null);
      pragma Assert (Handle = Expected (0), "legacy return identity");
      Handle := CL.Create_Command_Queue_With_Properties
        (On_Context => Parent, Device => Device, Property_List => List (1)'Access, Errcode_Ret => Status'Access);
      pragma Assert (Handle = Expected (1) and Status = CL.Success, "modern return identity/status");
   end;
   Handle := CL.Create_Command_Queue_With_Properties
     (On_Context => Parent, Device => Device, Property_List => null, Errcode_Ret => null);
   pragma Assert (Handle = Expected (1), "modern return identity without status storage");
   pragma Assert (CL.Get_Command_Queue_Info (Item => Handle, Param_Name => CL.Queue_Properties_Info,
                  Param_Value_Size => Large, Param_Value => System.Null_Address,
                  Param_Value_Size_Ret => Written'Access) = CL.Invalid_Value and Written = Large + 7);
   pragma Assert (CL.Retain_Command_Queue (Item => Expected (0)) = CL.Out_Of_Resources);
   pragma Assert (CL.Release_Command_Queue (Item => Expected (0)) = CL.Out_Of_Host_Memory);
   pragma Assert (CL.Flush (Item => Handle) = CL.Invalid_Command_Queue);
   pragma Assert (CL.Finish (Item => Handle) = CL.Invalid_Operation);
   Done;
   Ada.Text_IO.Put_Line ("PASS: pinned-header queue ABI, both creation paths and all seven symbols");
end Queue_ABI;