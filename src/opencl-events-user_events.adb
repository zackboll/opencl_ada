--  SPDX-License-Identifier: Apache-2.0

package body OpenCL.Events.User_Events is
   package CL renames Raw;
   package R renames Results;
   use type CL.Context, CL.Event, R.Outcome_Kind;

   No_Status : constant R.Runtime_Status := (Present => False);
   --  clCreateUserEvent must overwrite this.
   Unwritten : constant CL.Int := CL.Int'First;

   function Failure (Code : CL.Int) return R.Outcome is ((R.Runtime_Failure, (True, Code)));

   function Is_Open (Owner : User_Event) return Boolean is (Owner.Current /= Closed);
   function Borrow (Owner : User_Event) return Identity is (Owner.Item);
   function State (Owner : User_Event) return Signal_State is (Owner.Current);

   function Execution_Status (Owner : User_Event; Budget : Discovery.Limits := Discovery.Default_Limits)
                              return Execution_Statuses.Result is (Execution_Status (Owner.Item, Budget));

   procedure Create (Owner : in out User_Event; On_Context : Contexts.Context; Result : out R.Outcome) is
      Parent : constant CL.Context := Contexts.Borrow (On_Context);
      Code : aliased CL.Int := Unwritten;
      ID : CL.Event;
   begin
      if Is_Open (Owner) or else Parent = CL.Null_Context then
         Result := (R.Invalid_Argument, No_Status);
         return;
      end if;
      ID := CL.Create_User_Event (Parent, Code'Access);
      if Code = Unwritten then
         Result := (R.Inconsistent_Response, No_Status);
      elsif (ID = CL.Null_Event) = (Code = CL.Success) then
         --  A contradictory result does not transfer ownership.
         Result := (R.Inconsistent_Response, (True, Code));
      elsif Code = CL.Success then
         Owner.Item := (ID => ID);
         Owner.Current := Unsignaled;
         Result := (R.Success, No_Status);
      else
         Result := Failure (Code);
      end if;
   end Create;

   --  Only an accepted native status resolves the owner.
   procedure Signal (Owner : in out User_Event; Status : CL.Int; Resolved : Signal_State; Result : out R.Outcome) is
      Code : CL.Int;
   begin
      if Owner.Current /= Unsignaled then
         Result := (R.Invalid_Argument, No_Status);
         return;
      end if;
      Code := CL.Set_User_Event_Status (Owner.Item.ID, Status);
      if Code = CL.Success then
         Owner.Current := Resolved;
         Result := (R.Success, (True, Code));
      else
         Result := Failure (Code);
      end if;
   end Signal;

   procedure Complete (Owner : in out User_Event; Result : out R.Outcome) is
   begin
      Signal (Owner, CL.Complete, Completed, Result);
   end Complete;

   procedure Fail (Owner : in out User_Event; Status : CL.Int; Result : out R.Outcome) is
   begin
      if Status >= 0 then
         Result := (R.Invalid_Argument, No_Status);
         return;
      end if;
      Signal (Owner, Status, Failed, Result);
   end Fail;

   procedure Close (Owner : in out User_Event; Result : out R.Outcome) is
      Code : CL.Int;
   begin
      if Owner.Current = Closed then
         Result := (R.Success, No_Status);
         return;
      end if;
      if Owner.Current = Unsignaled then
         --  Only a confirmed terminal status permits release.
         declare
            Status : constant Execution_Statuses.Result := Execution_Status (Owner.Item);
         begin
            if Status.Kind /= R.Success then
               Result := (Status.Kind, Status.Status);
               return;
            end if;
            case Status.Value.State is
               when Execution_State'(Complete) => Owner.Current := Completed;
               when Execution_State'(Failed)   => Owner.Current := Failed;
               when others =>
                  Result := (R.Invalid_Argument, No_Status);
                  return;
            end case;
         end;
      end if;
      Code := CL.Release_Event (Owner.Item.ID);
      if Code = CL.Success then
         Owner.Item := (ID => CL.Null_Event);
         Owner.Current := Closed;
         Result := (R.Success, No_Status);
      else
         Result := Failure (Code);
      end if;
   end Close;

   overriding procedure Finalize (Owner : in out User_Event) is
      Ignored : R.Outcome;
   begin
      if Owner.Current = Unsignaled then
         Fail (Owner, Finalization_Status, Ignored);
      end if;
      --  After a refused signal, Close releases only a confirmed terminal
      --  event; otherwise the reference is abandoned. Nothing waits.
      Close (Owner, Ignored);
   exception
      when others => null;
   end Finalize;
end OpenCL.Events.User_Events;
