#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Validate the required mutation suites and run one CI shard without changing its oracles."""

import argparse
from collections import Counter
from dataclasses import dataclass
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
from tempfile import TemporaryDirectory
from time import monotonic, sleep

from mutation_commands import JOBS_ENV
from mutation_resources import Usage, runner_limits

ROOT = Path(__file__).resolve().parents[2]
MANIFEST = ROOT / ".github/qualification-shards.json"

# Independent of the shard assignment. These were the explicit native steps
# in PR #23 (686b32130e734c7071d4a96dd302cb97c07e04aa).
REQUIRED_SUITES = frozenset({
    "compilation",  # Added by OPENCL-024.
    "kernel_argument_info",  # Added by OPENCL-023.
    "program_binary",  # Added by OPENCL-022.
    "abi", "argument", "async", "buffer", "buffer_mapping", "buffer_operation",
    "capability_r1", "context", "discovery", "event", "execution", "image",
    "image_mapping", "image_operation", "kernel", "program", "queue", "transfer",
    # Added by OPENCL-020.
    "user_event",
    # Added by OPENCL-021.
    "partitioning",
})
REQUIRED_RUNNERS = {"x86_64": "ubuntu-24.04", "aarch64": "ubuntu-24.04-arm"}
SHARDS = ("1", "2", "3", "4")


def unique_keys(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"duplicate JSON key: {key}")
        result[key] = value
    return result


def suite_script(suite):
    return ROOT / f"tools/tests/qualify_{suite}_mutations.py"


def validate(manifest):
    if not isinstance(manifest, dict) or manifest.keys() != {"architectures", "shards"}:
        raise ValueError("expected architectures and shards in the qualification manifest")
    architectures = manifest["architectures"]
    if (not isinstance(architectures, list) or not all(
        isinstance(row, dict) and row.keys() == {"arch", "runner"}
        and all(isinstance(value, str) for value in row.values()) for row in architectures
    )):
        raise ValueError("architectures must be a list of arch/runner pairs")
    expected = Counter(REQUIRED_RUNNERS.items())
    actual = Counter((row["arch"], row["runner"]) for row in architectures)
    if actual != expected:
        raise ValueError(f"architecture coverage: missing {list((expected - actual).elements())}; "
                         f"unexpected {list((actual - expected).elements())}")

    shards = manifest["shards"]
    if not isinstance(shards, dict) or shards.keys() != set(SHARDS):
        raise ValueError(f"expected exactly shards {', '.join(SHARDS)}")
    if not all(isinstance(suites, list) and suites and all(isinstance(s, str) for s in suites)
               for suites in shards.values()):
        raise ValueError("each shard must contain a non-empty list of suite names")

    # The emitted matrix is the Cartesian product. Validate every assignment
    # once; each native architecture receives that same complete inventory.
    counts = Counter(suite for suites in shards.values() for suite in suites)
    missing = REQUIRED_SUITES - counts.keys()
    unexpected = counts.keys() - REQUIRED_SUITES
    duplicates = {suite for suite, count in counts.items() if count > 1}
    if missing or unexpected or duplicates:
        raise ValueError(f"suite coverage: missing {sorted(missing)}; unexpected {sorted(unexpected)}; "
                         f"duplicate assignments {sorted(duplicates)}")
    for suite in sorted(REQUIRED_SUITES):
        if not suite_script(suite).is_file():
            raise ValueError(f"suite script not found: {suite_script(suite)}")

    return {"include": [{**row, "shard": shard} for row in architectures for shard in SHARDS]}
def concurrency(limits, suite_count, workers, compiler_jobs):
    budget = limits.budget
    if workers is None:
        # The measured 2 x 2 split kept the critical suite moving while
        # overlapping the rest. Four serial builds had a long idle tail.
        workers = min(suite_count, 2, budget // (compiler_jobs or 1))
        if workers < 1:
            raise ValueError(f"requested concurrency exceeds the {budget}-slot CPU/memory budget")
    if workers > budget or (compiler_jobs is not None and workers * compiler_jobs > budget):
        raise ValueError(f"requested concurrency exceeds the {budget}-slot CPU/memory budget")
    return min(workers, suite_count), compiler_jobs or budget // workers


def alire_environment(scratch):
    # Query the actual selected toolchain (including external-toolchain setups)
    # before creating worker-specific Alire settings and cache directories.
    info = subprocess.check_output(["alr", "-n", "--format=json", "version"], cwd=ROOT, timeout=30)
    version = {row["key"]: row["value"] for row in json.loads(info)}
    for key in ("alr version", "tool #1 gnat", "tool #2 gprbuild"):
        print(f"{key}: {version[key]}", flush=True)
    settings = scratch / "alire-settings"
    settings.mkdir()
    env = {**os.environ, "ALIRE_SETTINGS_DIR": str(settings), "TMPDIR": str(scratch),
           "XDG_RUNTIME_DIR": str(scratch), "POCL_CACHE_DIR": str(scratch / "pocl-cache")}

    def configure(*args):
        subprocess.run(["alr", "-n", "settings", "--global", *args], cwd=ROOT, env=env,
                       check=True, timeout=30)

    # With ALIRE_SETTINGS_DIR set explicitly, the default cache is under it.
    # Carry over only the toolchain selection, not global cache/index settings.
    for tool, label in (("gnat", "tool #1 gnat"), ("gprbuild", "tool #2 gprbuild")):
        selection = version[label]
        configure("--set", f"toolchain.use.{tool}", selection)
        configure("--set", f"toolchain.external.{tool}",
                  str(selection.split("=", 1)[0].endswith("_external")).lower())
    for key, value in (("index.auto_update", "0"), ("index.auto_community", "false"),
                       ("dependencies.shared", "false"), ("toolchain.assistant", "false"),
                       ("toolchain.dir", version["toolchain folder"])):
        configure("--set", key, value)
    return env


@dataclass
class Running:
    process: subprocess.Popen
    started: float


def signal_group(process, sig):
    try:
        os.killpg(process.pid, sig)
    except ProcessLookupError:
        pass


def execute(suites, workers, timeout, scratch, env, cancelled, sample):
    """Run untouched suite case loops in bounded, independent processes."""
    if not suites or len(suites) != len(set(suites)):
        raise ValueError("execution requires non-empty, distinct suite identities")
    pending = iter(enumerate(suites))
    active, results = {}, {}
    sample_at = 0.0
    try:
        while len(results) < len(suites) and not cancelled():
            while len(active) < workers and not cancelled():
                item = next(pending, None)
                if item is None:
                    break
                index, suite = item
                root = scratch / str(index)
                root.mkdir()
                # Mutable Alire state is private; only the preinstalled toolchain
                # path is shared. No suite writes in the checked-out source.
                settings = root / "alire-settings"
                shutil.copytree(Path(env["ALIRE_SETTINGS_DIR"]), settings)
                worker_env = {**env, "TMPDIR": str(root), "XDG_RUNTIME_DIR": str(root),
                              "ALIRE_SETTINGS_DIR": str(settings), "POCL_CACHE_DIR": str(root / "pocl-cache"),
                              "PYTHONDONTWRITEBYTECODE": "1"}
                print(f"Starting mutation suite: {suite}", flush=True)
                started = monotonic()
                with (root / "suite.log").open("wb") as log:
                    try:
                        process = subprocess.Popen([sys.executable, "-u", suite_script(suite)], cwd=ROOT,
                                                   env=worker_env, stdout=log, stderr=subprocess.STDOUT,
                                                   start_new_session=True)
                    except OSError as error:
                        log.write(f"Unable to launch suite: {error}\n".encode())
                        results[index] = ("FAIL (launch)", monotonic() - started)
                    else:
                        active[index] = Running(process, started)

            now = monotonic()
            if now >= sample_at:
                sample([job.process.pid for job in active.values()])
                sample_at = now + 0.5
            for index, job in list(active.items()):
                elapsed = now - job.started
                code = job.process.poll()
                if code is None and elapsed < timeout:
                    continue
                # Also clear descendants if a command-level subprocess timeout
                # made the suite exit before its compiler child reaped.
                signal_group(job.process, signal.SIGKILL)
                job.process.wait()
                status = "TIMEOUT" if code is None else "PASS" if code == 0 else f"FAIL ({code})"
                results[index] = (status, elapsed)
                del active[index]
            if active:
                sleep(0.05)
    finally:
        for job in active.values():
            signal_group(job.process, signal.SIGTERM)
        if active:
            sleep(0.25)
        for index, job in active.items():
            signal_group(job.process, signal.SIGKILL)
            job.process.wait()
            results[index] = ("CANCELLED", monotonic() - job.started)

    # No completion-order dependence. Missing results can never count as PASS.
    return [(suite, *results.get(index, ("NOT RUN", 0.0))) for index, suite in enumerate(suites)]


def run_shard(shard, suites, workers, compiler_jobs, timeout, limits, cancelled):
    with TemporaryDirectory(prefix="opencl-mutation-shard-") as directory:
        scratch = Path(directory)
        env = alire_environment(scratch)
        env[JOBS_ENV] = str(compiler_jobs)
        usage = Usage(limits, scratch)
        started = monotonic()
        rows = execute(suites, workers, timeout, scratch, env, cancelled, usage.sample)
        total = monotonic() - started
        metrics = {"workers": workers, "compiler_jobs_per_worker": compiler_jobs,
                   "compiler_slot_budget": limits.budget, **usage.result(total)}
        for index, (suite, status, elapsed) in enumerate(rows):
            print(f"=== Mutation suite: {suite} ===", flush=True)
            log = scratch / str(index) / "suite.log"
            if log.is_file():
                with log.open(encoding="utf-8", errors="replace") as output:
                    for line in output:
                        print(line, end="")
            print(f"{suite}: {status} in {elapsed:.1f}s", flush=True)
    print(f"Mutation metrics: {json.dumps(metrics, sort_keys=True)}", flush=True)
    print(f"Shard {shard}: {total:.1f}s of suite execution", flush=True)
    if summary := os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(summary, "a", encoding="utf-8") as output:
            print(f"### Mutation shard {shard}\n\n| Suite | Result | Seconds |\n| --- | --- | ---: |",
                  file=output)
            for suite, status, elapsed in rows:
                print(f"| `{suite}` | {status} | {elapsed:.1f} |", file=output)
            print(f"\nTotal suite time: {total:.1f}s (excluding job setup and queueing).", file=output)
            print(f"\n```json\n{json.dumps(metrics, indent=2, sort_keys=True)}\n```", file=output)
    if signum := cancelled():
        return 128 + signum
    return int(any(status != "PASS" for _, status, _ in rows))


def positive_int(value):
    result = int(value)
    if result < 1:
        raise argparse.ArgumentTypeError("must be positive")
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--matrix", action="store_true", help="emit the checked GitHub matrix as JSON")
    parser.add_argument("--run-shard", choices=SHARDS, help="run the specified shard in this checkout")
    parser.add_argument("--workers", type=positive_int, help="suite worker count (default: up to 2; 1 for serial)")
    parser.add_argument("--compiler-jobs", type=positive_int, help="GPRbuild jobs per suite worker")
    parser.add_argument("--suite-timeout", type=positive_int, default=1200, help="suite timeout in seconds")
    args = parser.parse_args()
    if args.matrix and args.run_shard:
        parser.error("--matrix and --run-shard are mutually exclusive")
    try:
        manifest = json.loads(MANIFEST.read_text(encoding="utf-8"), object_pairs_hook=unique_keys)
        matrix = validate(manifest)
    except (OSError, ValueError) as error:
        print(f"Invalid qualification inventory: {error}", file=sys.stderr)
        return 1

    if args.matrix:
        print(json.dumps(matrix, separators=(",", ":")))
    elif args.run_shard:
        suites = manifest["shards"][args.run_shard]
        limits = runner_limits()
        try:
            workers, jobs = concurrency(limits, len(suites), args.workers, args.compiler_jobs)
        except ValueError as error:
            parser.error(str(error))
        signum = None

        def cancel(sig, _frame):
            nonlocal signum
            signum = signum or sig

        previous = {sig: signal.signal(sig, cancel) for sig in (signal.SIGINT, signal.SIGTERM)}
        try:
            return run_shard(args.run_shard, suites, workers, jobs, args.suite_timeout, limits, lambda: signum)
        except (OSError, subprocess.SubprocessError, ValueError, KeyError) as error:
            print(f"Mutation qualification failed: {error}", file=sys.stderr)
            return 128 + signum if signum else 1
        finally:
            for sig, handler in previous.items():
                signal.signal(sig, handler)
    else:
        print(f"PASS: {len(REQUIRED_SUITES)} suites assigned once on each of "
              f"{len(REQUIRED_RUNNERS)} architectures, in {len(matrix['include'])} jobs")
    return 0


if __name__ == "__main__":
    sys.exit(main())
