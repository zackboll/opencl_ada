--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Environment_Variables;
with Ada.Text_IO;
with OpenCL.Buffers;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Raw;
with OpenCL.Results;
with Map_Live;
with Region_Live;
with System;

procedure Buffer_Live is
   package B renames OpenCL.Buffers;
   package C renames OpenCL.Contexts;
   package CL renames OpenCL.Raw;
   package D renames OpenCL.Discovery;
   package Q renames OpenCL.Command_Queues;
   package R renames OpenCL.Results;
   use type B.Byte_Array, CL.Context, CL.Int, CL.Mem_Flags, CL.Mem_Object_Type, CL.Size_T, D.Count, R.Outcome_Kind;

   function Flag (Name : String) return Boolean is
     (for some I in 1 .. Ada.Command_Line.Argument_Count => Ada.Command_Line.Argument (I) = Name);
   Legacy_Only : constant Boolean := Flag ("--legacy-only");
   --  Assert the two source-confirmed Oclgrind 21.10 deviations exactly.
   Oclgrind_21_10 : constant Boolean := Flag ("--oclgrind-21.10");

   procedure Check (Label : String; Result : R.Outcome) is
   begin
      if Result.Kind /= R.Success then
         raise Program_Error with Label & ": " & Result.Kind'Image &
           (if Result.Status.Present then Result.Status.Code'Image else "");
      end if;
   end Check;

   procedure Metadata (Owner : B.Buffer; Parent : CL.Context; Expected_Size : CL.Size_T;
                       Expected_Flags : CL.Mem_Flags) is
      ID : constant CL.Mem := B.Borrow (Owner);
      Size : CL.Size_T := 0;
      Flags : CL.Mem_Flags := 0;
      Kind : CL.Mem_Object_Type := 0;
      Count : CL.UInt := 0;
      Context : CL.Context := CL.Null_Context;
      procedure Query (Selector : CL.Mem_Info; Bytes : CL.Size_T; Storage : System.Address) is
         Reported : aliased CL.Size_T := 0;
      begin
         pragma Assert (CL.Get_Mem_Object_Info (ID, Selector, Bytes, Storage, Reported'Access) = CL.Success
                        and then Bytes = Reported, "independent Raw memory metadata");
      end Query;
   begin
      Query (CL.Mem_Size, Size'Size / 8, Size'Address);
      Query (CL.Mem_Flags_Info, Flags'Size / 8, Flags'Address);
      Query (CL.Mem_Type, Kind'Size / 8, Kind'Address);
      Query (CL.Mem_Reference_Count, Count'Size / 8, Count'Address);
      Query (CL.Mem_Context, Context'Size / 8, Context'Address);
      pragma Assert (B.Size (Owner).Value = Size and then Size = Expected_Size);
      pragma Assert (B.Flags (Owner).Value = Flags and then Flags = Expected_Flags);
      pragma Assert (B.Object_Type (Owner).Value = Kind and then Kind = CL.Mem_Object_Buffer);
      pragma Assert (B.Reference_Count (Owner).Value = D.Count (Count));
      pragma Assert (B.Associated_Context (Owner).Value = Context and then Context = Parent);
   end Metadata;

   procedure Cycle (Platform : D.Platform; Device : D.Device; Seed : B.Byte; Explicit_Close : Boolean) is
      First_Queue, Replacement, Foreign_Queue : Q.Command_Queue;
      A, Z : B.Buffer;
      Foreign : C.Context;
      Parent_ID : CL.Context;
      Result : R.Outcome;
      Source : aliased constant B.Byte_Array := [-5 => Seed, -4 => 33, -3 => 57, -2 => 219,
                                                 -1 => 8, 0 => 91, 1 => 6, 2 => 223];
      Other : aliased constant B.Byte_Array := [30 => 83, 31 => 177, 32 => 201, 33 => Seed,
                                                34 => 94, 35 => 11, 36 => 0, 37 => 31];
      Patch : aliased constant B.Byte_Array := [-90 => 254, -89 => 32, -88 => Seed];
      Destination : aliased B.Byte_Array := [26 .. 33 => 0];
      Tail : aliased B.Byte_Array := [100 .. 102 => 0];
   begin
      C.Create (Foreign, Platform, [Device], Result); Check ("foreign context", Result);
      Q.Create (Foreign_Queue, Foreign, Device, (others => <>), Q.Legacy, Result); Check ("foreign queue", Result);
      declare
         Parent : C.Context;
      begin
         C.Create (Parent, Platform, [Device], Result); Check ("context", Result);
         Parent_ID := C.Borrow (Parent);
         Q.Create (First_Queue, Parent, Device, (others => <>), Q.Legacy, Result); Check ("first queue", Result);
         Q.Create (Replacement, Parent, Device, (others => <>),
                   (if Legacy_Only then Q.Legacy else Q.With_Properties), Result);
         Check ("second compatible queue", Result);
         B.Create (A, Parent, Source'Length, B.Read_Only, Result); Check ("first buffer", Result);
         B.Create (Z, Parent, Other'Length, B.Write_Only, Result); Check ("second buffer", Result);
         B.Write (First_Queue, A, 0, Source, Result); Check ("first buffer initial write", Result);
         B.Write (First_Queue, Z, 0, Other, Result); Check ("second buffer initial write", Result);
         if Explicit_Close then
            C.Close (Parent, Result); Check ("explicit context close", Result);
         end if;
      end;

      Metadata (A, Parent_ID, Source'Length, CL.Mem_Read_Only);
      Metadata (Z, Parent_ID, Other'Length, CL.Mem_Write_Only);
      B.Read (First_Queue, A, 0, Destination, Result); Check ("first buffer after context closure", Result);
      pragma Assert (Destination = Source);
      B.Read (First_Queue, Z, 0, Destination, Result); Check ("second buffer after context closure", Result);
      pragma Assert (Destination = Other);
      B.Write (First_Queue, A, 2, Patch, Result); Check ("partial update", Result);
      B.Read (First_Queue, A, 0, Destination, Result); Check ("full read after partial update", Result);
      pragma Assert (Destination = [Seed, 33, 254, 32, Seed, 91, 6, 223]);

      B.Close (A, Result); Check ("close first buffer", Result);
      Q.Close (First_Queue, Result); Check ("close originating queue", Result);
      B.Read (Replacement, Z, 0, Destination, Result); Check ("read live buffer using compatible queue", Result);
      pragma Assert (Destination = Other);
      B.Write (Replacement, Z, 5, Patch, Result); Check ("exact boundary write", Result);
      B.Read (Replacement, Z, 5, Tail, Result); Check ("exact boundary read", Result);
      pragma Assert (Tail = Patch);
      B.Read (Replacement, Z, 0, Destination, Result); Check ("read all bytes after boundary write", Result);
      pragma Assert (Destination = [83, 177, 201, Seed, 94, 254, 32, Seed]);

      B.Read (Foreign_Queue, Z, 0, Destination, Result);
      pragma Assert (Result.Kind = R.Invalid_Argument and then not Result.Status.Present, "incompatible queue");
      if Explicit_Close then
         B.Close (Z, Result); Check ("explicit second buffer close", Result);
         Q.Close (Replacement, Result); Check ("explicit replacement queue close", Result);
      end if;
   end Cycle;

   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
begin
   pragma Assert (Ada.Command_Line.Argument_Count = Boolean'Pos (Legacy_Only) + Boolean'Pos (Oclgrind_21_10),
                  "unexpected buffer test argument");
   Check ("platform discovery", (Platforms.Kind, Platforms.Status));
   for Platform of Platforms.Value loop
      declare
         Name : constant R.Strings.Result := D.Platforms.Name (Platform);
         Version : constant R.Strings.Result := D.Platforms.Version (Platform);
         Devices : constant D.Devices.Lists.Result := D.Devices.Enumerate (Platform, D.Devices.CPU);
      begin
         Check ("platform name", (Name.Kind, Name.Status));
         if Name.Value = Ada.Environment_Variables.Value
           ("OPENCL_QUALIFICATION_PLATFORM", "Portable Computing Language")
         then
            Check ("PoCL CPU discovery", (Devices.Kind, Devices.Status));
            Check ("PoCL version", (Version.Kind, Version.Status));
            declare
               Device : constant D.Device := Devices.Value (1);
               Device_Name : constant R.Strings.Result := D.Devices.Name (Device);
               Driver : constant R.Strings.Result := D.Devices.Driver_Version (Device);
            begin
               Check ("CPU name", (Device_Name.Kind, Device_Name.Status));
               Check ("CPU driver", (Driver.Kind, Driver.Status));
               Ada.Text_IO.Put_Line ("Buffer PoCL platform: " & Name.Value & " / " & Version.Value);
               Ada.Text_IO.Put_Line ("Buffer PoCL device: " & Device_Name.Value & " / driver " & Driver.Value);
               for Repeat in 1 .. 8 loop
                  Cycle (Platform, Device, B.Byte (Repeat), Explicit_Close => Repeat mod 2 = 0);
               end loop;
            end;
            Ada.Text_IO.Put_Line ("PASS: PoCL 8 buffer cycles (4 explicit closure, 4 finalization), metadata and bytes");
            Region_Live.Managed_Commands (Platform, Devices.Value (1), Oclgrind_21_10);
            Ada.Text_IO.Put_Line ("PASS: managed synchronous copy and fill match independent CPU expectations");
            Region_Live.Raw_Regions (Platform, Devices.Value (1), Oclgrind_21_10);
            Ada.Text_IO.Put_Line ("PASS: Raw sub-buffers and rectangular transfers match the independent CPU model");
            Map_Live.Mapped_Regions (Platform, Devices.Value (1));
            Ada.Text_IO.Put_Line ("PASS: managed mapped regions match independent CPU expectations");
            return;
         end if;
      end;
   end loop;
   raise Program_Error with "No PoCL CPU device found";
end Buffer_Live;