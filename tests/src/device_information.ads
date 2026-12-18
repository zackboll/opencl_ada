--  SPDX-License-Identifier: Apache-2.0

with OpenCL.Raw;

package Device_Information is
   procedure Check_Platform (Platform : OpenCL.Raw.Platform_ID);
   procedure Check_Device (Device : OpenCL.Raw.Device_ID);
end Device_Information;