--  SPDX-License-Identifier: Apache-2.0
with Ada.Command_Line;
with Ada.Text_IO;
with Interfaces.C;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Images.Mapping;
with OpenCL.Results;
with OpenCL.Raw;

procedure Image_Mapping_Mock is
   package Q renames OpenCL.Command_Queues;
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package I renames OpenCL.Images;
   package M renames OpenCL.Images.Mapping;
   package R renames OpenCL.Results;
   package CL renames OpenCL.Raw;
   subtype U is CL.UInt;
   subtype Size is CL.Size_T;
   use type M.Map_State, M.Map_Step, M.Map_Mode, M.Region_State, M.Unmap_State;
   use type I.Byte, I.Byte_Array, R.Outcome_Kind, CL.Int, CL.Map_Flags, Size, U;

   procedure Script (Fault : U) with Import, Convention => C;
   procedure Expect_Map (Shape, Flags : U) with Import, Convention => C;
   procedure Select_Pair (Image : CL.Mem; Queue : CL.Command_Queue) with Import, Convention => C;
   procedure Verify_Pixels (Patched : U) with Import, Convention => C;
   procedure Control (Which : U) with Import, Convention => C;
   function Image_Number return U with Import, Convention => C;
   procedure Trace (Calls : Interfaces.C.char_array; Images, Queues, Events : CL.Int)
     with Import, Convention => C, External_Name => "audit";
   procedure Audit (Calls : String; Images, Queues, Events : CL.Int := 0) is
   begin
      Trace (Interfaces.C.To_C (Calls), Images, Queues, Events);
   end Audit;

   procedure Require (Test : Boolean; Label : String) is
   begin
      if not Test then
         Ada.Text_IO.Put_Line ("ORACLE: " & Label);
         --  Terminate before finalizers can mask the primary rejection.
         declare
            procedure Stop (Code : CL.Int) with Import, Convention => C, External_Name => "exit", No_Return;
         begin
            Stop (42);
         end;
      end if;
   end Require;

   Platform : constant D.Platform := D.Platforms.Enumerate.Value (1);
   Device : constant D.Device := D.Devices.Enumerate (Platform, D.Devices.CPU).Value (1);
   Parent : C.Context;
   Outcome : R.Outcome;
   Prefix : constant String := "fewhci";
   Dispatch : constant String := Prefix & "MQA";
   Completed : constant String := "UFSEmq";

   procedure Setup (Image : in out I.Image; Queue : in out Q.Command_Queue;
                    Kind : I.Managed_Format := I.RGBA_Unsigned_Int8) is
   begin
      Script (0);
      Q.Create (Queue, Parent, Device, (others => <>), Q.Legacy, Outcome);
      Require (Outcome.Kind = R.Success, "queue");
      I.Create_2D (Image, Parent, I.To_Format (Kind), 9, 6, I.Read_Write, Outcome);
      Require (Outcome.Kind = R.Success, "image");
      Select_Pair (I.Borrow (Image), Q.Borrow (Queue));
      Expect_Map (1, 3);
   end Setup;

   procedure Drop (Image : in out I.Image; Queue : in out Q.Command_Queue) is
   begin
      Script (0);
      I.Close (Image, Outcome);
      Require (Outcome.Kind = R.Success, "image close");
      Q.Close (Queue, Outcome);
      Require (Outcome.Kind = R.Success, "queue close");
   end Drop;

   A : M.Map_Result;
   B : M.Unmap_Result;
   S : M.Synchronization_Result;
   K : M.Cleanup_Result;
   procedure Start (Region : in out M.Mapped_Region; Image : I.Image; Queue : Q.Command_Queue;
                    Budget : M.Limits := M.Default_Limits) is
   begin
      M.Map (Region, Queue, Image, 2, 1, 5, 4, M.Read_Write, A, Budget);
   end Start;

   procedure Complete (Region : in out M.Mapped_Region) is
      Host : I.Byte_Array (1 .. 4) := [others => 0];
   begin
      M.Unmap (Region, B);
      Require (B.State = M.Accepted and M.State (Region) = M.Unmap_Pending and not M.Is_Mapped (Region),
               "acceptance");
      M.Read (Region, 0, 0, 1, 1, Host, Outcome);
      Require (Outcome.Kind = R.Invalid_Argument, "after acceptance");
      M.Write (Region, 0, 0, 1, 1, Host, Outcome);
      Require (Outcome.Kind = R.Invalid_Argument, "after acceptance");
      M.Unmap (Region, B);
      Require (B.State = M.Not_Submitted, "duplicate unmap");
      M.Close (Region, K);
      Require (K.Result.Kind = R.Invalid_Argument, "pending close");
      M.Synchronize (Region, S);
      Require (S.Region = M.Unmapped and S.Command.Code = 0, "completion");
      M.Close (Region, K);
      Require (K.Region = M.Empty and not K.Memory_Abandoned, "cleanup");
   end Complete;

   procedure Exercise (Kind : I.Managed_Format; Mode : M.Map_Mode; Whole : Boolean) is
      Image : I.Image;
      Queue : Q.Command_Queue;
      Region : M.Mapped_Region;
      P : constant Positive := (case Kind is when I.R_Unsigned_Int8 => 1, when I.RGBA_Float32 => 16,
                               when others => 4);
      X : constant Size := (if Whole then 0 else 2);
      Y : constant Size := (if Whole then 0 else 1);
      W : constant Size := (if Whole then 9 else 5);
      H : constant Size := (if Whole then 6 else 4);
      Flags : constant U := (case Mode is when M.Read_Only => 1, when M.Write_Only => 2,
                             when M.Read_Write => 3, when M.Write_Invalidate => 4);
      Data : I.Byte_Array (Integer'First .. Integer'First + (Integer (W*H)*P - 1)) := [others => 0];
      Patch : I.Byte_Array (Integer'Last - (6*P - 1) .. Integer'Last);
   begin
      Setup (Image, Queue, Kind);
      Expect_Map ((if Whole then 0 else 1), Flags);
      M.Map (Region, Queue, Image, X, Y, W, H, Mode, A);
      Require (A.State = M.Mapped and M.Width (Region) = W and M.Height (Region) = H
               and M.Element_Size (Region) = Size (P) and M.Row_Pitch (Region) = Size (9*P + 7)
               and M.Access_Mode (Region) = Mode, "metadata");
      Audit (Dispatch, 2, 2);
      Drop (Image, Queue);
      Audit ("mq", 1, 1);
      if Ada.Command_Line.Argument_Count = 1 then
         Control (U'Value (Ada.Command_Line.Argument (1)));
         Require (False, "guard failed");
      end if;
      M.Read (Region, 0, 0, W, H, Data, Outcome);
      if Mode in M.Read_Only | M.Read_Write then
         Require (Outcome.Kind = R.Success, "read");
         for J in 0 .. Data'Length - 1 loop
            declare
               Col : constant Natural := J / P mod Integer (W) + Integer (X);
               Row : constant Natural := J / P / Integer (W) + Integer (Y);
            begin
               Require (Data (Data'First + J) = I.Byte ((Col*11 + Row*29 + (J mod P)*7 +
                        Integer (Image_Number)) mod 256), "read bytes");
            end;
         end loop;
      else
         Require (Outcome.Kind = R.Invalid_Argument and Data = [Data'Range => 0], "read permission");
      end if;
      for J in 0 .. Patch'Length - 1 loop
         Patch (Patch'First + J) := I.Byte (157 + J);
      end loop;
      M.Write (Region, 3-X, 2-Y, 3, 2, Patch, Outcome);
      Require (Outcome.Kind = (if Mode = M.Read_Only then R.Invalid_Argument else R.Success), "write permission");
      Verify_Pixels (Boolean'Pos (Mode /= M.Read_Only));
      Complete (Region);
      Audit (Completed);
   end Exercise;

   procedure Bounds is
      Image : I.Image;
      Queue : Q.Command_Queue;
      Region : M.Mapped_Region;
      Host : I.Byte_Array (-10 .. 9) := [others => 9];
      Bad : constant array (1 .. 6) of M.Map_Mask := [0, 5, 6, 7, 8, 2**63];
      procedure Reject (Step : M.Map_Step; Calls : String) is
      begin
         Require (A.State = M.Not_Submitted and A.Rejected_At = Step, "validation");
         Audit (Calls, 1, 1);
      end Reject;
   begin
      Start (Region, Image, Queue);
      Require (A.Rejected_At = M.Owners, "closed");
      Setup (Image, Queue);
      for Flag of Bad loop
         M.Map (Region, Queue, Image, 2, 1, 5, 4, Flag, A);
         Reject (M.Flags, "");
      end loop;
      M.Map (Region, Queue, Image, 0, 0, 0, 1, M.Read_Only, A);
      Reject (M.Empty_Region, "");
      M.Map (Region, Queue, Image, 0, 0, 1, 0, M.Read_Only, A);
      Reject (M.Empty_Region, "");
      Expect_Map (1, 1);
      M.Map (Region, Queue, Image, Size'Last, 1, 5, 4, M.Read_Only, A);
      Reject (M.Image_Bounds, "few");
      M.Map (Region, Queue, Image, 2, 3, 5, 4, M.Read_Only, A);
      Reject (M.Image_Bounds, "fewh");
      M.Map (Region, Queue, Image, 0, 0, Size'Last, 1, M.Read_Only, A);
      Reject (M.Representation, "fe");
      M.Map (Region, Queue, Image, 0, 0, 2, Size'Last, M.Read_Only, A);
      Reject (M.Representation, "fe");
      Start (Region, Image, Queue, (Max_Map_Bytes => 79, others => <>));
      Reject (M.Map_Limit, "fe");
      Start (Region, Image, Queue, (Information => (Max_Information_Bytes => 1, others => <>), others => <>));
      Reject (M.Image_Format_Query, "");
      Script (31); Start (Region, Image, Queue); Reject (M.Unsupported_Format, "f");
      Script (32); Start (Region, Image, Queue); Reject (M.Element_Size_Mismatch, "fe");
      Script (33); Start (Region, Image, Queue); Reject (M.Image_Context, Prefix);
      Script (34); Start (Region, Image, Queue); Reject (M.Image_Format_Query, "f");
      Require (A.Validation.Status.Code = -341, "query status");
      Script (0);
      Expect_Map (2, 3);
      M.Map (Region, Queue, Image, 2, 5, 5, 1, M.Map_Mask'(3), A,
             (Max_Map_Bytes => 20, Max_Span_Bytes => 20, Max_Access_Bytes => 16, others => <>));
      Require (A.State = M.Mapped, "one row span");
      Start (Region, Image, Queue);
      Require (A.Rejected_At = M.Destination, "occupied");
      M.Read (Region, 0, 0, 5, 1, Host, Outcome);
      Require (Outcome.Kind = R.Resource_Limit, "access limit");
      M.Write (Region, 0, 0, 5, 1, Host, Outcome);
      Require (Outcome.Kind = R.Resource_Limit, "access limit");
      M.Read (Region, 0, 0, 1, 1, Host, Outcome);
      Require (Outcome.Kind = R.Invalid_Argument, "exact length");
      M.Write (Region, 0, 0, 2, 1, Host (0 .. 3), Outcome);
      Require (Outcome.Kind = R.Invalid_Argument, "short");
      M.Read (Region, 0, 0, 0, 1, Host (1 .. 0), Outcome);
      Require (Outcome.Kind = R.Invalid_Argument, "empty");
      M.Read (Region, Size'Last, 0, 2, 1, Host (0 .. 7), Outcome);
      Require (Outcome.Kind = R.Invalid_Argument, "overflow");
      M.Write (Region, 0, Size'Last, 1, 1, Host (0 .. 3), Outcome);
      Require (Outcome.Kind = R.Invalid_Argument and Host = [Host'Range => 9], "bounds");
      Verify_Pixels (0);
      M.Read (Region, 1, 0, 4, 1, Host (-10 .. 5), Outcome);
      Require (Outcome.Kind = R.Success and Host (-10) = I.Byte ((33 + 145 + Integer (Image_Number)) mod 256),
               "relative row");
      Drop (Image, Queue);
      Complete (Region);
      Audit (Dispatch & "mq" & Completed);
   end Bounds;

   procedure Failure (Fault : U) is
      Image : I.Image;
      Queue : Q.Command_Queue;
      Region : M.Mapped_Region;
      Host : I.Byte_Array (1 .. 4) := [others => 1];
   begin
      Setup (Image, Queue);
      Script (Fault);
      Start (Region, Image, Queue, (Max_Span_Bytes => (if Fault = 18 then 148 else 149), others => <>));
      Script (0);
      case Fault is
         when 1 =>
            Require (A.State = M.Retain_Failed and A.Memory_Retain.Status.Code = -101, "retain error");
            Audit (Prefix & "M", 1, 1);
         when 2 | 3 =>
            Require (A.State = M.Retain_Failed and A.Queue_Retain.Status.Code = -102, "queue error");
            if Fault = 3 then
               Require (A.Region = M.Cleanup_Debt and A.Memory_Rollback.Status.Code = -103, "rollback debt");
               M.Close (Region, K);
            end if;
            Audit ((if Fault = 3 then Prefix & "MQmm" else Prefix & "MQm"), 1, 1);
         when 5 | 6 =>
            Require (A.State = M.Map_Failed and A.Map_Status.Code = -205, "map error");
            if Fault = 6 then
               Require (A.Region = M.Cleanup_Debt and A.Queue_Rollback.Status.Code = -104, "queue debt");
               M.Close (Region, K);
            end if;
            Audit ((if Fault = 6 then Dispatch & "qmq" else Dispatch & "qm"), 1, 1);
         when 10 .. 12 =>
            Require (A.State = M.Inconsistent and M.Status (Region).Mapping_Unknown and
                     A.Map_Status.Present = (Fault /= 12), "contradiction");
            Drop (Image, Queue);
            M.Close (Region, K);
            Require (K.Memory_Abandoned, "unknown abandonment");
            Audit (Dispatch & "mqq", 1);
            return;
         when 13 .. 18 =>
            Require (A.State = M.Mapped_Inaccessible and A.Map_Status.Code = 0
                     and not M.Is_Mapped (Region) and not M.Status (Region).Mapping_Unknown, "unsafe pitch");
            Drop (Image, Queue);
            M.Read (Region, 0, 0, 1, 1, Host, Outcome);
            Require (Outcome.Kind = R.Invalid_Argument, "inaccessible");
            M.Write (Region, 0, 0, 1, 1, Host, Outcome);
            Require (Outcome.Kind = R.Invalid_Argument, "inaccessible");
            M.Close (Region, K);
            Require (K.Region = M.Mapped_Inaccessible, "inaccessible debt");
            Complete (Region);
            Audit (Dispatch & "mq" & Completed);
            return;
         when others => raise Program_Error;
      end case;
      Drop (Image, Queue);
      Audit ("mq");
   end Failure;

   procedure Lifecycle (Fault : U) is
      Region : M.Mapped_Region;
   begin
      declare
         Image : I.Image;
         Queue : Q.Command_Queue;
      begin
         Setup (Image, Queue);
         Start (Region, Image, Queue);
      end;
      Audit (Dispatch & "qm", 1, 1);
      Script (Fault);
      M.Unmap (Region, B);
      if Fault = 20 then
         Require (B.Enqueue.Status.Code = -220 and B.State = M.Enqueue_Failed and M.Is_Mapped (Region),
                  "rejected unmap");
         Script (0);
         Complete (Region);
         Audit ("U" & Completed);
         return;
      end if;
      M.Synchronize (Region, S);
      case Fault is
         when 4 =>
            M.Close (Region, K);
            Require (K.Region = M.Cleanup_Debt and K.Result.Status.Code = -105
                     and K.Memory_Release.Status.Code = -103 and K.Queue_Release.Status.Code = -104,
                     "release debt");
            Audit (Completed, 1, 1, 1);
            Script (0);
            M.Close (Region, K);
            Require (K.Region = M.Empty, "debt retry");
            Audit ("Emq");
         when 23 | 24 =>
            Require (S.Region = M.Unmap_Pending and S.Result.Status.Code = -200 - CL.Int (Fault), "retry");
            Audit ((if Fault = 23 then "UF" else "UFS"), 1, 1, 1);
            Script (0);
            M.Synchronize (Region, S);
            Require (S.Region = M.Unmapped, "sync retry");
            M.Close (Region, K);
            Audit ("FSEmq");
         when 21 | 22 | 25 | 26 =>
            Require (S.Region = M.Failed and M.Status (Region).Mapping_Unknown, "failed completion");
            if Fault = 22 then
               Require (B.Enqueue.Status.Code = -222 and not M.Status (Region).Event_Owned, "foreign event");
            elsif Fault = 25 then
               Require (S.Command.Code = -225, "execution status");
            end if;
            M.Close (Region, K);
            Require (K.Memory_Abandoned, "abandonment");
            Audit ((if Fault < 23 then "UFq" else "UFSEq"), 1);
         when others => raise Program_Error;
      end case;
   end Lifecycle;

   procedure Automatic (Fault : U) is
   begin
      declare
         Region : M.Mapped_Region;
         Image : I.Image;
         Queue : Q.Command_Queue;
      begin
         Setup (Image, Queue);
         Script (Fault);
         Start (Region, Image, Queue);
         Drop (Image, Queue);
         Audit (Dispatch & "mq", 1, 1);
         Script (Fault);
      end;
      case Fault is
         when 20 => Audit ("U", 1, 1);
         when 23 => Audit ("UF", 1, 1, 1);
         when 24 => Audit ("UFS", 1, 1, 1);
         when 25 => Audit ("UFSEq", 1);
         when others => Audit (Completed);
      end case;
   end Automatic;

   procedure Independent is
      X, Y : M.Mapped_Region;
      First, Second : I.Image;
      Left, Right : Q.Command_Queue;
   begin
      Setup (First, Left);
      Start (X, First, Left);
      Audit (Dispatch, 2, 2);
      Setup (Second, Right);
      Start (Y, Second, Right);
      Audit (Dispatch, 2, 2);
      Select_Pair (I.Borrow (First), Q.Borrow (Left));
      Drop (First, Left);
      Complete (X);
      Audit ("mq" & Completed);
      Select_Pair (I.Borrow (Second), Q.Borrow (Right));
      Drop (Second, Right);
      Complete (Y);
      Audit ("mq" & Completed);
   end Independent;
begin
   C.Create (Parent, Platform, D.Devices.CPU, Outcome);
   Require (Outcome.Kind = R.Success, "context");
   for Kind in I.Managed_Format loop
      for Mode in M.Map_Mode loop
         Exercise (Kind, Mode, True);
         Exercise (Kind, Mode, False);
      end loop;
   end loop;
   Bounds;
   for Fault in U range 1 .. 26 loop
      case Fault is
         when 1 .. 3 | 5 | 6 | 10 .. 18 => Failure (Fault);
         when 4 | 20 .. 26 => Lifecycle (Fault);
         when others => null;
      end case;
      if Fault in 13 | 20 | 23 .. 25 then
         Automatic (Fault);
      end if;
   end loop;
   Automatic (0);
   Independent;
   C.Close (Parent, Outcome);
   Require (Outcome.Kind = R.Success, "context close");
   Ada.Text_IO.Put_Line ("PASS: image mapping mock");
end Image_Mapping_Mock;
