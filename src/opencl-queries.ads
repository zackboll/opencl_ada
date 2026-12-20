--  SPDX-License-Identifier: Apache-2.0

with Ada.Finalization;
with Interfaces.C;
with OpenCL.Raw;
with OpenCL.Results;
with System;

private package OpenCL.Queries is
   --  Shared implementation of the OpenCL size/address/size-ret protocol.
   package CL renames Raw;
   package R renames Results;

   generic
      type Buffer (<>) is limited private;
   package Scratch is
      type Pointer is access Buffer;
      type Owner is new Ada.Finalization.Limited_Controlled with record
         Data : Pointer;
      end record;
      overriding procedure Finalize (Object : in out Owner);
   end Scratch;

   generic
      type Value_Type is private;
      Initial : Value_Type;
      with function Valid (Value : Value_Type) return Boolean;
      with package Output is new R.Scalars (Value_Type);
   function Read_Fixed
     (Call : not null access function
        (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
         return CL.Int;
      Maximum : Interfaces.C.size_t) return Output.Result;

   generic
      type Scalar is (<>);
   package Fixed is
      package Output is new R.Scalars (Scalar);
      function Read
        (Call : not null access function
           (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
            return CL.Int;
         Maximum : Interfaces.C.size_t) return Output.Result;
   end Fixed;

   package Strings renames R.Strings;
   function Read_String
     (Call : not null access function
        (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
         return CL.Int;
      Maximum : Interfaces.C.size_t; Attempts : Positive) return Strings.Result;

   package Dimensions is new R.Scalars (CL.UInt);

   generic
       type Element is private;
       Initial : Element;
      type Sequence is array (Positive range <>) of Element;
      with package Output is new R.Sequences (Element, Sequence);
      with function Is_Valid (Value : Element) return Boolean;
   function Read_Array
     (Call : not null access function
        (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
         return CL.Int;
      Maximum : Interfaces.C.size_t; Attempts : Positive;
       Shape : access function return Dimensions.Result := null;
       Max_Elements : Natural := Natural'Last;
       Exact_Bytes : Boolean := False) return Output.Result;
   --  Shape, when supplied, gives a second source for the element count.
   --  Exact_Bytes requires an explicit size and retries a successful short fill.

   generic
      type Handle is private;
      Null_Handle : Handle;
      Empty_Code  : CL.Int;
      Empty_Kind  : R.Failure_Kind;
      type Item is private;
      type Sequence is array (Positive range <>) of Item;
      with package Output is new R.Sequences (Item, Sequence);
      with function Wrap (Value : Handle) return Item;
   function Enumerate
     (Call : not null access function (Capacity : CL.UInt; Values : access Handle;
                                       Total : access CL.UInt) return CL.Int;
      Maximum : Natural; Attempts : Positive) return Output.Result;
end OpenCL.Queries;