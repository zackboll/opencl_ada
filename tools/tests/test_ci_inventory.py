# SPDX-License-Identifier: Apache-2.0

from copy import deepcopy
import json
from subprocess import CompletedProcess
import sys
import unittest
from unittest.mock import patch

from qualify_ci_inventory import MANIFEST, REQUIRED_SUITES, ROOT, run_shard, unique_keys, validate


class QualificationInventoryTests(unittest.TestCase):
    def setUp(self):
        self.manifest = json.loads(MANIFEST.read_text(encoding="utf-8"), object_pairs_hook=unique_keys)

    def test_complete_matrix(self):
        rows = validate(self.manifest)["include"]
        self.assertCountEqual(
            [(row["arch"], row["runner"], row["shard"]) for row in rows],
            [(arch, runner, shard) for arch, runner in (("x86_64", "ubuntu-24.04"),
                                                        ("aarch64", "ubuntu-24.04-arm"))
             for shard in ("1", "2", "3", "4")],
        )
        for arch in ("x86_64", "aarch64"):
            self.assertCountEqual([suite for row in rows if row["arch"] == arch
                                   for suite in self.manifest["shards"][row["shard"]]], REQUIRED_SUITES)

    def test_omitted_suite_is_rejected(self):
        suite = self.manifest["shards"]["1"].pop()
        with self.assertRaisesRegex(ValueError, rf"missing \['{suite}'\]"):
            validate(self.manifest)

    def test_duplicate_assignment_is_rejected(self):
        suite = self.manifest["shards"]["2"][0]
        for target in ("1", "2"):
            with self.subTest(target=target):
                copy = deepcopy(self.manifest)
                copy["shards"][target].append(suite)
                with self.assertRaisesRegex(ValueError, rf"duplicate assignments \['{suite}'\]"):
                    validate(copy)

    def test_missing_architecture_is_rejected(self):
        for row in self.manifest["architectures"]:
            with self.subTest(arch=row["arch"]):
                copy = deepcopy(self.manifest)
                copy["architectures"].remove(row)
                with self.assertRaisesRegex(ValueError, rf"architecture coverage: missing .*'{row['arch']}'"):
                    validate(copy)

    def test_mismatched_runner_is_rejected(self):
        self.manifest["architectures"][1]["runner"] = self.manifest["architectures"][0]["runner"]
        with self.assertRaisesRegex(ValueError, "architecture coverage: missing"):
            validate(self.manifest)

    def test_duplicate_json_key_is_rejected(self):
        with self.assertRaisesRegex(ValueError, "duplicate JSON key: 1"):
            json.loads('{"1": ["abi"], "1": ["queue"]}', object_pairs_hook=unique_keys)

    def test_shard_runs_every_suite_and_reports_failure(self):
        for statuses in ((0, 0), (1, 0)):
            with (self.subTest(statuses=statuses),
                  patch.dict("os.environ", {"GITHUB_STEP_SUMMARY": ""}),
                  patch("builtins.print"),
                  patch("subprocess.run", side_effect=[CompletedProcess([], code) for code in statuses]) as run):
                self.assertEqual(run_shard("1", ("abi", "queue")), int(any(statuses)))
                self.assertEqual(
                    [call.args[0] for call in run.call_args_list],
                    [[sys.executable, "-u", ROOT / f"tools/tests/qualify_{suite}_mutations.py"]
                     for suite in ("abi", "queue")],
                )
