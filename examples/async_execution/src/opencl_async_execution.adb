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
with OpenCL.Kernels;
with OpenCL.Programs;
with OpenCL.Raw;
with OpenCL.Results;

procedure OpenCL_Async_Execution is
   package D renames OpenCL.Discovery;
   package B renames OpenCL.Buffers;
   package C renames OpenCL.Contexts;
   package Q renames OpenCL.Command_Queues;
   package E renames OpenCL.Events;
   package A renames E.Execution;
   package P renames OpenCL.Programs;
   package K renames OpenCL.Kernels;
   package R renames OpenCL.Results;
   use type B.Byte, R.Outcome_Kind, E.Execution_State, OpenCL.Raw.Int;

   Source : constant String :=
     "__kernel void producer(__global const uchar *a, __global const uchar *b, __global uchar *tmp) {" &
     " size_t i = get_global_id(0); tmp[i] = (uchar)(a[i] + 3*b[i]); }" &
     " __kernel void consumer(__global const uchar *tmp, __global uchar *out, int bias) {" &
     " size_t i = get_global_id(0); out[i] = (uchar)(tmp[i] + bias); }";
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

   procedure Compute (Platform : D.Platform; Device : D.Device) is
      Name : constant D.Strings.Result := D.Devices.Name (Device);
      Context : C.Context;
      Producer_Queue, Consumer_Queue : Q.Command_Queue;
      Program : P.Program;
      Producer, Consumer : K.Kernel;
      In_A, In_B, Intermediate, Output : B.Buffer;
      Produced, Consumed : E.Event;
      Host_A : aliased constant B.Byte_Array := [for I in 0 .. N + 3 => B.Byte ((11 * I + 7) mod 251)];
      Host_B : aliased constant B.Byte_Array := [for I in 0 .. N + 3 => B.Byte ((I * I + 17 * I + 3) mod 241)];
      Host_Out : aliased B.Byte_Array := [0 .. N + 3 => 16#A5#];
      Outcome : R.Outcome;
      Assigned : K.Assignment_Result;
      Submission : A.Submission_Result;

      procedure Bound (Step : String) is
      begin
         Check (Step, Assigned.Assignment);
         Check (Step & " reference cleanup", Assigned.Cleanup);
      end Bound;

      procedure Submitted (Step : String; Queue : Q.Command_Queue) is
      begin
         case Submission.State is
            when A.Accepted => null;
            when A.Validation_Rejected | A.Metadata_Failed =>
               Check (Step & " " & Submission.Phase'Image & " " & Submission.Rejected_At'Image, Submission.Validation);
            when A.Accepted_Without_Event =>
               --  Already accepted: synchronize this queue, never enqueue again.
               Q.Finish (Queue, Outcome);
               Check (Step & " recovery Finish", Outcome);
               Check (Step & " accepted but tracking unavailable", Submission.Acquisition);
            when A.Enqueue_Failed | A.Failure_With_Event =>
               Check (Step & " " & Submission.State'Image, Submission.Acquisition);
         end case;
      end Submitted;
   begin
      Check ("device name", (Name.Kind, Name.Status));
      Put_Line ("  Device: " & Name.Value);
      C.Create (Context, Platform, [Device], Outcome); Check ("context", Outcome);
      Q.Create (Producer_Queue, Context, Device, (others => <>), Q.Legacy, Outcome);
      Check ("producer queue", Outcome);
      Q.Create (Consumer_Queue, Context, Device, (Profiling => True, others => <>), Q.Legacy, Outcome);
      Check ("consumer queue", Outcome);
      P.Create_From_Source (Program, Context, Source, Outcome); Check ("program", Outcome);
      Outcome := P.Build (Program, [Device]);
      if Outcome.Kind /= R.Success then
         declare
            Log : constant R.Strings.Result := P.Build_Log (Program, Device);
         begin
            if Log.Kind = R.Success then Put_Line (Standard_Error, Log.Value); end if;
         end;
      end if;
      Check ("build", Outcome);
      K.Create (Producer, Program, "producer", Outcome); Check ("producer", Outcome);
      K.Create (Consumer, Program, "consumer", Outcome); Check ("consumer", Outcome);
      B.Create (In_A, Context, Host_A'Length, B.Read_Only, Outcome); Check ("input A", Outcome);
      B.Create (In_B, Context, Host_B'Length, B.Read_Only, Outcome); Check ("input B", Outcome);
      B.Create (Intermediate, Context, Host_Out'Length, B.Read_Write, Outcome); Check ("intermediate", Outcome);
      B.Create (Output, Context, Host_Out'Length, B.Write_Only, Outcome); Check ("output", Outcome);
      B.Write (Producer_Queue, In_A, 0, Host_A, Outcome); Check ("initialize A", Outcome);
      B.Write (Producer_Queue, In_B, 0, Host_B, Outcome); Check ("initialize B", Outcome);
      B.Write (Consumer_Queue, Output, 0, Host_Out, Outcome); Check ("initialize output", Outcome);
      K.Set_Argument (Producer, 0, In_A, Assigned); Bound ("bind A");
      K.Set_Argument (Producer, 1, In_B, Assigned); Bound ("bind B");
      K.Set_Argument (Producer, 2, Intermediate, Assigned); Bound ("bind producer output");
      K.Set_Argument (Consumer, 0, Intermediate, Assigned); Bound ("bind consumer input");
      K.Set_Argument (Consumer, 1, Output, Assigned); Bound ("bind output");
      K.Set_Argument (Consumer, 2, OpenCL.Raw.Int'(Bias), Assigned); Bound ("bind bias");

      A.Enqueue (Producer_Queue, Producer, [N], E.No_Dependencies, Produced, Submission, Global_Offset => [2]);
      Submitted ("enqueue producer", Producer_Queue);
      Q.Flush (Producer_Queue, Outcome); Check ("submit producer", Outcome);
      A.Enqueue (Consumer_Queue, Consumer, [N], [E.Borrow (Produced)], Consumed, Submission, Global_Offset => [2]);
      Submitted ("enqueue consumer", Consumer_Queue);
      E.Close (Produced, Outcome); Check ("close producer event after consumer acceptance", Outcome);
      E.Wait (Consumed, Outcome);
      declare
         Observation : constant E.Execution_Statuses.Result := E.Execution_Status (E.Borrow (Consumed));
      begin
         if Observation.Kind = R.Success then
            Put_Line ("Consumer execution: " & Observation.Value.State'Image & " (OpenCL" &
                      Observation.Value.Code'Image & ")");
         end if;
         Check ("consumer wait", Outcome);
         Check ("consumer execution query", (Observation.Kind, Observation.Status));
         if Observation.Value.State /= E.Complete then
            raise Program_Error with "consumer did not complete successfully";
         end if;
      end;
      for Stage in E.Profiling_Stage loop
         declare
            Stamp : constant E.Timestamps.Result := E.Profiling (E.Borrow (Consumed), Stage);
         begin
            if Stamp.Kind = R.Success then
               Put_Line ("  Profiling " & Stage'Image & ":" & Stamp.Value'Image & " device ns");
            elsif Stamp.Status.Present and then Stamp.Status.Code = OpenCL.Raw.Profiling_Info_Not_Available then
               Put_Line ("  Profiling " & Stage'Image & " unavailable: " & Details ((Stamp.Kind, Stamp.Status)));
            else
               Check ("profiling " & Stage'Image, (Stamp.Kind, Stamp.Status));
            end if;
         end;
      end loop;
      B.Read (Consumer_Queue, Output, 0, Host_Out, Outcome); Check ("read output", Outcome);
      for I in Host_Out'Range loop
         declare
            Expected : constant B.Byte :=
              (if I in 2 .. N + 1 then B.Byte ((Integer (Host_A (I)) + 3 * Integer (Host_B (I)) + Bias) mod 256)
               else 16#A5#);
         begin
            if Host_Out (I) /= Expected then raise Program_Error with "output mismatch at" & I'Image; end if;
         end;
      end loop;
      Put_Line ("Verified all 256 asynchronous results and four sentinels");
      K.Close (Producer, Outcome); Check ("close producer", Outcome);
      Q.Close (Producer_Queue, Outcome); Check ("close producer queue", Outcome);
      Put_Line ("Producer event and queue closed explicitly; consumer event left to finalization");
   end Compute;

   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
begin
   Check ("platform discovery", (Platforms.Kind, Platforms.Status));
   for Platform of Platforms.Value loop
      declare
         CPUs : constant D.Devices.Lists.Result := D.Devices.Enumerate (Platform, D.Devices.CPU);
      begin
         if CPUs.Kind /= R.No_Matching_Devices then
            Check ("CPU discovery", (CPUs.Kind, CPUs.Status));
            Compute (Platform, CPUs.Value (1));
            return;
         end if;
      end;
   end loop;
   raise Program_Error with "no OpenCL CPU device";
exception
   when Error : others =>
      Put_Line (Standard_Error, Ada.Exceptions.Exception_Message (Error));
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
end OpenCL_Async_Execution;