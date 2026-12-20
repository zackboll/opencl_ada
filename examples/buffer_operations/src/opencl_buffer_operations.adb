--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Text_IO;
with OpenCL.Buffers;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Results;

procedure OpenCL_Buffer_Operations is
   package B renames OpenCL.Buffers;
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package Q renames OpenCL.Command_Queues;
   package R renames OpenCL.Results;
   use Ada.Text_IO;
   use type B.Byte_Array, B.Command_State, B.Command_Step, R.Outcome_Kind;

   Size : constant := 64;

   procedure Fail (Message : String) is
   begin
      Put_Line (Standard_Error, Message);
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   end Fail;

   function OK (Action : String; Result : R.Outcome) return Boolean is
   begin
      if Result.Kind = R.Success then
         return True;
      end if;
      Fail (Action & ": " & Result.Kind'Image &
            (if Result.Status.Present then " (OpenCL" & Result.Status.Code'Image & ")" else ""));
      return False;
   end OK;

   --  A command's three phases are reported separately. Only Completed
   --  means the native command and the following clFinish both succeeded.
   function Done (Action : String; Result : B.Command_Result) return Boolean is
      function Image (Status : R.Runtime_Status) return String is
        (if Status.Present then Status.Code'Image else " not called");
   begin
      if Result.State = B.Completed then
         return True;
      end if;
      Fail (Action & ": " & Result.State'Image & ", rejected at " & Result.Rejected_At'Image &
            ", validation " & Result.Validation.Kind'Image & ", enqueue" & Image (Result.Enqueue_Status) &
            ", finish" & Image (Result.Finish_Status));
      return False;
   end Done;

   procedure Demonstrate (Platform : D.Platform; Device : D.Device) is
      Parent : C.Context;
      Queue : Q.Command_Queue;
      Source, Target : B.Buffer;
      Name : constant R.Strings.Result := D.Devices.Name (Device);
      Stripe : aliased constant B.Byte_Array := [16#C0#, 16#FF#, 16#EE#, 16#11#];
      Blank : aliased constant B.Byte_Array := [16#00#];
      Actual : aliased B.Byte_Array := [1 .. Size => 0];
      Expected : B.Byte_Array (1 .. Size) := [others => 0];
      Result : R.Outcome;
      Command : B.Command_Result;
   begin
      if not OK ("device name", (Name.Kind, Name.Status)) then return; end if;
      Put_Line ("  Device: " & Name.Value);
      C.Create (Parent, Platform, [Device], Result);
      if not OK ("create context", Result) then return; end if;
      Q.Create (Queue, Parent, Device, (others => <>), Q.Legacy, Result);
      if not OK ("create queue", Result) then return; end if;
      B.Create (Source, Parent, Size, B.Read_Write, Result);
      if not OK ("create source buffer", Result) then return; end if;
      B.Create (Target, Parent, Size, B.Read_Write, Result);
      if not OK ("create target buffer", Result) then return; end if;

      --  Native fills: a repeated 4-byte stripe on the device, no host writes.
      B.Fill (Queue, Source, Stripe, 0, Size, Command);
      if not Done ("fill source", Command) then return; end if;
      B.Fill (Queue, Target, Blank, 0, Size, Command);
      if not Done ("clear target", Command) then return; end if;
      Put_Line ("  Filled source with a 4-byte pattern and cleared the target");

      --  Partial device-to-device copy: 20 source bytes from offset 8 to 30.
      B.Copy (Queue, Source, Target, 8, 30, 20, Command);
      if not Done ("partial copy", Command) then return; end if;
      Put_Line ("  Copied 20 bytes from source offset 8 to target offset 30");

      --  Blocking readback and an independent host calculation.
      B.Read (Queue, Target, 0, Actual, Result);
      if not OK ("read target", Result) then return; end if;
      for I in 0 .. 19 loop
         Expected (Expected'First + 30 + I) := Stripe (Stripe'First + (8 + I) mod Stripe'Length);
      end loop;
      if Actual /= Expected then
         Fail ("target bytes differ from the independent host calculation");
         return;
      end if;
      Put_Line ("  All 64 target bytes match the independent host calculation");

      --  Same-buffer overlap is rejected locally, before any native call.
      B.Copy (Queue, Target, Target, 30, 32, 8, Command);
      if Command.State /= B.Not_Enqueued or else Command.Rejected_At /= B.Overlap then
         Fail ("overlapping copy was not rejected locally");
         return;
      end if;
      Put_Line ("  Overlapping same-buffer copy rejected locally: " & Command.Rejected_At'Image);

      B.Close (Target, Result);
      if not OK ("close target", Result) then return; end if;
      B.Close (Source, Result);
      if not OK ("close source", Result) then return; end if;
      Q.Close (Queue, Result);
      if not OK ("close queue", Result) then return; end if;
      C.Close (Parent, Result);
      if not OK ("close context", Result) then return; end if;
      Put_Line ("Buffer fill and copy verified; every owner explicitly closed");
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
   Fail ("No matching OpenCL device");
end OpenCL_Buffer_Operations;
