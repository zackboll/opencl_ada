#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Independently exercise Linux ABI regression checks in a disposable copy."""

from pathlib import Path
import re
import shutil
import subprocess
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[2]


def run(args, root, expected=None):
    result = subprocess.run(args, cwd=root, capture_output=True, text=True, timeout=180)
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
    )
    with TemporaryDirectory(prefix="opencl-abi-mutations-") as directory:
        root = Path(directory)
        for filename in ("alire.toml", "opencl_ada.gpr"):
            shutil.copy2(ROOT / filename, root)
        shutil.copytree(ROOT / "src", root / "src")
        shutil.copytree(ROOT / "upstream/khronos/headers", root / "upstream/khronos/headers")
        shutil.copytree(ROOT / "tests/src", root / "tests/src")
        for filename in ("alire.toml", "opencl_ada_tests.gpr"):
            shutil.copy2(ROOT / "tests" / filename, root / "tests")
        spec = root / "src/opencl-raw.ads"
        pristine = spec.read_text()
        vendors = root / "empty"
        vendors.mkdir()
        build = ["alr", "-n", "build", "--", "-f"]
        smoke = ["env", f"OCL_ICD_VENDORS={vendors}", "tests/bin/opencl_smoke", "--expect-no-platform"]
        run(build, root / "tests")
        run(smoke, root)
        for label, changes, build_failure, smoke_failure in mutations:
            modified = pristine
            for old, new in changes:
                if modified.count(old) != 1:
                    raise RuntimeError(f"{label}: mutation anchor missing or ambiguous")
                modified = modified.replace(old, new)
            spec.write_text(modified)
            run(build, root / "tests", build_failure)
            if smoke_failure:
                run(smoke, root, smoke_failure)
            print(f"PASS: {label} rejected by {'compiler/linker' if build_failure else 'ABI probe'}", flush=True)
        spec.write_text(pristine)
        run(build, root / "tests")
        run(smoke, root)


if __name__ == "__main__":
    main()