# SPDX-License-Identifier: Apache-2.0
"""Evaluate a deliberately small, bounded subset of C integer constants."""

import re

from .model import RegistryError, Unsupported


def evaluate(entry, constants):
    while entry.form == "alias":
        entry = constants[entry.expression]  # validated by registry parser
    if entry.form == "bitpos":
        position = int(entry.expression)
        if position >= 64:
            raise Unsupported("bit position exceeds the 64-bit integer policy")
        return 1 << position, True, True
    match = re.fullmatch(r"([+-]?)(0[xX][0-9a-fA-F]+|0|[1-9][0-9]*)([uU]?)", entry.expression.strip())
    if not match:
        raise Unsupported("not a supported integer literal, bit position or explicit alias")
    sign, digits, suffix = match.groups()
    hex_value = digits.lower().startswith("0x")
    value = int(digits, 16 if hex_value else 10)
    if sign == "-":
        if suffix or (hex_value and value > 0x7FFFFFFF):
            raise Unsupported("negative unsigned literal needs C integer conversion rules")
        value = -value
    return value, hex_value, bool(suffix)


def literal(entry, constants, *, bits, signed):
    value, hex_value, unsigned_literal = evaluate(entry, constants)
    minimum, maximum = (-(1 << (bits - 1)), (1 << (bits - 1)) - 1) if signed else (0, (1 << bits) - 1)
    if not minimum <= value <= maximum or (signed and unsigned_literal):
        raise RegistryError(f"{entry.name}: value does not fit the selected {'signed' if signed else 'unsigned'} "
                            f"{bits}-bit Ada constant type")
    if hex_value:
        digits = f"{abs(value):_X}"
        return ("-" if value < 0 else "") + f"16#{digits}#"
    return str(value)