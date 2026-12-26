# SPDX-License-Identifier: Apache-2.0
"""Independent controls for the OPENCL-023 qualification gates."""

import subprocess
import unittest

from qualify_kernel_argument_info_mutations import ROOT, run_oracle
from verify_argument_witness import verify


class MutationVerdictTests(unittest.TestCase):
    abi = "raised PROGRAM_ERROR : argument layouts or constants"
    fixture = "argument mock: argument index forwarding"

    def simulate(self, text, action, *, mode="abi", label="argument layouts or constants", timeout=5):
        run_oracle(["sh", "-c", f'printf "%s\\n" "$1" >&2; {action}', "oracle", text],
                   ROOT, mode, label, timeout)

    def test_oracle_conventions(self):
        self.simulate(self.abi, "exit 1")
        self.simulate("exact type\n\nraised PROGRAM_ERROR : exact type", "exit 1", mode="mock", label="exact type")
        self.simulate(self.fixture, "ulimit -c 0; kill -ABRT $$", mode="mock", label="argument index forwarding")
        self.simulate(self.fixture + "\n\nraised PROGRAM_ERROR : unhandled signal", "exit 1",
                      mode="mock", label="argument index forwarding")

    def test_matching_diagnostic_then_timeout(self):
        for mode, text, label in (("abi", self.abi, "argument layouts or constants"),
                                  ("mock", self.fixture, "argument index forwarding")):
            with self.subTest(mode=mode):
                with self.assertRaises(subprocess.TimeoutExpired) as caught:
                    self.simulate(text, "exec sleep 10", mode=mode, label=label, timeout=0.5)
                self.assertIn(text.encode(), caught.exception.stderr)

    def test_unrelated_dispositions(self):
        for code in (0, 2, 124, 125, 126, 127, 134, 137, 143):
            with self.subTest(code=code), self.assertRaises(RuntimeError):
                self.simulate(self.abi, f"exit {code}")
        for sig in ("TERM", "KILL", "ABRT"):
            with self.subTest(sig=sig), self.assertRaises(RuntimeError):
                self.simulate(self.abi, f"ulimit -c 0; kill -{sig} $$")
        with self.assertRaises(FileNotFoundError):
            run_oracle(["./missing-argument-oracle"], ROOT, "abi", "argument layouts or constants")

    def test_unrelated_failure(self):
        for text in ("argument layouts or constants", self.abi + " extra", self.abi + "\nother error"):
            with self.subTest(text=text), self.assertRaises(RuntimeError):
                self.simulate(text, "exit 1")
        with self.assertRaises(RuntimeError):
            self.simulate(self.fixture, "exit 1", mode="mock", label="argument index forwarding")


def build(option, images=True):
    result = f"""  Device: CPU
{option} -cl-kernel-arg-info
  Image support: {str(images).upper()}
  Argument 0: a uchar* GLOBAL NO_ACCESS_QUALIFIER flags 3
  Argument 1: b uchar* CONSTANT_SPACE NO_ACCESS_QUALIFIER flags 1
  Argument 2: out uchar* GLOBAL NO_ACCESS_QUALIFIER flags 4
  Argument 3: bias int PRIVATE_SPACE NO_ACCESS_QUALIFIER flags 0
  Argument 4: scratch uchar* LOCAL NO_ACCESS_QUALIFIER flags 0
"""
    if images:
        result += """  Argument 0: src image2d_t GLOBAL READ_ONLY flags 0
  Argument 1: dst image2d_t GLOBAL WRITE_ONLY flags 0
  Properties: attempted 35, verified 35, unavailable 0, capability-skipped 0
"""
    else:
        result += """  Image support unavailable; skipped image arguments
  Properties: attempted 25, verified 25, unavailable 0, capability-skipped 10
"""
    marker = "Introspection verified" if images else "Introspection verified for non-image arguments only"
    return result + f"""  {marker}
  All 256 results match the CPU calculation
Execution verified; every owner explicitly closed
"""


class WitnessTests(unittest.TestCase):
    first = build("Without")
    second = build("With")
    missing = (first.replace("flags 3", "flags ?\n    a: qualifiers unavailable (-19)")
               .replace("verified 35, unavailable 0", "verified 34, unavailable 1")
               .replace("Introspection verified", "Introspection not fully qualified; unavailable properties: 1"))

    def test_complete_and_optional(self):
        for first in (self.first, self.missing):
            verify(first + self.second, require_images=True)
        verify(build("Without", False) + build("With", False), require_images=False)

    def test_incomplete_or_duplicate_observations(self):
        for line in self.first.splitlines(keepends=True):
            for replacement in ("", line * 2):
                with self.subTest(line=line, replacement=replacement), self.assertRaises(ValueError):
                    verify(self.first.replace(line, replacement) + self.second, require_images=True)
        with self.assertRaises(ValueError):
            verify(self.first + self.first, require_images=True)

    def test_false_counts_and_success(self):
        for field in ("attempted 35", "verified 35", "unavailable 0", "capability-skipped 0"):
            with self.subTest(field=field), self.assertRaises(ValueError):
                verify(self.first + self.second.replace(field, field + "1"), require_images=True)
        for altered in (self.missing.replace("(-19)", "(-49)"),
                        self.missing.replace("not fully qualified; unavailable properties: 1", "verified"),
                        self.missing.replace("verified 34, unavailable 1", "verified 35, unavailable 0"),
                        self.first.replace("flags 3", "flags 1")):
            with self.assertRaises(ValueError):
                verify(altered + self.second, require_images=True)
        with self.assertRaises(ValueError):
            verify(self.first + self.missing.replace("Without", "With"), require_images=True)

    def test_inappropriate_skips(self):
        skipped = build("Without", False) + build("With", False)
        with self.assertRaises(ValueError):
            verify(skipped, require_images=True)
        for altered in (skipped.replace("FALSE", "TRUE"), self.first + build("With", False),
                        skipped.replace("skipped 10", "skipped 15"),
                        skipped.replace(" for non-image arguments only", "")):
            with self.assertRaises(ValueError):
                verify(altered, require_images=False)