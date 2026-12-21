--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Exceptions;
with Ada.Text_IO;
with OpenCL.Buffers.Mapping;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Results;

procedure OpenCL_Buffer_Mapping is
   package B renames OpenCL.Buffers;
   package M renames OpenCL.Buffers.Mapping;
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package Q renames OpenCL.Command_Queues;
   package R renames OpenCL.Results;
   use Ada.Text_IO;
   use type B.Byte_Array, M.Map_State, R.Outcome_Kind;

   Size : constant := 48;

   procedure Check (Step : String; Result : R.Outcome) is
   begin
      if Result.Kind /= R.Success then
         raise Program_Error with Step & ": " & Result.Kind'Image &
           (if Result.Status.Present then " (OpenCL" & Result.Status.Code'Image & ")" else "");
      end if;
   end Check;

   --  Map bytes 16 .. 31, access them through the region, unmap explicitly.
   procedure Update_Window (Queue : Q.Command_Queue; Buffer : B.Buffer; Initial, Update : B.Byte_Array) is
      Region : M.Mapped_Region;
      Mapped : M.Map_Result;
      Unmapped : M.Unmap_Result;
      Done : M.Synchronization_Result;
      Cleanup : M.Cleanup_Result;
      Window : B.Byte_Array (1 .. 4) := [others => 0];
      Outcome : R.Outcome;
   begin
      --  Bounded blocking map; the native address is never exposed.
      M.Map (Region, Queue, Buffer, 16, 16, M.Read_Write, Mapped);
      if Mapped.State /= M.Mapped then
         Check ("map at " & Mapped.Rejected_At'Image, Mapped.Validation);
         raise Program_Error with "map failed: " & Mapped.State'Image;
      end if;
      Put_Line ("  Mapped" & M.Length (Region)'Image & " bytes at offset 16 for " & M.Access_Mode (Region)'Image);

      --  Managed byte access, checked against the region bounds.
      M.Read (Region, 0, Window, Outcome); Check ("read mapped bytes", Outcome);
      if Window /= Initial (Initial'First + 16 .. Initial'First + 19) then
         raise Program_Error with "mapped bytes differ from the initial contents";
      end if;
      M.Write (Region, 4, Update, Outcome); Check ("write mapped bytes", Outcome);
      M.Write (Region, 12, Update, Outcome);
      if Outcome.Kind /= R.Invalid_Argument then
         raise Program_Error with "a write past the region end was not rejected";
      end if;
      Put_Line ("  Read 4 bytes, wrote 8 bytes; a write past the region end was rejected locally");

      --  Explicit unmap (host access ends here), then synchronization.
      M.Unmap (Region, Unmapped);
      Check ("unmap " & Unmapped.State'Image, Unmapped.Enqueue);
      M.Synchronize (Region, Done);
      Check ("synchronize " & Done.Region'Image, Done.Result);
      Put_Line ("  Unmap accepted, then completed: " & Done.Region'Image);
      M.Close (Region, Cleanup); Check ("close region", Cleanup.Result);
   end Update_Window;

   procedure Demonstrate (Platform : D.Platform; Device : D.Device) is
      Name : constant R.Strings.Result := D.Devices.Name (Device);
      Initial : aliased constant B.Byte_Array := [for I in 0 .. Size - 1 => B.Byte (I)];
      Update : constant B.Byte_Array (1 .. 8) := [16#A0#, 16#A1#, 16#A2#, 16#A3#, 16#A4#, 16#A5#, 16#A6#, 16#A7#];
      Readback : aliased B.Byte_Array := [0 .. Size - 1 => 0];
      Expected : B.Byte_Array := Initial;
      Parent : C.Context;
      Queue : Q.Command_Queue;
      Buffer : B.Buffer;
      Outcome : R.Outcome;
   begin
      Check ("device name", (Name.Kind, Name.Status));
      Put_Line ("  Device: " & Name.Value);
      C.Create (Parent, Platform, [Device], Outcome); Check ("create context", Outcome);
      Q.Create (Queue, Parent, Device, (others => <>), Q.Legacy, Outcome); Check ("create queue", Outcome);
      B.Create (Buffer, Parent, Size, B.Read_Write, Outcome); Check ("create buffer", Outcome);
      B.Write (Queue, Buffer, 0, Initial, Outcome); Check ("initialize buffer", Outcome);

      Update_Window (Queue, Buffer, Initial, Update);

      --  Blocking readback and an exact, independent verification.
      B.Read (Queue, Buffer, 0, Readback, Outcome); Check ("read back", Outcome);
      Expected (20 .. 27) := Update;
      if Readback /= Expected then
         raise Program_Error with "buffer bytes differ from the independent host calculation";
      end if;
      Put_Line ("  All" & Integer'Image (Size) & " buffer bytes match the independent host calculation");

      --  Scope cleanup: a region left mapped in scope is unmapped and released.
      declare
         Scoped : M.Mapped_Region;
         Mapped : M.Map_Result;
      begin
         M.Map (Scoped, Queue, Buffer, 0, 8, M.Write_Invalidate, Mapped);
         if Mapped.State /= M.Mapped then
            raise Program_Error with "scoped map failed: " & Mapped.State'Image;
         end if;
         M.Write (Scoped, 0, Update, Outcome); Check ("scoped write", Outcome);
      end;  --  Finalization: one unmap, clFinish, then release.
      B.Read (Queue, Buffer, 0, Readback, Outcome); Check ("read back after scope exit", Outcome);
      Expected (0 .. 7) := Update;
      if Readback /= Expected then
         raise Program_Error with "scope cleanup did not unmap the region's writes";
      end if;
      Put_Line ("  Region left in scope was unmapped by finalization; bytes verified");

      B.Close (Buffer, Outcome); Check ("close buffer", Outcome);
      Q.Close (Queue, Outcome); Check ("close queue", Outcome);
      C.Close (Parent, Outcome); Check ("close context", Outcome);
      Put_Line ("Buffer mapping verified; every owner closed");
   end Demonstrate;

   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
begin
   Check ("enumerate platforms", (Platforms.Kind, Platforms.Status));
   for Platform of Platforms.Value loop
      declare
         Devices : constant D.Devices.Lists.Result := D.Devices.Enumerate (Platform);
      begin
         if Devices.Kind = R.Success then
            Demonstrate (Platform, Devices.Value (Devices.Value'First));
            return;
         elsif Devices.Kind /= R.No_Matching_Devices then
            Check ("enumerate devices", (Devices.Kind, Devices.Status));
         end if;
      end;
   end loop;
   raise Program_Error with "no OpenCL device";
exception
   when Error : others =>
      Put_Line (Standard_Error, Ada.Exceptions.Exception_Message (Error));
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
end OpenCL_Buffer_Mapping;
