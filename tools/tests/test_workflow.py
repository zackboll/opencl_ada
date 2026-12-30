# SPDX-License-Identifier: Apache-2.0

import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest

from verify_raw_baseline import BASELINES

ROOT = Path(__file__).resolve().parents[2]
ARTIFACTS = ("src/opencl-raw.ads", "generated/coverage.json", "generated/coverage.md")


class BaselineTests(unittest.TestCase):
    def test_shallow_checkout_fetches_every_raw_baseline(self):
        # A full local clone has these commits even if the workflow omits one.
        workflow = (ROOT / ".github/workflows/ci.yml").read_text()
        step = workflow.split("Verify exact prior Raw declarations")[1].split("verify_raw_baseline.py")[0]
        self.assertEqual(sorted(re.findall(r"\b[0-9a-f]{40}\b", step)), sorted(BASELINES.values()))


class WorkflowTests(unittest.TestCase):
    def setUp(self):
        directory = TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        shutil.copytree(ROOT / "tools/generator", self.root / "tools/generator",
                        ignore=shutil.ignore_patterns("__pycache__"))
        shutil.copy2(ROOT / "tools/generate_bindings.py", self.root / "tools")
        shutil.copytree(ROOT / "upstream", self.root / "upstream")

    def invoke(self, *args, cwd=None, seed="0", failure=None):
        proc = subprocess.run([sys.executable, self.root / "tools/generate_bindings.py", *args],
                              cwd=cwd or self.root, env={**os.environ, "PYTHONHASHSEED": seed},
                              capture_output=True, text=True, check=False, timeout=30)
        self.assertEqual(proc.returncode, 0 if failure is None else 1, proc.stdout + proc.stderr)
        if failure is not None:
            self.assertIn(failure, proc.stderr)

    def test_three_regenerations_different_seeds_and_cwd(self):
        expected = {name: (ROOT / name).read_bytes() for name in ARTIFACTS}
        for seed, cwd in (("0", self.root), ("7", ROOT), ("8675309", self.root.parent)):
            with self.subTest(seed=seed, cwd=cwd):
                self.invoke(seed=seed, cwd=cwd)
                self.assertEqual({name: (self.root / name).read_bytes() for name in ARTIFACTS}, expected)
                self.invoke("--check", seed=seed, cwd=cwd)

    def test_abi_source_mutations_rejected_as_stale(self):
        # This gate detects drift, not a bug in fresh emission. Independent C
        # and Ada probes qualify actual ABI behavior separately.
        self.invoke()
        path = self.root / ARTIFACTS[0]
        pristine = path.read_text()
        for name, old, new in (
            ("signedness", "Interfaces.Integer_32", "Interfaces.Unsigned_32"),
            ("width", "Interfaces.Unsigned_64", "Interfaces.Unsigned_32"),
            ("order", "Num_Entries   : UInt;\n      Platforms     : access Platform_ID;",
             "Platforms     : access Platform_ID;\n      Num_Entries   : UInt;"),
            ("symbol", '"clGetPlatformIDs"', '"clGetRenamedPlatformIDs"'),
            ("constant", ":= -1001;", ":= -1002;"),
            ("handle", "Device_ID is new System.Address", "Device_ID is new Interfaces.Unsigned_32"),
        ):
            with self.subTest(name=name):
                self.assertIn(old, pristine)
                path.write_text(pristine.replace(old, new, 1))
                self.invoke("--check", failure="stale generated artifact: src/opencl-raw.ads")

    def test_missing_and_altered_artifacts(self):
        self.invoke()
        for name in ARTIFACTS:
            with self.subTest(name=name):
                path = self.root / name
                original = path.read_bytes()
                path.write_bytes(original + b"\n")
                self.invoke("--check", failure=f"stale generated artifact: {name}")
                path.unlink()
                self.invoke("--check", failure=f"missing generated artifact: {name}")
                path.write_bytes(original)

    def test_changed_or_missing_upstream_inputs(self):
        self.invoke("--verify-inputs")
        self.invoke()
        for name in ("registry/xml/cl.xml", "headers/CL/cl.h"):
            with self.subTest(name=name):
                path = self.root / "upstream/khronos" / name
                original = path.read_bytes()
                path.write_bytes(original + b"\n")
                self.invoke("--check", failure=f"SHA-256 mismatch for {name}")
                path.unlink()
                self.invoke("--verify-inputs", failure=f"cannot read upstream input {name}")
                path.write_bytes(original)

    def test_unexpected_upstream_input(self):
        (self.root / "upstream/khronos/headers/CL/extra.h").touch()
        self.invoke("--verify-inputs", failure="unexpected Khronos inputs: headers/CL/extra.h")