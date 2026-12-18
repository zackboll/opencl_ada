--  SPDX-License-Identifier: Apache-2.0

package OpenCL.Discovery.Platforms is
   --  Enumeration and typed information for borrowed platform identities.

   type Platform_List is array (Positive range <>) of Platform;
   --  One-based platform identities in runtime enumeration order.

   package Lists is new Results.Sequences (Platform, Platform_List);
   --  Result of enumerating the visible platforms.

   function Enumerate (Budget : Limits := Default_Limits) return Lists.Result;
   --  Enumerate all visible platforms, without selecting any one platform.

   function Name (Item : Platform; Budget : Limits := Default_Limits)
                  return Strings.Result;
   --  Query the platform name.

   function Vendor (Item : Platform; Budget : Limits := Default_Limits)
                    return Strings.Result;
   --  Query the platform vendor name.

   function Version (Item : Platform; Budget : Limits := Default_Limits)
                     return Strings.Result;
   --  Query the OpenCL version string reported by the platform.

   function Profile (Item : Platform; Budget : Limits := Default_Limits)
                     return Strings.Result;
   --  Query the OpenCL profile string reported by the platform.

   function Extensions (Item : Platform; Budget : Limits := Default_Limits)
                        return Strings.Result;
   --  Query the space-separated extension string without parsing it.
end OpenCL.Discovery.Platforms;