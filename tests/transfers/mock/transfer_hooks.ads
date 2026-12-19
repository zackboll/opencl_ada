--  SPDX-License-Identifier: Apache-2.0

package Transfer_Hooks is
   --  Called by the C fixture from inside a native clFinish to inject an Ada
   --  exception, qualifying exception containment in finalization.
   procedure Raise_Error with Export, Convention => C, External_Name => "transfer_raise";
end Transfer_Hooks;
