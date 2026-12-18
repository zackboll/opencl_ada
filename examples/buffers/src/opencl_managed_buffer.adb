--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Text_IO;
with OpenCL.Buffers;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Results;

procedure OpenCL_Managed_Buffer is
   package B renames OpenCL.Buffers;
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package Q renames OpenCL.Command_Queues;
   package R renames OpenCL.Results;
   use Ada.Text_IO;
   use type B.Byte_Array, R.Outcome_Kind;

   function OK (Action : String; Result : R.Outcome) return Boolean is
   begin
      if Result.Kind = R.Success then
         return True;
      end if;
      Put_Line (Standard_Error, Action & ": " & Result.Kind'Image &
                (if Result.Status.Present then " (OpenCL" & Result.Status.Code'Image & ")" else ""));
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      return False;
   end OK;

   procedure Demonstrate (Platform : D.Platform; Device : D.Device) is
      Parent : C.Context;
      Queue : Q.Command_Queue;
      Owner : B.Buffer;
      Name : constant R.Strings.Result := D.Devices.Name (Device);
      Source : aliased constant B.Byte_Array := [-2 => 17, -1 => 215, 0 => 99, 1 => 73,
                                                 2 => 6, 3 => 42, 4 => 93, 5 => 168];
      Update : aliased constant B.Byte_Array := [81 => 254, 82 => 3];
      Actual : aliased B.Byte_Array := [101 .. 108 => 0];
      Expected : constant B.Byte_Array := [17, 215, 99, 254, 3, 42, 93, 168];
      Result : R.Outcome;
   begin
      if not OK ("device name", (Name.Kind, Name.Status)) then return; end if;
      Put_Line ("  Device: " & Name.Value);
      --  Early returns still finalize any owners we opened.
      C.Create (Parent, Platform, [Device], Result);
      if not OK ("create context", Result) then return; end if;
      Q.Create (Queue, Parent, Device, (others => <>), Q.Legacy, Result);
      if not OK ("create queue", Result) then return; end if;
      B.Create (Owner, Parent, Source'Length, B.Read_Only, Result);
      if not OK ("create buffer", Result) then return; end if;
      B.Write (Queue, Owner, 0, Source, Result);
      if not OK ("write full buffer", Result) then return; end if;
      B.Read (Queue, Owner, 0, Actual, Result);
      if not OK ("read full buffer", Result) then return; end if;
      if Actual /= Source then
         Put_Line (Standard_Error, "full transfer data mismatch");
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
         return;
      end if;

      B.Write (Queue, Owner, 3, Update, Result);
      if not OK ("write partial buffer", Result) then return; end if;
      B.Read (Queue, Owner, 0, Actual, Result);
      if not OK ("read updated buffer", Result) then return; end if;
      if Actual /= Expected then
         Put_Line (Standard_Error, "partial transfer data mismatch");
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
         return;
      end if;
      Put_Line ("Full and partial blocking transfers verified byte for byte");

      B.Close (Owner, Result);
      if not OK ("close buffer", Result) then return; end if;
      Q.Close (Queue, Result);
      if not OK ("close queue", Result) then return; end if;
      C.Close (Parent, Result);
      if not OK ("close context", Result) then return; end if;
      Put_Line ("Buffer, queue and context explicitly closed");
   end Demonstrate;

   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
begin
   if not OK ("enumerate platforms", (Platforms.Kind, Platforms.Status)) then return; end if;
   for Platform of Platforms.Value loop
      declare
         Devices : constant D.Devices.Lists.Result := D.Devices.Enumerate (Platform);
      begin
         if Devices.Kind = R.Success then
            Demonstrate (Platform, Devices.Value (Devices.Value'First));
            return;
         elsif Devices.Kind /= R.No_Matching_Devices then
            if not OK ("enumerate devices", (Devices.Kind, Devices.Status)) then return; end if;
         end if;
      end;
   end loop;
   Put_Line (Standard_Error, "No matching OpenCL device");
   Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
end OpenCL_Managed_Buffer;