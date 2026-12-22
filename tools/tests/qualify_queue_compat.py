#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Audit direct OpenCL imports and test a consumer against isolated Linux loaders."""

import argparse
import json
import os
from pathlib import Path
import re
import resource
import shutil
import subprocess
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[2]
QUEUE_TESTS = ROOT / "tests/queues"
MODERN = "clCreateCommandQueueWithProperties"
FOCUSED_EXPORTS = set("""
clCreateCommandQueue clCreateContext clCreateContextFromType clFinish clFlush
clGetCommandQueueInfo clGetContextInfo clGetDeviceIDs clGetDeviceInfo
clGetPlatformIDs clGetPlatformInfo clReleaseCommandQueue clReleaseContext
""".split())


def run(*args, env=None, expected=None):
    result = subprocess.run(args, cwd=QUEUE_TESTS, env=env, text=True, capture_output=True, timeout=90)
    if expected is not None:
        ok = result.returncode != 0 and re.search(expected, result.stdout + result.stderr)
    else:
        ok = result.returncode == 0
    if not ok:
        raise RuntimeError(f"{args}: exit {result.returncode}, expected {expected!r}\n{result.stdout}{result.stderr}")
    return result.stdout


def require(condition, reason):
    if not condition:
        raise RuntimeError(reason)


def cl_symbols(*args):
    return set(re.findall(r"\b(cl[A-Z]\w*)(?:@\S+)?$", run("nm", *args), re.MULTILINE))


def exports(path):
    return {line.split()[-1] for line in run("nm", "-D", "--defined-only", path).splitlines() if line.strip()}


def exact(actual, expected, what):
    require(actual == expected, f"{what}: missing {sorted(expected - actual)}, extra {sorted(actual - expected)}")


def audit_baseline(archive, inventory):
    coverage = json.loads((ROOT / "generated/coverage.json").read_text())
    commands = coverage["symbols"]["commands"]
    baseline = {name for name, declaration in commands.items() if declaration["status"] == "generated" and
                any(member["kind"] == "feature" and member["action"] == "require" and
                    member["owner"] in {"CL_VERSION_1_0", "CL_VERSION_1_1", "CL_VERSION_1_2"}
                    for member in declaration["membership"])}
    imports = cl_symbols("--undefined-only", archive)
    exact(imports, inventory, "direct OpenCL production imports")
    require(imports <= baseline, f"production references outside the OpenCL 1.2 baseline: {imports - baseline}")
    print(f"PASS: all {len(imports)} direct OpenCL production imports are core 1.2 or earlier", flush=True)


def audit_whole_library(directory, inventory):
    """Link every production member, not only those a consumer pulls in, with the legacy loader."""
    main = directory / "whole_library.c"
    main.write_text("int main(void) { return 0; }\n")
    libgcc = run("alr", "-n", "exec", "--", "gcc", "-print-libgcc-file-name").splitlines()[-1]
    executable = directory / "whole_library"
    run("alr", "-n", "exec", "--", "gcc", "-no-pie", "-o", executable, main,
        "-Wl,--whole-archive", ROOT / "lib/libopencl_ada.a", "-Wl,--no-whole-archive",
        f"-L{directory / 'computation'}", "-lOpenCL", f"-L{Path(libgcc).parent / 'adalib'}",
        "-lgnarl", "-lgnat", "-ldl", "-pthread")
    exact(cl_symbols("-D", "--undefined-only", executable), inventory, "whole-library legacy link")
    print(f"PASS: the whole managed library links against the legacy loader with {len(inventory)} imports",
          flush=True)


class Fixtures:
    def __init__(self, directory):
        self.directory = directory
        self.clean_env = {key: value for key, value in os.environ.items()
                          if key not in {"LD_LIBRARY_PATH", "LD_PRELOAD", "LD_AUDIT", "OPENCL_TEST_RESOLVER"}}
        self.inventory = set((QUEUE_TESTS / "compat/baseline.txt").read_text().split())
        require(len(self.inventory) == 50, "expected the independent 50-command inventory")
        headers = ROOT / "upstream/khronos/headers"
        for label, level, source, expected in (
            ("legacy", "120", "loader.c", FOCUSED_EXPORTS),
            ("modern", "200", "loader.c", FOCUSED_EXPORTS | {MODERN}),
            ("computation", "120", "legacy_computation.c", self.inventory),
        ):
            path = directory / label
            path.mkdir()
            loader = path / "libOpenCL.so.1"
            run("cc", "-std=c11", "-Wall", "-Wextra", "-Werror", "-fPIC", "-shared",
                "-I", headers, f"-DCL_TARGET_OPENCL_VERSION={level}",
                "-Wl,-soname,libOpenCL.so.1", "-Wl,-z,defs", "-o", loader, f"compat/{source}")
            exact(exports(loader), expected, f"{label} fixture dynamic exports")
            (path / "libOpenCL.so").symlink_to(loader.name)
            print(f"PASS: {label} fixture has exactly {len(expected)} dynamic exports", flush=True)
        self.decoy = directory / "unrelated.so"
        run("cc", "-std=c11", "-Wall", "-Wextra", "-Werror", "-fPIC", "-shared",
            "-I", headers, "-o", self.decoy, "compat/unrelated.c")
        exact(exports(self.decoy), {MODERN}, "unrelated dynamic exports")
        self.probe = directory / "resolver_probe.o"
        run("cc", "-std=c11", "-Wall", "-Wextra", "-Werror", "-pthread", "-c",
            "-o", self.probe, "compat/resolver_probe.c")

    def build(self, target, probe=False, expected=None):
        loader = "computation" if target == "computation" else "legacy"
        extras = (self.probe, "-pthread", "-Wl,--wrap=dlopen,--wrap=dlsym,--wrap=dlclose") if probe else ()
        # RUNPATH allows switching between the two focused DSOs at runtime.
        run("alr", "-n", "build", "--", f"-XQUEUE_TEST_MODE={target}", "-f", "-largs",
            "-Wl,--enable-new-dtags", f"-L{self.directory / loader}", *extras,
            env=self.clean_env, expected=expected)
        name = "opencl_vector_add" if target == "computation" else "queue_compat"
        executable = QUEUE_TESTS / "bin" / name
        if expected is None:
            require(MODERN not in cl_symbols("-D", "--undefined-only", executable), "hard modern import in consumer")
            # Keep both the uninstrumented and instrumented executables.
            destination = self.directory / (name + ("_probe" if probe else ""))
            shutil.move(executable, destination)
            return destination

    def scenario(self, executable, label, probe=False, decoy=False, expected=None):
        loader = "modern" if label in {"recovery", "concurrent"} else label
        env = dict(self.clean_env, LD_LIBRARY_PATH=str(self.directory / loader), LD_BIND_NOW="1")
        if decoy:
            env["LD_PRELOAD"] = str(self.decoy)
        if probe or label in {"recovery", "concurrent"}:
            env["OPENCL_TEST_RESOLVER"] = label
        loaded = run("ldd", executable, env=env)
        wanted = self.directory / loader / "libOpenCL.so.1"
        require(f"libOpenCL.so.1 => {wanted} " in loaded, f"{label} fixture not selected:\n{loaded}")
        args = () if label == "computation" else (label,)
        output = run(executable, *args, env=env, expected=expected)
        if expected is None:
            if label == "computation":
                require("Verified all 256 vector results" in output and "zero outstanding references" in output,
                        "missing computation or native ledger evidence")
            else:
                require(f"PASS: {label} loader ABI and ownership" in output, "missing queue outcome evidence")
            if probe:
                require(f"PASS: resolver {label} ledger:" in output, "missing resolver ledger evidence")
            print(output, end="", flush=True)
            if decoy:
                print(f"PASS: {label} loader ignores the unrelated preloaded export", flush=True)


def qualify(directory, repeat):
    fixtures = Fixtures(directory)
    plain = fixtures.build("compat")
    probe = fixtures.build("compat", probe=True)
    computation = fixtures.build("computation", probe=True)
    audit_baseline(ROOT / "lib/libopencl_ada.a", fixtures.inventory)
    audit_whole_library(directory, fixtures.inventory)
    for index in range(1, repeat + 1):
        for label, preload in (("legacy", False), ("modern", False), ("legacy", True), ("modern", True)):
            fixtures.scenario(plain, label, decoy=preload)
        for label in ("legacy", "modern", "recovery", "concurrent"):
            fixtures.scenario(probe, label, probe=True)
        fixtures.scenario(computation, "computation", probe=True, decoy=True)
        print(f"PASS: compatibility repetition {index}/{repeat}: 9 scenarios", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repeat", type=int, default=1)
    args = parser.parse_args()
    if args.repeat < 1:
        parser.error("--repeat must be positive")
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    with TemporaryDirectory(prefix="opencl-queue-compat-") as tmp:
        qualify(Path(tmp), args.repeat)