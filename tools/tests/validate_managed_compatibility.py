#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Check the managed audit against the Ada specs and pinned registry coverage."""

import argparse
from collections import Counter
import json
from pathlib import Path
import re


ROOT = Path(__file__).resolve().parents[2]
MANAGED = ROOT / "docs/qualification/managed-compatibility.tsv"
EVIDENCE = ROOT / "docs/qualification/managed-evidence.tsv"
# Historical Khronos 1.0/1.1 specifications disagree with current cl.xml for
# these two selectors. See the pinned PDFs and their kernel query tables.
HISTORICAL_FLOORS = {"CL_KERNEL_PREFERRED_WORK_GROUP_SIZE_MULTIPLE": "1.1",
                     "CL_KERNEL_PRIVATE_MEM_SIZE": "1.1"}
DEPENDENCIES = {
    "$range": "clGetMemObjectInfo clGetCommandQueueInfo CL_MEM_SIZE CL_MEM_CONTEXT CL_QUEUE_CONTEXT",
    "$dependencies": "clGetEventInfo CL_EVENT_CONTEXT",
    "$observe": "clGetEventInfo CL_EVENT_COMMAND_EXECUTION_STATUS",
    "$argument": "clSetKernelArg clGetKernelInfo clReleaseMemObject CL_KERNEL_NUM_ARGS",
    "$dispatch": (
        "clEnqueueNDRangeKernel clGetKernelInfo clGetProgramBuildInfo clGetCommandQueueInfo "
        "clGetDeviceInfo clGetKernelWorkGroupInfo CL_KERNEL_NUM_ARGS CL_KERNEL_CONTEXT CL_KERNEL_PROGRAM "
        "CL_QUEUE_CONTEXT CL_QUEUE_DEVICE CL_PROGRAM_BUILD_STATUS CL_PROGRAM_BINARY_TYPE "
        "CL_DEVICE_MAX_WORK_ITEM_DIMENSIONS CL_DEVICE_ADDRESS_BITS CL_DEVICE_MAX_WORK_ITEM_SIZES "
        "CL_DEVICE_MAX_WORK_GROUP_SIZE CL_DEVICE_LOCAL_MEM_SIZE CL_KERNEL_WORK_GROUP_SIZE "
        "CL_KERNEL_COMPILE_WORK_GROUP_SIZE CL_KERNEL_LOCAL_MEM_SIZE"
    ),
}
REQUIREMENTS = set("""
    custom-filter:1.2 earlier:cl_khr_fp64 available-device optional:profiling optional:out-of-order
    loader:resolved-core allocation-limits valid-buffer-range online-compiler matching-OpenCL-C
    built-executable matching-kernel-parameter fp64-executable matching-local-parameter local-memory-budget
    supported-geometry profiling-enabled completed-command same-context-events staging-budget
""".split())
# Explicitly accepted real runtime witnesses, not mocks, linkage or version inference.
# Changes to a witness's scope need review, not just edits to a status cell.
SIM_LIVE = {
    "discovery": "discovery_live", "context": "context_live", "queue": "queue_live",
    "buffer": "buffer_live", "program": "program_live", "kernel": "kernel_live",
    "arguments": "argument_live", "execution": "execution_live", "event": "event_live",
    "event-bridge": "transfer_live", "transfer-basic": "transfer_live",
    "async": "opencl_async_execution", "transfer": "opencl_async_transfers",
}
POCL_LIVE = dict(SIM_LIVE, **{
    "modern-inventory": "discovery_live", "modern-queue": "queue_live", "kernel-attributes": "kernel_live",
    "profiling": "event_live",
    "event-bridge": "event_live", "async": "execution_async_live", "transfer": "transfer_live",
})
ENVIRONMENTS = ("oclgrind-21.10-3-linux-x86_64", "pocl-6.0-6-linux-x86_64")
PENDING_ENVIRONMENTS = ("oclgrind-21.10-3-linux-aarch64", "pocl-ubuntu-24.04-linux-aarch64")
OPTIONAL_WITNESSES = {
    "fp64-executable": "execution",
    "loader:resolved-core": "modern-queue",
    "profiling-enabled": "profiling",
}


def rows(text, width):
    for line in text.splitlines():
        if line and not line.startswith("#"):
            fields = line.split("|")
            if len(fields) != width or any(not f or f != f.strip() for f in fields):
                raise ValueError(f"invalid table row: {line}")
            yield fields


def api():
    """Recognize this project's declaration layout, not arbitrary Ada syntax."""
    for path in sorted((ROOT / "src").glob("*.ads")):
        source = re.sub(r"--[^\n]*", "", path.read_text())
        package = re.search(r"^package OpenCL\.([\w.]+) is\s*$", source, re.M)
        if not package or package[1] == "Raw":
            continue  # Also excludes private child packages and the Versions rename.
        name = package[1]
        if name == "Results":
            for generic in ("Scalars", "Sequences"):
                visible = source.split(f"   package {generic} is\n")[1].split("\n   private")[0]
                for operation in re.findall(r"^      (?:function|procedure) (\w+)", visible, re.M):
                    yield f"{name}.{generic}.{operation}"
            continue
        public = re.split(r"^private\s*$", source, maxsplit=1, flags=re.M)[0]
        operations = re.findall(r"^   (?:overriding )?(?:function|procedure) (\w+)", public, re.M)
        if re.search(r"^   overriding procedure Finalize\b", source, re.M):
            operations.append("Finalize")
        counts, seen = Counter(operations), Counter()
        for operation in operations:
            seen[operation] += 1
            if name == "Command_Queues" and operation == "Create":
                yield f"{name}.Create:Legacy"
                yield f"{name}.Create:With_Properties"
            else:
                suffix = f"#{seen[operation]}" if counts[operation] > 1 else ""
                yield f"{name}.{operation}{suffix}"


def membership(symbol, kind, key):
    return [entry["owner"] for entry in symbol["membership"]
            if entry["action"] == "require" and entry["kind"] == kind and entry["owner"].startswith(key)]


def revision(value):
    return tuple(map(int, value.split(".")))


def validate(managed, evidence):
    coverage = json.loads((ROOT / "generated/coverage.json").read_text())["symbols"]
    profiles, inventory = {}, {}
    for profile, sim, pocl, refs, reason in rows(evidence, 5):
        if profile in profiles:
            raise ValueError(f"duplicate evidence profile: {profile}")
        witnesses = refs.split("/")
        if len(witnesses) != 2:
            raise ValueError(f"missing evidence references: {profile}")
        for status, ref, allowed in zip((sim, pocl), witnesses, (SIM_LIVE, POCL_LIVE)):
            if status not in {"PASS", "FAIL", "NOT_SUPPORTED", "NOT_EXECUTED"}:
                raise ValueError(f"unknown status: {status}")
            if status != "PASS" and reason == "-":
                raise ValueError(f"missing non-PASS reason: {profile}")
            if status == "PASS" and allowed.get(profile) != ref:
                raise ValueError(f"unsupported promotion or non-live witness: {profile}/{ref}")
        profiles[profile] = {
            env: dict(status=status, evidence=ref, reason=None if reason == "-" else reason)
            for env, status, ref in zip(ENVIRONMENTS, (sim, pocl), witnesses)
        }

    for package, ops, minimum, command_text, selector_text, requirements, profile in rows(managed, 7):
        feature_min = []
        commands, selectors = [], []
        for token in command_text.split() + selector_text.split():
            for symbol in DEPENDENCIES.get(token, token).split():
                if symbol == "-":
                    continue
                native, _, condition = symbol.partition("@")
                kind = "constants" if native.startswith("CL_") else "commands"
                entry = coverage[kind].get(native)
                if entry is None or entry["status"] != "generated" or (
                    kind == "constants" and not (entry["group"] or "").endswith("_info")
                ):
                    raise ValueError(f"unknown native command or selector: {symbol}")
                versions = membership(entry, "feature", "CL_VERSION_")
                floor = min((owner.removeprefix("CL_VERSION_").replace("_", ".") for owner in versions),
                            key=revision, default=None)
                floor = HISTORICAL_FLOORS.get(native, floor)
                if condition.startswith("cl_"):
                    if condition not in membership(entry, "extension", condition):
                        raise ValueError(f"unknown extension dependency: {symbol}")
                elif condition:
                    if condition != floor or minimum == "-" or revision(condition) <= revision(minimum):
                        raise ValueError(f"inconsistent conditional version: {symbol}")
                elif floor is None:
                    raise ValueError(f"dependency needs an extension condition: {symbol}")
                else:
                    feature_min.append(floor)
                (selectors if kind == "constants" else commands).append(symbol)
        floor = max(feature_min, key=revision, default="-")
        if floor != minimum:
            raise ValueError(f"inconsistent core minimum: {package}.{ops} ({minimum}, expected {floor})")
        if profile not in profiles or set(requirements.split()) - REQUIREMENTS - {"-"}:
            raise ValueError(f"unknown requirements or evidence profile: {ops}")
        if profiles[profile][ENVIRONMENTS[0]]["status"] == "PASS" and (
                minimum not in {"-", "1.0", "1.1", "1.2"} or "loader:resolved-core" in requirements):
            raise ValueError(f"unsupported simulator promotion: {ops}")
        for requirement in requirements.split():
            if requirement in OPTIONAL_WITNESSES and profile != OPTIONAL_WITNESSES[requirement]:
                raise ValueError(f"{requirement} requires a capability-checked witness: {ops}")
        for operation in ops.split():
            key = f"{package}.{operation}"
            if key in inventory:
                raise ValueError(f"duplicate operation: {key}")
            qualification = dict(profiles[profile])
            for env in PENDING_ENVIRONMENTS:
                qualification[env] = dict(status="NOT_EXECUTED", evidence="ci.yml",
                                          reason="No native AArch64 execution in the local qualification record.")
            inventory[key] = dict(minimum_core=None if minimum == "-" else minimum,
                                  commands=sorted(set(commands)), selectors=sorted(set(selectors)),
                                  requirements=[] if requirements == "-" else requirements.split(),
                                  qualification=qualification)
    expected = set(api())
    if expected != inventory.keys():
        raise ValueError(f"operation inventory differs: missing={sorted(expected - inventory.keys())}; "
                         f"unknown={sorted(inventory.keys() - expected)}")
    return inventory


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--json", action="store_true", help="write expanded deterministic inventory")
    args = parser.parse_args()
    try:
        inventory = validate(MANAGED.read_text(), EVIDENCE.read_text())
    except ValueError as error:
        parser.exit(1, f"managed compatibility: {error}\n")
    if args.json:
        print(json.dumps(inventory, indent=2, sort_keys=True))
    else:
        print(f"PASS: compatibility inventory for {len(inventory)} managed operations and paths")


if __name__ == "__main__":
    main()