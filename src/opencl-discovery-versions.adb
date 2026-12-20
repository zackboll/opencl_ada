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