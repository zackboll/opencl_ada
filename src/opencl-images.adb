--  SPDX-License-Identifier: Apache-2.0

with Interfaces;
with OpenCL.Discovery.Borrowing;
with OpenCL.Queries;
with System;

package body OpenCL.Images is
   package CL renames Raw;
   package D renames Discovery;
   package Q renames Command_Queues;
   package R renames Results;
   use type CL.Bool, CL.Channel_Order, CL.Channel_Type, CL.Context, CL.Int, CL.Mem, CL.Size_T, CL.UInt,
            Interfaces.Unsigned_64, R.Outcome_Kind;

   pragma Compile_Time_Error (System.Storage_Unit /= 8, "image transfers require octet storage");

   --  No OpenCL status uses this value; it detects an unwritten status.
   Unwritten : constant CL.Int := CL.Int'First;
   No_Status : constant R.Runtime_Status := (Present => False);

   function Is_Open (Owner : Image) return Boolean is (Owner.ID /= CL.Null_Mem);
   function Borrow (Owner : Image) return CL.Mem is (Owner.ID);

   function Report (Code : CL.Int) return R.Outcome is
     (if Code = CL.Success then (Kind => R.Success, Status => <>)
      else (Kind => R.Runtime_Failure, Status => (True, Code)));

   function Mask (Mode : Kernel_Access) return CL.Mem_Flags is
     (case Mode is when Read_Write => CL.Mem_Read_Write,
                   when Read_Only  => CL.Mem_Read_Only,
                   when Write_Only => CL.Mem_Write_Only);

   function Native_Type (Kind : Image_Type) return CL.Mem_Object_Type is
     (case Kind is when Image_1D        => CL.Mem_Object_Image1D,
                   when Image_1D_Buffer => CL.Mem_Object_Image1D_Buffer,
                   when Image_1D_Array  => CL.Mem_Object_Image1D_Array,
                   when Image_2D        => CL.Mem_Object_Image2D,
                   when Image_2D_Array  => CL.Mem_Object_Image2D_Array,
                   when Image_3D        => CL.Mem_Object_Image3D);

   --  Managed format policy ---------------------------------------------------

   function To_Format (Kind : Managed_Format) return Image_Format is
     (case Kind is when R_Unsigned_Int8    => (Order => CL.Order_R, Data_Type => CL.Unsigned_Int8),
                   when RGBA_Unsigned_Int8 => (Order => CL.Order_RGBA, Data_Type => CL.Unsigned_Int8),
                   when RGBA_Unorm_Int8    => (Order => CL.Order_RGBA, Data_Type => CL.Unorm_Int8),
                   when RGBA_Float32       => (Order => CL.Order_RGBA, Data_Type => CL.Float_Channel));

   function Managed_Element_Size (Format : Image_Format) return D.Native_Size is
   begin
      for Kind in Managed_Format loop
         if To_Format (Kind) = Format then
            return (case Kind is when R_Unsigned_Int8 => 1, when RGBA_Unsigned_Int8 | RGBA_Unorm_Int8 => 4,
                                 when RGBA_Float32 => 16);
         end if;
      end loop;
      return 0;
   end Managed_Element_Size;

   --  Device capability ------------------------------------------------------

   package Bool_Query is new Queries.Fixed (CL.Bool);
   package Size_Query is new Queries.Fixed (CL.Size_T);

   function Supports_Images (Item : D.Device; Budget : D.Limits := D.Default_Limits) return Flags.Result is
      Device : constant CL.Device_ID := D.Borrowing.Borrow (Item);
      function Query (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T) return CL.Int is
        (CL.Get_Device_Info (Device, CL.Device_Image_Support, Capacity, Data, Written));
      use type CL.Device_ID;
   begin
      if Device = CL.Null_Device then
         return Flags.Failed (R.Invalid_Argument);
      end if;
      declare
         Value : constant Bool_Query.Output.Result := Bool_Query.Read (Query'Access, Budget.Max_Information_Bytes);
      begin
         if Value.Kind /= R.Success then
            return Flags.Failed (Value.Kind, Value.Status);
         elsif Value.Value /= CL.False_Value and then Value.Value /= CL.True_Value then
            return Flags.Failed (R.Inconsistent_Response);
         end if;
         return (Kind => R.Success, Status => No_Status, Value => Value.Value = CL.True_Value);
      end;
   end Supports_Images;

   function Max_2D_Size (Item : D.Device; Budget : D.Limits := D.Default_Limits) return Extents.Result is
      Device : constant CL.Device_ID := D.Borrowing.Borrow (Item);
      use type CL.Device_ID;
      function Get (Selector : CL.Device_Info) return Size_Query.Output.Result is
         function Query (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
                         return CL.Int is (CL.Get_Device_Info (Device, Selector, Capacity, Data, Written));
      begin
         return Size_Query.Read (Query'Access, Budget.Max_Information_Bytes);
      end Get;
   begin
      if Device = CL.Null_Device then
         return Extents.Failed (R.Invalid_Argument);
      end if;
      declare
         W : constant Size_Query.Output.Result := Get (CL.Device_Image2D_Max_Width);
      begin
         if W.Kind /= R.Success then
            return Extents.Failed (W.Kind, W.Status);
         end if;
         declare
            H : constant Size_Query.Output.Result := Get (CL.Device_Image2D_Max_Height);
         begin
            if H.Kind /= R.Success then
               return Extents.Failed (H.Kind, H.Status);
            end if;
            return (Kind => R.Success, Status => No_Status, Value => (Width => W.Value, Height => H.Value));
         end;
      end;
   end Max_2D_Size;

   --  Format enumeration -----------------------------------------------------

   type Native_Formats is array (Positive range <>) of aliased CL.Image_Format with Convention => C;
   Format_Width : constant Positive := Native_Formats'Component_Size / System.Storage_Unit;

   --  Zero is never an allocated channel order or data type; an entry that
   --  keeps it after a successful fill was not written by the runtime.
   function Written (Item : CL.Image_Format) return Boolean is
     (Item.Image_Channel_Order /= 0 and then Item.Image_Channel_Data_Type /= 0);

   function Supported_Formats
     (On_Context : Contexts.Context; Kind : Image_Type; Mode : Kernel_Access;
      Budget : D.Limits := D.Default_Limits) return Format_Lists.Result
   is
      package Heap is new Queries.Scratch (Native_Formats);
      Parent : constant CL.Context := Contexts.Borrow (On_Context);
      --  An untouched count must not masquerade as a list. This sentinel is
      --  above every accepted bound, so a written value of it is also refused.
      Count : aliased CL.UInt := CL.UInt'Last;
      Capacity : CL.UInt;
      Status : CL.Int;
      Limit : constant Natural :=
        Natural'Min (Natural (CL.Size_T'Min (Budget.Max_Information_Bytes / CL.Size_T (Format_Width),
                                             CL.Size_T (Natural'Last))),
                     Natural'Last / Format_Width);

      function Call (Entries : CL.UInt; Into : access CL.Image_Format) return CL.Int is
        (CL.Get_Supported_Image_Formats (Parent, Mask (Mode), Native_Type (Kind), Entries, Into, Count'Access));

      --  Classify one native reply before any storage is used.
      function State return R.Outcome is
        (if Status /= CL.Success then (Kind => R.Runtime_Failure, Status => (True, Status))
         elsif Count = CL.UInt'Last then (Kind => R.Inconsistent_Response, Status => No_Status)
         elsif Interfaces.Unsigned_64 (Count) > Interfaces.Unsigned_64 (Limit)
         then (Kind => R.Resource_Limit, Status => No_Status)
         else (Kind => R.Success, Status => No_Status));
      Current : R.Outcome;
   begin
      if Parent = CL.Null_Context then
         return Format_Lists.Failed (R.Invalid_Argument);
      elsif Native_Formats'Component_Size /= CL.Image_Format'Object_Size
        or else Native_Formats'Component_Size mod System.Storage_Unit /= 0
      then
         return Format_Lists.Failed (R.Inconsistent_Response);
      end if;
      Status := Call (0, null);
      Current := State;
      for Attempt in 1 .. Budget.Max_Attempts loop
         if Current.Kind /= R.Success then
            return Format_Lists.Failed (Current.Kind, Current.Status);
         elsif Count = 0 then
            --  Specified when no device supports images: an empty list.
            return (Kind => R.Success, Length => 0, Status => No_Status, Value => []);
         end if;
         declare
            Buffer : Heap.Owner;
         begin
            Capacity := Count;
            Buffer.Data := new Native_Formats'
              (1 .. Natural (Capacity) => (Image_Channel_Order => 0, Image_Channel_Data_Type => 0));
            Count := CL.UInt'Last;
            Status := Call (Capacity, Buffer.Data (1)'Access);
            Current := State;
            if Current.Kind /= R.Success then
               return Format_Lists.Failed (Current.Kind, Current.Status);
            elsif Count <= Capacity then
               --  A shrinking list returns its first Count entries.
               for Index in 1 .. Natural (Count) loop
                  if not Written (Buffer.Data (Index)) then
                     return Format_Lists.Failed (R.Inconsistent_Response);
                  end if;
               end loop;
               return (Kind => R.Success, Length => Natural (Count), Status => No_Status,
                       Value => [for Index in 1 .. Natural (Count) =>
                                   (Order     => Buffer.Data (Index).Image_Channel_Order,
                                    Data_Type => Buffer.Data (Index).Image_Channel_Data_Type)]);
            end if;
            --  The list grew after the count; retry with the new total.
         end;
      end loop;
      return Format_Lists.Failed (R.Retry_Exhausted);
   exception
      when Storage_Error =>
         return Format_Lists.Failed (R.Resource_Limit);
   end Supported_Formats;

   --  Ownership --------------------------------------------------------------

   procedure Create_2D
     (Owner : in out Image; On_Context : Contexts.Context; Format : Image_Format;
      Width, Height : D.Native_Size; Mode : Kernel_Access; Result : out R.Outcome)
   is
      Parent : constant CL.Context := Contexts.Borrow (On_Context);
      Native_Format : aliased constant CL.Image_Format :=
        (Image_Channel_Order => Format.Order, Image_Channel_Data_Type => Format.Data_Type);
      --  An ordinary 2D image: no pitches, array, mipmaps, samples or memory object.
      Descriptor : aliased constant CL.Image_Desc :=
        (Image_Type => CL.Mem_Object_Image2D, Image_Width => Width, Image_Height => Height,
         Image_Depth => 0, Image_Array_Size => 0, Image_Row_Pitch => 0, Image_Slice_Pitch => 0,
         Num_Mip_Levels => 0, Num_Samples => 0, Mem_Object => CL.Null_Mem);
      Code : aliased CL.Int := Unwritten;
      ID   : CL.Mem;
   begin
      if Is_Open (Owner) or else Parent = CL.Null_Context or else Width = 0 or else Height = 0 then
         Result := (Kind => R.Invalid_Argument, Status => <>);
         return;
      end if;
      ID := CL.Create_Image (Parent, Mask (Mode), Native_Format'Access, Descriptor'Access,
                             System.Null_Address, Code'Access);
      if Code = Unwritten then
         Result := (Kind => R.Inconsistent_Response, Status => <>);
      elsif (ID = CL.Null_Mem) = (Code = CL.Success) then
         --  A contradictory result does not transfer ownership.
         Result := (Kind => R.Inconsistent_Response, Status => (True, Code));
      elsif Code = CL.Success then
         Owner.ID := ID;
         Result := Report (Code);
      else
         Result := Report (Code);
      end if;
   end Create_2D;

   procedure Close (Owner : in out Image; Result : out R.Outcome) is
   begin
      if Is_Open (Owner) then
         Result := Report (CL.Release_Mem_Object (Owner.ID));
         if Result.Kind = R.Success then
            Owner.ID := CL.Null_Mem;
         end if;
      else
         Result := Report (CL.Success);
      end if;
   end Close;

   overriding procedure Finalize (Owner : in out Image) is
      Ignored : R.Outcome;
   begin
      Close (Owner, Ignored);
   exception
      when others => null;
   end Finalize;

   --  Metadata -----------------------------------------------------------------

   generic
      type Value_Type is private;
      Initial : Value_Type;
      with function Valid (Value : Value_Type) return Boolean;
      with package Output is new R.Scalars (Value_Type);
      Selector : CL.Image_Info;
   function Image_Info (Owner : Image; Budget : D.Limits := D.Default_Limits) return Output.Result;

   function Image_Info (Owner : Image; Budget : D.Limits := D.Default_Limits) return Output.Result is
      function Fetch is new Queries.Read_Fixed (Value_Type, Initial, Valid, Output);
      function Query (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T) return CL.Int is
        (CL.Get_Image_Info (Owner.ID, Selector, Capacity, Data, Written));
   begin
      if not Is_Open (Owner) then
         return Output.Failed (R.Invalid_Argument);
      end if;
      return Fetch (Query'Access, Budget.Max_Information_Bytes);
   end Image_Info;

   generic
      type Value_Type is private;
      Initial : Value_Type;
      with function Valid (Value : Value_Type) return Boolean;
      with package Output is new R.Scalars (Value_Type);
      Selector : CL.Mem_Info;
   function Memory_Info (Owner : Image; Budget : D.Limits := D.Default_Limits) return Output.Result;

   function Memory_Info (Owner : Image; Budget : D.Limits := D.Default_Limits) return Output.Result is
      function Fetch is new Queries.Read_Fixed (Value_Type, Initial, Valid, Output);
      function Query (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T) return CL.Int is
        (CL.Get_Mem_Object_Info (Owner.ID, Selector, Capacity, Data, Written));
   begin
      if not Is_Open (Owner) then
         return Output.Failed (R.Invalid_Argument);
      end if;
      return Fetch (Query'Access, Budget.Max_Information_Bytes);
   end Memory_Info;

   package Native_Formats_Result is new R.Scalars (CL.Image_Format);

   function Positive_Size (Value : D.Native_Size) return Boolean is (Value /= 0);
   function Valid_Count (Value : D.Count) return Boolean is (Value'Valid);
   function Live_Context (Value : Context_Identity) return Boolean is (Value /= CL.Null_Context);
   function Written_Format (Value : CL.Image_Format) return Boolean is (Written (Value));

   function Fetch_Width is new Image_Info (D.Native_Size, 0, Positive_Size, Sizes, CL.Image_Width);
   function Fetch_Height is new Image_Info (D.Native_Size, 0, Positive_Size, Sizes, CL.Image_Height);
   function Fetch_Element is new Image_Info (D.Native_Size, 0, Positive_Size, Sizes, CL.Image_Element_Size);
   function Fetch_Format is new Image_Info
     (CL.Image_Format, (Image_Channel_Order => 0, Image_Channel_Data_Type => 0), Written_Format,
      Native_Formats_Result, CL.Image_Format_Info);
   function Fetch_Count is new Memory_Info (D.Count, 0, Valid_Count, Counts, CL.Mem_Reference_Count);
   function Fetch_Context is new Memory_Info
     (Context_Identity, CL.Null_Context, Live_Context, Context_Identities, CL.Mem_Context);

   function Width (Owner : Image; Budget : D.Limits := D.Default_Limits) return Sizes.Result renames Fetch_Width;
   function Height (Owner : Image; Budget : D.Limits := D.Default_Limits) return Sizes.Result renames Fetch_Height;
   function Element_Size (Owner : Image; Budget : D.Limits := D.Default_Limits) return Sizes.Result
     renames Fetch_Element;
   function Reference_Count (Owner : Image; Budget : D.Limits := D.Default_Limits) return Counts.Result
     renames Fetch_Count;
   function Associated_Context (Owner : Image; Budget : D.Limits := D.Default_Limits)
                                return Context_Identities.Result renames Fetch_Context;

   function Format (Owner : Image; Budget : D.Limits := D.Default_Limits) return Formats.Result is
      Reply : constant Native_Formats_Result.Result := Fetch_Format (Owner, Budget);
   begin
      if Reply.Kind /= R.Success then
         return Formats.Failed (Reply.Kind, Reply.Status);
      end if;
      return (Kind => R.Success, Status => No_Status,
              Value => (Order => Reply.Value.Image_Channel_Order, Data_Type => Reply.Value.Image_Channel_Data_Type));
   end Format;

   --  Blocking transfers -------------------------------------------------------

   type Direction is (To_Image, From_Image);

   type Origin_Region is array (1 .. 3) of aliased CL.Size_T with Convention => C;

   function Reject (Step : Transfer_Step; Kind : R.Failure_Kind := R.Invalid_Argument;
                    Status : R.Runtime_Status := No_Status) return Transfer_Result is
     ((State => Not_Enqueued, Rejected_At => Step, Validation => (Kind, Status), Transfer_Status => No_Status));

   --  Validate every precondition before the one native transfer. Every
   --  product and sum is checked by division or subtraction before it is
   --  formed; nothing wraps in modular size_t arithmetic.
   procedure Transfer
     (Way : Direction; Queue : Q.Command_Queue; Owner : Image; X, Y, Width, Height : D.Native_Size;
      Length : Natural; Data : System.Address; Max_Transfer_Bytes : D.Native_Size; Budget : D.Limits;
      Result : out Transfer_Result)
   is
   begin
      if not Q.Is_Open (Queue) or else not Is_Open (Owner) then
         Result := Reject (Owners);
         return;
      elsif Width = 0 or else Height = 0 then
         Result := Reject (Empty_Region);
         return;
      end if;

      declare
         Native : constant Formats.Result := Format (Owner, Budget);
         Expected : D.Native_Size;
      begin
         if Native.Kind /= R.Success then
            Result := Reject (Image_Format_Query, Native.Kind, Native.Status);
            return;
         end if;
         Expected := Managed_Element_Size (Native.Value);
         if Expected = 0 then
            Result := Reject (Unsupported_Format);
            return;
         end if;

         declare
            Element : constant Sizes.Result := Element_Size (Owner, Budget);
         begin
            if Element.Kind /= R.Success then
               Result := Reject (Element_Size_Query, Element.Kind, Element.Status);
               return;
            elsif Element.Value /= Expected then
               --  The independently reviewed size must match the runtime's.
               Result := Reject (Element_Size_Mismatch, R.Inconsistent_Response);
               return;
            end if;
         end;

         if Width > CL.Size_T'Last / Expected
           or else Height > CL.Size_T'Last / (Width * Expected)
         then
            Result := Reject (Byte_Count, R.Resource_Limit);
            return;
         end if;

         declare
            Row   : constant CL.Size_T := Width * Expected;
            Bytes : constant CL.Size_T := Row * Height;
         begin
            if Bytes > Max_Transfer_Bytes then
               Result := Reject (Transfer_Limit, R.Resource_Limit);
               return;
            elsif Bytes /= CL.Size_T (Length) then
               Result := Reject (Host_Length);
               return;
            end if;

            declare
               Image_W : constant Sizes.Result := Fetch_Width (Owner, Budget);
               Image_H : constant Sizes.Result := Fetch_Height (Owner, Budget);
            begin
               if Image_W.Kind /= R.Success then
                  Result := Reject (Image_Size_Query, Image_W.Kind, Image_W.Status);
                  return;
               elsif Image_H.Kind /= R.Success then
                  Result := Reject (Image_Size_Query, Image_H.Kind, Image_H.Status);
                  return;
               elsif X > Image_W.Value or else Width > Image_W.Value - X
                 or else Y > Image_H.Value or else Height > Image_H.Value - Y
               then
                  Result := Reject (Image_Bounds);
                  return;
               end if;
            end;

            declare
               Parent : constant Q.Context_Identities.Result := Q.Associated_Context (Queue, Budget);
            begin
               if Parent.Kind /= R.Success then
                  Result := Reject (Queue_Context, Parent.Kind, Parent.Status);
                  return;
               end if;
               declare
                  Actual : constant Context_Identities.Result := Associated_Context (Owner, Budget);
               begin
                  if Actual.Kind /= R.Success then
                     Result := Reject (Image_Context, Actual.Kind, Actual.Status);
                     return;
                  elsif Actual.Value /= Parent.Value then
                     Result := Reject (Image_Context);
                     return;
                  end if;
               end;
            end;

            declare
               Origin : aliased constant Origin_Region := [X, Y, 0];
               Region : aliased constant Origin_Region := [Width, Height, 1];
               Code : constant CL.Int :=
                 (case Way is
                     when To_Image => CL.Enqueue_Write_Image
                       (Q.Borrow (Queue), Owner.ID, CL.True_Value, Origin (1)'Access, Region (1)'Access,
                        Row, 0, Data, 0, null, null),
                     when From_Image => CL.Enqueue_Read_Image
                       (Q.Borrow (Queue), Owner.ID, CL.True_Value, Origin (1)'Access, Region (1)'Access,
                        Row, 0, Data, 0, null, null));
            begin
               Result := (State => (if Code = CL.Success then Completed else Transfer_Failed),
                          Rejected_At => No_Rejection, Validation => (R.Success, No_Status),
                          Transfer_Status => (True, Code));
            end;
         end;
      end;
   end Transfer;

   procedure Write
     (Queue : Q.Command_Queue; Owner : Image; X, Y, Width, Height : D.Native_Size;
      Host : aliased in Byte_Array; Result : out Transfer_Result;
      Max_Transfer_Bytes : D.Native_Size := Default_Max_Transfer_Bytes; Budget : D.Limits := D.Default_Limits)
   is
   begin
      Transfer (To_Image, Queue, Owner, X, Y, Width, Height, Host'Length,
                (if Host'Length = 0 then System.Null_Address else Host (Host'First)'Address),
                Max_Transfer_Bytes, Budget, Result);
   end Write;

   procedure Read
     (Queue : Q.Command_Queue; Owner : Image; X, Y, Width, Height : D.Native_Size;
      Host : aliased in out Byte_Array; Result : out Transfer_Result;
      Max_Transfer_Bytes : D.Native_Size := Default_Max_Transfer_Bytes; Budget : D.Limits := D.Default_Limits)
   is
   begin
      Transfer (From_Image, Queue, Owner, X, Y, Width, Height, Host'Length,
                (if Host'Length = 0 then System.Null_Address else Host (Host'First)'Address),
                Max_Transfer_Bytes, Budget, Result);
   end Read;
end OpenCL.Images;
