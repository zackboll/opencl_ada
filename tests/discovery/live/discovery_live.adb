--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Text_IO;
with Discovery_Capability_Live;
with Interfaces.C;
with OpenCL.Discovery.Platforms;
with OpenCL.Discovery.Devices;
with OpenCL.Raw;
with OpenCL.Results;
with System;

procedure Discovery_Live is
   package H renames OpenCL.Discovery;
   package P renames H.Platforms;
   package D renames H.Devices;
   package R renames OpenCL.Results;
   package CL renames OpenCL.Raw;
   package C renames Interfaces.C;
   use type R.Outcome_Kind, CL.Int, CL.UInt, CL.Bool, CL.Size_T, C.char;
   use type CL.Platform_ID, CL.Device_ID, H.Device, H.Count, H.Byte_Count, D.Device_Type;

   procedure Check (Condition : Boolean; Label : String) is
   begin
      if not Condition then
         raise Program_Error with Label;
      end if;
   end Check;

   procedure Require_Success (Code : CL.Int; Label : String) is
   begin
      Check (Code = CL.Success, Label & " raw status" & Code'Image);
   end Require_Success;

   generic
      type Handle is private;
      type Selector is (<>);
      with function Query (ID : Handle; Name : Selector; Capacity : CL.Size_T;
                           Data : System.Address; Written : access CL.Size_T) return CL.Int;
   procedure Compare_Text
     (ID : Handle; Name : Selector; Value : H.Strings.Result; Label : String);

   procedure Compare_Text
     (ID : Handle; Name : Selector; Value : H.Strings.Result; Label : String)
   is
      Bytes : aliased CL.Size_T := 0;
      Written : aliased CL.Size_T := 0;
   begin
      Require_Success (Query (ID, Name, 0, System.Null_Address, Bytes'Access), Label & " size");
      Check (Bytes > 0 and then Bytes <= H.Default_Limits.Max_Information_Bytes, Label & " buffer size");
      declare
         Data : C.char_array (0 .. Bytes - 1) := [others => C.To_C ('?')];
      begin
         Require_Success (Query (ID, Name, Bytes, Data (0)'Address, Written'Access), Label);
         Check (Written = Bytes and then Data (Data'Last) = C.nul, Label & " raw length or NUL");
         Check (Value.Kind = R.Success and then Value.Length = Natural (Bytes - 1)
                and then Value.Value = C.To_Ada (Data), Label & " differs from Raw");
      end;
   end Compare_Text;

   procedure Platform_Text is new Compare_Text (CL.Platform_ID, CL.Platform_Info, CL.Get_Platform_Info);
   procedure Device_Text is new Compare_Text (CL.Device_ID, CL.Device_Info, CL.Get_Device_Info);

   generic
      type Scalar is (<>);
   function Raw_Value (ID : CL.Device_ID; Selector : CL.Device_Info) return Scalar;

   function Raw_Value (ID : CL.Device_ID; Selector : CL.Device_Info) return Scalar is
      Data : aliased Scalar := Scalar'First;
      Bytes : constant CL.Size_T := Data'Size / System.Storage_Unit;
      Written : aliased CL.Size_T := 0;
   begin
      Require_Success (CL.Get_Device_Info (ID, Selector, Bytes, Data'Address, Written'Access), "raw scalar");
      Check (Written = Bytes, "raw scalar returned byte count");
      return Data;
   end Raw_Value;

   function Raw_UInt is new Raw_Value (CL.UInt);
   function Raw_Size is new Raw_Value (CL.Size_T);
   function Raw_Memory is new Raw_Value (CL.ULong);
   function Raw_Bool is new Raw_Value (CL.Bool);
   function Raw_Kind is new Raw_Value (CL.Device_Type);

   procedure Compare_Device (Typed : H.Device; ID : CL.Device_ID) is
      Kind : constant D.Types.Result := D.Kind (Typed);
      Vendor : constant D.Counts.Result := D.Vendor_ID (Typed);
      Units : constant D.Counts.Result := D.Compute_Units (Typed);
      Dimensions : constant D.Counts.Result := D.Max_Work_Item_Dimensions (Typed);
      Group : constant D.Sizes.Result := D.Max_Work_Group_Size (Typed);
      Memory : constant D.Bytes.Result := D.Global_Memory_Size (Typed);
      Available : constant D.Availability.Result := D.Available (Typed);
      Sizes : constant D.Work_Items.Result := D.Max_Work_Item_Sizes (Typed);
      Raw_Available : constant CL.Bool := Raw_Bool (ID, CL.Device_Available);
      Bytes : aliased CL.Size_T := 0;
      Element_Bytes : constant CL.Size_T := CL.Size_T'Object_Size / System.Storage_Unit;
   begin
      Discovery_Capability_Live.Compare (Typed, ID);
      Device_Text (ID, CL.Device_Name, D.Name (Typed), "device name");
      Device_Text (ID, CL.Device_Vendor, D.Vendor (Typed), "device vendor");
      Device_Text (ID, CL.Driver_Version, D.Driver_Version (Typed), "driver version");
      Device_Text (ID, CL.Device_Version, D.Version (Typed), "device version");
      Device_Text (ID, CL.Device_Profile, D.Profile (Typed), "device profile");
      Device_Text (ID, CL.Device_Extensions, D.Extensions (Typed), "device extensions");
      Check (Kind.Kind = R.Success and then Kind.Value = D.Device_Type (Raw_Kind (ID, CL.Device_Type_Info)),
             "device type differs from Raw");
      Check (Vendor.Kind = R.Success and then Vendor.Value = H.Count (Raw_UInt (ID, CL.Device_Vendor_ID)),
             "vendor ID differs from Raw");
      Check (Units.Kind = R.Success and then Units.Value = H.Count (Raw_UInt (ID, CL.Device_Max_Compute_Units)),
             "compute units differ from Raw");
      Check (Dimensions.Kind = R.Success and then
             Dimensions.Value = H.Count (Raw_UInt (ID, CL.Device_Max_Work_Item_Dimensions)),
             "dimension count differs from Raw");
      Check (Group.Kind = R.Success and then Group.Value = Raw_Size (ID, CL.Device_Max_Work_Group_Size),
             "work-group limit differs from Raw");
      Check (Memory.Kind = R.Success and then Memory.Value = H.Byte_Count (Raw_Memory (ID, CL.Device_Global_Mem_Size)),
             "global memory differs from Raw");
      Check (Available.Kind = R.Success and then (Raw_Available = CL.True_Value or Raw_Available = CL.False_Value)
             and then Available.Value = (Raw_Available = CL.True_Value), "availability differs from Raw");

      Require_Success (CL.Get_Device_Info (ID, CL.Device_Max_Work_Item_Sizes, 0, System.Null_Address, Bytes'Access),
                       "raw work-item size probe");
      Check (Bytes mod Element_Bytes = 0 and then Bytes > 0
             and then Bytes <= H.Default_Limits.Max_Information_Bytes, "raw work-item byte count");
      declare
         type Raw_Array is array (Positive range <>) of aliased CL.Size_T with Convention => C;
         Data : Raw_Array (1 .. Natural (Bytes / Element_Bytes)) := [others => 0];
         Written : aliased CL.Size_T := 0;
      begin
         Require_Success (CL.Get_Device_Info (ID, CL.Device_Max_Work_Item_Sizes, Bytes,
                                              Data (1)'Address, Written'Access), "raw work-item sizes");
         Check (Written = Bytes and then Sizes.Kind = R.Success and then Sizes.Length = Data'Length
                and then H.Count (Data'Length) = Dimensions.Value, "work-item array length differs from Raw");
         for Index in Data'Range loop
            Check (Sizes.Value (Index) = Data (Index), "work-item array element differs from Raw");
         end loop;
      end;
   end Compare_Device;

   type Raw_Devices is array (Positive range <>) of aliased CL.Device_ID with Convention => C;
   function Device_Handles (ID : CL.Platform_ID; Filter : CL.Device_Type;
                            Code : out CL.Int) return Raw_Devices is
      Total : aliased CL.UInt := 0;
      Written : aliased CL.UInt := 0;
   begin
      Code := CL.Get_Device_IDs (ID, Filter, 0, null, Total'Access);
      if Code = CL.Device_Not_Found then
         return [];
      end if;
      Require_Success (Code, "raw devices count");
      Check (Total <= CL.UInt (H.Default_Limits.Max_Devices), "raw device count exceeds budget");
      if Total = 0 then
         return [];
      end if;
      return Data : Raw_Devices (1 .. Natural (Total)) := [others => CL.Null_Device] do
         Code := CL.Get_Device_IDs (ID, Filter, Total, Data (1)'Access, Written'Access);
         Require_Success (Code, "raw devices fill");
         Check (Written = Total, "raw device count changed on isolated PoCL");
      end return;
   end Device_Handles;

   Device_Total : Natural := 0;
   procedure Compare_Platform (Typed : H.Platform; ID : CL.Platform_ID) is
      All_Devices : constant D.Lists.Result := D.Enumerate (Typed);
      Code : CL.Int;
      Handles : constant Raw_Devices := Device_Handles (ID, CL.Device_Type_All, Code);

      procedure Compare_Filter (Filter : D.Device_Type) is
         Result : constant D.Lists.Result := D.Enumerate (Typed, Filter);
         Filter_Code : CL.Int;
         Filtered : constant Raw_Devices := Device_Handles (ID, CL.Device_Type (Filter), Filter_Code);
      begin
         if Filtered'Length = 0 then
            Check (Result.Kind = R.No_Matching_Devices and then Result.Length = 0
                   and then Result.Status.Present = (Filter_Code /= CL.Success)
                   and then (not Result.Status.Present or else Result.Status.Code = Filter_Code),
                   "empty filtered result differs from Raw");
         else
            Check (Result.Kind = R.Success and then Result.Length = Filtered'Length,
                   "filtered result length differs from Raw");
            for Index in Filtered'Range loop
               Check ((for some N in Handles'Range => Filtered (Index) = Handles (N)
                       and then Result.Value (Index) = All_Devices.Value (N)),
                      "filtered identity differs from Raw");
            end loop;
         end if;
      end Compare_Filter;
   begin
      Discovery_Capability_Live.Compare (Typed, ID);
      Platform_Text (ID, CL.Platform_Name, P.Name (Typed), "platform name");
      Platform_Text (ID, CL.Platform_Vendor, P.Vendor (Typed), "platform vendor");
      Platform_Text (ID, CL.Platform_Version, P.Version (Typed), "platform version");
      Platform_Text (ID, CL.Platform_Profile, P.Profile (Typed), "platform profile");
      Platform_Text (ID, CL.Platform_Extensions, P.Extensions (Typed), "platform extensions");
      if Handles'Length = 0 then
         Check (All_Devices.Kind = R.No_Matching_Devices and then All_Devices.Length = 0
                and then All_Devices.Status.Present = (Code /= CL.Success)
                and then (not All_Devices.Status.Present or else All_Devices.Status.Code = Code),
                "empty devices differ from Raw");
      else
         Check (All_Devices.Kind = R.Success and then All_Devices.Length = Handles'Length,
                "device count differs from Raw");
         for Index in Handles'Range loop
            Check (Handles (Index) /= CL.Null_Device, "null raw device identity");
            Compare_Device (All_Devices.Value (Index), Handles (Index));
            Device_Total := Device_Total + 1;
         end loop;
      end if;
      Compare_Filter (D.CPU);
      Compare_Filter (D.GPU);
      Compare_Filter (D.CPU or D.GPU);
      Compare_Filter (D.Default_Device);
   end Compare_Platform;

   Expect_Empty : constant Boolean := Ada.Command_Line.Argument_Count = 1
     and then Ada.Command_Line.Argument (1) = "--expect-no-platform";
   Typed : constant P.Lists.Result := P.Enumerate;
   Count : aliased CL.UInt := 0;
   Code : constant CL.Int := CL.Get_Platform_IDs (0, null, Count'Access);
begin
   Check (Ada.Command_Line.Argument_Count = 0 or else Expect_Empty,
          "usage: discovery_live [--expect-no-platform]");
   if Expect_Empty then
      Check (Code = CL.Platform_Not_Found_KHR and then Typed.Kind = R.No_Platforms
             and then Typed.Status.Present and then Typed.Status.Code = Code and then Typed.Length = 0,
             "empty ICD differs from Raw");
      Ada.Text_IO.Put_Line ("PASS: typed empty ICD agrees with raw CL_PLATFORM_NOT_FOUND_KHR");
      return;
   end if;
   Require_Success (Code, "raw platform count");
   Check (Count > 0 and then Count <= CL.UInt (H.Default_Limits.Max_Platforms)
          and then Typed.Kind = R.Success and then Typed.Length = Natural (Count), "platform count differs from Raw");
   declare
      Handles : array (1 .. Natural (Count)) of aliased CL.Platform_ID := [others => CL.Null_Platform];
      Written : aliased CL.UInt := 0;
   begin
      Require_Success (CL.Get_Platform_IDs (Count, Handles (1)'Access, Written'Access), "raw platforms fill");
      Check (Written = Count, "raw platform count changed on isolated PoCL");
      for Index in Handles'Range loop
         Check (Handles (Index) /= CL.Null_Platform, "null raw platform identity");
         Compare_Platform (Typed.Value (Index), Handles (Index));
      end loop;
   end;
   Check (Device_Total > 0, "no devices exercised");
   Ada.Text_IO.Put_Line ("PASS: all 5 platform and 14 device selectors and 4 filters agree with Raw on"
                         & Count'Image & " platform(s) and" & Device_Total'Image & " device(s)");
end Discovery_Live;