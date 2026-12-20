--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Text_IO;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Raw;
with OpenCL.Results;

procedure Queue_Compat is
   package Q renames OpenCL.Command_Queues;
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package CL renames OpenCL.Raw;
   package R renames OpenCL.Results;
   use type CL.Command_Queue, CL.Context, CL.Int, D.Device, D.Count,
            Q.Property_Mask, R.Outcome_Kind;

   Mode : constant String := Ada.Command_Line.Argument (1);
   Modern : constant Boolean := Mode = "modern";
   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
   Options : constant Q.Host_Properties := (Out_Of_Order => True, Profiling => True);
   Flags : constant Q.Property_Mask := CL.Queue_Out_Of_Order_Exec_Mode_Enable or CL.Queue_Profiling_Enable;

   procedure Check_Success (Result : R.Outcome; Action : String) is
   begin
      pragma Assert (Result.Kind = R.Success and then not Result.Status.Present, Action & ": " & Result.Kind'Image);
   end Check_Success;

   procedure Exercise (Platform : D.Platform; Device : D.Device; Path : Q.Creation_Path;
                       Explicit_Close : Boolean) is
      Owner : Q.Command_Queue;
      Parent : CL.Context;
      Result : R.Outcome;
   begin
      declare
         Source : C.Context;
      begin
         C.Create (Source, Platform, [Device], Result);
         Check_Success (Result, "create context");
         Parent := C.Borrow (Source);
         Q.Create (Owner, Source, Device, Options, Path, Result);
         Check_Success (Result, "create " & Path'Image);
         pragma Assert (Q.Is_Open (Owner) and then Q.Borrow (Owner) /= CL.Null_Command_Queue);
         C.Close (Source, Result);
         Check_Success (Result, "close context");
      end;
      pragma Assert (Q.Associated_Context (Owner).Value = Parent);
      pragma Assert (Q.Associated_Device (Owner).Value = Device);
      pragma Assert (Q.Reference_Count (Owner).Value = 1);
      pragma Assert (Q.Properties (Owner).Value = Flags);
      Q.Flush (Owner, Result);
      Check_Success (Result, "flush");
      Q.Finish (Owner, Result);
      Check_Success (Result, "finish");
      if Explicit_Close then
         Q.Close (Owner, Result);
         Check_Success (Result, "close queue");
         pragma Assert (not Q.Is_Open (Owner));
         Q.Close (Owner, Result);
         Check_Success (Result, "close empty queue");
      end if;
   end Exercise;

   procedure Reject_Modern (Platform : D.Platform; Device : D.Device) is
      Source : C.Context;
      Owner : Q.Command_Queue;
      Result : R.Outcome;
   begin
      C.Create (Source, Platform, [Device], Result);
      Check_Success (Result, "create context for optional request");
      Q.Create (Owner, Source, Device, Options, Q.With_Properties, Result,
                Budget => (Max_Information_Bytes => 0, others => <>));
      pragma Assert (Result.Kind = R.Resource_Limit and then not Result.Status.Present, "budget must precede lookup");
      Q.Create (Owner, Source, Device, (others => <>), Q.With_Properties, Result);
      if Modern then
         pragma Assert (Result.Kind = R.Runtime_Failure and then Result.Status.Present and then
                        Result.Status.Code = CL.Invalid_Operation, "modern rejection must preserve native status");
      else
         pragma Assert (Result.Kind = R.Entry_Point_Unavailable and then not Result.Status.Present,
                        "missing modern export must be a local failure");
      end if;
      pragma Assert (not Q.Is_Open (Owner) and then Q.Borrow (Owner) = CL.Null_Command_Queue);

      --  The same owner can still be opened explicitly through the legacy path.
      Q.Create (Owner, Source, Device, Options, Q.Legacy, Result);
      Check_Success (Result, "reuse owner after optional request failed");
      Q.Close (Owner, Result);
      Check_Success (Result, "close reused owner");
   end Reject_Modern;

   procedure Recover (Platform : D.Platform; Device : D.Device) is
      Source : C.Context;
      Owner : Q.Command_Queue;
      Result : R.Outcome;
   begin
      C.Create (Source, Platform, [Device], Result);
      Check_Success (Result, "create recovery context");
      for Attempt in 1 .. 2 loop
         Q.Create (Owner, Source, Device, Options, Q.With_Properties, Result);
         pragma Assert (Result.Kind = R.Entry_Point_Unavailable and then not Result.Status.Present and then
                        not Q.Is_Open (Owner) and then Q.Borrow (Owner) = CL.Null_Command_Queue,
                        "injected lookup failure must leave the owner empty" & Attempt'Image);
      end loop;
      Q.Create (Owner, Source, Device, Options, Q.With_Properties, Result);
      Check_Success (Result, "recover modern entry point without a cached failure");
      Q.Close (Owner, Result);
      Check_Success (Result, "close recovered queue");
   end Recover;

   procedure Concurrent (Platform : D.Platform; Device : D.Device) is
      task type Caller is
         entry Join (Success : out Boolean);
      end Caller;
      task body Caller is
         Passed : Boolean := False;
      begin
         begin
            Exercise (Platform, Device, Q.With_Properties, Explicit_Close => True);
            Passed := True;
         exception
            when others => null;
         end;
         accept Join (Success : out Boolean) do
            Success := Passed;
         end Join;
      end Caller;
      Left, Right : Caller;
      Left_OK, Right_OK : Boolean;
   begin
      Left.Join (Left_OK);
      Right.Join (Right_OK);
      pragma Assert (Left_OK and Right_OK, "independent modern callers must both succeed");
   end Concurrent;
begin
   pragma Assert (Mode in "legacy" | "modern" | "recovery" | "concurrent");
   pragma Assert (Platforms.Kind = R.Success and then Platforms.Length = 1);
   declare
      Platform : constant D.Platform := Platforms.Value (1);
      Devices : constant D.Devices.Lists.Result := D.Devices.Enumerate (Platform);
   begin
      pragma Assert (Devices.Kind = R.Success and then Devices.Length = 1);
      if Mode = "recovery" then
         Recover (Platform, Devices.Value (1));
      elsif Mode = "concurrent" then
         Concurrent (Platform, Devices.Value (1));
      else
         Exercise (Platform, Devices.Value (1), Q.Legacy, Explicit_Close => True);
         Reject_Modern (Platform, Devices.Value (1));
         if Modern then
            Exercise (Platform, Devices.Value (1), Q.With_Properties, Explicit_Close => True);
            Exercise (Platform, Devices.Value (1), Q.With_Properties, Explicit_Close => False);
         end if;
         Exercise (Platform, Devices.Value (1), Q.Legacy, Explicit_Close => False);
      end if;
   end;
   Ada.Text_IO.Put_Line ("PASS: " & Mode & " loader ABI and ownership");
end Queue_Compat;