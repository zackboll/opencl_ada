--  SPDX-License-Identifier: Apache-2.0
--  Native dependency graphs controlled only through managed user events.
--  In every block the user events are declared after all the owners their
--  commands use, so unwinding finalizes them first. Their signal then precedes
--  the non-event releases only if the runtime accepts it.
--  The caller bounds the process with an external timeout.
--
--  --oclgrind-21.10 skips the explicit Flush calls: that simulator blocks in
--  clFlush while a command waits on an unsignaled user event, and runs queued
--  commands on the calling thread when the host waits. Submission by Flush is
--  therefore not exercised there.

with Ada.Command_Line;
with Ada.Environment_Variables;
with Ada.Text_IO; use Ada.Text_IO;
with OpenCL.Buffers;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Events.Borrowing;
with OpenCL.Events.Execution;
with OpenCL.Events.Transfers;
with OpenCL.Events.User_Events;
with OpenCL.Kernels;
with OpenCL.Programs;
with OpenCL.Raw;
with OpenCL.Results;

procedure User_Event_Live is
   package B renames OpenCL.Buffers;
   package C renames OpenCL.Contexts;
   package Q renames OpenCL.Command_Queues;
   package D renames OpenCL.Discovery;
   package E renames OpenCL.Events;
   package A renames E.Execution;
   package T renames E.Transfers;
   package U renames E.User_Events;
   package K renames OpenCL.Kernels;
   package P renames OpenCL.Programs;
   package CL renames OpenCL.Raw;
   package R renames OpenCL.Results;
   use type B.Byte_Array, CL.Command_Type, CL.Int, CL.UInt, R.Outcome_Kind, E.Execution_State,
            U.Signal_State, A.Submission_State, T.Submission_State, T.Transfer_State;

   function Native_Status (Event : CL.Event; Status : access CL.Int) return CL.Int
     with Import, Convention => C, External_Name => "live_status";
   function Native_Type (Event : CL.Event; Kind : access CL.Command_Type) return CL.Int
     with Import, Convention => C, External_Name => "live_command_type";
   function Native_References (Event : CL.Event; Count : access CL.UInt) return CL.Int
     with Import, Convention => C, External_Name => "live_references";

   N : constant := 64;
   Source : constant String :=
     "__kernel void transform(__global const uchar *in, __global uchar *out, uchar add) {" &
     " size_t i = get_global_id(0); out[i] = (uchar)(in[i] * 3 + add); }";
   Input : constant B.Byte_Array := [for I in 0 .. N - 1 => B.Byte ((I * 37 + 11) mod 256)];

   function Transformed (Value : B.Byte; Add : Natural) return B.Byte is
     (B.Byte ((Natural (Value) * 3 + Add) mod 256));

   Simulator : constant Boolean := Ada.Command_Line.Argument_Count = 1 and then
     Ada.Command_Line.Argument (1) = "--oclgrind-21.10";

   Platform : D.Platform;
   Device : D.Device;
   Found : Boolean := False;

   procedure OK (Result : R.Outcome; Label : String) is
   begin
      if Result.Kind /= R.Success then
         raise Program_Error with Label & ": " & Result.Kind'Image &
           (if Result.Status.Present then Result.Status.Code'Image else "");
      end if;
   end OK;

   --  Submit a queue that may hold commands gated by a user event.
   procedure Submit (Queue : Q.Command_Queue; Label : String) is
      Result : R.Outcome;
   begin
      if not Simulator then
         Q.Flush (Queue, Result);
         OK (Result, Label);
      end if;
   end Submit;

   procedure Require (Condition : Boolean; Label : String) is
   begin
      if not Condition then
         raise Program_Error with Label;
      end if;
   end Require;

   function State_Of (Item : E.Identity) return E.Execution_Observation is
      Reply : constant E.Execution_Statuses.Result := E.Execution_Status (Item);
   begin
      OK ((Reply.Kind, Reply.Status), "execution status");
      return Reply.Value;
   end State_Of;

   --  A dependent of an unsignaled user event cannot be running or complete.
   procedure Unresolved (Owner : E.Event; Label : String) is
   begin
      Require (State_Of (E.Borrow (Owner)).State in E.Queued | E.Submitted, Label & " resolved early");
   end Unresolved;

   procedure New_Context (Owner : in out C.Context) is
      Result : R.Outcome;
   begin
      C.Create (Owner, Platform, [Device], Result);
      OK (Result, "context");
   end New_Context;

   procedure New_Queue (Owner : in out Q.Command_Queue; Parent : C.Context) is
      Result : R.Outcome;
   begin
      Q.Create (Owner, Parent, Device, (others => <>), Q.Legacy, Result);
      OK (Result, "queue");
   end New_Queue;

   procedure New_Buffer (Owner : in out B.Buffer; Parent : C.Context; Queue : Q.Command_Queue;
                         Initial : B.Byte_Array) is
      Result : R.Outcome;
      Host : aliased constant B.Byte_Array := Initial;
   begin
      B.Create (Owner, Parent, D.Byte_Count (Initial'Length), B.Read_Write, Result);
      OK (Result, "buffer");
      B.Write (Queue, Owner, 0, Host, Result);
      OK (Result, "initial write");
   end New_Buffer;

   procedure Build (Program : in out P.Program; Parent : C.Context) is
      Result : R.Outcome;
   begin
      P.Create_From_Source (Program, Parent, Source, Result);
      OK (Result, "program");
      OK (P.Build (Program, [Device]), "build");
   end Build;

   procedure Bind (Kernel : in out K.Kernel; Program : P.Program; Source_Buffer, Target : B.Buffer; Add : CL.UChar) is
      Result : R.Outcome;
      Assigned : K.Assignment_Result;
   begin
      K.Create (Kernel, Program, "transform", Result);
      OK (Result, "kernel");
      K.Set_Argument (Kernel, 0, Source_Buffer, Assigned);
      OK (Assigned.Assignment, "input argument");
      K.Set_Argument (Kernel, 1, Target, Assigned);
      OK (Assigned.Assignment, "output argument");
      K.Set_Argument (Kernel, 2, Add, Assigned);
      OK (Assigned.Assignment, "scalar argument");
   end Bind;

   procedure Launch (Queue : Q.Command_Queue; Kernel : K.Kernel; After : E.Dependencies; Owner : in out E.Event) is
      Submitted : A.Submission_Result;
   begin
      A.Enqueue (Queue, Kernel, [N], After, Owner, Submitted);
      Require (Submitted.State = A.Accepted,
               "launch " & Submitted.State'Image & " " & Submitted.Phase'Image);
   end Launch;

   procedure Verify (Queue : Q.Command_Queue; Output : B.Buffer; Expected : B.Byte_Array; Label : String) is
      Host : aliased B.Byte_Array := [for I in Expected'Range => 0];
      Result : R.Outcome;
   begin
      B.Read (Queue, Output, 0, Host, Result);
      OK (Result, Label & " read");
      Require (Host = Expected, Label & ": results differ from the CPU calculation");
   end Verify;

   --  A: submit gated computation, prove it unresolved, signal, verify.
   procedure Successful_Signal is
      Parent : C.Context;
      Gated_Queue, Free_Queue : Q.Command_Queue;
      In_Buffer, Out_Buffer, Free_Buffer : B.Buffer;
      Program : P.Program;
      Gated, Free : K.Kernel;
      Done, Ungated : E.Event;
      Gate : U.User_Event;
      Result : R.Outcome;
      Status : aliased CL.Int := 99;
      Kind : aliased CL.Command_Type := 0;
      Count : aliased CL.UInt := 0;
   begin
      New_Context (Parent);
      New_Queue (Gated_Queue, Parent);
      New_Queue (Free_Queue, Parent);
      New_Buffer (In_Buffer, Parent, Free_Queue, Input);
      New_Buffer (Out_Buffer, Parent, Free_Queue, [0 .. N - 1 => 16#A5#]);
      New_Buffer (Free_Buffer, Parent, Free_Queue, [0 .. N - 1 => 0]);
      Build (Program, Parent);
      Bind (Gated, Program, In_Buffer, Out_Buffer, 19);
      Bind (Free, Program, In_Buffer, Free_Buffer, 1);
      U.Create (Gate, Parent, Result);
      OK (Result, "user event");
      declare
         Handle : constant CL.Event := E.Borrowing.Borrow (U.Borrow (Gate));
      begin
         Require (Native_Status (Handle, Status'Access) = CL.Success and then Status = CL.Submitted,
                  "initial status is not CL_SUBMITTED");
         Require (Native_Type (Handle, Kind'Access) = CL.Success and then Kind = CL.Command_User, "command type");
         Require (Native_References (Handle, Count'Access) = CL.Success and then Count >= 1, "reference count");
      end;
      Launch (Gated_Queue, Gated, [U.Borrow (Gate)], Done);
      Submit (Gated_Queue, "submit gated work");
      --  Independent work completes while the gated command cannot.
      Launch (Free_Queue, Free, E.No_Dependencies, Ungated);
      E.Wait (Ungated, Result);
      OK (Result, "ungated wait");
      Unresolved (Done, "gated computation");
      declare
         Pending : constant E.Execution_Statuses.Result := U.Execution_Status (Gate);
      begin
         Require (Pending.Kind = R.Success and then Pending.Value.State = E.Submitted and then
                    U.State (Gate) = U.Unsignaled, "gate still submitted");
      end;
      U.Close (Gate, Result);
      Require (Result.Kind = R.Invalid_Argument and then U.Is_Open (Gate), "pending close refused");

      U.Complete (Gate, Result);
      OK (Result, "complete");
      E.Wait (Done, Result);
      OK (Result, "gated wait");
      Require (State_Of (E.Borrow (Done)).State = E.Complete, "command completion");
      Require (State_Of (U.Borrow (Gate)).Code = CL.Complete, "user event completion");
      Verify (Free_Queue, Out_Buffer, [for V of Input => Transformed (V, 19)], "gated computation");
      Verify (Free_Queue, Free_Buffer, [for V of Input => Transformed (V, 1)], "ungated computation");
      U.Close (Gate, Result);
      OK (Result, "close user event");
      Put_Line ("  A: success path verified" & Natural'Image (N) & " results against the CPU calculation");
   end Successful_Signal;

   --  B: a distinctive negative status. Terminating a command may leave the
   --  context implementation-defined, so this context is used for nothing else.
   procedure Failed_Signal is
      Failure : constant CL.Int := -12_345;
      Parent : C.Context;
      Queue, Setup : Q.Command_Queue;
      In_Buffer, Out_Buffer : B.Buffer;
      Program : P.Program;
      Kernel : K.Kernel;
      Done : E.Event;
      Gate : U.User_Event;
      Result : R.Outcome;
      Status : aliased CL.Int := 99;
   begin
      New_Context (Parent);
      New_Queue (Queue, Parent);
      New_Queue (Setup, Parent);
      New_Buffer (In_Buffer, Parent, Setup, Input);
      New_Buffer (Out_Buffer, Parent, Setup, [0 .. N - 1 => 16#A5#]);
      Build (Program, Parent);
      Bind (Kernel, Program, In_Buffer, Out_Buffer, 19);
      U.Create (Gate, Parent, Result);
      OK (Result, "user event");
      Launch (Queue, Kernel, [U.Borrow (Gate)], Done);
      Submit (Queue, "submit");
      Unresolved (Done, "command before failure");
      U.Fail (Gate, Failure, Result);
      OK (Result, "fail");
      Require (U.State (Gate) = U.Failed, "owner state");
      Require (State_Of (U.Borrow (Gate)).Code = Failure, "user event lost the exact status");
      Require (Native_Status (E.Borrowing.Borrow (U.Borrow (Gate)), Status'Access) = CL.Success
                 and then Status = Failure, "native observation of the exact status");
      E.Wait (Done, Result);
      Require (Result.Kind = R.Runtime_Failure, "dependent wait reported success");
      declare
         Dependent : constant E.Execution_Observation := State_Of (E.Borrow (Done));
      begin
         Require (Dependent.State = E.Failed and then Dependent.Code < 0, "dependent did not fail");
         Put_Line ("  B: user event" & Failure'Image & "; dependent status" & Dependent.Code'Image &
                     ", wait" & Result.Status.Code'Image);
      end;
      U.Close (Gate, Result);
      OK (Result, "close failed user event");
   end Failed_Signal;

   --  C: gated nonblocking write and read, on both signaling paths.
   procedure Gated_Transfers (Fails : Boolean) is
      Parent : C.Context;
      Queue, Setup : Q.Command_Queue;
      Memory : B.Buffer;
      Writer, Reader : T.Transfer;
      Gate : U.User_Event;
      Sent : T.Submission_Result;
      Seen : T.Completion_Result;
      Clean : T.Cleanup_Result;
      Result : R.Outcome;
      Payload : constant B.Byte_Array := [for V of Input => Transformed (V, 101)];
      Host : B.Byte_Array (0 .. N - 1) := [others => 16#5A#];
      Untouched : constant B.Byte_Array (0 .. N - 1) := [others => 16#5A#];

      procedure Finish (Owner : in out T.Transfer; Label : String) is
         Expected : constant T.Transfer_State := (if Fails then T.Failed else T.Completed);
      begin
         T.Wait (Owner, Seen);
         if Seen.State = T.Failed_Needs_Sync then
            T.Synchronize (Owner, Seen);
         end if;
         Require (Seen.State = Expected, Label & " " & Seen.State'Image & " " & Seen.Result.Kind'Image);
      end Finish;
   begin
      New_Context (Parent);
      New_Queue (Queue, Parent);
      New_Queue (Setup, Parent);
      New_Buffer (Memory, Parent, Setup, Input);
      U.Create (Gate, Parent, Result);
      OK (Result, "user event");
      T.Enqueue_Write (Queue, Memory, 0, Payload, [U.Borrow (Gate)], Writer, Sent);
      Require (Sent.State = T.Accepted, "gated write " & Sent.State'Image);
      T.Enqueue_Read (Queue, Memory, 0, N, [T.Borrow (Writer)], Reader, Sent);
      Require (Sent.State = T.Accepted, "dependent read " & Sent.State'Image);
      Submit (Queue, "submit");

      T.Poll (Reader, Seen);
      Require (Seen.State = T.Pending, "gated read is " & Seen.State'Image);
      T.Copy_Result (Reader, Host, Result);
      Require (Result.Kind = R.Invalid_Argument and then Host = Untouched, "published while gated");
      T.Close (Reader, Clean);
      Require (Clean.Result.Kind = R.Invalid_Argument, "pending transfer closed");

      if Fails then
         U.Fail (Gate, -4_242, Result);
      else
         U.Complete (Gate, Result);
      end if;
      OK (Result, "signal");
      T.Copy_Result (Reader, Host, Result);
      Require (Result.Kind = R.Invalid_Argument and then Host = Untouched,
               "signaling published without host synchronization");
      Finish (Reader, "read");
      T.Copy_Result (Reader, Host, Result);
      if Fails then
         Require (Result.Kind = R.Invalid_Argument and then Host = Untouched, "failed read exposed data");
      else
         OK (Result, "copy result");
         Require (Host = Payload, "gated transfer results differ from the CPU calculation");
      end if;
      Finish (Writer, "write");
      T.Close (Writer, Clean);
      OK (Clean.Result, "close write");
      T.Close (Reader, Clean);
      OK (Clean.Result, "close read");
      U.Close (Gate, Result);
      OK (Result, "close user event");
      Put_Line ("  C: gated nonblocking transfers, " & (if Fails then "failure published nothing"
                                                     else "all" & Natural'Image (N) & " bytes verified"));
   end Gated_Transfers;

   --  D: two queues, two independent user events and several dependents.
   procedure Dependency_Graph is
      Parent : C.Context;
      First_Queue, Second_Queue, Setup : Q.Command_Queue;
      In_Buffer, Middle, Last, Side : B.Buffer;
      Program : P.Program;
      Producer, Consumer, Sibling : K.Kernel;
      Produced, Consumed, Beside, Joined, Barriered : E.Event;
      Left, Right : U.User_Event;
      Result : R.Outcome;
   begin
      New_Context (Parent);
      New_Queue (First_Queue, Parent);
      New_Queue (Second_Queue, Parent);
      New_Queue (Setup, Parent);
      New_Buffer (In_Buffer, Parent, Setup, Input);
      New_Buffer (Middle, Parent, Setup, [0 .. N - 1 => 0]);
      New_Buffer (Last, Parent, Setup, [0 .. N - 1 => 0]);
      New_Buffer (Side, Parent, Setup, [0 .. N - 1 => 0]);
      Build (Program, Parent);
      Bind (Producer, Program, In_Buffer, Middle, 5);
      Bind (Consumer, Program, Middle, Last, 9);
      Bind (Sibling, Program, In_Buffer, Side, 77);
      U.Create (Left, Parent, Result);
      OK (Result, "left gate");
      U.Create (Right, Parent, Result);
      OK (Result, "right gate");

      Launch (First_Queue, Producer, [U.Borrow (Left)], Produced);
      Submit (First_Queue, "submit producer queue");
      --  Waits across queues and on a second, independent user event.
      Launch (Second_Queue, Consumer, [E.Borrow (Produced), U.Borrow (Right)], Consumed);
      Launch (Second_Queue, Sibling, [U.Borrow (Left)], Beside);
      E.Enqueue_Marker (Second_Queue, [E.Borrow (Consumed), E.Borrow (Beside)], Joined, Result);
      OK (Result, "marker");
      E.Enqueue_Barrier (First_Queue, [U.Borrow (Right)], Barriered, Result);
      OK (Result, "barrier");
      Submit (First_Queue, "submit first queue");
      Submit (Second_Queue, "submit second queue");
      Unresolved (Produced, "producer");
      Unresolved (Consumed, "consumer");
      Unresolved (Beside, "sibling");
      Unresolved (Joined, "marker");
      Unresolved (Barriered, "barrier");

      U.Complete (Left, Result);
      OK (Result, "left");
      E.Wait ([E.Borrow (Produced), U.Borrow (Left)], Result);
      OK (Result, "producer wait");
      --  The consumer also needs Right, so it cannot have run.
      Unresolved (Consumed, "consumer after one of two dependencies");
      Unresolved (Joined, "marker after one of two dependencies");
      Unresolved (Barriered, "barrier on the other gate");

      U.Complete (Right, Result);
      OK (Result, "right");
      E.Wait ([E.Borrow (Joined), E.Borrow (Barriered)], Result);
      OK (Result, "final wait");
      Verify (Setup, Last, [for V of Input => Transformed (Transformed (V, 5), 9)], "chain");
      Verify (Setup, Side, [for V of Input => Transformed (V, 77)], "sibling");
      U.Close (Left, Result);
      OK (Result, "close left");
      U.Close (Right, Result);
      OK (Result, "close right");
      Put_Line ("  D: two queues, two user events and five dependents verified");
   end Dependency_Graph;

   --  E: scope exit fails an unsignaled event instead of leaving work gated.
   procedure Finalization_Failure is
      Parent : C.Context;
      Queue : Q.Command_Queue;
      Done : E.Event;
      Result : R.Outcome;
   begin
      New_Context (Parent);
      New_Queue (Queue, Parent);
      declare
         Gate : U.User_Event;
      begin
         U.Create (Gate, Parent, Result);
         OK (Result, "user event");
         E.Enqueue_Marker (Queue, [U.Borrow (Gate)], Done, Result);
         OK (Result, "marker");
         Submit (Queue, "submit");
         Unresolved (Done, "marker");
      end;
      E.Wait (Done, Result);
      Require (Result.Kind = R.Runtime_Failure and then State_Of (E.Borrow (Done)).State = E.Failed,
               "finalization did not terminate the dependent");
      Put_Line ("  E: finalization terminated the dependent with" & State_Of (E.Borrow (Done)).Code'Image);
   end Finalization_Failure;

   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
begin
   for Candidate of Platforms.Value loop
      declare
         Name : constant D.Strings.Result := D.Platforms.Name (Candidate);
         Wanted : constant String := Ada.Environment_Variables.Value ("OPENCL_QUALIFICATION_PLATFORM", "");
         Devices : constant D.Devices.Lists.Result := D.Devices.Enumerate (Candidate, D.Devices.CPU);
      begin
         if not Found and then Devices.Kind = R.Success and then
           (Wanted = "" or else (Name.Kind = R.Success and then Name.Value = Wanted))
         then
            Platform := Candidate;
            Device := Devices.Value (1);
            Found := True;
            Put_Line ("  Platform: " & Name.Value);
         end if;
      end;
   end loop;
   Require (Found, "no OpenCL CPU device");
   Successful_Signal;
   Failed_Signal;
   Gated_Transfers (Fails => False);
   Gated_Transfers (Fails => True);
   Dependency_Graph;
   Finalization_Failure;
   Put_Line ("PASS: live user events: success, failure, transfers, dependency graph and finalization");
exception
   when others =>
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      raise;
end User_Event_Live;
