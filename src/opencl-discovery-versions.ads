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