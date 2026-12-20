--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Text_IO;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Results;

procedure OpenCL_Managed_Queue is
   package Q renames OpenCL.Command_Queues;
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package R renames OpenCL.Results;
   use type Q.Context_Identity, R.Outcome_Kind;
   use Ada.Text_IO;

   function OK (Action : String; Outcome : R.Outcome) return Boolean is
   begin
      if Outcome.Kind = R.Success then
         return True;
      end if;
      Put_Line (Standard_Error, Action & ": " & Outcome.Kind'Image &
                (if Outcome.Status.Present then " (OpenCL" & Outcome.Status.Code'Image & ")" else ""));
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      return False;
   end OK;

   procedure Demonstrate (Platform : D.Platform; Device : D.Device; Path : Q.Creation_Path) is
      Source : C.Context;
      Owner : Q.Command_Queue;
      Result : R.Outcome;
      Name : constant R.Strings.Result := D.Devices.Name (Device);
   begin
      if not OK ("device name", (Name.Kind, Name.Status)) then return; end if;
      Put_Line ("  Device: " & Name.Value);
      C.Create (Source, Platform, [Device], Result);
      if not OK ("create context", Result) then return; end if;

      Q.Create (Owner, Source, Device, (Profiling => True, others => <>), Path, Result);
      if not OK ("create host queue via " & Path'Image, Result) then return; end if;
      declare
         Flags : constant Q.Masks.Result := Q.Properties (Owner);
         Count : constant Q.Counts.Result := Q.Reference_Count (Owner);
      begin
         if not OK ("queue properties", (Flags.Kind, Flags.Status)) or else
           not OK ("queue reference count", (Count.Kind, Count.Status))
         then
            return;
         end if;
         Put_Line ("  Queue property mask:" & Flags.Value'Image);
         Put_Line ("  Queue reference count (observation):" & Count.Value'Image);
      end;
      Q.Flush (Owner, Result);
      if not OK ("flush queue", Result) then return; end if;
      Q.Finish (Owner, Result);
      if not OK ("finish queue", Result) then return; end if;

      declare
         Parent : constant Q.Context_Identity := C.Borrow (Source);
      begin
         C.Close (Source, Result);
         if not OK ("close originating context", Result) then return; end if;
         declare
            View : constant Q.Context_Identities.Result := Q.Associated_Context (Owner);
         begin
            if not OK ("associated context after close", (View.Kind, View.Status)) then return; end if;
            if View.Value /= Parent then
               if not OK ("parent identity changed", (Kind => R.Inconsistent_Response, Status => <>)) then
                  return;
               end if;
            end if;
         end;
      end;
      Q.Finish (Owner, Result);
      if not OK ("finish after context close", Result) then return; end if;
      Put_Line ("  Queue still valid after originating context closed");
      Q.Close (Owner, Result);
      if not OK ("close queue", Result) then return; end if;
      Put_Line ("Queue explicitly closed");
   end Demonstrate;

   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
   Path : Q.Creation_Path := Q.Legacy;
begin
   case Ada.Command_Line.Argument_Count is
      when 0 => null;
      when 1 =>
         if Ada.Command_Line.Argument (1) = "--with-properties" then
            Path := Q.With_Properties;
         else
            Put_Line (Standard_Error, "usage: opencl_managed_queue [--with-properties]");
            Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
            return;
         end if;
      when others =>
         Put_Line (Standard_Error, "usage: opencl_managed_queue [--with-properties]");
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
         return;
   end case;
   if not OK ("enumerate platforms", (Platforms.Kind, Platforms.Status)) then return; end if;
   for Platform of Platforms.Value loop
      declare
         Devices : constant D.Devices.Lists.Result := D.Devices.Enumerate (Platform);
      begin
         if Devices.Kind = R.Success and then Devices.Length > 0 then
            Demonstrate (Platform, Devices.Value (1), Path);
            return;
         elsif Devices.Kind /= R.No_Matching_Devices then
            if not OK ("enumerate devices", (Devices.Kind, Devices.Status)) then return; end if;
         end if;
      end;
   end loop;
   Put_Line (Standard_Error, "No matching OpenCL device");
   Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
end OpenCL_Managed_Queue;