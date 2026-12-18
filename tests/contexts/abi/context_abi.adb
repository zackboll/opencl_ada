--  SPDX-License-Identifier: Apache-2.0
with Ada.Text_IO;
with Context_Callback;
with Interfaces;
with Interfaces.C;
with OpenCL.Raw;
with System;

procedure Context_ABI is
   package CL renames OpenCL.Raw;
   package C renames Interfaces.C;
   use type CL.Context, CL.Int, CL.Intptr_T, CL.Context_Properties, CL.Size_T, C.int;

   function Layout (Index : C.unsigned) return CL.Size_T
     with Import, Convention => C, External_Name => "ctx_abi_layout";
   function Has_Range (Lo, Hi, Prop_Lo, Prop_Hi : Interfaces.Integer_64) return C.int
     with Import, Convention => C, External_Name => "ctx_abi_range";
   function Constants
     (Refs, Devs, Props, Count : CL.Context_Info; Key : CL.Context_Properties;
      Ctx, Prop, Kind, Op, Resources, Memory : CL.Int) return C.int
     with Import, Convention => C, External_Name => "ctx_abi_constants";
   function Platform_Word return CL.Context_Properties
     with Import, Convention => C, External_Name => "ctx_abi_platform_word";
   function Device return CL.Device_ID with Import, Convention => C, External_Name => "ctx_abi_device";
   function Identity return CL.Context with Import, Convention => C, External_Name => "ctx_abi_context";
   function Done return C.int with Import, Convention => C, External_Name => "ctx_abi_done";
   procedure Expect (Properties, Devices, Cookie, Status, Size : System.Address)
     with Import, Convention => C, External_Name => "ctx_abi_expect";

   type Properties is array (1 .. 3) of aliased CL.Context_Properties with Convention => C;
   type Devices is array (1 .. 2) of aliased CL.Device_ID with Convention => C;
   Word : aliased Properties;
   IDs : aliased Devices;
   Code : aliased CL.Int := CL.Invalid_Value;
   Cookie : aliased C.int := 42;
   Size : aliased CL.Size_T := 0;
   Large : constant CL.Size_T := CL.Size_T'Last / 4 + 7;
   Mask : constant CL.Device_Type := 16#DEDC_BA98_7654_3202#;
   Item : CL.Context;

   function Signed (Compare : Boolean) return Boolean is (Compare);
begin
   pragma Assert (CL.Context'Object_Size = Layout (0) * System.Storage_Unit and then
                  CL.Context'Alignment = Layout (1), "context handle representation");
   pragma Assert (CL.Intptr_T'Object_Size = Layout (2) * System.Storage_Unit and then
                  CL.Intptr_T'Alignment = Layout (3), "intptr_t width/alignment");
   pragma Assert (CL.Context_Properties'Object_Size = Layout (4) * System.Storage_Unit and then
                  CL.Context_Properties'Alignment = Layout (5) and then
                  Properties'Component_Size = Layout (4) * System.Storage_Unit and then
                  Word'Size = 3 * Layout (4) * System.Storage_Unit, "property list layout");
   pragma Assert (CL.Context_Info'Object_Size = Layout (6) * System.Storage_Unit and then
                  CL.Context_Info'Alignment = Layout (7), "context selector layout");
   pragma Assert (CL.Context_Notify'Object_Size = Layout (8) * System.Storage_Unit and then
                  CL.Context_Notify'Alignment = Layout (9), "callback layout");
   pragma Assert (Signed (CL.Intptr_T'First < 0) and then Signed (CL.Context_Properties'First < 0),
                  "intptr_t signedness");
   pragma Assert (Has_Range (Interfaces.Integer_64 (CL.Intptr_T'First),
                             Interfaces.Integer_64 (CL.Intptr_T'Last),
                             Interfaces.Integer_64 (CL.Context_Properties'First),
                             Interfaces.Integer_64 (CL.Context_Properties'Last)) = 1, "intptr_t range");
   pragma Assert (Constants (CL.Context_Reference_Count, CL.Context_Devices, CL.Context_Properties_Info,
                             CL.Context_Num_Devices, CL.Context_Platform, CL.Invalid_Context,
                             CL.Invalid_Property, CL.Invalid_Device_Type, CL.Invalid_Operation,
                             CL.Out_Of_Resources, CL.Out_Of_Host_Memory) = 1, "context constants");

   Word := [CL.Context_Platform, Platform_Word, 0];
   IDs := [Device, CL.Null_Device];
   Expect (Word (1)'Address, IDs (1)'Address, Cookie'Address, Code'Address, Size'Address);
   Item := CL.Create_Context (Properties => Word (1)'Access, Num_Devices => 2, Devices => IDs (1)'Access,
                              Pfn_Notify => null, User_Data => System.Null_Address, Errcode_Ret => Code'Access);
   pragma Assert (Code = CL.Success and then Item /= CL.Null_Context and then Item = Identity,
                  "context result and errcode_ret");
   pragma Assert (CL.Create_Context_From_Type (null, Mask, Context_Callback.Notify'Access,
                                               Cookie'Address, null) = CL.Null_Context, "null return");
   pragma Assert (Context_Callback.Passed, "callback arguments/order/size_t or exception containment");
   pragma Assert (CL.Create_Context_From_Type (null, Mask, null, System.Null_Address, null) = CL.Null_Context);
   pragma Assert (CL.Retain_Context (Item => Item) = CL.Out_Of_Resources, "retain status");
   pragma Assert (CL.Get_Context_Info (Item => Item, Param_Name => CL.Context_Reference_Count,
                                       Param_Value_Size => Large, Param_Value => Cookie'Address,
                                       Param_Value_Size_Ret => Size'Access) = CL.Invalid_Operation and then Size = Large,
                  "context info status/size");
   pragma Assert (CL.Release_Context (Item => Item) = CL.Success and then Done = 1, "release status/call count");
   Ada.Text_IO.Put_Line ("PASS: pinned context ABI, native words, nullable and foreign-thread callbacks");
end Context_ABI;