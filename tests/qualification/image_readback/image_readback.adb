--  SPDX-License-Identifier: Apache-2.0
--  OPENCL-019-R1 diagnostic: blocking image write then blocking read, no kernel
--  or sampler. Uses only APIs present before OPENCL-019.
--
--    image_readback STORAGE [poison|-] [DEVICE-INDEX]
--
--  STORAGE is constant, variable, library, heap, aligned_constant or
--  aligned_variable. "constant" declares the source exactly as live case B of
--  tests/samplers/live does. With "poison" the image is first filled from heap
--  storage, so that a write which does nothing cannot pass on stale bytes.
--  All 192 bytes are compared. Exit status 1 reports a mismatch. The aligned
--  variants use 16 bytes: with Alignment => 64, GNAT 16.1.0 passes wrong array
--  bounds to an aliased formal and Write rejects the call (Host_Length).
with Ada.Command_Line; use Ada.Command_Line;
with Ada.Strings.Fixed;
with Ada.Text_IO; use Ada.Text_IO;
with System.Storage_Elements; use System.Storage_Elements;
with OpenCL.Buffers;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Images;
with OpenCL.Results;

procedure Image_Readback is
   package B renames OpenCL.Buffers;
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package I renames OpenCL.Images;
   package Q renames OpenCL.Command_Queues;
   package R renames OpenCL.Results;
   use type B.Byte, R.Outcome_Kind, I.Transfer_State;

   Width    : constant := 8;
   Height   : constant := 6;
   Size     : constant := Width * Height * 4;
   Sentinel : constant B.Byte := 16#A5#;

   --  Sources keep the unconstrained nominal subtype Byte_Array, as Write
   --  requires; GNAT then stores the bounds ahead of the elements.
   Library_Source : aliased B.Byte_Array := [0 .. Size - 1 => Sentinel];

   Platform : constant D.Platform := D.Platforms.Enumerate.Value (1);
   Index    : constant Positive := (if Argument_Count >= 3 then Positive'Value (Argument (3)) else 1);
   Device   : constant D.Device := D.Devices.Enumerate (Platform).Value (Index);
   Poison   : constant Boolean := Argument_Count >= 2 and then Argument (2) = "poison";

   Context : C.Context;
   Queue   : Q.Command_Queue;
   Result  : R.Outcome;

   procedure Require (Valid : Boolean; Step : String) is
   begin
      if not Valid then
         raise Program_Error with Step;
      end if;
   end Require;

   --  The /proc/self/maps permissions and path holding Address.
   function Mapping (Address : System.Address) return String is
      Target : constant Integer_Address := To_Integer (Address);
      File   : File_Type;
   begin
      Open (File, In_File, "/proc/self/maps");
      while not End_Of_File (File) loop
         declare
            Line  : constant String := Get_Line (File);
            Dash  : constant Natural := Ada.Strings.Fixed.Index (Line, "-");
            Space : constant Natural := Ada.Strings.Fixed.Index (Line, " ");
            Path  : constant Natural := Ada.Strings.Fixed.Index (Line, "/");
            Low   : constant Integer_Address := Integer_Address'Value ("16#" & Line (Line'First .. Dash - 1) & "#");
            High  : constant Integer_Address := Integer_Address'Value ("16#" & Line (Dash + 1 .. Space - 1) & "#");
         begin
            if Target >= Low and then Target < High then
               Close (File);
               return Line (Space + 1 .. Space + 4) & " " &
                 (if Path = 0 then "(anonymous)" else Line (Path .. Line'Last));
            end if;
         end;
      end loop;
      Close (File);
      return "unmapped";
   end Mapping;

   function Diagnosis (Transfer : I.Transfer_Result) return String is
     (Transfer.State'Image & " " & Transfer.Rejected_At'Image &
      (if Transfer.Transfer_Status.Present then " status=" & Transfer.Transfer_Status.Code'Image else ""));

   procedure Check (Source : aliased B.Byte_Array) is
      Image    : I.Image;
      Actual   : aliased B.Byte_Array := [0 .. Size - 1 => 0];
      Transfer : I.Transfer_Result;
      Wrong    : Natural := 0;
      First    : Integer := -1;
      Hex      : constant String := "0123456789abcdef";
   begin
      I.Create_2D (Image, Context, I.To_Format (I.RGBA_Unsigned_Int8), Width, Height, I.Write_Only, Result);
      Require (Result.Kind = R.Success, "image");
      if Poison then
         declare
            type Access_Bytes is access B.Byte_Array;
            Filler : constant Access_Bytes := new B.Byte_Array'(0 .. Size - 1 => 16#3C#);
         begin
            I.Write (Queue, Image, 0, 0, Width, Height, Filler.all, Transfer);
            Require (Transfer.State = I.Completed, "poison write");
            I.Read (Queue, Image, 0, 0, Width, Height, Actual, Transfer);
            Require (Transfer.State = I.Completed and then (for all V of Actual => V = 16#3C#), "poison readback");
         end;
         Actual := [others => 0];
      end if;
      I.Write (Queue, Image, 0, 0, Width, Height, Source, Transfer);
      Require (Transfer.State = I.Completed, "write: " & Diagnosis (Transfer));
      I.Read (Queue, Image, 0, 0, Width, Height, Actual, Transfer);
      Require (Transfer.State = I.Completed, "read: " & Diagnosis (Transfer));
      for Position in Actual'Range loop
         if Actual (Position) /= Sentinel then
            Wrong := Wrong + 1;
            if First < 0 then
               First := Position;
            end if;
         end if;
      end loop;
      Put_Line ((if Wrong = 0 then "PASS " else "FAIL ") & Argument (1) & (if Poison then " poison" else "") &
                " device=" & Index'Image & " address mod 64=" &
                Integer_Address'Image (To_Integer (Source'Address) mod 64) & " map=[" & Mapping (Source'Address) &
                "] source_intact=" & Boolean'Image (for all V of Source => V = Sentinel) &
                " wrong=" & Wrong'Image & "/192 first=" & First'Image);
      if Wrong /= 0 then
         for Row in 0 .. Height - 1 loop
            Put ("  row" & Row'Image & ":");
            for Column in 0 .. Width * 4 - 1 loop
               declare
                  V : constant Natural := Natural (Actual (Row * Width * 4 + Column));
               begin
                  Put ((if Column mod 4 = 0 then " " else "") & Hex (V / 16 + 1) & Hex (V mod 16 + 1));
               end;
            end loop;
            New_Line;
         end loop;
         Set_Exit_Status (Failure);
      end if;
      I.Close (Image, Result);
      Require (Result.Kind = R.Success, "image close");
   end Check;

   procedure Constant_Source is
      --  As declared by live case B.
      Initial : aliased constant B.Byte_Array := [0 .. Width * Height * 4 - 1 => Sentinel];
   begin
      Check (Initial);
   end Constant_Source;

   procedure Variable_Source is
      Initial : aliased B.Byte_Array := [0 .. Width * Height * 4 - 1 => Sentinel];
   begin
      Check (Initial);
      Initial (0) := 0;
   end Variable_Source;

   procedure Aligned_Constant_Source is
      Initial : aliased constant B.Byte_Array := [0 .. Size - 1 => Sentinel] with Alignment => 16;
   begin
      Check (Initial);
   end Aligned_Constant_Source;

   procedure Aligned_Variable_Source is
      Initial : aliased B.Byte_Array := [0 .. Size - 1 => Sentinel] with Alignment => 16;
   begin
      Check (Initial);
      Initial (0) := 0;
   end Aligned_Variable_Source;

   procedure Heap_Source is
      type Access_Bytes is access B.Byte_Array;
      Initial : constant Access_Bytes := new B.Byte_Array'(0 .. Size - 1 => Sentinel);
   begin
      Check (Initial.all);
   end Heap_Source;
begin
   C.Create (Context, Platform, [Device], Result);
   Require (Result.Kind = R.Success, "context");
   Q.Create (Queue, Context, Device, (others => <>), Q.Legacy, Result);
   Require (Result.Kind = R.Success, "queue");
   if Argument (1) = "constant" then
      Constant_Source;
   elsif Argument (1) = "variable" then
      Variable_Source;
   elsif Argument (1) = "library" then
      Check (Library_Source);
      Library_Source (0) := 0;
   elsif Argument (1) = "heap" then
      Heap_Source;
   elsif Argument (1) = "aligned_constant" then
      Aligned_Constant_Source;
   elsif Argument (1) = "aligned_variable" then
      Aligned_Variable_Source;
   else
      raise Program_Error with "unknown storage";
   end if;
end Image_Readback;
