#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Independently exercise Linux ABI regression checks in a disposable copy."""

from pathlib import Path
import re
import shutil
import subprocess
from tempfile import TemporaryDirectory

from mutation_commands import budgeted

ROOT = Path(__file__).resolve().parents[2]


def run(args, root, expected=None):
    result = subprocess.run(budgeted(args), cwd=root, capture_output=True, text=True, timeout=180)
    output = result.stdout + result.stderr
    if expected is None:
        ok = result.returncode == 0
    else:
        ok = result.returncode != 0 and re.search(expected, output, re.I)
    if not ok:
        raise RuntimeError(f"{args}: unexpected result {result.returncode}; expected {expected!r}\n{output}")


def main():
    mutations = (
        ("width", [("type Device_Type is new Interfaces.Unsigned_64;",
                    "type Device_Type is new Interfaces.Unsigned_32;")], r"not in range of type.*Device_Type", None),
        ("signedness", [("type Device_Type is new Interfaces.Unsigned_64;",
                         "type Device_Type is new Interfaces.Integer_64;")], None, r"Ada types or constants disagree"),
        ("formal order", [("Num_Entries   : UInt;\n      Platforms     : access Platform_ID;",
                          "Platforms     : access Platform_ID;\n      Num_Entries   : UInt;")], None,
         r"clGetPlatformIDs import disagrees with the C signature"),
        ("symbol name", [('"clGetPlatformIDs"', '"clGetRenamedPlatformIDs"')],
         r"undefined reference.*clGetRenamedPlatformIDs", None),
        ("constant", [(":= -1001;", ":= -1002;")], None, r"Ada types or constants disagree"),
        ("handle size", [("Device_ID is new System.Address;", "Device_ID is new Interfaces.Unsigned_32;"),
                         ("Device_ID (System.Null_Address)", "0")], None, r"Ada types or constants disagree"),
        ("size_t width", [("subtype Size_T is Interfaces.C.size_t;",
                           "subtype Size_T is Interfaces.Unsigned_32;")], None, r"size_t layout/range"),
        ("cl_bool width", [("type Bool is new Interfaces.Unsigned_32;",
                            "type Bool is new Interfaces.Unsigned_8;")], None, r"cl_bool layout/range"),
        ("cl_ulong signedness", [("type ULong is new Interfaces.Unsigned_64;",
                                  "type ULong is new Interfaces.Integer_64;")], None, r"cl_ulong layout/range"),
        ("size output pointer indirection", [("subtype Size_T is Interfaces.C.size_t;",
                                              "subtype Size_T is Interfaces.C.size_t;\n"
                                              "   type Size_Pointer is access all Size_T with Convention => C;"),
                                             ("Param_Value_Size_Ret : access Size_T) return Int\n"
                                              '     with Import, Convention => C, External_Name => "clGetPlatformInfo";',
                                              "Param_Value_Size_Ret : access Size_Pointer) return Int\n"
                                              '     with Import, Convention => C, External_Name => "clGetPlatformInfo";')],
         r"expected an access type.*Size_Pointer|expected type .*Size_Pointer", None),
        ("platform selector identity", [("Param_Name           : Platform_Info;",
                                         "Param_Name           : Device_Info;")],
         r'expected type "Device_Info"', None),
        ("device selector identity", [("Param_Name           : Device_Info;",
                                       "Param_Name           : UInt;")], r'expected type "UInt"', None),
        ("platform info parameter order", [("Param_Name           : Platform_Info;\n"
                                             "      Param_Value_Size     : Size_T;",
                                             "Param_Value_Size     : Size_T;\n"
                                             "      Param_Name           : Platform_Info;")],
         None, r"clGetPlatformInfo import disagrees with the C signature"),
        ("device info parameter order", [("Param_Name           : Device_Info;\n"
                                           "      Param_Value_Size     : Size_T;",
                                           "Param_Value_Size     : Size_T;\n"
                                           "      Param_Name           : Device_Info;")],
         None, r"clGetDeviceInfo import disagrees with the C signature"),
        ("core version record member offset",
         [("   type Name_Version is record\n      Version : Version_Number;\n"
           "      Name    : Interfaces.C.char_array (0 .. 63);",
           "   type Name_Version is record\n      Name    : Interfaces.C.char_array (0 .. 63);\n"
           "      Version : Version_Number;")], None, r"cl_name_version record layout/stride"),
        ("KHR version record extent and stride",
         [("      Version : Version_Number_KHR;\n      Name    : Interfaces.C.char_array (0 .. 63);",
           "      Version : Version_Number_KHR;\n      Name    : Interfaces.C.char_array (0 .. 64);")],
         None, r"cl_name_version_khr record layout/stride"),
        ("platform info symbol", [('"clGetPlatformInfo"', '"clGetRenamedPlatformInfo"')],
         r"undefined reference.*clGetRenamedPlatformInfo", None),
        ("device info symbol", [('"clGetDeviceInfo"', '"clGetRenamedDeviceInfo"')],
         r"undefined reference.*clGetRenamedDeviceInfo", None),
    )
    # Each mutation starts with the input sources, not build products or the
    # artifacts/diagnostics left behind by another mutation.
    with TemporaryDirectory(prefix="opencl-abi-mutations-") as directory:
        template = Path(directory) / "pristine"
        template.mkdir()
        for filename in ("alire.toml", "opencl_ada.gpr"):
            shutil.copy2(ROOT / filename, template)
        # Build the Raw consumer and pure version decoder in isolation so
        # unrelated discovery units cannot reject an edit before the oracle.
        (template / "src").mkdir()
        for filename in ("opencl.ads", "opencl-raw.ads", "opencl-results.ads",
                         "opencl-discovery.ads", "opencl-discovery-versions.ads",
                         "opencl-discovery-versions.adb", "opencl-versions.ads"):
            shutil.copy2(ROOT / "src" / filename, template / "src")
        shutil.copytree(ROOT / "upstream/khronos/headers", template / "upstream/khronos/headers")
        shutil.copytree(ROOT / "tests/src", template / "tests/src")
        for filename in ("alire.toml", "opencl_ada_tests.gpr"):
            shutil.copy2(ROOT / "tests" / filename, template / "tests")
        for index, (label, changes, build_failure, smoke_failure) in enumerate(
                (("unmodified control", (), None, None), *mutations)):
            root = Path(directory) / f"case-{index}"
            shutil.copytree(template, root)
            spec = root / "src/opencl-raw.ads"
            modified = spec.read_text()
            for old, new in changes:
                if modified.count(old) != 1:
                    raise RuntimeError(f"{label}: mutation anchor missing or ambiguous")
                modified = modified.replace(old, new)
            spec.write_text(modified)
            vendors = root / "empty"
            vendors.mkdir()
            build = ["alr", "-n", "build", "--", "-f"]
            smoke = ["env", f"OCL_ICD_VENDORS={vendors}", "tests/bin/opencl_smoke", "--expect-no-platform"]
            run(build, root / "tests", build_failure)
            if build_failure is None:
                run(smoke, root, smoke_failure)
            outcome = ("rejected by compiler/linker" if build_failure else
                       "rejected by ABI probe" if smoke_failure else "passed")
            print(f"PASS: {label} {outcome}", flush=True)
            shutil.rmtree(root)


if __name__ == "__main__":
    main()