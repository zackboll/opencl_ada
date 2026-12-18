--  SPDX-License-Identifier: Apache-2.0

with OpenCL.Queries;
with System;

package body OpenCL.Discovery.Devices is
   package CL renames Raw;
   package R renames Results;
   use type CL.Device_ID, CL.Platform_ID, CL.Bool, CL.UInt, Native_Size, R.Outcome_Kind;

   function Wrap (Value : CL.Device_ID) return Device is ((ID => Value));

   function Get_List is new Queries.Enumerate
     (CL.Device_ID, CL.Null_Device, CL.Device_Not_Found, R.No_Matching_Devices,
      Device, Device_List, Lists, Wrap);

   function Enumerate
     (On_Platform : Platform; Filter : Device_Type := All_Types;
      Budget : Limits := Default_Limits) return Lists.Result
   is
      Known : constant Device_Type := Default_Device or CPU or GPU or Accelerator or Custom;
      function Query (Capacity : CL.UInt; Values : access CL.Device_ID;
                      Total : access CL.UInt) return CL.Int is
        (CL.Get_Device_IDs (On_Platform.ID, CL.Device_Type (Filter), Capacity, Values, Total));
   begin
      if On_Platform.ID = CL.Null_Platform or else Filter = 0
        or else (Filter /= All_Types and then (Filter and not Known) /= 0)
      then
         return (Kind => R.Invalid_Argument, Length => 0, Status => <>);
      end if;
      return Get_List (Query'Access, Budget.Max_Devices, Budget.Max_Attempts);
   end Enumerate;

   function Text (Item : Device; Selector : CL.Device_Info; Budget : Limits)
                  return Strings.Result
   is
      function Query (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
                      return CL.Int is (CL.Get_Device_Info (Item.ID, Selector, Capacity, Data, Written));
   begin
      if Item.ID = CL.Null_Device then
         return (Kind => R.Invalid_Argument, Length => 0, Status => <>);
      end if;
      return Queries.Read_String (Query'Access, Budget.Max_Information_Bytes, Budget.Max_Attempts);
   end Text;

   function Name (Item : Device; Budget : Limits := Default_Limits)
                  return Strings.Result is (Text (Item, CL.Device_Name, Budget));
   function Vendor (Item : Device; Budget : Limits := Default_Limits)
                    return Strings.Result is (Text (Item, CL.Device_Vendor, Budget));
   function Driver_Version (Item : Device; Budget : Limits := Default_Limits)
                            return Strings.Result is (Text (Item, CL.Driver_Version, Budget));
   function Version (Item : Device; Budget : Limits := Default_Limits)
                     return Strings.Result is (Text (Item, CL.Device_Version, Budget));
   function Profile (Item : Device; Budget : Limits := Default_Limits)
                     return Strings.Result is (Text (Item, CL.Device_Profile, Budget));
   function Extensions (Item : Device; Budget : Limits := Default_Limits)
                        return Strings.Result is (Text (Item, CL.Device_Extensions, Budget));

   generic
      type Scalar is (<>);
      with package Reader is new Queries.Fixed (Scalar);
   function Fixed (Item : Device; Selector : CL.Device_Info; Budget : Limits)
                   return Reader.Output.Result;

   function Fixed (Item : Device; Selector : CL.Device_Info; Budget : Limits)
                   return Reader.Output.Result
   is
      function Query (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
                      return CL.Int is (CL.Get_Device_Info (Item.ID, Selector, Capacity, Data, Written));
   begin
      if Item.ID = CL.Null_Device then
         return (Kind => R.Invalid_Argument, Status => <>);
      end if;
      return Reader.Read (Query'Access, Budget.Max_Information_Bytes);
   end Fixed;

   package Type_Query is new Queries.Fixed (CL.Device_Type);
   package UInt_Query is new Queries.Fixed (CL.UInt);
   package Size_Query is new Queries.Fixed (CL.Size_T);
   package Memory_Query is new Queries.Fixed (CL.ULong);
   package Bool_Query is new Queries.Fixed (CL.Bool);
   function Get_Type is new Fixed (CL.Device_Type, Type_Query);
   function Get_Count is new Fixed (CL.UInt, UInt_Query);
   function Get_Size is new Fixed (CL.Size_T, Size_Query);
   function Get_Memory is new Fixed (CL.ULong, Memory_Query);
   function Get_Bool is new Fixed (CL.Bool, Bool_Query);

   function Kind (Item : Device; Budget : Limits := Default_Limits) return Types.Result is
      Value : constant Type_Query.Output.Result := Get_Type (Item, CL.Device_Type_Info, Budget);
   begin
      if Value.Kind = R.Success then
         return (Kind => R.Success, Status => Value.Status, Value => Device_Type (Value.Value));
      end if;
      return Types.Failed (Value.Kind, Value.Status);
   end Kind;

   function Unsigned_Info (Item : Device; Selector : CL.Device_Info; Budget : Limits)
                           return Counts.Result is
      Value : constant UInt_Query.Output.Result := Get_Count (Item, Selector, Budget);
   begin
      if Value.Kind = R.Success then
         return (Kind => R.Success, Status => Value.Status, Value => Count (Value.Value));
      end if;
      return Counts.Failed (Value.Kind, Value.Status);
   end Unsigned_Info;

   function Vendor_ID (Item : Device; Budget : Limits := Default_Limits) return Counts.Result is
     (Unsigned_Info (Item, CL.Device_Vendor_ID, Budget));
   function Compute_Units (Item : Device; Budget : Limits := Default_Limits) return Counts.Result is
     (Unsigned_Info (Item, CL.Device_Max_Compute_Units, Budget));

   function Dimensions (Item : Device; Budget : Limits) return Queries.Dimensions.Result is
      Value : constant UInt_Query.Output.Result := Get_Count (Item, CL.Device_Max_Work_Item_Dimensions, Budget);
   begin
      if Value.Kind /= R.Success then
         return Queries.Dimensions.Failed (Value.Kind, Value.Status);
      elsif Value.Value = 0 then
         return (Kind => R.Inconsistent_Response, Status => <>);
      end if;
      return (Kind => R.Success, Status => Value.Status, Value => Value.Value);
   end Dimensions;

   function Max_Work_Item_Dimensions (Item : Device; Budget : Limits := Default_Limits)
                                      return Counts.Result is
      Value : constant Queries.Dimensions.Result := Dimensions (Item, Budget);
   begin
      if Value.Kind = R.Success then
         return (Kind => R.Success, Status => Value.Status, Value => Count (Value.Value));
      end if;
      return Counts.Failed (Value.Kind, Value.Status);
   end Max_Work_Item_Dimensions;

   function Max_Work_Group_Size (Item : Device; Budget : Limits := Default_Limits)
                                 return Sizes.Result is
      Value : constant Size_Query.Output.Result := Get_Size (Item, CL.Device_Max_Work_Group_Size, Budget);
   begin
      if Value.Kind = R.Success then
         return (Kind => R.Success, Status => Value.Status, Value => Native_Size (Value.Value));
      end if;
      return Sizes.Failed (Value.Kind, Value.Status);
   end Max_Work_Group_Size;

   function Positive_Size (Value : Native_Size) return Boolean is (Value > 0);
   function Get_Sizes is new Queries.Read_Array (Native_Size, 0, Work_Item_List, Work_Items, Positive_Size);

   function Max_Work_Item_Sizes (Item : Device; Budget : Limits := Default_Limits)
                                 return Work_Items.Result
   is
      function Query (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
                      return CL.Int is
        (CL.Get_Device_Info (Item.ID, CL.Device_Max_Work_Item_Sizes, Capacity, Data, Written));
      function Shape return Queries.Dimensions.Result is (Dimensions (Item, Budget));
   begin
      return Get_Sizes (Query'Access, Budget.Max_Information_Bytes, Budget.Max_Attempts, Shape'Access);
   end Max_Work_Item_Sizes;

   function Memory_Size (Item : Device; Selector : CL.Device_Info; Budget : Limits)
                         return Bytes.Result is
      Value : constant Memory_Query.Output.Result := Get_Memory (Item, Selector, Budget);
   begin
      if Value.Kind = R.Success then
         return (Kind => R.Success, Status => Value.Status, Value => Byte_Count (Value.Value));
      end if;
      return Bytes.Failed (Value.Kind, Value.Status);
   end Memory_Size;

   function Global_Memory_Size (Item : Device; Budget : Limits := Default_Limits)
                                return Bytes.Result is
     (Memory_Size (Item, CL.Device_Global_Mem_Size, Budget));

   function Local_Memory_Size (Item : Device; Budget : Limits := Default_Limits)
                               return Bytes.Result is
     (Memory_Size (Item, CL.Device_Local_Mem_Size, Budget));

   function Address_Bits (Item : Device; Budget : Limits := Default_Limits)
                          return Counts.Result is
      Reply : constant Counts.Result := Unsigned_Info (Item, CL.Device_Address_Bits, Budget);
   begin
      if Reply.Kind = R.Success and then Reply.Value not in 32 | 64 then
         return Counts.Failed (R.Inconsistent_Response);
      end if;
      return Reply;
   end Address_Bits;

   function Double_Precision (Item : Device; Budget : Limits := Default_Limits)
                               return Availability.Result is
      Value : constant Memory_Query.Output.Result := Get_Memory (Item, CL.Device_Double_FP_Config, Budget);
      use type CL.ULong;
   begin
      if Value.Kind /= R.Success then
         return Availability.Failed (Value.Kind, Value.Status);
      end if;
      return (Kind => R.Success, Status => Value.Status, Value => Value.Value /= 0);
   end Double_Precision;

   function Supports_Out_Of_Order (Item : Device; Budget : Limits := Default_Limits)
                                   return Availability.Result is
      Value : constant Memory_Query.Output.Result := Get_Memory (Item, CL.Device_Queue_Properties, Budget);
      use type CL.Command_Queue_Properties;
   begin
      if Value.Kind /= R.Success then
         return Availability.Failed (Value.Kind, Value.Status);
      end if;
      return (Kind => R.Success, Status => Value.Status,
              Value => (CL.Command_Queue_Properties (Value.Value) and CL.Queue_Out_Of_Order_Exec_Mode_Enable) /= 0);
   end Supports_Out_Of_Order;

   function Available (Item : Device; Budget : Limits := Default_Limits)
                       return Availability.Result is
      Value : constant Bool_Query.Output.Result := Get_Bool (Item, CL.Device_Available, Budget);
   begin
      if Value.Kind /= R.Success then
         return Availability.Failed (Value.Kind, Value.Status);
      elsif Value.Value /= CL.False_Value and then Value.Value /= CL.True_Value then
         return (Kind => R.Inconsistent_Response, Status => <>);
      end if;
      return (Kind => R.Success, Status => Value.Status, Value => Value.Value = CL.True_Value);
   end Available;
end OpenCL.Discovery.Devices;