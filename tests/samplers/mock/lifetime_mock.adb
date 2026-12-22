--  SPDX-License-Identifier: Apache-2.0
--  Lifetimes of image and sampler arguments under commands. Every sampler
--  reference is acquired, released, held or deliberately abandoned; the
--  native model counts each, and abandoned ones are recovered explicitly.
with Ada.Strings.Fixed;
with Ada.Text_IO;
with Mix; use Mix;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Events.Execution;
with OpenCL.Execution;
with OpenCL.Images;
with OpenCL.Kernels;
with OpenCL.Programs;
with OpenCL.Results;
with OpenCL.Samplers;

procedure Lifetime_Mock is
   package Q renames OpenCL.Command_Queues;
   package C renames OpenCL.Contexts;
   package E renames OpenCL.Events;
   package A renames E.Execution;
   package X renames OpenCL.Execution;
   package I renames OpenCL.Images;
   package K renames OpenCL.Kernels;
   package P renames OpenCL.Programs;
   package R renames OpenCL.Results;
   package S renames OpenCL.Samplers;
   use type CL.Int, CL.Mem, CL.Sampler, A.Submission_State, A.Preflight_Phase, R.Outcome_Kind,
            X.Execution_State, X.Validation_Step, Unsigned;

   Context : C.Context;
   Program : P.Program;
   Queue : Q.Command_Queue;

   Settled_Abandoned : Unsigned := 0;

   --  No reference is outstanding, and exactly Abandoned more were given up.
   procedure Settled (Abandoned : Unsigned; Label : String) is
      Acquired, Released, Given_Up : Unsigned;
   begin
      Account (Acquired, Released, Given_Up);
      Check (Acquired = Released + Given_Up and then Given_Up = Settled_Abandoned + Abandoned,
             Label & ": sampler reference account" & Acquired'Image & Released'Image & Given_Up'Image);
      Settled_Abandoned := Given_Up;
   end Settled;

   --  The outstanding native count must equal what the binding reported.
   procedure Reclaim (Sampler : CL.Sampler; Reported : Natural; Label : String) is
   begin
      Check (Refs (Sampler) = Unsigned (Reported), Label & ": reported abandonment" & Refs (Sampler)'Image);
      for Index in 1 .. Reported loop
         Recover (CL.Null_Kernel, CL.Null_Mem, Sampler);
      end loop;
   end Reclaim;

   function Name (Sampler : CL.Sampler) return String is
      Text : constant String := Number (Sampler)'Image;
   begin
      return "s" & Text (Text'First + 1 .. Text'Last) & " ";
   end Name;

   procedure Flush_Ledger is
      Ignored : constant String := Take;
   begin
      null;
   end Flush_Ledger;

   --  Image at index 0, one sampler at indices 1 and 2. The original owners
   --  go out of scope here: only the kernel holds the objects afterwards.
   procedure Bind (Kernel : in out K.Kernel; Image_ID : out CL.Mem; Sampler_ID : out CL.Sampler) is
      Image : I.Image;
      Sampler : S.Sampler;
      Result : R.Outcome;
      Reply : K.Assignment_Result;
   begin
      if not K.Is_Open (Kernel) then
         K.Create (Kernel, Program, "lifetime", Result);
         OK (Result, "kernel");
         Count (K.Borrow (Kernel), 3);
      end if;
      I.Create_2D (Image, Context, I.To_Format (I.RGBA_Unsigned_Int8), 4, 4, I.Read_Only, Result);
      OK (Result, "image");
      S.Create (Sampler, Context, False, S.Clamp, S.Nearest, Result);
      OK (Result, "sampler");
      Image_ID := I.Borrow (Image);
      Sampler_ID := S.Borrow (Sampler);
      K.Set_Argument (Kernel, 0, Image, Reply);
      OK (Reply.Assignment, "bind image");
      for Index in CL.UInt range 1 .. 2 loop
         K.Set_Argument (Kernel, Index, Sampler, Reply);
         OK (Reply.Assignment, "bind sampler");
      end loop;
   end Bind;

   procedure Launch (Kernel : K.Kernel; Owner : in out E.Event; Result : out A.Submission_Result) is
   begin
      A.Enqueue (Queue, Kernel, [4], E.No_Dependencies, Owner, Result);
   end Launch;

   procedure Close (Kernel : in out K.Kernel) is
      Result : R.Outcome;
   begin
      K.Close (Kernel, Result);
      OK (Result, "kernel close");
   end Close;

   procedure Pending_Commands (Terminal : CL.Int) is
      Kernel : K.Kernel;
      First, Second : E.Event;
      Image_1, Image_2 : CL.Mem;
      Sampler_1, Sampler_2 : CL.Sampler;
      Submission : A.Submission_Result;
      Result : R.Outcome;
      Native_First, Native_Second : CL.Event;
      --  Submitted, running and an unrecognized nonnegative status.
      Non_Terminal : constant array (1 .. 3) of CL.Int := [CL.Submitted, CL.Running, 9];
   begin
      Bind (Kernel, Image_1, Sampler_1);
      Flush_Ledger;
      Launch (Kernel, First, Submission);
      Native_First := Last_Event;
      Check (Submission.State = A.Accepted and then E.Is_Open (First) and then E.Holds_Samplers (First),
             "accepted launch holds its samplers");
      --  Retain before the enqueue: one reference per sampler slot.
      declare
         Line : constant String := Take;
      begin
         Check (Line'Length > 2 and then Line (Line'First .. Line'First + 1) = "+s"
                and then Line (Line'Last - 1) = 'E', "sampler retained before enqueue: " & Line);
      end;
      Check (Refs (Sampler_1) = 4, "one command reference per bound slot");

      --  Replace both arguments, then launch again with other objects.
      Bind (Kernel, Image_2, Sampler_2);
      Check (Refs (Sampler_1) = 2 and then Refs (Image_1) = 0,
             "replacement releases only the kernel's references");
      Launch (Kernel, Second, Submission);
      Native_Second := Last_Event;
      Check (Submission.State = A.Accepted and then Refs (Sampler_2) = 4, "second snapshot");
      Close (Kernel);
      Check (Refs (Sampler_1) = 2 and then Refs (Sampler_2) = 2 and then Refs (Image_1) = 0,
             "kernel closure leaves the command references");
      Flush_Ledger;
      E.Close (First, Result);
      Check (Result.Kind = R.Invalid_Argument and then E.Is_Open (First) and then E.Holds_Samplers (First),
             "close of a pending command released samplers");
      Expect_Ledger ("qe ", "pending close made a release");
      A.Enqueue (Queue, Kernel, [4], E.No_Dependencies, First, Submission);
      Check (Submission.State = A.Validation_Rejected, "pending event reused");
      Expect_Ledger ("", "reused destination reached native");

      Status_Code (CL.Out_Of_Resources);
      E.Close (First, Result);
      Check (Native (Result, CL.Out_Of_Resources) and then E.Holds_Samplers (First) and then Refs (Sampler_1) = 2,
             "failed status query released samplers");
      Expect_Ledger ("qe ", "failed status query");
      Status_Code (CL.Success);

      for Code of Non_Terminal loop
         Set_Status (Native_First, Code);
         E.Close (First, Result);
         Check (Result.Kind = R.Invalid_Argument and then Refs (Sampler_1) = 2,
                "non-terminal status released samplers" & Code'Image);
      end loop;
      Set_Status (Native_First, CL.Queued);

      --  A failed wait establishes nothing.
      Wait_Code (CL.Out_Of_Resources);
      E.Wait (First, Result);
      Check (Native (Result, CL.Out_Of_Resources), "failed wait status");
      E.Close (First, Result);
      Check (Result.Kind = R.Invalid_Argument and then Refs (Sampler_1) = 2, "failed wait released samplers");
      Wait_Code (CL.Success);
      Flush_Ledger;

      --  Completion reads the sampler, so it must still exist here.
      Complete (Native_First, Terminal);
      Complete (Native_Second, Terminal);
      --  Host synchronization, which reports abnormal termination as -14.
      E.Wait (First, Result);
      Check (Native (Result, (if Terminal < 0 then CL.Exec_Status_Error_For_Events_In_Wait_List else CL.Success))
             and then Refs (Sampler_1) = 2, "synchronization releases nothing by itself");
      Flush_Ledger;
      Fail_Release (Sampler_1, 1);
      E.Close (First, Result);
      Check (Native (Result, CL.Out_Of_Host_Memory) and then E.Is_Open (First) and then E.Holds_Samplers (First)
             and then Refs (Sampler_1) = 1, "refused release keeps its obligation and the event");
      E.Close (First, Result);
      Check (Result.Kind = R.Success and then not E.Is_Open (First) and then not E.Holds_Samplers (First)
             and then Refs (Sampler_1) = 0, "retry releases exactly the rest");
      Flush_Ledger;
      Fail_Event_Release (Native_Second);
      E.Close (Second, Result);
      Check (Native (Result, CL.Out_Of_Host_Memory) and then E.Is_Open (Second)
             and then not E.Holds_Samplers (Second) and then Refs (Sampler_2) = 0, "event release failure");
      E.Close (Second, Result);
      OK (Result, "event retry");
      Flush_Ledger;
      Settled (0, "pending commands");
      pragma Assert (Image_2 /= CL.Null_Mem);
   end Pending_Commands;

   procedure Finalization is
      Kernel : K.Kernel;
      Image_ID : CL.Mem;
      Sampler_ID : CL.Sampler;
      Submission : A.Submission_Result;
      Native_Event : CL.Event;

      --  Finalize an event in the given condition; Kept references must remain.
      procedure Scope (Status : CL.Int; Query, Refused : CL.Int; Kept : Unsigned; Label : String) is
      begin
         declare
            Scoped : E.Event;
         begin
            Launch (Kernel, Scoped, Submission);
            Native_Event := Last_Event;
            if Status <= 0 then
               Complete (Native_Event, Status);
            end if;
            Status_Code (Query);
            if Refused /= CL.Success then
               Fail_Release (Sampler_ID, 1);
            end if;
            Flush_Ledger;
         end;
         Status_Code (CL.Success);
         declare
            Line : constant String := Take;
         begin
            Check (Line'Length > 3 and then Line (Line'Last - 2 .. Line'Last - 1) = "-e",
                   Label & ": event released last: " & Line);
            Check (Ada.Strings.Fixed.Index (Line, "W ") = 0, Label & ": finalization waited");
         end;
         Check (Refs (Sampler_ID) = 2 + Kept, Label & ": references" & Refs (Sampler_ID)'Image);
         if Status > 0 then
            Complete (Native_Event);
         end if;
         for Index in 1 .. Kept loop
            Recover (CL.Null_Kernel, CL.Null_Mem, Sampler_ID);
         end loop;
      end Scope;
   begin
      Bind (Kernel, Image_ID, Sampler_ID);
      Scope (CL.Complete, CL.Success, CL.Success, 0, "completed event finalization");
      Scope (-14, CL.Success, CL.Success, 0, "failed command finalization");
      Scope (CL.Queued, CL.Success, CL.Success, 2, "pending event finalization");
      Scope (CL.Complete, CL.Out_Of_Resources, CL.Success, 2, "unqueryable event finalization");
      Scope (CL.Complete, CL.Success, CL.Out_Of_Host_Memory, 1, "refused release finalization");
      --  Never wait and never release under an unfinished command.
      declare
         Scoped : E.Event;
      begin
         Launch (Kernel, Scoped, Submission);
         Native_Event := Last_Event;
         Flush_Ledger;
      end;
      Expect_Ledger ("qe -e ", "pending event finalization calls");
      Close (Kernel);
      Check (Refs (Sampler_ID) = 2, "abandoned references survive kernel closure");
      Complete (Native_Event);
      Reclaim (Sampler_ID, 2, "pending finalization");
      Flush_Ledger;
      Settled (7, "finalization");
      pragma Assert (Image_ID /= CL.Null_Mem);
   end Finalization;

   --  The kernel finalizes, not just closes, while its command is pending.
   procedure Kernel_Finalization is
      Owner : E.Event;
      Image_ID : CL.Mem;
      Sampler_ID : CL.Sampler;
      Submission : A.Submission_Result;
      Native_Event : CL.Event;
      Result : R.Outcome;
   begin
      declare
         Kernel : K.Kernel;
      begin
         Bind (Kernel, Image_ID, Sampler_ID);
         Launch (Kernel, Owner, Submission);
         Native_Event := Last_Event;
         Flush_Ledger;
      end;
      Check (Refs (Sampler_ID) = 2 and then Refs (Image_ID) = 0 and then E.Holds_Samplers (Owner),
             "kernel finalization leaves the command references");
      Complete (Native_Event);
      E.Close (Owner, Result);
      Check (Result.Kind = R.Success and then Refs (Sampler_ID) = 0, "release after kernel finalization");
      Flush_Ledger;
      Settled (0, "kernel finalization");
   end Kernel_Finalization;

   procedure Unaccepted is
      Kernel : K.Kernel;
      Owner : E.Event;
      Image_ID : CL.Mem;
      Sampler_ID : CL.Sampler;
      Submission : A.Submission_Result;
      Result : R.Outcome;
      Before : Unsigned;
      Given_Up : Natural := 0;
   begin
      Bind (Kernel, Image_ID, Sampler_ID);
      Flush_Ledger;

      Launch_Mode (CL.Out_Of_Resources);
      Launch (Kernel, Owner, Submission);
      Check (Submission.State = A.Enqueue_Failed and then not E.Holds_Samplers (Owner)
             and then Submission.Sampler_Cleanup.Kind = R.Success and then Submission.Abandoned_Samplers = 0
             and then Refs (Sampler_ID) = 2, "failed enqueue releases its sampler references");

      --  A refused rollback after a failed enqueue stays for an explicit retry.
      Fail_Release (Sampler_ID, 1);
      Launch (Kernel, Owner, Submission);
      Check (Submission.State = A.Enqueue_Failed and then E.Holds_Samplers (Owner)
             and then Native (Submission.Sampler_Cleanup, CL.Out_Of_Host_Memory) and then Refs (Sampler_ID) = 3,
             "refused enqueue rollback kept");
      Launch_Mode (CL.Success);
      E.Close (Owner, Result);
      Check (Result.Kind = R.Success and then Refs (Sampler_ID) = 2, "enqueue rollback retry");
      Flush_Ledger;

      --  The second retain fails: nothing is enqueued, the first is undone.
      Before := Enqueues;
      Fail_Retain (Sampler_ID, After => 2);
      Launch (Kernel, Owner, Submission);
      Check (Submission.State = A.Metadata_Failed and then Submission.Phase = A.Sampler_Retention
             and then Native (Submission.Validation, CL.Out_Of_Resources) and then Enqueues = Before
             and then not E.Holds_Samplers (Owner) and then Refs (Sampler_ID) = 2,
             "failed retain must not enqueue");
      Flush_Ledger;

      --  A refused rollback stays in the destination for an explicit retry.
      Fail_Retain (Sampler_ID, After => 2);
      Fail_Release (Sampler_ID, 1);
      Launch (Kernel, Owner, Submission);
      Check (Native (Submission.Sampler_Cleanup, CL.Out_Of_Host_Memory) and then E.Holds_Samplers (Owner)
             and then not E.Is_Open (Owner) and then Refs (Sampler_ID) = 3, "refused rollback kept");
      Launch (Kernel, Owner, Submission);
      Check (Submission.State = A.Validation_Rejected and then Enqueues = Before, "destination owing releases reused");
      Flush_Ledger;
      E.Close (Owner, Result);
      Check (Result.Kind = R.Success and then not E.Holds_Samplers (Owner) and then Refs (Sampler_ID) = 2,
             "rollback retry");
      declare
         Line : constant String := Take;
      begin
         Check (Line'Length > 2 and then Line (Line'First) = '-', "retry needs no event query: " & Line);
      end;

      --  Accepted without an event: completion is unknowable.
      Launch_Mode (CL.Success, 1);
      Launch (Kernel, Owner, Submission);
      Check (Submission.State = A.Accepted_Without_Event and then not E.Holds_Samplers (Owner)
             and then Submission.Abandoned_Samplers = 2 and then Refs (Sampler_ID) = 4,
             "untracked command keeps its sampler references");
      Given_Up := Given_Up + Submission.Abandoned_Samplers;

      --  A failure which wrote an event: the command may exist as well. The
      --  model rejects any release of that unowned event.
      Flush_Ledger;
      Launch_Mode (CL.Out_Of_Resources, 2);
      Launch (Kernel, Owner, Submission);
      Check (Submission.State = A.Failure_With_Event and then not E.Is_Open (Owner)
             and then not E.Holds_Samplers (Owner) and then Submission.Abandoned_Samplers = 2
             and then Refs (Sampler_ID) = 6, "contradictory event keeps its sampler references");
      Expect_Ledger ("+" & Name (Sampler_ID) & "+" & Name (Sampler_ID) & "E ", "contradictory launch");
      Given_Up := Given_Up + Submission.Abandoned_Samplers;
      Launch_Mode (CL.Success);
      E.Close (Owner, Result);
      OK (Result, "close of an empty destination");
      Close (Kernel);
      Reclaim (Sampler_ID, Given_Up, "untracked launches");
      Flush_Ledger;
      Settled (4, "unaccepted");
      pragma Assert (Image_ID /= CL.Null_Mem);
   end Unaccepted;

   --  Two commands hold their own references to one sampler.
   procedure Sharing is
      Kernel : K.Kernel;
      First, Second : E.Event;
      Image_ID : CL.Mem;
      Sampler_ID : CL.Sampler;
      Submission : A.Submission_Result;
      Native_First, Native_Second : CL.Event;
      Result : R.Outcome;
   begin
      Bind (Kernel, Image_ID, Sampler_ID);
      Launch (Kernel, First, Submission);
      Native_First := Last_Event;
      Launch (Kernel, Second, Submission);
      Native_Second := Last_Event;
      Close (Kernel);
      Check (Refs (Sampler_ID) = 4, "two commands, two slots");
      Complete (Native_Second);
      E.Close (First, Result);
      Check (Result.Kind = R.Invalid_Argument, "another command's completion released this one");
      E.Close (Second, Result);
      Check (Result.Kind = R.Success and then Refs (Sampler_ID) = 2 and then E.Holds_Samplers (First),
             "one command releases only its own references");
      Complete (Native_First);
      E.Close (First, Result);
      Check (Result.Kind = R.Success and then Refs (Sampler_ID) = 0, "last command");
      Flush_Ledger;
      Settled (0, "sharing");
   end Sharing;

   procedure Synchronous is
      Kernel : K.Kernel;
      Image_ID : CL.Mem;
      Sampler_ID : CL.Sampler;
      Report : X.Execution_Result;
      Given_Up : Natural := 0;
      Before : Unsigned;

      procedure Run (Label, Calls : String; State : X.Execution_State; Abandoned : Natural) is
      begin
         Report := X.Run (Queue, Kernel, [4]);
         Check (Report.State = State and then Report.Abandoned_Samplers = Abandoned,
                Label & ": " & Report.State'Image & Report.Abandoned_Samplers'Image);
         Expect_Ledger (Calls, Label);
         Given_Up := Given_Up + Abandoned;
      end Run;
   begin
      Bind (Kernel, Image_ID, Sampler_ID);
      Flush_Ledger;
      declare
         Up : constant String := "+" & Name (Sampler_ID);
         Down : constant String := "-" & Name (Sampler_ID);
         Deny : constant String := "~" & Name (Sampler_ID);
         Stuck : constant String := "!" & Name (Sampler_ID);
      begin
         --  The original owners have already finalized.
         Run ("completed run", Up & Up & "E F " & Down & Down, X.Completed, 0);
         Check (Report.Sampler_Cleanup.Kind = R.Success, "completed cleanup");
         Launch_Mode (CL.Out_Of_Resources);
         Run ("rejected run", Up & Up & "E " & Down & Down, X.Enqueue_Failed, 0);
         Fail_Release (Sampler_ID, 1);
         Run ("rejected run, refused release", Up & Up & "E " & Stuck & Down, X.Enqueue_Failed, 1);
         Check (Native (Report.Sampler_Cleanup, CL.Out_Of_Host_Memory), "rejected cleanup status");
         Launch_Mode (CL.Success);

         Before := Enqueues;
         Fail_Retain (Sampler_ID, After => 2);
         Run ("partial retain", Up & Deny & Down, X.Not_Enqueued, 0);
         Check (Report.Rejected_At = X.Sampler_Retention and then Native (Report.Validation, CL.Out_Of_Resources)
                and then not Report.Enqueue_Status.Present and then Enqueues = Before, "refused retain enqueued");
         Fail_Retain (Sampler_ID, After => 2);
         Fail_Release (Sampler_ID, 1);
         Run ("partial retain, refused rollback", Up & Deny & Stuck, X.Not_Enqueued, 1);
         Check (Native (Report.Sampler_Cleanup, CL.Out_Of_Host_Memory), "rollback cleanup status");

         Fail_Release (Sampler_ID, 1);
         Run ("completed run, refused release", Up & Up & "E F " & Stuck & Down, X.Completed, 1);
         Check (Native (Report.Sampler_Cleanup, CL.Out_Of_Host_Memory)
                and then Report.Finish_Status.Code = CL.Success, "completed cleanup status");

         Finish_Code (CL.Out_Of_Resources);
         Run ("unknown completion", Up & Up & "E F ", X.Completion_Unknown, 2);
         Finish_Code (CL.Success);
      end;
      Close (Kernel);
      Check (Refs (Image_ID) = 0, "images are not retained by Run");
      Reclaim (Sampler_ID, Given_Up, "synchronous");
      Flush_Ledger;
      Settled (5, "synchronous");
   end Synchronous;

   --  Events and launches without samplers behave as before this task.
   procedure Without_Samplers is
      Kernel : K.Kernel;
      Owner : E.Event;
      Submission : A.Submission_Result;
      Reply : K.Assignment_Result;
      Report : X.Execution_Result;
      Result : R.Outcome;
   begin
      K.Create (Kernel, Program, "plain", Result);
      OK (Result, "kernel");
      K.Set_Argument (Kernel, 0, CL.Int'(1), Reply);
      Flush_Ledger;
      Launch (Kernel, Owner, Submission);
      Check (Submission.State = A.Accepted and then not E.Holds_Samplers (Owner), "no holds without samplers");
      Expect_Ledger ("E ", "launch without samplers");
      E.Close (Owner, Result);
      OK (Result, "close pending event without samplers");
      Expect_Ledger ("-e ", "close without samplers queries nothing");
      declare
         Scoped : E.Event;
      begin
         Launch (Kernel, Scoped, Submission);
         Flush_Ledger;
      end;
      Expect_Ledger ("-e ", "finalization without samplers queries nothing");
      Launch_Mode (CL.Success, 1);
      Launch (Kernel, Owner, Submission);
      Check (Submission.State = A.Accepted_Without_Event and then Submission.Abandoned_Samplers = 0,
             "nothing to abandon");
      Launch_Mode (CL.Success);
      Flush_Ledger;
      Finish_Code (CL.Out_Of_Resources);
      Report := X.Run (Queue, Kernel, [4]);
      Finish_Code (CL.Success);
      Check (Report.State = X.Completion_Unknown and then Report.Abandoned_Samplers = 0, "run without samplers");
      Expect_Ledger ("E F ", "run without samplers");
      Close (Kernel);
      Flush_Ledger;
      Settled (0, "without samplers");
   end Without_Samplers;

   --  Action makes one acquisition path. No allocation may follow its first
   --  native acquisition, and failing any earlier one must leave nothing owed.
   procedure Allocations (Label : String; Action, Settle : not null access procedure) is
      Failing : Unsigned := 0;
   begin
      Flush_Ledger;
      Watch (1, 0);
      Action.all;
      Watch (0, 0);
      declare
         Line : constant String := Take;
         Acquired : constant Natural := Ada.Strings.Fixed.Index (Line, "+");
      begin
         Check (Acquired /= 0 and then Ada.Strings.Fixed.Index (Line, "@") /= 0
                and then Ada.Strings.Fixed.Index (Line (Acquired .. Line'Last), "@") = 0,
                Label & " allocates after acquisition: " & Line);
      end;
      Settle.all;
      loop
         Failing := Failing + 1;
         Flush_Ledger;
         Watch (1, Failing);
         begin
            Action.all;
         exception
            when Storage_Error => null;
         end;
         Watch (0, 0);
         exit when Fired = 0;
         Check (Ada.Strings.Fixed.Index (Take, "+") = 0,
                Label & ": acquisition despite failed allocation" & Failing'Image);
         Settle.all;
      end loop;
      Settle.all;
      Check (Failing > 1, Label & ": no allocation was injected");
      Ada.Text_IO.Put_Line ("  " & Label & ":" & Unsigned'Image (Failing - 1) & " allocations failed in turn");
   end Allocations;

   procedure Allocation_Ordering is
      Image : I.Image;
      Sampler : S.Sampler;
      Kernel : K.Kernel;
      Owner : E.Event;
      Submission : A.Submission_Result;
      Reply : K.Assignment_Result;
      Result : R.Outcome;
      Index : CL.UInt := 0;

      procedure Fresh is
      begin
         if K.Is_Open (Kernel) then
            Close (Kernel);
         end if;
         Check (Refs (I.Borrow (Image)) = 1 and then Refs (S.Borrow (Sampler)) = 1,
                "assignment left a reference" & Refs (S.Borrow (Sampler))'Image);
         K.Create (Kernel, Program, "lifetime", Result);
         OK (Result, "kernel");
         Count (K.Borrow (Kernel), 3);
      end Fresh;

      procedure Set_Image is
      begin
         K.Set_Argument (Kernel, Index, Image, Reply);
      end Set_Image;

      procedure Set_Sampler is
      begin
         K.Set_Argument (Kernel, Index, Sampler, Reply);
      end Set_Sampler;

      procedure Enqueue is
      begin
         Launch (Kernel, Owner, Submission);
      end Enqueue;

      procedure Finish_Enqueue is
      begin
         if E.Is_Open (Owner) then
            Complete (Last_Event);
         end if;
         E.Close (Owner, Result);
         OK (Result, "event");
         Check (Refs (S.Borrow (Sampler)) = 3, "launch left a reference" & Refs (S.Borrow (Sampler))'Image);
      end Finish_Enqueue;

      procedure Run is
         Report : constant X.Execution_Result := X.Run (Queue, Kernel, [4]);
         pragma Unreferenced (Report);
      begin
         null;
      end Run;

      procedure Finish_Run is
      begin
         Check (Refs (S.Borrow (Sampler)) = 3, "run left a reference" & Refs (S.Borrow (Sampler))'Image);
      end Finish_Run;

      --  Over an existing image binding: replacement, and rollback of a
      --  candidate the runtime rejects, on the same and on a new index.
      procedure After_Retain (Label : String; At_Index : CL.UInt; Code : CL.Int) is
      begin
         Fresh;
         Index := 0;
         Set_Image;
         OK (Reply.Assignment, "earlier binding");
         Set_Code (K.Borrow (Kernel), Code);
         Flush_Ledger;
         Watch (1, 0);
         K.Set_Argument (Kernel, At_Index, Sampler, Reply);
         Watch (0, 0);
         declare
            Line : constant String := Take;
            Acquired : constant Natural := Ada.Strings.Fixed.Index (Line, "+");
         begin
            Check (Acquired /= 0 and then Ada.Strings.Fixed.Index (Line (Acquired .. Line'Last), "@") = 0,
                   Label & " allocates after acquisition: " & Line);
         end;
         Check (Native (Reply.Assignment, Code), Label & " status");
      end After_Retain;
   begin
      I.Create_2D (Image, Context, I.To_Format (I.RGBA_Unsigned_Int8), 4, 4, I.Read_Only, Result);
      OK (Result, "image");
      S.Create (Sampler, Context, False, S.Clamp, S.Nearest, Result);
      OK (Result, "sampler");
      Fresh;
      Allocations ("image assignment", Set_Image'Access, Fresh'Access);
      Index := 1;
      Allocations ("sampler assignment", Set_Sampler'Access, Fresh'Access);
      After_Retain ("replacement", 0, CL.Success);
      After_Retain ("rejected replacement", 0, CL.Invalid_Arg_Value);
      After_Retain ("uncertain replacement", 0, CL.Out_Of_Resources);
      After_Retain ("rejected new binding", 1, CL.Invalid_Arg_Value);
      Fresh;
      Index := 0;
      Set_Image;
      Index := 1;
      Set_Sampler;
      Index := 2;
      Set_Sampler;
      --  One slot reference for the second binding of the same sampler.
      Check (Refs (S.Borrow (Sampler)) = 3, "two slots");
      K.Close (Kernel, Result);
      OK (Result, "kernel");
      --  Two sampler slots, so that an allocation between retains is seen too.
      K.Create (Kernel, Program, "lifetime", Result);
      Count (K.Borrow (Kernel), 3);
      K.Set_Argument (Kernel, 0, Image, Reply);
      K.Set_Argument (Kernel, 1, Sampler, Reply);
      K.Set_Argument (Kernel, 2, Sampler, Reply);
      OK (Reply.Assignment, "bound for launch");
      Allocations ("asynchronous launch", Enqueue'Access, Finish_Enqueue'Access);
      Allocations ("synchronous launch", Run'Access, Finish_Run'Access);
      Close (Kernel);
      I.Close (Image, Result);
      OK (Result, "image close");
      S.Close (Sampler, Result);
      OK (Result, "sampler close");
      Flush_Ledger;
      Settled (0, "allocation failures");
   end Allocation_Ordering;

   Result : R.Outcome;
begin
   Open (Context);
   Open (Program, Context);
   Q.Create (Queue, Context, Device, (others => <>), Q.Legacy, Result);
   OK (Result, "queue");
   Synchronous;
   Pending_Commands (CL.Complete);
   Pending_Commands (-14);
   Finalization;
   Kernel_Finalization;
   Unaccepted;
   Sharing;
   Without_Samplers;
   Allocation_Ordering;
   Q.Close (Queue, Result);
   OK (Result, "queue close");
   P.Close (Program, Result);
   OK (Result, "program close");
   C.Close (Context, Result);
   OK (Result, "context close");
   Done;
   declare
      Acquired, Released, Abandoned : Unsigned;
   begin
      Account (Acquired, Released, Abandoned);
      Ada.Text_IO.Put_Line ("  sampler references: acquired" & Acquired'Image & ", released" & Released'Image &
                            ", abandoned by design" & Abandoned'Image & ", outstanding 0");
   end;
   Ada.Text_IO.Put_Line ("Lifetime mock checks passed:" & Passed'Image & "; final native references cleared");
end Lifetime_Mock;
