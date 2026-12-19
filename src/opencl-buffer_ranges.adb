--  SPDX-License-Identifier: Apache-2.0

package body OpenCL.Buffer_Ranges is
   package CL renames Raw;
   package D renames Discovery;
   package Q renames Command_Queues;
   package R renames Results;
   use type CL.Context, CL.Size_T, D.Byte_Count, R.Outcome_Kind;

   pragma Compile_Time_Error (CL.Size_T'Size > D.Byte_Count'Size, "size_t exceeds the Ada byte count");

   --  Both types are modular. Round-tripping detects truncation before use.
   function Fits_Native (Bytes : D.Byte_Count) return Boolean is
     (Bytes = D.Byte_Count (CL.Size_T'Mod (Bytes)));

   function Validate
     (Queue : Q.Command_Queue; Owner : Buffers.Buffer;
      Offset, Length : D.Byte_Count; Max_Transfer_Bytes : D.Native_Size;
      Budget : D.Limits) return Validation_Report
   is
      function Reject (Kind : R.Failure_Kind; Status : R.Runtime_Status := (Present => False))
                       return Validation_Report is
        ((Validation => (Kind, Status), others => <>));
   begin
      if not Q.Is_Open (Queue) or else not Buffers.Is_Open (Owner) or else Length = 0 then
         return Reject (R.Invalid_Argument);
      elsif not Fits_Native (Offset) or else not Fits_Native (Length)
        or else Length > D.Byte_Count (Max_Transfer_Bytes)
      then
         return Reject (R.Resource_Limit);
      end if;

      declare
         Start : constant CL.Size_T := CL.Size_T (Offset);
         Count : constant CL.Size_T := CL.Size_T (Length);
         Extent : constant Buffers.Sizes.Result := Buffers.Size (Owner, Budget);
      begin
         if Extent.Kind /= R.Success then
            return Reject (Extent.Kind, Extent.Status);
         elsif Start > Extent.Value or else Count > Extent.Value - Start then
            return Reject (R.Invalid_Argument);
         end if;

         declare
            Queue_Context : constant Q.Context_Identities.Result := Q.Associated_Context (Queue, Budget);
         begin
            if Queue_Context.Kind /= R.Success then
               return Reject (Queue_Context.Kind, Queue_Context.Status);
            end if;
            declare
               Memory_Context : constant Buffers.Context_Identities.Result :=
                 Buffers.Associated_Context (Owner, Budget);
            begin
               if Memory_Context.Kind /= R.Success then
                  return Reject (Memory_Context.Kind, Memory_Context.Status);
               elsif Queue_Context.Value /= Memory_Context.Value then
                  return Reject (R.Invalid_Argument);
               end if;
               return (Validation => (R.Success, (Present => False)),
                       Offset => Start, Count => Count, Context => Queue_Context.Value);
            end;
         end;
      end;
   end Validate;
end OpenCL.Buffer_Ranges;
