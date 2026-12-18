--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Exceptions;
with Ada.Text_IO;
with OpenCL.Buffers;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Execution;
with OpenCL.Kernels;
with OpenCL.Programs;
with OpenCL.Raw;
with OpenCL.Results;

procedure OpenCL_Vector_Add is
   package D renames OpenCL.Discovery;
   package Devices renames D.Devices;
   package Platforms renames D.Platforms;
   package C renames OpenCL.Contexts;
   package Q renames OpenCL.Command_Queues;
   package B renames OpenCL.Buffers;
   package P renames OpenCL.Programs;
   package K renames OpenCL.Kernels;
   package E renames OpenCL.Execution;
   package R renames OpenCL.Results;
   use type R.Outcome_Kind, E.Execution_State, B.Byte;

   Source : constant String :=
     "__kernel void add(__global const uchar *a, __global const uchar *b," &
     " __global uchar *out, int bias) { size_t i = get_global_id(0);" &
     " out[i] = (uchar)(a[i] + 3 * b[i] + bias); }";
   N : constant := 256;
   Bias : constant := 19;

   procedure Check (Step : String; Result : R.Outcome) is
   begin
      if Result.Kind /= R.Success then
         raise Program_Error with Step & ": " & Result.Kind'Image &
           (if Result.Status.Present then " OpenCL" & Result.Status.Code'Image else "");
      end if;
   end Check;

   procedure Compute (Platform : D.Platform; Device : D.Device) is
      Name : constant D.Strings.Result := Devices.Name (Device);
      Context : C.Context;
      Queue : Q.Command_Queue;
      Program : P.Program;
      Kernel : K.Kernel;
      A, B_Input, Output : B.Buffer;
      Host_A : aliased constant B.Byte_Array := [for I in 0 .. N - 1 => B.Byte ((11 * I + 7) mod 251)];
      Host_B : aliased constant B.Byte_Array := [for I in 0 .. N - 1 => B.Byte ((I * I + 17 * I + 3) mod 241)];
      Host_Out : aliased B.Byte_Array := [0 .. N - 1 => 16#A5#];
      Status : R.Outcome;
      Assigned : K.Assignment_Result;

      procedure Check_Assignment (Step : String) is
      begin
         Check (Step, Assigned.Assignment);
         Check (Step & " cleanup", Assigned.Cleanup);
      end Check_Assignment;
   begin
      Check ("device name", (Name.Kind, Name.Status));
      Ada.Text_IO.Put_Line ("  Device: " & Name.Value);
      C.Create (Context, Platform, [Device], Status);
      Check ("create context", Status);
      Q.Create (Queue, Context, Device, (others => <>), Q.Legacy, Status);
      Check ("create queue", Status);
      P.Create_From_Source (Program, Context, Source, Status);
      Check ("create program", Status);
      Status := P.Build (Program, [Device]);
      if Status.Kind /= R.Success then
         declare
            Log : constant R.Strings.Result := P.Build_Log (Program, Device);
         begin
            if Log.Kind = R.Success then
               Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, Log.Value);
            end if;
         end;
      end if;
      Check ("build program", Status);
      K.Create (Kernel, Program, "add", Status);
      Check ("create kernel", Status);
      B.Create (A, Context, N, B.Read_Only, Status);
      Check ("create input A", Status);
      B.Create (B_Input, Context, N, B.Read_Only, Status);
      Check ("create input B", Status);
      B.Create (Output, Context, N, B.Write_Only, Status);
      Check ("create output", Status);
      B.Write (Queue, A, 0, Host_A, Status);
      Check ("write A", Status);
      B.Write (Queue, B_Input, 0, Host_B, Status);
      Check ("write B", Status);
      B.Write (Queue, Output, 0, Host_Out, Status);
      Check ("initialize output", Status);
      K.Set_Argument (Kernel, 0, A, Assigned);
      Check_Assignment ("bind A");
      K.Set_Argument (Kernel, 1, B_Input, Assigned);
      Check_Assignment ("bind B");
      K.Set_Argument (Kernel, 2, Output, Assigned);
      Check_Assignment ("bind output");
      K.Set_Argument (Kernel, 3, OpenCL.Raw.Int'(Bias), Assigned);
      Check_Assignment ("bind bias");
      declare
         Launch : constant E.Execution_Result := E.Run (Queue, Kernel, [N]);
      begin
         case Launch.State is
            when E.Not_Enqueued =>
               Check ("launch preflight " & Launch.Rejected_At'Image, Launch.Validation);
            when E.Enqueue_Failed =>
               Check ("enqueue", (R.Runtime_Failure, Launch.Enqueue_Status));
            when E.Completion_Unknown =>
               --  Attempt explicit synchronization, never a replacement enqueue.
               Q.Finish (Queue, Status);
               Check ("recovery Finish", Status);
               Check ("initial Finish", (R.Runtime_Failure, Launch.Finish_Status));
            when E.Completed => null;
         end case;
      end;
      B.Read (Queue, Output, 0, Host_Out, Status);
      Check ("read output", Status);
      for I in Host_Out'Range loop
         if Host_Out (I) /= B.Byte ((Integer (Host_A (I)) + 3 * Integer (Host_B (I)) + Bias) mod 256) then
            raise Program_Error with "vector mismatch at index" & I'Image;
         end if;
      end loop;
      Ada.Text_IO.Put_Line ("Verified all 256 vector results");
      K.Close (Kernel, Status);
      Check ("close kernel", Status);
      B.Close (Output, Status);
      Check ("close output", Status);
      B.Close (B_Input, Status);
      Check ("close B", Status);
      B.Close (A, Status);
      Check ("close A", Status);
      P.Close (Program, Status);
      Check ("close program", Status);
      Q.Close (Queue, Status);
      Check ("close queue", Status);
      C.Close (Context, Status);
      Check ("close context", Status);
      Ada.Text_IO.Put_Line ("All computation owners explicitly closed");
   end Compute;

   Available : constant Platforms.Lists.Result := Platforms.Enumerate;
begin
   Check ("enumerate platforms", (Available.Kind, Available.Status));
   for Platform of Available.Value loop
      declare
         CPUs : constant Devices.Lists.Result := Devices.Enumerate (Platform, Devices.CPU);
      begin
         if CPUs.Kind /= R.No_Matching_Devices then
            Check ("enumerate CPUs", (CPUs.Kind, CPUs.Status));
            Compute (Platform, CPUs.Value (1));
            return;
         end if;
      end;
   end loop;
   raise Program_Error with "no OpenCL CPU device";
exception
   when Error : others =>
      Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, Ada.Exceptions.Exception_Message (Error));
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
end OpenCL_Vector_Add;