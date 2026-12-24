--  SPDX-License-Identifier: Apache-2.0
--  An application-controlled start signal for a two-queue computation.

with Ada.Command_Line;
with Ada.Exceptions;
with Ada.Text_IO; use Ada.Text_IO;
with OpenCL.Buffers;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Events.Execution;
with OpenCL.Events.Transfers;
with OpenCL.Events.User_Events;
with OpenCL.Kernels;
with OpenCL.Programs;
with OpenCL.Results;

procedure OpenCL_User_Events is
   package D renames OpenCL.Discovery;
   package B renames OpenCL.Buffers;
   package C renames OpenCL.Contexts;
   package Q renames OpenCL.Command_Queues;
   package E renames OpenCL.Events;
   package A renames E.Execution;
   package T renames E.Transfers;
   package U renames E.User_Events;
   package P renames OpenCL.Programs;
   package K renames OpenCL.Kernels;
   package R renames OpenCL.Results;
   use type B.Byte, E.Execution_State, R.Outcome_Kind, A.Submission_State, T.Submission_State,
            T.Transfer_State;

   Source : constant String :=
     "__kernel void triple(__global const uchar *in, __global uchar *out) {" &
     " size_t i = get_global_id(0); out[i] = (uchar)(in[i] * 3); }" &
     "__kernel void offset(__global const uchar *in, __global uchar *out) {" &
     " size_t i = get_global_id(0); out[i] = (uchar)(in[i] + 7); }";
   N : constant := 256;
   Input : constant B.Byte_Array := [for I in 0 .. N - 1 => B.Byte ((I * 5 + 1) mod 256)];

   procedure Check (Step : String; Reply : R.Outcome) is
   begin
      if Reply.Kind /= R.Success then
         raise Program_Error with Step & ": " & Reply.Kind'Image &
           (if Reply.Status.Present then " (OpenCL" & Reply.Status.Code'Image & ")" else "");
      end if;
   end Check;

   function State (Item : E.Identity) return E.Execution_State is
      Reply : constant E.Execution_Statuses.Result := E.Execution_Status (Item);
   begin
      Check ("execution status", (Reply.Kind, Reply.Status));
      return Reply.Value.State;
   end State;

   procedure Compute (Platform : D.Platform; Device : D.Device) is
      Name : constant D.Strings.Result := D.Devices.Name (Device);
      Context : C.Context;
      First_Queue, Second_Queue : Q.Command_Queue;
      Program : P.Program;
      Triple, Offset : K.Kernel;
      In_Data, Middle, Output : B.Buffer;
      Tripled, Shifted : E.Event;
      Read : T.Transfer;
      --  Declared after every owner its commands use, so it is finalized before
      --  them. That orders finalization only: if the native signal were refused,
      --  releasing the other owners would be undefined behavior.
      Start : U.User_Event;
      Result : R.Outcome;
      Assigned : K.Assignment_Result;
      Launched : A.Submission_Result;
      Sent : T.Submission_Result;
      Done : T.Completion_Result;
      Clean : T.Cleanup_Result;
      Host : B.Byte_Array (1 .. N) := [others => 0];
   begin
      Check ("device name", (Name.Kind, Name.Status));
      Put_Line ("  Device: " & Name.Value);
      C.Create (Context, Platform, [Device], Result); Check ("context", Result);
      Q.Create (First_Queue, Context, Device, (others => <>), Q.Legacy, Result); Check ("first queue", Result);
      Q.Create (Second_Queue, Context, Device, (others => <>), Q.Legacy, Result); Check ("second queue", Result);
      P.Create_From_Source (Program, Context, Source, Result); Check ("program", Result);
      Check ("build", P.Build (Program, [Device]));
      K.Create (Triple, Program, "triple", Result); Check ("triple kernel", Result);
      K.Create (Offset, Program, "offset", Result); Check ("offset kernel", Result);
      B.Create (In_Data, Context, N, B.Read_Only, Result); Check ("input buffer", Result);
      B.Create (Middle, Context, N, B.Read_Write, Result); Check ("intermediate buffer", Result);
      B.Create (Output, Context, N, B.Read_Write, Result); Check ("output buffer", Result);
      declare
         Initial : aliased constant B.Byte_Array := Input;
      begin
         B.Write (First_Queue, In_Data, 0, Initial, Result); Check ("write input", Result);
      end;
      K.Set_Argument (Triple, 0, In_Data, Assigned); Check ("triple input", Assigned.Assignment);
      K.Set_Argument (Triple, 1, Middle, Assigned); Check ("triple output", Assigned.Assignment);
      K.Set_Argument (Offset, 0, Middle, Assigned); Check ("offset input", Assigned.Assignment);
      K.Set_Argument (Offset, 1, Output, Assigned); Check ("offset output", Assigned.Assignment);

      U.Create (Start, Context, Result); Check ("user event", Result);
      A.Enqueue (First_Queue, Triple, [N], [U.Borrow (Start)], Tripled, Launched);
      if Launched.State /= A.Accepted then
         raise Program_Error with "triple launch: " & Launched.State'Image;
      end if;
      A.Enqueue (Second_Queue, Offset, [N], [E.Borrow (Tripled)], Shifted, Launched);
      if Launched.State /= A.Accepted then
         raise Program_Error with "offset launch: " & Launched.State'Image;
      end if;
      --  The kernels are gated, so a rejected read must not release anything.
      T.Enqueue_Read (Second_Queue, Output, 0, N, [E.Borrow (Shifted)], Read, Sent,
                      On_Rejection => T.Defer_Release);
      if Sent.State /= T.Accepted then
         if Sent.Rollback_Deferred then
            --  Cancel the gated work, and release only once the signal is
            --  accepted. Otherwise Read abandons its queue reference.
            U.Fail (Start, U.Finalization_Status, Result); Check ("cancel gated work", Result);
            T.Close (Read, Clean); Check ("rejected read cleanup", Clean.Result);
         end if;
         raise Program_Error with "read: " & Sent.State'Image;
      end if;
      if State (E.Borrow (Tripled)) not in E.Queued | E.Submitted
        or else State (E.Borrow (Shifted)) not in E.Queued | E.Submitted
      then
         raise Program_Error with "a gated command ran before the signal";
      end if;
      Put_Line ("  Graph enqueued: user event -> kernel -> kernel -> nonblocking read, not yet started");

      --  Signal first. Some runtimes block in Flush while a command still
      --  waits on an unsignaled user event.
      U.Complete (Start, Result); Check ("signal completion", Result);
      Q.Flush (First_Queue, Result); Check ("submit producer queue", Result);
      T.Wait (Read, Done);
      if Done.State /= T.Completed then
         raise Program_Error with "read did not complete: " & Done.State'Image;
      end if;
      Put_Line ("  User event signaled; dependent commands completed");
      T.Copy_Result (Read, Host, Result); Check ("copy result", Result);
      for I in Host'Range loop
         if Host (I) /= B.Byte ((Natural (Input (I - 1)) * 3 + 7) mod 256) then
            raise Program_Error with "mismatch at" & I'Image;
         end if;
      end loop;
      Put_Line ("  All" & Natural'Image (N) & " results match the independent CPU calculation");

      T.Close (Read, Clean); Check ("read cleanup", Clean.Result);
      E.Close (Tripled, Result); Check ("first kernel event", Result);
      E.Close (Shifted, Result); Check ("second kernel event", Result);
      U.Close (Start, Result); Check ("user event close", Result);
      K.Close (Triple, Result); Check ("triple close", Result);
      K.Close (Offset, Result); Check ("offset close", Result);
      P.Close (Program, Result); Check ("program close", Result);
      B.Close (In_Data, Result); Check ("input close", Result);
      B.Close (Middle, Result); Check ("intermediate close", Result);
      B.Close (Output, Result); Check ("output close", Result);
      Q.Close (First_Queue, Result); Check ("first queue close", Result);
      Q.Close (Second_Queue, Result); Check ("second queue close", Result);
      C.Close (Context, Result); Check ("context close", Result);
      Put_Line ("User event graph verified; every owner released");
   end Compute;

   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
begin
   Check ("platform discovery", (Platforms.Kind, Platforms.Status));
   for Platform of Platforms.Value loop
      declare
         Devices : constant D.Devices.Lists.Result := D.Devices.Enumerate (Platform, D.Devices.All_Types);
      begin
         if Devices.Kind = R.Success then
            Compute (Platform, Devices.Value (1));
            return;
         end if;
      end;
   end loop;
   raise Program_Error with "no OpenCL device";
exception
   when Error : others =>
      Put_Line (Standard_Error, "Failed: " & Ada.Exceptions.Exception_Message (Error));
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
end OpenCL_User_Events;
