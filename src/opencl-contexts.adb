--  SPDX-License-Identifier: Apache-2.0

with Interfaces;
with OpenCL.Discovery.Borrowing;
with OpenCL.Property_Lists;
with OpenCL.Queries;
with System;

package body OpenCL.Contexts is
   package CL renames Raw;
   package D renames Discovery;
   package DD renames D.Devices;
   package Views renames D.Borrowing;
   package R renames Results;
   use type CL.Context, CL.Context_Properties, CL.Device_ID, CL.Int, CL.Platform_ID,
            CL.Size_T, CL.UInt, DD.Device_Type, Interfaces.Unsigned_64, R.Outcome_Kind;

   package Properties is new Property_Lists.Storage (CL.Context_Properties);
   subtype Platform_List is Properties.Words (1 .. 3);
   Property_Bytes : constant CL.Size_T := 3 * CL.Size_T (Properties.Width);
   type Native_Devices is array (Positive range <>) of aliased CL.Device_ID with Convention => C;
   Device_Width : constant Positive := Native_Devices'Component_Size / System.Storage_Unit;

   function Count_Fits (Length : Interfaces.Unsigned_64) return Boolean is
     (Length <= Interfaces.Unsigned_64 (CL.UInt'Last));

   --  No OpenCL creation status uses this value. The ABI does not otherwise
   --  distinguish an untouched output from a runtime writing the sentinel.
   Unwritten : constant CL.Int := CL.Int'First;

   function Is_Open (Owner : Context) return Boolean is (Owner.ID /= CL.Null_Context);
   function Borrow (Owner : Context) return CL.Context is (Owner.ID);

   function Platform_Properties (Item : D.Platform) return Platform_List is
     ([CL.Context_Platform, CL.Context_Properties (Property_Lists.Platform_Word (Views.Borrow (Item))), 0]);

   procedure Complete_Creation
     (Owner : in out Context; On_Platform : D.Platform; ID : CL.Context; Code : CL.Int;
      Result : out R.Outcome)
   is
   begin
      if Code = Unwritten then
         Result := (Kind => R.Inconsistent_Response, Status => <>);
      elsif (ID = CL.Null_Context) = (Code = CL.Success) then
         --  An error with a non-null handle does not establish transfer of
         --  ownership. Do not try to release that handle.
         Result := (Kind => R.Inconsistent_Response, Status => (True, Code));
      elsif Code = CL.Success then
         Owner.Platform := On_Platform;
         Owner.ID := ID;
         Result := (Kind => R.Success, Status => <>);
      elsif Code = CL.Device_Not_Found then
         Result := (Kind => R.No_Matching_Devices, Status => (True, Code));
      else
         Result := (Kind => R.Runtime_Failure, Status => (True, Code));
      end if;
   end Complete_Creation;

   procedure Create
     (Owner : in out Context; On_Platform : D.Platform; Devices : DD.Device_List;
      Result : out R.Outcome; Budget : D.Limits := D.Default_Limits)
   is
      Length : constant Natural := Devices'Length;
   begin
      if Is_Open (Owner) or else Views.Borrow (On_Platform) = CL.Null_Platform or else Length = 0 then
         Result := (Kind => R.Invalid_Argument, Status => <>);
         return;
      elsif Length > Natural'Min (Budget.Max_Devices, Natural'Last / Device_Width)
        or else not Count_Fits (Interfaces.Unsigned_64 (Length))
        or else Budget.Max_Information_Bytes < Property_Bytes
        or else CL.Size_T (Length) > (Budget.Max_Information_Bytes - Property_Bytes) / CL.Size_T (Device_Width)
      then
         Result := (Kind => R.Resource_Limit, Status => <>);
         return;
      end if;
      if Native_Devices'Component_Size /= CL.Device_ID'Object_Size or else
        Native_Devices'Component_Size mod System.Storage_Unit /= 0
      then
         Result := (Kind => R.Inconsistent_Response, Status => <>);
         return;
      end if;
      for Item of Devices loop
         if Views.Borrow (Item) = CL.Null_Device then
            Result := (Kind => R.Invalid_Argument, Status => <>);
            return;
         end if;
      end loop;

      declare
         Props : aliased constant Platform_List := Platform_Properties (On_Platform);
         package Heap is new Queries.Scratch (Native_Devices);
         IDs : Heap.Owner;
         Code : aliased CL.Int := Unwritten;
         ID : CL.Context;
      begin
         IDs.Data := new Native_Devices'[for Item of Devices => Views.Borrow (Item)];
         ID := CL.Create_Context (Props (1)'Access, CL.UInt (Length), IDs.Data (1)'Access,
                                  null, System.Null_Address, Code'Access);
         Complete_Creation (Owner, On_Platform, ID, Code, Result);
      end;
   exception
      when Storage_Error =>
         Result := (Kind => R.Resource_Limit, Status => <>);
   end Create;

   procedure Create
     (Owner : in out Context; On_Platform : D.Platform; Filter : DD.Device_Type;
      Result : out R.Outcome; Budget : D.Limits := D.Default_Limits)
   is
      Known : constant DD.Device_Type := DD.Default_Device or DD.CPU or DD.GPU or DD.Accelerator or DD.Custom;
   begin
      if Is_Open (Owner) or else Views.Borrow (On_Platform) = CL.Null_Platform or else Filter = 0
        or else (Filter /= DD.All_Types and then (Filter and not Known) /= 0)
      then
         Result := (Kind => R.Invalid_Argument, Status => <>);
      elsif Budget.Max_Information_Bytes < Property_Bytes then
         Result := (Kind => R.Resource_Limit, Status => <>);
      else
         declare
            Props : aliased constant Platform_List := Platform_Properties (On_Platform);
            Code : aliased CL.Int := Unwritten;
            ID : constant CL.Context := CL.Create_Context_From_Type
              (Props (1)'Access, CL.Device_Type (Filter), null, System.Null_Address, Code'Access);
         begin
            Complete_Creation (Owner, On_Platform, ID, Code, Result);
         end;
      end if;
   end Create;

   procedure Close (Owner : in out Context; Result : out R.Outcome) is
   begin
      if Is_Open (Owner) then
         declare
            Code : constant CL.Int := CL.Release_Context (Owner.ID);
         begin
            if Code /= CL.Success then
               Result := (Kind => R.Runtime_Failure, Status => (True, Code));
               return;
            end if;
            Owner.ID := CL.Null_Context;
         end;
      end if;
      Result := (Kind => R.Success, Status => <>);
   end Close;

   overriding procedure Finalize (Owner : in out Context) is
      Ignored : R.Outcome;
   begin
      Close (Owner, Ignored);
   exception
      when others => null;
   end Finalize;

   package UInt_Query is new Queries.Fixed (CL.UInt);

   function Scalar (Owner : Context; Selector : CL.Context_Info; Budget : D.Limits)
                    return UInt_Query.Output.Result
   is
      function Query (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
                      return CL.Int is (CL.Get_Context_Info (Owner.ID, Selector, Capacity, Data, Written));
   begin
      if not Is_Open (Owner) then
         return UInt_Query.Output.Failed (R.Invalid_Argument);
      end if;
      return UInt_Query.Read (Query'Access, Budget.Max_Information_Bytes);
   end Scalar;

   function Observe (Owner : Context; Selector : CL.Context_Info; Budget : D.Limits) return Counts.Result is
      Value : constant UInt_Query.Output.Result := Scalar (Owner, Selector, Budget);
   begin
      if Value.Kind /= R.Success then
         return Counts.Failed (Value.Kind, Value.Status);
      elsif Value.Value = 0 then
         return Counts.Failed (R.Inconsistent_Response);
      end if;
      return (Kind => R.Success, Status => <>, Value => D.Count (Value.Value));
   end Observe;

   function Reference_Count (Owner : Context; Budget : D.Limits := D.Default_Limits) return Counts.Result is
     (Observe (Owner, CL.Context_Reference_Count, Budget));

   function Number_Of_Devices (Owner : Context; Budget : D.Limits := D.Default_Limits) return Counts.Result is
     (Observe (Owner, CL.Context_Num_Devices, Budget));

   type Device_IDs is array (Positive range <>) of CL.Device_ID;
   package Native_Lists is new R.Sequences (CL.Device_ID, Device_IDs);
   function Live_ID (ID : CL.Device_ID) return Boolean is (ID /= CL.Null_Device);
   function Read_Devices is new Queries.Read_Array
     (CL.Device_ID, CL.Null_Device, Device_IDs, Native_Lists, Live_ID);

   function Associated_Devices (Owner : Context; Budget : D.Limits := D.Default_Limits) return DD.Lists.Result is
      function Query (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
                      return CL.Int is (CL.Get_Context_Info (Owner.ID, CL.Context_Devices, Capacity, Data, Written));
      function Shape return Queries.Dimensions.Result is
         Count : constant UInt_Query.Output.Result := Scalar (Owner, CL.Context_Num_Devices, Budget);
      begin
         if Count.Kind /= R.Success then
            return Queries.Dimensions.Failed (Count.Kind, Count.Status);
         elsif Count.Value = 0 then
            return Queries.Dimensions.Failed (R.Inconsistent_Response);
         end if;
         return (Kind => R.Success, Status => <>, Value => Count.Value);
      end Shape;
      Value : constant Native_Lists.Result := Read_Devices
        (Query'Access, Budget.Max_Information_Bytes, Budget.Max_Attempts, Shape'Access, Budget.Max_Devices);
   begin
      if Value.Kind /= R.Success then
         return DD.Lists.Failed (Value.Kind, Value.Status);
      end if;
      return (Kind => R.Success, Length => Value.Length, Status => <>,
              Value => [for ID of Value.Value => Views.View (ID)]);
   exception
      when Storage_Error =>
         return DD.Lists.Failed (R.Resource_Limit);
   end Associated_Devices;

   type Property_Words is array (Positive range <>) of CL.Context_Properties;
   package Native_Properties is new R.Sequences (CL.Context_Properties, Property_Words);
   function Any_Word (Value : CL.Context_Properties) return Boolean is (Value'Valid);
   function Read_Properties is new Queries.Read_Array
     (CL.Context_Properties, CL.Context_Properties'First, Property_Words, Native_Properties, Any_Word);

   function Platform_Property (Owner : Context; Budget : D.Limits := D.Default_Limits) return Platforms.Result is
      function Query (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
                      return CL.Int is (CL.Get_Context_Info (Owner.ID, CL.Context_Properties_Info,
                                                            Capacity, Data, Written));
   begin
      if not Is_Open (Owner) then
         return Platforms.Failed (R.Invalid_Argument);
      end if;
      declare
         Value : constant Native_Properties.Result := Read_Properties
           (Query'Access, Budget.Max_Information_Bytes, Budget.Max_Attempts);
         Expected : constant Platform_List := Platform_Properties (Owner.Platform);
      begin
         if Value.Kind /= R.Success then
            return Platforms.Failed (Value.Kind, Value.Status);
         elsif Value.Value /= Property_Words (Expected) then
            return Platforms.Failed (R.Inconsistent_Response);
         end if;
         return (Kind => R.Success, Status => <>, Value => Owner.Platform);
      end;
   end Platform_Property;
end OpenCL.Contexts;