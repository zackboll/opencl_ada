--  SPDX-License-Identifier: Apache-2.0

with OpenCL.Raw;

package OpenCL.Results is
   --  Common outcomes for the handwritten OpenCL APIs.

   type Outcome_Kind is
     (Success, No_Platforms, No_Matching_Devices, Runtime_Failure,
      Invalid_Argument, Resource_Limit, Inconsistent_Response, Retry_Exhausted);
   --  @enum Success A complete, validated value is available.
   --  @enum No_Platforms No visible OpenCL platform.
   --  @enum No_Matching_Devices No device matched the requested filter.
   --  @enum Runtime_Failure OpenCL returned an error not classified above.
   --  @enum Invalid_Argument The Ada binding rejected an argument locally.
   --  @enum Resource_Limit A configured or representational bound was exceeded,
   --                     or storage for the operation could not be obtained.
   --  @enum Inconsistent_Response A successful OpenCL response was malformed.
   --  @enum Retry_Exhausted Confirmed count or size changes used all attempts.

   subtype Failure_Kind is Outcome_Kind range No_Platforms .. Retry_Exhausted;
   --  Classifications which do not carry a value.

   subtype Status_Code is Raw.Int;
   --  The original signed OpenCL status code, without translation.

   type Runtime_Status (Present : Boolean := False) is record
      case Present is
         when True  => Code : Status_Code;
         when False => null;
      end case;
   end record;
   --  @field Present Whether OpenCL returned a status relevant to the outcome.
   --  @field Code The original OpenCL status, when present.

   type Outcome is record
      Kind   : Outcome_Kind := Invalid_Argument;
      Status : Runtime_Status := (Present => False);
   end record;
   --  @field Kind Binding-level classification.
   --  @field Status Optional OpenCL status; local failures never invent a code.

   generic
      type Value_Type is private;
   package Scalars is
      --  A result for a single, definite Ada value.

      type Result (Kind : Outcome_Kind := Invalid_Argument) is record
         Status : Runtime_Status := (Present => False);
         case Kind is
            when Success => Value : Value_Type;
            when Failure_Kind => null;
         end case;
      end record;
      --  @field Kind Test for Success before accessing Value.
      --  @field Status Optional original OpenCL status.
      --  @field Value The complete value, available only on success.

      function Failed (Kind : Failure_Kind; Status : Runtime_Status := (Present => False))
                       return Result;
      --  Construct a scalar failure without a value.
   private
      function Failed (Kind : Failure_Kind; Status : Runtime_Status := (Present => False))
                       return Result is
        (case Kind is
            when No_Platforms          => (Kind => No_Platforms, Status => Status),
            when No_Matching_Devices   => (Kind => No_Matching_Devices, Status => Status),
            when Runtime_Failure       => (Kind => Runtime_Failure, Status => Status),
            when Invalid_Argument      => (Kind => Invalid_Argument, Status => Status),
            when Resource_Limit         => (Kind => Resource_Limit, Status => Status),
            when Inconsistent_Response => (Kind => Inconsistent_Response, Status => Status),
            when Retry_Exhausted       => (Kind => Retry_Exhausted, Status => Status));
   end Scalars;

   generic
      type Element is private;
      type Sequence is array (Positive range <>) of Element;
   package Sequences is
      --  A result for a bounded, one-based Ada array (including String).

      type Result (Kind : Outcome_Kind; Length : Natural) is record
         Status : Runtime_Status := (Present => False);
         case Kind is
            when Success => Value : Sequence (1 .. Length);
            when Failure_Kind => null;
         end case;
      end record;
      --  @field Kind Test for Success before accessing Value.
      --  @field Length Number of elements, zero on failure.
      --  @field Status Optional original OpenCL status.
      --  @field Value The complete sequence on success, possibly empty.

      function Failed (Kind : Failure_Kind; Status : Runtime_Status := (Present => False))
                       return Result;
      --  Construct a sequence failure with zero length and no value.
   private
      function Failed (Kind : Failure_Kind; Status : Runtime_Status := (Present => False))
                       return Result is
        (case Kind is
            when No_Platforms          => (Kind => No_Platforms, Length => 0, Status => Status),
            when No_Matching_Devices   => (Kind => No_Matching_Devices, Length => 0, Status => Status),
            when Runtime_Failure       => (Kind => Runtime_Failure, Length => 0, Status => Status),
            when Invalid_Argument      => (Kind => Invalid_Argument, Length => 0, Status => Status),
            when Resource_Limit         => (Kind => Resource_Limit, Length => 0, Status => Status),
            when Inconsistent_Response => (Kind => Inconsistent_Response, Length => 0, Status => Status),
            when Retry_Exhausted       => (Kind => Retry_Exhausted, Length => 0, Status => Status));
   end Sequences;

   package Strings is new Sequences (Character, String);
   --  Common result type for Ada strings returned by OpenCL APIs.
end OpenCL.Results;