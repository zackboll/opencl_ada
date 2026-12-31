#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Protect exact previous Raw declarations and original pinned inputs."""

from difflib import SequenceMatcher
import json
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[2]
BASELINES = {"OPENCL-004": "35f4535ccaca9357a2f4dc6c1a4258c3443661d3",
             "OPENCL-005": "458f59f56b1ffb4389d0432fc0cca05f2a61b22b",
             "OPENCL-006": "5a9fb9c66c8fd789243c93644815c495862f4338",
             "OPENCL-007": "1965bfdbc282fa8db3ea92a5976c5850a5620248",
             "OPENCL-008": "10b0a88a9ebdd431675948860a9f2c18c482474c",
             "OPENCL-009": "211190703baf44070370d2db4944ca5cd0bfd44d",
             "OPENCL-010-R1": "ee193e8bf29e4e71b1b672be468ad244e9a43a8f",
             "OPENCL-011": "5d750c94220ec0b324f753de4e7593528c754fe2",
             "OPENCL-012": "703e7ae9784566187292f5d426c209e4d0155fd8",
             "OPENCL-013": "de3f1a4b9516d793a906461d24e3a4d6589d9ad8",
             "COMPAT-001": "81d914ed123acb57878750803d8bb1f867b8f182",
             "OPENCL-015": "13822f2986d9318a7d9ec2e6aec35c31e9da6a77",
             "OPENCL-016": "24f49e4bf6e48a69972202b240d9480e231d0fe1",
             "OPENCL-017-R1": "30125a91dafe63105aae116c9adb25f5a50799fc",
             "OPENCL-018-R1": "48bca2ca8aab5580f8fb92925e3f9fceb576e266",
             "OPENCL-019-R1": "dcb038c22b04d87efe9f21ccac50314c68d03cbc",
             "OPENCL-020-R1": "35eb562d7f3ae0131ecbcf6c26cc35e35fbedeab",
             "OPENCL-022-R1": "aef7c798d97a21d6e3b05a12ca63a79f3f3e1365",
             "OPENCL-022-R1 merge": "b315db9dea9e9ffbb6bee89af503f8dcf3c974a4",
             "OPENCL-025-R1 merge": "7893fdb9b5b8a670fb9b6f06236586e8a709839a",
             "OPENCL-025-R1": "c91a226c477e251764fc5c3db6ad4082d36e4439",
             "OPENCL-023 merge": "973008863fb4383e339a84f8127ff6f978142026",
             "OPENCL-024 merge": "4cc70e61a9d2a87d779ec67ea4b1a97cf4d028dc"}


def git(*args):
    return subprocess.check_output(["git", "-C", str(ROOT), *args], text=True)


def verify(label, base):
    raw = "src/opencl-raw.ads"
    before = git("show", f"{base}:{raw}").splitlines()
    after = (ROOT / raw).read_text().splitlines()
    # The assertion that no managed event API exists is obsolete. Permit this
    # one exact documentation correction, not a change to any declaration.
    before = ["   --  Opaque event identity. Copying this value does not retain it."
              if line == "   --  Opaque event identity; no managed event API is provided."
              else line for line in before]
    deltas = SequenceMatcher(None, before, after, autojunk=False).get_opcodes()
    for tag, i, j, _, _ in deltas:
        if tag not in {"insert", "equal"}:
            raise ValueError(f"regressed {label} Raw lines {i+1}..{j}: {before[i:j]}")
    # Match complete declarations too, to detect insertion *inside* an old
    # signature even when every old line remains verbatim.
    def declarations(lines):
        records, pending = [], []
        for line in lines[lines.index("package OpenCL.Raw is") + 1:]:
            line = line.strip()
            if line in {"", "private", "end OpenCL.Raw;"} or line.startswith("--"):
                continue
            pending.append(line)
            if pending[0].endswith(" is record") and not line.startswith("end record"):
                continue
            if line.endswith(";") and not line.startswith("(") and not (
                    pending[0].startswith("function ") or " is access " in pending[0]):
                records.append(tuple(pending))
                pending = []
            elif line.startswith("with ") and line.endswith(";"):
                records.append(tuple(pending))
                pending = []
        if pending:
            raise ValueError(f"unrecognized Raw declarations: {pending}")
        return set(records)

    if missing := declarations(before) - declarations(after):
        raise ValueError(f"changed {label} Raw declarations: {missing}")
    path = "generated/coverage.json"
    old, new = json.loads(git("show", f"{base}:{path}")), json.loads((ROOT / path).read_text())
    for kind, rows in old["symbols"].items():
        for name, row in rows.items():
            if row["status"] == "generated":
                actual = new["symbols"][kind][name]
                if actual != row:
                    raise ValueError(f"changed {label} selected {kind}: {name}")
    # OPENCL-024 reuses two existing declarations. Accept only these exact
    # additive use-site lists; do not relax declaration equality. A baseline
    # that already has the longer list must match it unchanged.
    def extended(row):
        if row["ada"] == "OpenCL.Raw.Program_Notify" and row["for"] == ["clBuildProgram.pfn_notify"]:
            return {**row, "for": ["clBuildProgram.pfn_notify", "clCompileProgram.pfn_notify",
                                   "clLinkProgram.pfn_notify"]}
        if row["ada"] == "OpenCL.Raw.Source_Char_Pointer" and row["for"] == "clCreateProgramWithSource.strings":
            return {**row, "for": ["clCreateProgramWithSource.strings", "clCompileProgram.header_include_names"]}
        return row

    helpers = new["synthesized"]
    if any(row not in helpers and extended(row) not in helpers for row in old["synthesized"]):
        raise ValueError(f"changed {label} synthesized declarations")
    git("diff", "--exit-code", base, "--", "upstream/khronos", "LICENSE")
    print(f"PASS: exact {label} declarations, coverage identities, pins and license preserved")


if __name__ == "__main__":
    for label, base in BASELINES.items():
        verify(label, base)