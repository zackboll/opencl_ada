--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with Interfaces.C;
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

procedure User_Event_Mock is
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
   use type B.Byte_Array, CL.Command_Queue, CL.Command_Type, CL.Context, CL.Event, CL.Int, CL.UInt,
            Interfaces.C.int, R.Outcome_Kind, E.Execution_State, U.Signal_State, A.Submission_State,
            T.Submission_State, T.Transfer_State, T.Preflight_Phase;

   procedure Create_Mode (Mode : CL.UInt; Code : CL.Int := 0)
     with Import, Convention => C, External_Name => "ue_create_mode";
   procedure Set_Fault (Count : CL.UInt; Code : CL.Int) with Import, Convention => C, External_Name => "ue_set_fault";
   procedure Query_Fault (Count : CL.UInt; Code : CL.Int)
     with Import, Convention => C, External_Name => "ue_query_fault";
   procedure Release_Fault (Count : CL.UInt) with Import, Convention => C, External_Name => "ue_release_fault";
   procedure Launch_Fault (Code : CL.Int) with Import, Convention => C, External_Name => "ue_launch_fault";
   procedure Queue_Release_Fault (Count : CL.UInt)
     with Import, Convention => C, External_Name => "ue_queue_release_fault";
   procedure Expect_Abandoned_Queues (Count : CL.UInt)
     with Import, Convention => C, External_Name => "ue_expect_abandoned_queues";
   procedure Arm (Mask : CL.UInt) with Import, Convention => C, External_Name => "ue_arm";
   function Number (Item : CL.Event) return CL.UInt with Import, Convention => C, External_Name => "ue_number";
   function Native_Status (Item : CL.Event) return CL.Int with Import, Convention => C, External_Name => "ue_status";
   function References (Item : CL.Event) return CL.UInt with Import, Convention => C, External_Name => "ue_refs";
   function Ledger_Matches (Expected : Interfaces.C.char_array) return Interfaces.C.int
     with Import, Convention => C, External_Name => "ue_ledger_is";
   procedure Forget with Import, Convention => C, External_Name => "ue_forget";
   procedure Scenario_End (Abandoned : CL.UInt) with Import, Convention => C, External_Name => "ue_scenario_end";
   procedure Totals with Import, Convention => C, External_Name => "ue_totals";

   Abandonment : exception;
   Processed : Natural := 0;
   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
   Platform : constant D.Platform := Platforms.Value (1);
   Devices : constant D.Devices.Lists.Result := D.Devices.Enumerate (Platform, D.Devices.CPU);
   Device : constant D.Device := Devices.Value (1);

   --  Report before unwinding: finalization of a defective owner can make the
   --  native model abort the process before the exception is ever printed.
   procedure Require (Condition : Boolean; Label : String) is
   begin
      if not Condition then
         Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, Label);
         Ada.Text_IO.Flush (Ada.Text_IO.Standard_Error);
         raise Program_Error with Label;
      end if;
   end Require;

   procedure Ledger (Expected : String; Label : String) is
   begin
      Require (Ledger_Matches (Interfaces.C.To_C (Expected)) = 1, "native ledger: " & Label);
   end Ledger;

   function Text (Value : CL.UInt) return String is
      Image : constant String := Value'Image;
   begin
      return Image (Image'First + 1 .. Image'Last);
   end Text;

   function Native (Owner : U.User_Event) return CL.Event is (E.Borrowing.Borrow (U.Borrow (Owner)));
   function Native (Owner : E.Event) return CL.Event is (E.Borrowing.Borrow (E.Borrow (Owner)));

   procedure Check (Result : R.Outcome; Kind : R.Outcome_Kind; Label : String) is
   begin
      Require (Result.Kind = Kind, Label & ": classification " & Result.Kind'Image);
      Require (not Result.Status.Present, Label & ": no native status");
   end Check;

   procedure Check (Result : R.Outcome; Kind : R.Outcome_Kind; Code : CL.Int; Label : String) is
   begin
      Require (Result.Kind = Kind, Label & ": classification " & Result.Kind'Image);
      Require (Result.Status.Present and then Result.Status.Code = Code, Label & ": exact native status");
   end Check;

   --  Close every scenario with the exact reference account.
   procedure Scenario (Label : String; Abandoned : CL.UInt := 0) is
   begin
      Scenario_End (Abandoned);
      Processed := Processed + 1;
      Ada.Text_IO.Put_Line ("PASS: user event fixture: " & Label);
   end Scenario;

   procedure New_Context (Owner : in out C.Context) is
      Result : R.Outcome;
   begin
      C.Create (Owner, Platform, [Device], Result);
      Check (Result, R.Success, "context setup");
   end New_Context;

   procedure New_Queue (Queue : in out Q.Command_Queue; Parent : C.Context) is
      Result : R.Outcome;
   begin
      Q.Create (Queue, Parent, Device, (others => <>), Q.Legacy, Result);
      Check (Result, R.Success, "queue setup");
   end New_Queue;

   procedure New_Gate (Owner : in out U.User_Event; Parent : C.Context) is
      Result : R.Outcome;
   begin
      U.Create (Owner, Parent, Result);
      Check (Result, R.Success, "user event setup");
   end New_Gate;

   procedure Marker (Queue : Q.Command_Queue; After : E.Dependencies; Owner : in out E.Event) is
      Result : R.Outcome;
   begin
      E.Enqueue_Marker (Queue, After, Owner, Result);
      Check (Result, R.Success, CL.Success, "marker");
   end Marker;

   procedure Close (Owner : in out U.User_Event) is
      Result : R.Outcome;
   begin
      U.Close (Owner, Result);
      Check (Result, R.Success, "user event close");
      pragma Assert (not U.Is_Open (Owner) and then U.State (Owner) = U.Closed, "closed owner state");
   end Close;

   procedure Complete (Owner : in out U.User_Event) is
      Result : R.Outcome;
   begin
      U.Complete (Owner, Result);
      Check (Result, R.Success, CL.Success, "complete");
   end Complete;

   procedure Close (Owner : in out E.Event) is
      Result : R.Outcome;
   begin
      E.Close (Owner, Result);
      Check (Result, R.Success, "command event close");
   end Close;

   procedure Creation is
   begin
      declare
         Parent : C.Context;
         Gate : U.User_Event;
         Result : R.Outcome;
      begin
         pragma Assert (not U.Is_Open (Gate) and then U.State (Gate) = U.Closed and then
                          Native (Gate) = CL.Null_Event, "initial owner");
         New_Context (Parent);
         New_Gate (Gate, Parent);
         Ledger ("C:u0 ", "one creation, nothing else");
         pragma Assert (U.Is_Open (Gate) and then U.State (Gate) = U.Unsignaled, "created owner");
         pragma Assert (References (Native (Gate)) = 1, "one owned reference");
         declare
            Status : constant E.Execution_Statuses.Result := U.Execution_Status (Gate);
            Kind : constant E.Command_Types.Result := E.Command_Type (U.Borrow (Gate));
            On_Queue : constant E.Queue_Identities.Result := E.Associated_Queue (U.Borrow (Gate));
            Within : constant E.Context_Identities.Result := E.Associated_Context (U.Borrow (Gate));
            Stamp : constant E.Timestamps.Result := E.Profiling (U.Borrow (Gate), E.Ended);
         begin
            pragma Assert (Status.Kind = R.Success and then Status.Value.State = E.Submitted and then
                             Status.Value.Code = CL.Submitted, "initial status is CL_SUBMITTED");
            pragma Assert (Kind.Kind = R.Success and then Kind.Value = CL.Command_User, "user command type");
            pragma Assert (On_Queue.Kind = R.Success and then On_Queue.Value = CL.Null_Command_Queue, "no queue");
            pragma Assert (Within.Kind = R.Success and then Within.Value = C.Borrow (Parent), "context identity");
            pragma Assert (Stamp.Kind = R.Runtime_Failure and then
                             Stamp.Status.Code = CL.Profiling_Info_Not_Available, "no profiling data");
         end;
         Ledger ("Q:u0 ", "one status query");
         U.Create (Gate, Parent, Result);
         Check (Result, R.Invalid_Argument, "open destination");
         Ledger ("", "open destination makes no native call");
         Complete (Gate);
         Close (Gate);
         Ledger ("S:u0=0 R:u0 ", "complete then release");
      end;
      Ledger ("-c0 ", "context release");
      Scenario ("successful creation, initial status and identity");

      declare
         Parent : C.Context;
         Gate : U.User_Event;
         Result : R.Outcome;
      begin
         U.Create (Gate, Parent, Result);
         Check (Result, R.Invalid_Argument, "closed context");
         U.Complete (Gate, Result);
         Check (Result, R.Invalid_Argument, "complete closed owner");
         U.Fail (Gate, -5, Result);
         Check (Result, R.Invalid_Argument, "fail closed owner");
         U.Close (Gate, Result);
         Check (Result, R.Success, "close of a closed owner is a no-op");
         pragma Assert (U.Execution_Status (Gate).Kind = R.Invalid_Argument, "status of a closed owner");
         Ledger ("", "closed owners make no native call");
      end;
      Scenario ("closed context and closed owner rejected locally");

      for Mode in CL.UInt range 1 .. 4 loop
         declare
            Parent : C.Context;
            Gate : U.User_Event;
            Result : R.Outcome;
         begin
            New_Context (Parent);
            Create_Mode (Mode, (if Mode in 1 | 3 then -123_456_789 else 0));
            U.Create (Gate, Parent, Result);
            case Mode is
               when 1 => Check (Result, R.Runtime_Failure, -123_456_789, "failed creation");
               when 2 => Check (Result, R.Inconsistent_Response, CL.Success, "success with a null event");
               when 3 => Check (Result, R.Inconsistent_Response, -123_456_789, "failure with an event");
               when others => Check (Result, R.Inconsistent_Response, "status never written");
            end case;
            pragma Assert (not U.Is_Open (Gate) and then U.State (Gate) = U.Closed and then
                             Native (Gate) = CL.Null_Event, "no ownership of an invalid reply");
         end;
         Ledger ("C:x -c0 ", "nothing released that was never owned");
         Scenario ("creation reply" & Mode'Image);
      end loop;
   end Creation;

   procedure Signaling is
      Negative : constant array (1 .. 6) of CL.Int := [-1, -14, -19_999, -123_456_789, -2_147_483_647, CL.Int'First];
      Positive_Codes : constant array (1 .. 5) of CL.Int := [1, CL.Submitted, CL.Queued, 16#4000_0000#, CL.Int'Last];
   begin
      for Code of Negative loop
         declare
            Parent : C.Context;
            Gate : U.User_Event;
            Result : R.Outcome;
         begin
            New_Context (Parent);
            New_Gate (Gate, Parent);
            U.Fail (Gate, Code, Result);
            Check (Result, R.Success, CL.Success, "negative signal");
            pragma Assert (U.State (Gate) = U.Failed, "failed owner state");
            Require (Native_Status (Native (Gate)) = Code, "full-width native status");
            declare
               Status : constant E.Execution_Statuses.Result := U.Execution_Status (Gate);
            begin
               pragma Assert (Status.Kind = R.Success and then Status.Value.State = E.Failed and then
                                Status.Value.Code = Code, "exact signed status observed");
            end;
            Ledger ("C:u0 S:u0=" & Code'Image (Code'Image'First .. Code'Image'Last) & " Q:u0 ", "exact forwarding");
            Close (Gate);
            Ledger ("R:u0 ", "resolved close does not query");
         end;
         Forget;
         Scenario ("negative failure status" & Code'Image);
      end loop;

      declare
         Parent : C.Context;
         Gate : U.User_Event;
         Result : R.Outcome;
      begin
         New_Context (Parent);
         New_Gate (Gate, Parent);
         for Code of Positive_Codes loop
            U.Fail (Gate, Code, Result);
            Check (Result, R.Invalid_Argument, "positive status" & Code'Image);
         end loop;
         U.Fail (Gate, CL.Complete, Result);
         Check (Result, R.Invalid_Argument, "Fail never signals success");
         pragma Assert (U.State (Gate) = U.Unsignaled and then Native_Status (Native (Gate)) = CL.Submitted,
                        "invalid status changes nothing");
         Ledger ("C:u0 ", "invalid statuses rejected before native calls");
         Complete (Gate);
         Close (Gate);
         Forget;
      end;
      Forget;
      Scenario ("zero and positive failure statuses rejected locally");

      for First_Fails in Boolean loop
         declare
            Parent : C.Context;
            Gate : U.User_Event;
            Result : R.Outcome;
            Resolved : constant U.Signal_State := (if First_Fails then U.Failed else U.Completed);
         begin
            New_Context (Parent);
            New_Gate (Gate, Parent);
            if First_Fails then
               U.Fail (Gate, -77, Result);
               Check (Result, R.Success, CL.Success, "first signal");
            else
               Complete (Gate);
            end if;
            Forget;
            U.Complete (Gate, Result);
            Check (Result, R.Invalid_Argument, "second completion");
            U.Fail (Gate, -78, Result);
            Check (Result, R.Invalid_Argument, "contradictory failure");
            pragma Assert (U.State (Gate) = Resolved, "first signal is final");
            Ledger ("", "a resolved event is never signaled again");
            Close (Gate);
         end;
         Forget;
         Scenario ("one-time signaling, first signal " & (if First_Fails then "negative" else "complete"));
      end loop;

      declare
         Parent : C.Context;
         Gate : U.User_Event;
         Result : R.Outcome;
      begin
         New_Context (Parent);
         New_Gate (Gate, Parent);
         Forget;
         Set_Fault (1, -6);
         U.Complete (Gate, Result);
         Check (Result, R.Runtime_Failure, -6, "refused completion");
         Require (U.State (Gate) = U.Unsignaled, "no fabricated success");
         Set_Fault (1, -5);
         U.Fail (Gate, -321, Result);
         Check (Result, R.Runtime_Failure, -5, "refused failure");
         pragma Assert (U.State (Gate) = U.Unsignaled, "no fabricated failure");
         U.Fail (Gate, -321, Result);
         Check (Result, R.Success, CL.Success, "explicit recovery");
         pragma Assert (U.State (Gate) = U.Failed, "recovered owner state");
         Ledger ("S:u0=0!-6 S:u0=-321!-5 S:u0=-321 ", "each attempt is one native call");
         Close (Gate);
      end;
      Forget;
      Scenario ("native signaling failure preserved, then explicit recovery");

      declare
         Parent : C.Context;
         Gate : U.User_Event;
         Result : R.Outcome;
      begin
         New_Context (Parent);
         New_Gate (Gate, Parent);
         Forget;
         pragma Assert (CL.Set_User_Event_Status (Native (Gate), CL.Complete) = CL.Success, "external signal");
         U.Fail (Gate, -9, Result);
         Check (Result, R.Runtime_Failure, CL.Invalid_Operation, "contradicting an external signal");
         pragma Assert (U.State (Gate) = U.Unsignaled, "native rejection is not adopted");
         Close (Gate);
         Ledger ("S:u0=0 S:u0=-9!-59 Q:u0 R:u0 ", "close observes the terminal status");
      end;
      Forget;
      Scenario ("externally signaled event is observed by Close");
   end Signaling;

   procedure Closing is
   begin
      declare
         Parent : C.Context;
         Gate : U.User_Event;
         Result : R.Outcome;
         Handle : CL.Event;
      begin
         New_Context (Parent);
         New_Gate (Gate, Parent);
         Handle := Native (Gate);
         Forget;
         U.Close (Gate, Result);
         Check (Result, R.Invalid_Argument, "pending close");
         Require (U.Is_Open (Gate) and then Native (Gate) = Handle and then U.State (Gate) = U.Unsignaled
                          and then References (Handle) = 1 and then Native_Status (Handle) = CL.Submitted,
                        "pending close changes nothing");
         Ledger ("Q:u0 ", "pending close queries once and never signals or releases");
         Query_Fault (1, -4444);
         U.Close (Gate, Result);
         Check (Result, R.Runtime_Failure, -4444, "close query failure");
         pragma Assert (U.Is_Open (Gate) and then References (Handle) = 1, "unqueryable close keeps ownership");
         Ledger ("Q:u0 ", "no release after a failed query");
         Complete (Gate);
         Close (Gate);
         Close (Gate);
         Ledger ("S:u0=0 R:u0 ", "one release, repeated close is a no-op");
      end;
      Forget;
      Scenario ("close refuses an unsignaled event");

      declare
         Parent : C.Context;
         Gate : U.User_Event;
         Result : R.Outcome;
         Handle : CL.Event;
      begin
         New_Context (Parent);
         New_Gate (Gate, Parent);
         Handle := Native (Gate);
         Complete (Gate);
         Forget;
         Release_Fault (2);
         for Attempt in 1 .. 2 loop
            U.Close (Gate, Result);
            Check (Result, R.Runtime_Failure, CL.Out_Of_Resources, "refused release" & Attempt'Image);
            Require (U.Is_Open (Gate) and then Native (Gate) = Handle and then U.State (Gate) = U.Completed
                             and then References (Handle) = 1, "refused release keeps ownership");
         end loop;
         Close (Gate);
         Ledger ("R:u0! R:u0! R:u0 ", "release retry");
      end;
      Forget;
      Scenario ("failed release retains ownership for retry");
   end Closing;

   --  Each case leaves one owner to finalization with the named fault.
   procedure Finalization is
      type Fault is (Signaled, Failed_Signaled, Unsignaled, Refused_Signal, Refused_Signal_Terminal,
                     Refused_Signal_Unqueryable, Refused_Release, Signaled_Refused_Release, Exception_Unwind);
   begin
      for Item in Fault loop
         declare
            Parent : C.Context;
            Result : R.Outcome;
         begin
            New_Context (Parent);
            declare
               Gate : U.User_Event;
            begin
               New_Gate (Gate, Parent);
               Forget;
               case Item is
                  when Signaled => Complete (Gate);
                  when Failed_Signaled =>
                     U.Fail (Gate, -42, Result);
                     Check (Result, R.Success, CL.Success, "signal");
                  when Unsignaled | Exception_Unwind => null;
                  when Refused_Signal => Set_Fault (1, -6);
                  when Refused_Signal_Terminal =>
                     pragma Assert (CL.Set_User_Event_Status (Native (Gate), -55) = CL.Success, "external signal");
                  when Refused_Signal_Unqueryable => Set_Fault (1, -6); Query_Fault (1, -30);
                  when Refused_Release => Release_Fault (1);
                  when Signaled_Refused_Release => Complete (Gate); Release_Fault (1);
               end case;
               if Item = Exception_Unwind then
                  raise Abandonment;
               end if;
            end;
            pragma Assert (Item /= Exception_Unwind, "unwinding expected");
         exception
            when Abandonment => null;
         end;
         case Item is
            when Signaled => Ledger ("S:u0=0 R:u0 -c0 ", "signaled finalization only releases");
            when Failed_Signaled => Ledger ("S:u0=-42 R:u0 -c0 ", "failed finalization only releases");
            when Unsignaled | Exception_Unwind =>
               Ledger ("S:u0=-20020 R:u0 -c0 ", "finalization fails the event, then releases once");
            when Refused_Signal => Ledger ("S:u0=-20020!-6 Q:u0 -c0 ", "refused signal abandons the reference");
            when Refused_Signal_Terminal =>
               Ledger ("S:u0=-55 S:u0=-20020!-59 Q:u0 R:u0 -c0 ", "terminal event is released");
            when Refused_Signal_Unqueryable =>
               Ledger ("S:u0=-20020!-6 Q:u0 -c0 ", "unqueryable event is abandoned");
            when Refused_Release => Ledger ("S:u0=-20020 R:u0! -c0 ", "one finalization release attempt");
            when Signaled_Refused_Release => Ledger ("S:u0=0 R:u0! -c0 ", "one finalization release attempt");
         end case;
         Scenario ("finalization " & Item'Image,
                   (if Item in Refused_Signal | Refused_Signal_Unqueryable | Refused_Release | Signaled_Refused_Release
                    then 1 else 0));
      end loop;
   end Finalization;

   procedure Dependencies is
   begin
      declare
         Parent : C.Context;
         First_Queue, Second_Queue : Q.Command_Queue;
         First, Second, Third : E.Event;
         Gate, Other : U.User_Event;
         Result : R.Outcome;
      begin
         New_Context (Parent);
         New_Queue (First_Queue, Parent);
         New_Queue (Second_Queue, Parent);
         New_Gate (Gate, Parent);
         New_Gate (Other, Parent);
         Forget;
         Marker (First_Queue, [U.Borrow (Gate)], First);
         Marker (Second_Queue, [U.Borrow (Gate), E.Borrow (First)], Second);
         E.Enqueue_Barrier (Second_Queue, [U.Borrow (Other), U.Borrow (Gate)], Third, Result);
         Check (Result, R.Success, CL.Success, "barrier");
         pragma Assert (References (Native (Gate)) = 1, "borrowing never retains");
         Ledger ("M[u0]>e0 M[u0,e0]>e1 B[u1,u0]>e2 ", "exact borrowed identities in order, no flush or wait");
         Complete (Gate);
         Require (Native_Status (Native (First)) = CL.Complete and then
                          Native_Status (Native (Second)) = CL.Complete and then
                          Native_Status (Native (Third)) > CL.Complete, "independent gates");
         U.Fail (Other, -88, Result);
         Check (Result, R.Success, CL.Success, "fail second gate");
         pragma Assert (Native_Status (Native (Third)) < 0, "dependent of a failed gate terminates");
         E.Wait ([E.Borrow (Second), U.Borrow (Gate)], Result);
         Check (Result, R.Success, CL.Success, "wait on user event and dependent");
         E.Wait (U.Borrow (Other), Result);
         Check (Result, R.Runtime_Failure, CL.Exec_Status_Error_For_Events_In_Wait_List, "wait on failed gate");
         Ledger ("S:u0=0 S:u1=-88 w[e1,u0] w[u1] ", "signals and explicit waits only");
         Close (First);
         Close (Second);
         Close (Third);
         Close (Gate);
         Close (Other);
         Ledger ("R:e0 R:e1 R:e2 R:u0 R:u1 ", "exact releases");
      end;
      Forget;
      Scenario ("multiple commands, queues and independent user events");

      declare
         Parent, Foreign : C.Context;
         Queue : Q.Command_Queue;
         Done : E.Event;
         Gate, Stranger : U.User_Event;
         Result : R.Outcome;
      begin
         New_Context (Parent);
         New_Context (Foreign);
         New_Queue (Queue, Parent);
         New_Gate (Gate, Parent);
         New_Gate (Stranger, Foreign);
         Forget;
         E.Enqueue_Marker (Queue, [U.Borrow (Stranger)], Done, Result);
         Check (Result, R.Invalid_Argument, "cross-context marker");
         E.Enqueue_Barrier (Queue, [U.Borrow (Gate), U.Borrow (Stranger)], Done, Result);
         Check (Result, R.Invalid_Argument, "mixed-context barrier");
         E.Wait ([U.Borrow (Gate), U.Borrow (Stranger)], Result);
         Check (Result, R.Invalid_Argument, "mixed-context wait");
         declare
            Closed : U.User_Event;
         begin
            E.Enqueue_Marker (Queue, [U.Borrow (Closed)], Done, Result);
            Check (Result, R.Invalid_Argument, "closed user event identity");
         end;
         pragma Assert (not E.Is_Open (Done), "no command acquired");
         Ledger ("", "rejected dependencies reach no native call");
         Complete (Gate);
         Complete (Stranger);
         Close (Gate);
         Close (Stranger);
      end;
      Forget;
      Scenario ("cross-context and closed dependencies rejected");
   end Dependencies;

   procedure Kernel_Launches is
      Parent : C.Context;
   begin
      New_Context (Parent);
      declare
         Queue : Q.Command_Queue;
         Program : P.Program;
         Kernel : K.Kernel;
         First, Second : E.Event;
         Gate : U.User_Event;
         Launch : A.Submission_Result;
         Result : R.Outcome;
      begin
         New_Queue (Queue, Parent);
         P.Create_From_Source (Program, Parent, "__kernel void k(void) {}", Result);
         Check (Result, R.Success, "program setup");
         K.Create (Kernel, Program, "k", Result);
         Check (Result, R.Success, CL.Success, "kernel setup");
         New_Gate (Gate, Parent);
         Forget;
         A.Enqueue (Queue, Kernel, [4], [U.Borrow (Gate)], First, Launch);
         pragma Assert (Launch.State = A.Accepted, "launch " & Launch.State'Image & " " & Launch.Phase'Image);
         A.Enqueue (Queue, Kernel, [4], [U.Borrow (Gate)], Second, Launch);
         pragma Assert (Launch.State = A.Accepted and then Native_Status (Native (Second)) > CL.Complete);
         Ledger ("N[u0]>e0 N[u0]>e1 ", "two launches gated by one event, no implicit synchronization");
         declare
            Refused : E.Event;
         begin
            Launch_Fault (-5);
            A.Enqueue (Queue, Kernel, [4], [U.Borrow (Gate)], Refused, Launch);
            Require (Launch.State = A.Enqueue_Failed, "rejected gated launch");
         end;
         Ledger ("N[!] ", "a rejected launch without samplers releases nothing");
         Complete (Gate);
         E.Wait (Second, Result);
         Check (Result, R.Success, CL.Success, "wait");
         Ledger ("S:u0=0 w[e1] ", "explicit signal and wait");
         Close (First);
         Close (Second);
         Close (Gate);
         Forget;
      end;
      Forget;
      declare
         Result : R.Outcome;
      begin
         C.Close (Parent, Result);
         pragma Assert (Result.Kind = R.Success, "context close");
      end;
      Forget;
      Scenario ("asynchronous NDRange gated by a user event");
   end Kernel_Launches;

   procedure Transfers is
      Source : constant B.Byte_Array := [for I in 0 .. 7 => B.Byte (200 + I)];
      Initial : constant B.Byte_Array := [for I in 0 .. 7 => B.Byte (I + 1)];
   begin
      for Fails in Boolean loop
         declare
            Parent : C.Context;
            Queue : Q.Command_Queue;
            Memory : B.Buffer;
            Writer, Reader : T.Transfer;
            Gate : U.User_Event;
            Sent : T.Submission_Result;
            Done : T.Completion_Result;
            Clean : T.Cleanup_Result;
            Result : R.Outcome;
            Host : B.Byte_Array (0 .. 7) := [others => 16#5A#];
         begin
            New_Context (Parent);
            New_Queue (Queue, Parent);
            B.Create (Memory, Parent, 64, B.Read_Write, Result);
            Check (Result, R.Success, "buffer setup");
            New_Gate (Gate, Parent);
            Forget;
            T.Enqueue_Write (Queue, Memory, 0, Source, [U.Borrow (Gate)], Writer, Sent);
            pragma Assert (Sent.State = T.Accepted, "gated write " & Sent.State'Image);
            T.Enqueue_Read (Queue, Memory, 0, 8, [T.Borrow (Writer)], Reader, Sent);
            pragma Assert (Sent.State = T.Accepted, "dependent read " & Sent.State'Image);
            Ledger ("+q0 W[u0]>e0 +q0 G[e0]>e1 ", "gated transfers, no implicit flush or wait");
            T.Close (Reader, Clean);
            pragma Assert (Clean.Result.Kind = R.Invalid_Argument, "pending read close refused");
            T.Copy_Result (Reader, Host, Result);
            Check (Result, R.Invalid_Argument, "nothing published while gated");
            T.Poll (Reader, Done);
            pragma Assert (Done.State = T.Pending and then Host = [0 .. 7 => 16#5A#], "still gated");
            Ledger ("Q:e1 ", "poll only");
            if Fails then
               U.Fail (Gate, -31_337, Result);
            else
               U.Complete (Gate, Result);
            end if;
            Check (Result, R.Success, CL.Success, "signal");
            T.Copy_Result (Reader, Host, Result);
            Check (Result, R.Invalid_Argument, "signaling is not host synchronization");
            T.Close (Reader, Clean);
            pragma Assert (Clean.Result.Kind = R.Invalid_Argument, "close before host synchronization");
            T.Wait (Reader, Done);
            if Fails then
               pragma Assert (Done.State = T.Failed, "failed read " & Done.State'Image);
               T.Copy_Result (Reader, Host, Result);
               Check (Result, R.Invalid_Argument, "failed read publishes nothing");
               pragma Assert (Host = [0 .. 7 => 16#5A#], "destination unchanged");
               Ledger ("S:u0=-31337 w[e1] Q:e1 ", "negative path");
            else
               pragma Assert (Done.State = T.Completed, "completed read " & Done.State'Image);
               T.Copy_Result (Reader, Host, Result);
               Check (Result, R.Success, "publication");
               pragma Assert (Host = Source and then Host /= Initial, "gated write became visible");
               Ledger ("S:u0=0 w[e1] ", "success path");
            end if;
            T.Wait (Writer, Done);
            pragma Assert (Done.State = (if Fails then T.Failed else T.Completed), "write " & Done.State'Image);
            T.Close (Writer, Clean);
            pragma Assert (Clean.Result.Kind = R.Success);
            T.Close (Reader, Clean);
            pragma Assert (Clean.Result.Kind = R.Success);
            Close (Gate);
            Forget;
         end;
         Forget;
         Scenario ("nonblocking transfers gated by a user event, " & (if Fails then "failure" else "success"));
      end loop;

      --  The user event is declared after every owner its commands use, so it
      --  is finalized first, and here its signal is accepted; the model aborts
      --  on any earlier non-event release.
      declare
         Parent : C.Context;
         Result : R.Outcome;
      begin
         New_Context (Parent);
         begin
            declare
               Queue : Q.Command_Queue;
               Memory : B.Buffer;
               Writer : T.Transfer;
               Done : E.Event;
               Gate : U.User_Event;
               Sent : T.Submission_Result;
            begin
               New_Queue (Queue, Parent);
               B.Create (Memory, Parent, 64, B.Read_Write, Result);
               New_Gate (Gate, Parent);
               T.Enqueue_Write (Queue, Memory, 0, Source, [U.Borrow (Gate)], Writer, Sent);
               Marker (Queue, [T.Borrow (Writer)], Done);
               Forget;
               raise Abandonment;
            end;
         exception
            when Abandonment => null;
         end;
         Ledger ("S:u0=-20020 R:u0 R:e1 w[e0] Q:e0 R:e0 -q0 -b0 -q0 ", "unwinding resolves the gate first");
         C.Close (Parent, Result);
         Forget;
      end;
      Scenario ("exception unwinding with gated work in flight");

      declare
         Parent : C.Context;
         Queue : Q.Command_Queue;
         Done : E.Event;
         Gate : U.User_Event;
         Result : R.Outcome;
      begin
         New_Context (Parent);
         New_Queue (Queue, Parent);
         New_Gate (Gate, Parent);
         Forget;
         Launch_Fault (-5);
         E.Enqueue_Marker (Queue, [U.Borrow (Gate)], Done, Result);
         Check (Result, R.Runtime_Failure, -5, "rejected dependent enqueue");
         pragma Assert (not E.Is_Open (Done) and then U.State (Gate) = U.Unsignaled, "gate unaffected");
         Ledger ("M[!] ", "no signal or release after a rejected dependent");
         Complete (Gate);
         Close (Gate);
         Forget;
      end;
      Forget;
      Scenario ("rejected dependent enqueue leaves the event unsignaled");
   end Transfers;

   --  Defer_Release: a rejected transfer must release nothing while any command
   --  waits on a user event. The model aborts on a prohibited release.
   Native_Rejection : constant CL.Int := -36;

   procedure Setup (Parent : in out C.Context; Queue : in out Q.Command_Queue; Memory : in out B.Buffer) is
      Result : R.Outcome;
   begin
      New_Context (Parent);
      New_Queue (Queue, Parent);
      B.Create (Memory, Parent, 64, B.Read_Write, Result);
      Check (Result, R.Success, "buffer setup");
   end Setup;

   procedure Require_Deferred (Owner : T.Transfer; Sent : T.Submission_Result) is
      Status : constant T.Status_Report := T.Status (Owner);
   begin
      Require (Sent.State = T.Enqueue_Failed and then Sent.Phase = T.Dispatched, "rejected transfer classification");
      Require (Sent.Acquisition.Kind = R.Runtime_Failure and then Sent.Acquisition.Status.Present
                 and then Sent.Acquisition.Status.Code = Native_Rejection, "original native enqueue status");
      Require (Sent.Rollback_Deferred and then not Sent.Rollback.Status.Present, "no rollback release called");
      Require (Status.State = T.Cleanup_Debt and then Status.Queue_Retained and then not Status.Staging_Held
                 and then not Status.Event_Owned, "deferred reference retained as cleanup debt");
   end Require_Deferred;

   procedure Deferred_Rollback is
      Source : constant B.Byte_Array := [for I in 0 .. 7 => B.Byte (100 + I)];
   begin
      for Fails in Boolean loop
         declare
            Parent : C.Context;
            Queue : Q.Command_Queue;
            Memory : B.Buffer;
         begin
            Setup (Parent, Queue, Memory);
            declare
               Writer, Refused_Write, Refused_Read : T.Transfer;
               Gate : U.User_Event;
               Sent : T.Submission_Result;
               Done : T.Completion_Result;
               Clean : T.Cleanup_Result;
               Result : R.Outcome;
               Host : B.Byte_Array (0 .. 7) := [others => 16#5A#];
            begin
               New_Gate (Gate, Parent);
               Forget;
               T.Enqueue_Write (Queue, Memory, 0, Source, [U.Borrow (Gate)], Writer, Sent);
               Require (Sent.State = T.Accepted, "earlier gated command accepted");
               Launch_Fault (Native_Rejection);
               T.Enqueue_Write (Queue, Memory, 8, Source, E.No_Dependencies, Refused_Write, Sent,
                                On_Rejection => T.Defer_Release);
               Require_Deferred (Refused_Write, Sent);
               Launch_Fault (Native_Rejection);
               T.Enqueue_Read (Queue, Memory, 0, 8, [T.Borrow (Writer)], Refused_Read, Sent,
                               On_Rejection => T.Defer_Release);
               Require_Deferred (Refused_Read, Sent);
               Ledger ("+q0 W[u0]>e0 +q0 W[!] +q0 G[!] ", "no release while the gate is pending");

               T.Wait (Refused_Write, Done);
               T.Synchronize (Refused_Write, Done);
               T.Copy_Result (Refused_Read, Host, Result);
               Check (Result, R.Invalid_Argument, "rejected read publishes nothing");
               Require (Host = [0 .. 7 => 16#5A#], "destination unchanged");
               T.Enqueue_Write (Queue, Memory, 8, Source, E.No_Dependencies, Refused_Write, Sent);
               Require (Sent.Phase = T.Destination, "a deferred owner is not reusable");
               Ledger ("", "completion and reuse leave the debt alone");

               if Fails then
                  U.Fail (Gate, -7_000, Result);
               else
                  U.Complete (Gate, Result);
               end if;
               Check (Result, R.Success, CL.Success, "signal");
               Queue_Release_Fault (1);
               T.Close (Refused_Write, Clean);
               Require (Clean.Result.Kind = R.Runtime_Failure and then Clean.Queue_Release.Status.Code = -5
                          and then Clean.Remaining = T.Cleanup_Debt
                          and then T.Status (Refused_Write).Queue_Retained, "refused deferred release keeps ownership");
               T.Close (Refused_Write, Clean);
               Require (Clean.Result.Kind = R.Success and then Clean.Remaining = T.Empty, "release retry");
               T.Close (Refused_Read, Clean);
               Require (Clean.Result.Kind = R.Success and then Clean.Remaining = T.Empty, "deferred cleanup");
               Ledger ((if Fails then "S:u0=-7000 " else "S:u0=0 ") & "-q0! -q0 -q0 ", "release only after signaling");
               T.Wait (Writer, Done);
               Require (Done.State = (if Fails then T.Failed else T.Completed), "gated write outcome");
               T.Close (Writer, Clean);
               Close (Gate);
            end;
            Forget;
         end;
         Forget;
         Scenario ("deferred rollback then " & (if Fails then "negative" else "successful") & " signal");
      end loop;

      declare
         Parent : C.Context;
         Queue : Q.Command_Queue;
         Memory : B.Buffer;
      begin
         Setup (Parent, Queue, Memory);
         declare
            First_Done, Second_Done : E.Event;
            Refused_Write, Refused_Read : T.Transfer;
            First_Gate, Second_Gate : U.User_Event;
            Sent : T.Submission_Result;
            Clean : T.Cleanup_Result;
         begin
            New_Gate (First_Gate, Parent);
            New_Gate (Second_Gate, Parent);
            Forget;
            Marker (Queue, [U.Borrow (First_Gate)], First_Done);
            Marker (Queue, [U.Borrow (Second_Gate)], Second_Done);
            Launch_Fault (Native_Rejection);
            T.Enqueue_Write (Queue, Memory, 0, Source, [U.Borrow (First_Gate)], Refused_Write, Sent,
                             On_Rejection => T.Defer_Release);
            Require_Deferred (Refused_Write, Sent);
            Complete (First_Gate);
            Launch_Fault (Native_Rejection);
            T.Enqueue_Read (Queue, Memory, 0, 8, E.No_Dependencies, Refused_Read, Sent,
                            On_Rejection => T.Defer_Release);
            Require_Deferred (Refused_Read, Sent);
            Ledger ("M[u0]>e0 M[u1]>e1 +q0 W[!] S:u0=0 +q0 G[!] ", "another pending event keeps releases deferred");
            Complete (Second_Gate);
            T.Close (Refused_Write, Clean);
            T.Close (Refused_Read, Clean);
            Ledger ("S:u1=0 -q0 -q0 ", "release after the last signal");
            Close (First_Done);
            Close (Second_Done);
            Close (First_Gate);
            Close (Second_Gate);
         end;
         Forget;
      end;
      Forget;
      Scenario ("deferred rollback with independent pending user events");

      --  Isolated: only the inner owners are finalized while the gate is still
      --  pending. The gate is resolved natively before any other release.
      declare
         Parent : C.Context;
         Queue : Q.Command_Queue;
         Memory : B.Buffer;
         Stuck : CL.Event;
      begin
         Setup (Parent, Queue, Memory);
         declare
            Done : E.Event;
            Refused : T.Transfer;
            Gate : U.User_Event;
            Sent : T.Submission_Result;
         begin
            New_Gate (Gate, Parent);
            Stuck := Native (Gate);
            Forget;
            Marker (Queue, [U.Borrow (Gate)], Done);
            Launch_Fault (Native_Rejection);
            T.Enqueue_Write (Queue, Memory, 0, Source, E.No_Dependencies, Refused, Sent,
                             On_Rejection => T.Defer_Release);
            Require_Deferred (Refused, Sent);
            Set_Fault (1, -6);
         end;
         Ledger ("M[u0]>e0 +q0 W[!] S:u0=-20020!-6 Q:u0 R:e0 ", "refused finalization signal releases no queue");
         Require (Native_Status (Stuck) > CL.Complete, "dependent work remains blocked");
         pragma Assert (CL.Set_User_Event_Status (Stuck, -1) = CL.Success, "fixture recovery");
         Expect_Abandoned_Queues (1);
      end;
      Forget;
      Scenario ("refused finalization signal with pending work and deferred debt", Abandoned => 1);

      for Retried in Boolean loop
         declare
            Parent : C.Context;
            Queue : Q.Command_Queue;
            Memory : B.Buffer;
         begin
            Setup (Parent, Queue, Memory);
            declare
               Refused : T.Transfer;
               Gate : U.User_Event;
               Sent : T.Submission_Result;
               Clean : T.Cleanup_Result;
            begin
               New_Gate (Gate, Parent);
               Forget;
               Launch_Fault (Native_Rejection);
               T.Enqueue_Write (Queue, Memory, 0, Source, [U.Borrow (Gate)], Refused, Sent,
                                On_Rejection => T.Defer_Release);
               Require_Deferred (Refused, Sent);
               if Retried then
                  Complete (Gate);
                  Queue_Release_Fault (1);
                  T.Close (Refused, Clean);
               end if;
            end;
            Ledger ((if Retried then "+q0 W[!] S:u0=0 -q0! R:u0 " else "+q0 W[!] S:u0=-20020 R:u0 "),
                    "finalization never releases a deferred reference");
            Expect_Abandoned_Queues (1);
         end;
         Forget;
         Scenario ("finalization abandons deferred debt" & (if Retried then " after a refused release" else ""));
      end loop;

      --  The default policy is unchanged: release at once, retry at finalization.
      declare
         Parent : C.Context;
         Queue : Q.Command_Queue;
         Memory : B.Buffer;
      begin
         Setup (Parent, Queue, Memory);
         declare
            Refused : T.Transfer;
            Sent : T.Submission_Result;
         begin
            Forget;
            Launch_Fault (Native_Rejection);
            T.Enqueue_Write (Queue, Memory, 0, Source, E.No_Dependencies, Refused, Sent);
            Require (T.State (Refused) = T.Empty and then not Sent.Rollback_Deferred
                       and then Sent.Rollback.Status.Present, "ordinary rejection releases at once");
            Ledger ("+q0 W[!] -q0 ", "ordinary rollback");
            Launch_Fault (Native_Rejection);
            Queue_Release_Fault (1);
            T.Enqueue_Write (Queue, Memory, 0, Source, E.No_Dependencies, Refused, Sent);
            Require (T.State (Refused) = T.Cleanup_Debt, "ordinary refused rollback");
         end;
         Ledger ("+q0 W[!] -q0! -q0 ", "finalization retries an ordinary release");
      end;
      Forget;
      Scenario ("default policy keeps the ordinary rollback");
   end Deferred_Rollback;

   --  Both tasks meet inside creation, enqueue and signaling, where the model


   --  requires distinct status storage, lists and event identities. Each
   --  task's native ledger is thread-local and compared exactly.
   procedure Concurrent is
      Parent : C.Context;
      Result : R.Outcome;
   begin
      New_Context (Parent);
      declare
         Queue : Q.Command_Queue;

         task type Worker is
            entry Start (Fails : Boolean);
            entry Get (Worked : out Boolean);
         end Worker;
         task body Worker is
            Negative : Boolean;
            Passed : Boolean := False;
         begin
            accept Start (Fails : Boolean) do
               Negative := Fails;
            end Start;
            declare
               Gate : U.User_Event;
               Done : E.Event;
               Output : R.Outcome;
               Handle, Command : CL.Event;
            begin
               New_Gate (Gate, Parent);
               Handle := Native (Gate);
               Marker (Queue, [U.Borrow (Gate)], Done);
               Command := Native (Done);
               if Negative then
                  U.Fail (Gate, -2_000_000_001, Output);
               else
                  U.Complete (Gate, Output);
               end if;
               Check (Output, R.Success, CL.Success, "parallel signal");
               pragma Assert (U.State (Gate) = (if Negative then U.Failed else U.Completed), "parallel state");
               pragma Assert (Native_Status (Handle) = (if Negative then -2_000_000_001 else CL.Complete),
                              "parallel status reaches its own event");
               pragma Assert ((Native_Status (Command) < 0) = Negative, "parallel dependent");
               declare
                  Own : constant String := Text (Number (Handle));
                  Dependent : constant String := Text (Number (Command));
               begin
                  Close (Done);
                  Close (Gate);
                  Ledger ("C:u" & Own & " M[u" & Own & "]>e" & Dependent & " S:u" & Own & "=" &
                            (if Negative then "-2000000001" else "0") & " R:e" & Dependent & " R:u" & Own & " ",
                          "per-task call order");
               end;
               Passed := True;
            exception
               when others => null;
            end;
            accept Get (Worked : out Boolean) do
               Worked := Passed;
            end Get;
         end Worker;
      begin
         New_Queue (Queue, Parent);
         Arm (7);
         declare
            First, Second : Worker;
            One, Two : Boolean;
         begin
            First.Start (False);
            Second.Start (True);
            First.Get (One);
            Second.Get (Two);
            pragma Assert (One and Two, "independent concurrent user events");
         end;
      end;
      C.Close (Parent, Result);
      Forget;
      Scenario ("concurrent independent user events with native rendezvous");
   end Concurrent;
begin
   Creation;
   Signaling;
   Closing;
   Finalization;
   Dependencies;
   Kernel_Launches;
   Transfers;
   Deferred_Rollback;
   Concurrent;
   Totals;
   Ada.Text_IO.Put_Line ("PASS: user event mock:" & Processed'Image & " scripted scenarios");
end User_Event_Mock;
