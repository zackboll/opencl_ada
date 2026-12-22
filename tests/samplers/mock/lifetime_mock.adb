--  SPDX-License-Identifier: Apache-2.0
--  Lifetimes of image and sampler arguments under accepted commands.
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
            X.Execution_State, Unsigned;

   Context : C.Context;
   Program : P.Program;
   Queue : Q.Command_Queue;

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

      --  Completion reads the sampler, so it must still exist here.
      Complete (Native_First, Terminal);
      Complete (Native_Second, Terminal);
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
      pragma Assert (Image_2 /= CL.Null_Mem);
   end Pending_Commands;

   procedure Finalization is
      Kernel : K.Kernel;
      Image_ID : CL.Mem;
      Sampler_ID : CL.Sampler;
      Submission : A.Submission_Result;
      Native_Event : CL.Event;
   begin
      Bind (Kernel, Image_ID, Sampler_ID);
      declare
         Scoped : E.Event;
      begin
         Launch (Kernel, Scoped, Submission);
         Native_Event := Last_Event;
         Complete (Native_Event);
         Flush_Ledger;
      end;
      Check (Refs (Sampler_ID) = 2, "completed event finalization releases its references");
      declare
         Line : constant String := Take;
      begin
         Check (Line'Length > 3 and then Line (Line'Last - 2 .. Line'Last - 1) = "-e", "event released last");
      end;
      declare
         Scoped : E.Event;
      begin
         Launch (Kernel, Scoped, Submission);
         Native_Event := Last_Event;
         Flush_Ledger;
      end;
      --  Never wait and never release under an unfinished command.
      Expect_Ledger ("qe -e ", "pending event finalization");
      Check (Refs (Sampler_ID) = 4, "pending finalization abandons the sampler references");
      Close (Kernel);
      Check (Refs (Sampler_ID) = 2, "abandoned references survive kernel closure");
      Complete (Native_Event);
      Recover (CL.Null_Kernel, CL.Null_Mem, Sampler_ID);
      Recover (CL.Null_Kernel, CL.Null_Mem, Sampler_ID);
      Flush_Ledger;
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
   end Kernel_Finalization;

   procedure Unaccepted is
      Kernel : K.Kernel;
      Owner : E.Event;
      Image_ID : CL.Mem;
      Sampler_ID : CL.Sampler;
      Submission : A.Submission_Result;
      Result : R.Outcome;
      Before : Unsigned;
   begin
      Bind (Kernel, Image_ID, Sampler_ID);
      Flush_Ledger;

      Launch_Mode (CL.Out_Of_Resources);
      Launch (Kernel, Owner, Submission);
      Check (Submission.State = A.Enqueue_Failed and then not E.Holds_Samplers (Owner)
             and then Submission.Sampler_Cleanup.Kind = R.Success and then Refs (Sampler_ID) = 2,
             "failed enqueue releases its sampler references");
      Flush_Ledger;
      Launch_Mode (CL.Success);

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
             and then Refs (Sampler_ID) = 4, "untracked command keeps its sampler references");
      Launch_Mode (CL.Success);
      Close (Kernel);
      Check (Refs (Sampler_ID) = 2, "untracked references are never released");
      Recover (CL.Null_Kernel, CL.Null_Mem, Sampler_ID);
      Recover (CL.Null_Kernel, CL.Null_Mem, Sampler_ID);
      Flush_Ledger;
      pragma Assert (Image_ID /= CL.Null_Mem);
   end Unaccepted;

   procedure Synchronous is
      Kernel : K.Kernel;
      Image_ID : CL.Mem;
      Sampler_ID : CL.Sampler;
      Report : X.Execution_Result;
   begin
      Bind (Kernel, Image_ID, Sampler_ID);
      Flush_Ledger;
      --  The original owners have already finalized.
      Report := X.Run (Queue, Kernel, [4]);
      Check (Report.State = X.Completed, "execution after original owners finalized");
      Expect_Ledger ("E F ", "completed run retains nothing");
      Launch_Mode (CL.Out_Of_Resources);
      Report := X.Run (Queue, Kernel, [4]);
      Check (Report.State = X.Enqueue_Failed, "rejected run");
      Expect_Ledger ("E ", "rejected run retains nothing");
      Launch_Mode (CL.Success);
      Finish_Code (CL.Out_Of_Resources);
      Report := X.Run (Queue, Kernel, [4]);
      Finish_Code (CL.Success);
      Check (Report.State = X.Completion_Unknown and then Refs (Sampler_ID) = 4,
             "unknown completion keeps sampler references");
      Close (Kernel);
      Check (Refs (Sampler_ID) = 2 and then Refs (Image_ID) = 0, "unknown completion references");
      Recover (CL.Null_Kernel, CL.Null_Mem, Sampler_ID);
      Recover (CL.Null_Kernel, CL.Null_Mem, Sampler_ID);
      Flush_Ledger;
   end Synchronous;

   procedure Without_Samplers is
      Kernel : K.Kernel;
      Owner : E.Event;
      Submission : A.Submission_Result;
      Reply : K.Assignment_Result;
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
      Close (Kernel);
      Flush_Ledger;
   end Without_Samplers;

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
   Without_Samplers;
   Q.Close (Queue, Result);
   OK (Result, "queue close");
   P.Close (Program, Result);
   OK (Result, "program close");
   C.Close (Context, Result);
   OK (Result, "context close");
   Done;
   Ada.Text_IO.Put_Line ("Lifetime mock checks passed:" & Passed'Image & "; final native references cleared");
end Lifetime_Mock;
