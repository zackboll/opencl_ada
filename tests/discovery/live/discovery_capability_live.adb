--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Fixed;
with Ada.Text_IO;
with Interfaces.C;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Results;
with OpenCL.Versions;
with System;

package body Discovery_Capability_Live is
   package H renames OpenCL.Discovery;
   package D renames H.Devices;
   package P renames H.Platforms;
   package CL renames OpenCL.Raw;
   package V renames OpenCL.Versions;
   package R renames OpenCL.Results;
   package C renames Interfaces.C;
   use type CL.Int, CL.Size_T, CL.Bool, R.Outcome_Kind;
   use type V.Version_Source, V.Inventory_Source, V.Version_Triple, V.Match_Kind;

   procedure Check (Condition : Boolean; Label : String) is
   begin
      if not Condition then
         raise Program_Error with Label;
      end if;
   end Check;

   --  Keep numeric decoding, buffer sizing and selector values independent
   --  of the managed implementation. This oracle is for real ICDs.
   function Unpack (Packed : CL.Version_Number) return V.Version_Triple is
      N : constant Long_Long_Integer := Long_Long_Integer (Packed);
   begin
      return (Natural (N / 4194304), Natural (N / 4096 mod 1024), Natural (N mod 4096));
   end Unpack;

   generic
      type Handle is private;
      type Selector is (<>);
      with function Query (ID : Handle; Name : Selector; Capacity : CL.Size_T;
                           Data : System.Address; Written : access CL.Size_T) return CL.Int;
   package Native is
      function Text (ID : Handle; Name : Selector) return String;
      function Number (ID : Handle; Name : Selector) return V.Version_Triple;
      procedure Compare_Array (ID : Handle; Name : Selector; Managed : V.Inventory;
                               Source : V.Inventory_Source; Label : String);
   end Native;

   package body Native is
      function Text (ID : Handle; Name : Selector) return String is
         Count, Actual : aliased CL.Size_T := 0;
      begin
         Check (Query (ID, Name, 0, System.Null_Address, Count'Access) = CL.Success and then
                  Count in 1 .. 1_048_576, "independent text size");
         declare
            Bytes : C.char_array (0 .. Count - 1);
         begin
            Check (Query (ID, Name, Count, Bytes (0)'Address, Actual'Access) = CL.Success and then
                     Actual = Count, "independent text fill");
            return C.To_Ada (Bytes);
         end;
      end Text;

      function Number (ID : Handle; Name : Selector) return V.Version_Triple is
         Value : aliased CL.Version_Number := 0;
         Actual : aliased CL.Size_T := 0;
      begin
         Check (Query (ID, Name, 4, Value'Address, Actual'Access) = CL.Success and then Actual = 4,
                "independent numeric version");
         return Unpack (Value);
      end Number;

      procedure Compare_Array (ID : Handle; Name : Selector; Managed : V.Inventory;
                               Source : V.Inventory_Source; Label : String) is
         Bytes, Actual : aliased CL.Size_T := 0;
         type Buffer is array (Positive range <>) of aliased CL.Name_Version with Convention => C;
         Versioning : constant V.Version_Source := (if Source = V.KHR_List then V.KHR_Query else V.Core_Query);
      begin
         Check (Query (ID, Name, 0, System.Null_Address, Bytes'Access) = CL.Success and then
                  Bytes <= 1_048_576 and then Bytes mod 68 = 0, Label & " independent array probe");
         Check (Managed.Kind = R.Success and then Managed.Source = Source and then
                  Managed.Length = Natural (Bytes / 68), Label & " managed source/count");
         if Bytes > 0 then
            declare
               Data : Buffer (1 .. Managed.Length);
            begin
               Check (Query (ID, Name, Bytes, Data (1)'Address, Actual'Access) = CL.Success and then
                        Actual = Bytes, Label & " independent fill");
               for Raw_Item of Data loop
                  Check ((for some Item of Managed.Value => V.Image (Item.Name) = C.To_Ada (Raw_Item.Name)
                          and then Item.Version.Source = Versioning
                          and then Item.Version.Version = Unpack (Raw_Item.Version)), Label & " native entry missing");
               end loop;
            end;
         end if;
         Ada.Text_IO.Put_Line ("PASS: " & Label & " matches independent native queries (entries:" &
                               Managed.Length'Image & ")");
      end Compare_Array;
   end Native;

   package Platform_Info is new Native (CL.Platform_ID, CL.Platform_Info, CL.Get_Platform_Info);
   package Device_Info is new Native (CL.Device_ID, CL.Device_Info, CL.Get_Device_Info);

   function Lists_Extended (Text : String) return Boolean is
     (Ada.Strings.Fixed.Index (" " & Text & " ", " cl_khr_extended_versioning ") /= 0);

   function Revision (Text : String; Start : Positive) return V.Version_Triple is
      Dot : constant Natural := Ada.Strings.Fixed.Index (Text, ".", Start);
      Tail : constant Natural := Ada.Strings.Fixed.Index (Text, " ", Start);
   begin
      return (Natural'Value (Text (Start .. Dot - 1)), Natural'Value (Text (Dot + 1 .. Tail - 1)), 0);
   end Revision;

   procedure Compare_Legacy_Extensions (Text : String; List : V.Inventory; Label : String) is
      Index : Natural := Text'First;
      First : Natural;
      Count : Natural := 0;
   begin
      Check (List.Kind = R.Success and then List.Source = V.Legacy_List, Label & " legacy source");
      while Index <= Text'Last loop
         while Index <= Text'Last and then Text (Index) = ' ' loop
            Index := Index + 1;
         end loop;
         First := Index;
         while Index <= Text'Last and then Text (Index) /= ' ' loop
            Index := Index + 1;
         end loop;
         if Index > First then
            Check (V.Find (List, Text (First .. Index - 1)) = V.Found, Label & " legacy name missing");
            Count := Count + 1;
         end if;
      end loop;
      Check (List.Length = Count and then (for all Item of List.Value => Item.Version.Source = V.Unavailable),
             Label & " legacy count or invented version");
      Ada.Text_IO.Put_Line ("PASS: " & Label & " matches native legacy text (entries:" & Count'Image & ")");
   end Compare_Legacy_Extensions;

   procedure Compare_Version (Managed : V.Reports.Result; Expected : V.Version_Triple;
                              Source : V.Version_Source; Label : String) is
   begin
      Check (Managed.Kind = R.Success and then Managed.Value.Source = Source, Label & " source/result");
      case Source is
         when V.Legacy_Text =>
            Check (Managed.Value.Major = Expected.Major and then Managed.Value.Minor = Expected.Minor,
                   Label & " legacy revision");
         when V.Core_Query | V.KHR_Query =>
            Check (Managed.Value.Version = Expected, Label & " packed version");
         when V.Unavailable => null;
      end case;
      Ada.Text_IO.Put_Line ("PASS: " & Label & " matches native queries (" & Source'Image & ")");
   end Compare_Version;

   procedure Compare (Item : H.Platform; ID : CL.Platform_ID) is
      Text : constant V.Version_Triple := Revision (Platform_Info.Text (ID, 16#0901#), 8);
      Extensions : constant String := Platform_Info.Text (ID, 16#0904#);
      Core : constant Boolean := Text.Major >= 3;
      KHR : constant Boolean := Lists_Extended (Extensions);
      Source : constant V.Inventory_Source := (if Core then V.Core_List elsif KHR then V.KHR_List else V.Legacy_List);
   begin
      Compare_Version (P.Runtime_Version (Item), (if Core or KHR then Platform_Info.Number (ID, 16#0906#) else Text),
                       (if Core then V.Core_Query elsif KHR then V.KHR_Query else V.Legacy_Text), "platform runtime");
      if Source = V.Legacy_List then
         Compare_Legacy_Extensions (Extensions, P.Extension_Inventory (Item), "platform extensions");
      else
         Platform_Info.Compare_Array (ID, 16#0907#, P.Extension_Inventory (Item), Source, "platform extensions");
      end if;
   end Compare;

   procedure Compare (Item : H.Device; ID : CL.Device_ID) is
      Text : constant V.Version_Triple := Revision (Device_Info.Text (ID, 16#102F#), 8);
      Extensions : constant String := Device_Info.Text (ID, 16#1030#);
      Core : constant Boolean := Text.Major >= 3;
      KHR : constant Boolean := Lists_Extended (Extensions);
      Source : constant V.Inventory_Source := (if Core then V.Core_List elsif KHR then V.KHR_List else V.Legacy_List);
      C_Text : constant String := (if Text.Major > 1 or else Text.Minor > 0 then Device_Info.Text (ID, 16#103D#) else "");
      C_Revision : constant V.Version_Triple := (if C_Text'Length > 0 then Revision (C_Text, 10) else (0, 0, 0));
      Compiler : constant D.Availability.Result := D.Compiler_Available (Item);
      Native_Compiler : aliased CL.Bool := CL.False_Value;
      Actual : aliased CL.Size_T := 0;
   begin
      Check (CL.Get_Device_Info (ID, 16#1028#, 4, Native_Compiler'Address, Actual'Access) = CL.Success and then
               Actual = 4 and then Compiler.Kind = R.Success and then
               Compiler.Value = (Native_Compiler = CL.True_Value), "native compiler flag");
      Compare_Version (D.Runtime_Version (Item), (if Core or KHR then Device_Info.Number (ID, 16#105E#) else Text),
                       (if Core then V.Core_Query elsif KHR then V.KHR_Query else V.Legacy_Text), "device runtime");
      if Source = V.Legacy_List then
         Compare_Legacy_Extensions (Extensions, D.Extension_Inventory (Item), "device extensions");
      else
         Device_Info.Compare_Array (ID, 16#1060#, D.Extension_Inventory (Item), Source, "device extensions");
      end if;
      if Core then
         declare
            Versions : constant V.Inventory := D.OpenCL_C_Versions (Item);
            Language : constant V.Reports.Result := D.OpenCL_C_Version (Item);
            use type V.Report;
         begin
            Device_Info.Compare_Array (ID, 16#1066#, Versions, V.Core_List, "OpenCL C versions");
            Device_Info.Compare_Array (ID, 16#106F#, D.OpenCL_C_Features (Item), V.Core_List, "OpenCL C features");
            if C_Text'Length = 0 then
               Compare_Version (Language, C_Revision, V.Unavailable, "OpenCL C version");
            else
               Check (Language.Kind = R.Success and then
                        (for some Entry_Item of Versions.Value =>
                           Entry_Item.Version.Version.Major = C_Revision.Major and then
                           Entry_Item.Version.Version.Minor = C_Revision.Minor and then
                           Language.Value = Entry_Item.Version),
                      "OpenCL C version differs from independent text and numeric inventory");
               Ada.Text_IO.Put_Line ("PASS: backwards-compatible OpenCL C version matches independent queries");
            end if;
         end;
      else
         declare
            Features : constant V.Inventory := D.OpenCL_C_Features (Item);
            Versions : constant V.Inventory := D.OpenCL_C_Versions (Item);
         begin
            Check (V.Find (Features, "__opencl_c_images") = V.Inventory_Unavailable and then
                     V.Find (Versions, "OpenCL C") = V.Inventory_Unavailable, "legacy inventories must stay unavailable");
            Ada.Text_IO.Put_Line ("PASS: modern OpenCL C inventories explicitly unavailable on legacy device");
         end;
         if KHR then
            declare
               Numeric : constant V.Version_Triple := Device_Info.Number (ID, 16#105F#);
            begin
               Compare_Version (D.OpenCL_C_Version (Item), Numeric,
                                (if Numeric.Major = 0 then V.Unavailable else V.KHR_Query), "OpenCL C version");
            end;
         else
            Compare_Version (D.OpenCL_C_Version (Item), C_Revision,
                             (if C_Text'Length = 0 then V.Unavailable else V.Legacy_Text), "OpenCL C version");
         end if;
      end if;
   end Compare;
end Discovery_Capability_Live;