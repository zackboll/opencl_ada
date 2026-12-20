--  SPDX-License-Identifier: Apache-2.0

with Ada.Unchecked_Conversion;
with Interfaces.C;
with OpenCL.Discovery.Borrowing;
with OpenCL.Property_Lists;
with OpenCL.Queries;
with System;

package body OpenCL.Command_Queues is
   package CL renames Raw;
   package D renames Discovery;
   package Views renames D.Borrowing;
   package R renames Results;
   use type CL.Command_Queue, CL.Command_Queue_Properties, CL.Context, CL.Device_ID,
            CL.Int, CL.Size_T, R.Outcome_Kind;

   package Queue_Lists is new Property_Lists.Storage (CL.Queue_Properties);
   Word_Count : constant := 3;
   subtype Host_List is Queue_Lists.Words (1 .. Word_Count);

   --  As with context creation, this sentinel is not an OpenCL status.
   Unwritten : constant CL.Int := CL.Int'First;

   type Modern_Create is access function
     (Parent : CL.Context; Device : CL.Device_ID; Property_List : access constant CL.Queue_Properties;
      Code : access CL.Int) return CL.Command_Queue
     with Convention => C;

   function Resolve_Modern return Modern_Create is
      use type System.Address;
      package C renames Interfaces.C;
      use type C.int;

      function Open (Name : C.char_array; Mode : C.int) return System.Address
        with Import, Convention => C, External_Name => "dlopen";
      function Symbol (Handle : System.Address; Name : C.char_array) return System.Address
        with Import, Convention => C, External_Name => "dlsym";
      function Close (Handle : System.Address) return C.int
        with Import, Convention => C, External_Name => "dlclose";
      pragma Linker_Options ("-ldl");

      pragma Compile_Time_Error (System.Address'Size /= Modern_Create'Size,
                                 "Incompatible Linux function pointer representation");
      function To_Function is new Ada.Unchecked_Conversion (System.Address, Modern_Create);

      --  Linux/glibc <dlfcn.h> flags. Acquire only the already linked loader;
      --  never load a second OpenCL library or search the global scope.
      RTLD_Lazy   : constant C.int := 1;
      RTLD_Noload : constant C.int := 4;
      Loader : constant System.Address := Open (C.To_C ("libOpenCL.so.1"), RTLD_Lazy + RTLD_Noload);
   begin
      if Loader = System.Null_Address then
         return null;
      end if;

      declare
         Address : constant System.Address := Symbol (Loader, C.To_C ("clCreateCommandQueueWithProperties"));
         Released : constant C.int := Close (Loader);
         pragma Unreferenced (Released);
      begin
         --  Drop just the temporary reference; the linked loader and its
         --  dependencies remain resident. No address or mutable state is cached.
         return (if Address = System.Null_Address then null else To_Function (Address));
      end;
   end Resolve_Modern;

   function Is_Open (Owner : Command_Queue) return Boolean is (Owner.ID /= CL.Null_Command_Queue);
   function Borrow (Owner : Command_Queue) return CL.Command_Queue is (Owner.ID);
   function Borrow (Item : Context_Identity) return CL.Context is (Item);

   function Report (Code : CL.Int) return R.Outcome is
     (if Code = CL.Success then (Kind => R.Success, Status => <>)
      else (Kind => R.Runtime_Failure, Status => (True, Code)));

   procedure Create
     (Owner : in out Command_Queue; On_Context : Contexts.Context;
      On_Device : D.Device; Options : Host_Properties; Path : Creation_Path;
      Result : out R.Outcome; Budget : D.Limits := D.Default_Limits)
   is
      Parent : constant CL.Context := Contexts.Borrow (On_Context);
      Device : constant CL.Device_ID := Views.Borrow (On_Device);
      Flags  : constant Property_Mask :=
        (if Options.Out_Of_Order then CL.Queue_Out_Of_Order_Exec_Mode_Enable else 0) or
        (if Options.Profiling then CL.Queue_Profiling_Enable else 0);
      Code : aliased CL.Int := Unwritten;
      ID   : CL.Command_Queue;
   begin
      if Is_Open (Owner) or else Parent = CL.Null_Context or else Device = CL.Null_Device then
         Result := (Kind => R.Invalid_Argument, Status => <>);
         return;
      end if;
      case Path is
         when Legacy =>
            ID := CL.Create_Command_Queue (Parent, Device, Flags, Code'Access);
         when With_Properties =>
            if Budget.Max_Information_Bytes / CL.Size_T (Queue_Lists.Width) < Word_Count then
               Result := (Kind => R.Resource_Limit, Status => <>);
               return;
            end if;
            declare
               Create_Modern : constant Modern_Create := Resolve_Modern;
               Words : aliased constant Host_List := [CL.Queue_Properties_Key, CL.Queue_Properties (Flags), 0];
            begin
               if Create_Modern = null then
                  Result := (Kind => R.Entry_Point_Unavailable, Status => <>);
                  return;
               end if;
               ID := Create_Modern (Parent, Device, Words (1)'Access, Code'Access);
            end;
      end case;

      if Code = Unwritten then
         Result := (Kind => R.Inconsistent_Response, Status => <>);
      elsif (ID = CL.Null_Command_Queue) = (Code = CL.Success) then
         --  A non-null failure result does not transfer a reference.
         Result := (Kind => R.Inconsistent_Response, Status => (True, Code));
      elsif Code = CL.Success then
         Owner.ID := ID;
         Result := Report (Code);
      else
         Result := Report (Code);
      end if;
   end Create;

   procedure Close (Owner : in out Command_Queue; Result : out R.Outcome) is
   begin
      if Is_Open (Owner) then
         Result := Report (CL.Release_Command_Queue (Owner.ID));
         if Result.Kind = R.Success then
            Owner.ID := CL.Null_Command_Queue;
         end if;
      else
         Result := Report (CL.Success);
      end if;
   end Close;

   overriding procedure Finalize (Owner : in out Command_Queue) is
      Ignored : R.Outcome;
   begin
      Close (Owner, Ignored);
   exception
      when others => null;
   end Finalize;

   function Live_Context (ID : CL.Context) return Boolean is (ID /= CL.Null_Context);
   function Live_Device (ID : CL.Device_ID) return Boolean is (ID /= CL.Null_Device);
   package Native_Devices is new R.Scalars (CL.Device_ID);
   function Read_Context is new Queries.Read_Fixed (CL.Context, CL.Null_Context, Live_Context, Context_Identities);
   function Read_Device is new Queries.Read_Fixed (CL.Device_ID, CL.Null_Device, Live_Device, Native_Devices);
   package UInt_Query is new Queries.Fixed (CL.UInt);
   package Mask_Query is new Queries.Fixed (Property_Mask);

   function Associated_Context (Owner : Command_Queue; Budget : D.Limits := D.Default_Limits)
                               return Context_Identities.Result
   is
      function Query (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
                      return CL.Int is (CL.Get_Command_Queue_Info (Owner.ID, CL.Queue_Context, Capacity, Data, Written));
   begin
      if not Is_Open (Owner) then
         return Context_Identities.Failed (R.Invalid_Argument);
      end if;
      return Read_Context (Query'Access, Budget.Max_Information_Bytes);
   end Associated_Context;

   function Associated_Device (Owner : Command_Queue; Budget : D.Limits := D.Default_Limits)
                              return Device_Identities.Result
   is
      function Query (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
                      return CL.Int is (CL.Get_Command_Queue_Info (Owner.ID, CL.Queue_Device, Capacity, Data, Written));
   begin
      if not Is_Open (Owner) then
         return Device_Identities.Failed (R.Invalid_Argument);
      end if;
      declare
         Value : constant Native_Devices.Result := Read_Device (Query'Access, Budget.Max_Information_Bytes);
      begin
         if Value.Kind /= R.Success then
            return Device_Identities.Failed (Value.Kind, Value.Status);
         end if;
         return (Kind => R.Success, Status => <>, Value => Views.View (Value.Value));
      end;
   end Associated_Device;

   function Reference_Count (Owner : Command_Queue; Budget : D.Limits := D.Default_Limits) return Counts.Result is
      function Query (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T) return CL.Int is
        (CL.Get_Command_Queue_Info (Owner.ID, CL.Queue_Reference_Count, Capacity, Data, Written));
   begin
      if not Is_Open (Owner) then
         return Counts.Failed (R.Invalid_Argument);
      end if;
      declare
         Value : constant UInt_Query.Output.Result := UInt_Query.Read (Query'Access, Budget.Max_Information_Bytes);
      begin
         if Value.Kind /= R.Success then
            return Counts.Failed (Value.Kind, Value.Status);
         end if;
         return (Kind => R.Success, Status => <>, Value => D.Count (Value.Value));
      end;
   end Reference_Count;

   function Properties (Owner : Command_Queue; Budget : D.Limits := D.Default_Limits) return Masks.Result is
      function Query (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T) return CL.Int is
        (CL.Get_Command_Queue_Info (Owner.ID, CL.Queue_Properties_Info, Capacity, Data, Written));
   begin
      if not Is_Open (Owner) then
         return Masks.Failed (R.Invalid_Argument);
      end if;
      declare
         Value : constant Mask_Query.Output.Result := Mask_Query.Read (Query'Access, Budget.Max_Information_Bytes);
      begin
         if Value.Kind /= R.Success then
            return Masks.Failed (Value.Kind, Value.Status);
         end if;
         return (Kind => R.Success, Status => <>, Value => Value.Value);
      end;
   end Properties;

   procedure Flush (Owner : Command_Queue; Result : out R.Outcome) is
   begin
      Result := (if Is_Open (Owner) then Report (CL.Flush (Owner.ID))
                 else (Kind => R.Invalid_Argument, Status => <>));
   end Flush;

   procedure Finish (Owner : Command_Queue; Result : out R.Outcome) is
   begin
      Result := (if Is_Open (Owner) then Report (CL.Finish (Owner.ID))
                 else (Kind => R.Invalid_Argument, Status => <>));
   end Finish;
end OpenCL.Command_Queues;