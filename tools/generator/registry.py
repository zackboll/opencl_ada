# SPDX-License-Identifier: Apache-2.0
"""Read the Khronos registry grammar, retaining availability and declarations."""

import re
from collections import defaultdict
from xml.etree import ElementTree as ET

from .c_types import (IDENT, declaration, is_header, name_of, type_definition, type_references,
                      validate_header_reference, words)
from .model import Command, Constant, Membership, Registry, RegistryError


def shape(node, children="", attrs="", *, mixed=False):
    unknown = {child.tag for child in node} - set(children.split())
    extra = node.attrib.keys() - set(attrs.split())
    if unknown or extra:
        symbol = node.get("name") or node.findtext("name") or node.findtext("proto/name")
        detail = f" for {symbol}" if symbol else ""
        raise RegistryError(f"unexpected contents in <{node.tag}>{detail}: {sorted(unknown | extra)}")
    if not mixed and (words(node.text) or any(words(child.tail) for child in node)):
        raise RegistryError(f"unexpected text in <{node.tag}>")


def one(parent, tag, required=True):
    nodes = parent.findall(tag)
    if len(nodes) > 1 or (required and not nodes):
        symbol = parent.get("name") or parent.findtext("name") or parent.findtext("proto/name")
        detail = f" for {symbol}" if symbol else ""
        raise RegistryError(f"expected {'exactly' if required else 'at most'} one <{tag}> in <{parent.tag}>{detail}")
    return nodes[0] if nodes else None


def insert(table, key, value):
    if key in table:
        raise RegistryError(f"duplicate or conflicting definition: {key}")
    table[key] = value


def named_c(node):
    name = name_of(node)
    if not re.fullmatch(IDENT, name):
        raise RegistryError(f"invalid C identifier: {name!r}")
    return name


def declarator(node):
    shape(node, "type name enum" if node.tag == "member" else "type name", mixed=True)
    for tag in ("type", "name", "enum"):
        child = one(node, tag, tag == "name")
        if child is not None:
            shape(child, mixed=True)
            if not words(child.text):
                raise RegistryError(f"{node.findtext('name') or node.tag}: empty <{tag}> in <{node.tag}>")
    named_c(node)
    return declaration(node)


def parse(data, *, external_types=frozenset()):
    try:
        root = ET.fromstring(data)
    except ET.ParseError as exc:
        raise RegistryError(f"invalid registry XML: {exc}") from exc
    if root.tag != "registry":
        raise RegistryError("expected <registry> root")
    shape(root, "types enums commands feature extensions comment")
    types, constants, commands = {}, {}, {}
    block = one(root, "types")
    shape(block, "type comment", "comment")
    for node in block.findall("type"):
        shape(node, "type name member", "name category requires comment", mixed=True)
        fields = []
        for tag in ("name", "type"):
            marker = one(node, tag, False)
            if marker is not None:
                shape(marker, mixed=True)
                if not words(marker.text):
                    raise RegistryError(f"empty <{tag}> in type definition")
        for member in node.findall("member"):
            # cl_image_desc has a text-only anonymous union, not a named field.
            try:
                if len(member):
                    fields.append(declarator(member))
                else:
                    shape(member, mixed=True)
            except RegistryError as exc:
                raise RegistryError(f"{name_of(node)}: {exc}") from exc
        typedef = type_definition(node, tuple(fields))
        insert(types, typedef.name, typedef)

    groups = root.findall("enums")
    if not groups:
        raise RegistryError("expected at least one <enums> block")
    for group in groups:
        shape(group, "enum unused comment", "name type vendor start end comment")
        group_name = name_of(group)
        for node in group.findall("enum"):
            shape(node, attrs="name value bitpos alias comment")
            name = named_c(node)
            forms = [k for k in ("value", "bitpos", "alias") if node.get(k) is not None]
            if len(forms) != 1 or not node.get(forms[0], "").strip():
                raise RegistryError(f"{name}: expected exactly one value, bitpos or alias")
            form = forms[0]
            expr = node.attrib[form]
            if form == "bitpos" and not re.fullmatch(r"[0-9]+", expr):
                raise RegistryError(f"{name}: invalid bit position {expr!r}")
            insert(constants, name, Constant(name, group_name, form, expr))
        for node in group.findall("unused"):
            shape(node, attrs="start end comment")
            if not node.get("start"):
                raise RegistryError(f"{group_name}: <unused> without start")

    block = one(root, "commands")
    shape(block, "command")
    for node in block:
        shape(node, "proto param alias", "name alias prefix suffix comment")
        proto = one(node, "proto", False)
        alias_node = one(node, "alias", False)
        alias = node.get("alias")
        symbol = node.get("name") or node.findtext("proto/name") or "<unnamed command>"
        if alias_node is not None:
            shape(alias_node, attrs="name")
            target = named_c(alias_node)
            if alias is not None and alias != target:
                raise RegistryError(f"{symbol}: conflicting command alias targets")
            alias = target
        if alias is not None and not re.fullmatch(IDENT, alias):
            raise RegistryError(f"{symbol}: invalid command alias target {alias!r}")
        if proto is not None:
            signature = declarator(proto)
            name, result = signature.name, signature.type
            if node.get("name", name) != name:
                raise RegistryError(f"{name}: conflicting command names")
        else:
            name, result = named_c(node), None
            if not alias or node.findall("param"):
                raise RegistryError(f"{name}: missing command prototype")
        parameters = {}
        for param in node.findall("param"):
            try:
                p = declarator(param)
                insert(parameters, p.name, p)
            except RegistryError as exc:
                raise RegistryError(f"{name}: {exc}") from exc
        attrs = tuple((k, node.attrib[k]) for k in ("prefix", "suffix") if k in node.attrib)
        insert(commands, name, Command(name, result, tuple(parameters.values()), alias, attrs))

    versions, extensions = {}, {}
    membership = defaultdict(list)
    tables = {"type": types, "enum": constants, "command": commands}
    wrapper = one(root, "extensions")
    shape(wrapper, "extension")
    version_nodes = root.findall("feature")
    if not version_nodes:
        raise RegistryError("expected at least one core <feature>")
    used_external = set()
    for owner in (*version_nodes, *wrapper):
        name = named_c(owner)
        if owner.tag == "feature":
            shape(owner, "require remove comment", "api name number comment")
            version = owner.get("number", "")
            if owner.get("api") != "opencl" or not re.fullmatch(r"[0-9]+\.[0-9]+", version):
                raise RegistryError(f"{name}: invalid OpenCL feature API or version")
            if version in versions.values():
                raise RegistryError(f"duplicate OpenCL core version: {version}")
            insert(versions, name, version)
        else:
            shape(owner, "require remove comment", "name revision supported ratified promotedto "
                  "obsoletedby experimental depends condition comment")
            if not owner.get("supported"):
                raise RegistryError(f"{name}: extension missing supported API")
            insert(extensions, name, {k: v for k, v in owner.attrib.items() if k not in {"name", "comment"}})
        for section in owner:
            if section.tag == "comment":
                continue  # Prose is not an input to Ada source emission.
            shape(section, "enum type command comment", "comment api profile condition depends")
            for ref in section:
                if ref.tag == "comment":
                    continue
                shape(ref, attrs="name requires comment")
                symbol = name_of(ref)
                if symbol not in tables[ref.tag]:
                    if ref.tag == "type" and (name, symbol) in external_types:
                        used_external.add((name, symbol))
                    else:
                        raise RegistryError(f"{name}: unknown {ref.tag} reference {symbol}")
                conditions = tuple(sorted((k, v) for attrs in (section.attrib, ref.attrib)
                                          for k, v in attrs.items() if k not in {"name", "comment"}))
                item = Membership(owner.tag, name, section.tag, conditions)
                key = (ref.tag, symbol)
                if item not in membership[key]:
                    membership[key].append(item)
    if used_external != external_types:
        raise RegistryError("registry external type exceptions changed; review the allowlist")

    for entry in types.values():
        validate_refs(entry.name, entry.dependencies, types)
        validate_refs(entry.name, entry.constants, constants)
        if entry.kind in {"basetype", "include"}:
            validate_header_reference(entry, types)
        validate_type_refs(entry.name, (entry.target,) if entry.kind == "typedef" else
                           (dep for field in entry.fields for dep in type_references(field.type)), types)
    for cmd in commands.values():
        validate_type_refs(cmd.name, (dep for decl in (cmd.result, *(p.type for p in cmd.parameters))
                                      for dep in type_references(decl)), types)
    check_aliases(commands, lambda c: c.alias)
    check_aliases(constants, lambda c: c.expression if c.form == "alias" else None)
    return Registry(types, constants, commands, versions, extensions,
                    {key: tuple(values) for key, values in membership.items()})


def validate_refs(owner, refs, table):
    for name in refs:
        if name not in table:
            raise RegistryError(f"{owner}: unknown dependency {name!r}")


def validate_type_refs(owner, refs, types):
    for name in refs:
        if name is not None:
            validate_refs(owner, (name,), types)
            if is_header(types[name]):
                raise RegistryError(f"{owner}: include directive {name!r} used as a type")


def check_aliases(table, target_of):
    for name in table:
        seen = {name}
        target = target_of(table[name])
        while target is not None:
            if target in seen:
                raise RegistryError(f"{name}: cyclic alias at {target}")
            validate_refs(name, [target], table)
            seen.add(target)
            target = target_of(table[target])