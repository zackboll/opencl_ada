#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Reconstruct each kernel argument witness independently of the Ada counters."""

import argparse
import sys


FIELDS = ("name", "type", "address", "access", "qualifiers")
MANDATORY = (
    (0, "a", "uchar*", "GLOBAL", "NO_ACCESS_QUALIFIER", "3"),
    (1, "b", "uchar*", "CONSTANT_SPACE", "NO_ACCESS_QUALIFIER", "1"),
    (2, "out", "uchar*", "GLOBAL", "NO_ACCESS_QUALIFIER", "4"),
    (3, "bias", "int", "PRIVATE_SPACE", "NO_ACCESS_QUALIFIER", "0"),
    (4, "scratch", "uchar*", "LOCAL", "NO_ACCESS_QUALIFIER", "0"),
)
IMAGES = (
    (0, "src", "image2d_t", "GLOBAL", "READ_ONLY", "0"),
    (1, "dst", "image2d_t", "GLOBAL", "WRITE_ONLY", "0"),
)


def verify(output, *, require_images):
    lines = iter(output.splitlines())

    def expect(expected):
        actual = next(lines, None)
        if actual != expected:
            raise ValueError(f"expected {expected!r}, got {actual!r}")

    device = None
    images = None
    for build in ("Without", "With"):
        prefix, separator, current = next(lines, "").partition(": ")
        if prefix != "  Device" or not separator or not current.strip() or device not in (None, current):
            raise ValueError(f"missing or changed device: {current!r}")
        device = current
        expect(f"{build} -cl-kernel-arg-info")
        support = next(lines, "")
        if support not in ("  Image support: TRUE", "  Image support: FALSE"):
            raise ValueError(f"expected image capability, got {support!r}")
        supported = support.endswith("TRUE")
        if (require_images and not supported) or images not in (None, supported):
            raise ValueError("missing required or inconsistent image support")
        images = supported

        verified = unavailable = 0
        for index, *values in MANDATORY + (IMAGES if images else ()):
            row = next(lines, "").split()
            if len(row) != 8 or row[:2] != ["Argument", f"{index}:"] or row[6] != "flags":
                raise ValueError(f"expected argument {index} ({values[0]}), got {row!r}")
            for field, value, actual in zip(FIELDS, values, row[2:6] + row[7:], strict=True):
                if actual == value:
                    verified += 1
                elif actual == "?" and build == "Without":
                    expect(f"    {values[0]}: {field} unavailable (-19)")
                    unavailable += 1
                else:
                    raise ValueError(f"{build} option: {values[0]} {field}: unexpected {actual!r}")

        if not images:
            expect("  Image support unavailable; skipped image arguments")
        attempted = verified + unavailable
        skipped = 0 if images else 10
        if attempted + skipped != 35:
            raise ValueError("incomplete argument property inventory")
        expect(f"  Properties: attempted {attempted}, verified {verified}, unavailable {unavailable}, "
               f"capability-skipped {skipped}")
        if unavailable:
            expect(f"  Introspection not fully qualified; unavailable properties: {unavailable}")
        elif skipped:
            expect("  Introspection verified for non-image arguments only")
        else:
            expect("  Introspection verified")
        expect("  All 256 results match the CPU calculation")
        expect("Execution verified; every owner explicitly closed")
    expect(None)  # No duplicate or out-of-build records.


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--require-images", action="store_true")
    try:
        args = parser.parse_args()
        verify(sys.stdin.read(), require_images=args.require_images)
    except ValueError as error:
        sys.exit(f"invalid kernel argument witness: {error}")