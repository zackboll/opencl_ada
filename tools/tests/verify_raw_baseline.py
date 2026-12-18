#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Protect the exact OPENCL-004 declarations and original pinned inputs."""

from difflib import SequenceMatcher
import json
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[2]
BASE = "35f4535ccaca9357a2f4dc6c1a4258c3443661d3"


def git(*args):
    return subprocess.check_output(["git", "-C", str(ROOT), *args], text=True)


def verify():
    raw = "src/opencl-raw.ads"
    before = git("show", f"{BASE}:{raw}").splitlines()
    after = (ROOT / raw).read_text().splitlines()
    deltas = SequenceMatcher(None, before, after, autojunk=False).get_opcodes()
    for tag, i, j, _, _ in deltas:
        if tag not in {"insert", "equal"}:
            raise ValueError(f"regressed OPENCL-004 Raw lines {i+1}..{j}: {before[i:j]}")
    # Match complete declarations too, to detect insertion *inside* an old
    # signature even when every old line remains verbatim.
    def declarations(lines):
        records, pending = [], []
        for line in lines[lines.index("package OpenCL.Raw is") + 1:]:
            line = line.strip()
            if line in {"", "private", "end OpenCL.Raw;"} or line.startswith("--"):
                continue
            pending.append(line)
            if line.endswith(";") and not line.startswith("(") and not pending[0].startswith(("function ", "type Context_Notify is access")):
                records.append(tuple(pending))
                pending = []
            elif line.startswith("with ") and line.endswith(";"):
                records.append(tuple(pending))
                pending = []
        if pending:
            raise ValueError(f"unrecognized Raw declarations: {pending}")
        return set(records)

    if missing := declarations(before) - declarations(after):
        raise ValueError(f"changed OPENCL-004 Raw declarations: {missing}")
    path = "generated/coverage.json"
    old, new = json.loads(git("show", f"{BASE}:{path}")), json.loads((ROOT / path).read_text())
    for kind, rows in old["symbols"].items():
        for name, row in rows.items():
            if row["status"] == "generated":
                actual = new["symbols"][kind][name]
                if actual != row:
                    raise ValueError(f"changed OPENCL-004 selected {kind}: {name}")
    if any(row not in new["synthesized"] for row in old["synthesized"]):
        raise ValueError("changed OPENCL-004 synthesized declarations")
    git("diff", "--exit-code", BASE, "--", "upstream/khronos", "LICENSE")
    print("PASS: exact OPENCL-004 declarations, coverage identities, pins and license preserved")


if __name__ == "__main__":
    verify()