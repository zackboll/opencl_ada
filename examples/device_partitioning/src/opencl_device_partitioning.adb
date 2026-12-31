--  SPDX-License-Identifier: Apache-2.0
--  Split a device into two sub-devices and compute on each of them.

with Ada.Command_Line;
with Ada.Exceptions;
with Ada.Text_IO; use Ada.Text_IO;
with OpenCL.Buffers;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Devices.Partitioning;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Execution;
with OpenCL.Kernels;
with OpenCL.Programs;
with OpenCL.Raw;
with OpenCL.Results;

procedure OpenCL_Device_Partitioning is
   package B renames OpenCL.Buffers;
   package C renames OpenCL.Contexts;
   package Q renames OpenCL.Command_Queues;
   package D renames OpenCL.Discovery;
   package DD renames D.Devices;
   package S renames OpenCL.Devices.Partitioning;
   package E renames OpenCL.Execution;
   package K renames OpenCL.Kernels;
   package P renames OpenCL.Programs;
   package R renames OpenCL.Results;
   use type B.Byte, R.Outcome_Kind, D.Count, D.Device, DD.Partition_Property, E.Execution_State;

   Source : constant String :=
     "__kernel void transform(__global const uchar *in, __global uchar *out, uchar add) {" &
     " size_t i = get_global_id(0); out[i] = (uchar)(in[i] * 3 + add); }";
   N : constant := 256;

   procedure Check (Step : String; Reply : R.Outcome) is
   begin
      if Reply.Kind /= R.Success then
         raise Program_Error with Step & ": " & Reply.Kind'Image &
           (if Reply.Status.Present then " (OpenCL" & Reply.Status.Code'Image & ")" else "");
      end if;
   end Check;

   function Scheme_Name (Scheme : DD.Partition_Property) return String is
     (if Scheme = DD.Equally then "equally"
      elsif Scheme = DD.By_Counts then "by counts"
      elsif Scheme = DD.By_Affinity_Domain then "by affinity domain"
      else "unknown" & Scheme'Image);

   procedure Print_Capabilities
     (Schemes : DD.Partition_Lists.Result; Maximum : D.Count; Domains : DD.Affinity_Domain) is
   begin
      Put_Line ("  Maximum sub-devices:" & Maximum'Image);
      Put ("  Partition schemes:");
      for Scheme of Schemes.Value loop
         Put (" [" & Scheme_Name (Scheme) & "]");
      end loop;
      Put_Line (if Schemes.Length = 0 then " none" else "");
      Put_Line ("  Affinity domain mask:" & Domains'Image);
   end Print_Capabilities;

   --  Run one kernel on one sub-device and compare with the host calculation.
   procedure Compute
     (Context : C.Context; Program : P.Program; Device : D.Device; Add : Natural) is
      Queue : Q.Command_Queue;
      Kernel : K.Kernel;
      In_Data, Output : B.Buffer;
      Input : aliased constant B.Byte_Array := [for I in 0 .. N - 1 => B.Byte ((I * 5 + Add) mod 256)];
      Host : aliased B.Byte_Array := [0 .. N - 1 => 0];
      Assigned : K.Assignment_Result;
      Result : R.Outcome;
   begin
      Q.Create (Queue, Context, Device, (others => <>), Q.Legacy, Result); Check ("queue", Result);
      K.Create (Kernel, Program, "transform", Result); Check ("kernel", Result);
      B.Create (In_Data, Context, N, B.Read_Only, Result); Check ("input buffer", Result);
      B.Create (Output, Context, N, B.Write_Only, Result); Check ("output buffer", Result);
      B.Write (Queue, In_Data, 0, Input, Result); Check ("write", Result);
      K.Set_Argument (Kernel, 0, In_Data, Assigned); Check ("input argument", Assigned.Assignment);
      K.Set_Argument (Kernel, 1, Output, Assigned); Check ("output argument", Assigned.Assignment);
      K.Set_Argument (Kernel, 2, OpenCL.Raw.UChar (Add), Assigned);
      Check ("scalar argument", Assigned.Assignment);
      declare
         Launch : constant E.Execution_Result := E.Run (Queue, Kernel, [N]);
      begin
         if Launch.State /= E.Completed then
            raise Program_Error with "launch: " & Launch.State'Image;
         end if;
      end;
      B.Read (Queue, Output, 0, Host, Result); Check ("read", Result);
      for I in Host'Range loop
         if Host (I) /= B.Byte ((Natural (Input (I)) * 3 + Add) mod 256) then
            raise Program_Error with "mismatch at" & I'Image;
         end if;
      end loop;
      K.Close (Kernel, Result); Check ("kernel close", Result);
      B.Close (In_Data, Result); Check ("input close", Result);
      B.Close (Output, Result); Check ("output close", Result);
      Q.Close (Queue, Result); Check ("queue close", Result);
   end Compute;

   --  Create two sub-devices of Device with an advertised scheme, then use the
   --  existing context, program, queue and kernel APIs on them.
   procedure Partition (Platform : D.Platform; Device : D.Device; Schemes : DD.Partition_Lists.Result;
                        Units : D.Count) is
      Sub_Devices : S.Sub_Devices;
      Result : S.Partition_Result;
      Half : constant D.Count := Units / 2;
      Equal : constant Boolean := (for some Scheme of Schemes.Value => Scheme = DD.Equally);
   begin
      if Equal then
         S.Partition_Equally (Sub_Devices, Device, Half, Result);
      else
         S.Partition_By_Counts (Sub_Devices, Device, [Units - Half, Half], Result);
      end if;
      Check ("partition " & Result.Stage'Image, Result.Outcome);
      Put_Line ("  Created" & S.Length (Sub_Devices)'Image & " sub-devices " &
                  (if Equal then "equally" else "by counts"));
      for Index in 1 .. S.Length (Sub_Devices) loop
         declare
            Item : constant D.Device := S.Borrow (Sub_Devices, Index);
            Origin : constant DD.Lineages.Result := DD.Parent (Item);
            Own_Units : constant DD.Counts.Result := DD.Compute_Units (Item);
         begin
            Check ("parent", (Origin.Kind, Origin.Status));
            Check ("compute units", (Own_Units.Kind, Own_Units.Status));
            if Origin.Value.Is_Root or else Origin.Value.Parent /= Device then
               raise Program_Error with "unexpected parent identity";
            end if;
            Put_Line ("  Sub-device" & Index'Image & ":" & Own_Units.Value'Image & " compute units");
         end;
      end loop;

      declare
         Devices : constant DD.Device_List := S.Borrow_All (Sub_Devices);
         Context : C.Context;
         Program : P.Program;
         Status : R.Outcome;
      begin
         C.Create (Context, Platform, Devices, Status); Check ("context", Status);
         P.Create_From_Source (Program, Context, Source, Status); Check ("program", Status);
         --  Build for the devices the program reports, then execute on the
         --  sub-device queues. That list should name the sub-devices; PoCL has
         --  been observed to report their root device instead.
         declare
            Targets : constant DD.Lists.Result := P.Associated_Devices (Program);
         begin
            Check ("program devices", (Targets.Kind, Targets.Status));
            Check ("build", P.Build (Program, Targets.Value));
         end;
         for Index in Devices'Range loop
            Compute (Context, Program, Devices (Index), 7 + Index);
            Put_Line ("  Sub-device" & Index'Image & ": all" & Natural'Image (N) &
                        " results match the independent CPU calculation");
         end loop;
         P.Close (Program, Status); Check ("program close", Status);
         C.Close (Context, Status); Check ("context close", Status);
      end;

      --  Explicit checked cleanup. A failure keeps the remaining references
      --  in the owner, where Close can be called again.
      declare
         Status : R.Outcome;
      begin
         S.Close (Sub_Devices, Status); Check ("release sub-devices", Status);
      end;
      Put_Line ("Device partitioning verified; every owner released");
   end Partition;

   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
begin
   Check ("platform discovery", (Platforms.Kind, Platforms.Status));
   for Platform of Platforms.Value loop
      declare
         Devices : constant DD.Lists.Result := DD.Enumerate (Platform, DD.All_Types);
      begin
         if Devices.Kind = R.Success then
            for Device of Devices.Value loop
               declare
                  Name : constant D.Strings.Result := DD.Name (Device);
                  Schemes : constant DD.Partition_Lists.Result := DD.Partition_Properties (Device);
                  Units : constant DD.Counts.Result := DD.Compute_Units (Device);
                  Maximum : constant DD.Counts.Result := DD.Max_Sub_Devices (Device);
                  Domains : constant DD.Domains.Result := DD.Partition_Affinity_Domains (Device);
               begin
                  Check ("device name", (Name.Kind, Name.Status));
                  Put_Line ("  Device: " & Name.Value);
                  --  Devices older than OpenCL 1.2 reject these queries.
                  if Schemes.Kind = R.Success and then Units.Kind = R.Success
                    and then Maximum.Kind = R.Success and then Domains.Kind = R.Success
                  then
                     Print_Capabilities (Schemes, Maximum.Value, Domains.Value);
                     if Units.Value >= 2 and then Maximum.Value >= 2
                       and then (for some Scheme of Schemes.Value =>
                                   Scheme = DD.Equally or else Scheme = DD.By_Counts)
                     then
                        Partition (Platform, Device, Schemes, Units.Value);
                        return;
                     end if;
                  else
                     Put_Line ("  Partition queries are unavailable");
                  end if;
               end;
            end loop;
         end if;
      end;
   end loop;
   Put_Line ("NOT_SUPPORTED: no device can be partitioned equally or by counts; nothing was computed");
exception
   when Error : others =>
      Put_Line (Standard_Error, "Failed: " & Ada.Exceptions.Exception_Message (Error));
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
end OpenCL_Device_Partitioning;
