#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Check expanded managed claims against the dependency and witness audits."""

import argparse
from collections import Counter
import json
from pathlib import Path
import re


ROOT = Path(__file__).resolve().parents[2]
MANAGED = ROOT / "docs/qualification/managed-compatibility.tsv"
EVIDENCE = ROOT / "docs/qualification/managed-evidence.tsv"
NATIVE = ROOT / "docs/qualification/managed-native-contract.tsv"
WITNESSES = ROOT / "docs/qualification/managed-witnesses.tsv"
OBSERVATIONS = ROOT / "docs/qualification/managed-observations.tsv"
# Historical Khronos 1.0/1.1 specifications disagree with current cl.xml for
# these two selectors. See the pinned PDFs and their kernel query tables.
HISTORICAL_FLOORS = {"CL_KERNEL_PREFERRED_WORK_GROUP_SIZE_MULTIPLE": "1.1",
                     "CL_KERNEL_PRIVATE_MEM_SIZE": "1.1"}
DEPENDENCIES = {
    "$range": "clGetMemObjectInfo clGetCommandQueueInfo CL_MEM_SIZE CL_MEM_CONTEXT CL_QUEUE_CONTEXT",
    "$dependencies": "clGetEventInfo CL_EVENT_CONTEXT",
    "$observe": "clGetEventInfo CL_EVENT_COMMAND_EXECUTION_STATUS",
    "$argument": "clSetKernelArg clGetKernelInfo clReleaseMemObject clReleaseSampler CL_KERNEL_NUM_ARGS",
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
    custom-filter:1.2 earlier:cl_khr_fp64 available-device online-linker optional:profiling optional:out-of-order
    loader:resolved-core allocation-limits valid-buffer-range online-compiler matching-OpenCL-C
    built-executable matching-kernel-parameter fp64-executable matching-local-parameter local-memory-budget
    supported-geometry profiling-enabled completed-command same-context-events dependency-list-budget staging-budget
    image-support managed-format partition-support affinity-domain-support
""".split())
# Explicitly accepted real runtime witnesses, not mocks, linkage or version inference.
# Changes to a witness's scope need review, not just edits to a status cell.
SIM_LIVE = {
    "discovery": "discovery_live", "context": "context_live", "queue": "queue_live",
    "buffer": "buffer_live", "program": "program_live", "kernel": "kernel_live",
    "arguments": "argument_live", "execution": "execution_live", "event": "event_live",
    "event-bridge": "transfer_live", "transfer-basic": "transfer_live",
    "async": "opencl_async_execution", "transfer": "opencl_async_transfers",
    "capabilities": "discovery_capability_live", "queue-scope": "buffer_live",
    "event-scope": "opencl_managed_events", "event-native-identity": "event_live",
}
POCL_LIVE = dict(SIM_LIVE, **{
    "modern-inventory": "discovery_capability_live", "modern-queue": "queue_live", "kernel-attributes": "kernel_live",
    "profiling": "event_live",
    "event-bridge": "event_live", "async": "execution_async_live", "transfer": "transfer_live",
})
ENVIRONMENTS = ("oclgrind-21.10-3-linux-x86_64", "pocl-6.0-6-linux-x86_64")
REVIEWED_HEAD = "3d87c5395850afe4ba4ff4dcb3d20677eddff61f"
REVIEWED_MERGE = "e2ccdbf862ed09d5affb5cf0043f1e51ff6da912"
REVIEWED_TREE = "7bc69a36b0cfbe32be34c1cf6693a65676de18a3"
HOSTED_LOGS = "https://github.com/zackboll/opencl_ada/actions/runs/50669703919/job/"
# Observation tokens name both the environment and the actual log/job. The
# same harness name on another architecture is not the same observation.
RUNS = {
    "local-sim": (ENVIRONMENTS[0], "clean-sim.log", REVIEWED_HEAD),
    "local-pocl": (ENVIRONMENTS[1], "clean-pocl.log", REVIEWED_HEAD),
    "hosted-sim-x64": ("hosted-oclgrind-21.10-3-linux-x86_64", "156350738564", REVIEWED_MERGE),
    "hosted-sim-arm": ("hosted-oclgrind-21.10-3-linux-aarch64", "156350738507", REVIEWED_MERGE),
    "hosted-pocl-x64": ("hosted-pocl-5.0-2.1build3-linux-x86_64", "156350738564", REVIEWED_MERGE),
    "hosted-pocl-arm": ("hosted-pocl-5.0-2.1build3-linux-aarch64", "156350738507", REVIEWED_MERGE),
}
STATUSES = {"PASS", "FAIL", "NOT_SUPPORTED", "NOT_EXECUTED"}
OPTIONAL_WITNESSES = {
    "online-linker": "compilation",
    "fp64-executable": "execution",
    "loader:resolved-core": "modern-queue",
    "profiling-enabled": "profiling",
    # An optional device capability, independent of any core version floor.
    # Each image package needs its own operation-specific live witness.
    "image-support": ("image", "image-mapping", "image-operations", "image-arguments", "sampler"),
    # Also optional device capabilities.
    "partition-support": ("partitioning", "partition-affinity"),
    "affinity-domain-support": "partition-affinity",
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


def tokens(text):
    return [] if text == "-" else sorted(set(text.split()))


def check_coverage(kind, expected, actual):
    if expected != actual.keys():
        raise ValueError(f"{kind} differs: missing={sorted(expected - actual.keys())}; "
                         f"unknown={sorted(actual.keys() - expected)}")


def native_contract(text):
    contract = {}
    for package, ops, minimum, commands, selectors, requirements in rows(text, 6):
        if any("$" in text for text in (commands, selectors)):
            raise ValueError("native contract must spell out expanded dependencies")
        for op in ops.split():
            key = f"{package}.{op}"
            if key in contract:
                raise ValueError(f"duplicate native contract identity: {key}")
            contract[key] = dict(minimum_core=None if minimum == "-" else minimum,
                                 commands=tokens(commands), selectors=tokens(selectors),
                                 requirements=tokens(requirements))
    return contract


def witness_contract(text):
    contract = {}
    for package, ops, profile, scope in rows(text, 4):
        for op in ops.split():
            key = f"{package}.{op}"
            if key in contract:
                raise ValueError(f"duplicate operation-specific evidence identity: {key}")
            contract[key] = (profile, scope)
    return contract


def observations(text, profiles):
    recorded = {}
    for runs, profile, status, witness, marker in rows(text, 5):
        if profile not in profiles or status not in STATUSES or marker == "-":
            raise ValueError(f"invalid observation: {profile}")
        for token in runs.split():
            run, _, log = token.partition("@")
            if run not in RUNS or RUNS[run][1] != log:
                raise ValueError(f"observation provenance mismatch: {token}")
            env, _, commit = RUNS[run]
            key = (env, profile)
            if key in recorded:
                raise ValueError(f"duplicate runtime observation: {env}/{profile}")
            local_env = ENVIRONMENTS[0 if "-sim" in run else 1]
            local = profiles[profile][local_env]
            allowed = SIM_LIVE if "-sim" in run else POCL_LIVE
            if status == "PASS" and allowed.get(profile) != witness:
                raise ValueError(f"unrelated live observation: {env}/{profile}/{witness}")
            if status != "PASS" and not local["reason"]:
                raise ValueError(f"missing non-PASS reason: {env}/{profile}")
            recorded[key] = dict(status=status, evidence=witness, marker=marker,
                                 reason=local["reason"], source_commit=commit, source_tree=REVIEWED_TREE,
                                 log=HOSTED_LOGS + log if run.startswith("hosted-") else log)
    check_coverage("runtime observation inventory", {(env, profile) for env, _, _ in RUNS.values()
                                                     for profile in profiles}, recorded)
    for profile, claims in profiles.items():
        for env, claim in claims.items():
            actual = recorded[env, profile]
            if (claim["status"], claim["evidence"]) != (actual["status"], actual["evidence"]):
                raise ValueError(f"runtime evidence claim differs from audited observation: {env}/{profile}")
    return recorded


def validate(managed, evidence, *, native=None, witnesses=None, observed=None):
    coverage = json.loads((ROOT / "generated/coverage.json").read_text())["symbols"]
    profiles, inventory, assignments = {}, {}, {}
    for profile, sim, pocl, refs, reason in rows(evidence, 5):
        if profile in profiles:
            raise ValueError(f"duplicate evidence profile: {profile}")
        refs = refs.split("/")
        if len(refs) != 2:
            raise ValueError(f"missing evidence references: {profile}")
        for status, ref, allowed in zip((sim, pocl), refs, (SIM_LIVE, POCL_LIVE)):
            if status not in STATUSES:
                raise ValueError(f"unknown status: {status}")
            if status != "PASS" and reason == "-":
                raise ValueError(f"missing non-PASS reason: {profile}")
            if status == "PASS" and allowed.get(profile) != ref:
                raise ValueError(f"unsupported promotion or non-live witness: {profile}/{ref}")
        profiles[profile] = {
            env: dict(status=status, evidence=ref, reason=None if reason == "-" else reason)
            for env, status, ref in zip(ENVIRONMENTS, (sim, pocl), refs)
        }

    for package, ops, minimum, command_text, selector_text, requirements, profile in rows(managed, 7):
        feature_min = []
        commands, selectors = [], []
        for token in command_text.split() + selector_text.split():
            for symbol in DEPENDENCIES.get(token, token).split():
                if symbol == "-":
                    continue
                identity, _, condition = symbol.partition("@")
                kind = "constants" if identity.startswith("CL_") else "commands"
                entry = coverage[kind].get(identity)
                if entry is None or entry["status"] != "generated" or (
                    kind == "constants" and not (entry["group"] or "").endswith("_info")
                ):
                    raise ValueError(f"unknown native command or selector: {symbol}")
                versions = membership(entry, "feature", "CL_VERSION_")
                floor = min((owner.removeprefix("CL_VERSION_").replace("_", ".") for owner in versions),
                            key=revision, default=None)
                floor = HISTORICAL_FLOORS.get(identity, floor)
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
            witnesses_for = OPTIONAL_WITNESSES.get(requirement, profile)
            if profile not in ((witnesses_for,) if isinstance(witnesses_for, str) else witnesses_for):
                raise ValueError(f"{requirement} requires a capability-checked witness: {ops}")
        for operation in ops.split():
            key = f"{package}.{operation}"
            if key in inventory:
                raise ValueError(f"duplicate operation: {key}")
            inventory[key] = dict(minimum_core=None if minimum == "-" else minimum,
                                  commands=sorted(set(commands)), selectors=sorted(set(selectors)),
                                  requirements=tokens(requirements))
            assignments[key] = profile
    expected = set(api())
    check_coverage("operation inventory", expected, inventory)
    dependencies = native_contract(NATIVE.read_text() if native is None else native)
    bindings = witness_contract(WITNESSES.read_text() if witnesses is None else witnesses)
    check_coverage("native contract inventory", expected, dependencies)
    check_coverage("operation-specific evidence identity inventory", expected, bindings)
    for key, claim in inventory.items():
        for field in ("commands", "selectors", "requirements", "minimum_core"):
            if claim[field] != dependencies[key][field]:
                raise ValueError(f"audited native dependency mismatch: {key}/{field}: "
                                 f"claimed {claim[field]!r}, audited {dependencies[key][field]!r}")
        profile, _ = bindings[key]
        if assignments[key] != profile:
            raise ValueError(f"operation-specific evidence mismatch: {key}: "
                             f"claimed {assignments[key]}, audited {profile}")
    recorded = observations(OBSERVATIONS.read_text() if observed is None else observed, profiles)
    for key, claim in inventory.items():
        profile, scope = bindings[key]
        claim["qualification"] = {env: dict(recorded[env, profile], scope=scope, operation=key)
                                  for env, _, _ in RUNS.values()}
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