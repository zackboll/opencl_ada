#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Validate the required mutation suites and run one CI shard without changing its oracles."""

import argparse
from collections import Counter
import json
import os
from pathlib import Path
import subprocess
import sys
from time import monotonic

ROOT = Path(__file__).resolve().parents[2]
MANIFEST = ROOT / ".github/qualification-shards.json"

# Independent of the shard assignment. These were the explicit native steps
# in PR #23 (686b32130e734c7071d4a96dd302cb97c07e04aa).
REQUIRED_SUITES = frozenset({
    "abi", "argument", "async", "buffer", "buffer_mapping", "buffer_operation",
    "capability_r1", "context", "discovery", "event", "execution", "image",
    "image_operation", "kernel", "program", "queue", "transfer",
    # Added by OPENCL-020.
    "user_event",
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


def run_shard(shard, suites):
    started = monotonic()
    rows = []
    for suite in suites:
        print(f"=== Mutation suite: {suite} ===", flush=True)
        before = monotonic()
        process = subprocess.run([sys.executable, "-u", suite_script(suite)], cwd=ROOT, check=False)
        elapsed = monotonic() - before
        status = "PASS" if process.returncode == 0 else f"FAIL ({process.returncode})"
        print(f"{suite}: {status} in {elapsed:.1f}s", flush=True)
        rows.append((suite, status, elapsed))

    total = monotonic() - started
    print(f"Shard {shard}: {total:.1f}s of suite execution", flush=True)
    if summary := os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(summary, "a", encoding="utf-8") as output:
            print(f"### Mutation shard {shard}\n\n| Suite | Result | Seconds |\n| --- | --- | ---: |",
                  file=output)
            for suite, status, elapsed in rows:
                print(f"| `{suite}` | {status} | {elapsed:.1f} |", file=output)
            print(f"\nTotal suite time: {total:.1f}s (excluding job setup and queueing).", file=output)
    return int(any(status != "PASS" for _, status, _ in rows))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--matrix", action="store_true", help="emit the checked GitHub matrix as JSON")
    parser.add_argument("--run-shard", choices=SHARDS, help="run the specified shard in this checkout")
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
        return run_shard(args.run_shard, manifest["shards"][args.run_shard])
    else:
        print(f"PASS: {len(REQUIRED_SUITES)} suites assigned once on each of "
              f"{len(REQUIRED_RUNNERS)} architectures, in {len(matrix['include'])} jobs")
    return 0


if __name__ == "__main__":
    sys.exit(main())
