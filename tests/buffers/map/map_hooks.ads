--  SPDX-License-Identifier: Apache-2.0

package Map_Hooks is
   --  Called by the C fixture from inside a native clFinish to inject an Ada
   --  exception, qualifying exception containment in region finalization.
   procedure Raise_Error with Export, Convention => C, External_Name => "map_raise";
end Map_Hooks;
