# SPDX-License-Identifier: Apache-2.0

from copy import deepcopy
from contextlib import redirect_stdout
from io import StringIO
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
from tempfile import TemporaryDirectory
from textwrap import dedent
from time import monotonic, sleep
import unittest
from unittest.mock import patch

from mutation_commands import JOBS_ENV, budgeted
from mutation_resources import Limits, MIB, runner_limits
from qualify_ci_inventory import MANIFEST, REQUIRED_SUITES, concurrency, execute, run_shard, unique_keys, validate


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


class SchedulerTests(unittest.TestCase):
    def setUp(self):
        directory = TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.seed = self.root / "seed"
        self.seed.mkdir()
        (self.seed / "settings.toml").write_text("")
        self.env = {**os.environ, "ALIRE_SETTINGS_DIR": str(self.seed), JOBS_ENV: "2"}

    def script(self, name, code):
        (self.root / name).write_text(dedent(code))

    def run_suites(self, suites, workers, scratch, timeout=10, cancelled=lambda: None,
                   sample=lambda _: None):
        scratch.mkdir()
        with (patch("qualify_ci_inventory.suite_script", side_effect=self.root.joinpath),
              patch("builtins.print")):
            return execute(suites, workers, timeout, scratch, self.env, cancelled, sample)

    def test_case_identity_isolation_ceiling_and_order(self):
        suites = ("slow", "fast", "last")
        for name in suites:
            self.script(name, """
                import os
                from pathlib import Path
                import sys
                from tempfile import gettempdir
                from time import sleep

                name = Path(sys.argv[0]).name
                temp = Path(gettempdir())
                settings = Path(os.environ['ALIRE_SETTINGS_DIR'])
                fixture = temp / 'fixture'
                fixture.mkdir()  # Fails on sharing or a repeat execution.
                assert settings.parent == temp == Path(os.environ['XDG_RUNTIME_DIR'])
                assert sys.dont_write_bytecode
                assert not (settings / 'private').exists()
                (settings / 'private').write_text(name)
                sleep(0.8 if name == 'slow' else 0.2)
                for case in ('unmodified', 'mutation A', 'mutation B'):
                    print(f'{name}: {case}: {os.environ["OPENCL_MUTATION_COMPILER_JOBS"]}')
            """)
        logs = []
        for workers in (1, 2):
            with self.subTest(workers=workers):
                scratch = self.root / str(workers)
                counts = []
                rows = self.run_suites(suites, workers, scratch, sample=lambda pids: counts.append(len(pids)))
                self.assertEqual([(suite, status) for suite, status, _ in rows],
                                 [(suite, "PASS") for suite in suites])
                self.assertEqual(max(counts), workers)
                logs.append([(scratch / str(i) / "suite.log").read_text().splitlines()
                             for i in range(len(suites))])
                self.assertEqual(sorted(p.name for p in scratch.iterdir()), ["0", "1", "2"])
                if workers == 2:
                    self.assertGreater(rows[0][2], rows[1][2])
        self.assertEqual(logs[0], logs[1])
        self.assertEqual(logs[0], [[f"{suite}: {case}: 2"
                                   for case in ("unmodified", "mutation A", "mutation B")]
                                  for suite in suites])

    def test_nonzero_exception_and_launch_failure_do_not_omit_next_suite(self):
        self.script("failure", "raise SystemExit(7)")
        self.script("exception", "raise RuntimeError('intentional')")
        self.script("last", "print('end')")
        scratch = self.root / "scratch"
        real_popen = subprocess.Popen

        def spawn(args, **kwargs):
            if args[-1].name == "launch":
                raise OSError("intentional launch failure")
            return real_popen(args, **kwargs)

        with patch("subprocess.Popen", side_effect=spawn):
            rows = self.run_suites(("failure", "exception", "launch", "last"), 2, scratch)
        self.assertEqual([status for _, status, _ in rows], ["FAIL (7)", "FAIL (1)", "FAIL (launch)", "PASS"])
        self.assertIn("RuntimeError: intentional", (scratch / "1/suite.log").read_text())
        self.assertIn("intentional launch failure", (scratch / "2/suite.log").read_text())

    def test_duplicate_execution_is_rejected(self):
        with self.assertRaisesRegex(ValueError, "distinct suite"):
            self.run_suites(("same", "same"), 2, self.root / "scratch")

    def test_shard_exit_summary_and_scratch_cleanup(self):
        self.script("failure", "raise SystemExit(7)")
        self.script("success", "print('completed')")
        limits = Limits(1, (0,), None, None, 4096 * MIB)
        summary = self.root / "summary"
        scratches = []

        def prepare(scratch):
            scratches.append(scratch)
            return dict(self.env)

        for cancelled, expected in ((None, 1), (signal.SIGTERM, 143)):
            with (patch("qualify_ci_inventory.alire_environment", side_effect=prepare),
                  patch("qualify_ci_inventory.suite_script", side_effect=self.root.joinpath),
                  patch.dict(os.environ, {"GITHUB_STEP_SUMMARY": str(summary)}),
                  redirect_stdout(StringIO())):
                self.assertEqual(run_shard("1", ("failure", "success"), 1, 1, 10,
                                           limits, lambda: cancelled), expected)
        self.assertEqual(len(scratches), 2)
        self.assertTrue(all(not scratch.exists() for scratch in scratches))
        self.assertIn("| `failure` | FAIL (7) |", summary.read_text())
        self.assertIn("| `success` | PASS |", summary.read_text())
        self.assertIn("| `success` | NOT RUN |", summary.read_text())

    def sleeping_tree(self):
        # timeout used to leave its mock in a separate process group. A child
        # would write the marker after cancellation if it survived that group.
        self.script("slow", """
            import os
            from pathlib import Path
            import subprocess
            import sys
            from tempfile import gettempdir
            from time import sleep
            from mutation_commands import budgeted
            mark = Path(gettempdir()) / 'survived'
            child = subprocess.Popen(budgeted(['timeout', '15', sys.executable, '-c',
                'from pathlib import Path; import sys,time; time.sleep(2); Path(sys.argv[1]).touch()', str(mark)]))
            (mark.parent / 'ready').write_text(str(child.pid))
            sleep(15)
        """)
        self.script("next", "print('ran')")
        self.env["PYTHONPATH"] = str(Path(__file__).resolve().parent)

    def assert_timeout_child_stopped(self, worker):
        pid = (worker / "ready").read_text()
        stat = Path(f"/proc/{pid}/stat")
        for _ in range(40):
            try:
                alive = stat.read_text().rpartition(") ")[2][0] != "Z"
            except FileNotFoundError:
                alive = False
            if not alive:
                break
            sleep(0.025)
        self.assertFalse(alive)
        self.assertFalse((worker / "survived").exists())

    def test_timeout_kills_command_group_and_runs_next_suite(self):
        self.sleeping_tree()
        scratch = self.root / "scratch"
        rows = self.run_suites(("slow", "next"), 1, scratch, timeout=1)
        self.assertEqual([status for _, status, _ in rows], ["TIMEOUT", "PASS"])
        self.assert_timeout_child_stopped(scratch / "0")

    def test_cancellation_kills_command_group_and_stops_dispatch(self):
        self.sleeping_tree()
        scratch = self.root / "scratch"
        deadline = monotonic() + 5
        rows = self.run_suites(("slow", "next"), 1, scratch, cancelled=lambda: signal.SIGTERM
                               if (scratch / "0/ready").exists() or monotonic() > deadline else None)
        self.assertEqual([status for _, status, _ in rows], ["CANCELLED", "NOT RUN"])
        self.assert_timeout_child_stopped(scratch / "0")
        self.assertFalse((scratch / "1").exists())


class BudgetTests(unittest.TestCase):
    def test_inherited_cgroup_limits_and_headroom(self):
        with TemporaryDirectory() as directory:
            root = Path(directory)
            proc = root / "proc"
            (proc / "self").mkdir(parents=True)
            (proc / "self/cgroup").write_text("0::/parent/leaf\n")
            (proc / "meminfo").write_text("MemTotal: 16777216 kB\nMemAvailable: 8388608 kB\n")
            groups = root / "groups"
            parent = groups / "parent"
            leaf = parent / "leaf"
            leaf.mkdir(parents=True)
            for path, files in ((groups, {"cpu.max": "max 100000", "memory.max": "max"}),
                                (parent, {"cpu.max": "250000 100000", "memory.max": str(4096 * MIB),
                                          "memory.current": str(2048 * MIB)}),
                                (leaf, {"cpu.max": "max 100000", "memory.high": str(3072 * MIB),
                                        "memory.current": str(256 * MIB)})):
                for name, text in files.items():
                    (path / name).write_text(text)
            with (patch("mutation_resources.PROC", proc), patch("mutation_resources.CGROUP", groups),
                  patch("os.sched_getaffinity", return_value={0, 1, 2, 3})):
                limits = runner_limits()
        self.assertEqual(limits.cpu_quota, 2.5)
        self.assertEqual(limits.memory_limit_bytes, 3072 * MIB)
        self.assertEqual(limits.memory_available_bytes, 2048 * MIB)
        self.assertEqual(limits.budget, 1)

    def test_cpu_affinity_quota_and_memory_limit_the_budget(self):
        for affinity, quota, memory, slots in ((8, None, 8192, 4), (2, None, 8192, 2),
                                               (8, 3.6, 8192, 3), (8, None, 3000, 2),
                                               (8, 0.5, 256, 1)):
            with self.subTest(affinity=affinity, quota=quota, memory=memory):
                limits = Limits(32, tuple(range(affinity)), quota, None, memory * MIB)
                self.assertEqual(limits.budget, slots)
                self.assertLessEqual(concurrency(limits, 5, None, None)[0], slots)
                self.assertEqual(concurrency(limits, 5, 1, None), (1, slots))
                with self.assertRaisesRegex(ValueError, "exceeds"):
                    concurrency(limits, 5, slots + 1, 1)
                with self.assertRaisesRegex(ValueError, "exceeds"):
                    concurrency(limits, 5, 1, slots + 1)

    def test_explicit_benchmark_splits_and_no_nested_oversubscription(self):
        limits = Limits(4, (0, 1, 2, 3), None, None, 8192 * MIB)
        for workers, jobs in ((1, 4), (2, 2), (4, 1)):
            self.assertEqual(concurrency(limits, 4, workers, jobs), (workers, jobs))
        self.assertEqual(concurrency(limits, 4, None, None), (2, 2))
        self.assertEqual(concurrency(limits, 4, None, 4), (1, 4))
        self.assertEqual(concurrency(limits, 1, None, None), (1, 4))
        with self.assertRaisesRegex(ValueError, "exceeds"):
            concurrency(limits, 5, 4, 2)

    def test_compiler_and_timeout_forwarding_preserve_original_arguments(self):
        with patch.dict(os.environ, {JOBS_ENV: "2"}):
            self.assertEqual(budgeted(["alr", "-n", "build", "--", "-f", "-XMODE=mock"]),
                             ["alr", "-n", "build", "--", "-f", "-XMODE=mock", "-j2"])
            self.assertEqual(budgeted(["timeout", "-k", "5", "30", "./bin/mock"]),
                             ["timeout", "--foreground", "-k", "5", "30", "./bin/mock"])
        with patch.dict(os.environ, clear=True):
            self.assertEqual(budgeted(["alr", "-n", "build"]), ["alr", "-n", "build"])
