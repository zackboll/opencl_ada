# SPDX-License-Identifier: Apache-2.0
"""Normalize the subset of mixed-content C declarators we understand."""

import re

from .model import Callback, CType, Parameter, RegistryError, TypeDef

IDENT = r"[A-Za-z_][A-Za-z_0-9]*"
TYPE_NAME = rf"(?:{IDENT}|(?:signed|unsigned) (?:char|short|int|long(?: long)?))"
HEADER_PATH = r"[A-Za-z_0-9]+(?:[./-][A-Za-z_0-9]+)*"
INCLUDE = re.compile(rf'#\s*include\s*(?:<({HEADER_PATH})>|"({HEADER_PATH})")')
QUALIFIERS = {"const", "volatile", "restrict"}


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


def callback_list(text):
    # Check the mixed-text envelope before parsing individual parameters.
    if not text.startswith(")(") or not text.endswith(")"):
        return False
    stack = []
    for index, char in enumerate(text[1:], 1):
        if char in "([":
            stack.append(")" if char == "(" else "]")
        elif char in ")]":
            if not stack or stack.pop() != char or (not stack and index != len(text) - 1):
                return False
    return not stack and bool(re.fullmatch(r"\)\([A-Za-z_0-9 *,()\[\]]*\)", text))


CALLBACK_HEAD = rf"\(\s*(?:({IDENT})\s*)?\*"
CALLBACK_ARG = re.compile(rf"(?:(const) )?({TYPE_NAME})\s*(\*+(?:\s*\*)*)?"
                          rf"(?:\s*({IDENT}))?\s*(?:\[([0-9]*)\])?")


def callback_type(name, text, base, marked, annotation, suffix):
    if not callback_list(suffix):
        raise RegistryError(f"{name}: malformed callback argument list")
    args = suffix[2:-1].strip()
    if not args:
        # An old-style C declaration does not specify a prototype.
        return CType(text, base if marked else None, kind="callback",
                     unmarked_base=None if marked else base)
    parameters = []
    if args != "void":
        for arg in args.split(","):
            arg = arg.strip()
            match = CALLBACK_ARG.fullmatch(arg)
            if not match:
                raise RegistryError(f"{name}: unsupported or malformed callback argument {arg!r}")
            const, arg_base, pointer, formal, bound = match.groups()
            # A name on a non-pointer parameter must be separated from its
            # type by whitespace (the regexp also recognizes unnamed types).
            if (arg_base in QUALIFIERS or formal in QUALIFIERS
                    or (arg_base == "void" and not pointer)
                    or (formal and not pointer and not arg.startswith(
                        ("const " if const else "") + arg_base + " "))):
                raise RegistryError(f"{name}: malformed callback argument {arg!r}")
            if formal and any(p.name == formal for p in parameters):
                raise RegistryError(f"{name}: duplicate callback argument {formal}")
            parameters.append(Parameter(formal or "", CType(arg, arg_base, (pointer or "").count("*"),
                                                              bool(const), bound)))
    signature = Callback(CType(base, base), annotation, tuple(parameters))
    return CType(text, base if marked else None, kind="callback", unmarked_base=None if marked else base,
                 callback=signature)


def type_references(decl):
    if decl is not None:
        yield decl.base or decl.unmarked_base
        if decl.callback:
            yield from (p.type.base for p in decl.callback.parameters)


def declaration(node):
    # Marked names/types give boundaries. The registry also spells callback
    # types in unmarked C text around a marked name.
    name = name_of(node)
    marker = node.find("type")
    label = {"proto": "return type", "param": "parameter type", "member": "member type"}[node.tag]
    text = source(node)
    prefix = words(node.text)
    after = words(node.find("name").tail)
    if marker is None:
        if node.tag != "proto" and len(node) == 1:
            callback = re.fullmatch(rf"({TYPE_NAME})\s*{CALLBACK_HEAD}", prefix)
            if callback and callback[1] not in QUALIFIERS:
                return Parameter(name, callback_type(name, text, callback[1], False, callback[2], after))
        expected = "<type>" if node.tag == "proto" else "<type> or a valid callback declarator"
        raise RegistryError(f"{name}: missing or invalid {label}; expected {expected}")

    base = words(marker.text)
    if not re.fullmatch(TYPE_NAME, base) or base in QUALIFIERS:
        raise RegistryError(f"{name}: invalid {label} marker {base!r}")
    middle = words(marker.tail)
    qualifiers = prefix.split()
    if any(q not in QUALIFIERS for q in qualifiers):
        raise RegistryError(f"{name}: unrecognized {label} qualifier in {text!r}")
    markers = tuple(child.tag for child in node)
    callback = re.fullmatch(CALLBACK_HEAD, middle)
    if markers == ("type", "name") and node.tag != "proto" and callback and not qualifiers:
        return Parameter(name, callback_type(name, text, base, True, callback[1], after))

    enum = node.findtext("enum")
    if enum is not None:
        enum = words(enum)
        if markers != ("type", "name", "enum") or not re.fullmatch(IDENT, enum) or after != "[" or words(
                node.find("enum").tail) != "]":
            raise RegistryError(f"{name}: expected <enum> as an array bound")
        after = f"[{enum}]"
    array = re.fullmatch(r"\[([^\[\];{}]*)\]", after)
    bitfield = node.tag == "member" and re.fullmatch(rf":\s*(?:[0-9]+|{IDENT})", after)
    pointer = re.fullmatch(r"(?:\*\s*(?:(?:const|volatile|restrict)\b\s*)*)*", middle)
    if (markers[:2] != ("type", "name") or pointer is None or (after and not (array or bitfield))
            or (node.tag == "proto" and array) or (base == "void" and not middle and node.tag != "proto")
            or (bitfield and middle)):
        raise RegistryError(f"{name}: invalid or unrecognized {label} declarator {text!r}")
    if set(qualifiers) - {"const"} or re.search(IDENT, middle) or bitfield:
        return Parameter(name, CType(text, base, kind="unclassified"))
    return Parameter(name, CType(text, base, middle.count("*"), "const" in qualifiers, array[1] if array else None))


def validate_basetype(entry):
    if entry.source.strip():
        raise RegistryError(f"{entry.name}: basetype must not contain a declaration body")
    if not re.fullmatch(TYPE_NAME, entry.name) or len(entry.dependencies) != 1:
        raise RegistryError(f"{entry.name}: basetype requires a C type name and exactly one header reference")


def type_definition(node, fields=()):
    name = name_of(node)
    category = node.get("category")
    text = source(node)
    requires = node.get("requires", "").split(",") if "requires" in node.attrib else []
    if any(not d.strip() for d in requires):
        raise RegistryError(f"{name}: malformed requires list")
    deps = tuple(sorted({d.strip() for d in requires} |
                        {words(t.text) for t in node.iter("type") if t is not node}))
    markers = tuple(child.tag for child in node)
    if category == "basetype":
        if markers:
            raise RegistryError(f"{name}: basetype must not contain a declaration body")
        if len(requires) != 1:
            raise RegistryError(f"{name}: basetype requires a C type name and exactly one header reference")
        entry = TypeDef(name, category, text, deps)
        validate_basetype(entry)
        return entry
    if category == "include":
        if markers or len(requires) > 1:
            raise RegistryError(f"{name}: invalid include declaration structure")
        if text:
            directive = INCLUDE.fullmatch(text)
            if not directive or deps or (directive[1] or directive[2]) not in (name, f"{name}.h"):
                raise RegistryError(f"{name}: expected one matching #include directive")
        elif not re.fullmatch(IDENT, name) or not (deps or words(node.get("comment"))):
            raise RegistryError(f"{name}: expected an external C name or #include directive")
        return TypeDef(name, category, text, deps)
    if not re.fullmatch(IDENT, name):
        raise RegistryError(f"invalid C type name {name!r}")
    if category in ("struct", "union"):
        members = node.findall("member")
        if not members:
            raise RegistryError(f"{name}: empty {category} definition")
        if any(tag != "member" for tag in markers) or words(node.text) or any(words(m.tail) for m in members):
            raise RegistryError(f"{name}: unexpected declaration text or markers outside {category} members")
        if len({field.name for field in fields}) != len(fields):
            raise RegistryError(f"{name}: duplicate {category} field")
        constants = tuple(sorted({words(e.text) for e in node.findall("member/enum")}))
        raw = tuple(source(m) for m in members if m.find("name") is None)
        raw_positions = tuple(i for i, m in enumerate(members) if m.find("name") is None)
        # Unlike marked members, the one anonymous union in cl.xml contains
        # plain C text. Keep the complete spelling and collect its simple
        # field types without assigning a layout or emitting it.
        field_names = {field.name for field in fields}
        for member in raw:
            union = re.fullmatch(r"union \{\s*(.+;)\s*\}", member)
            if union is None:
                raise RegistryError(f"{name}: malformed anonymous union member {member!r}")
            union_deps = set()
            for field in union[1][:-1].split(";"):
                item = re.fullmatch(rf"({TYPE_NAME}) ({IDENT})", field.strip())
                if item is None or item[1] == "void" or item[2] in field_names:
                    raise RegistryError(f"{name}: invalid or unrecognized anonymous union field {field!r}")
                union_deps.add(item[1])
                field_names.add(item[2])
            deps = tuple(sorted(set(deps) | union_deps))
        return TypeDef(name, category, text, deps, fields=fields, constants=constants, raw_members=raw,
                       raw_positions=raw_positions)
    if category == "define" and text.startswith("typedef "):
        marker = node.find("type")
        if markers == ("type", "name"):
            base = words(marker.text)
            match = re.fullmatch(r"typedef " + re.escape(base) + r" " + re.escape(name) +
                                 r"(?: __attribute__\(\(aligned\(([1-9][0-9]*)\)\)\))?;", text)
            if match and re.fullmatch(TYPE_NAME, base) and base not in QUALIFIERS:
                return TypeDef(name, "typedef", text, deps, base,
                               int(match[1]) if match[1] else None)
            if re.fullmatch(TYPE_NAME, base) and base not in QUALIFIERS and re.fullmatch(
                    rf"typedef {re.escape(base)}\s*\*+\s*{re.escape(name)};", text):
                return TypeDef(name, "unclassified typedef", text, deps)
        if markers == ("name",):
            handle = re.fullmatch(rf"typedef struct ({IDENT})\s*\*\s*{re.escape(name)};", text)
            if handle:
                return TypeDef(name, "handle", text, deps, handle[1])
            # Incomplete struct aliases do not have a known layout.
            if re.fullmatch(rf"typedef struct {IDENT} {re.escape(name)};", text):
                return TypeDef(name, "unclassified typedef", text, deps)
        raise RegistryError(f"{name}: malformed typedef or unrecognized typedef grammar: {text!r}")
    if category == "define":
        if (markers not in ((), ("name",)) or not text.startswith(("#define ", "#if "))
                or not re.search(rf"(?:^| )#define {re.escape(name)}\b", text)):
            raise RegistryError(f"{name}: expected a typedef or a matching preprocessor define")
        return TypeDef(name, category, text, deps)
    raise RegistryError(f"{name}: unknown or missing type category {category!r}")


def validate_header_reference(entry, types):
    """Validate external declarations without inferring any header contents."""
    for name in entry.dependencies:
        if not is_header(types.get(name)):
            raise RegistryError(f"{entry.name}: {name!r} is not an include directive")


def is_header(entry):
    return entry is not None and entry.kind == "include" and INCLUDE.fullmatch(entry.source) is not None