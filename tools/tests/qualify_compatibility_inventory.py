#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Positive inventory and targeted negative fixtures (separate from generator tests)."""

import unittest

from validate_managed_compatibility import EVIDENCE, MANAGED, validate


class InventoryFixtures(unittest.TestCase):
    managed = MANAGED.read_text()
    evidence = EVIDENCE.read_text()
    anchor = "Discovery.Platforms|Enumerate|1.0|clGetPlatformIDs|-|-|discovery\n"

    def test_positive(self):
        inventory = validate(self.managed, self.evidence)
        self.assertEqual(len(inventory), 158)
        self.assertIn("CL_PROGRAM_BINARY_TYPE", inventory["Execution.Run"]["selectors"])
        self.assertIn("CL_EVENT_CONTEXT", inventory["Events.Transfers.Enqueue_Read"]["selectors"])

    def test_negative_inventory(self):
        for old, new, diagnostic in (
            (self.anchor, "", "missing="),
            (self.anchor, self.anchor * 2, "duplicate operation"),
            ("clGetPlatformIDs", "clNotACommand", "unknown native command"),
            ("CL_PLATFORM_NAME", "CL_PLATFORM_NOT_A_SELECTOR", "unknown native command or selector"),
            ("Execution|Run|1.2", "Execution|Run|1.0", "inconsistent core minimum"),
            ("CL_PLATFORM_NUMERIC_VERSION@3.0", "CL_PLATFORM_NUMERIC_VERSION@2.0", "conditional version"),
            ("CL_PLATFORM_NUMERIC_VERSION_KHR@cl_khr_extended_versioning",
             "CL_PLATFORM_NUMERIC_VERSION_KHR@cl_khr_fp64", "unknown extension dependency"),
            ("OpenCL_C_Features|3.0|clGetDeviceInfo|CL_DEVICE_VERSION CL_DEVICE_OPENCL_C_FEATURES|-|modern-inventory",
             "OpenCL_C_Features|3.0|clGetDeviceInfo|CL_DEVICE_VERSION CL_DEVICE_OPENCL_C_FEATURES|-|discovery",
             "unsupported simulator promotion"),
            ("matching-kernel-parameter fp64-executable|execution",
             "matching-kernel-parameter fp64-executable|discovery", "capability-checked"),
        ):
            with self.subTest(old=old):
                self.assertIn(old, self.managed)
                with self.assertRaisesRegex(ValueError, diagnostic):
                    validate(self.managed.replace(old, new, 1), self.evidence)

    def test_negative_evidence(self):
        for old, new, diagnostic in (
            ("discovery|PASS|PASS|discovery_live/discovery_live",
             "discovery|PASS|PASS|discovery_mock/discovery_live", "non-live witness"),
            ("modern-queue|NOT_SUPPORTED|PASS", "modern-queue|PASS|PASS", "unsupported promotion"),
            ("OpenCL 1.2 lacks the core 3.0 inventories; the unavailable result was checked separately.",
             "-", "missing non-PASS reason"),
            ("Deterministic host-only checks; no independent runtime effect is claimed.",
             "-", "missing non-PASS reason"),
        ):
            with self.subTest(old=old):
                self.assertIn(old, self.evidence)
                with self.assertRaisesRegex(ValueError, diagnostic):
                    validate(self.managed, self.evidence.replace(old, new, 1))


if __name__ == "__main__":
    unittest.main()