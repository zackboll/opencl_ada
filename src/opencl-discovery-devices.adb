--  SPDX-License-Identifier: Apache-2.0

with OpenCL.Capabilities;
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

   function Boolean_Info (Item : Device; Selector : CL.Device_Info; Budget : Limits)
                          return Availability.Result is
      Value : constant Bool_Query.Output.Result := Get_Bool (Item, Selector, Budget);
   begin
      if Value.Kind /= R.Success then
         return Availability.Failed (Value.Kind, Value.Status);
      elsif Value.Value /= CL.False_Value and then Value.Value /= CL.True_Value then
         return (Kind => R.Inconsistent_Response, Status => <>);
      end if;
      return (Kind => R.Success, Status => Value.Status, Value => Value.Value = CL.True_Value);
   end Boolean_Info;

   function Available (Item : Device; Budget : Limits := Default_Limits)
                        return Availability.Result is (Boolean_Info (Item, CL.Device_Available, Budget));

   function Linker_Available (Item : Device; Budget : Limits := Default_Limits)
                               return Availability.Result is (Boolean_Info (Item, CL.Device_Linker_Available, Budget));

   function Compiler_Available (Item : Device; Budget : Limits := Default_Limits)
                                 return Availability.Result is (Boolean_Info (Item, CL.Device_Compiler_Available, Budget));

   package V renames Versions;
   package Cap renames Capabilities;
   use type V.Version_Source;
   use type CL.Version_Number;

   package Structured is new Cap.Discovery_Info
     (CL.Device_ID, CL.Null_Device, CL.Device_Info, CL.Get_Device_Info,
      CL.Device_Version, CL.Device_Extensions, CL.Device_Numeric_Version,
      CL.Device_Numeric_Version_KHR, CL.Device_Extensions_With_Version,
      CL.Device_Extensions_With_Version_KHR);

   function Runtime_Version (Item : Device; Budget : Limits := Default_Limits)
                             return V.Reports.Result is (Structured.Runtime (Item.ID, Budget));

   function Extension_Inventory (Item : Device; Budget : Limits := Default_Limits)
                                 return V.Inventory is (Structured.Extension_Inventory (Item.ID, Budget));

   No_Language : constant V.Reports.Result := (Kind => R.Success, Status => <>, Value => (Source => V.Unavailable));

   function Language_Text (Item : Device; Budget : Limits) return V.Reports.Result is
      Legacy : constant Strings.Result := Text (Item, CL.Device_OpenCL_C_Version, Budget);
   begin
      if Legacy.Kind /= R.Success then
         return V.Reports.Failed (Legacy.Kind, Legacy.Status);
      elsif Legacy.Length > 0 then
         return Cap.Parse_Version (Legacy.Value, "OpenCL C ");
      end if;
      --  The compiler flag covers both source and IL. It cannot decide
      --  whether an empty source-language version is contradictory.
      return No_Language;
   end Language_Text;

   function Core_Language_List (Item : Device; Budget : Limits; Legacy : V.Report)
                                return V.Inventory is
      Reply : constant V.Inventory := Structured.Read_Inventory
        (Item.ID, CL.Device_OpenCL_C_All_Versions, Budget, Cap.Language_Versions, V.Core_List);
   begin
      if Reply.Kind = R.Success and then
        (if Legacy.Source = V.Unavailable then Reply.Length /= 0
         else not (for some Entry_Item of Reply.Value =>
                     Cap.Same_Revision (Legacy, Entry_Item.Version.Version)))
      then
         return Cap.Failed (R.Inconsistent_Response);
      end if;
      return Reply;
   end Core_Language_List;

   function OpenCL_C_Versions (Item : Device; Budget : Limits := Default_Limits)
                               return V.Inventory is
      Runtime_Text : constant V.Reports.Result := Structured.Version_Text_Report (Item.ID, Budget);
   begin
      if Runtime_Text.Kind /= R.Success then
         return Cap.Failed (Runtime_Text.Kind, Runtime_Text.Status);
      elsif not Cap.At_Least (Runtime_Text.Value, 3, 0) then
         return Cap.Unavailable;
      end if;
      declare
         Legacy : constant V.Reports.Result := Language_Text (Item, Budget);
      begin
         return (if Legacy.Kind = R.Success then Core_Language_List (Item, Budget, Legacy.Value)
                 else Cap.Failed (Legacy.Kind, Legacy.Status));
      end;
   end OpenCL_C_Versions;

   function OpenCL_C_Features (Item : Device; Budget : Limits := Default_Limits)
                               return V.Inventory is
      Runtime_Text : constant V.Reports.Result := Structured.Version_Text_Report (Item.ID, Budget);
   begin
      if Runtime_Text.Kind /= R.Success then
         return Cap.Failed (Runtime_Text.Kind, Runtime_Text.Status);
      elsif not Cap.At_Least (Runtime_Text.Value, 3, 0) then
         return Cap.Unavailable;
      end if;
      return Structured.Read_Inventory
        (Item.ID, CL.Device_OpenCL_C_Features, Budget, Cap.Features, V.Core_List);
   end OpenCL_C_Features;

   function OpenCL_C_Version (Item : Device; Budget : Limits := Default_Limits)
                              return V.Reports.Result is
      Runtime_Text : constant V.Reports.Result := Structured.Version_Text_Report (Item.ID, Budget);
   begin
      if Runtime_Text.Kind /= R.Success then
         return Runtime_Text;
      end if;
      declare
         Has_Text : constant Boolean := Cap.At_Least (Runtime_Text.Value, 1, 1);
         Legacy : constant V.Reports.Result := (if Has_Text then Language_Text (Item, Budget) else No_Language);
      begin
         if Legacy.Kind /= R.Success then
            return Legacy;
         elsif Cap.At_Least (Runtime_Text.Value, 3, 0) then
            declare
               List : constant V.Inventory := Core_Language_List (Item, Budget, Legacy.Value);
            begin
               if List.Kind /= R.Success then
                  return V.Reports.Failed (List.Kind, List.Status);
               end if;
               for Entry_Item of List.Value loop
                  if Cap.Same_Revision (Legacy.Value, Entry_Item.Version.Version) then
                     return (Kind => R.Success, Status => <>, Value => Entry_Item.Version);
                  end if;
               end loop;
               return Legacy; --  An explicitly empty language list.
            end;
         end if;
         declare
            Advertised : constant Cap.Boolean_Result.Result :=
              Structured.Advertises_Extended_Versioning (Item.ID, Budget);
         begin
            if Advertised.Kind /= R.Success then
               return V.Reports.Failed (Advertised.Kind, Advertised.Status);
            elsif not Advertised.Value then
               return Legacy;
            end if;
            declare
               Numeric : constant Cap.Packed.Output.Result :=
                 Structured.Numeric (Item.ID, CL.Device_OpenCL_C_Numeric_Version_KHR, Budget);
            begin
               if Numeric.Kind /= R.Success then
                  return V.Reports.Failed (Numeric.Kind, Numeric.Status);
               elsif not Has_Text then
                  --  KHR extended versioning specifies 1.0 when the old query does not exist.
                  return Cap.Reconcile ((Source => V.Legacy_Text, Major => 1, Minor => 0), Numeric, V.KHR_Query);
               elsif Legacy.Value.Source = V.Unavailable then
                  return (if Numeric.Value = 0 then No_Language else V.Reports.Failed (R.Inconsistent_Response));
               end if;
               return Cap.Reconcile (Legacy.Value, Numeric, V.KHR_Query);
            end;
         end;
      end;
   end OpenCL_C_Version;

   function Parent (Item : Device; Budget : Limits := Default_Limits) return Lineages.Result is
      function Query (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
                      return CL.Int is
        (CL.Get_Device_Info (Item.ID, CL.Device_Parent_Device, Capacity, Data, Written));
   begin
      if Item.ID = CL.Null_Device then
         return Lineages.Failed (R.Invalid_Argument);
      end if;
      declare
         package Identity is new R.Scalars (CL.Device_ID);
         --  A device cannot be its own parent, so the queried identity also
         --  marks output storage the runtime did not write.
         function Not_Itself (Value : CL.Device_ID) return Boolean is (Value /= Item.ID);
         function Read is new Queries.Read_Fixed (CL.Device_ID, Item.ID, Not_Itself, Identity);
         Reply : constant Identity.Result := Read (Query'Access, Budget.Max_Information_Bytes);
      begin
         if Reply.Kind /= R.Success then
            return Lineages.Failed (Reply.Kind, Reply.Status);
         elsif Reply.Value = CL.Null_Device then
            return (Kind => R.Success, Status => <>, Value => (Is_Root => True));
         end if;
         return (Kind => R.Success, Status => <>,
                 Value => (Is_Root => False, Parent => Wrap (Reply.Value)));
      end;
   end Parent;

   function Max_Sub_Devices (Item : Device; Budget : Limits := Default_Limits) return Counts.Result is
     (Unsigned_Info (Item, CL.Device_Partition_Max_Sub_Devices, Budget));

   --  Fill storage that still holds this value was not written.
   Unwritten_Property : constant Partition_Property := Partition_Property'First;
   function Written_Property (Value : Partition_Property) return Boolean is
     (Value /= Unwritten_Property);
   function Get_Properties is new Queries.Read_Array
     (Partition_Property, Unwritten_Property, Partition_Property_List, Partition_Lists, Written_Property);

   function Property_Words (Item : Device; Selector : CL.Device_Info; Budget : Limits)
                            return Partition_Lists.Result
   is
      function Query (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
                      return CL.Int is (CL.Get_Device_Info (Item.ID, Selector, Capacity, Data, Written));
   begin
      if Item.ID = CL.Null_Device then
         return Partition_Lists.Failed (R.Invalid_Argument);
      end if;
      return Get_Properties
        (Query'Access, Budget.Max_Information_Bytes, Budget.Max_Attempts, Exact_Bytes => True);
   end Property_Words;

   No_Properties : constant Partition_Lists.Result :=
     (Kind => R.Success, Length => 0, Status => <>, Value => [1 .. 0 => 0]);

   function Partition_Properties (Item : Device; Budget : Limits := Default_Limits)
                                  return Partition_Lists.Result
   is
      Reply : constant Partition_Lists.Result :=
        Property_Words (Item, CL.Device_Partition_Properties, Budget);
   begin
      if Reply.Kind /= R.Success or else Reply.Length = 0 then
         return Reply;
      end if;
      declare
         Length : constant Natural :=
           (if Reply.Value (Reply.Length) = 0 then Reply.Length - 1 else Reply.Length);
      begin
         if (for some Index in 1 .. Length => Reply.Value (Index) = 0) then
            return Partition_Lists.Failed (R.Inconsistent_Response);
         end if;
         return (Kind => R.Success, Length => Length, Status => <>, Value => Reply.Value (1 .. Length));
      end;
   end Partition_Properties;

   function Partition_Affinity_Domains (Item : Device; Budget : Limits := Default_Limits)
                                        return Domains.Result
   is
      Value : constant Memory_Query.Output.Result :=
        Get_Memory (Item, CL.Device_Partition_Affinity_Domain, Budget);
   begin
      if Value.Kind /= R.Success then
         return Domains.Failed (Value.Kind, Value.Status);
      end if;
      return (Kind => R.Success, Status => Value.Status, Value => Affinity_Domain (Value.Value));
   end Partition_Affinity_Domains;

   --  Words is a nonempty list ending in zero.
   function Well_Formed (Words : Partition_Property_List) return Boolean is
      Last : constant Positive := Words'Last;
      Scheme : constant Partition_Property := Words (Words'First);
   begin
      if Scheme = Equally or else Scheme = By_Affinity_Domain then
         return Words'Length = 3 and then Words (2) > 0;
      elsif Scheme = By_Counts then
         --  Scheme, at least one positive count, the list end and, when the
         --  runtime repeats it, the property-list terminator.
         declare
            Ending : constant Positive := (if Words (Last - 1) = 0 then Last - 1 else Last);
         begin
            return Ending >= 3 and then (for all Index in 2 .. Ending - 1 => Words (Index) > 0);
         end;
      end if;
      return Scheme /= 0;
   end Well_Formed;

   function Partition_Type (Item : Device; Budget : Limits := Default_Limits)
                            return Partition_Lists.Result
   is
      Reply : constant Partition_Lists.Result := Property_Words (Item, CL.Device_Partition_Type, Budget);
   begin
      if Reply.Kind /= R.Success or else Reply.Length = 0 then
         return Reply;
      elsif Reply.Length = 1 and then Reply.Value (1) = 0 then
         return No_Properties;
      elsif Reply.Length < 2 or else Reply.Value (Reply.Length) /= 0
        or else not Well_Formed (Reply.Value)
      then
         return Partition_Lists.Failed (R.Inconsistent_Response);
      end if;
      return Reply;
   end Partition_Type;

   function Reference_Count (Item : Device; Budget : Limits := Default_Limits) return Counts.Result is
      Reply : constant Counts.Result := Unsigned_Info (Item, CL.Device_Reference_Count, Budget);
      use type Count;
   begin
      if Reply.Kind = R.Success and then Reply.Value = 0 then
         return Counts.Failed (R.Inconsistent_Response);
      end if;
      return Reply;
   end Reference_Count;
end OpenCL.Discovery.Devices;