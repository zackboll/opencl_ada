#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Qualify optional queue resolution by mutating only the production Ada body."""

from pathlib import Path
import resource
import shutil
from tempfile import TemporaryDirectory

from qualify_context_mutations import mutate
import qualify_queue_compat as compat

OWNER = "src/opencl-command_queues.adb"
NATIVE_CALL = "ID := Create_Modern (Parent, Device, Words (1)'Access, Code'Access);"
UNAVAILABLE = "Result := (Kind => R.Entry_Point_Unavailable, Status => <>);"

# The global-scope control deliberately uses the uninstrumented executable:
# only the independently preloaded decoy diagnoses the bad dispatch.
CASES = (
    ("mandatory modern import", NATIVE_CALL,
     "ID := CL.Create_Command_Queue_With_Properties (Parent, Device, Words (1)'Access, Code'Access);",
     None, False, False, r"undefined reference.*clCreateCommandQueueWithProperties"),
    ("lookup during Legacy", "when Legacy =>\n", "when Legacy =>\n"
     "            declare\n               Unexpected : constant Modern_Create := Resolve_Modern;\n"
     "               pragma Unreferenced (Unexpected);\n            begin\n               null;\n            end;\n",
     "computation", True, True, "resolver probe: lookup during Legacy-only computation"),
    ("global instead of loader scope", "Symbol (Loader, C.To_C", "Symbol (System.Null_Address, C.To_C",
     "legacy", False, True, "resolved the modern symbol outside the linked OpenCL loader"),
    ("incorrect lookup flags", "RTLD_Lazy + RTLD_Noload);", "RTLD_Lazy);",
     "modern", True, False, "resolver probe: incorrect loader lookup flags"),
    ("incorrect modern ABI forwarding", NATIVE_CALL,
     "ID := Create_Modern (Parent, CL.Null_Device, Words (1)'Access, Code'Access);",
     "modern", True, False, "compat loader: modern context, device or status pointer"),
    ("implicit legacy fallback", UNAVAILABLE,
     "ID := CL.Create_Command_Queue (Parent, Device, Flags, Code'Access);\n                  " + UNAVAILABLE,
     "legacy", True, False, "compat loader: unexpected legacy dispatch for a missing modern export"),
    ("fabricated native status", UNAVAILABLE,
     "Result := (Kind => R.Entry_Point_Unavailable, Status => (True, CL.Invalid_Operation));",
     "legacy", True, False, "missing modern export must be a local failure"),
    ("lost native failure status", NATIVE_CALL,
     NATIVE_CALL + "\n               if Code /= CL.Success then\n                  Code := CL.Invalid_Value;\n               end if;",
     "modern", True, False, "modern rejection must preserve native status"),
    ("unbalanced temporary reference", "Released : constant C.int := Close (Loader);",
     "Released : constant C.int := 0;",
     "legacy", True, False, "resolver probe: unbalanced temporary loader reference ledger"),
)


def qualify():
    original = compat.ROOT
    with TemporaryDirectory(prefix="opencl-resolver-controls-") as temp:
        root = Path(temp) / "candidate"
        root.mkdir()
        for filename in ("alire.toml", "opencl_ada.gpr"):
            shutil.copy2(original / filename, root)
        for tree in ("src", "tests/queues", "upstream/khronos/headers", "examples/vector_add/src"):
            shutil.copytree(original / tree, root / tree,
                            ignore=shutil.ignore_patterns("alire", "alire.lock", "config", "obj", "bin"))
        source = root / OWNER
        pristine = source.read_text()
        compat.ROOT, compat.QUEUE_TESTS = root, root / "tests/queues"
        try:
            fixture_dir = Path(temp) / "fixtures"
            fixture_dir.mkdir()
            fixtures = compat.Fixtures(fixture_dir)
            for label, old, new, scenario, probe, decoy, diagnostic in CASES:
                source.write_text(pristine)
                mutate(root, OWNER, ((old, new),))
                if scenario is None:
                    fixtures.build("compat", expected=diagnostic)
                else:
                    target = "computation" if scenario == "computation" else "compat"
                    executable = fixtures.build(target, probe=probe)
                    fixtures.scenario(executable, scenario, probe=probe, decoy=decoy, expected=diagnostic)
                print(f"PASS: resolver mutation {label}: {diagnostic}", flush=True)
        finally:
            compat.ROOT, compat.QUEUE_TESTS = original, original / "tests/queues"


if __name__ == "__main__":
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    qualify()