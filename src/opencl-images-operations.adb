--  SPDX-License-Identifier: Apache-2.0

with System;

package body OpenCL.Images.Operations is
   package CL renames Raw;
   package D renames Discovery;
   package Q renames Command_Queues;
   package R renames Results;
   use type CL.Channel_Type, CL.Context, CL.Int, CL.Mem, CL.Size_T, D.Byte_Count, R.Outcome_Kind;

   pragma Compile_Time_Error (CL.Size_T'Size > D.Byte_Count'Size, "size_t exceeds the Ada byte count");

   --  Native origin and region: three contiguous size_t values.
   type Geometry is array (1 .. 3) of aliased CL.Size_T with Convention => C;

   type Color_Class is (Unsigned_Components, Float_Components);

   Validated : constant Command_Result :=
     (State => Not_Enqueued, Rejected_At => No_Rejection,
      Validation => (Kind => R.Success, Status => <>), others => <>);

   function Reject
     (Step : Command_Step; Kind : R.Failure_Kind := R.Invalid_Argument;
      Status : R.Runtime_Status := (Present => False)) return Command_Result is
     ((State => Not_Enqueued, Rejected_At => Step, Validation => (Kind, Status), others => <>));

   --  The native format must be managed and the native element size must equal
   --  the reviewed one before any byte arithmetic uses it.
   procedure Examine
     (Owner : Image; Format_Step, Element_Step : Command_Step; Budget : D.Limits;
      Native : out Image_Format; Element : out D.Native_Size; Result : out Command_Result)
   is
      Queried : constant Formats.Result := Format (Owner, Budget);
   begin
      Native := (Order => 0, Data_Type => 0);
      Element := 0;
      if Queried.Kind /= R.Success then
         Result := Reject (Format_Step, Queried.Kind, Queried.Status);
         return;
      end if;
      Native := Queried.Value;
      Element := Managed_Element_Size (Native);
      if Element = 0 then
         Result := Reject (Unsupported_Format);
         return;
      end if;
      declare
         Actual : constant Sizes.Result := Element_Size (Owner, Budget);
      begin
         if Actual.Kind /= R.Success then
            Result := Reject (Element_Step, Actual.Kind, Actual.Status);
         elsif Actual.Value /= Element then
            Result := Reject (Element_Step, R.Inconsistent_Response);
         else
            Result := Validated;
         end if;
      end;
   end Examine;

   --  Width * Height * Element, checked by division before each product.
   --  Width, Height and Element are positive.
   procedure Footprint
     (Width, Height, Element : CL.Size_T; Maximum : D.Native_Size; Bytes : out CL.Size_T;
      Result : out Command_Result) is
   begin
      Bytes := 0;
      if Width > CL.Size_T'Last / Element or else Height > CL.Size_T'Last / (Width * Element) then
         Result := Reject (Byte_Count, R.Resource_Limit);
      elsif Width * Element * Height > Maximum then
         Result := Reject (Transfer_Limit, R.Resource_Limit);
      else
         Bytes := Width * Element * Height;
         Result := Validated;
      end if;
   end Footprint;

   --  Subtraction-based: no origin plus extent is formed.
   function Check_Region
     (Owner : Image; X, Y, Columns, Rows : CL.Size_T; Step : Command_Step; Budget : D.Limits)
      return Command_Result
   is
      Image_W : constant Sizes.Result := Width (Owner, Budget);
   begin
      if Image_W.Kind /= R.Success then
         return Reject (Step, Image_W.Kind, Image_W.Status);
      end if;
      declare
         Image_H : constant Sizes.Result := Height (Owner, Budget);
      begin
         if Image_H.Kind /= R.Success then
            return Reject (Step, Image_H.Kind, Image_H.Status);
         elsif X > Image_W.Value or else Columns > Image_W.Value - X
           or else Y > Image_H.Value or else Rows > Image_H.Value - Y
         then
            return Reject (Step);
         end if;
         return Validated;
      end;
   end Check_Region;

   function Check_Bytes
     (Owner : Buffers.Buffer; Offset : D.Byte_Count; Bytes : CL.Size_T; Step : Command_Step;
      Budget : D.Limits) return Command_Result
   is
      Extent : constant Buffers.Sizes.Result := Buffers.Size (Owner, Budget);
   begin
      if Extent.Kind /= R.Success then
         return Reject (Step, Extent.Kind, Extent.Status);
      elsif Offset > D.Byte_Count (Extent.Value)
        or else D.Byte_Count (Bytes) > D.Byte_Count (Extent.Value) - Offset
      then
         return Reject (Step);
      end if;
      return Validated;
   end Check_Bytes;

   --  Two equal-sized rectangles intersect only if both axis distances are
   --  smaller than the extent. Differences cannot wrap.
   function Overlaps (X1, Y1, X2, Y2, Columns, Rows : CL.Size_T) return Boolean is
     ((if X1 <= X2 then X2 - X1 < Columns else X1 - X2 < Columns)
      and then (if Y1 <= Y2 then Y2 - Y1 < Rows else Y1 - Y2 < Rows));

   function Image_Context
     (Owner : Image; Expected : CL.Context; Step : Command_Step; Budget : D.Limits) return Command_Result
   is
      Actual : constant Context_Identities.Result := Associated_Context (Owner, Budget);
   begin
      if Actual.Kind /= R.Success then
         return Reject (Step, Actual.Kind, Actual.Status);
      elsif Actual.Value /= Expected then
         return Reject (Step);
      end if;
      return Validated;
   end Image_Context;

   function Buffer_Context
     (Owner : Buffers.Buffer; Expected : CL.Context; Step : Command_Step; Budget : D.Limits)
      return Command_Result
   is
      Actual : constant Buffers.Context_Identities.Result := Buffers.Associated_Context (Owner, Budget);
   begin
      if Actual.Kind /= R.Success then
         return Reject (Step, Actual.Kind, Actual.Status);
      elsif Actual.Value /= Expected then
         return Reject (Step);
      end if;
      return Validated;
   end Buffer_Context;

   --  Record an enqueue status; synchronize only an accepted command.
   procedure Complete (Queue : Q.Command_Queue; Code : CL.Int; Result : in out Command_Result) is
   begin
      Result.Enqueue_Status := (True, Code);
      if Code /= CL.Success then
         Result.State := Enqueue_Failed;
         return;
      end if;
      declare
         Completion : constant CL.Int := CL.Finish (Q.Borrow (Queue));
      begin
         Result.Finish_Status := (True, Completion);
         Result.State := (if Completion = CL.Success then Completed else Completion_Unknown);
      end;
   end Complete;

   procedure Copy
     (Queue : Q.Command_Queue; Source, Destination : Image;
      Source_X, Source_Y, Destination_X, Destination_Y, Width, Height : D.Native_Size;
      Result : out Command_Result;
      Max_Transfer_Bytes : D.Native_Size := Default_Max_Transfer_Bytes;
      Budget : D.Limits := D.Default_Limits)
   is
      From_Format, To_Format : Image_Format;
      From_Element, To_Element : D.Native_Size;
      Bytes : CL.Size_T;
   begin
      if not Q.Is_Open (Queue) or else not Is_Open (Source) or else not Is_Open (Destination) then
         Result := Reject (Owners);
         return;
      elsif Width = 0 or else Height = 0 then
         Result := Reject (Empty_Region);
         return;
      end if;

      Examine (Source, Source_Format, Source_Element_Size, Budget, From_Format, From_Element, Result);
      if Result.Validation.Kind /= R.Success then
         return;
      end if;
      Examine (Destination, Destination_Format, Destination_Element_Size, Budget, To_Format, To_Element,
               Result);
      if Result.Validation.Kind /= R.Success then
         return;
      elsif From_Format /= To_Format then
         Result := Reject (Format_Mismatch);
         return;
      end if;

      Footprint (Width, Height, From_Element, Max_Transfer_Bytes, Bytes, Result);
      if Result.Validation.Kind = R.Success then
         Result := Check_Region (Source, Source_X, Source_Y, Width, Height, Source_Range, Budget);
      end if;
      if Result.Validation.Kind = R.Success then
         Result := Check_Region
           (Destination, Destination_X, Destination_Y, Width, Height, Destination_Range, Budget);
      end if;
      if Result.Validation.Kind /= R.Success then
         return;
      elsif Source.ID = Destination.ID
        and then Overlaps (Source_X, Source_Y, Destination_X, Destination_Y, Width, Height)
      then
         Result := Reject (Overlap);
         return;
      end if;

      declare
         Parent : constant Q.Context_Identities.Result := Q.Associated_Context (Queue, Budget);
      begin
         if Parent.Kind /= R.Success then
            Result := Reject (Queue_Context, Parent.Kind, Parent.Status);
            return;
         end if;
         Result := Image_Context (Source, Parent.Value, Source_Context, Budget);
         if Result.Validation.Kind = R.Success then
            Result := Image_Context (Destination, Parent.Value, Destination_Context, Budget);
         end if;
      end;

      if Result.Validation.Kind = R.Success then
         declare
            From   : aliased constant Geometry := [Source_X, Source_Y, 0];
            To     : aliased constant Geometry := [Destination_X, Destination_Y, 0];
            Region : aliased constant Geometry := [Width, Height, 1];
         begin
            Complete (Queue, CL.Enqueue_Copy_Image
                        (Q.Borrow (Queue), Source.ID, Destination.ID, From (1)'Access, To (1)'Access,
                         Region (1)'Access, 0, null, null),
                      Result);
         end;
      end if;
   end Copy;

   --  Color addresses four 32-bit components that live until return.
   procedure Fill_Region
     (Queue : Q.Command_Queue; Owner : Image; Color : System.Address; Class : Color_Class;
      X, Y, Width, Height : D.Native_Size; Result : out Command_Result;
      Max_Transfer_Bytes : D.Native_Size; Budget : D.Limits)
   is
      Native : Image_Format;
      Element : D.Native_Size;
      Bytes : CL.Size_T;
   begin
      if not Q.Is_Open (Queue) or else not Is_Open (Owner) then
         Result := Reject (Owners);
         return;
      elsif Width = 0 or else Height = 0 then
         Result := Reject (Empty_Region);
         return;
      end if;

      Examine (Owner, Destination_Format, Destination_Element_Size, Budget, Native, Element, Result);
      if Result.Validation.Kind /= R.Success then
         return;
      --  Of the managed data types only UNSIGNED_INT8 is an unnormalized
      --  integer; UNORM_INT8 and FLOAT take a floating-point color.
      elsif Class /= (if Native.Data_Type = CL.Unsigned_Int8 then Unsigned_Components else Float_Components)
      then
         Result := Reject (Color_Mismatch);
         return;
      end if;

      Footprint (Width, Height, Element, Max_Transfer_Bytes, Bytes, Result);
      if Result.Validation.Kind = R.Success then
         Result := Check_Region (Owner, X, Y, Width, Height, Destination_Range, Budget);
      end if;
      if Result.Validation.Kind /= R.Success then
         return;
      end if;

      declare
         Parent : constant Q.Context_Identities.Result := Q.Associated_Context (Queue, Budget);
      begin
         if Parent.Kind /= R.Success then
            Result := Reject (Queue_Context, Parent.Kind, Parent.Status);
            return;
         end if;
         Result := Image_Context (Owner, Parent.Value, Destination_Context, Budget);
      end;

      if Result.Validation.Kind = R.Success then
         declare
            Origin : aliased constant Geometry := [X, Y, 0];
            Region : aliased constant Geometry := [Width, Height, 1];
         begin
            Complete (Queue, CL.Enqueue_Fill_Image
                        (Q.Borrow (Queue), Owner.ID, Color, Origin (1)'Access, Region (1)'Access,
                         0, null, null),
                      Result);
         end;
      end if;
   end Fill_Region;

   procedure Fill
     (Queue : Q.Command_Queue; Owner : Image; Color : Unsigned_Color;
      X, Y, Width, Height : D.Native_Size; Result : out Command_Result;
      Max_Transfer_Bytes : D.Native_Size := Default_Max_Transfer_Bytes;
      Budget : D.Limits := D.Default_Limits)
   is
      Native : aliased constant Unsigned_Color := Color;
   begin
      Fill_Region (Queue, Owner, Native'Address, Unsigned_Components, X, Y, Width, Height, Result,
                   Max_Transfer_Bytes, Budget);
   end Fill;

   procedure Fill
     (Queue : Q.Command_Queue; Owner : Image; Color : Float_Color;
      X, Y, Width, Height : D.Native_Size; Result : out Command_Result;
      Max_Transfer_Bytes : D.Native_Size := Default_Max_Transfer_Bytes;
      Budget : D.Limits := D.Default_Limits)
   is
      Native : aliased constant Float_Color := Color;
   begin
      Fill_Region (Queue, Owner, Native'Address, Float_Components, X, Y, Width, Height, Result,
                   Max_Transfer_Bytes, Budget);
   end Fill;

   procedure Copy_To_Buffer
     (Queue : Q.Command_Queue; Source : Image; Destination : Buffers.Buffer;
      X, Y, Width, Height : D.Native_Size; Destination_Offset : D.Byte_Count;
      Result : out Command_Result;
      Max_Transfer_Bytes : D.Native_Size := Default_Max_Transfer_Bytes;
      Budget : D.Limits := D.Default_Limits)
   is
      Native : Image_Format;
      Element : D.Native_Size;
      Bytes : CL.Size_T;
   begin
      if not Q.Is_Open (Queue) or else not Is_Open (Source) or else not Buffers.Is_Open (Destination) then
         Result := Reject (Owners);
         return;
      elsif Width = 0 or else Height = 0 then
         Result := Reject (Empty_Region);
         return;
      end if;

      Examine (Source, Source_Format, Source_Element_Size, Budget, Native, Element, Result);
      if Result.Validation.Kind = R.Success then
         Footprint (Width, Height, Element, Max_Transfer_Bytes, Bytes, Result);
      end if;
      if Result.Validation.Kind = R.Success then
         Result := Check_Region (Source, X, Y, Width, Height, Source_Range, Budget);
      end if;
      if Result.Validation.Kind = R.Success then
         Result := Check_Bytes (Destination, Destination_Offset, Bytes, Destination_Range, Budget);
      end if;
      if Result.Validation.Kind /= R.Success then
         return;
      end if;

      declare
         Parent : constant Q.Context_Identities.Result := Q.Associated_Context (Queue, Budget);
      begin
         if Parent.Kind /= R.Success then
            Result := Reject (Queue_Context, Parent.Kind, Parent.Status);
            return;
         end if;
         Result := Image_Context (Source, Parent.Value, Source_Context, Budget);
         if Result.Validation.Kind = R.Success then
            Result := Buffer_Context (Destination, Parent.Value, Destination_Context, Budget);
         end if;
      end;

      if Result.Validation.Kind = R.Success then
         declare
            Origin : aliased constant Geometry := [X, Y, 0];
            Region : aliased constant Geometry := [Width, Height, 1];
         begin
            --  The offset lies within the native size_t buffer size.
            Complete (Queue, CL.Enqueue_Copy_Image_To_Buffer
                        (Q.Borrow (Queue), Source.ID, Buffers.Borrow (Destination), Origin (1)'Access,
                         Region (1)'Access, CL.Size_T (Destination_Offset), 0, null, null),
                      Result);
         end;
      end if;
   end Copy_To_Buffer;

   procedure Copy_From_Buffer
     (Queue : Q.Command_Queue; Source : Buffers.Buffer; Destination : Image;
      Source_Offset : D.Byte_Count; X, Y, Width, Height : D.Native_Size;
      Result : out Command_Result;
      Max_Transfer_Bytes : D.Native_Size := Default_Max_Transfer_Bytes;
      Budget : D.Limits := D.Default_Limits)
   is
      Native : Image_Format;
      Element : D.Native_Size;
      Bytes : CL.Size_T;
   begin
      if not Q.Is_Open (Queue) or else not Buffers.Is_Open (Source) or else not Is_Open (Destination) then
         Result := Reject (Owners);
         return;
      elsif Width = 0 or else Height = 0 then
         Result := Reject (Empty_Region);
         return;
      end if;

      Examine (Destination, Destination_Format, Destination_Element_Size, Budget, Native, Element, Result);
      if Result.Validation.Kind = R.Success then
         Footprint (Width, Height, Element, Max_Transfer_Bytes, Bytes, Result);
      end if;
      if Result.Validation.Kind = R.Success then
         Result := Check_Bytes (Source, Source_Offset, Bytes, Source_Range, Budget);
      end if;
      if Result.Validation.Kind = R.Success then
         Result := Check_Region (Destination, X, Y, Width, Height, Destination_Range, Budget);
      end if;
      if Result.Validation.Kind /= R.Success then
         return;
      end if;

      declare
         Parent : constant Q.Context_Identities.Result := Q.Associated_Context (Queue, Budget);
      begin
         if Parent.Kind /= R.Success then
            Result := Reject (Queue_Context, Parent.Kind, Parent.Status);
            return;
         end if;
         Result := Buffer_Context (Source, Parent.Value, Source_Context, Budget);
         if Result.Validation.Kind = R.Success then
            Result := Image_Context (Destination, Parent.Value, Destination_Context, Budget);
         end if;
      end;

      if Result.Validation.Kind = R.Success then
         declare
            Origin : aliased constant Geometry := [X, Y, 0];
            Region : aliased constant Geometry := [Width, Height, 1];
         begin
            Complete (Queue, CL.Enqueue_Copy_Buffer_To_Image
                        (Q.Borrow (Queue), Buffers.Borrow (Source), Destination.ID,
                         CL.Size_T (Source_Offset), Origin (1)'Access, Region (1)'Access, 0, null, null),
                      Result);
         end;
      end if;
   end Copy_From_Buffer;
end OpenCL.Images.Operations;
