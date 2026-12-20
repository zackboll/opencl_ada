#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""R1 production mutations; drive the isolated discovery consumer to a named oracle."""

from pathlib import Path
import resource
from tempfile import TemporaryDirectory

from qualify_discovery_mutations import CAP, DEVICES, VERSIONS, exercise, stage

PATCH = "Patch => Patch_Number (Bits and Interfaces.Unsigned_32 (Patch_Number'Last))"
FIELDS = ("Minor => Minor_Number (Interfaces.Shift_Right (Bits, Patch_Bits)\n"
          "                                     and Interfaces.Unsigned_32 (Minor_Number'Last)),\n"
          f"              {PATCH}")
REVISION = ("(if Left_Major < Right_Major then Less\n"
            "      elsif Left_Major > Right_Major then Greater\n"
            "      elsif Left_Minor < Right_Minor then Less\n"
            "      elsif Left_Minor > Right_Minor then Greater\n"
            "      else Equal);")
TRIPLE = ("      if Revision /= Equal then\n"
          "         return Revision;\n"
          "      end if;\n"
          "      return (if Left.Patch < Right.Patch then Less elsif Left.Patch > Right.Patch then Greater else Equal);")
UNKNOWN = "if Revision = Equal then Indeterminate else Revision"
MINIMUM = "return Indeterminate;\n      end case;\n   end Meets_Minimum;"
LANGUAGE = "Has_Text : constant Boolean := Cap.At_Least (Runtime_Text.Value, 1, 1);"
READ = "Read (Call, Budget.Max_Information_Bytes, Budget.Max_Attempts, Exact_Bytes => True)"
FEATURES = ("      return Structured.Read_Inventory\n"
            "        (Item.ID, CL.Device_OpenCL_C_Features, Budget, Cap.Features, V.Core_List);")

# All changes below are to production code. Wrong-selector diagnostics include
# the expected and actual operations/selectors, not just a generic mock failure.
def mutation(label, file, old, new, diagnostic):
    return label, ((file, old, new),), diagnostic


CASES = (
    mutation("incorrect patch mask", VERSIONS, PATCH, PATCH.replace("Patch_Number'Last", "Minor_Number'Last"),
     "decode fields 2"),
    mutation("swapped minor and patch", VERSIONS, FIELDS,
     "Minor => Minor_Number (Bits and Interfaces.Unsigned_32 (Minor_Number'Last)),\n"
     "              Patch => Patch_Number (Interfaces.Shift_Right (Bits, Patch_Bits)\n"
     "                                     and Interfaces.Unsigned_32 (Minor_Number'Last))", "decode fields 2"),
    mutation("minor before major", VERSIONS, REVISION,
     "(if Left_Minor < Right_Minor then Less\n"
     "      elsif Left_Minor > Right_Minor then Greater\n"
     "      elsif Left_Major < Right_Major then Less\n"
     "      elsif Left_Major > Right_Major then Greater\n"
     "      else Equal);", "triple precedence: major"),
    mutation("patch before minor", VERSIONS, TRIPLE,
     "      if Left.Major /= Right.Major then\n         return Revision;\n"
     "      elsif Left.Patch < Right.Patch then\n         return Less;\n"
     "      elsif Left.Patch > Right.Patch then\n         return Greater;\n"
     "      end if;\n      return Revision;", "triple precedence: minor"),
    mutation("ignore patch precedence", VERSIONS, TRIPLE,
     "      return Revision;", "triple precedence: patch"),
    mutation("unknown patch is zero", VERSIONS, UNKNOWN,
     "if Revision = Equal then\n"
     "                   (if Left.Source = Legacy_Text and then Right.Source = Legacy_Text then Equal\n"
     "                    elsif Left.Source = Legacy_Text then (if Right.Version.Patch = 0 then Equal else Less)\n"
     "                    elsif Left.Version.Patch = 0 then Equal else Greater)\n"
     "                 else Revision", "report ordering 1"),
    mutation("unavailable reports compare equal", VERSIONS,
     "if Left.Source = Unavailable or else Right.Source = Unavailable then\n         return Indeterminate;",
     "if Left.Source = Unavailable or else Right.Source = Unavailable then\n"
     "         return (if Left.Source = Right.Source then Equal else Indeterminate);", "report ordering 2"),
    mutation("uncertain minimum coerced to met", VERSIONS, MINIMUM, MINIMUM.replace("Indeterminate", "Met"),
     "minimum requirement 1"),
    mutation("uncertain minimum coerced to not met", VERSIONS, MINIMUM, MINIMUM.replace("Indeterminate", "Not_Met"),
     "minimum requirement 1"),
    ("substring extension lookup", (
        (VERSIONS, "with Interfaces;", "with Ada.Strings.Fixed;\nwith Interfaces;"),
        (VERSIONS, "Image (Item.Name) = Name", "Ada.Strings.Fixed.Index (Image (Item.Name), Name) /= 0"),
    ), "1.1 extension lookup rejects substrings"),
    mutation("invent version for legacy extension", CAP, "Item.Name := US.To_Unbounded_String (Text (First .. Last));",
     "Item.Name := US.To_Unbounded_String (Text (First .. Last));\n"
     "            Item.Version := (Source => V.Core_Query, Version => (0, 0, 0));",
     "1.1 extension version is not fabricated"),
    ("use platform advertisement for device inventory", (
        (CAP, "   package body Discovery_Info is",
         "   Platform_Advertised : Boolean := False;\n\n   package body Discovery_Info is"),
        ("src/opencl-capabilities.ads", "Extensions_Core, Extensions_KHR : Selector;",
         "Extensions_Core, Extensions_KHR : Selector;\n      Platform_Scope : Boolean := False;"),
        ("src/opencl-discovery-platforms.adb", "      CL.Platform_Extensions_With_Version_KHR);",
         "      CL.Platform_Extensions_With_Version_KHR, Platform_Scope => True);"),
        (CAP, "            if Legacy.Kind /= R.Success or else\n"
              "              (not Core and then V.Find (Legacy, Extended_Name) /= V.Found)",
         "            if Platform_Scope then\n"
         "               Platform_Advertised := V.Find (Legacy, Extended_Name) = V.Found;\n"
         "            end if;\n"
         "            if Legacy.Kind /= R.Success or else\n"
         "              (not Core and then V.Find (Legacy, Extended_Name) /= V.Found and then not Platform_Advertised)"),
    ), "platform-only KHR advertisement does not authorize a device array"),
    mutation("query OpenCL C text on 1.0", DEVICES, LANGUAGE, LANGUAGE.replace("1, 1", "1, 0"),
     "expected op 3 selector 0x1030, got op 3 selector 0x103d"),
    mutation("suppress OpenCL C text on 1.1", DEVICES, LANGUAGE, LANGUAGE.replace("1, 1", "1, 2"),
     "expected op 3 selector 0x103d, got op 3 selector 0x1030"),
    ("infer fp64 from core runtime", (
        (DEVICES, "with OpenCL.Capabilities;", "with Ada.Strings.Unbounded;\nwith OpenCL.Capabilities;"),
        (DEVICES, FEATURES,
         "      declare\n"
         "         Reply : constant V.Inventory := Structured.Read_Inventory\n"
         "           (Item.ID, CL.Device_OpenCL_C_Features, Budget, Cap.Features, V.Core_List);\n"
         "      begin\n"
         "         if Reply.Kind = R.Success and then Reply.Length = 0 then\n"
         "            return (Kind => R.Success, Length => 1, Status => <>, Source => V.Core_List,\n"
         '                    Value => [(Ada.Strings.Unbounded.To_Unbounded_String ("__opencl_c_fp64"),\n'
         "                               (Source => V.Core_Query, Version => (3, 0, 0)))]);\n"
         "         end if;\n"
         "         return Reply;\n"
         "      end;"),
    ), "3.0 feature decisions follow the inventory: NOT_FOUND"),
    mutation("remove versioned allocation limit", CAP, READ,
     READ.replace("Budget.Max_Information_Bytes", "CL.Size_T'Last"), "R1 array allocation limit"),
    mutation("ignore versioned retry limit", CAP, READ, READ.replace("Budget.Max_Attempts", "3"), "R1 versioned retry limit"),
)


def main():
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    for label, changes, diagnostic in (("R1 unmodified", (), None), *CASES):
        with TemporaryDirectory(prefix="opencl-capability-r1-") as directory:
            root = Path(directory)
            stage(root)
            exercise(root, label, changes, diagnostic, args=("--r1",))
    print(f"PASS: R1 {len(CASES)} production mutations, 1 clean control; 0 fixture-model mutations")


if __name__ == "__main__":
    main()
