--  SPDX-License-Identifier: Apache-2.0

with Interfaces;

package body OpenCL.Discovery.Versions is
   use type Interfaces.Unsigned_32;

   function Decode (Packed : Raw.Version_Number) return Version_Triple is
      Bits : constant Interfaces.Unsigned_32 := Interfaces.Unsigned_32 (Packed);
      Patch_Bits : constant Natural := Natural (Raw.Version_Patch_Bits);
      Minor_Bits : constant Natural := Natural (Raw.Version_Minor_Bits);
   begin
      return (Major => Major_Number (Interfaces.Shift_Right (Bits, Minor_Bits + Patch_Bits)),
              Minor => Minor_Number (Interfaces.Shift_Right (Bits, Patch_Bits)
                                     and Interfaces.Unsigned_32 (Minor_Number'Last)),
              Patch => Patch_Number (Bits and Interfaces.Unsigned_32 (Patch_Number'Last)));
   end Decode;

   function Compare_Revision
     (Left_Major, Right_Major : Major_Number; Left_Minor, Right_Minor : Minor_Number)
      return Complete_Comparison is
     (if Left_Major < Right_Major then Less
      elsif Left_Major > Right_Major then Greater
      elsif Left_Minor < Right_Minor then Less
      elsif Left_Minor > Right_Minor then Greater
      else Equal);

   function Compare (Left, Right : Version_Triple) return Complete_Comparison is
      Revision : constant Complete_Comparison :=
        Compare_Revision (Left.Major, Right.Major, Left.Minor, Right.Minor);
   begin
      if Revision /= Equal then
         return Revision;
      end if;
      return (if Left.Patch < Right.Patch then Less elsif Left.Patch > Right.Patch then Greater else Equal);
   end Compare;

   function Major_Of (Value : Report) return Major_Number is
     (if Value.Source = Legacy_Text then Value.Major else Value.Version.Major);
   function Minor_Of (Value : Report) return Minor_Number is
     (if Value.Source = Legacy_Text then Value.Minor else Value.Version.Minor);
   --  Call only for available observations.

   function Compare (Left, Right : Report) return Comparison is
   begin
      if Left.Source = Unavailable or else Right.Source = Unavailable then
         return Indeterminate;
      elsif Left.Source /= Legacy_Text and then Right.Source /= Legacy_Text then
         return Compare (Left.Version, Right.Version);
      end if;
      declare
         Revision : constant Complete_Comparison :=
           Compare_Revision (Major_Of (Left), Major_Of (Right), Minor_Of (Left), Minor_Of (Right));
      begin
         return (if Revision = Equal then Indeterminate else Revision);
      end;
   end Compare;

   function Meets_Minimum (Observed : Report; Major : Major_Number; Minor : Minor_Number)
                           return Requirement_Result is
   begin
      if Observed.Source = Unavailable then
         return Indeterminate;
      end if;
      return (if Compare_Revision (Major_Of (Observed), Major, Minor_Of (Observed), Minor) = Less
              then Not_Met else Met);
   end Meets_Minimum;

   function Meets_Minimum (Observed : Report; Minimum : Version_Triple) return Requirement_Result is
   begin
      case Compare (Observed, (Source => Core_Query, Version => Minimum)) is
         when Less => return Not_Met;
         when Equal | Greater => return Met;
         when Indeterminate =>
            --  Compare can be indeterminate here only if the observation is
            --  unavailable or if a legacy observation matches the revision.
            if Observed.Source = Legacy_Text and then Minimum.Patch = Patch_Number'First then
               return Met;
            end if;
            return Indeterminate;
      end case;
   end Meets_Minimum;

   function Find (Within : Inventory; Name : String) return Match_Kind is
      use type Results.Outcome_Kind;
   begin
      if Within.Kind /= Results.Success then
         return Inventory_Failed;
      elsif Within.Source = Unavailable then
         return Inventory_Unavailable;
      end if;
      return (if (for some Item of Within.Value => Image (Item.Name) = Name)
              then Found else Not_Found);
   end Find;
end OpenCL.Discovery.Versions;