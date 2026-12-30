# SPDX-License-Identifier: Apache-2.0
"""Negative controls for the OPENCL-021 mutation verdicts."""

import subprocess
import unittest

from qualify_partitioning_mutations import (
    ABI_CASES, BUILD_CASES, CONTROLS, FIXTURE_CHECKS, MOCK_CASES, ROOT, UNWINDING, run_build, run_oracle)


def report(mode, label, diagnostic):
    """The complete stderr of a genuine rejection, as the oracles print it."""
    if mode == "abi":
        return f"\nraised ADA.ASSERTIONS.ASSERTION_ERROR : {diagnostic}\n"
    if diagnostic in FIXTURE_CHECKS:
        return f"partitioning mock: {diagnostic}\n"
    ledgers = "ledger:   [R:s0]\nexpected: []\n" if diagnostic.startswith("native ledger: ") else ""
    end = f"partitioning mock: {UNWINDING[label]}\n" if label in UNWINDING else \
        f"\nraised PROGRAM_ERROR : {diagnostic}\n"
    return f"{ledgers}{diagnostic}\n{end}"


def shell(stderr, action, stdout=""):
    return ["sh", "-c", f'printf %s "$1"; printf %s "$2" >&2; {action}', "oracle", stdout, stderr]


# One case per rejection convention: Ada ABI assertion, C fixture, Ada driver,
# ledger comparison and fixture exit while the label unwinds.
CONVENTIONS = (
    ("abi", "signed affinity mask", "unsigned 64-bit affinity mask"),
    ("mock", "parent released", "root device released"),
    ("mock", "interior zero accepted", "interior zero"),
    ("mock", "counts reversed", "native ledger: both terminators"),
    ("mock", "duplicate identities owned", "duplicate identity: stage CREATED"),
    ("mock", "retain skipped", "native ledger: one retain"),
)


class OracleVerdictTests(unittest.TestCase):
    def simulate(self, case, action, *, stderr=None, stdout="", timeout=5):
        run_oracle(shell(report(*case) if stderr is None else stderr, action, stdout), ROOT, *case, timeout)

    def test_every_runtime_case_has_an_accepted_convention(self):
        cases = [(mode, label, diagnostic) for mode, rows in (("abi", ABI_CASES), ("mock", MOCK_CASES))
                 for _, label, diagnostic, _, build in rows if build is None]
        for case in cases:
            with self.subTest(case=case):
                self.simulate(case, "exit 1")
        # The two exception tables describe registered mutants only.
        self.assertLessEqual(FIXTURE_CHECKS, {diagnostic for _, _, diagnostic in cases})
        self.assertLessEqual(UNWINDING.keys(), {label for mode, label, _ in cases if mode == "mock"})

    def test_diagnostic_then_timeout(self):
        for case in CONVENTIONS:
            with self.subTest(case=case):
                with self.assertRaises(subprocess.TimeoutExpired) as caught:
                    self.simulate(case, "exec sleep 10", timeout=0.5)
                self.assertIn(case[2].encode(), caught.exception.stderr)

    def test_diagnostic_then_success(self):
        for case in CONVENTIONS:
            with self.subTest(case=case):
                with self.assertRaisesRegex(RuntimeError, "unexpected exit 0"):
                    self.simulate(case, "exit 0")

    def test_diagnostic_with_another_exit_code(self):
        for case in CONVENTIONS:
            with self.subTest(case=case):
                # Including timeout(1), shell launch errors and 128 + signal.
                for code in (2, 3, 124, 125, 126, 127, 134, 137, 139, 143):
                    with self.assertRaisesRegex(RuntimeError, f"unexpected exit {code};"):
                        self.simulate(case, f"exit {code}")

    def test_diagnostic_then_signal(self):
        for case in CONVENTIONS:
            with self.subTest(case=case):
                for name, number in (("ABRT", 6), ("KILL", 9), ("SEGV", 11), ("TERM", 15)):
                    with self.assertRaisesRegex(RuntimeError, f"unexpected exit -{number};"):
                        self.simulate(case, f"ulimit -c 0; kill -{name} $$")

    def test_launcher_failure(self):
        for case in CONVENTIONS:
            with self.subTest(case=case):
                with self.assertRaises(FileNotFoundError):
                    run_oracle(["./missing-partitioning-oracle"], ROOT, *case)
                with self.assertRaises(PermissionError):
                    run_oracle([str(ROOT / "LICENSE")], ROOT, *case)

    def test_unrelated_exception_or_diagnostic(self):
        for case in CONVENTIONS:
            with self.subTest(case=case):
                text = report(*case)
                for stderr in ("", "other\n", case[2] + "\n", text + "other\n", "other\n" + text, text + text,
                               "\nraised CONSTRAINT_ERROR : " + case[2] + "\n",
                               case[2] + "\n\nraised STORAGE_ERROR : " + case[2] + "\n",
                               case[2] + "\n\nraised PROGRAM_ERROR : unhandled signal\n",
                               text.replace(case[2], case[2] + " extra")):
                    with self.assertRaisesRegex(RuntimeError, "unexpected exit 1;"):
                        self.simulate(case, "exit 1", stderr=stderr)
                with self.assertRaises(RuntimeError):
                    self.simulate(case, "exit 1", stdout="PASS\n")

    def test_conventions_are_not_interchangeable(self):
        for case in CONVENTIONS:
            with self.subTest(case=case):
                for other in CONVENTIONS:
                    if other != case:
                        with self.assertRaises(RuntimeError):
                            self.simulate(case, "exit 1", stderr=report(*other))
        # An unwinding mutant must reach the fixture, and only those may.
        label = "duplicate identities owned"
        with self.assertRaises(RuntimeError):
            self.simulate(("mock", label, "interior zero"), "exit 1", stderr=report("mock", "", "interior zero"))
        with self.assertRaises(RuntimeError):
            self.simulate(("mock", "", "interior zero"), "exit 1", stderr=report("mock", label, "interior zero"))

    def test_unmodified_controls(self):
        for mode, passed in CONTROLS.items():
            with self.subTest(mode=mode):
                control = (mode, "unmodified", None)
                self.simulate(control, "exit 0", stderr="", stdout=passed + "32\n")
                for action, stderr, stdout in (("exit 1", "", passed), ("exit 0", "", ""), ("exit 0", "", "PASS\n"),
                                               ("exit 0", "other\n", passed), ("kill -TERM $$", "", passed)):
                    with self.assertRaises(RuntimeError):
                        self.simulate(control, action, stderr=stderr, stdout=stdout)
                with self.assertRaises(subprocess.TimeoutExpired):
                    self.simulate(control, "exec sleep 10", stderr="", stdout=passed, timeout=0.5)


ALIRE = 'ERROR: Command ["gprbuild", "-s"] exited with code 4\nERROR: Compilation failed.\n'
LINKED = "collect2: error: ld returned 1 exit status\n"


def compile_failure(unit, *messages):
    return (f"Compile\n   [Ada]          {unit}.adb\n\n   compilation of {unit}.adb failed\n\n"
            "gprbuild: *** compilation phase failed\n",
            "".join(f"{unit}.adb:42:69: error: {text}\n" for text in messages) + ALIRE)


def link_failure(unit, *symbols, extra=""):
    lines = "".join(f"/usr/bin/ld: {unit}.adb:(.text+0x{i}): undefined reference to `{symbol}'\n"
                    for i, symbol in enumerate(symbols))
    return (f"Link\n   [link]         {unit}.adb\ngprbuild: link of {unit}.adb failed\n"
            "gprbuild: failed command was: gcc\n",
            f"/usr/bin/ld: {unit}.o: in function `_ada_{unit}':\n{lines}{extra}{LINKED}{ALIRE}")


class BuildVerdictTests(unittest.TestCase):
    cases = [(main, label, diagnostic, build) for main, rows in (
        ("partitioning_abi", ABI_CASES), ("partitioning_mock", (*MOCK_CASES, *BUILD_CASES)))
        for _, label, diagnostic, _, build in rows if build]

    @staticmethod
    def genuine(main, diagnostic, build):
        if build == "link":
            return link_failure(main, diagnostic, diagnostic)
        return compile_failure(main, *(text.replace("LINE", "170") for text in diagnostic))

    def simulate(self, main, diagnostic, build, output, action="exit 1", timeout=5):
        run_build(shell(output[1], action, output[0]), ROOT, main, diagnostic, build, timeout)

    def test_intended_rejections(self):
        self.assertEqual([build for *_, build in self.cases], ["link"] * 3 + ["compile"] * 2)
        for main, label, diagnostic, build in self.cases:
            with self.subTest(label=label):
                self.simulate(main, diagnostic, build, self.genuine(main, diagnostic, build))

    def test_failed_build_of_a_behavioral_mutant(self):
        # No build failure helps a behavioral mutant, even one that quotes its diagnostic.
        for output in (compile_failure("partitioning_mock", "root device released"),
                       link_failure("partitioning_mock", "root_device_released"), ("", "")):
            for code in (1, 4, 124, 127):
                with self.assertRaisesRegex(RuntimeError, "expected 'a successful build'"):
                    self.simulate("partitioning_mock", "root device released", None, output, f"exit {code}")
        self.simulate("partitioning_mock", "root device released", None, ("", ""), "exit 0")

    def test_unrelated_build_failure(self):
        for main, label, diagnostic, build in self.cases:
            stdout, stderr = genuine = self.genuine(main, diagnostic, build)
            unrelated = [
                ("", ALIRE), (stdout, ALIRE), ("", stderr), (stdout, LINKED + ALIRE),
                compile_failure(main, "missing \";\""), compile_failure("opencl-raw", "missing \";\""),
                link_failure(main, "clReleaseContext"),
                link_failure(main, extra="/usr/bin/ld: cannot find -lOpenCL: No such file or directory\n"),
                # The intended error must not hide an unrelated one, or another unit's.
                (stdout, stderr + "other.adb:1:1: error: missing \";\"\n"),
                (stdout + "   compilation of other.adb failed\n", stderr),
                (stdout.replace(main, "other"), stderr), (stdout, stderr.replace(main, "other"))]
            if build == "link":
                unrelated += [link_failure(main, diagnostic, "clReleaseContext"), link_failure(main, diagnostic + "2"),
                              link_failure(main, diagnostic, extra="/usr/bin/ld: cannot find -lOpenCL\n")]
            else:
                unrelated += [compile_failure(main, *diagnostic, "missing \";\""), compile_failure(main)]
            for output in unrelated:
                with self.subTest(label=label, output=output):
                    with self.assertRaisesRegex(RuntimeError, "unexpected exit 1;"):
                        self.simulate(main, diagnostic, build, output)
            for action in ("exit 0", "exit 4", "exit 124", "kill -TERM $$"):
                with self.subTest(label=label, action=action), self.assertRaises(RuntimeError):
                    self.simulate(main, diagnostic, build, genuine, action)
            with self.subTest(label=label), self.assertRaises(subprocess.TimeoutExpired):
                self.simulate(main, diagnostic, build, genuine, "exec sleep 10", 0.5)
            with self.subTest(label=label), self.assertRaises(FileNotFoundError):
                run_build(["./missing-builder"], ROOT, main, diagnostic, build)


if __name__ == "__main__":
    unittest.main()
