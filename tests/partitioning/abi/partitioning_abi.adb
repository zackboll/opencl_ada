--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with Interfaces;
with OpenCL.Raw;

procedure Partitioning_ABI is
   package CL renames OpenCL.Raw;
   use type CL.Device_ID, CL.Int, CL.UInt, CL.Size_T, CL.Device_Partition_Property,
            CL.Device_Affinity_Domain, Interfaces.Integer_64;
   function Device (I : CL.UInt) return CL.Device_ID with Import, Convention => C, External_Name => "abi_device";
   function Layout (I : CL.UInt) return CL.Size_T with Import, Convention => C, External_Name => "abi_layout";
   function Expected (I : CL.UInt) return Interfaces.Integer_64
     with Import, Convention => C, External_Name => "abi_constant";
   procedure Done with Import, Convention => C, External_Name => "abi_done";

   type Words is array (Positive range <>) of aliased CL.Device_Partition_Property with Convention => C;
   type Devices is array (Positive range <>) of aliased CL.Device_ID with Convention => C;

   function V (Item : CL.Device_Info) return Interfaces.Integer_64 is (Interfaces.Integer_64 (Item));
   function P (Item : CL.Device_Partition_Property) return Interfaces.Integer_64 is
     (Interfaces.Integer_64 (Item));
   function A (Item : CL.Device_Affinity_Domain) return Interfaces.Integer_64 is
     (Interfaces.Integer_64 (Item));

   Constants : constant array (CL.UInt range 0 .. 17) of Interfaces.Integer_64 :=
     [V (CL.Device_Parent_Device), V (CL.Device_Partition_Max_Sub_Devices),
      V (CL.Device_Partition_Properties), V (CL.Device_Partition_Affinity_Domain),
      V (CL.Device_Partition_Type), V (CL.Device_Reference_Count),
      P (CL.Device_Partition_Equally), P (CL.Device_Partition_By_Counts),
      P (CL.Device_Partition_By_Counts_List_End), P (CL.Device_Partition_By_Affinity_Domain),
      A (CL.Device_Affinity_NUMA), A (CL.Device_Affinity_L4_Cache), A (CL.Device_Affinity_L3_Cache),
      A (CL.Device_Affinity_L2_Cache), A (CL.Device_Affinity_L1_Cache),
      A (CL.Device_Affinity_Next_Partitionable),
      Interfaces.Integer_64 (CL.Device_Partition_Failed),
      Interfaces.Integer_64 (CL.Invalid_Device_Partition_Count)];

   By_Counts : aliased Words (1 .. 5) :=
     [CL.Device_Partition_By_Counts, 3, 1, CL.Device_Partition_By_Counts_List_End, 0];
   Extremes : aliased Words (1 .. 4) :=
     [CL.Device_Partition_Property'First, CL.Device_Partition_Property'Last, -1, 0];
   Widest : aliased Words (1 .. 3) := [CL.Device_Partition_Equally, 16#FFFF_FFFF#, 0];
   Affinity : aliased Words (1 .. 3) :=
     [CL.Device_Partition_By_Affinity_Domain,
      CL.Device_Partition_Property (CL.Device_Affinity_Next_Partitionable), 0];
   Output : aliased Devices (1 .. 2) := [others => CL.Null_Device];
   Count : aliased CL.UInt := 0;
begin
   for I in Constants'Range loop
      pragma Assert (Constants (I) = Expected (I), "pinned partitioning constant" & I'Image);
   end loop;
   pragma Assert (CL.Device_Partition_Property'Size = 8 * Layout (0)
                    and then CL.Device_Partition_Property'Alignment = Layout (1)
                    and then Layout (0) = Layout (3), "native pointer-width partition word");
   pragma Assert (CL.Device_Partition_Property'First < 0 and then Layout (2) = 1,
                  "signed partition word");
   pragma Assert (CL.Device_Affinity_Domain'Size = 8 * Layout (4)
                    and then CL.Device_Affinity_Domain'Alignment = Layout (5)
                    and then CL.Device_Affinity_Domain'Pos (CL.Device_Affinity_Domain'First) = 0
                    and then CL.Device_Affinity_Domain'Pos (CL.Device_Affinity_Domain'Last) = 2**64 - 1
                    and then Layout (6) = 1,
                  "unsigned 64-bit affinity mask");
   pragma Assert (CL.Device_ID'Size = 8 * Layout (7) and then CL.Device_ID'Alignment = Layout (8),
                  "device handle layout");
   pragma Assert (CL.UInt'Size = 8 * Layout (9) and then CL.Int'Size = 8 * Layout (10), "count and status layout");

   pragma Assert (CL.Create_Sub_Devices (Device (0), By_Counts (1)'Access, 0, null, Count'Access) = CL.Success
                    and then Count = 16#FEDC_BA98#, "count query result");
   pragma Assert (CL.Create_Sub_Devices (Device (0), Extremes (1)'Access, 2, Output (1)'Access, Count'Access)
                    = CL.Device_Partition_Failed
                    and then Output (1) = Device (1) and then Output (2) = Device (2) and then Count = 2,
                  "output identities, count and status");
   pragma Assert (CL.Create_Sub_Devices (Device (0), Widest (1)'Access, CL.UInt'Last, Output (1)'Access, null)
                    = CL.Invalid_Device_Partition_Count, "nullable count status");
   pragma Assert (CL.Create_Sub_Devices (Device (0), Affinity (1)'Access, 0, null, null) = CL.Int'First,
                  "minimum status");
   pragma Assert (CL.Retain_Device (Device (3)) = -701, "retain status");
   pragma Assert (CL.Release_Device (Device (2)) = -702, "release status");
   Done;
   Ada.Text_IO.Put_Line
     ("PASS: partitioning ABI: 3 C signatures, 2 C types, 18 constants, 5 layout checks and 6 calls");
end Partitioning_ABI;
