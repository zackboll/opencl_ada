--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with Interfaces.C;
with System;
with System.Storage_Elements;

package body Device_Information is
   package CL renames OpenCL.Raw;
   package C renames Interfaces.C;
   package SSE renames System.Storage_Elements;
   use type C.char, C.int, CL.Size_T, CL.Int, CL.UInt, CL.ULong, CL.Bool;
   use type Interfaces.Unsigned_64;
   use type SSE.Integer_Address;

   --  Keep the runtime consumer buildable for the isolated size_t-width
   --  mutation, so the independent representation probe catches that edit.
   function Char_Index (Index : CL.Size_T) return C.size_t is (C.size_t'Val (CL.Size_T'Pos (Index)));

   procedure Check (Condition : Boolean; Message : String) is
   begin
      if not Condition then
         raise Program_Error with Message;
      end if;
   end Check;

   procedure Require_Success (Status : CL.Int; Label : String) is
   begin
      Check (Status = CL.Success, Label & ":" & Status'Image);
   end Require_Success;

   generic
      type Handle is private;
      type Selector is (<>);
      with function Query (ID : Handle; Name : Selector; Capacity : CL.Size_T;
                           Storage : System.Address; Bytes : access CL.Size_T) return CL.Int;
   procedure Check_String (ID : Handle; Name : Selector; Label : String);

   procedure Check_String (ID : Handle; Name : Selector; Label : String) is
      Bytes : aliased CL.Size_T := 0;
   begin
      Require_Success (Query (ID, Name, 0, System.Null_Address, Bytes'Access), Label & " size");
      Check (Bytes > 0, Label & " missing NUL byte");
      declare
         Data : C.char_array (0 .. Char_Index (Bytes - 1)) := [others => C.To_C ('?')];
         Written : aliased CL.Size_T := 0;
      begin
         Require_Success (Query (ID, Name, Bytes, Data (0)'Address, Written'Access), Label);
         Check (Written = Bytes and then Data (Data'Last) = C.nul, Label & " length/terminator");
         for Index in Data'Range loop
            exit when C.size_t'Pos (Index) = C.size_t'Pos (Data'Last);
            Check (Data (Index) /= C.nul, Label & " premature NUL");
         end loop;
         Ada.Text_IO.Put_Line (Label & ": " & C.To_Ada (Data));
      end;
   end Check_String;

   function Platform_Query
     (ID : CL.Platform_ID; Name : CL.Platform_Info; Capacity : CL.Size_T;
      Storage : System.Address; Bytes : access CL.Size_T) return CL.Int is
     (CL.Get_Platform_Info (Platform => ID, Param_Name => Name, Param_Value_Size => Capacity,
                            Param_Value => Storage, Param_Value_Size_Ret => Bytes));

   function Device_Query
     (ID : CL.Device_ID; Name : CL.Device_Info; Capacity : CL.Size_T;
      Storage : System.Address; Bytes : access CL.Size_T) return CL.Int is
     (CL.Get_Device_Info (Device => ID, Param_Name => Name, Param_Value_Size => Capacity,
                          Param_Value => Storage, Param_Value_Size_Ret => Bytes));

   procedure Platform_String is new Check_String (CL.Platform_ID, CL.Platform_Info, Platform_Query);
   procedure Device_String is new Check_String (CL.Device_ID, CL.Device_Info, Device_Query);

   generic
      type T is (<>);
   function Scalar (Device : CL.Device_ID; Name : CL.Device_Info; Label : String) return T;

   function Scalar (Device : CL.Device_ID; Name : CL.Device_Info; Label : String) return T is
      Value : aliased T := T'First;
      Written : aliased CL.Size_T := 0;
      Capacity : constant CL.Size_T := Value'Size / System.Storage_Unit;
   begin
      Require_Success (Device_Query (Device, Name, Capacity, Value'Address, Written'Access), Label);
      Check (Written = Capacity, Label & " size");
      return Value;
   end Scalar;

   function UInt_Value is new Scalar (CL.UInt);
   function Size_Value is new Scalar (CL.Size_T);
   function ULong_Value is new Scalar (CL.ULong);
   function Bool_Value is new Scalar (CL.Bool);
   function Type_Value is new Scalar (CL.Device_Type);

   procedure Check_Platform (Platform : CL.Platform_ID) is
      Storage : aliased C.char := C.nul;
   begin
      Platform_String (Platform, CL.Platform_Name, "Platform name");
      Platform_String (Platform, CL.Platform_Vendor, "Platform vendor");
      Platform_String (Platform, CL.Platform_Version, "Platform version");
      Platform_String (Platform, CL.Platform_Profile, "Platform profile");
      Platform_String (Platform, CL.Platform_Extensions, "Platform extensions");
      Check (Platform_Query (Platform, CL.Platform_Info'Last, 1, Storage'Address, null)
             = CL.Invalid_Value, "platform invalid selector");
      Check (Platform_Query (Platform, CL.Platform_Name, 0, Storage'Address, null)
             = CL.Invalid_Value, "platform insufficient capacity");
   end Check_Platform;

   procedure Check_Device (Device : CL.Device_ID) is
      function Array_Matches (ID : CL.Device_ID; Bytes : CL.Size_T; Data : System.Address) return C.int
        with Import, Convention => C, External_Name => "opencl_work_item_sizes_match";

      Kind : constant CL.Device_Type := Type_Value (Device, CL.Device_Type_Info, "Device type");
      Vendor : constant CL.UInt := UInt_Value (Device, CL.Device_Vendor_ID, "Vendor ID");
      Units : constant CL.UInt := UInt_Value (Device, CL.Device_Max_Compute_Units, "Compute units");
      Dims : constant CL.UInt := UInt_Value (Device, CL.Device_Max_Work_Item_Dimensions, "Dimensions");
      Group_Size : constant CL.Size_T := Size_Value (Device, CL.Device_Max_Work_Group_Size, "Work group size");
      Memory : constant CL.ULong := ULong_Value (Device, CL.Device_Global_Mem_Size, "Global memory");
      Available : constant CL.Bool := Bool_Value (Device, CL.Device_Available, "Device available");
      Element_Bytes : constant CL.Size_T := CL.Size_T'Object_Size / System.Storage_Unit;
      Bytes : aliased CL.Size_T := 0;
      Storage : aliased C.char := C.nul;
   begin
      Device_String (Device, CL.Device_Name, "Device name");
      Device_String (Device, CL.Device_Vendor, "Device vendor");
      Device_String (Device, CL.Device_Version, "Device version");
      Device_String (Device, CL.Driver_Version, "Driver version");
      Device_String (Device, CL.Device_Profile, "Device profile");
      Device_String (Device, CL.Device_Extensions, "Device extensions");

      Check ((Interfaces.Unsigned_64 (Kind) and Interfaces.Unsigned_64 (CL.Device_Type_CPU)) /= 0,
             "expected a CPU device for PoCL qualification");
      Check (Units > 0 and then Dims > 0 and then Group_Size > 0 and then Memory > 0,
             "expected positive compute, dimension, group and memory limits");
      Check (Available = CL.True_Value or else Available = CL.False_Value, "invalid cl_bool");
      Ada.Text_IO.Put_Line ("Device scalars: type" & Kind'Image & ", vendor ID" & Vendor'Image &
                            ", compute units" & Units'Image & ", dimensions" & Dims'Image &
                            ", max work-group size" & Group_Size'Image & ", global bytes" & Memory'Image &
                            ", available" & Available'Image);

      Require_Success (Device_Query
        (Device, CL.Device_Max_Work_Item_Sizes, 0, System.Null_Address, Bytes'Access), "work-item sizes size");
      Check (Bytes mod Element_Bytes = 0 and then Bytes / Element_Bytes = CL.Size_T (Dims),
             "work-item array size/dimensions");
      declare
         type Size_Array is array (CL.Size_T range <>) of aliased CL.Size_T with Convention => C;
         Data : Size_Array (0 .. CL.Size_T (Dims) - 1) := [others => 0];
         First : constant System.Address := Data (0)'Address;
         Written : aliased CL.Size_T := 0;
      begin
         Check (Size_Array'Component_Size = CL.Size_T'Object_Size and then
                SSE.To_Integer (First) mod CL.Size_T'Alignment = 0, "work-item array layout");
         Require_Success (Device_Query
           (Device, CL.Device_Max_Work_Item_Sizes, Bytes, First, Written'Access), "work-item sizes");
         Check (Written = Bytes, "work-item sizes returned byte count");
         for Index in Data'Range loop
            Check (SSE.To_Integer (Data (Index)'Address) - SSE.To_Integer (First) =
                   SSE.Integer_Address (Index * Element_Bytes) and then Data (Index) > 0,
                   "work-item sizes stride/value");
            Ada.Text_IO.Put_Line ("Max work-item size" & Index'Image & ":" & Data (Index)'Image);
         end loop;
         Check (Array_Matches (Device, Bytes, First) = 1, "work-item array differs from C query");
      end;
      Check (Device_Query (Device, CL.Device_Info'Last, 1, Storage'Address, null)
             = CL.Invalid_Value, "device invalid selector");
      Check (Device_Query (Device, CL.Device_Name, 0, Storage'Address, null)
             = CL.Invalid_Value, "device insufficient capacity");
   end Check_Device;
end Device_Information;