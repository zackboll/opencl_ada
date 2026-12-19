--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Text_IO;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Events;
with OpenCL.Results;

procedure OpenCL_Managed_Events is
   package Q renames OpenCL.Command_Queues;
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package E renames OpenCL.Events;
   package R renames OpenCL.Results;
   use type E.Execution_State, R.Outcome_Kind;
   use Ada.Text_IO;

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
      Producer, Consumer : Q.Command_Queue;
      Produced, Consumed : E.Event;
      Result : R.Outcome;
   begin
      C.Create (Parent, Platform, [Device], Result);
      if not OK ("context", Result) then return; end if;
      Q.Create (Producer, Parent, Device, (others => <>), Q.Legacy, Result);
      if not OK ("producer queue", Result) then return; end if;
      Q.Create (Consumer, Parent, Device, (Profiling => True, others => <>), Q.Legacy, Result);
      if not OK ("profiling-enabled consumer queue", Result) then return; end if;

      E.Enqueue_Marker (Producer, E.No_Dependencies, Produced, Result);
      if not OK ("producer marker", Result) then return; end if;
      Q.Flush (Producer, Result);
      if not OK ("submit producer queue", Result) then return; end if;
      E.Enqueue_Barrier (Consumer, [E.Borrow (Produced)], Consumed, Result);
      if not OK ("consumer barrier", Result) then return; end if;
      E.Close (Produced, Result);
      if not OK ("release producer event after dependency enqueue", Result) then return; end if;

      E.Wait (Consumed, Result);
      if not OK ("wait for consumer event", Result) then return; end if;
      declare
         Item : constant E.Identity := E.Borrow (Consumed);
         Status : constant E.Execution_Statuses.Result := E.Execution_Status (Item);
      begin
         if not OK ("observe execution status", (Status.Kind, Status.Status)) then return; end if;
         Put_Line ("Consumer execution: " & Status.Value.State'Image & " (OpenCL" & Status.Value.Code'Image & ")");
         if Status.Value.State /= E.Complete then
            Put_Line (Standard_Error, "Expected complete execution after a successful wait");
            Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
            return;
         end if;
         for Stage in E.Profiling_Stage loop
            declare
               Observation : constant E.Timestamps.Result := E.Profiling (Item, Stage);
            begin
               if Observation.Kind = R.Success then
                  Put_Line ("  Profiling " & Stage'Image & ":" & Observation.Value'Image & " device ns");
               else
                  Put_Line ("  Profiling " & Stage'Image & ": " & Observation.Kind'Image &
                              (if Observation.Status.Present then Observation.Status.Code'Image else ""));
               end if;
            end;
         end loop;
      end;

      Q.Close (Producer, Result);
      if not OK ("release producer queue", Result) then return; end if;
      Q.Close (Consumer, Result);
      if not OK ("release consumer queue", Result) then return; end if;
      C.Close (Parent, Result);
      if not OK ("release context", Result) then return; end if;
      Put_Line ("Producer event closed explicitly; consumer event left to finalization");
   end Demonstrate;

   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
begin
   if not OK ("enumerate platforms", (Platforms.Kind, Platforms.Status)) then return; end if;
   for Platform of Platforms.Value loop
      declare
         Devices : constant D.Devices.Lists.Result := D.Devices.Enumerate (Platform);
      begin
         if Devices.Kind = R.Success and then Devices.Length > 0 then
            Demonstrate (Platform, Devices.Value (1));
            return;
         end if;
      end;
   end loop;
   Put_Line (Standard_Error, "No OpenCL device available");
   Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
end OpenCL_Managed_Events;