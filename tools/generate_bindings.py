#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Regenerate, check, or verify the inputs of the committed OpenCL binding."""

import argparse
from pathlib import Path
import sys

from generator import coverage, emit, policy, provenance, registry
from generator.model import RegistryError, Unsupported

ROOT = Path(__file__).resolve().parents[1]


def artifacts(pins, xml):
    api = registry.parse(xml, external_types=policy.EXTERNAL_TYPES)
    spec, emitted, dependencies = emit.raw(api, pins)
    json, markdown = coverage.reports(api, pins, emitted, dependencies)
    return {"src/opencl-raw.ads": spec, "generated/coverage.json": json, "generated/coverage.md": markdown}


def write_or_check(root, outputs, *, check):
    errors = []
    for filename, text in outputs.items():
        path, content = root / filename, text.encode("utf-8")
        if check:
            try:
                if path.read_bytes() != content:
                    errors.append(f"stale generated artifact: {filename}")
            except FileNotFoundError:
                errors.append(f"missing generated artifact: {filename}")
        else:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(content)
    if errors:
        raise RegistryError("\n".join(errors) + "\nRun: python3 tools/generate_bindings.py")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--check", action="store_true", help="fail if a committed output differs or is absent")
    mode.add_argument("--verify-inputs", action="store_true", help="check vendored files without generating")
    args = parser.parse_args()
    try:
        pins, xml = provenance.verify(ROOT / "upstream/khronos")
        if not args.verify_inputs:
            write_or_check(ROOT, artifacts(pins, xml), check=args.check)
    except (OSError, RegistryError, Unsupported) as exc:
        print(f"OpenCL binding generator: {exc}", file=sys.stderr)
        return 1
    print("Khronos inputs verified" if args.verify_inputs else
          "Generated bindings and coverage are current" if args.check else "Generated bindings and coverage")
    return 0


if __name__ == "__main__":
    sys.exit(main())