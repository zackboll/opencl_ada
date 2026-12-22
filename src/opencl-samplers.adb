--  SPDX-License-Identifier: Apache-2.0

with OpenCL.Queries;
with System;

package body OpenCL.Samplers is
   package CL renames Raw;
   package D renames Discovery;
   package R renames Results;
   use type CL.Addressing_Mode, CL.Bool, CL.Context, CL.Filter_Mode, CL.Int, CL.Sampler, D.Count,
            R.Outcome_Kind;

   --  No OpenCL status uses this value; it detects an unwritten status.
   Unwritten : constant CL.Int := CL.Int'First;
   No_Status : constant R.Runtime_Status := (Present => False);

   function Is_Open (Owner : Sampler) return Boolean is (Owner.ID /= CL.Null_Sampler);
   function Borrow (Owner : Sampler) return CL.Sampler is (Owner.ID);

   function Report (Code : CL.Int) return R.Outcome is
     (if Code = CL.Success then (Kind => R.Success, Status => <>)
      else (Kind => R.Runtime_Failure, Status => (True, Code)));

   function Native (Mode : Addressing) return CL.Addressing_Mode is
     (case Mode is when None            => CL.Address_None,
                   when Clamp_To_Edge   => CL.Address_Clamp_To_Edge,
                   when Clamp           => CL.Address_Clamp,
                   when Repeat          => CL.Address_Repeat,
                   when Mirrored_Repeat => CL.Address_Mirrored_Repeat);

   function Native (Filter : Filtering) return CL.Filter_Mode is
     (case Filter is when Nearest => CL.Filter_Nearest, when Linear => CL.Filter_Linear);

   procedure Create
     (Owner : in out Sampler; On_Context : Contexts.Context; Normalized : Boolean;
      Mode : Addressing; Filter : Filtering; Result : out R.Outcome)
   is
      Parent : constant CL.Context := Contexts.Borrow (On_Context);
      Code : aliased CL.Int := Unwritten;
      ID : CL.Sampler;
   begin
      if Is_Open (Owner) or else Parent = CL.Null_Context
        or else (not Normalized and then Mode in Repeat | Mirrored_Repeat)
      then
         Result := (Kind => R.Invalid_Argument, Status => <>);
         return;
      end if;
      ID := CL.Create_Sampler
        (Parent, (if Normalized then CL.True_Value else CL.False_Value), Native (Mode), Native (Filter),
         Code'Access);
      if Code = Unwritten then
         Result := (Kind => R.Inconsistent_Response, Status => <>);
      elsif (ID = CL.Null_Sampler) = (Code = CL.Success) then
         --  A contradictory result does not transfer ownership.
         Result := (Kind => R.Inconsistent_Response, Status => (True, Code));
      elsif Code = CL.Success then
         Owner.ID := ID;
         Result := Report (Code);
      else
         Result := Report (Code);
      end if;
   end Create;

   procedure Close (Owner : in out Sampler; Result : out R.Outcome) is
   begin
      if Is_Open (Owner) then
         Result := Report (CL.Release_Sampler (Owner.ID));
         if Result.Kind = R.Success then
            Owner.ID := CL.Null_Sampler;
         end if;
      else
         Result := Report (CL.Success);
      end if;
   end Close;

   overriding procedure Finalize (Owner : in out Sampler) is
      Ignored : R.Outcome;
   begin
      Close (Owner, Ignored);
   exception
      when others => null;
   end Finalize;

   --  Metadata -----------------------------------------------------------------

   generic
      type Value_Type is private;
      Initial : Value_Type;
      with function Valid (Value : Value_Type) return Boolean;
      with package Output is new R.Scalars (Value_Type);
      Selector : CL.Sampler_Info;
   function Sampler_Info (Owner : Sampler; Budget : D.Limits) return Output.Result;

   function Sampler_Info (Owner : Sampler; Budget : D.Limits) return Output.Result is
      function Fetch is new Queries.Read_Fixed (Value_Type, Initial, Valid, Output);
      function Query (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T) return CL.Int is
        (CL.Get_Sampler_Info (Owner.ID, Selector, Capacity, Data, Written));
   begin
      if not Is_Open (Owner) then
         return Output.Failed (R.Invalid_Argument);
      end if;
      return Fetch (Query'Access, Budget.Max_Information_Bytes);
   end Sampler_Info;

   package Native_Bools is new R.Scalars (CL.Bool);
   package Native_Addressing is new R.Scalars (CL.Addressing_Mode);
   package Native_Filtering is new R.Scalars (CL.Filter_Mode);

   --  Each initial value is one the validity test rejects, so a reply that
   --  claims a width without writing is not mistaken for data.
   function Live_Count (Value : D.Count) return Boolean is (Value /= 0);
   function Live_Context (Value : Context_Identity) return Boolean is (Value /= CL.Null_Context);
   function Known_Bool (Value : CL.Bool) return Boolean is
     (Value = CL.False_Value or else Value = CL.True_Value);
   function Known_Addressing (Value : CL.Addressing_Mode) return Boolean is
     (for some Mode in Addressing => Native (Mode) = Value);
   function Known_Filtering (Value : CL.Filter_Mode) return Boolean is
     (for some Filter in Filtering => Native (Filter) = Value);

   function Fetch_Count is new Sampler_Info (D.Count, 0, Live_Count, Counts, CL.Sampler_Reference_Count);
   function Fetch_Context is new Sampler_Info
     (Context_Identity, CL.Null_Context, Live_Context, Context_Identities, CL.Sampler_Context);
   function Fetch_Normalized is new Sampler_Info
     (CL.Bool, CL.Bool'Last, Known_Bool, Native_Bools, CL.Sampler_Normalized_Coords);
   function Fetch_Addressing is new Sampler_Info
     (CL.Addressing_Mode, 0, Known_Addressing, Native_Addressing, CL.Sampler_Addressing_Mode);
   function Fetch_Filtering is new Sampler_Info
     (CL.Filter_Mode, 0, Known_Filtering, Native_Filtering, CL.Sampler_Filter_Mode);

   function Reference_Count (Owner : Sampler; Budget : D.Limits := D.Default_Limits) return Counts.Result is
   begin
      return Fetch_Count (Owner, Budget);
   end Reference_Count;

   function Associated_Context (Owner : Sampler; Budget : D.Limits := D.Default_Limits)
                                return Context_Identities.Result is
   begin
      return Fetch_Context (Owner, Budget);
   end Associated_Context;

   function Normalized_Coordinates (Owner : Sampler; Budget : D.Limits := D.Default_Limits)
                                    return Flags.Result
   is
      Reply : constant Native_Bools.Result := Fetch_Normalized (Owner, Budget);
   begin
      if Reply.Kind /= R.Success then
         return Flags.Failed (Reply.Kind, Reply.Status);
      end if;
      return (Kind => R.Success, Status => No_Status, Value => Reply.Value = CL.True_Value);
   end Normalized_Coordinates;

   function Addressing_Mode (Owner : Sampler; Budget : D.Limits := D.Default_Limits)
                             return Addressing_Modes.Result
   is
      Reply : constant Native_Addressing.Result := Fetch_Addressing (Owner, Budget);
   begin
      if Reply.Kind /= R.Success then
         return Addressing_Modes.Failed (Reply.Kind, Reply.Status);
      end if;
      for Mode in Addressing loop
         if Native (Mode) = Reply.Value then
            return (Kind => R.Success, Status => No_Status, Value => Mode);
         end if;
      end loop;
      return Addressing_Modes.Failed (R.Inconsistent_Response);
   end Addressing_Mode;

   function Filter_Mode (Owner : Sampler; Budget : D.Limits := D.Default_Limits) return Filter_Modes.Result is
      Reply : constant Native_Filtering.Result := Fetch_Filtering (Owner, Budget);
   begin
      if Reply.Kind /= R.Success then
         return Filter_Modes.Failed (Reply.Kind, Reply.Status);
      end if;
      for Filter in Filtering loop
         if Native (Filter) = Reply.Value then
            return (Kind => R.Success, Status => No_Status, Value => Filter);
         end if;
      end loop;
      return Filter_Modes.Failed (R.Inconsistent_Response);
   end Filter_Mode;
end OpenCL.Samplers;
