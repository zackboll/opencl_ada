--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with Interfaces.C;
with OpenCL.Buffers;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Borrowing;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Images;
with OpenCL.Raw;
with OpenCL.Results;
with System;

procedure Image_Mock is
   package I renames OpenCL.Images;
   package Q renames OpenCL.Command_Queues;
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package CL renames OpenCL.Raw;
   package R renames OpenCL.Results;
   subtype U is Interfaces.C.unsigned;
   subtype Size is D.Native_Size;
   use type I.Byte_Array, I.Extent_2D, I.Image_Format, I.Transfer_State, I.Transfer_Step, R.Runtime_Status, CL.Context, CL.Int, CL.Mem,
            CL.Size_T, D.Count, R.Outcome_Kind, U;

   type Native_Formats is array (Positive range <>) of aliased CL.Image_Format with Convention => C;

   procedure Device_State (Support : CL.Bool; Code : CL.Int; Width, Height : CL.Size_T)
     with Import, Convention => C, External_Name => "fixture_device";
   procedure Expect_Create (Parent : CL.Context; Flags : CL.Mem_Flags; Order : CL.Channel_Order;
                            Kind : CL.Channel_Type; Width, Height, Element : CL.Size_T; Mode : U; Code : CL.Int)
     with Import, Convention => C, External_Name => "fixture_create";
   procedure Formats (Flags : CL.Mem_Flags; Kind : CL.Mem_Object_Type; List : access constant CL.Image_Format;
                      N : U)
     with Import, Convention => C, External_Name => "fixture_formats";
   procedure Reply (Mode : U; Count : CL.UInt; Code : CL.Int)
     with Import, Convention => C, External_Name => "fixture_reply";
   procedure Release_Failure (Code : CL.Int) with Import, Convention => C, External_Name => "fixture_release_failure";
   procedure Fail_Info (Item : CL.Mem; Selector : CL.UInt; Code : CL.Int)
     with Import, Convention => C, External_Name => "fixture_info";
   procedure Fail_Queue_Info (Item : CL.Command_Queue; Selector : CL.UInt; Code : CL.Int)
     with Import, Convention => C, External_Name => "fixture_info";
   procedure Element_Override (Element : CL.Size_T)
     with Import, Convention => C, External_Name => "fixture_element_override";
   procedure Format_Override (Order : CL.Channel_Order; Kind : CL.Channel_Type)
     with Import, Convention => C, External_Name => "fixture_format_override";
   procedure Expect_Transfer (Queue : CL.Command_Queue; Item : CL.Mem; X, Y, W, H, Row : CL.Size_T;
                              Host : System.Address; Length : CL.Size_T; Direction : U; Code : CL.Int)
     with Import, Convention => C, External_Name => "fixture_transfer";
   procedure Rendezvous with Import, Convention => C, External_Name => "fixture_rendezvous";
   function Image_Refs (Item : CL.Mem) return U with Import, Convention => C, External_Name => "fixture_image_refs";
   function Context_Refs (Item : CL.Context) return U
     with Import, Convention => C, External_Name => "fixture_context_refs";
   function Context_Images (Item : CL.Context) return U
     with Import, Convention => C, External_Name => "fixture_context_images";
   function Transfers return U with Import, Convention => C, External_Name => "fixture_transfers";
   procedure Image_Bytes (Item : CL.Mem; Into : System.Address; N : CL.Size_T)
     with Import, Convention => C, External_Name => "fixture_image_bytes";
   procedure Done with Import, Convention => C, External_Name => "fixture_done";
   procedure Policy (Kind : U; Order : CL.Channel_Order; Data : CL.Channel_Type; Element : CL.Size_T)
     with Import, Convention => C, External_Name => "fixture_policy";

   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
   Selected : constant D.Platform := Platforms.Value (1);
   Devices : constant D.Devices.Lists.Result := D.Devices.Enumerate (Selected, D.Devices.CPU);
   Device : constant D.Device := Devices.Value (1);
   Scenarios : Natural := 0;
   RGBA8 : constant I.Image_Format := I.To_Format (I.RGBA_Unsigned_Int8);

   procedure Require (Condition : Boolean; Message : String) is
   begin
      if not Condition then
         Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, "ASSERTION: " & Message);
         raise Program_Error with Message;
      end if;
   end Require;

   procedure Check (Result : R.Outcome; Kind : R.Outcome_Kind := R.Success;
                    Status : R.Runtime_Status := (Present => False); Message : String := "outcome") is
   begin
      Require (Result.Kind = Kind, Message & ": " & Result.Kind'Image & " expected " & Kind'Image);
      Require (Result.Status.Present = Status.Present and then
                 (not Status.Present or else Result.Status.Code = Status.Code), Message & ": native status");
   end Check;

   procedure Pass (Label : String) is
   begin
      Scenarios := Scenarios + 1;
      Ada.Text_IO.Put_Line ("  ok" & Scenarios'Image & ": " & Label);
   end Pass;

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

   function Mask (Mode : I.Kernel_Access) return CL.Mem_Flags is
     (case Mode is when I.Read_Write => CL.Mem_Read_Write, when I.Read_Only => CL.Mem_Read_Only,
                   when I.Write_Only => CL.Mem_Write_Only);

   procedure New_Image (Owner : in out I.Image; Parent : C.Context; W, H : Size;
                        Format : I.Image_Format := RGBA8; Element : Size := 4;
                        Mode : I.Kernel_Access := I.Read_Write) is
      Result : R.Outcome;
   begin
      Expect_Create (C.Borrow (Parent), Mask (Mode), Format.Order, Format.Data_Type, W, H, Element, 0, 0);
      I.Create_2D (Owner, Parent, Format, W, H, Mode, Result);
      Check (Result, Message => "create");
      Require (I.Is_Open (Owner) and then I.Borrow (Owner) /= CL.Null_Mem, "owner published");
      Require (Image_Refs (I.Borrow (Owner)) = 1, "exactly one adopted reference");
   end New_Image;

   procedure Release (Owner : in out I.Image) is
      Result : R.Outcome;
   begin
      I.Close (Owner, Result);
      Check (Result, Message => "close");
      Require (not I.Is_Open (Owner) and then I.Borrow (Owner) = CL.Null_Mem, "owner cleared");
   end Release;

   function Pattern (Length : Natural; Seed : Natural) return I.Byte_Array is
     ([for K in 1 .. Length => OpenCL.Buffers.Byte'Mod ((K * 37 + Seed * 11) mod 251)]);

   --  Capability and format discovery ----------------------------------------

   procedure Capability is
   begin
      Device_State (CL.True_Value, 0, 16384, 8192);
      declare
         Support : constant I.Flags.Result := I.Supports_Images (Device);
         Extent : constant I.Extents.Result := I.Max_2D_Size (Device);
      begin
         Require (Support.Kind = R.Success and then Support.Value, "image support TRUE");
         Require (Extent.Kind = R.Success and then Extent.Value = (16384, 8192), "max 2D width/height order");
      end;
      Pass ("capability supported; 2D maxima returned as width then height");
      Device_State (CL.False_Value, 0, 0, 0);
      Require (not I.Supports_Images (Device).Value, "image support FALSE");
      Pass ("capability absent is reported, not inferred from version");
      Device_State (7, 0, 0, 0);
      Require (I.Supports_Images (Device).Kind = R.Inconsistent_Response, "malformed cl_bool rejected");
      Device_State (0, CL.Invalid_Device, 0, 0);
      declare
         Failed : constant I.Flags.Result := I.Supports_Images (Device);
      begin
         Require (Failed.Kind = R.Runtime_Failure and then Failed.Status.Code = CL.Invalid_Device, "query failure");
      end;
      Require (I.Supports_Images (D.Borrowing.View (CL.Null_Device)).Kind = R.Invalid_Argument, "null device rejected");
      Pass ("malformed capability, native query failure and null device");
   end Capability;

   procedure Format_Policy is
   begin
      for Kind in I.Managed_Format loop
         Policy (I.Managed_Format'Pos (Kind), I.To_Format (Kind).Order, I.To_Format (Kind).Data_Type,
                 I.Managed_Element_Size (I.To_Format (Kind)));
      end loop;
      --  Packed, padded and unknown formats are never sized by the policy.
      for Format of I.Format_List'[(CL.Order_RGB, CL.Unorm_Short_565), (CL.Order_RGBx, CL.Unorm_Int_101010),
                                   (CL.Order_RGBA, CL.Half_Float), (CL.Order_R, CL.Float_Channel),
                                   (CL.Order_BGRA, CL.Unorm_Int8), (16#9999#, CL.Unsigned_Int8)] loop
         Require (I.Managed_Element_Size (Format) = 0, "unqualified format sized by the managed policy");
      end loop;
      Pass ("managed format policy matches cl.h independently; others unsized");
   end Format_Policy;

   procedure Format_Enumeration is
      Parent : C.Context;
      Known : aliased constant Native_Formats :=
        [(Image_Channel_Order => CL.Order_RGBA, Image_Channel_Data_Type => CL.Unorm_Int8),
         (Image_Channel_Order => CL.Order_R, Image_Channel_Data_Type => CL.Unsigned_Int8),
         (Image_Channel_Order => 16#7777#, Image_Channel_Data_Type => 16#8888#),
         (Image_Channel_Order => CL.Order_RGBA, Image_Channel_Data_Type => CL.Float_Channel)];
      function List (Mode : I.Kernel_Access := I.Read_Write; Budget : D.Limits := D.Default_Limits)
                     return I.Format_Lists.Result is (I.Supported_Formats (Parent, I.Image_2D, Mode, Budget));
   begin
      New_Context (Parent);
      Formats (CL.Mem_Read_Write, CL.Mem_Object_Image2D, Known (1)'Access, 4);
      Reply (0, 4, 0); Reply (0, 4, 0);
      declare
         Got : constant I.Format_Lists.Result := List;
      begin
         Require (Got.Kind = R.Success and then Got.Length = 4, "four formats");
         Require (Got.Value (3) = (16#7777#, 16#8888#), "unknown native identities preserved");
         Require (Got.Value (1) = I.To_Format (I.RGBA_Unorm_Int8), "native order preserved");
      end;
      Pass ("enumeration preserves order and unknown channel values");
      Reply (0, 0, 0);
      declare
         Empty : constant I.Format_Lists.Result := List;
      begin
         Require (Empty.Kind = R.Success and then Empty.Length = 0, "empty list is success");
      end;
      Pass ("zero available formats is an empty success");
      Formats (CL.Mem_Write_Only, CL.Mem_Object_Image2D, Known (1)'Access, 4);
      Reply (0, 2, 0); Reply (0, 4, 0); Reply (0, 3, 0);
      declare
         Changed : constant I.Format_Lists.Result := List (I.Write_Only);
      begin
         Require (Changed.Kind = R.Success and then Changed.Length = 3
                  and then Changed.Value (3) = (16#7777#, 16#8888#), "growing then shrinking count");
      end;
      Pass ("changing count: grow is retried, shrink returns written prefix");
      Formats (CL.Mem_Read_Write, CL.Mem_Object_Image2D, Known (1)'Access, 4);
      Reply (0, 1, 0); Reply (0, 2, 0); Reply (0, 3, 0); Reply (0, 4, 0);
      Require (List (Budget => (Max_Attempts => 3, others => <>)).Kind = R.Retry_Exhausted, "retry exhaustion");
      Pass ("count growth on every attempt exhausts the retry budget");
      Reply (4, 4, 0);
      Require (List (Budget => (Max_Information_Bytes => 31, others => <>)).Kind = R.Resource_Limit, "byte bound");
      Reply (4, CL.UInt (U'Last - 1), 0);
      Require (List.Kind = R.Resource_Limit, "format count overflow bound");
      Pass ("bounded allocation: byte budget and count overflow");
      Reply (2, 0, 0);
      Require (List.Kind = R.Inconsistent_Response, "unwritten count");
      Reply (0, 2, 0); Reply (3, 2, 0);
      Require (List.Kind = R.Inconsistent_Response, "unwritten entries");
      Reply (1, 0, CL.Invalid_Context);
      declare
         Failed : constant I.Format_Lists.Result := List;
      begin
         Require (Failed.Kind = R.Runtime_Failure and then Failed.Status.Code = CL.Invalid_Context, "native status");
      end;
      declare
         Closed : C.Context;
         Result : R.Outcome;
      begin
         Require (I.Supported_Formats (Closed, I.Image_2D, I.Read_Write).Kind = R.Invalid_Argument, "closed context");
         C.Close (Parent, Result);
         Check (Result);
      end;
      Pass ("malformed responses, native failure and closed context");
   end Format_Enumeration;

   --  Ownership ----------------------------------------------------------------

   procedure Ownership is
      Parent : C.Context;
      Owner, Other : I.Image;
      Result : R.Outcome;
      Item : CL.Mem;
   begin
      New_Context (Parent);
      New_Image (Owner, Parent, 7, 5, I.To_Format (I.RGBA_Float32), 16, I.Read_Only);
      Require (Context_Images (C.Borrow (Parent)) = 1 and then Context_Refs (C.Borrow (Parent)) = 1,
               "no extra context retain");
      Require (I.Width (Owner).Value = 7 and then I.Height (Owner).Value = 5, "width and height");
      Require (I.Format (Owner).Value = I.To_Format (I.RGBA_Float32), "format metadata");
      Require (I.Element_Size (Owner).Value = 16 and then I.Reference_Count (Owner).Value = 1, "metadata");
      Require (I.Associated_Context (Owner).Value = C.Borrow (Parent), "associated context");
      I.Create_2D (Owner, Parent, RGBA8, 1, 1, I.Read_Write, Result);
      Check (Result, R.Invalid_Argument, Message => "occupied owner");
      Release (Owner);
      Release (Owner);
      Pass ("creation, metadata, occupied owner, idempotent close");

      for Bad in 1 .. 3 loop
         I.Create_2D (Other, Parent, RGBA8, (if Bad = 1 then 0 else 4), (if Bad = 2 then 0 else 4), I.Read_Write,
                      Result);
         Check (Result, R.Invalid_Argument, Message => "zero dimension");
         exit when Bad = 2;
      end loop;
      declare
         Closed : C.Context;
      begin
         I.Create_2D (Other, Closed, RGBA8, 4, 4, I.Read_Write, Result);
         Check (Result, R.Invalid_Argument, Message => "closed context");
      end;
      Pass ("invalid dimensions and closed context rejected locally");

      Expect_Create (C.Borrow (Parent), CL.Mem_Write_Only, 16#4242#, 16#4343#, 3, 3, 4, 1, CL.Image_Format_Not_Supported);
      I.Create_2D (Other, Parent, (16#4242#, 16#4343#), 3, 3, I.Write_Only, Result);
      Check (Result, R.Runtime_Failure, (True, CL.Image_Format_Not_Supported), "native creation failure");
      Require (not I.Is_Open (Other), "no adoption on failure");
      Expect_Create (C.Borrow (Parent), CL.Mem_Read_Write, RGBA8.Order, RGBA8.Data_Type, 3, 3, 4, 1,
                     CL.Invalid_Operation);
      I.Create_2D (Other, Parent, RGBA8, 3, 3, I.Read_Write, Result);
      Check (Result, R.Runtime_Failure, (True, CL.Invalid_Operation), "no image-capable device");
      Pass ("native creation failures preserve exact statuses");

      Expect_Create (C.Borrow (Parent), CL.Mem_Read_Write, RGBA8.Order, RGBA8.Data_Type, 3, 3, 4, 2, 0);
      I.Create_2D (Other, Parent, RGBA8, 3, 3, I.Read_Write, Result);
      Check (Result, R.Inconsistent_Response, (True, CL.Success), "success with null");
      Expect_Create (C.Borrow (Parent), CL.Mem_Read_Write, RGBA8.Order, RGBA8.Data_Type, 3, 3, 4, 3,
                     CL.Out_Of_Resources);
      I.Create_2D (Other, Parent, RGBA8, 3, 3, I.Read_Write, Result);
      Check (Result, R.Inconsistent_Response, (True, CL.Out_Of_Resources), "failure with handle");
      Expect_Create (C.Borrow (Parent), CL.Mem_Read_Write, RGBA8.Order, RGBA8.Data_Type, 3, 3, 4, 4, 0);
      I.Create_2D (Other, Parent, RGBA8, 3, 3, I.Read_Write, Result);
      Check (Result, R.Inconsistent_Response, Message => "unwritten status");
      Require (not I.Is_Open (Other), "contradictory responses never adopted");
      Pass ("contradictory creation responses are never adopted");

      New_Image (Owner, Parent, 2, 2);
      Item := I.Borrow (Owner);
      Release_Failure (CL.Invalid_Mem_Object);
      I.Close (Owner, Result);
      Check (Result, R.Runtime_Failure, (True, CL.Invalid_Mem_Object), "failed release");
      Require (I.Is_Open (Owner) and then I.Borrow (Owner) = Item and then Image_Refs (Item) = 1,
               "failed release preserves the reference");
      Release (Owner);
      Require (Image_Refs (Item) = 0, "retry released once");
      Pass ("failed explicit release keeps the reference for retry");
      C.Close (Parent, Result);
      Check (Result);
   end Ownership;

   procedure Lifetime is
      Result : R.Outcome;
      Item : CL.Mem;
      Parent_ID : CL.Context;
   begin
      declare
         Parent : C.Context;
         Owner : I.Image;
      begin
         New_Context (Parent);
         Parent_ID := C.Borrow (Parent);
         New_Image (Owner, Parent, 4, 4);
         C.Close (Parent, Result);
         Check (Result, Message => "context owner closed");
         Require (Context_Refs (Parent_ID) = 0 and then Context_Images (Parent_ID) = 1, "native attachment alive");
         Require (I.Width (Owner).Value = 4 and then I.Associated_Context (Owner).Value = Parent_ID,
                  "image usable after the context owner closed");
         Release (Owner);
      end;
      Done;
      Pass ("image survives closure of its context owner");
      declare
         Parent : C.Context;
      begin
         New_Context (Parent);
         Parent_ID := C.Borrow (Parent);
         declare
            Owner : I.Image;
         begin
            New_Image (Owner, Parent, 3, 3);
            Item := I.Borrow (Owner);
         end;
         Require (Image_Refs (Item) = 0 and then Context_Images (Parent_ID) = 0, "scope finalization released");
      end;
      Done;
      Pass ("scope finalization releases the reference once");
      declare
         Parent : C.Context;
      begin
         New_Context (Parent);
         declare
            Owner : I.Image;
         begin
            New_Image (Owner, Parent, 3, 3);
            Item := I.Borrow (Owner);
            Release_Failure (CL.Out_Of_Host_Memory);
         end;
         Require (Image_Refs (Item) = 1, "best-effort finalization keeps a refused reference");
         Require (CL.Release_Mem_Object (Item) = CL.Success, "test acknowledges the abandoned reference");
      end;
      Pass ("finalization contains a refused release without raising");
   end Lifetime;

   --  Transfers --------------------------------------------------------------

   procedure Transfers is
      Parent, Other_Parent : C.Context;
      Queue, Foreign_Queue : Q.Command_Queue;
      Owner, Gray, Odd : I.Image;
      T : I.Transfer_Result;
      Full : aliased I.Byte_Array := Pattern (5 * 3 * 4, 1);
      Readback : aliased I.Byte_Array := [1 .. 60 => 0];
      Patch : aliased I.Byte_Array := Pattern (2 * 2 * 4, 9);
      Expected : I.Byte_Array := Full;
      View : aliased I.Byte_Array (1 .. 60);
      Host_2 : aliased I.Byte_Array := [1 .. 2 => 0];
      Host_4 : aliased I.Byte_Array := [1 .. 4 => 0];
      Host_8 : aliased I.Byte_Array := [1 .. 8 => 0];
      Host_59 : aliased I.Byte_Array := [1 .. 59 => 0];

      procedure Expect_Rejected (Step : I.Transfer_Step; Kind : R.Outcome_Kind := R.Invalid_Argument) is
      begin
         Require (T.State = I.Not_Enqueued and then T.Rejected_At = Step and then T.Validation.Kind = Kind
                  and then not T.Transfer_Status.Present,
                  "rejected at " & Step'Image & ", got " & T.Rejected_At'Image & "/" & T.Validation.Kind'Image);
      end Expect_Rejected;
      Before : U;
   begin
      New_Context (Parent);
      New_Queue (Queue, Parent);
      New_Image (Owner, Parent, 5, 3);
      Expect_Transfer (Q.Borrow (Queue), I.Borrow (Owner), 0, 0, 5, 3, 20, Full (1)'Address, 60, 1, 0);
      I.Write (Queue, Owner, 0, 0, 5, 3, Full, T);
      Require (T.State = I.Completed and then T.Transfer_Status = (True, CL.Success), "full write completed");
      Image_Bytes (I.Borrow (Owner), View'Address, 60);
      Require (View = Full, "fixture-side bytes equal the written image");
      Expect_Transfer (Q.Borrow (Queue), I.Borrow (Owner), 0, 0, 5, 3, 20, Readback (1)'Address, 60, 2, 0);
      I.Read (Queue, Owner, 0, 0, 5, 3, Readback, T);
      Require (T.State = I.Completed and then Readback = Full, "full read");
      Pass ("complete rectangular write and read, byte for byte");

      Expect_Transfer (Q.Borrow (Queue), I.Borrow (Owner), 2, 1, 2, 2, 8, Patch (1)'Address, 16, 1, 0);
      I.Write (Queue, Owner, 2, 1, 2, 2, Patch, T);
      Require (T.State = I.Completed, "subregion write");
      for Row in 0 .. 1 loop
         Expected (((1 + Row) * 5 + 2) * 4 + 1 .. ((1 + Row) * 5 + 2) * 4 + 8) := Patch (Row * 8 + 1 .. Row * 8 + 8);
      end loop;
      Image_Bytes (I.Borrow (Owner), View'Address, 60);
      Require (View = Expected, "subregion pixels changed and every sentinel untouched");
      declare
         Small : aliased I.Byte_Array := [1 .. 16 => 0];
      begin
         Expect_Transfer (Q.Borrow (Queue), I.Borrow (Owner), 2, 1, 2, 2, 8, Small (1)'Address, 16, 2, 0);
         I.Read (Queue, Owner, 2, 1, 2, 2, Small, T);
         Require (T.State = I.Completed and then Small = Patch, "subregion read");
      end;
      Pass ("partial rectangle: origin (X, Y, 0), region (W, H, 1), tight pitch");

      Before := Transfers;
      I.Write (Queue, Owner, 0, 0, 0, 3, Full, T); Expect_Rejected (I.Empty_Region);
      I.Write (Queue, Owner, 0, 0, 5, 0, Full, T); Expect_Rejected (I.Empty_Region);
      I.Read (Queue, Owner, 1, 0, 5, 3, Readback, T); Expect_Rejected (I.Image_Bounds);
      I.Read (Queue, Owner, 0, 1, 5, 3, Readback, T); Expect_Rejected (I.Image_Bounds);
      I.Read (Queue, Owner, 6, 0, 1, 1, Host_4, T); Expect_Rejected (I.Image_Bounds);
      I.Read (Queue, Owner, Size'Last, 0, 1, 1, Host_4, T); Expect_Rejected (I.Image_Bounds);
      I.Read (Queue, Owner, 0, Size'Last - 1, 1, 2, Host_8, T); Expect_Rejected (I.Image_Bounds);
      Pass ("empty regions and every out-of-range or wrapping coordinate");

      I.Read (Queue, Owner, 0, 0, Size'Last / 2, 3, Readback, T); Expect_Rejected (I.Byte_Count, R.Resource_Limit);
      I.Read (Queue, Owner, 0, 0, 3, Size'Last / 8, Readback, T); Expect_Rejected (I.Byte_Count, R.Resource_Limit);
      --  Adversarial: Width * 4 wraps to 4 in size_t, so 15 rows would look
      --  like exactly the 60 supplied bytes. Only checked arithmetic rejects it.
      I.Read (Queue, Owner, 0, 0, Size'Last / 4 + 2, 15, Readback, T);
      Expect_Rejected (I.Byte_Count, R.Resource_Limit);
      I.Read (Queue, Owner, 0, 0, 5, 3, Readback, T, Max_Transfer_Bytes => 59);
      Expect_Rejected (I.Transfer_Limit, R.Resource_Limit);
      I.Read (Queue, Owner, 0, 0, 5, 3, Readback, T, Max_Transfer_Bytes => 0);
      Expect_Rejected (I.Transfer_Limit, R.Resource_Limit);
      Pass ("checked byte-count arithmetic and configurable transfer limit");

      I.Read (Queue, Owner, 0, 0, 5, 3, Host_59, T); Expect_Rejected (I.Host_Length);
      declare
         Long : aliased constant I.Byte_Array := [1 .. 61 => 0];
         Empty : aliased constant I.Byte_Array := [1 .. 0 => 0];
      begin
         I.Write (Queue, Owner, 0, 0, 5, 3, Long, T); Expect_Rejected (I.Host_Length);
         I.Write (Queue, Owner, 0, 0, 1, 1, Empty, T); Expect_Rejected (I.Host_Length);
      end;
      Pass ("host array length must equal the exact byte count");
      Require (Transfers = Before, "no rejected request reached native code");

      --  Format policy and independent element-size reconciliation.
      Expect_Create (C.Borrow (Parent), CL.Mem_Read_Write, CL.Order_RGB, CL.Unorm_Short_565, 4, 4, 2, 0, 0);
      I.Create_2D (Gray, Parent, (Order => CL.Order_RGB, Data_Type => CL.Unorm_Short_565), 4, 4, I.Read_Write,
                   T.Validation);
      Check (T.Validation);
      I.Read (Queue, Gray, 0, 0, 1, 1, Host_2, T); Expect_Rejected (I.Unsupported_Format);
      Release (Gray);
      New_Image (Odd, Parent, 4, 4, (16#9999#, 16#AAAA#), 4);
      I.Read (Queue, Odd, 0, 0, 1, 1, Host_4, T); Expect_Rejected (I.Unsupported_Format);
      Release (Odd);
      Pass ("packed and unknown formats are not sized; no transfer");
      Element_Override (8);
      I.Write (Queue, Owner, 0, 0, 5, 3, Full, T); Expect_Rejected (I.Element_Size_Mismatch, R.Inconsistent_Response);
      Format_Override (CL.Order_R, CL.Unsigned_Int8);
      I.Write (Queue, Owner, 0, 0, 5, 3, Full, T); Expect_Rejected (I.Element_Size_Mismatch, R.Inconsistent_Response);
      Pass ("policy element size must equal the native element size");
      New_Image (Gray, Parent, 3, 2, I.To_Format (I.R_Unsigned_Int8), 1);
      declare
         Bytes : aliased I.Byte_Array := Pattern (6, 4);
      begin
         Expect_Transfer (Q.Borrow (Queue), I.Borrow (Gray), 0, 0, 3, 2, 3, Bytes (1)'Address, 6, 1, 0);
         I.Write (Queue, Gray, 0, 0, 3, 2, Bytes, T);
         Require (T.State = I.Completed, "single-channel 8-bit write");
      end;
      Release (Gray);
      Pass ("single-channel 8-bit managed format uses one byte per pixel");

      --  Native query failures are preserved with their step.
      Fail_Info (I.Borrow (Owner), CL.UInt (CL.Image_Format_Info), CL.Invalid_Mem_Object);
      I.Read (Queue, Owner, 0, 0, 5, 3, Readback, T);
      Expect_Rejected (I.Image_Format_Query, R.Runtime_Failure);
      Require (T.Validation.Status = (True, CL.Invalid_Mem_Object), "format query status");
      Fail_Info (I.Borrow (Owner), CL.UInt (CL.Image_Element_Size), CL.Out_Of_Resources);
      I.Read (Queue, Owner, 0, 0, 5, 3, Readback, T); Expect_Rejected (I.Element_Size_Query, R.Runtime_Failure);
      Fail_Info (I.Borrow (Owner), CL.UInt (CL.Image_Height), CL.Out_Of_Host_Memory);
      I.Read (Queue, Owner, 0, 0, 5, 3, Readback, T); Expect_Rejected (I.Image_Size_Query, R.Runtime_Failure);
      Fail_Queue_Info (Q.Borrow (Queue), CL.UInt (CL.Queue_Context), CL.Invalid_Command_Queue);
      I.Read (Queue, Owner, 0, 0, 5, 3, Readback, T); Expect_Rejected (I.Queue_Context, R.Runtime_Failure);
      Fail_Info (I.Borrow (Owner), CL.UInt (CL.Mem_Context), CL.Invalid_Mem_Object);
      I.Read (Queue, Owner, 0, 0, 5, 3, Readback, T); Expect_Rejected (I.Image_Context, R.Runtime_Failure);
      Pass ("validation query failures keep their step and exact status");

      --  Context compatibility and closed owners.
      New_Context (Other_Parent);
      New_Queue (Foreign_Queue, Other_Parent);
      I.Read (Foreign_Queue, Owner, 0, 0, 5, 3, Readback, T); Expect_Rejected (I.Image_Context);
      declare
         Closed_Queue : Q.Command_Queue;
         Closed_Image : I.Image;
      begin
         I.Read (Closed_Queue, Owner, 0, 0, 5, 3, Readback, T); Expect_Rejected (I.Owners);
         I.Read (Queue, Closed_Image, 0, 0, 5, 3, Readback, T); Expect_Rejected (I.Owners);
      end;
      Pass ("queue/image context mismatch and closed owners rejected");
      Require (Transfers = Before + 1, "only the accepted single-channel write reached native code");

      --  Failed native transfers: exact status; a read may scribble.
      Expect_Transfer (Q.Borrow (Queue), I.Borrow (Owner), 0, 0, 5, 3, 20, Full (1)'Address, 60, 1,
                       CL.Mem_Object_Allocation_Failure);
      I.Write (Queue, Owner, 0, 0, 5, 3, Full, T);
      Require (T.State = I.Transfer_Failed and then T.Transfer_Status = (True, CL.Mem_Object_Allocation_Failure)
               and then T.Validation.Kind = R.Success, "failed write status preserved");
      Readback := [others => 0];
      Expect_Transfer (Q.Borrow (Queue), I.Borrow (Owner), 0, 0, 5, 3, 20, Readback (1)'Address, 60, 2,
                       CL.Image_Format_Not_Supported);
      I.Read (Queue, Owner, 0, 0, 5, 3, Readback, T);
      Require (T.State = I.Transfer_Failed and then T.Transfer_Status = (True, CL.Image_Format_Not_Supported),
               "failed read status preserved");
      Require (Readback = [1 .. 60 => 16#EE#], "failed read may modify the destination (documented)");
      Pass ("failed native transfers report the exact status, never success");

      Release (Owner);
      declare
         Result : R.Outcome;
      begin
         Q.Close (Foreign_Queue, Result); Check (Result);
         Q.Close (Queue, Result); Check (Result);
         C.Close (Other_Parent, Result); Check (Result);
         C.Close (Parent, Result); Check (Result);
      end;
   end Transfers;

   procedure Concurrent is
      protected Meeting is
         procedure Arrive;
         entry Both_Ready;
         procedure Passed;
         function Completed return Natural;
      private
         Ready, Successes : Natural := 0;
      end Meeting;
      protected body Meeting is
         procedure Arrive is begin Ready := Ready + 1; end Arrive;
         entry Both_Ready when Ready = 2 is begin null; end Both_Ready;
         procedure Passed is begin Successes := Successes + 1; end Passed;
         function Completed return Natural is (Successes);
      end Meeting;
      task type Worker (Seed : Natural);
      task body Worker is
         procedure Exercise is
            Parent : C.Context;
            Queue : Q.Command_Queue;
            Owner : I.Image;
            Pixels : aliased constant I.Byte_Array := Pattern (24, Seed);
            Actual : aliased I.Byte_Array := [100 .. 123 => 0];
            T : I.Transfer_Result;
            Result : R.Outcome;
         begin
            New_Context (Parent);
            New_Queue (Queue, Parent);
            New_Image (Owner, Parent, 3, 2);
            Meeting.Arrive;
            Meeting.Both_Ready;
            Rendezvous;
            Expect_Transfer (Q.Borrow (Queue), I.Borrow (Owner), 0, 0, 3, 2, 12, Pixels (1)'Address, 24, 1, 0);
            I.Write (Queue, Owner, 0, 0, 3, 2, Pixels, T);
            Require (T.State = I.Completed, "concurrent write");
            Expect_Transfer (Q.Borrow (Queue), I.Borrow (Owner), 0, 0, 3, 2, 12, Actual (100)'Address, 24, 2, 0);
            I.Read (Queue, Owner, 0, 0, 3, 2, Actual, T);
            Require (T.State = I.Completed and then Actual = Pixels, "independent concurrent image bytes");
            Release (Owner);
            Q.Close (Queue, Result); Check (Result);
            C.Close (Parent, Result); Check (Result);
         end Exercise;
      begin
         Exercise;
         Done;
         Meeting.Passed;
      exception
         when others =>
            Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, "concurrent worker failed");
      end Worker;
   begin
      declare
         Worker_A : Worker (42);
         Worker_B : Worker (89);
      begin
         null;
      end;
      Require (Meeting.Completed = 2, "concurrent workers did not pass");
      Pass ("independent owners on two tasks meet inside native transfers");
   end Concurrent;
begin
   --  Done checks that every expectation was consumed and that no context,
   --  queue or image reference leaked, after each group has closed its owners.
   Capability; Done;
   Format_Policy; Done;
   Format_Enumeration; Done;
   Ownership; Done;
   Lifetime; Done;
   Transfers; Done;
   Concurrent;
   Ada.Text_IO.Put_Line ("PASS:" & Scenarios'Image &
                         " deterministic image capability, format, ownership and transfer scenarios");
end Image_Mock;
