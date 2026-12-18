--  SPDX-License-Identifier: Apache-2.0

with OpenCL.Discovery.Borrowing;
with OpenCL.Discovery.Devices;
with OpenCL.Queries;
with OpenCL.Raw;
with System;

package body OpenCL.Execution is
   package CL renames Raw;
   package D renames Discovery;
   package DD renames Discovery.Devices;
   package Q renames Command_Queues;
   package K renames Kernels;
   package R renames Results;
   use type CL.Build_Status, CL.Context, CL.Int, CL.Size_T, CL.Program_Binary_Type, D.Byte_Count, D.Count,
            R.Outcome_Kind;

   package Build_States is new Queries.Fixed (CL.Build_Status);
   package Binary_Types is new Queries.Fixed (CL.Program_Binary_Type);

   function Check_Executable
     (Program : CL.Program; Device : D.Device; Budget : D.Limits) return R.Outcome
   is
      ID : constant CL.Device_ID := D.Borrowing.Borrow (Device);
      function State (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
                      return CL.Int is
        (CL.Get_Program_Build_Info (Program, ID, CL.Program_Build_Status, Capacity, Data, Written));
      function Binary (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
                       return CL.Int is
        (CL.Get_Program_Build_Info (Program, ID, CL.Program_Binary_Type_Info, Capacity, Data, Written));
      Status : constant Build_States.Output.Result := Build_States.Read (State'Access, Budget.Max_Information_Bytes);
   begin
      if Status.Kind /= R.Success then
         return (Status.Kind, Status.Status);
      elsif Status.Value /= CL.Build_Success then
         return (Kind => R.Invalid_Argument, Status => <>);
      end if;
      --  A successful compile or link may have produced an object or library.
      declare
         Kind : constant Binary_Types.Output.Result := Binary_Types.Read (Binary'Access, Budget.Max_Information_Bytes);
      begin
         if Kind.Kind /= R.Success then
            return (Kind.Kind, Kind.Status);
         elsif Kind.Value /= CL.Program_Binary_Type_Executable then
            return (Kind => R.Invalid_Argument, Status => <>);
         end if;
      end;
      return (Kind => R.Success, Status => <>);
   end Check_Executable;

   function Run
     (Queue : Q.Command_Queue; Item : K.Kernel;
      Global_Size : Work_Vector; Global_Offset : Work_Vector := No_Geometry;
      Local_Size : Work_Vector := No_Geometry; Budget : Limits := Default_Limits)
       return Execution_Result
   is
      Dim : Positive range 1 .. 3;
      Explicit_Local : constant Boolean := Local_Size'Length /= 0;
      Explicit_Offset : constant Boolean := Global_Offset'Length /= 0;
      Info : D.Limits renames Budget.Information;
      Host_Max : constant Work_Size := Work_Size (CL.Size_T'Last);
      Device_Max : Work_Size;
      Global_Count, Local_Count : Work_Size := 1;
      Report : Execution_Result;
      Device : D.Device;

      function Reject
        (Step : Validation_Step; Kind : R.Failure_Kind := R.Invalid_Argument;
         Status : R.Runtime_Status := (Present => False)) return Execution_Result
      is
      begin
         Report.Rejected_At := Step;
         Report.Validation := (Kind, Status);
         return Report;
      end Reject;

      --  Only called after shape validation; adding Position - 1 cannot
      --  overflow even when the caller uses Integer'First or Integer'Last.
      function At_Position (V : Work_Vector; Position : Positive) return Work_Size is
        (V (V'First + (Position - 1)));
   begin
      if not Q.Is_Open (Queue) or else not K.Is_Open (Item) then
         return Reject (Owners);
      elsif K.Has_Pending_Cleanup (Item) then
         return Reject (Cleanup);
      elsif Global_Size'Length not in 1 .. 3
        or else (Explicit_Local and then Local_Size'Length /= Global_Size'Length)
        or else (Explicit_Offset and then Global_Offset'Length /= Global_Size'Length)
      then
         return Reject (Geometry);
      end if;
      Dim := Global_Size'Length;
      for Extent of Global_Size loop
         if Extent = 0 then
            return Reject (Geometry);
         elsif CL.Size_T'Size < Work_Size'Size and then Extent > Host_Max then
            return Reject (Geometry, R.Resource_Limit);
         elsif Global_Count > Host_Max / Extent then
            return Reject (Global_Product, R.Resource_Limit);
         end if;
         Global_Count := Global_Count * Extent;
      end loop;
      if Global_Count > Budget.Max_Global_Work_Items then
         return Reject (Global_Product, R.Resource_Limit);
      end if;
      for Extent of Local_Size loop
         if Extent = 0 then
            return Reject (Geometry);
         elsif CL.Size_T'Size < Work_Size'Size and then Extent > Host_Max then
            return Reject (Geometry, R.Resource_Limit);
         elsif Local_Count > Host_Max / Extent then
            return Reject (Local_Product, R.Resource_Limit);
         end if;
         Local_Count := Local_Count * Extent;
      end loop;
      for I in 1 .. Dim loop
         if Explicit_Offset and then At_Position (Global_Offset, I) > Host_Max - At_Position (Global_Size, I) then
            return Reject (Geometry, R.Resource_Limit);
         end if;
         if Explicit_Local and then At_Position (Global_Size, I) mod At_Position (Local_Size, I) /= 0 then
            return Reject (Local_Divisibility);
         end if;
      end loop;

      declare
         Ready : constant K.Readiness.Result := K.Arguments_Ready (Item, Info);
      begin
         if Ready.Kind /= R.Success then
            return Reject (Arguments, Ready.Kind, Ready.Status);
         elsif not Ready.Value then
            return Reject (Arguments);
         end if;
      end;
      declare
         Queue_ID : constant Q.Context_Identities.Result := Q.Associated_Context (Queue, Info);
      begin
         if Queue_ID.Kind /= R.Success then
            return Reject (Queue_Context, Queue_ID.Kind, Queue_ID.Status);
         end if;
         declare
            Kernel_ID : constant K.Context_Identities.Result := K.Associated_Context (Item, Info);
         begin
            if Kernel_ID.Kind /= R.Success then
               return Reject (Kernel_Context, Kernel_ID.Kind, Kernel_ID.Status);
            elsif Queue_ID.Value /= Kernel_ID.Value then
               return Reject (Context_Compatibility);
            end if;
         end;
      end;
      declare
         Reply : constant Q.Device_Identities.Result := Q.Associated_Device (Queue, Info);
      begin
         if Reply.Kind /= R.Success then
            return Reject (Queue_Device, Reply.Kind, Reply.Status);
         end if;
         Device := Reply.Value;
      end;
      declare
         Program : constant K.Program_Identities.Result := K.Associated_Program (Item, Info);
      begin
         if Program.Kind /= R.Success then
            return Reject (Kernel_Program, Program.Kind, Program.Status);
         end if;
         declare
            Executable : constant R.Outcome := Check_Executable (Program.Value, Device, Info);
         begin
            if Executable.Kind /= R.Success then
               return Reject (Device_Executable, Executable.Kind, Executable.Status);
            end if;
         end;
      end;

      declare
         Dimensions : constant DD.Counts.Result := DD.Max_Work_Item_Dimensions (Device, Info);
      begin
         if Dimensions.Kind /= R.Success then
            return Reject (Device_Dimensions, Dimensions.Kind, Dimensions.Status);
         elsif D.Count (Dim) > Dimensions.Value then
            return Reject (Device_Dimensions);
         end if;
         declare
            Bits : constant DD.Counts.Result := DD.Address_Bits (Device, Info);
         begin
            if Bits.Kind /= R.Success then
               return Reject (Device_Address_Width, Bits.Kind, Bits.Status);
            end if;
            Device_Max := (if Bits.Value = 32 then Work_Size (D.Count'Last) else Work_Size'Last);
         end;
         for I in 1 .. Dim loop
            declare
               Extent : constant Work_Size := At_Position (Global_Size, I);
            begin
               if Extent > Device_Max or else
                 (Explicit_Offset and then At_Position (Global_Offset, I) > Device_Max - Extent)
               then
                  return Reject (Device_Address_Width, R.Resource_Limit);
               end if;
            end;
         end loop;

         if Explicit_Local then
            declare
               Sizes : constant DD.Work_Items.Result := DD.Max_Work_Item_Sizes (Device, Info);
            begin
               if Sizes.Kind /= R.Success then
                  return Reject (Device_Item_Limits, Sizes.Kind, Sizes.Status);
               elsif D.Count (Sizes.Length) /= Dimensions.Value
                 or else (for some Size of Sizes.Value => Work_Size (Size) > Device_Max)
               then
                  return Reject (Device_Item_Limits, R.Inconsistent_Response);
               end if;
               for I in 1 .. Dim loop
                  if At_Position (Local_Size, I) > Work_Size (Sizes.Value (I)) then
                     return Reject (Device_Item_Limits);
                  end if;
               end loop;
            end;
            declare
               Size : constant DD.Sizes.Result := DD.Max_Work_Group_Size (Device, Info);
            begin
               if Size.Kind /= R.Success then
                  return Reject (Device_Group_Limit, Size.Kind, Size.Status);
               elsif Work_Size (Size.Value) not in 1 .. Device_Max then
                  return Reject (Device_Group_Limit, R.Inconsistent_Response);
               elsif Local_Count > Work_Size (Size.Value) then
                  return Reject (Device_Group_Limit);
               end if;
            end;
            declare
               Size : constant K.Sizes.Result := K.Work_Group_Size (Item, Device, Info);
            begin
               if Size.Kind /= R.Success then
                  return Reject (Kernel_Group_Limit, Size.Kind, Size.Status);
               elsif Work_Size (Size.Value) not in 1 .. Device_Max then
                  return Reject (Kernel_Group_Limit, R.Inconsistent_Response);
               elsif Local_Count > Work_Size (Size.Value) then
                  return Reject (Kernel_Group_Limit);
               end if;
            end;
         end if;
      end;

      declare
         Required : constant K.Dimension_Results.Result := K.Compile_Work_Group_Size (Item, Device, Info);
      begin
         if Required.Kind /= R.Success then
            return Reject (Required_Group, Required.Kind, Required.Status);
         elsif (for some Size of Required.Value => Size /= 0) then
            if (for some Size of Required.Value => Work_Size (Size) not in 1 .. Device_Max) then
               return Reject (Required_Group, R.Inconsistent_Response);
            elsif not Explicit_Local then
               return Reject (Required_Group);
            end if;
            for I in Required.Value'Range loop
               if Work_Size (Required.Value (I)) /= (if I <= Dim then At_Position (Local_Size, I) else 1) then
                  return Reject (Required_Group);
               end if;
            end loop;
         end if;
      end;
      declare
         Managed : constant K.Memory_Sizes.Result := K.Bound_Local_Memory_Bytes (Item);
      begin
         if Managed.Kind /= R.Success then
            return Reject (Managed_Local_Memory, Managed.Kind, Managed.Status);
         end if;
         Report.Local_Memory.Managed_Dynamic := (True, Managed.Value);
      end;
      declare
         Native : constant K.Memory_Sizes.Result := K.Local_Memory_Size (Item, Device, Info);
      begin
         if Native.Kind /= R.Success then
            return Reject (Native_Local_Memory, Native.Kind, Native.Status);
         end if;
         Report.Local_Memory.Native_Kernel := (True, Native.Value);
      end;
      declare
         Capacity : constant DD.Bytes.Result := DD.Local_Memory_Size (Device, Info);
         Native : constant Work_Size := Report.Local_Memory.Native_Kernel.Bytes;
         Dynamic : constant Work_Size := Report.Local_Memory.Managed_Dynamic.Bytes;
      begin
         if Capacity.Kind /= R.Success then
            return Reject (Device_Local_Memory, Capacity.Kind, Capacity.Status);
         end if;
         Report.Local_Memory.Device_Capacity := (True, Capacity.Value);
         if Native > Capacity.Value or else Dynamic > Capacity.Value - Native then
            Report.Local_Memory.Decision := Exceeds_Bound;
            return Reject (Local_Memory_Capacity, R.Resource_Limit);
         end if;
         Report.Local_Memory.Decision := Within_Bound;
      end;

      declare
         type Native_Vector is array (Positive range <>) of aliased CL.Size_T with Convention => C;
         Global_Native : constant Native_Vector (1 .. Dim) := [for V of Global_Size => CL.Size_T (V)];
         Offset_Native : constant Native_Vector (1 .. Global_Offset'Length) :=
           [for I in 1 .. Global_Offset'Length => CL.Size_T (At_Position (Global_Offset, I))];
         Local_Native : constant Native_Vector (1 .. Local_Size'Length) :=
           [for I in 1 .. Local_Size'Length => CL.Size_T (At_Position (Local_Size, I))];
         Code : constant CL.Int := CL.Enqueue_ND_Range_Kernel
           (Q.Borrow (Queue), K.Borrow (Item), CL.UInt (Dim),
            (if Explicit_Offset then Offset_Native (1)'Access else null), Global_Native (1)'Access,
            (if Explicit_Local then Local_Native (1)'Access else null), 0, null, null);
      begin
         Report.Validation := (Kind => R.Success, Status => <>);
         Report.Enqueue_Status := (True, Code);
         if Code /= CL.Success then
            Report.State := Enqueue_Failed;
            return Report;
         end if;
      end;
      declare
         Completion : constant CL.Int := CL.Finish (Q.Borrow (Queue));
      begin
         Report.Finish_Status := (True, Completion);
         Report.State := (if Completion = CL.Success then Completed else Completion_Unknown);
      end;
      return Report;
   end Run;
end OpenCL.Execution;