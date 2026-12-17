# SPDX-License-Identifier: Apache-2.0
"""Normalize the subset of mixed-content C declarators we understand."""

import re

from .model import CType, Parameter, RegistryError, TypeDef

IDENT = r"[A-Za-z_][A-Za-z_0-9]*"


def words(text):
    return " ".join((text or "").split())


def source(node):
    return words("".join(node.itertext()))


def name_of(node, fallback=None):
    child = node.findtext("name")
    attr = node.get("name")
    if child and attr and child != attr:
        raise RegistryError(f"conflicting names {attr!r} and {child!r}")
    name = attr or child or fallback
    if not name or not name.strip():
        raise RegistryError(f"<{node.tag}> has no name")
    return name


def declaration(node):
    # Marked names/types provide the boundaries; do not split on whitespace to
    # guess where a C type ends (e.g. 'unsigned char' and function pointers).
    name = name_of(node)
    marker = node.find("type")
    text = source(node)
    if marker is None:
        prefix = words(node.text)
        kind = "callback" if re.search(r"\(\s*(?:CL_CALLBACK\s*)?\*", prefix) else "unclassified"
        return Parameter(name, CType(text, kind=kind))
    prefix = words(node.text)
    middle = words(marker.tail).replace(" ", "")
    after = words(node.find("name").tail)
    enum = node.findtext("enum")
    if enum is not None:
        after += enum + words(node.find("enum").tail)
    markers = tuple(child.tag for child in node)
    if (markers in (("type", "name"), ("type", "name", "enum"))
            and prefix in ("", "const") and re.fullmatch(r"\**", middle)):
        array = re.fullmatch(r"\[([^\[\]]*)\]", after)
        if not after or array:
            return Parameter(name, CType(text, words(marker.text), len(middle),
                                         prefix == "const", array[1] if array else None))
    return Parameter(name, CType(text, words(marker.text), kind="unclassified"))


def type_definition(node):
    name = name_of(node)
    category = node.get("category")
    text = source(node)
    if node.get("requires") is not None and any(not d.strip() for d in node.attrib["requires"].split(",")):
        raise RegistryError(f"{name}: malformed requires list")
    deps = tuple(sorted({d.strip() for d in node.get("requires", "").split(",") if d.strip()} |
                        {words(t.text) for t in node.iter("type") if t is not node}))
    if category in ("include", "basetype"):
        return TypeDef(name, category, text, deps)
    if category in ("struct", "union"):
        members = node.findall("member")
        if not members:
            raise RegistryError(f"{name}: empty {category} definition")
        fields = tuple(declaration(m) for m in members if m.find("name") is not None)
        if len({field.name for field in fields}) != len(fields):
            raise RegistryError(f"{name}: duplicate {category} field")
        constants = tuple(sorted({e.text for e in node.findall("member/enum")}))
        raw = tuple(source(m) for m in members if m.find("name") is None)
        # Unlike marked members, the one anonymous union in cl.xml contains
        # plain C text. Keep the complete spelling and collect its simple
        # field types without assigning a layout or emitting it.
        for member in raw:
            inner = re.fullmatch(r"union \{ (.+) \}", member)[1]
            union_deps = set()
            for field in inner.rstrip(";").split(";"):
                item = re.fullmatch(rf"({IDENT}) ({IDENT})", field.strip())
                if item is None:
                    raise RegistryError(f"{name}: unrecognized anonymous union field {field!r}")
                union_deps.add(item[1])
            deps = tuple(sorted(set(deps) | union_deps))
        return TypeDef(name, category, text, deps, fields=fields, constants=constants, raw_members=raw)
    if category == "define" and text.startswith("typedef "):
        marker = node.find("type")
        if marker is not None:
            base = words(marker.text)
            match = re.fullmatch(r"typedef " + re.escape(base) + r" " + re.escape(name) +
                                 r"(?: __attribute__\(\(aligned\(([1-9][0-9]*)\)\)\))?;", text)
            if match:
                return TypeDef(name, "typedef", text, deps, base,
                               int(match[1]) if match[1] else None)
        handle = re.fullmatch(rf"typedef struct ({IDENT})\s*\*\s*{re.escape(name)};", text)
        if handle:
            return TypeDef(name, "handle", text, deps, handle[1])
        if not text.endswith(";") or not re.search(rf"\b{re.escape(name)}\b", text):
            raise RegistryError(f"{name}: malformed typedef {text!r}")
        return TypeDef(name, "unclassified typedef", text, deps)
    if category == "define" and not text:
        raise RegistryError(f"{name}: empty define")
    if not category:
        raise RegistryError(f"{name}: missing type category")
    return TypeDef(name, category, text, deps)