--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Fixed;
with Ada.Text_IO;
with Interfaces.C;
with OpenCL.Buffers;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Images.Operations;
with OpenCL.Raw;
with OpenCL.Results;
with System;

procedure Image_Ops_Mock is
   package B renames OpenCL.Buffers;
   package I renames OpenCL.Images;
   package O renames OpenCL.Images.Operations;
   package Q renames OpenCL.Command_Queues;
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package CL renames OpenCL.Raw;
   package R renames OpenCL.Results;
   subtype U is Interfaces.C.unsigned;
   subtype Size is D.Native_Size;
   use type B.Byte_Array, I.Managed_Format, O.Command_State, O.Command_Step, R.Runtime_Status,
            R.Outcome_Kind, CL.Size_T, CL.Float, D.Byte_Count, U;

   Copy_Op        : constant U := 1;
   To_Buffer_Op   : constant U := 2;
   From_Buffer_Op : constant U := 3;
   Fill_Op        : constant U := 4;

   --  Ledger letters: F format, E element size, W width, H height, S buffer size,
   --  Q queue context, I image context, B buffer context; C copy, T image to
   --  buffer, U buffer to image, L fill; N finish; R any release.
   Copy_Trace        : constant String := "FEFEWHWHQIICN";
   Fill_Trace        : constant String := "FEWHQILN";
   To_Buffer_Trace   : constant String := "FEWHSQIBTN";
   From_Buffer_Trace : constant String := "FESWHQBIUN";

   procedure Native_Expect (Op : U; Queue : CL.Command_Queue; Source, Destination : CL.Mem;
                            SX, SY, DX, DY, Width, Height, Offset : CL.Size_T; Color : System.Address;
                            Enqueue_Code, Finish_Code : CL.Int)
     with Import, Convention => C, External_Name => "ops_expect";
   procedure Native_Begin with Import, Convention => C, External_Name => "ops_begin";
   procedure Native_End (Text : System.Address; Capacity : CL.Size_T)
     with Import, Convention => C, External_Name => "ops_end";
   procedure Fail_Info (Item : CL.Mem; Selector : CL.UInt; Code : CL.Int)
     with Import, Convention => C, External_Name => "ops_fail_info";
   procedure Fail_Queue_Info (Item : CL.Command_Queue; Selector : CL.UInt; Code : CL.Int)
     with Import, Convention => C, External_Name => "ops_fail_info";
   procedure Override_Element (Item : CL.Mem; Element : CL.Size_T)
     with Import, Convention => C, External_Name => "ops_override_element";
   procedure Override_Format (Item : CL.Mem; Order : CL.Channel_Order; Kind : CL.Channel_Type)
     with Import, Convention => C, External_Name => "ops_override_format";
   procedure Rendezvous with Import, Convention => C, External_Name => "ops_rendezvous";
   function Disjoint_Meetings return U with Import, Convention => C, External_Name => "ops_disjoint_meetings";
   procedure Abandon with Import, Convention => C, External_Name => "ops_abandon";
   function Commands return U with Import, Convention => C, External_Name => "ops_commands";
   function Pending return U with Import, Convention => C, External_Name => "ops_pending";
   procedure Native_Load (Item : CL.Mem; Data : System.Address; N : CL.Size_T)
     with Import, Convention => C, External_Name => "ops_load";
   procedure Native_Bytes (Item : CL.Mem; Data : System.Address; N : CL.Size_T)
     with Import, Convention => C, External_Name => "ops_bytes";
   procedure Done with Import, Convention => C, External_Name => "ops_done";

   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
   Selected : constant D.Platform := Platforms.Value (1);
   Devices : constant D.Devices.Lists.Result := D.Devices.Enumerate (Selected, D.Devices.CPU);
   Device : constant D.Device := Devices.Value (1);
   Scenarios : Natural := 0;

   --  Independently stated fill inputs and the pixel each must produce.
   type Unsigneds is array (1 .. 4) of aliased CL.UInt with Convention => C;
   type Floats is array (1 .. 4) of aliased CL.Float with Convention => C;

   function Element (Kind : I.Managed_Format) return Natural is
     (case Kind is when I.R_Unsigned_Int8 => 1, when I.RGBA_Unsigned_Int8 | I.RGBA_Unorm_Int8 => 4,
                   when I.RGBA_Float32 => 16);

   type Extent_Cases is array (Positive range <>) of I.Extent_2D;
   type Offset_Cases is array (Positive range <>) of D.Byte_Count;
   type Size_Cases is array (Positive range <>) of Size;
   type Status_Cases is array (Positive range <>) of CL.Int;

   procedure Require (Condition : Boolean; Message : String) is
   begin
      if not Condition then
         Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, "ASSERTION: " & Message);
         raise Program_Error with Message;
      end if;
   end Require;

   procedure Pass (Label : String) is
   begin
      Scenarios := Scenarios + 1;
      Ada.Text_IO.Put_Line ("  ok" & Scenarios'Image & ": " & Label);
   end Pass;

   procedure Check (Result : R.Outcome) is
   begin
      Require (Result.Kind = R.Success, "setup outcome " & Result.Kind'Image);
   end Check;

   procedure Trace (Expected : String; Label : String) is
      Text : String (1 .. 64);
   begin
      Native_End (Text'Address, Text'Length);
      declare
         Actual : constant String := Ada.Strings.Fixed.Trim (Text, Ada.Strings.Right);
      begin
         Require (Actual = Expected, Label & ": native call ledger " & Actual & " expected " & Expected);
      end;
   end Trace;

   procedure New_Context (Owner : in out C.Context) is
      Result : R.Outcome;
   begin
      C.Create (Owner, Selected, D.Devices.CPU, Result);
      Check (Result);
   end New_Context;

   procedure New_Queue (Queue : in out Q.Command_Queue; Parent : C.Context) is
      Result : R.Outcome;
   begin
      Q.Create (Queue, Parent, Device, (others => <>), Q.Legacy, Result);
      Check (Result);
   end New_Queue;

   procedure New_Image (Owner : in out I.Image; Parent : C.Context; Kind : I.Managed_Format; W, H : Size) is
      Result : R.Outcome;
   begin
      I.Create_2D (Owner, Parent, I.To_Format (Kind), W, H, I.Read_Write, Result);
      Check (Result);
   end New_Image;

   procedure New_Buffer (Owner : in out B.Buffer; Parent : C.Context; Bytes : Natural) is
      Result : R.Outcome;
   begin
      B.Create (Owner, Parent, D.Byte_Count (Bytes), B.Read_Write, Result);
      Check (Result);
   end New_Buffer;

   function Pattern (Length : Natural; Seed : Natural) return B.Byte_Array is
     ([for K in 1 .. Length => B.Byte'Mod ((K * 37 + Seed * 11) mod 251)]);

   procedure Load (Item : CL.Mem; Data : B.Byte_Array) is
   begin
      Native_Load (Item, Data (Data'First)'Address, Data'Length);
   end Load;

   procedure Contains (Item : CL.Mem; Expected : B.Byte_Array; Label : String) is
      Actual : aliased B.Byte_Array := [1 .. Expected'Length => 0];
   begin
      Native_Bytes (Item, Actual (1)'Address, Actual'Length);
      Require (Actual = Expected, Label & ": bytes");
   end Contains;

   --  Independent byte model: Rows runs of Row bytes between two strided views.
   --  Bases are zero-based byte offsets; the source is read before writing.
   procedure Blit (From : B.Byte_Array; From_Base, From_Stride : Natural; To : in out B.Byte_Array;
                   To_Base, To_Stride, Row, Rows : Natural) is
      Snapshot : constant B.Byte_Array := From;
   begin
      for Y in 0 .. Rows - 1 loop
         declare
            S : constant Integer := Snapshot'First + From_Base + Y * From_Stride;
            T : constant Integer := To'First + To_Base + Y * To_Stride;
         begin
            To (T .. T + Row - 1) := Snapshot (S .. S + Row - 1);
         end;
      end loop;
   end Blit;

   procedure Completed (T : O.Command_Result; Label : String) is
   begin
      Require (T.State = O.Completed and then T.Rejected_At = O.No_Rejection
               and then T.Validation.Kind = R.Success and then T.Enqueue_Status = (True, CL.Success)
               and then T.Finish_Status = (True, CL.Success),
               Label & ": " & T.State'Image & " at " & T.Rejected_At'Image);
   end Completed;

   procedure Rejected (T : O.Command_Result; Step : O.Command_Step; Label : String;
                       Kind : R.Outcome_Kind := R.Invalid_Argument) is
   begin
      Require (T.Rejected_At = Step, Label & ": rejected at " & Step'Image & ", got " & T.Rejected_At'Image);
      Require (T.State = O.Not_Enqueued and then T.Validation.Kind = Kind
               and then not T.Enqueue_Status.Present and then not T.Finish_Status.Present,
               Label & ": rejection shape " & T.State'Image & " " & T.Validation.Kind'Image);
   end Rejected;

   procedure Expect_Copy (Queue : Q.Command_Queue; Source, Destination : I.Image; SX, SY, DX, DY, W, H : Size;
                          Enqueue_Code, Finish_Code : CL.Int := CL.Success) is
   begin
      Native_Expect (Copy_Op, Q.Borrow (Queue), I.Borrow (Source), I.Borrow (Destination), SX, SY, DX, DY, W, H, 0,
                     System.Null_Address, Enqueue_Code, Finish_Code);
   end Expect_Copy;

   procedure Expect_To_Buffer (Queue : Q.Command_Queue; Source : I.Image; Destination : B.Buffer;
                               X, Y, W, H, Offset : Size; Enqueue_Code, Finish_Code : CL.Int := CL.Success) is
   begin
      Native_Expect (To_Buffer_Op, Q.Borrow (Queue), I.Borrow (Source), B.Borrow (Destination), X, Y, 0, 0, W, H,
                     Offset, System.Null_Address, Enqueue_Code, Finish_Code);
   end Expect_To_Buffer;

   procedure Expect_From_Buffer (Queue : Q.Command_Queue; Source : B.Buffer; Destination : I.Image;
                                 Offset, X, Y, W, H : Size; Enqueue_Code, Finish_Code : CL.Int := CL.Success) is
   begin
      Native_Expect (From_Buffer_Op, Q.Borrow (Queue), B.Borrow (Source), I.Borrow (Destination), 0, 0, X, Y, W, H,
                     Offset, System.Null_Address, Enqueue_Code, Finish_Code);
   end Expect_From_Buffer;

   procedure Expect_Fill (Queue : Q.Command_Queue; Destination : I.Image; Color : System.Address;
                          X, Y, W, H : Size; Enqueue_Code, Finish_Code : CL.Int := CL.Success) is
   begin
      Native_Expect (Fill_Op, Q.Borrow (Queue), CL.Null_Mem, I.Borrow (Destination), 0, 0, X, Y, W, H, 0,
                     Color, Enqueue_Code, Finish_Code);
   end Expect_Fill;

   --  Image to image: distinct dimensions, nonzero origins and whole images.
   procedure Copies is
      Parent : C.Context;
      Queue : Q.Command_Queue;
   begin
      New_Context (Parent);
      New_Queue (Queue, Parent);
      for Kind in I.Managed_Format loop
         declare
            E : constant Natural := Element (Kind);
            Source, Wide, Whole : I.Image;
            From : constant B.Byte_Array := Pattern (7 * 5 * E, 1);
            To : B.Byte_Array := Pattern (6 * 4 * E, 2);
            T : O.Command_Result;
         begin
            New_Image (Source, Parent, Kind, 7, 5);
            New_Image (Wide, Parent, Kind, 6, 4);
            New_Image (Whole, Parent, Kind, 7, 5);
            Load (I.Borrow (Source), From);
            Load (I.Borrow (Wide), To);
            Expect_Copy (Queue, Source, Wide, 2, 1, 3, 2, 3, 2);
            Native_Begin;
            O.Copy (Queue, Source, Wide, 2, 1, 3, 2, 3, 2, T);
            Trace (Copy_Trace, "partial copy");
            Completed (T, "partial copy");
            Blit (From, (1 * 7 + 2) * E, 7 * E, To, (2 * 6 + 3) * E, 6 * E, 3 * E, 2);
            Contains (I.Borrow (Wide), To, "partial copy destination");
            Contains (I.Borrow (Source), From, "partial copy source");
            Expect_Copy (Queue, Source, Whole, 0, 0, 0, 0, 7, 5);
            Native_Begin;
            O.Copy (Queue, Source, Whole, 0, 0, 0, 0, 7, 5, T);
            Trace (Copy_Trace, "whole copy");
            Completed (T, "whole copy");
            Contains (I.Borrow (Whole), From, "whole copy destination");
         end;
         Pass ("copy " & Kind'Image & ": partial between 7x5 and 6x4, and whole image");
      end loop;
   end Copies;

   procedure Same_Image is
      Parent : C.Context;
      Queue : Q.Command_Queue;
      Owner : I.Image;
      Pixels : B.Byte_Array := Pattern (8 * 6 * 4, 3);
      type Move is record
         SX, SY, DX, DY : Size;
      end record;
      type Moves is array (Positive range <>) of Move;
      T : O.Command_Result;
   begin
      New_Context (Parent);
      New_Queue (Queue, Parent);
      New_Image (Owner, Parent, I.RGBA_Unsigned_Int8, 8, 6);
      Load (I.Borrow (Owner), Pixels);
      --  3x2 rectangles: adjacent in each axis, in both directions, and
      --  sharing columns or rows without intersecting.
      for M of Moves'[(0, 0, 3, 0), (3, 0, 0, 0), (0, 0, 0, 2), (0, 2, 0, 0), (1, 0, 2, 2), (0, 1, 3, 2),
                (5, 4, 2, 2), (0, 0, 5, 4)]
      loop
         Expect_Copy (Queue, Owner, Owner, M.SX, M.SY, M.DX, M.DY, 3, 2);
         Native_Begin;
         O.Copy (Queue, Owner, Owner, M.SX, M.SY, M.DX, M.DY, 3, 2, T);
         Trace (Copy_Trace, "disjoint same-image copy");
         Completed (T, "disjoint same-image copy");
         declare
            Before : constant B.Byte_Array := Pixels;
         begin
            Blit (Before, Natural (M.SY * 8 + M.SX) * 4, 32, Pixels, Natural (M.DY * 8 + M.DX) * 4, 32, 12, 2);
         end;
         Contains (I.Borrow (Owner), Pixels, "disjoint same-image bytes");
      end loop;
      Pass ("same-image adjacent and disjoint rectangles are copied natively");
      --  Identical, one column, one row and one corner pixel, both directions.
      for M of Moves'[(1, 1, 1, 1), (0, 0, 2, 0), (2, 0, 0, 0), (0, 0, 0, 1), (0, 1, 0, 0), (0, 0, 2, 1),
                (2, 1, 0, 0), (0, 1, 2, 0), (2, 0, 0, 1)]
      loop
         Native_Begin;
         O.Copy (Queue, Owner, Owner, M.SX, M.SY, M.DX, M.DY, 3, 2, T);
         Rejected (T, O.Overlap, "overlap" & M.SX'Image & M.SY'Image & M.DX'Image & M.DY'Image);
         Trace ("FEFEWHWH", "overlap rejection");
      end loop;
      Contains (I.Borrow (Owner), Pixels, "overlap rejections leave bytes");
      Pass ("overlapping same-image rectangles are rejected locally in both axes");
   end Same_Image;

   --  Buffer and image transfers: partial and whole, arbitrary byte offsets.
   procedure Buffer_Transfers is
      Parent : C.Context;
      Queue : Q.Command_Queue;
   begin
      New_Context (Parent);
      New_Queue (Queue, Parent);
      for Kind in I.Managed_Format loop
         declare
            E : constant Natural := Element (Kind);
            Part : constant Natural := 3 * 2 * E;
            All_Bytes : constant Natural := 6 * 4 * E;
            Owner : I.Image;
            Store, Exact : B.Buffer;
            Pixels : B.Byte_Array := Pattern (All_Bytes, 4);
            Data : B.Byte_Array := Pattern (All_Bytes + 12, 5);
            Whole : constant B.Byte_Array := Pattern (All_Bytes, 6);
            T : O.Command_Result;
         begin
            New_Image (Owner, Parent, Kind, 6, 4);
            New_Buffer (Store, Parent, All_Bytes + 12);
            New_Buffer (Exact, Parent, All_Bytes);
            Load (I.Borrow (Owner), Pixels);
            Load (B.Borrow (Store), Data);
            Expect_To_Buffer (Queue, Owner, Store, 2, 1, 3, 2, 5);
            Native_Begin;
            O.Copy_To_Buffer (Queue, Owner, Store, 2, 1, 3, 2, 5, T);
            Trace (To_Buffer_Trace, "image to buffer");
            Completed (T, "image to buffer");
            Blit (Pixels, (1 * 6 + 2) * E, 6 * E, Data, 5, 3 * E, 3 * E, 2);
            Contains (B.Borrow (Store), Data, "image to buffer bytes and sentinels");
            Contains (I.Borrow (Owner), Pixels, "image to buffer source");

            --  The exact last fitting offset.
            Expect_From_Buffer (Queue, Store, Owner, Size (All_Bytes + 12 - Part), 3, 2, 3, 2);
            Native_Begin;
            O.Copy_From_Buffer (Queue, Store, Owner, D.Byte_Count (All_Bytes + 12 - Part), 3, 2, 3, 2, T);
            Trace (From_Buffer_Trace, "buffer to image");
            Completed (T, "buffer to image");
            Blit (Data, All_Bytes + 12 - Part, 3 * E, Pixels, (2 * 6 + 3) * E, 6 * E, 3 * E, 2);
            Contains (I.Borrow (Owner), Pixels, "buffer to image bytes and sentinels");
            Contains (B.Borrow (Store), Data, "buffer to image source");

            Load (B.Borrow (Exact), Whole);
            Expect_From_Buffer (Queue, Exact, Owner, 0, 0, 0, 6, 4);
            Native_Begin;
            O.Copy_From_Buffer (Queue, Exact, Owner, 0, 0, 0, 6, 4, T);
            Trace (From_Buffer_Trace, "whole buffer to image");
            Completed (T, "whole buffer to image");
            Contains (I.Borrow (Owner), Whole, "whole buffer to image");
            Load (I.Borrow (Owner), Pixels);
            Expect_To_Buffer (Queue, Owner, Exact, 0, 0, 6, 4, 0);
            Native_Begin;
            O.Copy_To_Buffer (Queue, Owner, Exact, 0, 0, 6, 4, 0, T);
            Trace (To_Buffer_Trace, "whole image to buffer");
            Completed (T, "whole image to buffer");
            Contains (B.Borrow (Exact), Pixels, "whole image to buffer");

            --  One byte too far, in each direction, and an undersized buffer.
            Native_Begin;
            O.Copy_To_Buffer (Queue, Owner, Store, 2, 1, 3, 2, D.Byte_Count (All_Bytes + 13 - Part), T);
            Rejected (T, O.Destination_Range, "destination offset past the end");
            Trace ("FEWHS", "destination range");
            Native_Begin;
            O.Copy_From_Buffer (Queue, Store, Owner, D.Byte_Count (All_Bytes + 13 - Part), 2, 1, 3, 2, T);
            Rejected (T, O.Source_Range, "source offset past the end");
            Trace ("FES", "source range");
            declare
               Short : B.Buffer;
            begin
               New_Buffer (Short, Parent, Part - 1);
               Native_Begin;
               O.Copy_To_Buffer (Queue, Owner, Short, 2, 1, 3, 2, 0, T);
               Rejected (T, O.Destination_Range, "undersized destination");
               Trace ("FEWHS", "undersized destination");
               Native_Begin;
               O.Copy_From_Buffer (Queue, Short, Owner, 0, 2, 1, 3, 2, T);
               Rejected (T, O.Source_Range, "undersized source");
               Trace ("FES", "undersized source");
            end;
            --  Offsets whose sum with the byte count would wrap.
            for Offset of Offset_Cases'[D.Byte_Count'Last, D.Byte_Count'Last - D.Byte_Count (Part) + 1,
                                        D.Byte_Count'Last - D.Byte_Count (Part) + 3]
            loop
               Native_Begin;
               O.Copy_To_Buffer (Queue, Owner, Store, 2, 1, 3, 2, Offset, T);
               Rejected (T, O.Destination_Range, "wrapping destination offset");
               Trace ("FEWHS", "wrapping destination offset");
               Native_Begin;
               O.Copy_From_Buffer (Queue, Store, Owner, Offset, 2, 1, 3, 2, T);
               Rejected (T, O.Source_Range, "wrapping source offset");
               Trace ("FES", "wrapping source offset");
            end loop;
         end;
         Pass ("buffer/image " & Kind'Image & ": both directions, offsets, sentinels and ranges");
      end loop;
   end Buffer_Transfers;

   procedure Fills is
      Parent : C.Context;
      Queue : Q.Command_Queue;
   begin
      New_Context (Parent);
      New_Queue (Queue, Parent);
      for Kind in I.Managed_Format loop
         declare
            E : constant Natural := Element (Kind);
            Owner : I.Image;
            Pixels : B.Byte_Array := Pattern (5 * 4 * E, 7);
            --  Asymmetric components, and the pixel each format must hold.
            Words : aliased constant Unsigneds :=
              (if Kind = I.R_Unsigned_Int8 then [200, 1, 2, 3] else [17, 34, 51, 68]);
            Reals : aliased constant Floats :=
              (if Kind = I.RGBA_Unorm_Int8 then [1.0, 0.0, 0.2, 0.6] else [0.5, -2.0, 1024.25, 3.0]);
            Stored : constant B.Byte_Array :=
              (case Kind is
                  when I.R_Unsigned_Int8 => [200],
                  when I.RGBA_Unsigned_Int8 => [17, 34, 51, 68],
                  when I.RGBA_Unorm_Int8 => [255, 0, 51, 153],
                  --  Little-endian binary32 of 0.5, -2.0, 1024.25 and 3.0.
                  when I.RGBA_Float32 => [16#00#, 16#00#, 16#00#, 16#3F#, 16#00#, 16#00#, 16#00#, 16#C0#,
                                          16#00#, 16#08#, 16#80#, 16#44#, 16#00#, 16#00#, 16#40#, 16#40#]);
            Unsigned : constant Boolean := Kind in I.R_Unsigned_Int8 | I.RGBA_Unsigned_Int8;
            T : O.Command_Result;

            procedure Paint (X, Y, W, H : Size; Label : String) is
            begin
               Expect_Fill (Queue, Owner, (if Unsigned then Words'Address else Reals'Address), X, Y, W, H);
               Native_Begin;
               if Unsigned then
                  O.Fill (Queue, Owner,
                          O.Unsigned_Color'(O.Red => Words (1), O.Green => Words (2),
                                            O.Blue => Words (3), O.Alpha => Words (4)),
                          X, Y, W, H, T);
               else
                  O.Fill (Queue, Owner,
                          O.Float_Color'(O.Red => Reals (1), O.Green => Reals (2),
                                         O.Blue => Reals (3), O.Alpha => Reals (4)),
                          X, Y, W, H, T);
               end if;
               Trace (Fill_Trace, Label);
               Completed (T, Label);
               for Row in Natural (Y) .. Natural (Y + H) - 1 loop
                  for Column in Natural (X) .. Natural (X + W) - 1 loop
                     declare
                        First : constant Positive := (Row * 5 + Column) * E + 1;
                     begin
                        Pixels (First .. First + E - 1) := Stored;
                     end;
                  end loop;
               end loop;
               Contains (I.Borrow (Owner), Pixels, Label);
            end Paint;
         begin
            New_Image (Owner, Parent, Kind, 5, 4);
            Load (I.Borrow (Owner), Pixels);
            Paint (1, 2, 3, 2, "partial fill");
            Paint (0, 0, 5, 4, "whole fill");
            Native_Begin;
            if Unsigned then
               O.Fill (Queue, Owner, O.Float_Color'[others => 0.0], 0, 0, 1, 1, T);
            else
               O.Fill (Queue, Owner, O.Unsigned_Color'[others => 0], 0, 0, 1, 1, T);
            end if;
            Rejected (T, O.Color_Mismatch, "color representation");
            Trace ("FE", "color representation");
         end;
         Pass ("fill " & Kind'Image & ": exact native color, partial and whole, wrong color type rejected");
      end loop;
   end Fills;

   --  Every command family, so each rejection is shown for all of them.
   type Family is (Copying, Filling, Saving, Loading);

   procedure Invoke (Which : Family; Queue : Q.Command_Queue; Source, Destination : I.Image;
                     Buffer : B.Buffer; X, Y, W, H : Size; T : out O.Command_Result;
                     Maximum : Size := I.Default_Max_Transfer_Bytes) is
   begin
      Native_Begin;
      case Which is
         when Copying => O.Copy (Queue, Source, Destination, X, Y, 0, 0, W, H, T, Maximum);
         when Filling => O.Fill (Queue, Destination, O.Unsigned_Color'[1, 2, 3, 4], X, Y, W, H, T, Maximum);
         when Saving => O.Copy_To_Buffer (Queue, Source, Buffer, X, Y, W, H, 0, T, Maximum);
         when Loading => O.Copy_From_Buffer (Queue, Buffer, Destination, 0, X, Y, W, H, T, Maximum);
      end case;
   end Invoke;

   procedure Rejections is
      Parent : C.Context;
      Queue, Closed_Queue : Q.Command_Queue;
      Source, Destination, Closed_Image : I.Image;
      Store, Closed_Buffer : B.Buffer;
      Huge : constant Size := Size'Last;
      Half : constant Size := Size'Last / 2 + 1;
      T : O.Command_Result;

      --  The footprint check stops the source-side ledger of each family here.
      function Examined (Which : Family) return String is (if Which = Copying then "FEFE" else "FE");
      function Target (Which : Family) return O.Command_Step is
        (if Which in Copying | Saving then O.Source_Range else O.Destination_Range);
   begin
      New_Context (Parent);
      New_Queue (Queue, Parent);
      New_Image (Source, Parent, I.RGBA_Unsigned_Int8, 5, 4);
      New_Image (Destination, Parent, I.RGBA_Unsigned_Int8, 5, 4);
      New_Buffer (Store, Parent, 80);

      for Which in Family loop
         Invoke (Which, Closed_Queue, Source, Destination, Store, 0, 0, 1, 1, T);
         Rejected (T, O.Owners, "closed queue");
         Trace ("", "closed queue");
         if Which in Copying | Saving then
            Invoke (Which, Queue, Closed_Image, Destination, Store, 0, 0, 1, 1, T);
            Rejected (T, O.Owners, "closed source image");
            Trace ("", "closed source image");
         end if;
         if Which /= Saving then
            Invoke (Which, Queue, Source, Closed_Image, Store, 0, 0, 1, 1, T);
            Rejected (T, O.Owners, "closed destination image");
            Trace ("", "closed destination image");
         end if;
         if Which in Saving | Loading then
            Invoke (Which, Queue, Source, Destination, Closed_Buffer, 0, 0, 1, 1, T);
            Rejected (T, O.Owners, "closed buffer");
            Trace ("", "closed buffer");
         end if;
      end loop;
      Pass ("closed queue, source, destination and buffer owners for all four operations");

      for Which in Family loop
         for Empty of Extent_Cases'[(0, 1), (1, 0), (0, 0)] loop
            Invoke (Which, Queue, Source, Destination, Store, 0, 0, Empty.Width, Empty.Height, T);
            Rejected (T, O.Empty_Region, "empty region");
            Trace ("", "empty region");
         end loop;
      end loop;
      Pass ("zero width or height is rejected before any native call");

      for Which in Family loop
         declare
            Ledger : constant String :=
              (case Which is when Copying => "FEFEWH", when Filling | Saving => "FEWH", when Loading => "FESWH");
         begin
            --  Origin past the image, extent past the edge, and sums that wrap.
            for P of Extent_Cases'[(6, 0), (0, 5), (5, 0), (0, 4), (3, 0), (0, 3), (Huge, 0), (0, Huge),
                      (Huge - 1, 0), (0, Huge - 1)]
            loop
               Invoke (Which, Queue, Source, Destination, Store, P.Width, P.Height, 3, 2, T);
               Rejected (T, (if Which = Loading then O.Destination_Range else Target (Which)),
                         "out of bounds" & P.Width'Image & P.Height'Image);
               Trace (Ledger, "out of bounds");
            end loop;
         end;
      end loop;
      --  A copy whose destination rectangle alone leaves the image.
      for P of Extent_Cases'[(3, 0), (0, 3), (Huge - 1, 0), (0, Huge - 1)] loop
         Native_Begin;
         O.Copy (Queue, Source, Destination, 0, 0, P.Width, P.Height, 3, 2, T);
         Rejected (T, O.Destination_Range, "copy destination bounds");
         Trace ("FEFEWHWH", "copy destination bounds");
      end loop;
      Pass ("out-of-bounds and wrapping origins and extents, both ends of a copy");

      for Which in Family loop
         for P of Extent_Cases'[(Huge, 1), (Huge / 4 + 1, 1), (Half, 2), (2, Half), (Huge / 4, 2)] loop
            Invoke (Which, Queue, Source, Destination, Store, 0, 0, P.Width, P.Height, T, Maximum => Huge);
            Rejected (T, O.Byte_Count, "byte count overflow", R.Resource_Limit);
            Trace (Examined (Which), "byte count overflow");
         end loop;
         --  Representable but far beyond the default cap.
         Invoke (Which, Queue, Source, Destination, Store, 0, 0, Huge / 4, 1, T);
         Rejected (T, O.Transfer_Limit, "large representable footprint", R.Resource_Limit);
         Trace (Examined (Which), "large representable footprint");
         for Maximum of Size_Cases'[0, 23] loop
            Invoke (Which, Queue, Source, Destination, Store, 0, 0, 3, 2, T, Maximum);
            Rejected (T, O.Transfer_Limit, "budget below 24 bytes", R.Resource_Limit);
            Trace (Examined (Which), "budget");
         end loop;
      end loop;
      --  Exactly the budget is accepted by every family.
      Expect_Copy (Queue, Source, Destination, 0, 0, 0, 0, 3, 2);
      Invoke (Copying, Queue, Source, Destination, Store, 0, 0, 3, 2, T, 24);
      Completed (T, "exact budget copy");
      Trace (Copy_Trace, "exact budget copy");
      declare
         Words : aliased constant Unsigneds := [1, 2, 3, 4];
      begin
         Expect_Fill (Queue, Destination, Words'Address, 0, 0, 3, 2);
         Invoke (Filling, Queue, Source, Destination, Store, 0, 0, 3, 2, T, 24);
         Completed (T, "exact budget fill");
         Trace (Fill_Trace, "exact budget fill");
      end;
      Expect_To_Buffer (Queue, Source, Store, 0, 0, 3, 2, 0);
      Invoke (Saving, Queue, Source, Destination, Store, 0, 0, 3, 2, T, 24);
      Completed (T, "exact budget save");
      Trace (To_Buffer_Trace, "exact budget save");
      Expect_From_Buffer (Queue, Store, Destination, 0, 0, 0, 3, 2);
      Invoke (Loading, Queue, Source, Destination, Store, 0, 0, 3, 2, T, 24);
      Completed (T, "exact budget load");
      Trace (From_Buffer_Trace, "exact budget load");
      Pass ("checked byte-count overflow and exact transfer-budget boundaries");
   end Rejections;

   procedure Formats_And_Queries is
      Parent : C.Context;
      Queue : Q.Command_Queue;
      Source, Destination, Normalized, Single, BGRA : I.Image;
      Store : B.Buffer;
      T : O.Command_Result;
      Result : R.Outcome;
      Code : constant CL.Int := CL.Out_Of_Resources;

      procedure Failed_Query (Which : Family; Step : O.Command_Step; Ledger : String) is
      begin
         Invoke (Which, Queue, Source, Destination, Store, 0, 0, 2, 2, T);
         Rejected (T, Step, "query failure " & Which'Image, R.Runtime_Failure);
         Require (T.Validation.Status = (True, Code), "query failure keeps the exact status");
         Trace (Ledger, "query failure");
      end Failed_Query;

      function Id (Selector : CL.Image_Info) return CL.UInt is (CL.UInt (Selector));
   begin
      New_Context (Parent);
      New_Queue (Queue, Parent);
      New_Image (Source, Parent, I.RGBA_Unsigned_Int8, 5, 4);
      New_Image (Destination, Parent, I.RGBA_Unsigned_Int8, 5, 4);
      New_Image (Normalized, Parent, I.RGBA_Unorm_Int8, 5, 4);
      New_Image (Single, Parent, I.R_Unsigned_Int8, 5, 4);
      New_Buffer (Store, Parent, 80);
      I.Create_2D (BGRA, Parent, (CL.Order_BGRA, CL.Unorm_Int8), 5, 4, I.Read_Write, Result);
      Check (Result);

      for Which in Family loop
         Invoke (Which, Queue, BGRA, BGRA, Store, 0, 0, 2, 2, T);
         Rejected (T, O.Unsupported_Format, "unsupported format");
         Trace ("F", "unsupported format");
      end loop;
      Invoke (Copying, Queue, Source, BGRA, Store, 0, 0, 2, 2, T);
      Rejected (T, O.Unsupported_Format, "unsupported destination format");
      Trace ("FEF", "unsupported destination format");
      for Data of I.Format_List'[(CL.Order_RGBA, CL.Half_Float), (CL.Order_RGBx, CL.Unorm_Int_101010),
                   (16#9999#, CL.Unsigned_Int8)]
      loop
         Override_Format (I.Borrow (Source), Data.Order, Data.Data_Type);
         Invoke (Saving, Queue, Source, Destination, Store, 0, 0, 2, 2, T);
         Rejected (T, O.Unsupported_Format, "unsupported native format");
         Trace ("F", "unsupported native format");
      end loop;
      Pass ("unmanaged, packed and unknown native formats are unsupported");

      for Pair in 1 .. 3 loop
         Native_Begin;
         case Pair is
            --  Same element size, different data type.
            when 1 => O.Copy (Queue, Source, Normalized, 0, 0, 0, 0, 2, 2, T);
            when 2 => O.Copy (Queue, Normalized, Source, 0, 0, 0, 0, 2, 2, T);
            when others => O.Copy (Queue, Source, Single, 0, 0, 0, 0, 2, 2, T);
         end case;
         Rejected (T, O.Format_Mismatch, "format mismatch");
         Trace ("FEFE", "format mismatch");
      end loop;
      Pass ("image copies require the exact same native format");

      for Which in Family loop
         declare
            Item : constant CL.Mem := I.Borrow (if Which in Copying | Saving then Source else Destination);
            Step : constant O.Command_Step :=
              (if Which in Copying | Saving then O.Source_Element_Size else O.Destination_Element_Size);
         begin
            for Element_Size of Size_Cases'[1, 8, 16] loop
               Override_Element (Item, Element_Size);
               Invoke (Which, Queue, Source, Destination, Store, 0, 0, 2, 2, T);
               Rejected (T, Step, "element size mismatch", R.Inconsistent_Response);
               Trace ("FE", "element size mismatch");
            end loop;
         end;
      end loop;
      Override_Element (I.Borrow (Destination), 8);
      Invoke (Copying, Queue, Source, Destination, Store, 0, 0, 2, 2, T);
      Rejected (T, O.Destination_Element_Size, "destination element mismatch", R.Inconsistent_Response);
      Trace ("FEFE", "destination element mismatch");
      Pass ("a native element size other than the reviewed one is rejected");

      declare
         Src : constant CL.Mem := I.Borrow (Source);
         Dst : constant CL.Mem := I.Borrow (Destination);
         Buf : constant CL.Mem := B.Borrow (Store);
         QID : constant CL.Command_Queue := Q.Borrow (Queue);
         Where : constant CL.UInt := CL.UInt (CL.Queue_Context);
         Parent_Of : constant CL.UInt := CL.UInt (CL.Mem_Context);
      begin
         Fail_Info (Src, Id (CL.Image_Format_Info), Code);   Failed_Query (Copying, O.Source_Format, "F");
         Fail_Info (Src, Id (CL.Image_Element_Size), Code);  Failed_Query (Copying, O.Source_Element_Size, "FE");
         Fail_Info (Dst, Id (CL.Image_Format_Info), Code);   Failed_Query (Copying, O.Destination_Format, "FEF");
         Fail_Info (Dst, Id (CL.Image_Element_Size), Code);  Failed_Query (Copying, O.Destination_Element_Size, "FEFE");
         Fail_Info (Src, Id (CL.Image_Width), Code);         Failed_Query (Copying, O.Source_Range, "FEFEW");
         Fail_Info (Src, Id (CL.Image_Height), Code);        Failed_Query (Copying, O.Source_Range, "FEFEWH");
         Fail_Info (Dst, Id (CL.Image_Width), Code);         Failed_Query (Copying, O.Destination_Range, "FEFEWHW");
         Fail_Info (Dst, Id (CL.Image_Height), Code);        Failed_Query (Copying, O.Destination_Range, "FEFEWHWH");
         Fail_Queue_Info (QID, Where, Code);                 Failed_Query (Copying, O.Queue_Context, "FEFEWHWHQ");
         Fail_Info (Src, Parent_Of, Code);                   Failed_Query (Copying, O.Source_Context, "FEFEWHWHQI");
         Fail_Info (Dst, Parent_Of, Code);                   Failed_Query (Copying, O.Destination_Context, "FEFEWHWHQII");

         Fail_Info (Dst, Id (CL.Image_Format_Info), Code);   Failed_Query (Filling, O.Destination_Format, "F");
         Fail_Info (Dst, Id (CL.Image_Element_Size), Code);  Failed_Query (Filling, O.Destination_Element_Size, "FE");
         Fail_Info (Dst, Id (CL.Image_Width), Code);         Failed_Query (Filling, O.Destination_Range, "FEW");
         Fail_Info (Dst, Id (CL.Image_Height), Code);        Failed_Query (Filling, O.Destination_Range, "FEWH");
         Fail_Queue_Info (QID, Where, Code);                 Failed_Query (Filling, O.Queue_Context, "FEWHQ");
         Fail_Info (Dst, Parent_Of, Code);                   Failed_Query (Filling, O.Destination_Context, "FEWHQI");

         Fail_Info (Src, Id (CL.Image_Format_Info), Code);   Failed_Query (Saving, O.Source_Format, "F");
         Fail_Info (Src, Id (CL.Image_Element_Size), Code);  Failed_Query (Saving, O.Source_Element_Size, "FE");
         Fail_Info (Src, Id (CL.Image_Width), Code);         Failed_Query (Saving, O.Source_Range, "FEW");
         Fail_Info (Src, Id (CL.Image_Height), Code);        Failed_Query (Saving, O.Source_Range, "FEWH");
         Fail_Info (Buf, CL.UInt (CL.Mem_Size), Code);       Failed_Query (Saving, O.Destination_Range, "FEWHS");
         Fail_Queue_Info (QID, Where, Code);                 Failed_Query (Saving, O.Queue_Context, "FEWHSQ");
         Fail_Info (Src, Parent_Of, Code);                   Failed_Query (Saving, O.Source_Context, "FEWHSQI");
         Fail_Info (Buf, Parent_Of, Code);                   Failed_Query (Saving, O.Destination_Context, "FEWHSQIB");

         Fail_Info (Dst, Id (CL.Image_Format_Info), Code);   Failed_Query (Loading, O.Destination_Format, "F");
         Fail_Info (Dst, Id (CL.Image_Element_Size), Code);  Failed_Query (Loading, O.Destination_Element_Size, "FE");
         Fail_Info (Buf, CL.UInt (CL.Mem_Size), Code);       Failed_Query (Loading, O.Source_Range, "FES");
         Fail_Info (Dst, Id (CL.Image_Width), Code);         Failed_Query (Loading, O.Destination_Range, "FESW");
         Fail_Info (Dst, Id (CL.Image_Height), Code);        Failed_Query (Loading, O.Destination_Range, "FESWH");
         Fail_Queue_Info (QID, Where, Code);                 Failed_Query (Loading, O.Queue_Context, "FESWHQ");
         Fail_Info (Buf, Parent_Of, Code);                   Failed_Query (Loading, O.Source_Context, "FESWHQB");
         Fail_Info (Dst, Parent_Of, Code);                   Failed_Query (Loading, O.Destination_Context, "FESWHQBI");
      end;
      Pass ("every native information query failure keeps its step, status and no enqueue");
   end Formats_And_Queries;

   procedure Context_Mismatch is
      Parent, Other : C.Context;
      Queue : Q.Command_Queue;
      Source, Destination, Foreign : I.Image;
      Store, Foreign_Store : B.Buffer;
      T : O.Command_Result;

      procedure Refused (Which : Family; From, To : I.Image; Buffer : B.Buffer; Step : O.Command_Step;
                         Ledger : String) is
      begin
         Invoke (Which, Queue, From, To, Buffer, 0, 0, 2, 2, T);
         Rejected (T, Step, "context mismatch " & Which'Image);
         Require (not T.Validation.Status.Present, "context mismatch has no native status");
         Trace (Ledger, "context mismatch");
      end Refused;
   begin
      New_Context (Parent);
      New_Context (Other);
      New_Queue (Queue, Parent);
      New_Image (Source, Parent, I.RGBA_Unsigned_Int8, 5, 4);
      New_Image (Destination, Parent, I.RGBA_Unsigned_Int8, 5, 4);
      New_Image (Foreign, Other, I.RGBA_Unsigned_Int8, 5, 4);
      New_Buffer (Store, Parent, 80);
      New_Buffer (Foreign_Store, Other, 80);
      Refused (Copying, Foreign, Destination, Store, O.Source_Context, "FEFEWHWHQI");
      Refused (Copying, Source, Foreign, Store, O.Destination_Context, "FEFEWHWHQII");
      Refused (Filling, Source, Foreign, Store, O.Destination_Context, "FEWHQI");
      Refused (Saving, Foreign, Destination, Store, O.Source_Context, "FEWHSQI");
      Refused (Saving, Source, Destination, Foreign_Store, O.Destination_Context, "FEWHSQIB");
      Refused (Loading, Source, Destination, Foreign_Store, O.Source_Context, "FESWHQB");
      Refused (Loading, Source, Foreign, Store, O.Destination_Context, "FESWHQBI");
      Pass ("source and destination must share the queue's native context");
   end Context_Mismatch;

   procedure Native_Failures is
      Parent : C.Context;
      Queue : Q.Command_Queue;
      Source, Destination : I.Image;
      Store : B.Buffer;
      Pixels : constant B.Byte_Array := Pattern (80, 8);
      Old : constant B.Byte_Array := Pattern (80, 9);
      Words : aliased constant Unsigneds := [9, 8, 7, 6];
      T : O.Command_Result;

      procedure Run (Which : Family; Enqueue_Code, Finish_Code : CL.Int) is
      begin
         case Which is
            when Copying => Expect_Copy (Queue, Source, Destination, 0, 0, 0, 0, 5, 4, Enqueue_Code, Finish_Code);
            when Filling =>
               Expect_Fill (Queue, Destination, Words'Address, 0, 0, 5, 4, Enqueue_Code, Finish_Code);
            when Saving => Expect_To_Buffer (Queue, Source, Store, 0, 0, 5, 4, 0, Enqueue_Code, Finish_Code);
            when Loading =>
               Expect_From_Buffer (Queue, Store, Destination, 0, 0, 0, 5, 4, Enqueue_Code, Finish_Code);
         end case;
         Native_Begin;
         case Which is
            when Copying => O.Copy (Queue, Source, Destination, 0, 0, 0, 0, 5, 4, T);
            when Filling => O.Fill (Queue, Destination, O.Unsigned_Color'[9, 8, 7, 6], 0, 0, 5, 4, T);
            when Saving => O.Copy_To_Buffer (Queue, Source, Store, 0, 0, 5, 4, 0, T);
            when Loading => O.Copy_From_Buffer (Queue, Store, Destination, 0, 0, 0, 5, 4, T);
         end case;
      end Run;

      function Accepted (Which : Family) return String is
        (case Which is when Copying => Copy_Trace, when Filling => Fill_Trace, when Saving => To_Buffer_Trace,
                       when Loading => From_Buffer_Trace);
      --  A rejected enqueue has the same ledger without the final clFinish.
      function Refused (Which : Family) return String is
        (Accepted (Which) (Accepted (Which)'First .. Accepted (Which)'Last - 1));

      procedure Reset is
      begin
         Load (I.Borrow (Source), Pixels);
         Load (I.Borrow (Destination), Old);
         Load (B.Borrow (Store), Old);
      end Reset;

      procedure Unchanged is
      begin
         Contains (I.Borrow (Destination), Old, "destination image unchanged");
         Contains (B.Borrow (Store), Old, "destination buffer unchanged");
      end Unchanged;
   begin
      New_Context (Parent);
      New_Queue (Queue, Parent);
      New_Image (Source, Parent, I.RGBA_Unsigned_Int8, 5, 4);
      New_Image (Destination, Parent, I.RGBA_Unsigned_Int8, 5, 4);
      New_Buffer (Store, Parent, 80);

      for Which in Family loop
         for Code of Status_Cases'[CL.Mem_Copy_Overlap, CL.Image_Format_Mismatch, CL.Misaligned_Sub_Buffer_Offset,
                      CL.Image_Format_Not_Supported, CL.Invalid_Operation, CL.Mem_Object_Allocation_Failure]
         loop
            Reset;
            Run (Which, Code, CL.Success);
            Trace (Refused (Which), "failed enqueue " & Which'Image);
            Require (T.State = O.Enqueue_Failed and then T.Enqueue_Status = (True, Code)
                     and then not T.Finish_Status.Present and then T.Validation.Kind = R.Success,
                     "failed enqueue keeps the exact status " & Which'Image);
            Unchanged;
         end loop;
      end loop;
      Pass ("failed enqueue keeps the exact status and makes no Finish call");

      for Which in Family loop
         Reset;
         Run (Which, CL.Success, CL.Out_Of_Host_Memory);
         Trace (Accepted (Which), "failed finish " & Which'Image);
         Require (T.State = O.Completion_Unknown and then T.Enqueue_Status = (True, CL.Success)
                  and then T.Finish_Status = (True, CL.Out_Of_Host_Memory),
                  "failed finish is completion unknown " & Which'Image);
         Require (Pending = 1, "the command was not resubmitted or completed");
         Unchanged;
         declare
            Result : R.Outcome;
            Before : constant U := Commands;
         begin
            --  Explicit caller synchronization recovers the queue.
            Q.Finish (Queue, Result);
            Check (Result);
            Require (Pending = 0 and then Commands = Before, "recovery without resubmission");
         end;
         Run (Which, CL.Success, CL.Success);
         Trace (Accepted (Which), "after recovery " & Which'Image);
         Completed (T, "after recovery");
      end loop;
      Pass ("failed Finish reports Completion_Unknown; explicit synchronization recovers");
   end Native_Failures;

   procedure Concurrent is
      protected Meeting is
         procedure Arrive;
         entry Both_Ready;
         procedure Passed;
         function Successes return Natural;
      private
         Ready, Good : Natural := 0;
      end Meeting;
      protected body Meeting is
         procedure Arrive is begin Ready := Ready + 1; end Arrive;
         entry Both_Ready when Ready = 2 is begin null; end Both_Ready;
         procedure Passed is begin Good := Good + 1; end Passed;
         function Successes return Natural is (Good);
      end Meeting;

      --  Distinct geometry and fill colors per task. The ledger and allocation
      --  checks are per thread, so each caller arms and compares its own.
      task type Worker (Seed : Natural);
      task body Worker is
         procedure Exercise is
            Parent : C.Context;
            Queue : Q.Command_Queue;
            First, Second : I.Image;
            W : constant Size := Size (4 + Seed);
            H : constant Size := Size (3 + Seed);
            Total : constant Natural := Natural (W * H * 4);
            Words : aliased constant Unsigneds :=
              [CL.UInt (10 * Seed), CL.UInt (10 * Seed + 1), CL.UInt (10 * Seed + 2), CL.UInt (10 * Seed + 3)];
            Expected : B.Byte_Array := Pattern (Total, Seed);
            T : O.Command_Result;
            Result : R.Outcome;
         begin
            New_Context (Parent);
            New_Queue (Queue, Parent);
            New_Image (First, Parent, I.RGBA_Unsigned_Int8, W, H);
            New_Image (Second, Parent, I.RGBA_Unsigned_Int8, W, H);
            Load (I.Borrow (First), Expected);
            Meeting.Arrive;
            Meeting.Both_Ready;
            Rendezvous;
            Expect_Fill (Queue, First, Words'Address, Size (Seed), 1, 2, 2);
            Native_Begin;
            O.Fill (Queue, First,
                    O.Unsigned_Color'[Words (1), Words (2), Words (3), Words (4)], Size (Seed), 1, 2, 2, T);
            Trace (Fill_Trace, "concurrent fill");
            Completed (T, "concurrent fill");
            for Row in 1 .. 2 loop
               for Column in Seed .. Seed + 1 loop
                  for Channel in 0 .. 3 loop
                     Expected (Expected'First + (Row * Natural (W) + Column) * 4 + Channel) :=
                       B.Byte (10 * Seed + Channel);
                  end loop;
               end loop;
            end loop;
            Contains (I.Borrow (First), Expected, "concurrent fill bytes");
            Rendezvous;
            Expect_Copy (Queue, First, Second, 0, 0, 0, 0, W, H);
            Native_Begin;
            O.Copy (Queue, First, Second, 0, 0, 0, 0, W, H, T);
            Trace (Copy_Trace, "concurrent copy");
            Completed (T, "concurrent copy");
            Contains (I.Borrow (Second), Expected, "independent concurrent bytes");
            Contains (I.Borrow (First), Expected, "concurrent copy source");
            I.Close (First, Result);
            Check (Result);
            I.Close (Second, Result);
            Check (Result);
            Q.Close (Queue, Result);
            Check (Result);
            C.Close (Parent, Result);
            Check (Result);
         end Exercise;
      begin
         Exercise;
         Done;
         Meeting.Passed;
      exception
         when others =>
            Abandon;
      end Worker;
   begin
      declare
         Worker_A : Worker (1);
         Worker_B : Worker (2);
      begin
         null;
      end;
      Require (Meeting.Successes = 2, "concurrent workers did not pass");
      Require (Disjoint_Meetings = 2, "argument storage was not compared for both the fill and the copy");
      Pass ("two tasks hold disjoint argument storage inside fills and copies, with exact ledgers and bytes");
   end Concurrent;
begin
   --  Done checks that every expectation was consumed, no accepted command was
   --  left unfinished and no context, queue or memory reference leaked.
   Copies; Done;
   Same_Image; Done;
   Buffer_Transfers; Done;
   Fills; Done;
   Rejections; Done;
   Formats_And_Queries; Done;
   Context_Mismatch; Done;
   Native_Failures; Done;
   Concurrent;
   Ada.Text_IO.Put_Line ("PASS:" & Scenarios'Image & " deterministic image operation scenarios");
end Image_Ops_Mock;
