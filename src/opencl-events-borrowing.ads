--  SPDX-License-Identifier: Apache-2.0

package OpenCL.Events.Borrowing is
   --  Low-level bridge for event identities, not adoption or reference transfer.

   function Borrow (Item : Identity) return Raw.Event;
   --  Expose the exact borrowed native event identity.
   --  @param Item A borrowed event identity, possibly null.
   --  @return Its exact native handle. This view does not authorize release.

   function View (Item : Raw.Event) return Identity;
   --  Wrap a native event handle as a borrowed identity.
   --  @param Item A trusted handle from the same loader, possibly null. The
   --              caller guarantees native lifetime and synchronizes release.
   --  @return A borrowed identity with no ownership or lifetime extension.

private
   function Borrow (Item : Identity) return Raw.Event is (Item.ID);
   --  @exclude
   --  @param Item A borrowed event identity.
   --  @return Its native handle.
   function View (Item : Raw.Event) return Identity is ((ID => Item));
   --  @exclude
   --  @param Item A borrowed native handle.
   --  @return Its managed identity view.
end OpenCL.Events.Borrowing;