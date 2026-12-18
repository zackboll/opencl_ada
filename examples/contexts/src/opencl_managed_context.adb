--  SPDX-License-Identifier: Apache-2.0
with Ada.Command_Line;
with Ada.Text_IO;
with OpenCL.Contexts;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Results;

procedure OpenCL_Managed_Context is
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package DD renames D.Devices;
   package R renames OpenCL.Results;
   use type R.Outcome_Kind;

   procedure Report (Operation : String; Kind : R.Outcome_Kind; Status : R.Runtime_Status) is
   begin
      Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error,
                           Operation & ": " & Kind'Image & (if Status.Present then Status.Code'Image else ""));
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   end Report;

   procedure Run (Platform : D.Platform; Device : D.Device) is
      Owner : C.Context;
      Result : R.Outcome;
   begin
      C.Create (Owner, Platform, [Device], Result);
      if Result.Kind /= R.Success then
         Report ("Create", Result.Kind, Result.Status);
         return;
      end if;
      declare
         Ref : constant C.Counts.Result := C.Reference_Count (Owner);
         Count : constant C.Counts.Result := C.Number_Of_Devices (Owner);
         Devices : constant DD.Lists.Result := C.Associated_Devices (Owner);
         Property : constant C.Platforms.Result := C.Platform_Property (Owner);
      begin
         --  Early returns (e.g. a failed query) finalize Owner automatically.
         if Ref.Kind /= R.Success then
            Report ("Reference count", Ref.Kind, Ref.Status);
            return;
         elsif Count.Kind /= R.Success then
            Report ("Device count", Count.Kind, Count.Status);
            return;
         elsif Devices.Kind /= R.Success then
            Report ("Associated devices", Devices.Kind, Devices.Status);
            return;
         elsif Property.Kind /= R.Success then
            Report ("Platform property", Property.Kind, Property.Status);
            return;
         end if;
         Ada.Text_IO.Put_Line ("  Reference count (observation):" & Ref.Value'Image);
         Ada.Text_IO.Put_Line ("  Device count:" & Count.Value'Image);
         declare
            Name : constant D.Strings.Result := D.Platforms.Name (Property.Value);
         begin
            if Name.Kind /= R.Success then
               Report ("Platform name", Name.Kind, Name.Status);
               return;
            end if;
            Ada.Text_IO.Put_Line ("  Platform property: " & Name.Value);
         end;
         for Item of Devices.Value loop
            declare
               Name : constant D.Strings.Result := DD.Name (Item);
            begin
               if Name.Kind /= R.Success then
                  Report ("Device name", Name.Kind, Name.Status);
                  return;
               end if;
               Ada.Text_IO.Put_Line ("  Device: " & Name.Value);
            end;
         end loop;
      end;
      if Ada.Command_Line.Argument_Count = 1 and then Ada.Command_Line.Argument (1) = "--scope-exit" then
         Ada.Text_IO.Put_Line ("Leaving scope with open owner (automatic cleanup)");
         return;
      end if;
      C.Close (Owner, Result);
      if Result.Kind /= R.Success then
         Report ("Close", Result.Kind, Result.Status);
         return;
      end if;
      Ada.Text_IO.Put_Line ("Context explicitly closed");
   end Run;

   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
begin
   if Platforms.Kind /= R.Success then
      Report ("Discover platforms", Platforms.Kind, Platforms.Status);
      return;
   end if;
   --  Application policy: use the first enumerated CPU device on a platform.
   --  The context API never makes this selection on behalf of callers.
   for Platform of Platforms.Value loop
      declare
         Devices : constant DD.Lists.Result := DD.Enumerate (Platform, DD.CPU);
      begin
         if Devices.Kind = R.Success and then Devices.Length > 0 then
            Run (Platform, Devices.Value (1));
            return;
         elsif Devices.Kind /= R.No_Matching_Devices then
            Report ("Discover CPU devices", Devices.Kind, Devices.Status);
            return;
         end if;
      end;
   end loop;
   Report ("Discover CPU devices", R.No_Matching_Devices, (Present => False));
end OpenCL_Managed_Context;