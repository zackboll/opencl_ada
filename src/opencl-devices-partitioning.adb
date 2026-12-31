--  SPDX-License-Identifier: Apache-2.0

with Ada.Unchecked_Deallocation;
with Interfaces;
with OpenCL.Discovery.Borrowing;
with OpenCL.Queries;
with System;

package body OpenCL.Devices.Partitioning is
   package CL renames Raw;
   package D renames Discovery;
   package DD renames D.Devices;
   package Views renames D.Borrowing;
   package R renames Results;
   use type CL.Device_ID, CL.Int, CL.UInt, DD.Affinity_Domain, DD.Partition_Property,
            D.Count, D.Native_Size, Interfaces.Unsigned_64, R.Outcome_Kind;

   --  Above any count a bounded request can accept, so an unwritten count is
   --  never mistaken for a runtime observation.
   Unwritten : constant CL.UInt := CL.UInt'Last;

   type Words is array (Positive range <>) of aliased CL.Device_Partition_Property
     with Convention => C;

   pragma Compile_Time_Error
     (CL.Device_Partition_Property'Size < CL.UInt'Size + 1,
      "every cl_uint count must be representable in a partition property word");

   Word_Bytes : constant D.Native_Size :=
     D.Native_Size (Words'Component_Size / System.Storage_Unit);
   Handle_Bytes : constant D.Native_Size :=
     D.Native_Size (Native_Devices'Component_Size / System.Storage_Unit);

   procedure Free is new Ada.Unchecked_Deallocation (Block, Block_Access);

   function Word (Value : D.Count) return CL.Device_Partition_Property is
     (CL.Device_Partition_Property (Value));

   function Rejected
     (Stage : Partition_Stage; Kind : R.Failure_Kind) return Partition_Result is
     ((Stage => Stage, Outcome => (Kind => Kind, Status => (Present => False))));

   function Native
     (Stage : Partition_Stage; Kind : R.Failure_Kind; Code : CL.Int)
      return Partition_Result is
     ((Stage => Stage, Outcome => (Kind => Kind, Status => (Present => True, Code => Code))));

   --  Whether IDs holds exactly Count distinct new identities, followed only by
   --  untouched slots.
   function Consistent
     (IDs : Native_Devices; Count : Positive; Parent : CL.Device_ID) return Boolean is
   begin
      for I in IDs'Range loop
         if I <= Count then
            if IDs (I) = CL.Null_Device or else IDs (I) = Parent
              or else (for some J in IDs'First .. I - 1 => IDs (J) = IDs (I))
            then
               return False;
            end if;
         elsif IDs (I) /= CL.Null_Device then
            return False;
         end if;
      end loop;
      return True;
   end Consistent;

   --  The capability checks and the two native calls shared by every scheme.
   --  List is the complete property list, including its terminators. Total is
   --  the compute units the request needs at least; Requested is the exact
   --  number of sub-devices, or zero when the runtime decides it.
   procedure Partition
     (Owner : in out Sub_Devices; Parent : D.Device; List : Words;
      Total : D.Count; Requested : D.Count; Domain : DD.Affinity_Domain;
      Result : out Partition_Result; Budget : Limits)
   is
      Scheme : constant DD.Partition_Property := DD.Partition_Property (List (List'First));
      Source : constant CL.Device_ID := Views.Borrow (Parent);
      Units, Maximum : D.Count;
      Count : aliased CL.UInt := Unwritten;
      Returned : aliased CL.UInt := Unwritten;
      Code : CL.Int;
      Items : Block_Access;
      Stage : Partition_Stage := Capability;

      --  Stop at Capability with the failed query's classification and status.
      function Observed (Reply : DD.Counts.Result; Value : out D.Count) return Boolean is
      begin
         if Reply.Kind /= R.Success then
            Value := 0;
            Result := (Stage => Capability, Outcome => (Reply.Kind, Reply.Status));
            return False;
         end if;
         Value := Reply.Value;
         return True;
      end Observed;
   begin
      declare
         Schemes : constant DD.Partition_Lists.Result :=
           DD.Partition_Properties (Parent, Budget.Information);
      begin
         if Schemes.Kind /= R.Success then
            Result := (Stage => Capability, Outcome => (Schemes.Kind, Schemes.Status));
            return;
         elsif not (for some Item of Schemes.Value => Item = Scheme) then
            Result := Rejected (Capability, R.Invalid_Argument);
            return;
         end if;
      end;
      declare
         Found : Boolean;
      begin
         Found := Observed (DD.Compute_Units (Parent, Budget.Information), Units);
         if Found then
            Found := Observed (DD.Max_Sub_Devices (Parent, Budget.Information), Maximum);
         end if;
         if not Found then
            return;
         end if;
      end;
      if Units = 0 then
         Result := Rejected (Capability, R.Inconsistent_Response);
         return;
      elsif Total > Units or else Requested > Maximum then
         Result := Rejected (Capability, R.Invalid_Argument);
         return;
      end if;
      if Scheme = DD.By_Affinity_Domain then
         declare
            Domains : constant DD.Domains.Result :=
              DD.Partition_Affinity_Domains (Parent, Budget.Information);
         begin
            if Domains.Kind /= R.Success then
               Result := (Stage => Capability, Outcome => (Domains.Kind, Domains.Status));
               return;
            elsif (Domains.Value and Domain) = 0 then
               Result := Rejected (Capability, R.Invalid_Argument);
               return;
            end if;
         end;
      end if;

      Stage := Count_Query;
      Code := CL.Create_Sub_Devices (Source, List (List'First)'Access, 0, null, Count'Access);
      if Code /= CL.Success then
         Result := Native (Count_Query, R.Runtime_Failure, Code);
         return;
      elsif Count = Unwritten or else Count = 0 or else D.Count (Count) > Maximum
        or else D.Count (Count) > Units
        or else (Requested /= 0 and then D.Count (Count) /= Requested)
        or else (Scheme = DD.Equally and then D.Count (Count) > Units / Total)
      then
         Result := Native (Count_Query, R.Inconsistent_Response, Code);
         return;
      elsif Interfaces.Unsigned_64 (Count) > Interfaces.Unsigned_64 (Budget.Max_Sub_Devices)
        or else D.Native_Size (Count) > Budget.Max_List_Bytes / Handle_Bytes
      then
         Result := Rejected (Count_Query, R.Resource_Limit);
         return;
      end if;

      Stage := Creation;
      Items := new Block (Capacity => Natural (Count));
      Items.IDs := [others => CL.Null_Device];
      Items.Held := [others => False];

      Code := CL.Create_Sub_Devices
        (Source, List (List'First)'Access, Count, Items.IDs (1)'Access, Returned'Access);
      if Code /= CL.Success then
         --  An identity written with an error establishes no ownership.
         Result := Native
           (Creation,
            (if (for all ID of Items.IDs => ID = CL.Null_Device) then R.Runtime_Failure
             else R.Inconsistent_Response),
            Code);
         Free (Items);
      elsif Returned = 0 or else Returned > Count
        or else (Requested /= 0 and then D.Count (Returned) /= Requested)
        or else not Consistent (Items.IDs, Positive (Returned), Source)
      then
         Result := Native (Creation, R.Inconsistent_Response, Code);
         Free (Items);
      else
         for I in 1 .. Positive (Returned) loop
            Items.Held (I) := True;
         end loop;
         Owner.Items := Items;
         Owner.Length := Positive (Returned);
         Result := (Stage => Created, Outcome => (Kind => R.Success, Status => (Present => False)));
      end if;
   exception
      when Storage_Error =>
         --  Raised only by allocation, before any reference exists.
         Result := Rejected (Stage, R.Resource_Limit);
   end Partition;

   procedure Partition_Equally
     (Owner : in out Sub_Devices; Parent : D.Device; Units_Per_Device : D.Count;
      Result : out Partition_Result; Budget : Limits := Default_Limits) is
   begin
      if Owner.Items /= null or else Views.Borrow (Parent) = CL.Null_Device
        or else Units_Per_Device = 0
      then
         Result := Rejected (Request, R.Invalid_Argument);
      elsif Budget.Max_List_Bytes / Word_Bytes < 3 then
         Result := Rejected (Request, R.Resource_Limit);
      else
         declare
            List : constant Words := [CL.Device_Partition_Equally, Word (Units_Per_Device), 0];
         begin
            Partition (Owner, Parent, List, Units_Per_Device, 0, 0, Result, Budget);
         end;
      end if;
   end Partition_Equally;

   procedure Partition_By_Counts
     (Owner : in out Sub_Devices; Parent : D.Device; Counts : Compute_Unit_Counts;
      Result : out Partition_Result; Budget : Limits := Default_Limits)
   is
      --  Scheme, count-list end and property-list terminator.
      Framing : constant := 3;
      Length : constant Natural := Counts'Length;
      Total : D.Count := 0;
   begin
      if Owner.Items /= null or else Views.Borrow (Parent) = CL.Null_Device
        or else Length = 0
      then
         Result := Rejected (Request, R.Invalid_Argument);
         return;
      elsif Length > Budget.Max_Sub_Devices or else Length > Positive'Last - Framing
        or else D.Native_Size (Length) + Framing > Budget.Max_List_Bytes / Word_Bytes
      then
         Result := Rejected (Request, R.Resource_Limit);
         return;
      end if;
      for Units of Counts loop
         if Units = 0 or else Units > D.Count'Last - Total then
            Result := Rejected (Request, R.Invalid_Argument);
            return;
         end if;
         Total := Total + Units;
      end loop;
      declare
         package Heap is new Queries.Scratch (Words);
         List : Heap.Owner;
      begin
         List.Data := new Words (1 .. Length + Framing);
         List.Data (1) := CL.Device_Partition_By_Counts;
         for I in 1 .. Length loop
            List.Data (I + 1) := Word (Counts (Counts'First + (I - 1)));
         end loop;
         List.Data (Length + 2) := CL.Device_Partition_By_Counts_List_End;
         List.Data (Length + 3) := 0;
         Partition (Owner, Parent, List.Data.all, Total, D.Count (Length), 0, Result, Budget);
      end;
   exception
      when Storage_Error =>
         Result := Rejected (Request, R.Resource_Limit);
   end Partition_By_Counts;

   procedure Partition_By_Affinity_Domain
     (Owner : in out Sub_Devices; Parent : D.Device; Domain : DD.Affinity_Domain;
      Result : out Partition_Result; Budget : Limits := Default_Limits) is
   begin
      if Owner.Items /= null or else Views.Borrow (Parent) = CL.Null_Device
        or else Domain not in DD.NUMA | DD.L4_Cache | DD.L3_Cache | DD.L2_Cache
                            | DD.L1_Cache | DD.Next_Partitionable
      then
         Result := Rejected (Request, R.Invalid_Argument);
      elsif Budget.Max_List_Bytes / Word_Bytes < 3 then
         Result := Rejected (Request, R.Resource_Limit);
      else
         declare
            List : constant Words :=
              [CL.Device_Partition_By_Affinity_Domain,
               CL.Device_Partition_Property (Domain), 0];
         begin
            Partition (Owner, Parent, List, 1, 0, Domain, Result, Budget);
         end;
      end if;
   end Partition_By_Affinity_Domain;

   procedure Retain
     (Owner : in out Sub_Devices; Item : D.Device; Result : out R.Outcome;
      Budget : D.Limits := D.Default_Limits)
   is
      Source : constant CL.Device_ID := Views.Borrow (Item);
      Items : Block_Access;
      Code : CL.Int;
   begin
      if Owner.Items /= null or else Source = CL.Null_Device then
         Result := (Kind => R.Invalid_Argument, Status => (Present => False));
         return;
      end if;
      declare
         Origin : constant DD.Lineages.Result := DD.Parent (Item, Budget);
      begin
         if Origin.Kind /= R.Success then
            Result := (Origin.Kind, Origin.Status);
            return;
         elsif Origin.Value.Is_Root then
            Result := (Kind => R.Invalid_Argument, Status => (Present => False));
            return;
         end if;
      end;
      Items := new Block (Capacity => 1);
      Items.IDs := [others => Source];
      Items.Held := [others => False];
      Code := CL.Retain_Device (Source);
      if Code /= CL.Success then
         Free (Items);
         Result := (Kind => R.Runtime_Failure, Status => (True, Code));
         return;
      end if;
      Items.Held (1) := True;
      Owner.Items := Items;
      Owner.Length := 1;
      Result := (Kind => R.Success, Status => (Present => False));
   exception
      when Storage_Error =>
         --  Raised only by allocation, before the retain.
         Result := (Kind => R.Resource_Limit, Status => (Present => False));
   end Retain;

   function Held_References (Owner : Sub_Devices) return Natural is
      Held : Natural := 0;
   begin
      for I in 1 .. Owner.Length loop
         if Owner.Items.Held (I) then
            Held := Held + 1;
         end if;
      end loop;
      return Held;
   end Held_References;

   function Is_Open (Owner : Sub_Devices) return Boolean is
     (Held_References (Owner) > 0);

   function Length (Owner : Sub_Devices) return Natural is (Owner.Length);

   function Borrow (Owner : Sub_Devices; Index : Positive) return D.Device is
   begin
      if Index > Owner.Length or else not Owner.Items.Held (Index) then
         return Views.View (CL.Null_Device);
      end if;
      return Views.View (Owner.Items.IDs (Index));
   end Borrow;

   function Borrow_All (Owner : Sub_Devices) return DD.Device_List is
      Result : DD.Device_List (1 .. Held_References (Owner));
      Next : Positive := 1;
   begin
      for I in 1 .. Owner.Length loop
         if Owner.Items.Held (I) then
            Result (Next) := Views.View (Owner.Items.IDs (I));
            Next := Next + 1;
         end if;
      end loop;
      return Result;
   end Borrow_All;

   procedure Close (Owner : in out Sub_Devices; Result : out R.Outcome) is
      Code : CL.Int;
   begin
      Result := (Kind => R.Success, Status => (Present => False));
      for I in 1 .. Owner.Length loop
         if Owner.Items.Held (I) then
            Code := CL.Release_Device (Owner.Items.IDs (I));
            if Code = CL.Success then
               Owner.Items.Held (I) := False;
            elsif Result.Kind = R.Success then
               Result := (Kind => R.Runtime_Failure, Status => (True, Code));
            end if;
         end if;
      end loop;
      if Held_References (Owner) = 0 then
         Owner.Length := 0;
         Free (Owner.Items);
      end if;
   end Close;

   overriding procedure Finalize (Owner : in out Sub_Devices) is
      Ignored : R.Outcome;
   begin
      Close (Owner, Ignored);
      --  One pass only: a second finalization must not release again.
      Owner.Length := 0;
      Free (Owner.Items);
   exception
      when others => null;
   end Finalize;
end OpenCL.Devices.Partitioning;
