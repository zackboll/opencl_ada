--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Events.Borrowing;
with OpenCL.Raw;
with OpenCL.Results;

procedure Event_Mock is
   package E renames OpenCL.Events;
   package C renames OpenCL.Contexts;
   package Q renames OpenCL.Command_Queues;
   package D renames OpenCL.Discovery;
   package CL renames OpenCL.Raw;
   package R renames OpenCL.Results;
   use type CL.Command_Queue, CL.Command_Type, CL.Context, CL.Event, CL.Int, CL.UInt, CL.ULong,
            E.Execution_State, R.Outcome_Kind;

   procedure Expect (Kind, Mode, Race : CL.UInt; Queue : CL.Command_Queue; Count : CL.UInt;
                     First : CL.Event := CL.Null_Event; Second : CL.Event := CL.Null_Event)
   with Import, Convention => C, External_Name => "fixture_expect";
   procedure Modes (Info, Profile, Release : CL.UInt := 0; Wait : CL.Int := 0)
   with Import, Convention => C, External_Name => "fixture_modes";
   function Calls (Operation : CL.UInt) return CL.UInt with Import, Convention => C, External_Name => "fixture_calls";
   function Refs (Handle : CL.Event; Class : CL.UInt) return CL.UInt
   with Import, Convention => C, External_Name => "fixture_refs";
   function User_Event (Parent : CL.Context) return CL.Event
   with Import, Convention => C, External_Name => "fixture_user";
   procedure Set_State (Handle : CL.Event; Code : CL.Int) with Import, Convention => C, External_Name => "fixture_state";
   procedure Idle with Import, Convention => C, External_Name => "fixture_idle";
   procedure Drained with Import, Convention => C, External_Name => "fixture_drained";

   Marker : constant := 0;
   Barrier : constant := 1;
   Wait_Op : constant := 2;
   Release_Op : constant := 3;
   Retain_Op : constant := 4;
   Info_Op : constant := 5;
   Queue_Info_Op : constant := 9;
   Processed : Natural := 0;
   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
   Platform : constant D.Platform := Platforms.Value (1);
   Devices : constant D.Devices.Lists.Result := D.Devices.Enumerate (Platform, D.Devices.CPU);
   Device : constant D.Device := Devices.Value (1);

   function Native (Owner : E.Event) return CL.Event is (E.Borrowing.Borrow (E.Borrow (Owner)));

   procedure Check (Result : R.Outcome; Kind : R.Outcome_Kind; Label : String;
                    Native_Status : R.Runtime_Status := (Present => False)) is
   begin
      pragma Assert (Result.Kind = Kind, Label & ": classification " & Result.Kind'Image);
      pragma Assert (Result.Status.Present = Native_Status.Present and then
                       (not Native_Status.Present or else Result.Status.Code = Native_Status.Code), Label & ": status");
   end Check;

   procedure Scenario (Label : String) is
   begin
      Idle;
      Processed := Processed + 1;
      Ada.Text_IO.Put_Line ("PASS: event fixture: " & Label);
   end Scenario;

   procedure New_Context (Owner : in out C.Context) is
      Result : R.Outcome;
   begin
      C.Create (Owner, Platform, [Device], Result);
      Check (Result, R.Success, "context setup");
   end New_Context;

   procedure New_Queue (Queue : in out Q.Command_Queue; Parent : C.Context; Profile : Boolean := True) is
      Result : R.Outcome;
   begin
      Q.Create (Queue, Parent, Device, (Profiling => Profile, others => <>), Q.Legacy, Result);
      Check (Result, R.Success, "queue setup");
   end New_Queue;

   procedure New_Marker (Queue : Q.Command_Queue; Owner : in out E.Event) is
      Result : R.Outcome;
   begin
      Expect (Marker, 0, 0, Q.Borrow (Queue), 0);
      E.Enqueue_Marker (Queue, E.No_Dependencies, Owner, Result);
      Check (Result, R.Success, "create marker", (True, CL.Success));
      pragma Assert (E.Is_Open (Owner), "marker acquired");
   end New_Marker;

   procedure Close (Owner : in out E.Event) is
      Result : R.Outcome;
   begin
      E.Close (Owner, Result);
      Check (Result, R.Success, "close event");
      pragma Assert (not E.Is_Open (Owner) and then Native (Owner) = CL.Null_Event, "owner closed");
   end Close;

   procedure Exercise is
      Parent, Other : C.Context;
      Producer, Consumer, Foreign, Closed_Queue : Q.Command_Queue;
      A, B, X, Destination, Closed : E.Event;
      Result : R.Outcome;
      Null_ID : constant E.Identity := E.Borrow (Closed);
      H, User : CL.Event;
      Before : CL.UInt;
   begin
      New_Context (Parent);
      New_Context (Other);
      New_Queue (Producer, Parent);
      New_Queue (Consumer, Parent);
      New_Queue (Foreign, Other, Profile => False);
      New_Marker (Producer, A);
      New_Marker (Consumer, B);
      New_Marker (Foreign, X);
      pragma Assert (Native (A) /= Native (B) and then Refs (Native (A), 0) = 1 and then Calls (Retain_Op) = 0,
                     "independent application references");
      Scenario ("empty marker and independent owners");

      Expect (Barrier, 0, 0, Q.Borrow (Consumer), 0);
      E.Enqueue_Barrier (Consumer, E.No_Dependencies, Destination, Result);
      Check (Result, R.Success, "empty barrier", (True, CL.Success));
      H := Native (Destination);
      Before := Calls (Release_Op);
      Close (Destination);
      Close (Destination);
      pragma Assert (Calls (Release_Op) = Before + 1 and then Refs (H, 0) = 0 and then Refs (H, 2) = 1,
                     "exact release without implicit command completion");
      Scenario ("empty barrier, explicit and repeated close");

      Before := Calls (Release_Op);
      declare
         Scoped : E.Event;
      begin
         New_Marker (Consumer, Scoped);
         H := Native (Scoped);
      end;
      pragma Assert (Calls (Release_Op) = Before + 1 and then Refs (H, 0) = 0, "scope release once");
      Scenario ("automatic finalization");

      New_Marker (Consumer, Destination);
      H := Native (Destination);
      Modes (Release => 1);
      E.Close (Destination, Result);
      Check (Result, R.Runtime_Failure, "release retry", (True, -3153));
      pragma Assert (E.Is_Open (Destination) and then Native (Destination) = H, "failed release preserves owner");
      Modes;
      Close (Destination);
      Scenario ("release failure and retry");

      Before := Calls (Release_Op);
      declare
         Scoped : E.Event;
      begin
         New_Marker (Consumer, Scoped);
         H := Native (Scoped);
         Modes (Release => 1);
         for I in 1 .. 2 loop
            E.Close (Scoped, Result);
            Check (Result, R.Runtime_Failure, "persistent release", (True, -3153));
            pragma Assert (Native (Scoped) = H);
         end loop;
      end;
      pragma Assert (Calls (Release_Op) = Before + 3 and then Refs (H, 0) = 1, "one failed finalizer release");
      Modes;
      --  Fixture diagnostic cleanup, not part of the managed contract.
      pragma Assert (CL.Release_Event (H) = CL.Success);
      Scenario ("persistent explicit and finalizer release failures");

      New_Marker (Consumer, Destination);
      H := Native (Destination);
      pragma Assert (CL.Retain_Event (H) = CL.Success);
      Close (Destination);
      pragma Assert (Refs (H, 0) = 1 and then E.Associated_Context (E.Borrowing.View (H)).Value = C.Borrow (Parent),
                     "associated context selector after external retain");
      pragma Assert (CL.Release_Event (H) = CL.Success);
      Scenario ("external retain survives Ada owner close");

      Expect (Marker, 0, 0, Q.Borrow (Consumer), 1, Native (A));
      E.Enqueue_Marker (Consumer, [-17 => E.Borrow (A)], Destination, Result);
      Check (Result, R.Success, "single dependency", (True, CL.Success));
      Close (Destination);
      Scenario ("single cross-queue dependency and negative lower bound");

      Expect (Barrier, 0, 0, Q.Borrow (Consumer), 2, Native (B), Native (A));
      E.Enqueue_Barrier (Consumer, [Integer'Last - 1 => E.Borrow (B), Integer'Last => E.Borrow (A)], Destination, Result);
      Check (Result, R.Success, "ordered dependencies", (True, CL.Success));
      pragma Assert (E.Command_Type (E.Borrow (Destination)).Value = CL.Command_Barrier);
      Close (Destination);
      Scenario ("distinct dependencies in caller order at extreme upper bound");

      Expect (Marker, 0, 0, Q.Borrow (Consumer), 2, Native (A), Native (A));
      E.Enqueue_Marker (Consumer, [E.Borrow (A), E.Borrow (A)], Destination, Result);
      Check (Result, R.Success, "repeat dependency", (True, CL.Success));
      Close (Destination);
      Scenario ("repeated dependency identity not deduplicated");

      Before := Calls (Info_Op) + Calls (Queue_Info_Op);
      E.Enqueue_Marker (Consumer, [Null_ID], Destination, Result);
      Check (Result, R.Invalid_Argument, "closed event identity");
      E.Enqueue_Barrier (Closed_Queue, E.No_Dependencies, Destination, Result);
      Check (Result, R.Invalid_Argument, "closed queue");
      E.Enqueue_Marker (Consumer, [E.Borrowing.View (CL.Null_Event)], Destination, Result);
      Check (Result, R.Invalid_Argument, "raw null view");
      E.Enqueue_Marker (Consumer, E.No_Dependencies, A, Result);
      Check (Result, R.Invalid_Argument, "open destination");
      pragma Assert (E.Is_Open (A) and then not E.Is_Open (Destination) and then
                       Before = Calls (Info_Op) + Calls (Queue_Info_Op), "no metadata on preflight rejection");
      Scenario ("closed owner/queue, null identity and open destination rejected locally");

      E.Enqueue_Barrier (Consumer, [E.Borrow (A), E.Borrow (X)], Destination, Result);
      Check (Result, R.Invalid_Argument, "different context enqueue");
      Scenario ("mixed-context enqueue rejected before native dispatch");

      Before := Calls (Info_Op) + Calls (Queue_Info_Op);
      E.Enqueue_Marker (Consumer, [1 .. 65 => E.Borrow (A)], Destination, Result);
      Check (Result, R.Resource_Limit, "excess default dependency length");
      E.Enqueue_Marker (Consumer, [E.Borrow (A)], Destination, Result, (Max_Events => 0, others => <>));
      Check (Result, R.Resource_Limit, "caller count limit");
      pragma Assert (Before = Calls (Info_Op) + Calls (Queue_Info_Op));
      Scenario ("default and caller event limits before metadata or dispatch");

      Modes (Info => 1);
      E.Enqueue_Marker (Consumer, [E.Borrow (A)], Destination, Result);
      Check (Result, R.Runtime_Failure, "dependency metadata", (True, -3150));
      Modes (Info => 5);
      E.Enqueue_Marker (Consumer, [E.Borrow (A)], Destination, Result);
      Check (Result, R.Runtime_Failure, "queue metadata", (True, -3151));
      Modes;
      E.Enqueue_Marker (Consumer, [E.Borrow (A)], Destination, Result,
                        (Information => (Max_Information_Bytes => 0, others => <>), others => <>));
      Check (Result, R.Resource_Limit, "metadata byte budget");
      Scenario ("validation preserves event and queue metadata failures");

      for Mode in CL.UInt range 1 .. 3 loop
         Before := Calls (Release_Op);
         Expect (Marker, Mode, 0, Q.Borrow (Consumer), 1, Native (A));
         E.Enqueue_Marker (Consumer, [E.Borrow (A)], Destination, Result);
         case Mode is
            when 1 => Check (Result, R.Runtime_Failure, "native enqueue failure", (True, -3154));
            when 2 => Check (Result, R.Inconsistent_Response, "null success", (True, CL.Success));
            when others => Check (Result, R.Inconsistent_Response, "non-null failure", (True, -3155));
         end case;
         pragma Assert (not E.Is_Open (Destination) and then Calls (Release_Op) = Before, "no ownership of invalid output");
         Scenario ("native enqueue outcome" & Mode'Image);
      end loop;

      H := Native (A);
      pragma Assert (E.Command_Type (E.Borrow (A)).Value = CL.Command_Marker, "command selector");
      pragma Assert (E.Associated_Queue (E.Borrow (A)).Value = Q.Borrow (Producer), "queue selector");
      pragma Assert (E.Associated_Context (E.Borrow (A)).Value = C.Borrow (Parent), "context selector");
      Modes (Info => 6);
      pragma Assert (E.Reference_Count (E.Borrow (A)).Value = 16#F1E2_D3C4#, "full unsigned count");
      Modes;
      Scenario ("typed metadata selectors and unsigned reference count");

      declare
         Codes : constant array (E.Execution_State) of CL.Int :=
           [E.Queued => CL.Queued, E.Submitted => CL.Submitted, E.Running => CL.Running,
            E.Complete => CL.Complete, E.Failed => CL.Int'First, E.Unrecognized => CL.Int'Last];
      begin
         for State in Codes'Range loop
            Set_State (H, Codes (State));
            declare
               Observation : constant E.Execution_Statuses.Result := E.Execution_Status (E.Borrow (A));
            begin
               pragma Assert (Observation.Kind = R.Success and then Observation.Value.State = State and then
                                Observation.Value.Code = Codes (State), "exact execution state " & State'Image);
            end;
            Scenario ("execution state " & State'Image);
         end loop;
         Set_State (H, CL.Queued);
      end;

      for Mode in CL.UInt range 2 .. 3 loop
         Modes (Info => Mode, Profile => Mode);
         pragma Assert (E.Associated_Context (E.Borrow (A)).Kind = R.Inconsistent_Response, "context size");
         pragma Assert (E.Associated_Queue (E.Borrow (A)).Kind = R.Inconsistent_Response, "queue size");
         pragma Assert (E.Command_Type (E.Borrow (A)).Kind = R.Inconsistent_Response, "command size");
         pragma Assert (E.Reference_Count (E.Borrow (A)).Kind = R.Inconsistent_Response, "reference size");
         pragma Assert (E.Execution_Status (E.Borrow (A)).Kind = R.Inconsistent_Response, "execution size");
         Scenario ("malformed event metadata size" & Mode'Image);
      end loop;
      Modes (Info => 4);
      pragma Assert (E.Associated_Context (E.Borrow (A)).Kind = R.Inconsistent_Response, "null context malformed");
      Modes;
      User := User_Event (C.Borrow (Parent));
      declare
         View : constant E.Identity := E.Borrowing.View (User);
         Associated : constant E.Queue_Identities.Result := E.Associated_Queue (View);
      begin
         pragma Assert (Associated.Kind = R.Success and then Associated.Value = CL.Null_Command_Queue, "absent queue");
         pragma Assert (E.Associated_Context (View).Value = C.Borrow (Parent), "user context");
      end;
      Scenario ("legitimate absent queue differs from null context");

      E.Wait (E.No_Dependencies, Result);
      Check (Result, R.Invalid_Argument, "empty wait rejected");
      E.Wait (Closed, Result);
      Check (Result, R.Invalid_Argument, "closed wait rejected");
      E.Wait ([E.Borrow (A), E.Borrow (X)], Result);
      Check (Result, R.Invalid_Argument, "mixed-context wait rejected");
      E.Wait ([1 .. 65 => E.Borrow (A)], Result);
      Check (Result, R.Resource_Limit, "wait count limit");
      Modes (Info => 1);
      E.Wait (A, Result);
      Check (Result, R.Runtime_Failure, "wait metadata", (True, -3150));
      Modes;
      Scenario ("wait rejection for empty, closed, mixed, excessive and query failure");

      Before := Calls (Wait_Op);
      Modes (Wait => -3156);
      Expect (Wait_Op, 0, 0, CL.Null_Command_Queue, 1, Native (A));
      E.Wait (A, Result);
      Check (Result, R.Runtime_Failure, "native wait failure", (True, -3156));
      pragma Assert (Calls (Wait_Op) = Before + 1 and then E.Is_Open (A) and then Refs (Native (A), 2) = 1);
      Modes;
      Scenario ("exact native wait failure, no retry/release/cancellation");

      Expect (Wait_Op, 0, 0, CL.Null_Command_Queue, 2, Native (B), Native (A));
      E.Wait ([-9 => E.Borrow (B), -8 => E.Borrow (A)], Result);
      Check (Result, R.Success, "native wait success", (True, CL.Success));
      pragma Assert (E.Execution_Status (E.Borrow (A)).Value.State = E.Complete and then Refs (Native (A), 0) = 1);
      Scenario ("ordered multi-event wait and successful completion");

      Expect (Wait_Op, 0, 0, CL.Null_Command_Queue, 65, Native (A), Native (A));
      E.Wait ([-70 .. -6 => E.Borrow (A)], Result, (Max_Events => 65, others => <>));
      Check (Result, R.Success, "caller raised wait count limit", (True, CL.Success));
      Scenario ("full list accepted when caller raises the event limit");

      Set_State (User, -1107);
      Expect (Wait_Op, 0, 0, CL.Null_Command_Queue, 1, User);
      E.Wait (E.Borrowing.View (User), Result);
      Check (Result, R.Runtime_Failure, "negative completion wait", (True, CL.Exec_Status_Error_For_Events_In_Wait_List));
      pragma Assert (E.Execution_Status (E.Borrowing.View (User)).Value.Code = -1107);
      pragma Assert (CL.Release_Event (User) = CL.Success);
      Scenario ("negative completion distinct from wait failure code");

      declare
         Stamps : constant array (E.Profiling_Stage) of E.Timestamp :=
           [0, 16#8012_3456_789A_BCDE#, 16#9FED_CBA9_8765_4321#, E.Timestamp'Last];
      begin
         for Stage in Stamps'Range loop
            declare
               Stamp : constant E.Timestamps.Result := E.Profiling (E.Borrow (A), Stage);
            begin
               pragma Assert (Stamp.Kind = R.Success and then Stamp.Value = Stamps (Stage), "exact profiling timestamp");
            end;
            Scenario ("profiling " & Stage'Image);
         end loop;
      end;
      declare
         Value : constant E.Timestamps.Result := E.Profiling (E.Borrow (X), E.Start);
      begin
         Check ((Value.Kind, Value.Status), R.Runtime_Failure, "unavailable profiling", (True, CL.Profiling_Info_Not_Available));
      end;
      Modes (Profile => 1);
      declare
         Value : constant E.Timestamps.Result := E.Profiling (E.Borrow (A), E.Start);
      begin
         Check ((Value.Kind, Value.Status), R.Runtime_Failure, "native profiling error", (True, -3152));
      end;
      for Mode in CL.UInt range 2 .. 3 loop
         Modes (Profile => Mode);
         pragma Assert (E.Profiling (E.Borrow (A), E.Start).Kind = R.Inconsistent_Response, "profiling size");
      end loop;
      Modes;
      Scenario ("unavailable, failed and malformed profiling queries");

      New_Marker (Producer, Destination);
      H := Native (Destination);
      declare
         Dependent : E.Event;
      begin
         Expect (Barrier, 0, 0, Q.Borrow (Consumer), 1, H);
         E.Enqueue_Barrier (Consumer, [E.Borrow (Destination)], Dependent, Result);
         Check (Result, R.Success, "pending consumer", (True, CL.Success));
         Close (Destination);
         pragma Assert (Refs (H, 0) = 0 and then Refs (H, 1) = 1 and then Refs (H, 2) = 1);
         Expect (Wait_Op, 0, 0, CL.Null_Command_Queue, 1, Native (Dependent));
         E.Wait (Dependent, Result);
         Check (Result, R.Success, "retained dependency wait", (True, CL.Success));
         pragma Assert (Refs (H, 1) = 0 and then Refs (H, 2) = 0);
      end;
      Scenario ("native command and dependency references after producer owner closes");

      declare
         task type Worker is
            entry Start (Index : Positive);
            entry Get (Worked : out Boolean);
         end Worker;
         task body Worker is
            Index_Of_Worker : Positive;
            Owner : E.Event;
            Output : R.Outcome;
            Passed : Boolean := False;
         begin
            accept Start (Index : Positive) do
               Index_Of_Worker := Index;
            end Start;
            declare
               First : constant E.Identity := (if Index_Of_Worker = 1 then E.Borrow (A) else E.Borrow (B));
               Second : constant E.Identity := (if Index_Of_Worker = 1 then E.Borrow (B) else E.Borrow (A));
            begin
               Expect (Marker, (if Index_Of_Worker = 1 then 0 else 3), 1, Q.Borrow (Consumer), 2,
                       E.Borrowing.Borrow (First), E.Borrowing.Borrow (Second));
               E.Enqueue_Marker (Consumer, [First, Second], Owner, Output);
               if Index_Of_Worker = 1 then
                  Check (Output, R.Success, "parallel success", (True, CL.Success));
                  pragma Assert (E.Is_Open (Owner) and then Native (Owner) /= Native (A) and then Native (Owner) /= Native (B));
               else
                  Check (Output, R.Inconsistent_Response, "parallel independent failure", (True, -3155));
                  pragma Assert (not E.Is_Open (Owner));
               end if;
               Passed := True;
            exception
               when others => null;
            end;
            accept Get (Worked : out Boolean) do
               Worked := Passed;
            end Get;
         end Worker;
         First, Second : Worker;
         One, Two : Boolean;
      begin
         First.Start (1);
         Second.Start (2);
         First.Get (One);
         Second.Get (Two);
         pragma Assert (One and Two, "independent native overlap results");
      end;
      Scenario ("concurrent distinct arrays, output pointers, status and handles");
   end Exercise;

   procedure Parent_Lifetime (Explicit : Boolean) is
      Owner : E.Event;
      Context_ID : CL.Context;
      Queue_ID : CL.Command_Queue;
      Result : R.Outcome;
   begin
      declare
         Parent : C.Context;
         Child : Q.Command_Queue;
      begin
         New_Context (Parent);
         New_Queue (Child, Parent);
         Context_ID := C.Borrow (Parent);
         Queue_ID := Q.Borrow (Child);
         New_Marker (Child, Owner);
         if Explicit then
            Q.Close (Child, Result);
            Check (Result, R.Success, "parent queue close");
            C.Close (Parent, Result);
            Check (Result, R.Success, "parent context close");
         end if;
      end;
      pragma Assert (E.Associated_Queue (E.Borrow (Owner)).Value = Queue_ID and then
                       E.Associated_Context (E.Borrow (Owner)).Value = Context_ID, "native parent attachments");
      Expect (Wait_Op, 0, 0, CL.Null_Command_Queue, 1, Native (Owner));
      E.Wait (Owner, Result);
      Check (Result, R.Success, "wait after both parent owners gone", (True, CL.Success));
      Close (Owner);
      Scenario ((if Explicit then "parent explicit closure" else "parent finalization"));
   end Parent_Lifetime;
begin
   Exercise;
   Parent_Lifetime (True);
   Parent_Lifetime (False);
   Drained;
   Ada.Text_IO.Put_Line ("PASS: event mock:" & Processed'Image & " scripted scenarios; multiple assertions per scenario");
end Event_Mock;