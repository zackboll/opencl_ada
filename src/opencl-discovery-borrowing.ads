--  SPDX-License-Identifier: Apache-2.0

package OpenCL.Discovery.Borrowing is
   --  Low-level identity bridge. No operation acquires or transfers a native
   --  reference or authorizes releasing a borrowed handle.

   function Borrow (Item : Platform) return Raw.Platform_ID;
   --  @param Item A discovered platform (default maps to null).
   --  @return The exact borrowed handle, not a new reference.

   function Borrow (Item : Device) return Raw.Device_ID;
   --  @param Item A discovered device (default maps to null).
   --  @return The exact borrowed handle, not a new reference.

   function View (Item : Raw.Device_ID) return Device;
   --  Wrap an identity obtained from the same loader, e.g. a context query.
   --  The caller must guarantee the handle is live for all uses of the view.
   --  @param Item A trusted borrowed device handle (null maps to invalid).
   --  @return A borrowed view with no ownership or lifetime extension.
private
   function Borrow (Item : Platform) return Raw.Platform_ID is (Item.ID);
   function Borrow (Item : Device) return Raw.Device_ID is (Item.ID);
   function View (Item : Raw.Device_ID) return Device is ((ID => Item));
end OpenCL.Discovery.Borrowing;