--  SPDX-License-Identifier: Apache-2.0

with Ada.Unchecked_Conversion;

package body OpenCL.Property_Lists is
   pragma Compile_Time_Error (Raw.Platform_ID'Size /= Word'Size,
                              "platform handle and property word sizes differ");

   function To_Word is new Ada.Unchecked_Conversion (Raw.Platform_ID, Word);

   function Platform_Word (Item : Raw.Platform_ID) return Word is (To_Word (Item));
   --  Qualified by the C oracle, not by a signed numeric conversion. Neither
   --  this function nor the runtime fixtures dereference the converted bits.
end OpenCL.Property_Lists;