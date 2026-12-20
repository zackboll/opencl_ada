#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Audit direct OpenCL imports and test a consumer against isolated Linux loaders."""

import json
import os
from pathlib import Path
import re
import resource
import subprocess
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[2]
QUEUE_TESTS = ROOT / "tests/queues"
MODERN = "clCreateCommandQueueWithProperties"


def run(*args, env=None):
    result = subprocess.run(args, cwd=QUEUE_TESTS, env=env, text=True, capture_output=True, timeout=90)
    if result.returncode:
        raise RuntimeError(f"{args}: exit {result.returncode}\n{result.stdout}{result.stderr}")
    return result.stdout


def require(condition, reason):
    if not condition:
        raise RuntimeError(reason)


def cl_symbols(*args):
    return set(re.findall(r"\b(cl[A-Z]\w*)(?:@\S+)?$", run("nm", *args), re.MULTILINE))


def audit_baseline(archive):
    coverage = json.loads((ROOT / "generated/coverage.json").read_text())
    commands = coverage["symbols"]["commands"]
    baseline = {name for name, declaration in commands.items() if declaration["status"] == "generated" and
                any(member["kind"] == "feature" and member["action"] == "require" and
                    member["owner"] in {"CL_VERSION_1_0", "CL_VERSION_1_1", "CL_VERSION_1_2"}
                    for member in declaration["membership"])}
    imports = cl_symbols("--undefined-only", archive)
    require({"clCreateCommandQueue", "clEnqueueMarkerWithWaitList", "clEnqueueBarrierWithWaitList"} <= imports,
            "baseline audit failed to observe expected managed imports")
    require(imports <= baseline, f"production references outside the OpenCL 1.2 baseline: {imports - baseline}")
    print(f"PASS: all {len(imports)} direct OpenCL production imports are core 1.2 or earlier", flush=True)


def qualify(directory):
    clean_env = {key: value for key, value in os.environ.items()
                 if key not in {"LD_LIBRARY_PATH", "LD_PRELOAD", "LD_AUDIT"}}
    for label, level in (("legacy", "120"), ("modern", "200")):
        path = directory / label
        path.mkdir()
        loader = path / "libOpenCL.so.1"
        run("cc", "-std=c11", "-Wall", "-Wextra", "-Werror", "-fPIC", "-shared",
            "-I", ROOT / "upstream/khronos/headers", f"-DCL_TARGET_OPENCL_VERSION={level}",
            "-Wl,-soname,libOpenCL.so.1", "-o", loader, "compat/loader.c")
        require((MODERN in cl_symbols("-D", "--defined-only", loader)) == (label == "modern"),
                f"{label} fixture has wrong dynamic exports")
        (path / "libOpenCL.so").symlink_to(loader.name)

    decoy = directory / "unrelated.so"
    run("cc", "-std=c11", "-Wall", "-Wextra", "-Werror", "-fPIC", "-shared",
        "-I", ROOT / "upstream/khronos/headers", "-o", decoy, "compat/unrelated.c")
    require(MODERN in cl_symbols("-D", "--defined-only", decoy), "missing unrelated modern export")

    # Build the Ada-only consumer against the actual legacy DSO using normal
    # -lOpenCL linkage. Neither a system loader nor --wrap can satisfy imports.
    # Use RUNPATH rather than old-style RPATH so runtime fixture selection
    # via LD_LIBRARY_PATH supersedes GPRbuild's embedded link directories.
    run("alr", "-n", "build", "--", "-XQUEUE_TEST_MODE=compat", "-f", "-largs",
        "-Wl,--enable-new-dtags", f"-L{directory / 'legacy'}", env=clean_env)
    executable = QUEUE_TESTS / "bin/queue_compat"
    require(MODERN not in cl_symbols("-D", "--undefined-only", executable), "hard modern import in consumer")
    audit_baseline(ROOT / "lib/libopencl_ada.a")
    for label, preload in (("legacy", False), ("modern", False), ("legacy", True), ("modern", True)):
        env = dict(clean_env, LD_LIBRARY_PATH=str(directory / label), LD_BIND_NOW="1")
        if preload:
            env["LD_PRELOAD"] = str(decoy)
        loaded = run("ldd", executable, env=env)
        expected = directory / label / "libOpenCL.so.1"
        require(f"libOpenCL.so.1 => {expected} " in loaded, f"{label} fixture not selected:\n{loaded}")
        output = run(executable, label, env=env)
        print(output, end="")
        if preload:
            print(f"PASS: {label} loader ignores the unrelated preloaded export", flush=True)


if __name__ == "__main__":
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    with TemporaryDirectory(prefix="opencl-queue-compat-") as tmp:
        qualify(Path(tmp))