--  SPDX-License-Identifier: Apache-2.0
--  Managed access through mprotect-guarded rows. The sentinel mock keeps the
--  odd pitch, validation and failure coverage; this driver adds detection of
--  reads that leave no trace. Arguments: PLACEMENT CONTROL.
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

procedure Image_Mapping_Guard is
   package Q renames OpenCL.Command_Queues;
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package I renames OpenCL.Images;
   package M renames OpenCL.Images.Mapping;
   package R renames OpenCL.Results;
   package CL renames OpenCL.Raw;
   subtype U is CL.UInt;
   subtype Size is CL.Size_T;
   use type M.Map_State, M.Map_Mode, M.Region_State, M.Unmap_State;
   use type I.Byte_Array, R.Outcome_Kind, Size, U;

   --  Both orders match guard_fixture.c.
   type Placement is (Trailing, Leading);
   type Control is (Pixels, Padding_Read, Padding_Write, Outside_Read, Outside_Write,
                    Read_Only_Write, After_Unmap, Canary_Write, Foreign_Fault);
   type Shape is (Whole, Partial, One_Row);

   procedure Script (Fault : U) with Import, Convention => C;
   procedure Expect_Map (Geometry, Flags : U) with Import, Convention => C;
   procedure Select_Pair (Image : CL.Mem; Queue : CL.Command_Queue) with Import, Convention => C;
   procedure Verify_Pixels (Patched : U) with Import, Convention => C;
   function Image_Number return U with Import, Convention => C;
   procedure Guard_Setup (Where : U) with Import, Convention => C;
   procedure Guard_Storage (Expected : U) with Import, Convention => C;
   procedure Guard_Control (Which : U) with Import, Convention => C;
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
   Dispatch : constant String := "fewhciMQA";
   Pitch : Size := 0;
   --  Observed from the first mapping, then required of every other one.

   A : M.Map_Result;
   B : M.Unmap_Result;
   S : M.Synchronization_Result;
   K : M.Cleanup_Result;

   procedure Start (Region : in out M.Mapped_Region; Image : in out I.Image; Queue : in out Q.Command_Queue;
                    Kind : I.Managed_Format; Mode : M.Map_Mode; Part : Shape) is
      Flags : constant U := (case Mode is when M.Read_Only => 1, when M.Write_Only => 2,
                             when M.Read_Write => 3, when M.Write_Invalidate => 4);
   begin
      Script (0);
      Q.Create (Queue, Parent, Device, (others => <>), Q.Legacy, Outcome);
      Require (Outcome.Kind = R.Success, "queue");
      I.Create_2D (Image, Parent, I.To_Format (Kind), 9, 6, I.Read_Write, Outcome);
      Require (Outcome.Kind = R.Success, "image");
      Select_Pair (I.Borrow (Image), Q.Borrow (Queue));
      Expect_Map (Shape'Pos (Part), Flags);
      case Part is
         when Whole   => M.Map (Region, Queue, Image, 0, 0, 9, 6, Mode, A);
         when Partial => M.Map (Region, Queue, Image, 2, 1, 5, 4, Mode, A);
         when One_Row => M.Map (Region, Queue, Image, 2, 5, 5, 1, Mode, A);
      end case;
      Require (A.State = M.Mapped, "map");
      if Pitch = 0 then
         Pitch := M.Row_Pitch (Region);
      end if;
      --  Never the logical row: padding always separates two mapped rows.
      Require (M.Row_Pitch (Region) = Pitch and Pitch > 9 * M.Element_Size (Region), "guarded pitch");
      I.Close (Image, Outcome);
      Require (Outcome.Kind = R.Success, "image close");
      Q.Close (Queue, Outcome);
      Require (Outcome.Kind = R.Success, "queue close");
      Audit (Dispatch & "mq", 1, 1);
   end Start;

   --  The fixture's pixel formula at a mapping-relative position.
   function Pixels_Of (Region : M.Mapped_Region; Part : Shape; X, Y, W, H : Natural) return I.Byte_Array is
      P : constant Positive := Positive (M.Element_Size (Region));
      Left : constant Natural := X + (if Part = Whole then 0 else 2);
      Top : constant Natural := Y + (case Part is when Whole => 0, when Partial => 1, when One_Row => 5);
   begin
      return Bytes : I.Byte_Array (1 .. W * H * P) do
         for J in 0 .. Bytes'Length - 1 loop
            Bytes (J + 1) := I.Byte (((Left + J / P mod W) * 11 + (Top + J / P / W) * 29 + (J mod P) * 7
                                      + Integer (Image_Number)) mod 256);
         end loop;
      end return;
   end Pixels_Of;

   procedure Check_Read (Region : M.Mapped_Region; Part : Shape; X, Y, W, H : Natural) is
      Expected : constant I.Byte_Array := Pixels_Of (Region, Part, X, Y, W, H);
      Actual : I.Byte_Array (Expected'Range) := [others => 0];
   begin
      M.Read (Region, Size (X), Size (Y), Size (W), Size (H), Actual, Outcome);
      Require (Outcome.Kind = R.Success and Actual = Expected, "read bytes");
   end Check_Read;

   procedure Exercise (Kind : I.Managed_Format; Mode : M.Map_Mode; Part : Shape) is
      Image : I.Image;
      Queue : Q.Command_Queue;
      Region : M.Mapped_Region;
      W : constant Positive := (if Part = Whole then 9 else 5);
      H : constant Positive := (case Part is when Whole => 6, when Partial => 4, when One_Row => 1);
      Patched : constant Boolean := Mode /= M.Read_Only and Part /= One_Row;
   begin
      Start (Region, Image, Queue, Kind, Mode, Part);
      Guard_Storage (1);
      if Mode in M.Read_Only | M.Read_Write then
         Check_Read (Region, Part, 0, 0, W, H);
         for Y in 0 .. H - 1 loop
            Check_Read (Region, Part, 0, Y, 1, 1);
            Check_Read (Region, Part, W - 1, Y, 1, 1);
         end loop;
      end if;
      if Mode /= M.Read_Only then
         --  An invalidated region is undefined until every pixel is written.
         M.Write (Region, 0, 0, Size (W), Size (H), Pixels_Of (Region, Part, 0, 0, W, H), Outcome);
         Require (Outcome.Kind = R.Success, "write");
      end if;
      if Patched then
         declare
            Patch : I.Byte_Array (1 .. 6 * Integer (M.Element_Size (Region)));
         begin
            for J in Patch'Range loop
               Patch (J) := I.Byte (156 + J);
            end loop;
            M.Write (Region, (if Part = Whole then 3 else 1), (if Part = Whole then 2 else 1), 3, 2, Patch, Outcome);
            Require (Outcome.Kind = R.Success, "patch");
         end;
      end if;
      Verify_Pixels (0);  --  Nothing reaches the image before the unmap runs.
      M.Unmap (Region, B);
      Require (B.State = M.Accepted, "acceptance");
      M.Synchronize (Region, S);
      Require (S.Region = M.Unmapped, "completion");
      Guard_Storage (1);
      M.Close (Region, K);
      Require (K.Region = M.Empty, "cleanup");
      Guard_Storage (0);
      Audit ("UFSEmq");
      Verify_Pixels (Boolean'Pos (Patched));
   end Exercise;

   --  Rejected or unproven unmaps keep the storage; retries still complete.
   procedure Retry (Fault : U) is
      Region : M.Mapped_Region;
      Image : I.Image;
      Queue : Q.Command_Queue;
   begin
      Start (Region, Image, Queue, I.RGBA_Unsigned_Int8, M.Read_Write, Partial);
      Script (Fault);
      M.Unmap (Region, B);
      if Fault = 20 then
         Require (B.State = M.Enqueue_Failed and M.Is_Mapped (Region), "rejected unmap");
         Check_Read (Region, Partial, 0, 0, 5, 4);
         Script (0);
         M.Unmap (Region, B);
      else
         M.Synchronize (Region, S);
         Require (S.Region = M.Unmap_Pending, "pending");
         Script (0);
      end if;
      Guard_Storage (1);
      M.Synchronize (Region, S);
      Require (S.Region = M.Unmapped, "retry");
      M.Close (Region, K);
      Require (K.Region = M.Empty, "cleanup");
      Guard_Storage (0);
      Audit ((case Fault is when 20 => "UUFSEmq", when 23 => "UFFSEmq", when others => "UFSFSEmq"));
      Verify_Pixels (0);
   end Retry;

   procedure Automatic is
   begin
      declare
         Region : M.Mapped_Region;
         Image : I.Image;
         Queue : Q.Command_Queue;
      begin
         Start (Region, Image, Queue, I.RGBA_Unsigned_Int8, M.Read_Write, Partial);
         Guard_Storage (1);
      end;
      Audit ("UFSEmq");
      Guard_Storage (0);
      Verify_Pixels (0);
   end Automatic;

   procedure Run_Control (Which : Control) is
      Region : M.Mapped_Region;
      Image : I.Image;
      Queue : Q.Command_Queue;
   begin
      Start (Region, Image, Queue, I.RGBA_Unsigned_Int8,
             (if Which = Read_Only_Write then M.Read_Only else M.Read_Write), Partial);
      if Which = After_Unmap then
         M.Unmap (Region, B);
         Require (B.State = M.Accepted, "acceptance");
      end if;
      Guard_Control (Control'Pos (Which));
      Require (Which = Pixels, "guard failed");
      M.Unmap (Region, B);
      M.Synchronize (Region, S);
      M.Close (Region, K);
      Require (K.Region = M.Empty, "cleanup");
      Guard_Storage (0);
      Verify_Pixels (0);
   end Run_Control;
begin
   C.Create (Parent, Platform, D.Devices.CPU, Outcome);
   Require (Outcome.Kind = R.Success, "context");
   if Ada.Command_Line.Argument_Count = 2 then
      Guard_Setup (Placement'Pos (Placement'Value (Ada.Command_Line.Argument (1))));
      Run_Control (Control'Value (Ada.Command_Line.Argument (2)));
      Ada.Text_IO.Put_Line ("PASS: image mapping guard pixels");
   else
      for Where in Placement loop
         Guard_Setup (Placement'Pos (Where));
         for Kind in I.Managed_Format loop
            for Mode in M.Map_Mode loop
               for Part in Shape loop
                  Exercise (Kind, Mode, Part);
               end loop;
            end loop;
         end loop;
         Retry (20);
         Retry (23);
         Retry (24);
         Automatic;
      end loop;
      Ada.Text_IO.Put_Line ("PASS: image mapping guard");
   end if;
   C.Close (Parent, Outcome);
   Require (Outcome.Kind = R.Success, "context close");
end Image_Mapping_Guard;
