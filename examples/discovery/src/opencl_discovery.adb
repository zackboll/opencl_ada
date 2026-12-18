--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with Interfaces.C;
with OpenCL.Raw;
with System;

procedure OpenCL_Discovery is
   package CL renames OpenCL.Raw;
   package C renames Interfaces.C;
   use type CL.Int, CL.UInt, CL.Size_T, C.char;

   generic
      type Handle is private;
      type Selector is (<>);
      with function Query (ID : Handle; Name : Selector; Capacity : CL.Size_T;
                           Value : System.Address; Bytes : access CL.Size_T) return CL.Int;
   function Name_Of (ID : Handle; Name : Selector) return String;

   procedure Require_Success (Status : CL.Int) is
   begin
      if Status /= CL.Success then
         raise Program_Error with "OpenCL status:" & Status'Image;
      end if;
   end Require_Success;

   function Name_Of (ID : Handle; Name : Selector) return String is
      Bytes : aliased CL.Size_T := 0;
   begin
      Require_Success (Query (ID, Name, 0, System.Null_Address, Bytes'Access));
      if Bytes = 0 then
         raise Program_Error with "OpenCL returned an empty name buffer";
      end if;
      declare
         Buffer : C.char_array (0 .. Bytes - 1) := [others => C.To_C ('?')];
         Written : aliased CL.Size_T := 0;
      begin
         Require_Success (Query (ID, Name, Bytes, Buffer (0)'Address, Written'Access));
         if Written /= Bytes or else Buffer (Buffer'Last) /= C.nul then
            raise Program_Error with "OpenCL name length or terminator changed";
         end if;
         return C.To_Ada (Buffer);
      end;
   end Name_Of;

   function Platform_Name is new Name_Of (CL.Platform_ID, CL.Platform_Info, CL.Get_Platform_Info);
   function Device_Name is new Name_Of (CL.Device_ID, CL.Device_Info, CL.Get_Device_Info);
   Count : aliased CL.UInt := 0;
   Status : constant CL.Int := CL.Get_Platform_IDs (0, null, Count'Access);
begin
   if Status = CL.Platform_Not_Found_KHR then
      Ada.Text_IO.Put_Line ("No OpenCL platforms found");
      return;
   end if;
   Require_Success (Status);
   if Count = 0 then
      return;
   end if;
   declare
      Platforms : array (1 .. Count) of aliased CL.Platform_ID := [others => CL.Null_Platform];
      Reported : aliased CL.UInt := 0;
   begin
      Require_Success (CL.Get_Platform_IDs (Count, Platforms (1)'Access, Reported'Access));
      for Index in 1 .. CL.UInt'Min (Count, Reported) loop
         declare
            Platform : constant CL.Platform_ID := Platforms (Index);
            Total : aliased CL.UInt := 0;
            Device : aliased CL.Device_ID := CL.Null_Device;
            Result : CL.Int;
         begin
            Ada.Text_IO.Put_Line (Platform_Name (Platform, CL.Platform_Name));
            Result := CL.Get_Device_IDs (Platform, CL.Device_Type_All, 1, Device'Access, Total'Access);
            if Result /= CL.Device_Not_Found then
               Require_Success (Result);
               if Total > 0 then
                  Ada.Text_IO.Put_Line ("  " & Device_Name (Device, CL.Device_Name));
               end if;
            end if;
         end;
      end loop;
   end;
end OpenCL_Discovery;