--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Text_IO;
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
      Success, No_Devices, No_Platforms : CL.Int;
      All_Devices                       : CL.Device_Type) return C.int
     with Import, Convention => C, External_Name => "opencl_abi_matches";

   procedure Check (Condition : Boolean; Message : String) is
   begin
      if not Condition then
         raise Program_Error with Message;
      end if;
   end Check;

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
             CL.Success, CL.Device_Not_Found, CL.Platform_Not_Found_KHR,
             CL.Device_Type_All) = 1,
          "Ada types or constants disagree with the C headers");
   Ada.Text_IO.Put_Line ("PASS: OpenCL type sizes and constants");

   Status := CL.Get_Platform_IDs (0, null, Count'Access);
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
      Status := CL.Get_Platform_IDs (Count, Platforms (1)'Access, Reported'Access);
      Check (Status = CL.Success, "clGetPlatformIDs (list):" & Status'Image);
      Check (Reported = Count, "platform count changed during enumeration");

      for Platform of Platforms loop
         Check (Platform /= CL.Null_Platform, "null platform ID");
         declare
            Device : aliased CL.Device_ID := CL.Null_Device;
            Total  : aliased CL.UInt := 0;
         begin
            Status := CL.Get_Device_IDs
              (Platform, CL.Device_Type_All, 1, Device'Access, Total'Access);
            if Status /= CL.Device_Not_Found then
               Check (Status = CL.Success, "clGetDeviceIDs:" & Status'Image);
               Check (Total > 0 and then Device /= CL.Null_Device,
                      "expected a device count and a non-null device ID");
               Ada.Text_IO.Put_Line ("Devices on platform:" & Total'Image);
               Found := True;
            end if;
         end;
      end loop;
      Check (Found, "no devices on any OpenCL platform");
   end;
   Ada.Text_IO.Put_Line ("PASS: live OpenCL platform and device discovery");
end OpenCL_Smoke;
