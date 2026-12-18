--  SPDX-License-Identifier: Apache-2.0

with OpenCL.Raw;
with System;

private package OpenCL.Property_Lists is
   --  Context lists use native signed words; queue lists use unsigned words.
   subtype Word is Raw.Intptr_T;
   generic
      type Element is private;
   package Storage is
      type Words is array (Positive range <>) of aliased Element with Convention => C;
      Width : constant Positive := Words'Component_Size / System.Storage_Unit;

      pragma Compile_Time_Error
        (Words'Component_Size /= Element'Object_Size or else
         Words'Alignment < Element'Alignment or else
         Words'Component_Size mod System.Storage_Unit /= 0,
         "OpenCL property storage must consist of contiguous aligned native elements");
   end Storage;

   function Platform_Word (Item : Raw.Platform_ID) return Word;
   --  Bit-preserving C platform-pointer to intptr_t representation bridge.
end OpenCL.Property_Lists;