--  SPDX-License-Identifier: Apache-2.0

with OpenCL.Discovery;
with OpenCL.Raw;

package Discovery_Capability_Live is
   procedure Compare (Item : OpenCL.Discovery.Platform; ID : OpenCL.Raw.Platform_ID);
   procedure Compare (Item : OpenCL.Discovery.Device; ID : OpenCL.Raw.Device_ID);
end Discovery_Capability_Live;