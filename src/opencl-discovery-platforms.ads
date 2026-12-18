--  SPDX-License-Identifier: Apache-2.0

package OpenCL.Discovery.Platforms is
   --  Enumeration and typed information for borrowed platform identities.

   type Platform_List is array (Positive range <>) of Platform;
   --  One-based platform identities in runtime enumeration order.

   package Lists is new Results.Sequences (Platform, Platform_List);
   --  Result of enumerating the visible platforms.

   function Enumerate (Budget : Limits := Default_Limits) return Lists.Result;
   --  Enumerate all visible platforms, without selecting any one platform.
   --  @param Budget Count bound and maximum number of fill attempts.
   --  @return The borrowed platforms, No_Platforms, or another failure.

   function Name (Item : Platform; Budget : Limits := Default_Limits)
                  return Strings.Result;
   --  Query the platform name.
   --  @param Item A borrowed platform identity.
   --  @param Budget Information byte bound and maximum fill attempts.
   --  @return The validated name or a failure.

   function Vendor (Item : Platform; Budget : Limits := Default_Limits)
                    return Strings.Result;
   --  Query the platform vendor name.
   --  @param Item A borrowed platform identity.
   --  @param Budget Information byte bound and maximum fill attempts.
   --  @return The validated vendor name or a failure.

   function Version (Item : Platform; Budget : Limits := Default_Limits)
                     return Strings.Result;
   --  Query the OpenCL version string reported by the platform.
   --  @param Item A borrowed platform identity.
   --  @param Budget Information byte bound and maximum fill attempts.
   --  @return The validated version string or a failure.

   function Profile (Item : Platform; Budget : Limits := Default_Limits)
                     return Strings.Result;
   --  Query the OpenCL profile string reported by the platform.
   --  @param Item A borrowed platform identity.
   --  @param Budget Information byte bound and maximum fill attempts.
   --  @return The validated profile string or a failure.

   function Extensions (Item : Platform; Budget : Limits := Default_Limits)
                        return Strings.Result;
   --  Query the space-separated extension string without parsing it.
   --  @param Item A borrowed platform identity.
   --  @param Budget Information byte bound and maximum fill attempts.
   --  @return The validated extension string or a failure.
end OpenCL.Discovery.Platforms;