--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Text_IO;
with Device_Information;
with Info_ABI;
with Interfaces.C;
with OpenCL.Raw;
with System;

procedure OpenCL_Smoke is
   package CL renames OpenCL.Raw;
   package C renames Interfaces.C;
   use type C.int, C.size_t;
   use type CL.Int, CL.UInt, CL.Platform_ID, CL.Device_ID;

   function ABI_Matches
     (Int_Bytes, UInt_Bytes, Mask_Bytes  : C.size_t;
      Platform_Bytes, Device_Bytes      : C.size_t;
      Int_Align, UInt_Align, Mask_Align  : C.size_t;
      Platform_Align, Device_Align      : C.size_t;
      Int_Signed, UInt_Signed, Mask_Signed : C.int;
      Success, No_Devices, No_Platforms : CL.Int;
      All_Devices                       : CL.Device_Type;
      Null_Platform                     : CL.Platform_ID;
      Null_Device                       : CL.Device_ID) return C.int
     with Import, Convention => C, External_Name => "opencl_abi_matches";

   procedure Check (Condition : Boolean; Message : String) is
   begin
      if not Condition then
         raise Program_Error with Message;
      end if;
   end Check;

   procedure Check_Imports is
      function Begin_Probe
        (Platform : access CL.Platform_ID; Device : access CL.Device_ID;
         Count : access CL.UInt) return CL.Platform_ID
        with Import, Convention => C, External_Name => "opencl_abi_begin";
      procedure End_Probe
        with Import, Convention => C, External_Name => "opencl_abi_end";

      Platform : aliased CL.Platform_ID := CL.Null_Platform;
      Device   : aliased CL.Device_ID := CL.Null_Device;
      Count    : aliased CL.UInt := 0;
      Cookie   : constant CL.Platform_ID :=
        Begin_Probe (Platform'Access, Device'Access, Count'Access);
   begin
      --  Named associations also check the published Ada formal names. The C
      --  probes independently validate order, pointer identity and high bits.
      Check (CL.Get_Platform_IDs
               (Num_Entries   => 16#89AB_CDEF#,
                Platforms     => Platform'Access,
                Num_Platforms => Count'Access) = -12345,
             "clGetPlatformIDs import disagrees with the C signature");
      Check (CL.Get_Device_IDs
               (Platform    => Cookie,
                Kind        => 16#1234_5678_ABCD_EF01#,
                Num_Entries => 16#FEDC_BA98#,
                Devices     => Device'Access,
                Num_Devices => Count'Access) = -23456,
             "clGetDeviceIDs import disagrees with the C signature");
      End_Probe;
   end Check_Imports;

   Expect_Empty : constant Boolean :=
     Ada.Command_Line.Argument_Count = 1
     and then Ada.Command_Line.Argument (1) = "--expect-no-platform";
   Count  : aliased CL.UInt := 0;
   Status : CL.Int;
begin
   Check (Ada.Command_Line.Argument_Count = 0 or else Expect_Empty,
          "usage: opencl_smoke [--expect-no-platform]");

   Check (ABI_Matches
            (CL.Int'Size / System.Storage_Unit,
             CL.UInt'Size / System.Storage_Unit,
             CL.Device_Type'Size / System.Storage_Unit,
             CL.Platform_ID'Size / System.Storage_Unit,
             CL.Device_ID'Size / System.Storage_Unit,
              CL.Int'Alignment, CL.UInt'Alignment, CL.Device_Type'Alignment,
              CL.Platform_ID'Alignment, CL.Device_ID'Alignment,
              Boolean'Pos (CL.Int'Pos (CL.Int'First) < 0),
              Boolean'Pos (CL.UInt'Pos (CL.UInt'First) < 0),
              Boolean'Pos (CL.Device_Type'Pos (CL.Device_Type'First) < 0),
             CL.Success, CL.Device_Not_Found, CL.Platform_Not_Found_KHR,
              CL.Device_Type_All, CL.Null_Platform, CL.Null_Device) = 1,
          "Ada types or constants disagree with the C headers");
   Ada.Text_IO.Put_Line ("PASS: OpenCL type sizes, alignments, signedness, handles and constants");
   Check_Imports;
   Ada.Text_IO.Put_Line ("PASS: imported OpenCL call ABI and public formal names");
   Info_ABI;
   Ada.Text_IO.Put_Line ("PASS: information-query layouts, ranges, constants and call ABI");

   Status := CL.Get_Platform_IDs
     (Num_Entries => 0, Platforms => null, Num_Platforms => Count'Access);
   if Expect_Empty then
      Check (Status = CL.Platform_Not_Found_KHR,
             "expected CL_PLATFORM_NOT_FOUND_KHR, got" & Status'Image);
      Ada.Text_IO.Put_Line ("PASS: empty ICD directory reported no platforms");
      return;
   end if;

   Check (Status = CL.Success, "clGetPlatformIDs (count):" & Status'Image);
   Check (Count > 0, "no OpenCL platforms available");
   declare
      Platforms : array (1 .. Count) of aliased CL.Platform_ID :=
        [others => CL.Null_Platform];
      Reported : aliased CL.UInt := 0;
      Found    : Boolean := False;
   begin
      Status := CL.Get_Platform_IDs
        (Num_Entries   => Count,
         Platforms     => Platforms (1)'Access,
         Num_Platforms => Reported'Access);
      Check (Status = CL.Success, "clGetPlatformIDs (list):" & Status'Image);
      Check (Reported = Count, "platform count changed during enumeration");

      for Platform of Platforms loop
         Check (Platform /= CL.Null_Platform, "null platform ID");
          Device_Information.Check_Platform (Platform);
         declare
            Total  : aliased CL.UInt := 0;
         begin
            Status := CL.Get_Device_IDs
               (Platform, CL.Device_Type_All, 0, null, Total'Access);
            if Status /= CL.Device_Not_Found then
                Check (Status = CL.Success and then Total > 0, "clGetDeviceIDs (count):" & Status'Image);
               Ada.Text_IO.Put_Line ("Devices on platform:" & Total'Image);
                declare
                   Devices : array (1 .. Total) of aliased CL.Device_ID := [others => CL.Null_Device];
                   Written : aliased CL.UInt := 0;
                begin
                   Status := CL.Get_Device_IDs
                     (Platform, CL.Device_Type_All, Total, Devices (1)'Access, Written'Access);
                   Check (Status = CL.Success and then Written = Total, "clGetDeviceIDs (list):" & Status'Image);
                   for Device of Devices loop
                      Check (Device /= CL.Null_Device, "null device ID");
                      Device_Information.Check_Device (Device);
                      Found := True;
                   end loop;
                end;
            end if;
         end;
      end loop;
      Check (Found, "no devices on any OpenCL platform");
   end;
   Ada.Text_IO.Put_Line ("PASS: live OpenCL discovery, information queries and invalid arguments");
end OpenCL_Smoke;
