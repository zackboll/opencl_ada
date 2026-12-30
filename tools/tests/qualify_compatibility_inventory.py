#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Positive inventory and targeted negative fixtures (separate from generator tests)."""

import unittest
from unittest.mock import patch

from validate_managed_compatibility import DEPENDENCIES, EVIDENCE, MANAGED, NATIVE, OBSERVATIONS, WITNESSES, validate


class InventoryFixtures(unittest.TestCase):
    managed = MANAGED.read_text()
    evidence = EVIDENCE.read_text()
    anchor = "Discovery.Platforms|Enumerate|1.0|clGetPlatformIDs|-|-|discovery\n"

    def changed(self, text, old, new):
        self.assertEqual(text.count(old), 1, old)
        return text.replace(old, new, 1)

    def test_positive(self):
        inventory = validate(self.managed, self.evidence)
        self.assertEqual(len(inventory), 250)
        for name in ("Discovery.Devices.Linker_Available", "Programs.Compilation.Compile", "Programs.Compilation.Link"):
            self.assertEqual(inventory[name]["minimum_core"], "1.2")
            self.assertEqual({item["status"] for item in inventory[name]["qualification"].values()}, {"NOT_EXECUTED"})
        self.assertEqual(inventory["Programs.Is_Failed_Link"]["commands"], [])
        self.assertIn("clEnqueueMapImage", inventory["Images.Mapping.Map#1"]["commands"])
        self.assertIn("CL_IMAGE_ELEMENT_SIZE", inventory["Images.Mapping.Map#2"]["selectors"])
        self.assertIn("clGetEventInfo", inventory["Images.Mapping.Synchronize"]["commands"])
        self.assertEqual(inventory["Images.Create_2D"]["minimum_core"], "1.2")
        self.assertIn("image-support", inventory["Images.Read"]["requirements"])
        self.assertIn("clRetainMemObject", inventory["Buffers.Mapping.Map#1"]["commands"])
        self.assertEqual(inventory["Buffers.Mapping.Unmap"]["minimum_core"], "1.0")
        self.assertEqual(inventory["Buffers.Fill"]["minimum_core"], "1.2")
        self.assertIn("clFinish", inventory["Buffers.Copy"]["commands"])
        self.assertIn("CL_PROGRAM_BINARY_TYPE", inventory["Execution.Run"]["selectors"])
        self.assertIn("CL_EVENT_CONTEXT", inventory["Events.Transfers.Enqueue_Read"]["selectors"])
        self.assertEqual(len(inventory["Execution.Run"]["qualification"]), 6)
        self.assertEqual(inventory["Events.Profiling"]["qualification"][
            "hosted-oclgrind-21.10-3-linux-aarch64"]["status"], "FAIL")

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

    def test_reviewed_false_acceptances(self):
        for name, old, new, diagnostic in (
            ("A", "clReleaseCommandQueue $observe|-|-|transfer-detail",
             "clReleaseCommandQueue $observe|-|-|transfer",
             r"operation-specific evidence mismatch: Events\.Transfers\.Finalize"),
            ("B", "|profiling-enabled completed-command|profiling", "|completed-command|event",
             r"audited native dependency mismatch: Events\.Profiling/requirements"),
            ("C", "Execution|Run|1.2|$dispatch clFinish", "Execution|Run|1.0|clEnqueueNDRangeKernel clFinish",
             r"audited native dependency mismatch: Execution\.Run/commands"),
        ):
            with self.subTest(finding=name), self.assertRaisesRegex(ValueError, diagnostic):
                validate(self.changed(self.managed, old, new), self.evidence)
            print(f"PASS: review finding {name} rejected at {diagnostic}")

    def test_r1_native_and_assignment_controls(self):
        for old, new, diagnostic in (
            ("Events|Is_Open|-|-|-|-|event-open-unobserved", "Events|Is_Open|-|-|-|-|event",
             r"operation-specific evidence mismatch: Events\.Is_Open"),
            ("CL_KERNEL_ATTRIBUTES|-|kernel-attributes", "CL_KERNEL_ATTRIBUTES|-|kernel",
             r"operation-specific evidence mismatch: Kernels\.Attributes"),
            ("Run|1.2|$dispatch clFinish", "Run|1.2|$dispatch",
             r"audited native dependency mismatch: Execution\.Run/commands"),
            ("Events|Associated_Context|1.1|clGetEventInfo|CL_EVENT_CONTEXT",
             "Events|Associated_Context|1.0|clGetEventInfo|CL_EVENT_COMMAND_QUEUE",
             r"audited native dependency mismatch: Events\.Associated_Context/selectors"),
            ("Execution|Run|1.2|$dispatch clFinish", "Execution|Run|1.2|$dispatch clFlush",
             r"audited native dependency mismatch: Execution\.Run/commands"),
            ("available-device loader:resolved-core optional:profiling", "available-device optional:profiling",
             r"audited native dependency mismatch: Command_Queues\.Create:With_Properties/requirements"),
            ("|earlier:cl_khr_fp64|execution", "|-|execution",
             r"audited native dependency mismatch: Discovery\.Devices\.Double_Precision/requirements"),
            (" CL_PLATFORM_NUMERIC_VERSION_KHR@cl_khr_extended_versioning", "",
             r"audited native dependency mismatch: Discovery\.Platforms\.Runtime_Version/selectors"),
            ("Events.Execution|Enqueue|1.2|$dispatch $dependencies", "Events.Execution|Enqueue|1.2|$dispatch",
             r"audited native dependency mismatch: Events\.Execution\.Enqueue/commands"),
            ("Buffers|Read|1.0|clEnqueueReadBuffer $range|-", "Buffers|Read|1.0|clEnqueueReadBuffer|-",
             r"audited native dependency mismatch: Buffers\.Read/commands"),
        ):
            with self.subTest(old=old), self.assertRaisesRegex(ValueError, diagnostic):
                validate(self.changed(self.managed, old, new), self.evidence)

    def test_opencl015_buffer_command_controls(self):
        for old, new, diagnostic in (
            ("Buffers|Fill|1.2|", "Buffers|Fill|1.0|", r"inconsistent core minimum: Buffers\.Fill"),
            ("Buffers|Copy|1.0|clEnqueueCopyBuffer clFinish $range",
             "Buffers|Copy|1.0|clEnqueueCopyBuffer $range",
             r"audited native dependency mismatch: Buffers\.Copy/commands"),
            ("clFinish $range|-|valid-buffer-range|buffer-commands\nBuffers|Fill",
             "clFinish $range|-|valid-buffer-range|buffer\nBuffers|Fill",
             r"operation-specific evidence mismatch: Buffers\.Copy"),
        ):
            with self.subTest(old=old), self.assertRaisesRegex(ValueError, diagnostic):
                validate(self.changed(self.managed, old, new), self.evidence)
        # Promoting the new profile from mocks or from runs that predate it.
        for old, new, diagnostic in (
            ("buffer-commands|NOT_EXECUTED|NOT_EXECUTED|buffer_live/buffer_live",
             "buffer-commands|PASS|PASS|buffer_mock/buffer_live", "unsupported promotion or non-live witness"),
        ):
            with self.subTest(old=old), self.assertRaisesRegex(ValueError, diagnostic):
                validate(self.managed, self.changed(self.evidence, old, new))
        # The SIM_LIVE/POCL_LIVE allowlists deliberately omit buffer-commands,
        # so even an otherwise well-formed PASS claim cannot be promoted.
        with self.assertRaisesRegex(ValueError, "unsupported promotion or non-live witness: buffer-commands"):
            validate(self.managed, self.changed(
                self.evidence, "buffer-commands|NOT_EXECUTED|NOT_EXECUTED|buffer_live/buffer_live",
                "buffer-commands|PASS|PASS|buffer_live/buffer_live"))

    def test_opencl016_mapping_controls(self):
        mapping = ("Buffers.Mapping|Map#1 Map#2|1.0|clEnqueueMapBuffer clRetainMemObject clRetainCommandQueue "
                   "clReleaseMemObject clReleaseCommandQueue $range|-|valid-buffer-range|buffer-mapping")
        for old, new, diagnostic in (
            (mapping, mapping.replace("|1.0|", "|1.2|"), r"inconsistent core minimum: Buffers\.Mapping"),
            (mapping, mapping.replace(" clRetainMemObject", ""),
             r"audited native dependency mismatch: Buffers\.Mapping\.Map#1/commands"),
            (mapping, mapping.replace(" clRetainCommandQueue", ""),
             r"audited native dependency mismatch: Buffers\.Mapping\.Map#1/commands"),
            ("Buffers.Mapping|Synchronize|1.0|clFinish clGetEventInfo|",
             "Buffers.Mapping|Synchronize|1.0|clGetEventInfo|",
             r"audited native dependency mismatch: Buffers\.Mapping\.Synchronize/commands"),
            ("Buffers.Mapping|Unmap|1.0|clEnqueueUnmapMemObject|-|-|buffer-mapping",
             "Buffers.Mapping|Unmap|1.0|clEnqueueUnmapMemObject|-|-|buffer",
             r"operation-specific evidence mismatch: Buffers\.Mapping\.Unmap"),
            ("Buffers.Mapping|Read Write|-|-|-|-|buffer-mapping\n", "",
             r"missing=\['Buffers\.Mapping\.Read', 'Buffers\.Mapping\.Write'\]"),
        ):
            with self.subTest(old=old), self.assertRaisesRegex(ValueError, diagnostic):
                validate(self.changed(self.managed, old, new), self.evidence)
        # Neither a mock nor a well-formed PASS claim promotes the new profile.
        for new in ("buffer-mapping|PASS|PASS|buffer_map/buffer_live", "buffer-mapping|PASS|PASS|buffer_live/buffer_live"):
            with self.subTest(new=new), self.assertRaisesRegex(
                    ValueError, "unsupported promotion or non-live witness: buffer-mapping"):
                validate(self.managed, self.changed(
                    self.evidence, "buffer-mapping|NOT_EXECUTED|NOT_EXECUTED|buffer_live/buffer_live", new))

    def test_opencl017_image_controls(self):
        create = "Images|Create_2D|1.2|clCreateImage|-|image-support|image"
        write = ("Images|Write|1.0|clEnqueueWriteImage clGetImageInfo clGetMemObjectInfo clGetCommandQueueInfo|"
                 "CL_IMAGE_FORMAT CL_IMAGE_ELEMENT_SIZE CL_IMAGE_WIDTH CL_IMAGE_HEIGHT CL_MEM_CONTEXT CL_QUEUE_CONTEXT|"
                 "image-support managed-format|image")
        for old, new, diagnostic in (
            # clCreateImage is core 1.2: a 1.0 claim is a version-floor error.
            (create, create.replace("|1.2|", "|1.0|"), r"inconsistent core minimum: Images\.Create_2D"),
            # Silent fallback to a legacy constructor is an audited-contract mismatch.
            (create, create.replace("clCreateImage|", "clCreateImage clCreateImage2D|"),
             r"audited native dependency mismatch: Images\.Create_2D/commands"),
            # Dropping the capability requirement or the element-size selector.
            (create, create.replace("|image-support|", "|-|"),
             r"audited native dependency mismatch: Images\.Create_2D/requirements"),
            (write, write.replace(" CL_IMAGE_ELEMENT_SIZE", ""),
             r"audited native dependency mismatch: Images\.Write/selectors"),
            (write, write.replace(" CL_MEM_CONTEXT", ""),
             r"audited native dependency mismatch: Images\.Write/selectors"),
            # The capability requirement cannot be witnessed by a version-only profile.
            (create, create.replace("-|image-support|image", "-|image-support|discovery"),
             r"image-support requires a capability-checked witness"),
            ("Images|Supported_Formats|1.0|clGetSupportedImageFormats|-|-|image-capability\n", "",
             r"missing=\['Images\.Supported_Formats'\]"),
        ):
            with self.subTest(new=new), self.assertRaisesRegex(ValueError, diagnostic):
                validate(self.changed(self.managed, old, new), self.evidence)
        # No new image profile is promoted by these local runs or by a mock.
        for profile, ref in (("image", "image_live/image_live"), ("image-capability", "image_live/image_live"),
                             ("image", "image_mock/image_live")):
            line = next(l for l in self.evidence.splitlines() if l.startswith(profile + "|"))
            promoted = f"{profile}|PASS|PASS|{ref}|-"
            with self.subTest(profile=profile, ref=ref), self.assertRaisesRegex(
                    ValueError, f"unsupported promotion or non-live witness: {profile}"):
                validate(self.managed, self.changed(self.evidence, line, promoted))

    def test_opencl018_image_operation_controls(self):
        rows = {line.split("|")[1]: line for line in self.managed.splitlines()
                if line.startswith("Images.Operations|")}
        copy, fill = rows["Copy"], rows["Fill#1 Fill#2"]
        for old, new, diagnostic in (
            # clEnqueueFillImage is core 1.2; the other three commands are 1.0.
            (fill, fill.replace("|1.2|", "|1.0|"), r"inconsistent core minimum: Images\.Operations\.Fill"),
            (copy, copy.replace("|1.0|", "|1.2|"), r"inconsistent core minimum: Images\.Operations\.Copy"),
            (copy, copy.replace(" clFinish", ""),
             r"audited native dependency mismatch: Images\.Operations\.Copy/commands"),
            (fill, fill.replace("clEnqueueFillImage", "clEnqueueWriteImage"),
             r"inconsistent core minimum|audited native dependency mismatch"),
            (copy, copy.replace("|image-support managed-format|", "|managed-format|"),
             r"audited native dependency mismatch: Images\.Operations\.Copy/requirements"),
            (rows["Copy_To_Buffer"], rows["Copy_To_Buffer"].replace(" CL_MEM_SIZE", ""),
             r"audited native dependency mismatch: Images\.Operations\.Copy_To_Buffer/selectors"),
            (copy, copy.replace("|image-operations", "|discovery"),
             r"image-support requires a capability-checked witness"),
            # The object-lifecycle image witness is not a computation witness.
            (copy, copy.replace("|image-operations", "|image"),
             r"operation-specific evidence mismatch: Images\.Operations\.Copy"),
            (rows["Copy_From_Buffer"] + "\n", "", r"missing=\['Images\.Operations\.Copy_From_Buffer'\]"),
        ):
            with self.subTest(new=new), self.assertRaisesRegex(ValueError, diagnostic):
                validate(self.changed(self.managed, old, new), self.evidence)
        line = next(l for l in self.evidence.splitlines() if l.startswith("image-operations|"))
        for ref in ("image_ops_live/image_ops_live", "image_ops_mock/image_ops_live"):
            with self.subTest(ref=ref), self.assertRaisesRegex(
                    ValueError, "unsupported promotion or non-live witness: image-operations"):
                validate(self.managed, self.changed(
                    self.evidence, line, f"image-operations|PASS|PASS|{ref}|-"))

    def test_opencl019_sampler_controls(self):
        rows = {line.split("|")[1]: line for line in self.managed.splitlines() if line.startswith("Samplers|")}
        create, addressing = rows["Create"], rows["Addressing_Mode"]
        image, sampler = (next(l for l in self.managed.splitlines() if l.startswith(f"Kernels|Set_Argument#{n}|"))
                          for n in (12, 13))
        for old, new, diagnostic in (
            # The 2.0 constructor is not a silent replacement or fallback.
            (create, create.replace("clCreateSampler|", "clCreateSampler clCreateSamplerWithProperties|"),
             r"unknown native command or selector: clCreateSamplerWithProperties"),
            (create, create.replace("|1.0|", "|1.2|"), r"inconsistent core minimum: Samplers\.Create"),
            (create, create.replace("|image-support|", "|-|"),
             r"audited native dependency mismatch: Samplers\.Create/requirements"),
            (addressing, addressing.replace("CL_SAMPLER_ADDRESSING_MODE", "CL_SAMPLER_FILTER_MODE"),
             r"audited native dependency mismatch: Samplers\.Addressing_Mode/selectors"),
            (image, image.replace(" clRetainMemObject", ""),
             r"audited native dependency mismatch: Kernels\.Set_Argument#12/commands"),
            (sampler, sampler.replace("clRetainSampler", "clRetainMemObject"),
             r"audited native dependency mismatch: Kernels\.Set_Argument#13/commands"),
            (sampler, sampler.replace("|image-arguments", "|execution"),
             r"image-support requires a capability-checked witness"),
        ):
            with self.subTest(new=new), self.assertRaisesRegex(ValueError, diagnostic):
                validate(self.changed(self.managed, old, new), self.evidence)
        for profile in ("image-arguments", "sampler"):
            line = next(l for l in self.evidence.splitlines() if l.startswith(profile + "|"))
            with self.subTest(profile=profile), self.assertRaisesRegex(
                    ValueError, f"unsupported promotion or non-live witness: {profile}"):
                validate(self.managed, self.changed(
                    self.evidence, line, f"{profile}|PASS|PASS|image_kernel_live/image_kernel_live|-"))

    def test_r1_alias_erasure(self):
        with patch.dict(DEPENDENCIES, {"$range": DEPENDENCIES["$range"].replace(" CL_MEM_CONTEXT", "")}):
            with self.assertRaisesRegex(ValueError, r"audited native dependency mismatch: Buffers\.Write/selectors"):
                validate(self.managed, self.evidence)

    def test_r1_observation_controls(self):
        observed = OBSERVATIONS.read_text()
        for old, new, diagnostic in (
            ("|transfer-basic|PASS|transfer_live|", "|transfer-basic|PASS|event_live|",
             "unrelated live observation: .*?/transfer-basic/event_live"),
            ("hosted-sim-arm@156350738507|capabilities", "hosted-sim-arm@156350738564|capabilities",
             "observation provenance mismatch: hosted-sim-arm@156350738564"),
            ("|profiling|FAIL|event_live|", "|profiling|NOT_EXECUTED|event_live|",
             "runtime evidence claim differs from audited observation: .*?/profiling"),
        ):
            with self.subTest(old=old), self.assertRaisesRegex(ValueError, diagnostic):
                validate(self.managed, self.evidence, observed=self.changed(observed, old, new))

    def test_r1_missing_operation_identity(self):
        with self.assertRaisesRegex(ValueError, r"operation-specific evidence identity inventory differs: "
                                                r"missing=\['Events\.Transfers\.Finalize'\]"):
            validate(self.managed, self.evidence, witnesses=WITNESSES.read_text().replace(
                next(row for row in WITNESSES.read_text().splitlines() if row.startswith("Events.Transfers|Finalize|")),
                ""))

    def test_r1_grouped_rows(self):
        original = "Events|Wait#1 Wait#2 Wait#3|1.1|clWaitForEvents $dependencies|-|same-context-events dependency-list-budget|event"
        split = "\n".join(original.replace("Wait#1 Wait#2 Wait#3", ops)
                          for ops in ("Wait#3", "Wait#2 Wait#1"))
        self.assertEqual(validate(self.changed(self.managed, original, split), self.evidence),
                         validate(self.managed, self.evidence))

    def test_r1_consistent_reviewed_update(self):
        # Model a future reviewed validation change: the transfer copy now
        # performs a buffer-size query. No production edit is made by this fixture.
        prefix = "Events.Transfers|Copy_Result|"
        row = prefix + "1.0|clGetMemObjectInfo|CL_MEM_SIZE|valid-buffer-range"
        managed = self.changed(self.managed, prefix + "-|-|-|-|transfer", row + "|transfer")
        contract = self.changed(NATIVE.read_text(),
                                "Events.Transfers|Is_Open State Status Borrow Copy_Result|-|-|-|-",
                                "Events.Transfers|Is_Open State Status Borrow|-|-|-|-\n" + row)
        self.assertEqual(validate(managed, self.evidence, native=contract)["Events.Transfers.Copy_Result"]["selectors"],
                         ["CL_MEM_SIZE"])


if __name__ == "__main__":
    unittest.main()