--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO; use Ada.Text_IO;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Results;
with OpenCL.Versions;

procedure OpenCL_Capabilities is
   package D renames OpenCL.Discovery.Devices;
   package P renames OpenCL.Discovery.Platforms;
   package R renames OpenCL.Results;
   package V renames OpenCL.Versions;
   use type R.Outcome_Kind;
   use type V.Inventory_Source;

   procedure Require (Label : String; Kind : R.Outcome_Kind; Status : R.Runtime_Status) is
   begin
      if Kind /= R.Success then
         raise Program_Error with Label & ": " & Kind'Image &
           (if Status.Present then " (OpenCL" & Status.Code'Image & ")" else "");
      end if;
   end Require;

   function Digits_Of (Value : Natural) return String is
      Text : constant String := Value'Image;
   begin
      return Text (2 .. Text'Last);
   end Digits_Of;

   function Image (Report : V.Report) return String is
   begin
      case Report.Source is
         when V.Unavailable => return "unavailable";
         when V.Legacy_Text =>
            return Digits_Of (Report.Major) & "." & Digits_Of (Report.Minor) & " (patch unknown)";
         when V.Core_Query | V.KHR_Query =>
            return Digits_Of (Report.Version.Major) & "." & Digits_Of (Report.Version.Minor) & "." &
              Digits_Of (Report.Version.Patch) & " (" & Report.Source'Image & ")";
      end case;
   end Image;

   procedure Show (Label : String; Reply : V.Reports.Result) is
   begin
      Require (Label, Reply.Kind, Reply.Status);
      Put_Line (Label & ": " & Image (Reply.Value));
   end Show;

   procedure Show (Label : String; Reply : V.Inventory) is
   begin
      Require (Label, Reply.Kind, Reply.Status);
      if Reply.Source = V.Unavailable then
         Put_Line (Label & ": unavailable");
      else
         Put_Line (Label & ":" & Reply.Length'Image & " (" & Reply.Source'Image & ")");
         for Item of Reply.Value loop
            Put_Line ("      " & V.Image (Item.Name) & ": " & Image (Item.Version));
         end loop;
      end if;
   end Show;

   Platforms : constant P.Lists.Result := P.Enumerate;
begin
   Require ("Platforms", Platforms.Kind, Platforms.Status);
   for Platform of Platforms.Value loop
      declare
         Name : constant OpenCL.Discovery.Strings.Result := P.Name (Platform);
         Devices : constant D.Lists.Result := D.Enumerate (Platform);
      begin
         Require ("Platform name", Name.Kind, Name.Status);
         Put_Line ("Platform: " & Name.Value);
         Show ("  Runtime", P.Runtime_Version (Platform));
         Show ("  Platform extensions", P.Extension_Inventory (Platform));
         if Devices.Kind /= R.No_Matching_Devices then
            Require ("Devices", Devices.Kind, Devices.Status);
            for Device of Devices.Value loop
               declare
                  Device_Name : constant OpenCL.Discovery.Strings.Result := D.Name (Device);
                  Compiler : constant D.Availability.Result := D.Compiler_Available (Device);
                  Runtime : constant V.Reports.Result := D.Runtime_Version (Device);
                  Features : constant V.Inventory := D.OpenCL_C_Features (Device);
               begin
                  Require ("Device name", Device_Name.Kind, Device_Name.Status);
                  Require ("Compiler flag", Compiler.Kind, Compiler.Status);
                  Put_Line ("  Device: " & Device_Name.Value);
                  Put_Line ("    Compiler available: " & Compiler.Value'Image);
                  Show ("    Runtime", Runtime);
                  Put_Line ("    Runtime meets 1.2: " & V.Meets_Minimum (Runtime.Value, 1, 2)'Image);
                  Put_Line ("    Runtime meets 2.0.1: " & V.Meets_Minimum (Runtime.Value, (2, 0, 1))'Image);
                  Show ("    OpenCL C version", D.OpenCL_C_Version (Device));
                  Show ("    OpenCL C versions", D.OpenCL_C_Versions (Device));
                  Show ("    Device extensions", D.Extension_Inventory (Device));
                  Show ("    OpenCL C features", Features);
                  --  A satisfied runtime minimum does not imply optional features.
                  Put_Line ("    __opencl_c_fp64: " & V.Find (Features, "__opencl_c_fp64")'Image);
               end;
            end loop;
         end if;
      end;
   end loop;
end OpenCL_Capabilities;