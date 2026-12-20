--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Unbounded;
with OpenCL.Raw;
with OpenCL.Results;

package OpenCL.Discovery.Versions is
   --  Structured OpenCL versions and exact-name capability inventories.

   subtype Major_Number is Natural range 0 .. 2 ** Natural (Raw.Version_Major_Bits) - 1;
   --  The unsigned major field of a packed OpenCL version.
   subtype Minor_Number is Natural range 0 .. 2 ** Natural (Raw.Version_Minor_Bits) - 1;
   --  The unsigned minor field of a packed OpenCL version.
   subtype Patch_Number is Natural range 0 .. 2 ** Natural (Raw.Version_Patch_Bits) - 1;
   --  The unsigned patch field of a packed OpenCL version.

   type Version_Triple is record
      Major : Major_Number := 0;
      Minor : Minor_Number := 0;
      Patch : Patch_Number := 0;
   end record;
   --  All fields of a packed version, including a reported zero patch.
   --  @field Major Major version.
   --  @field Minor Minor version.
   --  @field Patch Patch version.

   type Comparison is (Less, Equal, Greater, Indeterminate);
   --  Ordering of two version observations.
   --  @enum Less The left version is earlier.
   --  @enum Equal All three known numeric fields agree.
   --  @enum Greater The left version is later.
   --  @enum Indeterminate The available fields do not determine the ordering.

   subtype Complete_Comparison is Comparison range Less .. Greater;
   --  Ordering for fully specified numeric versions.

   function Compare (Left, Right : Version_Triple) return Complete_Comparison;
   --  Compare major, then minor, then patch. Equal is equivalent to Ada's
   --  componentwise equality for Version_Triple.
   --  @param Left The first numeric version.
   --  @param Right The second numeric version.
   --  @return The lexicographic ordering of the three fields.

   function Decode (Packed : Raw.Version_Number) return Version_Triple;
   --  Decode the Khronos 10/10/12-bit representation without sign extension.
   --  @param Packed The unsigned native version word.
   --  @return The three independent version fields.

   type Version_Source is (Unavailable, Legacy_Text, Core_Query, KHR_Query);
   --  Provenance of the reported version.
   --  @enum Unavailable There is no reported version.
   --  @enum Legacy_Text Only the major and minor version are known.
   --  @enum Core_Query A core numeric selector supplied the packed version.
   --  @enum KHR_Query The extended-versioning extension supplied the packed version.

   type Report (Source : Version_Source := Unavailable) is record
      case Source is
         when Unavailable => null;
         when Legacy_Text =>
            Major : Major_Number;
            Minor : Minor_Number;
         when Core_Query | KHR_Query =>
            Version : Version_Triple;
      end case;
   end record;
   --  A version observation. No synthetic patch is supplied for legacy text.
   --  @field Source Provenance and availability of the version fields.
   --  @field Major Major version parsed from text.
   --  @field Minor Minor version parsed from text.
   --  @field Version Numeric version, including its reported patch.

   function Compare (Left, Right : Report) return Comparison;
   --  A known major or minor difference determines ordering even without a
   --  patch. If both revisions match, both patches must be known, including
   --  a reported zero. Core and KHR provenance do not affect ordering.
   --  Ada equality of Report still compares its representation, including
   --  provenance; use this operation for version equality.
   --  @param Left The first observation.
   --  @param Right The second observation.
   --  @return The ordering, or Indeterminate if either version is unavailable
   --          or the revisions match and either patch is unknown.

   type Requirement_Result is (Met, Not_Met, Indeterminate);
   --  Whether a version observation establishes a minimum requirement.
   --  @enum Met Every version consistent with the observation meets the minimum.
   --  @enum Not_Met No version consistent with the observation meets the minimum.
   --  @enum Indeterminate The observation does not establish either answer.

   function Meets_Minimum (Observed : Report; Major : Major_Number; Minor : Minor_Number)
                           return Requirement_Result;
   --  Check a major/minor minimum, ignoring patch. This does not establish
   --  support for any optional OpenCL capability.
   --  @param Observed The reported version.
   --  @param Major The required major number.
   --  @param Minor The required minor number within that major version.
   --  @return Met for an equal or later revision, Not_Met for an earlier one,
   --          or Indeterminate for an unavailable observation.

   function Meets_Minimum (Observed : Report; Minimum : Version_Triple) return Requirement_Result;
   --  Check a full minimum. When the revisions match and the observed patch
   --  is unknown, every possible patch meets a minimum patch of zero. A
   --  positive minimum patch is indeterminate. This does not assign a patch
   --  to the observation or establish support for an optional capability.
   --  @param Observed The reported version.
   --  @param Minimum The required major, minor and patch fields.
   --  @return Met or Not_Met if the observation establishes the result;
   --          Indeterminate otherwise, including an unavailable observation.

   package Reports is new Results.Scalars (Report);
   --  A validated observation or a query/validation failure.

   subtype Capability_Name is Ada.Strings.Unbounded.Unbounded_String;
   --  A capability name copied out of native storage.

   function Image (Value : Capability_Name) return String
     renames Ada.Strings.Unbounded.To_String;
   --  Return the one-based, case-preserving name without padding or NUL.
   --  @param Value A name from an inventory entry.
   --  @return The exact name.

   type Entry_Info is record
      Name    : Capability_Name;
      Version : Report;
   end record;
   --  One reported extension, OpenCL C version or OpenCL C feature.
   --  @field Name Exact name reported by the implementation.
   --  @field Version Version provenance; legacy extension names have no version.

   type Entry_List is array (Positive range <>) of Entry_Info;
   --  One-based capability entries. Do not depend on the entry order.

   type Inventory_Source is (Unavailable, Legacy_List, Core_List, KHR_List);
   --  Distinguishes an unavailable inventory from a supported, empty one.
   --  @enum Unavailable The selector is not applicable to this implementation.
   --  @enum Legacy_List Entries are from the legacy extension string.
   --  @enum Core_List Entries are from a core versioned array selector.
   --  @enum KHR_List Entries are from an extended-versioning array selector.

   type Inventory (Kind : Results.Outcome_Kind; Length : Natural) is record
      Status : Results.Runtime_Status := (Present => False);
      case Kind is
         when Results.Success =>
            Source : Inventory_Source;
            Value  : Entry_List (1 .. Length);
         when Results.Failure_Kind => null;
      end case;
   end record;
   --  A complete inventory observation or a failure without partial entries.
   --  @field Kind Whether an observation was completed.
   --  @field Length Number of entries, zero if unavailable or failed.
   --  @field Status Original OpenCL status when relevant to a failure.
   --  @field Source Availability and provenance of the entries on success.
   --  @field Value Complete entries on success; empty if unavailable.

   type Match_Kind is (Found, Not_Found, Inventory_Unavailable, Inventory_Failed);
   --  The result of an exact name lookup; a miss requires an available list.
   --  @enum Found At least one entry has the exact supplied name.
   --  @enum Not_Found No entry in the available inventory has that name.
   --  @enum Inventory_Unavailable The inventory was not available to query.
   --  @enum Inventory_Failed The inventory query or validation failed.

   function Find (Within : Inventory; Name : String) return Match_Kind;
   --  Test exact case-sensitive name membership without calling the runtime.
   --  @param Within A previously queried inventory.
   --  @param Name The complete spelling, not a substring or prefix.
   --  @return Whether there was a match, a miss, unavailability or failure.
end OpenCL.Discovery.Versions;