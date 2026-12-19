--  SPDX-License-Identifier: Apache-2.0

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
with OpenCL.Kernels;
with OpenCL.Programs;
with OpenCL.Results;

procedure OpenCL_Async_Transfers is
   package D renames OpenCL.Discovery;
   package B renames OpenCL.Buffers;
   package C renames OpenCL.Contexts;
   package Q renames OpenCL.Command_Queues;
   package E renames OpenCL.Events;
   package A renames E.Execution;
   package T renames E.Transfers;
   package P renames OpenCL.Programs;
   package K renames OpenCL.Kernels;
   package R renames OpenCL.Results;
   use type B.Byte, R.Outcome_Kind, A.Submission_State, T.Submission_State, T.Transfer_State;

   Source : constant String :=
     "__kernel void combine(__global const uchar *a, __global const uchar *b, __global uchar *out) {" &
     " size_t i = get_global_id(0); out[i] = (uchar)(a[i] * 3 + (b[i] ^ 0x5A) + 19); }";
   N : constant := 256;
   Bias : constant := 19;

   function Details (Reply : R.Outcome) return String is
     (Reply.Kind'Image & (if Reply.Status.Present then " (OpenCL" & Reply.Status.Code'Image & ")" else ""));

   procedure Check (Step : String; Reply : R.Outcome) is
   begin
      if Reply.Kind /= R.Success then
         raise Program_Error with Step & ": " & Details (Reply);
      end if;
   end Check;

   --  Accepted transfers own their completion event; any other outcome is
   --  reported. A transfer accepted without an event is recovered with an
   --  explicit Synchronize, never resubmitted.
   procedure Submitted (Step : String; Owner : in out T.Transfer; Reply : T.Submission_Result) is
      Recovery : T.Completion_Result;
   begin
      case Reply.State is
         when T.Accepted => null;
         when T.Validation_Rejected | T.Metadata_Failed =>
            Check (Step & " " & Reply.Phase'Image, Reply.Validation);
         when T.Retain_Failed =>
            Check (Step & " queue reference", Reply.Retain);
         when T.Accepted_Without_Event | T.Failure_With_Event =>
            T.Synchronize (Owner, Recovery);
            Check (Step & " recovery", Recovery.Result);
            Check (Step & " " & Reply.State'Image, Reply.Acquisition);
         when T.Enqueue_Failed =>
            Check (Step, Reply.Acquisition);
      end case;
   end Submitted;

   procedure Finished (Step : String; Owner : in out T.Transfer) is
      Done : T.Completion_Result;
   begin
      T.Wait (Owner, Done);
      if Done.State /= T.Completed then
         raise Program_Error with Step & " did not complete: " & Done.State'Image & " " & Details (Done.Result) &
           (if Done.Detail.Observed then " command" & Done.Detail.Execution.Code'Image else "");
      end if;
   end Finished;

   procedure Show_Profile (Label : String; Item : E.Identity) is
   begin
      Put ("  " & Label & " profile (ns):");
      for Stage in E.Profiling_Stage loop
         declare
            Stamp : constant E.Timestamps.Result := E.Profiling (Item, Stage);
         begin
            if Stamp.Kind /= R.Success then
               Put_Line (" unavailable (" & Details ((Stamp.Kind, Stamp.Status)) & ")");
               return;
            end if;
            Put (" " & Stage'Image & "=" & Stamp.Value'Image);
         end;
      end loop;
      New_Line;
   end Show_Profile;

   procedure Close (Step : String; Owner : in out T.Transfer) is
      Clean : T.Cleanup_Result;
   begin
      T.Close (Owner, Clean);
      Check (Step & " cleanup", Clean.Result);
   end Close;

   procedure Compute (Platform : D.Platform; Device : D.Device) is
      Name : constant D.Strings.Result := D.Devices.Name (Device);
      Context : C.Context;
      Write_Queue, Compute_Queue : Q.Command_Queue;
      Program : P.Program;
      Kernel : K.Kernel;
      In_A, In_B, Output : B.Buffer;
      Write_A, Write_B, Read : T.Transfer;
      Computed : E.Event;
      Outcome : R.Outcome;
      Assigned : K.Assignment_Result;
      Launch : A.Submission_Result;
      Reply : T.Submission_Result;
      Result : B.Byte_Array (1 .. N) := [others => 0];
      Options : constant Q.Host_Properties := (Profiling => True, others => <>);

      function Input_A (I : Natural) return B.Byte is (B.Byte ((11 * I + 7) mod 251));
      function Input_B (I : Natural) return B.Byte is (B.Byte ((I * I + 17 * I + 3) mod 241));

      procedure New_Queue (Owner : in out Q.Command_Queue; Step : String) is
      begin
         Q.Create (Owner, Context, Device, Options, Q.Legacy, Outcome);
         if Outcome.Kind /= R.Success then
            Put_Line ("  Profiling unavailable for " & Step & "; continuing without it");
            Q.Create (Owner, Context, Device, (others => <>), Q.Legacy, Outcome);
         end if;
         Check (Step, Outcome);
      end New_Queue;
   begin
      Put_Line ("Device: " & (if Name.Kind = R.Success then Name.Value else "(unnamed)"));
      C.Create (Context, Platform, [Device], Outcome); Check ("context", Outcome);
      New_Queue (Write_Queue, "write queue");
      New_Queue (Compute_Queue, "compute queue");
      P.Create_From_Source (Program, Context, Source, Outcome); Check ("program", Outcome);
      Check ("build", P.Build (Program, [Device]));
      K.Create (Kernel, Program, "combine", Outcome); Check ("kernel", Outcome);
      B.Create (In_A, Context, N, B.Read_Only, Outcome); Check ("input A", Outcome);
      B.Create (In_B, Context, N, B.Read_Only, Outcome); Check ("input B", Outcome);
      B.Create (Output, Context, N, B.Write_Only, Outcome); Check ("output", Outcome);
      K.Set_Argument (Kernel, 0, In_A, Assigned); Check ("argument 0", Assigned.Assignment);
      K.Set_Argument (Kernel, 1, In_B, Assigned); Check ("argument 1", Assigned.Assignment);
      K.Set_Argument (Kernel, 2, Output, Assigned); Check ("argument 2", Assigned.Assignment);

      --  The input arrays are snapshotted; they may vanish after enqueue.
      declare
         Host_A : constant B.Byte_Array := [for I in 0 .. N - 1 => Input_A (I)];
         Host_B : constant B.Byte_Array := [for I in 0 .. N - 1 => Input_B (I)];
      begin
         T.Enqueue_Write (Write_Queue, In_A, 0, Host_A, E.No_Dependencies, Write_A, Reply);
         Submitted ("write A", Write_A, Reply);
         T.Enqueue_Write (Write_Queue, In_B, 0, Host_B, E.No_Dependencies, Write_B, Reply);
         Submitted ("write B", Write_B, Reply);
      end;
      --  Cross-queue dependencies: the producer queue must be submitted.
      Q.Flush (Write_Queue, Outcome); Check ("submit writes", Outcome);
      A.Enqueue (Compute_Queue, Kernel, [N], [T.Borrow (Write_A), T.Borrow (Write_B)], Computed, Launch);
      if Launch.State /= A.Accepted then
         raise Program_Error with "kernel launch: " & Launch.State'Image & " " & Details (Launch.Acquisition);
      end if;
      T.Enqueue_Read (Compute_Queue, Output, 0, N, [E.Borrow (Computed)], Read, Reply);
      Submitted ("read", Read, Reply);
      Put_Line ("  Graph submitted: 2 nonblocking writes -> kernel -> nonblocking read");

      Finished ("read", Read);
      T.Copy_Result (Read, Result, Outcome); Check ("copy result", Outcome);
      for I in Result'Range loop
         declare
            Expected : constant B.Byte :=
              B.Byte ((Natural (Input_A (I - 1)) * 3 + Natural (Input_B (I - 1) xor 16#5A#) + Bias) mod 256);
         begin
            if Result (I) /= Expected then
               raise Program_Error with "mismatch at" & I'Image;
            end if;
         end;
      end loop;
      Put_Line ("  All" & Natural'Image (N) & " results match the independent CPU calculation");
      Finished ("write A", Write_A);
      Finished ("write B", Write_B);
      Show_Profile ("write A", T.Borrow (Write_A));
      Show_Profile ("read", T.Borrow (Read));

      Close ("write A", Write_A); Close ("write B", Write_B); Close ("read", Read);
      E.Close (Computed, Outcome); Check ("kernel event", Outcome);
      K.Close (Kernel, Outcome); Check ("kernel close", Outcome);
      P.Close (Program, Outcome); Check ("program close", Outcome);
      B.Close (In_A, Outcome); Check ("input A close", Outcome);
      B.Close (In_B, Outcome); Check ("input B close", Outcome);
      B.Close (Output, Outcome); Check ("output close", Outcome);
      Q.Close (Write_Queue, Outcome); Check ("write queue close", Outcome);
      Q.Close (Compute_Queue, Outcome); Check ("compute queue close", Outcome);
      C.Close (Context, Outcome); Check ("context close", Outcome);
      Put_Line ("Asynchronous transfers completed and every resource closed explicitly");
   end Compute;

   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
begin
   if Platforms.Kind /= R.Success then
      Put_Line ("No OpenCL platform: " & Details ((Platforms.Kind, Platforms.Status)));
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      return;
   end if;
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
   Put_Line ("No OpenCL device");
   Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
exception
   when Error : others =>
      Put_Line ("Failed: " & Ada.Exceptions.Exception_Message (Error));
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
end OpenCL_Async_Transfers;
