--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Text_IO;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Results;

procedure OpenCL_Typed_Discovery is
   package H renames OpenCL.Discovery;
   package P renames H.Platforms;
   package D renames H.Devices;
   package R renames OpenCL.Results;
   use Ada.Text_IO;
   use type R.Outcome_Kind, D.Device_Type;

   procedure Report (Label : String; Kind : R.Outcome_Kind; Status : R.Runtime_Status) is
   begin
      Put (Standard_Error, Label & ": " & Kind'Image);
      if Status.Present then
         Put (Standard_Error, " (OpenCL status" & Status.Code'Image & ")");
      end if;
      New_Line (Standard_Error);
      if Kind not in R.No_Platforms | R.No_Matching_Devices then
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      end if;
   end Report;

   procedure Show (Label : String; Result : H.Strings.Result) is
   begin
      if Result.Kind = R.Success then
         Put_Line (Label & Result.Value);
      else
         Report (Label, Result.Kind, Result.Status);
      end if;
   end Show;

   generic
      type T is private;
      with package Results is new R.Scalars (T);
   procedure Show_Scalar (Label : String; Result : Results.Result);

   procedure Show_Scalar (Label : String; Result : Results.Result) is
   begin
      if Result.Kind = R.Success then
         Put_Line (Label & Result.Value'Image);
      else
         Report (Label, Result.Kind, Result.Status);
      end if;
   end Show_Scalar;

   procedure Show_Count is new Show_Scalar (H.Count, D.Counts);
   procedure Show_Bytes is new Show_Scalar (H.Byte_Count, D.Bytes);
   procedure Show_Size is new Show_Scalar (H.Native_Size, D.Sizes);
   procedure Show_Availability is new Show_Scalar (Boolean, D.Availability);

   procedure Show_Kind (Result : D.Types.Result) is
      Remaining : D.Device_Type;
      procedure Flag (Mask : D.Device_Type; Name : String) is
      begin
         if (Remaining and Mask) /= 0 then
            Put (" " & Name);
            Remaining := Remaining and not Mask;
         end if;
      end Flag;
   begin
      if Result.Kind /= R.Success then
         Report ("    Type", Result.Kind, Result.Status);
         return;
      end if;
      Remaining := Result.Value;
      Put ("    Type:");
      Flag (D.Default_Device, "default");
      Flag (D.CPU, "CPU");
      Flag (D.GPU, "GPU");
      Flag (D.Accelerator, "accelerator");
      Flag (D.Custom, "custom");
      if Remaining /= 0 or else Result.Value = 0 then
         Put (" (mask" & Result.Value'Image & ")");
      end if;
      New_Line;
   end Show_Kind;

   procedure Show_Device (Item : H.Device) is
      Sizes : constant D.Work_Items.Result := D.Max_Work_Item_Sizes (Item);
   begin
      Show ("  Device: ", D.Name (Item));
      Show_Kind (D.Kind (Item));
      Show_Availability ("    Available: ", D.Available (Item));
      Show_Count ("    Compute units:", D.Compute_Units (Item));
      Show_Bytes ("    Global memory (bytes):", D.Global_Memory_Size (Item));
      Show_Size ("    Max work-group size:", D.Max_Work_Group_Size (Item));
      Show_Count ("    Max work-item dimensions:", D.Max_Work_Item_Dimensions (Item));
      if Sizes.Kind = R.Success then
         Put ("    Max work-item sizes:");
         for Limit of Sizes.Value loop
            Put (Limit'Image);
         end loop;
         New_Line;
      else
         Report ("    Max work-item sizes", Sizes.Kind, Sizes.Status);
      end if;
   end Show_Device;

   Platforms : constant P.Lists.Result := P.Enumerate;
begin
   if Platforms.Kind /= R.Success then
      Report ("Platforms", Platforms.Kind, Platforms.Status);
      return;
   end if;
   for Platform of Platforms.Value loop
      Show ("Platform: ", P.Name (Platform));
      declare
         Devices : constant D.Lists.Result := D.Enumerate (Platform);
      begin
         if Devices.Kind = R.Success then
            for Device of Devices.Value loop
               Show_Device (Device);
            end loop;
         else
            Report ("  Devices", Devices.Kind, Devices.Status);
         end if;
      end;
   end loop;
end OpenCL_Typed_Discovery;