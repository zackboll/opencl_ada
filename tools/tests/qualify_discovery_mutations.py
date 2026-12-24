#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Check the discovery fixture's identity and fill oracles in disposable builds."""

from pathlib import Path
import resource
import shutil
import subprocess
from tempfile import TemporaryDirectory

from mutation_commands import budgeted

ROOT = Path(__file__).resolve().parents[2]
FIXTURE = "tests/discovery/mock/discovery_fixture.c"
DEVICES = "src/opencl-discovery-devices.adb"
QUERIES = "src/opencl-queries.adb"
CAP = "src/opencl-capabilities.adb"
VERSIONS = "src/opencl-discovery-versions.adb"
WRAP = "Wrap (Buffer.Data (Index))"
FORWARD = "CL.Get_Device_Info (Item.ID, Selector, Capacity, Data, Written)"

MUTATIONS = (
    ("force core selector on legacy runtime", (
        (CAP, "if At_Least (Legacy.Value, 3, 0) then", "if At_Least (Legacy.Value, 1, 0) then"),
    ), "wrong operation, selector or filter"),
    ("misclassify advertised invalid-value as legacy", (
        (CAP, "return V.Reports.Failed (Numeric.Kind, Numeric.Status);",
         "if Numeric.Status.Present and then CL.\"=\" (Numeric.Status.Code, CL.Invalid_Value) then\n"
         "            return (Kind => R.Success, Status => <>, Value => Text);\n"
         "         end if;\n         return V.Reports.Failed (Numeric.Kind, Numeric.Status);"),
    ), "advertised runtime selector error is not a fallback"),
    ("ignore runtime version contradiction", (
        (CAP, "(Text.Source = V.Legacy_Text and then not Same_Revision (Text, Value))",
         "(Text.Source = V.Legacy_Text and then Value.Minor > V.Minor_Number'Last)"),
    ), "numeric/text runtime contradiction"),
    ("accept inconsistent extension sets", (
        (CAP, "not Names_Match (Legacy.Value, Modern.Value)", "Modern.Length > Budget.Max_Platforms"),
    ), "extension inventory set contradiction"),
    ("choose highest language revision", (
        (DEVICES, "if Cap.Same_Revision (Legacy.Value, Entry_Item.Version.Version) then",
         "if Entry_Item.Version.Version.Major > Legacy.Value.Major then"),
    ), "OpenCL C selects text revision, not the maximum"),
    ("conflate empty and unavailable inventories", (
        (VERSIONS, "return Inventory_Unavailable;", "return Not_Found;"),
    ), "legacy feature list is unavailable"),
    ("skip duplicate feature detection", (
        (CAP, "if not Inserted then\n                  raise Bad_Entry",
         "if not Inserted and then Kind /= Features then\n                  raise Bad_Entry"),
    ), "duplicate feature name"),
    ("accept unwritten versioned size probe", (
        (QUERIES, "elsif Require_Count and then Written = CL.Size_T'Last then",
         "elsif Require_Count and then Written = CL.Size_T'Last then\n         Bytes := 0;\n         return (Kind => R.Success, Status => No_Status);\n      elsif False then"),
    ), "missing size probe output is not an empty inventory"),
    ("publish successful short versioned fill", (
        (QUERIES, "elsif Exact_Bytes and then Written < Bytes then", "elsif Exact_Bytes and then Written > Bytes then"),
    ), "short versioned fill requires a fresh probe"),
    ("shared versioned fill count", (
        (FIXTURE, "    begin_fill(step, out, written);\n    if (step.status == CL_SUCCESS) {\n"
                  "        if (step.flag != OMIT_COUNT)\n            *written = (size_t)step.reported;\n"
                  "        if (out)\n            write_device_value",
         "    static size_t shared;\n    if (step.round == 8)\n        written = &shared;\n"
         "    begin_fill(step, out, written);\n    if (step.status == CL_SUCCESS) {\n"
         "        if (step.flag != OMIT_COUNT)\n            *written = (size_t)step.reported;\n"
         "        if (out)\n            write_device_value"),
    ), "overlapping information output buffers"),
    ("substituted device identity", (
        (DEVICES, "   function Wrap (Value : CL.Device_ID) return Device is ((ID => Value));",
         "   function Substitute (Value : CL.Device_ID) return CL.Device_ID\n"
         '     with Import, Convention => C, External_Name => "substitute_device";\n'
         "   function Wrap (Value : CL.Device_ID) return Device is ((ID => Substitute (Value)));"),
        (FIXTURE, "static struct _cl_device_id devices[IDENTITIES];",
         "static struct _cl_device_id devices[IDENTITIES];\n"
         "cl_device_id substitute_device(cl_device_id value)\n"
         "{ return value == &devices[1] ? &devices[0] : value; }"),
    ), "device enumeration preserves distinct platform-specific identities in order"),
    ("reversed identity order", (
        (QUERIES, WRAP, "Wrap (Buffer.Data (Natural (Count) + 1 - Index))"),
    ), "platform enumeration preserves distinct identities in order"),
    ("duplicated identity", (
        (QUERIES, WRAP, "Wrap (Buffer.Data (1))"),
    ), "platform enumeration preserves distinct identities in order"),
    ("incorrect information handle forwarding", (
        (DEVICES, "   function Text (Item : Device;",
         "   function First_Device (Value : CL.Device_ID) return CL.Device_ID\n"
         '     with Import, Convention => C, External_Name => "first_device";\n\n'
         "   function Text (Item : Device;"),
        (DEVICES, f"return CL.Int is ({FORWARD});\n   begin\n      if Item.ID = CL.Null_Device then\n"
                  "         return (Kind => R.Invalid_Argument, Length => 0, Status => <>);",
         f"return CL.Int is ({FORWARD.replace('Item.ID', 'First_Device (Item.ID)')});\n"
         "   begin\n      if Item.ID = CL.Null_Device then\n"
         "         return (Kind => R.Invalid_Argument, Length => 0, Status => <>);"),
        (FIXTURE, "static struct _cl_device_id devices[IDENTITIES];",
         "static struct _cl_device_id devices[IDENTITIES];\n"
         "cl_device_id first_device(cl_device_id value) { (void)value; return &devices[0]; }"),
    ), "wrong device info identity"),
    ("shared scalar fill buffer", (
        # Model aliasing at the fixture boundary, only for the successful
        # scalar round. The fixture must reject before any concurrent write.
        (FIXTURE, "    begin_fill(step, out, written);\n    if (step.status == CL_SUCCESS) {\n"
                  "        if (step.flag != OMIT_COUNT)\n            *written = (size_t)step.reported;\n"
                  "        if (out)\n            write_device_value",
         "    static cl_uint shared;\n    if (step.round == 3)\n        out = &shared;\n"
         "    begin_fill(step, out, written);\n    if (step.status == CL_SUCCESS) {\n"
         "        if (step.flag != OMIT_COUNT)\n            *written = (size_t)step.reported;\n"
         "        if (out)\n            write_device_value"),
    ), "overlapping information output buffers"),
)


def stage(root):
    for name in ("alire.toml", "opencl_ada.gpr"):
        shutil.copy2(ROOT / name, root)
    for name in ("src", "upstream/khronos/headers", "tests/discovery/mock"):
        shutil.copytree(ROOT / name, root / name)
    for name in ("alire.toml", "discovery_tests.gpr"):
        shutil.copy2(ROOT / "tests/discovery" / name, root / "tests/discovery")


def exercise(root, label, changes, diagnostic, args=()):
    for name, before, after in changes:
        path = root / name
        source = path.read_text()
        if source.count(before) != 1:
            raise RuntimeError(f"{label}: mutation anchor missing or ambiguous in {name}")
        path.write_text(source.replace(before, after))

    consumer = root / "tests/discovery"
    build = subprocess.run(budgeted(["alr", "-n", "build", "--", "-XDISCOVERY_TEST_MODE=mock"]),
                           cwd=consumer, capture_output=True, text=True, timeout=180)
    if build.returncode:
        raise RuntimeError(f"{label}: must build before testing\n{build.stdout}{build.stderr}")
    run = subprocess.run(["./bin/discovery_mock", *args], cwd=consumer,
                         capture_output=True, text=True, timeout=30)
    if diagnostic is None:
        ok = run.returncode == 0
    else:
        # Require the rejection diagnostic, never a prior PASS line, a
        # build failure, or a timeout caused by a missed rendezvous.
        ok = run.returncode != 0 and diagnostic in run.stderr
    if not ok:
        raise RuntimeError(f"{label}: expected {diagnostic!r}, exit {run.returncode}\n{run.stdout}{run.stderr}")
    print(f"PASS: discovery control: {label}" + (f" rejected ({diagnostic})" if diagnostic else " passed"),
          flush=True)


def main():
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    for label, changes, diagnostic in (("unmodified", (), None), *MUTATIONS):
        with TemporaryDirectory(prefix="opencl-discovery-mutation-") as directory:
            root = Path(directory)
            stage(root)
            exercise(root, label, changes, diagnostic)


if __name__ == "__main__":
    main()