--  SPDX-License-Identifier: Apache-2.0

with Interfaces;
with Interfaces.C;
with OpenCL.Discovery.Borrowing;
with OpenCL.Queries;
with System;

package body OpenCL.Programs is
   package C renames Interfaces.C;
   package CL renames Raw;
   package D renames Discovery;
   package DD renames D.Devices;
   package Views renames D.Borrowing;
   package R renames Results;
   use type CL.Program, CL.Context, CL.Device_ID, CL.Int, CL.Build_Status, CL.Size_T,
            D.Count, Interfaces.Unsigned_64, R.Outcome_Kind;

   type Native_Devices is array (Positive range <>) of aliased CL.Device_ID with Convention => C;
   Device_Width : constant Positive := Native_Devices'Component_Size / System.Storage_Unit;
   package Characters is new Queries.Scratch (C.char_array);
   package Device_Buffers is new Queries.Scratch (Native_Devices);

   function Contains_NUL (Value : String) return Boolean is
     (for some Byte of Value => Byte = ASCII.NUL);

   function Fits_Count (Length : Interfaces.Unsigned_64) return Boolean is
     (Length <= Interfaces.Unsigned_64 (CL.UInt'Last));

   function Fits_Native (Length, Maximum : Interfaces.Unsigned_64) return Boolean is
     (Length <= Maximum);

   function Fits (Length : Interfaces.Unsigned_64; Maximum : CL.Size_T; Extra : Natural := 0) return Boolean is
     (Length <= Interfaces.Unsigned_64 (Natural'Last - Extra) and then
        Fits_Native (Length + Interfaces.Unsigned_64 (Extra), Interfaces.Unsigned_64 (CL.Size_T'Last))
        and then CL.Size_T (Length) <= Maximum);

   procedure Copy (Value : String; Into : in out C.char_array) is
      Index : CL.Size_T := Into'First;
   begin
      for Byte of Value loop
         Into (Index) := C.To_C (Byte);
         Index := Index + 1;
      end loop;
   end Copy;

   function Is_Open (Owner : Program) return Boolean is (Owner.ID /= CL.Null_Program);
   function Borrow (Owner : Program) return CL.Program is (Owner.ID);

   procedure Create_From_Source
     (Owner : in out Program; On_Context : Contexts.Context; Source : String;
      Result : out R.Outcome; Max_Source_Bytes : D.Native_Size := Default_Max_Source_Bytes)
   is
      --  No defined creation status has the sentinel value.
      Unwritten : constant CL.Int := CL.Int'First;
   begin
      if Is_Open (Owner) or else not Contexts.Is_Open (On_Context) or else Source'Length = 0 then
         Result := (Kind => R.Invalid_Argument, Status => <>);
      elsif not Fits (Interfaces.Unsigned_64 (Source'Length), Max_Source_Bytes) then
         Result := (Kind => R.Resource_Limit, Status => <>);
      elsif Contains_NUL (Source) then
         Result := (Kind => R.Invalid_Argument, Status => <>);
      else
         declare
            Length : aliased constant CL.Size_T := CL.Size_T (Source'Length);
            Bytes : Characters.Owner;
            Slot : aliased CL.Source_Char_Pointer;
            Code : aliased CL.Int := Unwritten;
            ID : CL.Program;
         begin
            Bytes.Data := new C.char_array (0 .. Length - 1);
            Copy (Source, Bytes.Data.all);
            --  Slot designates the first byte of the local heap buffer. It
            --  is passed only to the native call, which copies the source.
            Slot := Bytes.Data (0)'Unchecked_Access;
            ID := CL.Create_Program_With_Source
              (On_Context => Contexts.Borrow (On_Context), Count => 1, Strings => Slot'Access,
               Lengths => Length'Access, Errcode_Ret => Code'Access);
            if Code = Unwritten then
               Result := (Kind => R.Inconsistent_Response, Status => <>);
            elsif (ID = CL.Null_Program) = (Code = CL.Success) then
               --  Contradictory results do not establish ownership.
               Result := (Kind => R.Inconsistent_Response, Status => (True, Code));
            elsif Code = CL.Success then
               Owner.ID := ID;
               Result := (Kind => R.Success, Status => <>);
            else
               Result := (Kind => R.Runtime_Failure, Status => (True, Code));
            end if;
         end;
      end if;
   exception
      when Storage_Error =>
         Result := (Kind => R.Resource_Limit, Status => <>);
   end Create_From_Source;

   procedure Close (Owner : in out Program; Result : out R.Outcome) is
   begin
      if Is_Open (Owner) then
         declare
            Code : constant CL.Int := CL.Release_Program (Owner.ID);
         begin
            if Code /= CL.Success then
               Result := (Kind => R.Runtime_Failure, Status => (True, Code));
               return;
            end if;
            Owner.ID := CL.Null_Program;
         end;
      end if;
      Result := (Kind => R.Success, Status => <>);
   end Close;

   overriding procedure Finalize (Owner : in out Program) is
      Ignored : R.Outcome;
   begin
      Close (Owner, Ignored);
   exception
      when others => null;
   end Finalize;

   generic
      type Value_Type is private;
      Initial : Value_Type;
      with function Valid (Value : Value_Type) return Boolean;
      with package Output is new R.Scalars (Value_Type);
      Selector : CL.Program_Info;
   function Get_Info (Owner : Program; Budget : D.Limits := D.Default_Limits) return Output.Result;

   function Get_Info (Owner : Program; Budget : D.Limits := D.Default_Limits) return Output.Result is
      function Fetch is new Queries.Read_Fixed (Value_Type, Initial, Valid, Output);
      function Query (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
                      return CL.Int is (CL.Get_Program_Info (Owner.ID, Selector, Capacity, Data, Written));
   begin
      if not Is_Open (Owner) then
         return Output.Failed (R.Invalid_Argument);
      end if;
      return Fetch (Query'Access, Budget.Max_Information_Bytes);
   end Get_Info;

   function Live_Context (ID : CL.Context) return Boolean is (ID /= CL.Null_Context);
   function Positive_Count (Value : D.Count) return Boolean is (Value /= 0);
   function Fetch_Context is new Get_Info
     (Context_Identity, CL.Null_Context, Live_Context, Context_Identities, CL.Program_Context);
   function Fetch_Refs is new Get_Info (D.Count, 0, Positive_Count, Counts, CL.Program_Reference_Count);
   function Fetch_Count is new Get_Info (D.Count, 0, Positive_Count, Counts, CL.Program_Num_Devices);

   function Associated_Context (Owner : Program; Budget : D.Limits := D.Default_Limits)
                                return Context_Identities.Result renames Fetch_Context;
   function Reference_Count (Owner : Program; Budget : D.Limits := D.Default_Limits)
                             return Counts.Result renames Fetch_Refs;
   function Number_Of_Devices (Owner : Program; Budget : D.Limits := D.Default_Limits)
                               return Counts.Result renames Fetch_Count;

   type Device_IDs is array (Positive range <>) of CL.Device_ID;
   package Native_Lists is new R.Sequences (CL.Device_ID, Device_IDs);
   function Live_Device (ID : CL.Device_ID) return Boolean is (ID /= CL.Null_Device);
   function Read_Devices is new Queries.Read_Array
     (CL.Device_ID, CL.Null_Device, Device_IDs, Native_Lists, Live_Device);

   function Associated_Devices (Owner : Program; Budget : D.Limits := D.Default_Limits) return DD.Lists.Result is
      function Query (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
                      return CL.Int is (CL.Get_Program_Info (Owner.ID, CL.Program_Devices, Capacity, Data, Written));
      function Shape return Queries.Dimensions.Result is
         Count : constant Counts.Result := Number_Of_Devices (Owner, Budget);
      begin
         if Count.Kind /= R.Success then
            return Queries.Dimensions.Failed (Count.Kind, Count.Status);
         end if;
         return (Kind => R.Success, Status => <>, Value => CL.UInt (Count.Value));
      end Shape;
   begin
      if not Is_Open (Owner) then
         return DD.Lists.Failed (R.Invalid_Argument);
      end if;
      declare
         Value : constant Native_Lists.Result := Read_Devices
           (Query'Access, Budget.Max_Information_Bytes, Budget.Max_Attempts, Shape'Access, Budget.Max_Devices);
      begin
         if Value.Kind /= R.Success then
            return DD.Lists.Failed (Value.Kind, Value.Status);
         end if;
         for Index in Value.Value'Range loop
            if (for some Prior in Value.Value'First .. Index - 1 => Value.Value (Prior) = Value.Value (Index)) then
               return DD.Lists.Failed (R.Inconsistent_Response);
            end if;
         end loop;
         return (Kind => R.Success, Length => Value.Length, Status => <>,
                 Value => [for ID of Value.Value => Views.View (ID)]);
      end;
   exception
      when Storage_Error =>
         return DD.Lists.Failed (R.Resource_Limit);
   end Associated_Devices;

   --  Deeper chains than this are not plausible partitionings of one device.
   Max_Lineage : constant := 64;

   --  Success when Device, or a device it was partitioned from, is listed. The
   --  parent is queried only when the identity itself is not listed: some
   --  runtimes report only the root device for a program of a sub-device
   --  context, and a program built for a parent serves its sub-devices.
   function Membership (Device : D.Device; Associated : DD.Device_List; Budget : D.Limits)
                        return R.Outcome
   is
      Current : D.Device := Device;
   begin
      for Level in 1 .. Max_Lineage loop
         if (for some Item of Associated => Views.Borrow (Item) = Views.Borrow (Current)) then
            return (Kind => R.Success, Status => <>);
         end if;
         declare
            Origin : constant DD.Lineages.Result := DD.Parent (Current, Budget);
         begin
            if Origin.Kind /= R.Success then
               --  Before OpenCL 1.2 the selector is invalid: there are no
               --  sub-devices, so the device is simply not a member.
               if Origin.Status.Present and then Origin.Status.Code = CL.Invalid_Value then
                  return (Kind => R.Invalid_Argument, Status => <>);
               end if;
               return (Origin.Kind, Origin.Status);
            elsif Origin.Value.Is_Root then
               return (Kind => R.Invalid_Argument, Status => <>);
            end if;
            Current := Origin.Value.Parent;
         end;
      end loop;
      return (Kind => R.Inconsistent_Response, Status => <>);
   end Membership;

   function Build
     (Owner : Program; Devices : DD.Device_List; Options : String := "";
      Budget : Build_Limits := Default_Build_Limits) return R.Outcome
   is
      Length : constant Natural := Devices'Length;
      Option_Bytes : constant Natural := Options'Length;
      IDs : Device_Buffers.Owner;
      Bytes : Characters.Owner;
      Code : CL.Int;
   begin
      if not Is_Open (Owner) or else Length = 0 then
         return (Kind => R.Invalid_Argument, Status => <>);
      elsif Length > Natural'Min (Budget.Max_Devices, Natural'Last / Device_Width)
        or else not Fits_Count (Interfaces.Unsigned_64 (Length))
        or else not Fits (Interfaces.Unsigned_64 (Length), Budget.Max_Device_Bytes / CL.Size_T (Device_Width))
        or else (Option_Bytes /= 0 and then
                   not Fits (Interfaces.Unsigned_64 (Option_Bytes), Budget.Max_Option_Bytes, Extra => 1))
      then
         return (Kind => R.Resource_Limit, Status => <>);
      elsif Native_Devices'Component_Size /= CL.Device_ID'Object_Size
        or else Native_Devices'Component_Size mod System.Storage_Unit /= 0
      then
         return (Kind => R.Inconsistent_Response, Status => <>);
      elsif Contains_NUL (Options) then
         return (Kind => R.Invalid_Argument, Status => <>);
      end if;
      for Index in Devices'Range loop
         if not Live_Device (Views.Borrow (Devices (Index)))
           or else (for some Prior in Devices'First .. Index - 1 =>
                      Views.Borrow (Devices (Prior)) = Views.Borrow (Devices (Index)))
         then
            return (Kind => R.Invalid_Argument, Status => <>);
         end if;
      end loop;

      declare
         Associated : constant DD.Lists.Result := Associated_Devices (Owner, Budget.Information);
      begin
         if Associated.Kind /= R.Success then
            return (Kind => Associated.Kind, Status => Associated.Status);
         end if;
         for Device of Devices loop
            declare
               Member : constant R.Outcome := Membership (Device, Associated.Value, Budget.Information);
            begin
               if Member.Kind /= R.Success then
                  return Member;
               end if;
            end;
         end loop;
      end;

      IDs.Data := new Native_Devices'[for Item of Devices => Views.Borrow (Item)];
      if Option_Bytes = 0 then
         Code := CL.Build_Program (Owner.ID, CL.UInt (Length), IDs.Data (1)'Access,
                                   null, null, System.Null_Address);
      else
         Bytes.Data := new C.char_array (0 .. CL.Size_T (Option_Bytes));
         Copy (Options, Bytes.Data.all);
         Bytes.Data (CL.Size_T (Option_Bytes)) := C.nul;
         Code := CL.Build_Program (Owner.ID, CL.UInt (Length), IDs.Data (1)'Access,
                                   Bytes.Data (0)'Access, null, System.Null_Address);
      end if;
      return (Kind => (if Code = CL.Success then R.Success else R.Runtime_Failure), Status => (True, Code));
   exception
      when Storage_Error =>
         return (Kind => R.Resource_Limit, Status => <>);
   end Build;

   package Status_Query is new Queries.Fixed (CL.Build_Status);

   function Build_Status
     (Owner : Program; Device : D.Device; Budget : D.Limits := D.Default_Limits) return Build_Statuses.Result
   is
      ID : constant CL.Device_ID := Views.Borrow (Device);
      function Query (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
                      return CL.Int is
        (CL.Get_Program_Build_Info (Owner.ID, ID, CL.Program_Build_Status, Capacity, Data, Written));
   begin
      if not Is_Open (Owner) or else not Live_Device (ID) then
         return Build_Statuses.Failed (R.Invalid_Argument);
      end if;
      declare
         Reply : constant Status_Query.Output.Result := Status_Query.Read (Query'Access, Budget.Max_Information_Bytes);
      begin
         if Reply.Kind /= R.Success then
            return Build_Statuses.Failed (Reply.Kind, Reply.Status);
         end if;
         return (Kind => R.Success, Status => <>,
                 Value => (Code => Reply.Value, State =>
                   (case Reply.Value is
                       when CL.Build_None        => None,
                       when CL.Build_Success     => Success,
                       when CL.Build_Error       => Error,
                       when CL.Build_In_Progress => In_Progress,
                       when others               => Unrecognized)));
      end;
   end Build_Status;

   function Build_String (Owner : Program; Device : D.Device; Selector : CL.Program_Build_Info; Budget : D.Limits)
                          return R.Strings.Result
   is
      ID : constant CL.Device_ID := Views.Borrow (Device);
      function Query (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
                      return CL.Int is (CL.Get_Program_Build_Info (Owner.ID, ID, Selector, Capacity, Data, Written));
   begin
      if not Is_Open (Owner) or else not Live_Device (ID) then
         return R.Strings.Failed (R.Invalid_Argument);
      end if;
      return Queries.Read_String (Query'Access, Budget.Max_Information_Bytes, Budget.Max_Attempts);
   end Build_String;

   function Build_Options
     (Owner : Program; Device : D.Device; Budget : D.Limits := D.Default_Limits) return R.Strings.Result is
     (Build_String (Owner, Device, CL.Program_Build_Options, Budget));

   function Build_Log
     (Owner : Program; Device : D.Device; Budget : D.Limits := D.Default_Limits) return R.Strings.Result is
     (Build_String (Owner, Device, CL.Program_Build_Log, Budget));
end OpenCL.Programs;