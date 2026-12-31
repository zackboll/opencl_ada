# SPDX-License-Identifier: Apache-2.0

from dataclasses import replace
from pathlib import Path
import re
import unittest
from unittest.mock import patch

from generate_bindings import artifacts
from generator import commands, emit, policy, provenance, registry
from generator.ada_types import NativeInteger, Scalar, resolve
from generator.constants import evaluate, literal
from generator.dependencies import order
from generator.model import Constant, RegistryError, Unsupported
from generator.names import Namespace, normalize

ROOT = Path(__file__).resolve().parents[2]
FIXTURE = b"""<registry>
  <types>
    <type category="include" name="stdint">#include &lt;stdint.h&gt;</type>
    <type category="basetype" name="int32_t" requires="stdint"/>
    <type category="basetype" name="uint64_t" requires="stdint"/>
    <type category="define">typedef <type>int32_t</type> <name>cl_int</name>;</type>
    <type category="define">typedef <type>uint64_t</type> <name>cl_uint64</name>;</type>
    <type category="define">typedef <type>cl_uint64</type> <name>cl_mask</name>;</type>
    <type category="define">typedef struct _handle *<name>cl_handle</name>;</type>
    <type category="struct" name="cl_struct">
      <member><type>cl_int</type> <name>values</name>[<enum>CL_COUNT</enum>]</member>
    </type>
  </types>
  <enums name="fixture">
    <enum name="CL_NEGATIVE" value="-1001"/>
    <enum name="CL_COUNT" value="2U"/>
    <enum name="CL_NEGATIVE_ALIAS" alias="CL_NEGATIVE"/>
    <enum name="CL_BIT" bitpos="63"/>
    <enum name="CL_MASK" value="0xFFFFFFFF"/>
    <enum name="CL_COMPLEX" value="(1 &lt;&lt; 2)"/>
  </enums>
  <commands>
    <command>
      <proto><type>cl_int</type> <name>clQuery</name></proto>
      <param><type>cl_handle</type>* <name>handles</name></param>
      <param><type>cl_mask</type> <name>mask</name></param>
      <param><type>cl_int</type>* <name>out</name></param>
    </command>
    <command name="clAlias" alias="clQuery"/>
    <command>
      <proto><type>cl_int</type> <name>clIndirect</name></proto>
      <param><type>cl_handle</type>** <name>handles</name></param>
    </command>
  </commands>
  <feature api="opencl" name="CL_VERSION_1_0" number="1.0">
    <require><command name="clQuery"/><enum name="CL_COUNT"/></require>
  </feature>
  <feature api="opencl" name="CL_VERSION_1_1" number="1.1">
    <remove><command name="clQuery"/></remove>
  </feature>
  <extensions>
    <extension name="cl_example" revision="1.0.0" supported="opencl">
      <require condition="fixture"><command name="clAlias"/><type name="cl_handle"/></require>
    </extension>
  </extensions>
</registry>"""


class ParserTests(unittest.TestCase):
    def setUp(self):
        self.api = registry.parse(FIXTURE)

    def test_valid_registry(self):
        self.assertEqual((len(self.api.types), len(self.api.constants), len(self.api.commands)), (8, 6, 3))
        record = self.api.types["cl_struct"]
        self.assertEqual(record.fields[0].type.array, "CL_COUNT")
        self.assertEqual(record.dependencies, ("cl_int",))
        self.assertEqual(record.constants, ("CL_COUNT",))

    def test_missing_elements(self):
        for tag in (b"types", b"enums", b"commands", b"extensions"):
            with self.subTest(tag=tag), self.assertRaisesRegex(RegistryError, f"<{tag.decode()}>"):
                start, end = FIXTURE.index(b"<" + tag), FIXTURE.index(b"</" + tag + b">") + len(tag) + 3
                registry.parse(FIXTURE[:start] + FIXTURE[end:])

    def test_invalid_typedef(self):
        with self.assertRaisesRegex(RegistryError, "malformed typedef"):
            registry.parse(FIXTURE.replace(b"<name>cl_int</name>;", b"<name>cl_int</name>"))

    def test_external_header_basetype(self):
        external = self.api.types["int32_t"]
        self.assertEqual((external.kind, external.source, external.dependencies), ("basetype", "", ("stdint",)))

    def test_external_declaration_shapes(self):
        for old, new, message in (
            (b'name="uint64_t" requires="stdint"/>',
             b'name="uint64_t" requires="stdint">typedef int32_t uint64_t;</type>',
             r"uint64_t: basetype must not contain a declaration body"),
            (b'name="int32_t" requires="stdint"/>', b'name="int32_t"/>', r"int32_t:.*header reference"),
            (b'name="int32_t" requires="stdint"/>', b'name="int32_t" requires="cl_int"/>',
             r"int32_t: 'cl_int' is not an include directive"),
            (b"#include &lt;stdint.h&gt;", b"#include &lt;different.h&gt;", r"stdint:.*matching #include"),
            (b"#include &lt;stdint.h&gt;", b"typedef int stdint;", r"stdint:.*matching #include"),
            (b"<type>int32_t</type> <name>cl_int", b"<type>stdint</type> <name>cl_int",
             r"cl_int: include directive 'stdint' used as a type"),
        ):
            with self.subTest(new=new), self.assertRaisesRegex(RegistryError, message):
                registry.parse(FIXTURE.replace(old, new, 1))

    def test_ordinary_prototype_requires_valid_return_type(self):
        self.assertEqual(self.api.commands["clQuery"].result.base, "cl_int")
        for malformed in (b"", b"*", b"const", b"<type> </type>", b"<type>*</type>"):
            with self.subTest(malformed=malformed), self.assertRaisesRegex(RegistryError, r"(?:clQuery.*type|type.*clQuery)"):
                registry.parse(FIXTURE.replace(b"<proto><type>cl_int</type>", b"<proto>" + malformed, 1))

    def test_ordinary_parameter_requires_type(self):
        with self.assertRaisesRegex(RegistryError, r"clQuery: handles: missing or invalid parameter type"):
            registry.parse(FIXTURE.replace(b"<param><type>cl_handle</type>*", b"<param>*", 1))

    def test_callbacks_are_retained_without_lowering(self):
        for callback in (b"cl_int (CL_CALLBACK* <name>notify</name>)(void *user_data)",
                         b"<type>cl_int</type> (*<name>notify</name>)(void *user_data)"):
            with self.subTest(callback=callback):
                data = FIXTURE.replace(b"<param><type>cl_int</type>* <name>out</name></param>",
                                       b"<param>" + callback + b"</param>")
                data = data.replace(b"</types>", b'<type category="basetype" name="void" requires="stdint"/></types>')
                api = registry.parse(data)
                query = api.commands["clQuery"]
                self.assertEqual(query.parameters[-1].type.kind, "callback")
                with self.assertRaisesRegex(Unsupported, "callback declarator"):
                    commands.dependencies(api, query)

    def test_malformed_callbacks_are_not_unsupported(self):
        needle = b"<type>cl_int</type>* <name>out</name>"
        for bad in (b"(CL_CALLBACK* <name>notify</name>)(void*)",
                    b"cl_int (CL_CALLBACK* <name>notify</name>)(void*",
                    b"cl_int (CL_CALLBACK* <name>notify</name>)(void*[)",
                    b"cl_int (CL_CALLBACK* <name>notify</name>)(void*[])(void*)",
                    b"<type>cl_int</type> (*<name>notify</name>)(void*;"):
            with self.subTest(bad=bad), self.assertRaisesRegex(RegistryError, r"clQuery: notify:"):
                registry.parse(FIXTURE.replace(needle, bad))

    def test_union_members_preserved_but_not_lowered(self):
        for field in (b"<member><type>cl_int</type> <name>value</name></member>",
                      b"<member>union { cl_int value; }</member>"):
            with self.subTest(field=field):
                api = registry.parse(FIXTURE.replace(b"</types>", b'<type category="union" name="cl_union">' +
                                                     field + b"</type></types>"))
                with self.assertRaisesRegex(Unsupported, "no ABI mapping for union cl_union"):
                    resolve(api, "cl_union")

    def test_invalid_type_category_and_members(self):
        for old, new, message in (
            (b'category="struct"', b'category="mystery"', r"cl_struct: unknown.*category"),
            (b"<member><type>cl_int</type>", b"<member>", r"cl_struct: values: missing or invalid member type"),
            (b"<name>values</name>[", b"<name>values</name>", r"cl_struct: values: expected <enum> as an array bound"),
            (b"</member>", b"</member>typedef int extra;", r"cl_struct: unexpected declaration text"),
            (b"typedef struct _handle *", b"typedef struct *", r"cl_handle: malformed typedef"),
            (b"</type>\n    <type category=\"struct\"", b"; extra</type>\n    <type category=\"struct\"",
             r"cl_handle: malformed typedef"),
        ):
            with self.subTest(new=new), self.assertRaisesRegex(RegistryError, message):
                registry.parse(FIXTURE.replace(old, new, 1))

    def test_alias_does_not_hide_invalid_signature(self):
        for addition, diagnostic in ((b"<proto><name>clAlias</name></proto>", r"clAlias:.*return type"),
                                     (b"<param><name>value</name></param>", r"clAlias: missing command prototype")):
            with self.subTest(addition=addition), self.assertRaisesRegex(RegistryError, diagnostic):
                registry.parse(FIXTURE.replace(b'alias="clQuery"/>', b'alias="clQuery">' + addition + b'</command>'))

    def test_unknown_xml(self):
        with self.assertRaisesRegex(RegistryError, "unexpected contents.*mystery"):
            registry.parse(FIXTURE.replace(b"<types>", b"<types><mystery/>"))

    def test_unknown_type(self):
        mutations = ((b"<type>int32_t</type>", b"<type>missing_t</type>"),
                     (b"<param><type>cl_handle</type>", b"<param><type>missing_t</type>"))
        for old, new in mutations:
            with self.subTest(old=old), self.assertRaisesRegex(RegistryError, "unknown dependency 'missing_t'"):
                registry.parse(FIXTURE.replace(old, new, 1))

    def test_duplicate_conflicting_definitions(self):
        for old, new in ((b'name="CL_COUNT"', b'name="CL_NEGATIVE"'),
                         (b'name="int32_t"', b'name="uint64_t"'),
                         (b'name="clAlias"', b'name="clQuery"')):
            with self.subTest(old=old), self.assertRaisesRegex(RegistryError, "duplicate or conflicting"):
                registry.parse(FIXTURE.replace(old, new, 1))

    def test_command_alias(self):
        cmd = self.api.commands["clAlias"]
        self.assertEqual(cmd.alias, "clQuery")
        self.assertIsNone(cmd.result)
        with self.assertRaisesRegex(Unsupported, "exported-symbol policy"):
            commands.dependencies(self.api, cmd)
        modified = FIXTURE.replace(b'alias="clQuery"/>', b'><alias name="clQuery"/></command>')
        self.assertEqual(registry.parse(modified).commands["clAlias"], cmd)

    def test_invalid_aliases(self):
        for target, message in ((b"missing", "unknown dependency"), (b"clAlias", "cyclic alias")):
            with self.subTest(target=target), self.assertRaisesRegex(RegistryError, message):
                registry.parse(FIXTURE.replace(b'alias="clQuery"', b'alias="' + target + b'"'))

    def test_version_extension_membership(self):
        self.assertEqual(self.api.versions, {"CL_VERSION_1_0": "1.0", "CL_VERSION_1_1": "1.1"})
        core = self.api.memberships["command", "clQuery"]
        self.assertEqual([(m.kind, m.owner, m.action) for m in core],
                         [("feature", "CL_VERSION_1_0", "require"), ("feature", "CL_VERSION_1_1", "remove")])
        extension, = self.api.memberships["command", "clAlias"]
        self.assertEqual((extension.kind, extension.owner, extension.conditions),
                         ("extension", "cl_example", (("condition", "fixture"),)))

    def test_invalid_membership(self):
        with self.assertRaisesRegex(RegistryError, "unknown command reference missing"):
            registry.parse(FIXTURE.replace(b'<command name="clQuery"/>', b'<command name="missing"/>'))


class LoweringTests(unittest.TestCase):
    def setUp(self):
        self.api = registry.parse(FIXTURE)

    def test_signed_scalar(self):
        self.assertEqual(resolve(self.api, "cl_int"), (Scalar(32, True), ("int32_t", "cl_int")))

    def test_lowering_revalidates_basetype_in_direct_ir(self):
        types = dict(self.api.types)
        types["int32_t"] = replace(types["int32_t"], source="typedef uint64_t int32_t;")
        with self.assertRaisesRegex(RegistryError, r"int32_t: basetype must not contain a declaration body"):
            resolve(replace(self.api, types=types), "cl_int")

    def test_unsigned_scalar_and_dependency_order(self):
        self.assertEqual(resolve(self.api, "cl_mask"),
                         (Scalar(64, False), ("uint64_t", "cl_uint64", "cl_mask")))
        self.assertEqual(order(["b", "c"], lambda n: {"a": (), "b": ("a",), "c": ("a", "b")}[n]),
                         ("a", "b", "c"))

    def test_cyclic_type_dependencies(self):
        api = registry.parse(FIXTURE.replace(b"<type>uint64_t</type>", b"<type>cl_mask</type>"))
        with self.assertRaisesRegex(RegistryError, "cl_mask -> cl_uint64 -> cl_mask"):
            resolve(api, "cl_mask")

    def test_opaque_handle(self):
        handle, chain = resolve(self.api, "cl_handle")
        self.assertEqual((handle.kind, handle.target, chain), ("handle", "_handle", ("cl_handle",)))

    def test_unsupported_width_or_layout_is_not_guessed(self):
        with self.assertRaisesRegex(Unsupported, "no ABI mapping for struct"):
            resolve(self.api, "cl_struct")

    def test_negative_error_and_constant_alias(self):
        for name in ("CL_NEGATIVE", "CL_NEGATIVE_ALIAS"):
            self.assertEqual(literal(self.api.constants[name], self.api.constants, bits=32, signed=True), "-1001")

    def test_unsigned_constant_and_signedness_rejection(self):
        constants = self.api.constants
        value = constants["CL_COUNT"]
        self.assertEqual(literal(value, constants, bits=32, signed=False), "2")
        with self.assertRaisesRegex(RegistryError, "signed 32-bit"):
            literal(value, constants, bits=32, signed=True)
        with self.assertRaisesRegex(RegistryError, "unsigned 32-bit"):
            literal(constants["CL_NEGATIVE"], constants, bits=32, signed=False)

    def test_hex_and_device_type_bitmask(self):
        constants = self.api.constants
        for name, expected in (("CL_MASK", "16#FFFF_FFFF#"), ("CL_BIT", "16#8000_0000_0000_0000#")):
            self.assertEqual(literal(constants[name], constants, bits=64, signed=False), expected)
        with self.assertRaisesRegex(RegistryError, "unsigned 32-bit"):
            literal(constants["CL_BIT"], constants, bits=32, signed=False)

    def test_unsupported_constant_expressions(self):
        for entry in (self.api.constants["CL_COMPLEX"], Constant("OVERFLOW", "fixture", "bitpos", "64"),
                      Constant("WRAPS", "fixture", "value", "-1U")):
            with self.subTest(entry=entry), self.assertRaises(Unsupported):
                evaluate(entry, self.api.constants)

    def test_parameter_order_and_nullable_pointers(self):
        rendered = commands.emit(self.api, self.api.commands["clQuery"], "Query",
                                 {"cl_int": "Int", "cl_handle": "Handle", "cl_mask": "Bit_Mask"}, {})
        self.assertEqual(rendered, ["   function Query", "     (Handles : access Handle;",
                                    "      Mask    : Bit_Mask;", "      Out_C   : access Int) return Int",
                                    '     with Import, Convention => C, External_Name => "clQuery";'])

    def test_pointer_to_pointer_not_silently_lowered(self):
        cmd = self.api.commands["clIndirect"]
        self.assertEqual(cmd.parameters[0].type.pointers, 2)
        with self.assertRaisesRegex(Unsupported, "pointer-to-pointer"):
            commands.dependencies(self.api, cmd)

    def test_reserved_and_normalized_identifiers(self):
        self.assertEqual(normalize("parallel"), "Parallel_C")
        self.assertEqual(normalize("get__ChannelIDs"), "Get_Channel_I_Ds")
        self.assertEqual(normalize("cl_ABCValue"), "Cl_ABC_Value")
        self.assertEqual(normalize("_9foo"), "C_9foo")
        with self.assertRaisesRegex(RegistryError, "invalid Ada identifier"):
            Namespace().claim("name", override="RaNgE")

    def test_case_insensitive_collision_and_override(self):
        names = Namespace()
        names.claim("device_id")
        with self.assertRaisesRegex(RegistryError, "Ada identifier collision"):
            names.claim("DEVICE_ID")
        self.assertEqual(names.claim("DEVICE_ID", override="Device_ID_C"), "Device_ID_C")


class PinnedRegistryTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.pins, cls.data = provenance.verify(ROOT / "upstream/khronos")
        cls.api = registry.parse(cls.data, external_types=policy.EXTERNAL_TYPES)

    def test_actual_registry_inventory(self):
        self.assertEqual((len(self.api.commands), len(self.api.types), len(self.api.constants)), (252, 249, 1334))
        self.assertEqual(len(self.api.extensions), 156)
        for prefix in ("", "u"):
            for bits in (8, 16, 32, 64):
                with self.subTest(prefix=prefix, bits=bits):
                    name = f"{prefix}int{bits}_t"
                    self.assertEqual(resolve(self.api, name), (Scalar(bits, not prefix), (name,)))
        self.assertEqual(resolve(self.api, "cl_device_type")[1],
                         ("uint64_t", "cl_ulong", "cl_bitfield", "cl_device_type"))
        membership, = self.api.memberships["enum", "CL_PLATFORM_NOT_FOUND_KHR"]
        self.assertEqual(membership.owner, "cl_khr_icd")

    def test_versioning_record_lowering(self):
        ada, emitted, _ = emit.raw(self.api, self.pins)
        for suffix in ("", "_KHR"):
            with self.subTest(suffix=suffix):
                c_name = "cl_name_version" + suffix.lower()
                self.assertEqual(emitted["type"][c_name], "Name_Version" + suffix)
                self.assertIn(f"type Name_Version{suffix} is record\n"
                              f"      Version : Version_Number{suffix};\n"
                              "      Name    : Interfaces.C.char_array (0 .. 63);\n"
                              "   end record with Convention => C;", ada)

    def test_versioning_record_rejects_reordered_members(self):
        types = dict(self.api.types)
        name = "cl_name_version"
        types[name] = replace(types[name], fields=types[name].fields[::-1])
        with self.assertRaisesRegex(Unsupported, "unexpected version record members"):
            emit.raw(replace(self.api, types=types), self.pins)

    def test_versioning_record_rejects_unqualified_extent(self):
        constants = dict(self.api.constants)
        name = "CL_NAME_VERSION_MAX_NAME_SIZE_KHR"
        constants[name] = replace(constants[name], expression="65")
        with self.assertRaisesRegex(Unsupported, "name member extent"):
            emit.raw(replace(self.api, constants=constants), self.pins)

    def test_deterministic_emission(self):
        self.assertEqual(artifacts(self.pins, self.data), artifacts(self.pins, self.data))

    def test_opencl_fixed_width_integers_and_typedef_chains(self):
        for name, bits, signed, alignment in (
            ("cl_char", 8, True, None), ("cl_uchar", 8, False, None),
            ("cl_short", 16, True, 2), ("cl_ushort", 16, False, 2),
            ("cl_int", 32, True, 4), ("cl_uint", 32, False, 4),
            ("cl_long", 64, True, 8), ("cl_ulong", 64, False, 8),
        ):
            with self.subTest(name=name):
                self.assertEqual(resolve(self.api, name)[0], Scalar(bits, signed, alignment))
        for name in ("cl_bool", "cl_platform_info", "cl_device_info"):
            self.assertEqual(resolve(self.api, name), (Scalar(32, False, 4), ("uint32_t", "cl_uint", name)))
        self.assertEqual(resolve(self.api, "cl_bitfield"),
                         (Scalar(64, False, 8), ("uint64_t", "cl_ulong", "cl_bitfield")))

    def test_native_size_and_writable_pointers(self):
        self.assertEqual(resolve(self.api, "size_t"), (NativeInteger("Interfaces.C.size_t"), ("size_t",)))
        ada, _, _ = emit.raw(self.api, self.pins)
        self.assertIn("subtype Size_T is Interfaces.C.size_t;", ada)
        for symbol, handle, selector in (("clGetPlatformInfo", "cl_platform_id", "cl_platform_info"),
                                         ("clGetDeviceInfo", "cl_device_id", "cl_device_info")):
            with self.subTest(symbol=symbol):
                cmd = self.api.commands[symbol]
                self.assertEqual(commands.dependencies(self.api, cmd),
                                 ("cl_int", handle, selector, "size_t", "size_t"))
                _, params = commands.lower(self.api, cmd)
                self.assertEqual([p.render(policy.TYPES) for p in params[-3:]],
                                 ["Size_T", "System.Address", "access Size_T"])

    def test_native_typedef_and_unsupported_alignment(self):
        new_alias = b'<type category="define">typedef <type>size_t</type> <name>native_size</name>%s;</type>'
        base = self.data.replace(b"</types>", new_alias + b"</types>", 1)
        api = registry.parse(base.replace(b"%s", b""), external_types=policy.EXTERNAL_TYPES)
        self.assertEqual(resolve(api, "native_size"),
                         (NativeInteger("Interfaces.C.size_t"), ("size_t", "native_size")))
        api = registry.parse(base.replace(b"%s", b" __attribute__((aligned(32)))"),
                             external_types=policy.EXTERNAL_TYPES)
        with self.assertRaisesRegex(Unsupported, "native integer alignment"):
            resolve(api, "native_size")
        for name, alignment in (("cl_char", 2), ("cl_uchar", 2), ("cl_ulong", 4)):
            types = {**self.api.types, name: replace(self.api.types[name], alignment=alignment)}
            with self.subTest(name=name), self.assertRaisesRegex(Unsupported, "non-natural alignment"):
                resolve(replace(self.api, types=types), name)

    def test_native_declarations_fail_closed(self):
        for name in (b"size_t", b"void"):
            with self.subTest(name=name):
                old = b'<type category="basetype" requires="CL/cl_platform.h" name="' + name + b'"/>'
                self.assertEqual(self.data.count(old), 1)
                self.assert_semantic_rejection(self.data.replace(old, old[:-2] + b">untrusted</type>"),
                                               "basetype must not contain a declaration body")
                self.assert_semantic_rejection(self.data.replace(old, b""), "unknown dependency")

    def test_info_pointer_forms_still_unsupported(self):
        cmd = self.api.commands["clGetPlatformInfo"]
        slot = cmd.parameters[-2]
        for kwargs, diagnostic in (({"const": True, "pointers": 0}, "const-qualified"),
                                   ({"pointers": 2}, "pointer-to-pointer"),
                                   ({"array": ""}, "array declarator"), ({"kind": "unclassified"}, "unclassified")):
            parameters = (*cmd.parameters[:-2], replace(slot, type=replace(slot.type, **kwargs)), cmd.parameters[-1])
            with self.subTest(kwargs=kwargs), self.assertRaisesRegex(Unsupported, diagnostic):
                commands.dependencies(self.api, replace(cmd, parameters=parameters))
        with self.assertRaisesRegex(Unsupported, "pointer result"):
            commands.dependencies(self.api, replace(cmd, result=slot.type))
        with self.assertRaisesRegex(RegistryError, "missing command return type"):
            commands.dependencies(self.api, replace(cmd, result=None))

    def test_discovery_selection_dependencies_and_collisions(self):
        # Isolate the discovery policy: transfers also consume cl_bool as a
        # formal, which would fail earlier than the constant-specific check.
        discovery = {name: ada for name, ada in policy.COMMANDS.items()
                     if name in ("clGetPlatformIDs", "clGetPlatformInfo", "clGetDeviceIDs", "clGetDeviceInfo")}
        overrides = {key: value for key, value in policy.PARAM_NAMES.items() if key[0] in discovery}
        for missing, diagnostic in (("size_t", "select Ada mappings for size_t"),
                                    ("cl_bool", "CL_FALSE: select Ada mapping for cl_bool")):
            with self.subTest(missing=missing), patch.object(policy, "TYPES", {
                    name: ada for name, ada in policy.TYPES.items() if name != missing}), \
                    patch.object(policy, "COMMANDS", discovery), patch.object(policy, "PARAM_NAMES", overrides), \
                    patch.object(policy, "CALLBACKS", {}):
                with self.assertRaisesRegex(RegistryError, diagnostic):
                    emit.raw(self.api, self.pins)
        with patch.dict(policy.TYPES, {"cl_device_info": "platform_info"}):
            with self.assertRaisesRegex(RegistryError, "Ada identifier collision"):
                emit.raw(self.api, self.pins)

    def test_selected_constants_outside_abi_range_or_grammar(self):
        for name, expression, error, message in (
            ("CL_TRUE", "0x100000000", RegistryError, "unsigned 32-bit"),
            ("CL_DEVICE_NAME", "-1", RegistryError, "unsigned 32-bit"),
            ("CL_INVALID_DEVICE", "0x80000000", RegistryError, "signed 32-bit"),
            ("CL_PLATFORM_NAME", "1 << 2", Unsupported, "not a supported integer literal"),
        ):
            constants = {**self.api.constants, name: replace(self.api.constants[name], expression=expression)}
            with self.subTest(name=name), self.assertRaisesRegex(error, message):
                emit.raw(replace(self.api, constants=constants), self.pins)

    def test_discovery_version_membership(self):
        for symbol in ("clGetPlatformInfo", "clGetDeviceInfo"):
            self.assertEqual([m.owner for m in self.api.memberships["command", symbol]], ["CL_VERSION_1_0"])
        for symbol, owner in (("CL_DEVICE_TYPE_CUSTOM", "CL_VERSION_1_2"),
                              ("CL_PLATFORM_NOT_FOUND_KHR", "cl_khr_icd"),
                              ("CL_DEVICE_MAX_WORK_ITEM_SIZES", "CL_VERSION_1_0")):
            self.assertEqual([m.owner for m in self.api.memberships["enum", symbol]], [owner])

    def test_pinned_registry_basetype_with_contradictory_body(self):
        old = b'<type category="basetype" requires="CL/cl_platform.h" name="int32_t"/>'
        self.assertEqual(self.data.count(old), 1)
        changed = self.data.replace(old, old[:-2] + b">typedef uint64_t int32_t;</type>")
        self.assert_semantic_rejection(changed, r"int32_t: basetype must not contain a declaration body")

    def test_pinned_registry_command_missing_return_type(self):
        changed, count = re.subn(rb"<type>cl_int</type>(\s*<name>clRetainContext</name>)", rb"\1", self.data)
        self.assertEqual(count, 1)
        self.assert_semantic_rejection(changed, r"clRetainContext: missing or invalid return type; expected <type>")

    def assert_semantic_rejection(self, changed, message):
        # Verify the parser and the whole artifact API independently of the
        # CLI integrity gate; these in-memory bytes never touch the checkout.
        with self.assertRaisesRegex(RegistryError, message):
            registry.parse(changed, external_types=policy.EXTERNAL_TYPES)
        with self.assertRaisesRegex(RegistryError, message):
            artifacts(self.pins, changed)

    def test_duplicate_c_handle_mapping_rejected(self):
        from generator.emit import raw

        types = dict(self.api.types)
        types["cl_device_id"] = replace(types["cl_device_id"], target=types["cl_platform_id"].target)
        with self.assertRaisesRegex(RegistryError, "distinct C struct tags"):
            raw(replace(self.api, types=types), self.pins)

    def test_native_signed_pointer_representation(self):
        native = NativeInteger("Interfaces.C.ptrdiff_t", signed_pointer=True)
        self.assertEqual(resolve(self.api, "intptr_t"), (native, ("intptr_t",)))
        self.assertEqual(resolve(self.api, "cl_context_properties"), (native, ("intptr_t", "cl_context_properties")))
        ada, _, _ = emit.raw(self.api, self.pins)
        self.assertIn("subtype Intptr_T is Interfaces.C.ptrdiff_t;", ada)
        self.assertIn("type Context_Properties is new Intptr_T;", ada)

    def test_native_signed_pointer_bad_alignment_or_header(self):
        t = self.api.types["cl_context_properties"]
        with self.assertRaisesRegex(Unsupported, "native integer alignment"):
            resolve(replace(self.api, types={**self.api.types, t.name: replace(t, alignment=8)}), t.name)
        self.assert_semantic_rejection(self.data.replace(b'name="intptr_t"/>', b'name="intptr_t">long</type>'),
                                       "intptr_t: basetype must not contain")

    def test_opaque_context_result_and_selector_identity(self):
        ret, _ = commands.lower(self.api, self.api.commands["clCreateContext"])
        self.assertEqual(ret.render(policy.TYPES), "Context")
        ada, _, _ = emit.raw(self.api, self.pins)
        for snippet in ("type Context is private;", "Null_Context : constant Context;", "Param_Name           : Context_Info;"):
            self.assertIn(snippet, ada)

    def test_queue_native_typedef_chains(self):
        for name, base in (("cl_command_queue_properties", ("cl_bitfield",)),
                           ("cl_properties", ()), ("cl_queue_properties", ("cl_properties",))):
            with self.subTest(name=name):
                self.assertEqual(resolve(self.api, name), (Scalar(64, False, 8), ("uint64_t", "cl_ulong", *base, name)))
        self.assertEqual(resolve(self.api, "cl_command_queue_info")[0], Scalar(32, False, 4))
        self.assertEqual(resolve(self.api, "cl_context_properties")[0],
                         NativeInteger("Interfaces.C.ptrdiff_t", signed_pointer=True))

    def test_queue_opaque_result_and_mask(self):
        result, args = commands.lower(self.api, self.api.commands["clCreateCommandQueue"])
        self.assertEqual(result.render(policy.TYPES), "Command_Queue")
        self.assertEqual([arg.render(policy.TYPES) for arg in args],
                         ["Context", "Device_ID", "Command_Queue_Properties", "access Int"])
        ada, _, _ = emit.raw(self.api, self.pins)
        for snippet in ("type Command_Queue is private;", "type Command_Queue is new System.Address;",
                        "Null_Command_Queue : constant Command_Queue;", "type Queue_Properties is new Interfaces.Unsigned_64;"):
            self.assertIn(snippet, ada)

    def test_modern_queue_signature_and_const_pointer(self):
        cmd = self.api.commands["clCreateCommandQueueWithProperties"]
        result, args = commands.lower(self.api, cmd)
        self.assertEqual(result.render(policy.TYPES), "Command_Queue")
        self.assertEqual([arg.render(policy.TYPES) for arg in args],
                         ["Context", "Device_ID", "access constant Queue_Properties", "access Int"])
        self.assertEqual(commands.dependencies(self.api, cmd),
                         ("cl_command_queue", "cl_context", "cl_device_id", "cl_queue_properties", "cl_int"))
        with patch.dict(policy.TYPES, clear=True, **{k: v for k, v in policy.TYPES.items() if k != "cl_queue_properties"}):
            with self.assertRaisesRegex(RegistryError, "clCreateCommandQueueWithProperties: select Ada mappings"):
                emit.raw(self.api, self.pins)

    def test_queue_core_membership_and_deprecation(self):
        legacy = self.api.commands["clCreateCommandQueue"]
        self.assertEqual(dict(legacy.annotations), {"prefix": "CL_API_PREFIX__VERSION_1_1_DEPRECATED",
                                                   "suffix": "CL_API_SUFFIX__VERSION_1_2_DEPRECATED"})
        for name, version in ((legacy.name, "1_0"), ("clCreateCommandQueueWithProperties", "2_0")):
            members = self.api.memberships["command", name]
            self.assertEqual([m.owner for m in members if m.kind == "feature" and m.action == "require"],
                             ["CL_VERSION_" + version])

    def test_transfer_pointer_qualifiers_and_order(self):
        for direction, const in (("Read", False), ("Write", True)):
            with self.subTest(direction=direction):
                cmd = self.api.commands[f"clEnqueue{direction}Buffer"]
                result, args = commands.lower(self.api, cmd)
                self.assertEqual(result.render(policy.TYPES), "Int")
                self.assertEqual([p.name for p in cmd.parameters], [
                    "command_queue", "buffer", "blocking_" + direction.lower(), "offset", "size", "ptr",
                    "num_events_in_wait_list", "event_wait_list", "event"])
                self.assertEqual([arg.render(policy.TYPES) for arg in args], [
                    "Command_Queue", "Mem", "Bool", "Size_T", "Size_T", "System.Address", "UInt",
                    "access constant Event", "access Event"])
                for slots in ([p.type for p in cmd.parameters], args):
                    self.assertEqual([slots[i].const for i in (5, 7, 8)], [const, True, False])

    def test_memory_typedefs_and_nullable_handles(self):
        self.assertEqual(resolve(self.api, "cl_mem_flags"),
                         (Scalar(64, False, 8), ("uint64_t", "cl_ulong", "cl_bitfield", "cl_mem_flags")))
        for name in ("cl_mem_info", "cl_mem_object_type"):
            self.assertEqual(resolve(self.api, name), (Scalar(32, False, 4), ("uint32_t", "cl_uint", name)))
        ada, _, _ = emit.raw(self.api, self.pins)
        for name in ("Mem", "Event"):
            self.assertIn(f"type {name} is new System.Address;", ada)
            self.assertIn(f"Null_{name} : constant {name} := {name} (System.Null_Address);", ada)

    def test_memory_command_selection_and_core_membership(self):
        _, emitted, _ = emit.raw(self.api, self.pins)
        for name, output, signature in (
                ("clCreateBuffer", "Mem", ["Context", "Mem_Flags", "Size_T", "System.Address", "access Int"]),
                ("clRetainMemObject", "Int", ["Mem"]), ("clReleaseMemObject", "Int", ["Mem"]),
                ("clGetMemObjectInfo", "Int", ["Mem", "Mem_Info", "Size_T", "System.Address", "access Size_T"]),
                ("clEnqueueReadBuffer", "Int", None), ("clEnqueueWriteBuffer", "Int", None)):
            with self.subTest(name=name):
                self.assertIn(name, emitted["command"])
                result, args = commands.lower(self.api, self.api.commands[name])
                self.assertEqual(result.render(policy.TYPES), output)
                if signature is not None:
                    self.assertEqual([arg.render(policy.TYPES) for arg in args], signature)
                self.assertEqual([m.owner for m in self.api.memberships["command", name]
                                  if m.kind == "feature" and m.action == "require"], ["CL_VERSION_1_0"])

    def test_missing_event_dependency_is_rejected(self):
        with patch.dict(policy.TYPES, {k: v for k, v in policy.TYPES.items() if k != "cl_event"}, clear=True):
            with self.assertRaisesRegex(RegistryError, "clEnqueueReadBuffer: select Ada mappings for cl_event"):
                emit.raw(self.api, self.pins)

    def test_queue_key_has_distinct_type_and_one_registry_identity(self):
        ada, emitted, _ = emit.raw(self.api, self.pins)
        self.assertRegex(ada, r"Queue_Properties_Info : constant Command_Queue_Info := (?:4243|16#1093#);")
        self.assertRegex(ada, r"Queue_Properties_Key : constant Queue_Properties := (?:4243|16#1093#);")
        self.assertEqual(emitted["enum"]["CL_QUEUE_PROPERTIES"], "Queue_Properties_Info")
        self.assertNotIn("Queue_Properties_Key", emitted["enum"].values())

    def test_program_source_pointer_array(self):
        cmd = self.api.commands["clCreateProgramWithSource"]
        result, args = commands.lower(self.api, cmd)
        self.assertEqual(result.render(policy.TYPES), "Program")
        self.assertEqual([a.render(policy.TYPES) for a in args],
                         ["Context", "UInt", "access Source_Char_Pointer", "access constant Size_T", "access Int"])
        ada, _, _ = emit.raw(self.api, self.pins)
        self.assertIn("type Source_Char_Pointer is access constant Interfaces.C.char\n     with Convention => C;", ada)

    def test_program_source_exception_scope(self):
        cmd = self.api.commands["clCreateProgramWithSource"]
        param = cmd.parameters[2]
        for changed in (replace(cmd, name="clOther"),
                        replace(cmd, parameters=(*cmd.parameters[:2], replace(param, name="other"), *cmd.parameters[3:]))):
            with self.subTest(changed=changed.name), self.assertRaisesRegex(Unsupported, "pointer-to-pointer"):
                commands.lower(self.api, changed)
        for decl in (replace(param.type, const=False), replace(param.type, pointers=1), replace(param.type, base="void")):
            with self.subTest(decl=decl), self.assertRaisesRegex(Unsupported, "requires const char"):
                commands.lower(self.api, replace(cmd, parameters=(*cmd.parameters[:2], replace(param, type=decl),
                                                                  *cmd.parameters[3:])))

    def test_program_binary_pointer_array(self):
        cmd = self.api.commands["clCreateProgramWithBinary"]
        result, args = commands.lower(self.api, cmd)
        self.assertEqual(result.render(policy.TYPES), "Program")
        self.assertEqual([a.render(policy.TYPES) for a in args],
                         ["Context", "UInt", "access constant Device_ID", "access constant Size_T",
                          "access Binary_Byte_Pointer", "access Int", "access Int"])
        membership = self.api.memberships["command", "clCreateProgramWithBinary"]
        self.assertEqual([m.owner for m in membership if m.action == "require"], ["CL_VERSION_1_0"])
        ada, _, _ = emit.raw(self.api, self.pins)
        self.assertIn("type Binary_Byte_Pointer is access constant Interfaces.C.unsigned_char\n"
                      "     with Convention => C;", ada)
        self.assertIn('External_Name => "clCreateProgramWithBinary";', ada)

    def test_program_binary_exception_scope(self):
        cmd = self.api.commands["clCreateProgramWithBinary"]
        param = cmd.parameters[4]
        for changed in (replace(cmd, name="clOther"),
                        replace(cmd, parameters=(*cmd.parameters[:4], replace(param, name="other"), *cmd.parameters[5:]))):
            with self.subTest(changed=changed.name), self.assertRaisesRegex(Unsupported, "pointer-to-pointer"):
                commands.lower(self.api, changed)
        for decl in (replace(param.type, const=False), replace(param.type, pointers=1), replace(param.type, base="char")):
            with self.subTest(decl=decl), self.assertRaisesRegex(Unsupported, "requires const unsigned char"):
                commands.lower(self.api, replace(cmd, parameters=(*cmd.parameters[:4], replace(param, type=decl),
                                                                  *cmd.parameters[5:])))

    def test_kernel_argument_info(self):
        result, args = commands.lower(self.api, self.api.commands["clGetKernelArgInfo"])
        self.assertEqual(result.render(policy.TYPES), "Int")
        self.assertEqual([a.render(policy.TYPES) for a in args],
                         ["Kernel", "UInt", "Kernel_Arg_Info", "Size_T", "System.Address", "access Size_T"])
        ada, _, _ = emit.raw(self.api, self.pins)
        for kind in ("Info", "Address_Qualifier", "Access_Qualifier", "Type_Qualifier"):
            width = 64 if kind == "Type_Qualifier" else 32
            self.assertIn(f"type Kernel_Arg_{kind} is new Interfaces.Unsigned_{width};", ada)
        self.assertIn("Kernel_Arg_Info_Not_Available : constant Int := -19;", ada)
        self.assertNotIn("Kernel_Arg_Type_Pipe", ada)

    def test_program_binary_constants(self):
        ada, _, _ = emit.raw(self.api, self.pins)
        for declaration in (
                "Program_Binary_Sizes : constant Program_Info := 16#1165#;",
                "Program_Binaries : constant Program_Info := 16#1166#;",
                "Program_Binary_Type_Info : constant Program_Build_Info := 16#1184#;",
                "Program_Binary_Type_None : constant Program_Binary_Type := 16#0#;",
                "Program_Binary_Type_Compiled_Object : constant Program_Binary_Type := 16#1#;",
                "Program_Binary_Type_Library : constant Program_Binary_Type := 16#2#;",
                "Program_Binary_Type_Executable : constant Program_Binary_Type := 16#4#;"):
            with self.subTest(declaration=declaration):
                self.assertIn(declaration, ada)

    def test_separate_compilation(self):
        common = ["UInt", "access constant Device_ID", "access constant Interfaces.C.char", "UInt",
                  "access constant Program"]
        for name, result, expected in (
                ("clCompileProgram", "Int", ["Program", *common, "access Source_Char_Pointer", None, "System.Address"]),
                ("clLinkProgram", "Program", ["Context", *common, None, "System.Address", "access Int"])):
            ret, args = commands.lower(self.api, self.api.commands[name])
            self.assertEqual(ret.render(policy.TYPES), result)
            self.assertEqual([a.render(policy.TYPES) if not isinstance(a, tuple) else None for a in args], expected)
            self.assertEqual([a.render(policy.TYPES) for a in args[expected.index(None)]], ["Program", "System.Address"])
            self.assertEqual([m.owner for m in self.api.memberships["command", name] if m.action == "require"],
                             ["CL_VERSION_1_2"])

    def test_header_name_exception_scope(self):
        cmd = self.api.commands["clCompileProgram"]
        param = cmd.parameters[6]
        with self.assertRaisesRegex(Unsupported, "pointer-to-pointer"):
            commands.lower(self.api, replace(cmd, name="clOther"))
        for decl in (replace(param.type, const=False), replace(param.type, pointers=1), replace(param.type, base="void")):
            with self.assertRaisesRegex(Unsupported, "requires const char"):
                commands.lower(self.api, replace(cmd, parameters=(*cmd.parameters[:6], replace(param, type=decl),
                                                                  *cmd.parameters[7:])))

    def test_program_build_callback_and_nullable_inputs(self):
        cmd = self.api.commands["clBuildProgram"]
        result, args = commands.lower(self.api, cmd)
        self.assertEqual(result.render(policy.TYPES), "Int")
        self.assertEqual([a.render(policy.TYPES) for a in (*args[:4], args[5])],
                         ["Program", "UInt", "access constant Device_ID", "access constant Interfaces.C.char",
                          "System.Address"])
        self.assertEqual([a.render(policy.TYPES) for a in args[4]], ["Program", "System.Address"])
        ada, _, _ = emit.raw(self.api, self.pins)
        self.assertIn("type Program_Notify is access procedure\n     (Item      : Program;\n"
                      "      User_Data : System.Address)\n     with Convention => C;", ada)
        self.assertIn("Pfn_Notify  : Program_Notify;", ada)

    def test_program_information_and_signed_build_status(self):
        self.assertEqual(resolve(self.api, "cl_build_status"),
                         (Scalar(32, True, 4), ("int32_t", "cl_int", "cl_build_status")))
        for command, expected in (("clGetProgramInfo", ["Program", "Program_Info"]),
                                  ("clGetProgramBuildInfo", ["Program", "Device_ID", "Program_Build_Info"])):
            with self.subTest(command=command):
                _, args = commands.lower(self.api, self.api.commands[command])
                self.assertEqual([a.render(policy.TYPES) for a in args],
                                 [*expected, "Size_T", "System.Address", "access Size_T"])
        ada, _, _ = emit.raw(self.api, self.pins)
        for name, n in (("Success", 0), ("None", -1), ("Error", -2), ("In_Progress", -3)):
            self.assertIn(f"Build_{name} : constant Build_Status := {n};", ada)

    def test_named_kernel_imports(self):
        for name, result, formals in (
                ("clCreateKernel", "Kernel", ["Program", "access constant Interfaces.C.char", "access Int"]),
                ("clRetainKernel", "Int", ["Kernel"]), ("clReleaseKernel", "Int", ["Kernel"]),
                ("clGetKernelInfo", "Int", ["Kernel", "Kernel_Info", "Size_T", "System.Address", "access Size_T"]),
                ("clGetKernelWorkGroupInfo", "Int", ["Kernel", "Device_ID", "Kernel_Work_Group_Info",
                                                      "Size_T", "System.Address", "access Size_T"])):
            with self.subTest(name=name):
                actual, args = commands.lower(self.api, self.api.commands[name])
                self.assertEqual(actual.render(policy.TYPES), result)
                self.assertEqual([arg.render(policy.TYPES) for arg in args], formals)
                self.assertIn(name, policy.COMMANDS)
        for name in ("clCreateKernelsInProgram", "clCloneKernel"):
            self.assertNotIn(name, policy.COMMANDS)

    def test_set_kernel_arg_const_void(self):
        cmd = self.api.commands["clSetKernelArg"]
        result, args = commands.lower(self.api, cmd)
        self.assertEqual(result.render(policy.TYPES), "Int")
        self.assertEqual([a.render(policy.TYPES) for a in args],
                         ["Kernel", "UInt", "Size_T", "System.Address"])
        self.assertEqual((cmd.parameters[3].type.base, cmd.parameters[3].type.pointers), ("void", 1))
        self.assertTrue(args[3].const)

    def test_buffer_transfer_event_types(self):
        for direction in ("Read", "Write"):
            self.assertEqual(policy.CONSTANTS[f"CL_COMMAND_{direction.upper()}_BUFFER"],
                             (f"Command_{direction}_Buffer", "cl_command_type"))

    def test_ndrange_signature(self):
        cmd = self.api.commands["clEnqueueNDRangeKernel"]
        self.assertIn(cmd.name, policy.COMMANDS)
        result, args = commands.lower(self.api, cmd)
        self.assertEqual(result.render(policy.TYPES), "Int")
        self.assertEqual([a.render(policy.TYPES) for a in args],
                         ["Command_Queue", "Kernel", "UInt", *["access constant Size_T"] * 3,
                          "UInt", "access constant Event", "access Event"])
        self.assertEqual([p.name for p in cmd.parameters[2:]],
                         ["work_dim", "global_work_offset", "global_work_size", "local_work_size",
                          "num_events_in_wait_list", "event_wait_list", "event"])

    def test_event_signatures(self):
        for name, formals, lowered, version in (
            ("RetainEvent", ["event"], ["Event"], "1_0"),
            ("ReleaseEvent", ["event"], ["Event"], "1_0"),
            ("WaitForEvents", ["num_events", "event_list"], ["UInt", "access constant Event"], "1_0"),
            *((name, ["event", "param_name", "param_value_size", "param_value", "param_value_size_ret"],
               ["Event", selector, "Size_T", "System.Address", "access Size_T"], "1_0")
              for name, selector in (("GetEventInfo", "Event_Info"), ("GetEventProfilingInfo", "Profiling_Info"))),
            *(("Enqueue" + kind + "WithWaitList", ["command_queue", "num_events_in_wait_list", "event_wait_list", "event"],
               ["Command_Queue", "UInt", "access constant Event", "access Event"], "1_2")
              for kind in ("Marker", "Barrier")),
        ):
            with self.subTest(name=name):
                cmd = self.api.commands["cl" + name]
                self.assertIn(cmd.name, policy.COMMANDS)
                self.assertEqual([p.name for p in cmd.parameters], formals)
                self.assertIn(("suffix", "CL_API_SUFFIX__VERSION_" + version), cmd.annotations)
                result, args = commands.lower(self.api, cmd)
                self.assertEqual(result.render(policy.TYPES), "Int")
                self.assertEqual([a.render(policy.TYPES) for a in args], lowered)
        self.assertNotIn("CL_PROFILING_COMMAND_COMPLETE", policy.CONSTANTS)

    def test_kernel_argument_float_whitelist(self):
        ada, _, _ = emit.raw(self.api, self.pins)
        self.assertIn("type Float is new Interfaces.C.C_float;", ada)
        self.assertIn("type Double is new Interfaces.C.double;", ada)
        for name in ("float", "double", "cl_half", "cl_float2", "cl_double2"):
            self.assertNotIn(name, policy.TYPES)
        for name in ("float", "double"):
            with self.subTest(name=name), self.assertRaises(Unsupported):
                resolve(self.api, name)
        types = dict(self.api.types)
        types["cl_float"] = replace(types["cl_float"], alignment=8)
        with self.assertRaisesRegex(Unsupported, "unexpected floating-point typedef"):
            resolve(replace(self.api, types=types), "cl_float")

    def test_kernel_selector_types(self):
        for name in ("cl_kernel_info", "cl_kernel_work_group_info"):
            self.assertEqual(resolve(self.api, name),
                             (Scalar(32, False, 4), ("uint32_t", "cl_uint", name)))

    def test_malformed_queue_typedef(self):
        needle = b"<name>cl_queue_properties</name>;"
        self.assertIn(needle, self.data)
        self.assert_semantic_rejection(self.data.replace(needle, needle[:-1]), "cl_queue_properties: malformed typedef")

    def test_unsupported_modern_property_representation(self):
        cmd = self.api.commands["clCreateCommandQueueWithProperties"]
        param = cmd.parameters[2]
        pointer = replace(param.type, pointers=2)
        with self.assertRaisesRegex(Unsupported, "pointer-to-pointer"):
            commands.lower(self.api, replace(cmd, parameters=(*cmd.parameters[:2], replace(param, type=pointer),
                                                              cmd.parameters[3])))

    def test_queue_key_name_collision(self):
        with patch.dict(policy.PROPERTY_KEYS, {"CL_QUEUE_PROPERTIES": ("queue_properties_info", "cl_queue_properties")}):
            with self.assertRaisesRegex(RegistryError, "Ada identifier collision"):
                emit.raw(self.api, self.pins)

    def test_const_pointer_representations(self):
        _, args = commands.lower(self.api, self.api.commands["clCreateContext"])
        self.assertEqual([args[i].render(policy.TYPES) for i in (0, 2, 4, 5)],
                         ["access constant Context_Properties", "access constant Device_ID",
                          "System.Address", "access Int"])
        self.assertEqual([a.render(policy.TYPES) for a in args[3]],
                         ["access constant Interfaces.C.char", "System.Address", "Size_T", "System.Address"])

    def test_structured_callback(self):
        cmd = self.api.commands["clCreateContext"]
        sig = cmd.parameters[3].type.callback
        self.assertEqual((sig.result.base, sig.annotation), ("void", "CL_CALLBACK"))
        self.assertEqual([(p.name, p.type.base, p.type.const, p.type.pointers) for p in sig.parameters], [
            ("errinfo", "char", True, 1), ("private_info", "void", True, 1),
            ("cb", "size_t", False, 0), ("user_data", "void", False, 1),
        ])
        ada, _, _ = emit.raw(self.api, self.pins)
        self.assertEqual(ada.count("type Context_Notify is access procedure"), 1)
        self.assertEqual(ada.count("Pfn_Notify  : Context_Notify;"), 2)

    def test_callback_order_comes_from_registry(self):
        needle = b"const void* private_info, size_t cb, void* user_data"
        changed = self.data.replace(needle, b"size_t cb, const void* private_info, void* user_data")
        self.assertNotEqual(changed, self.data)
        api = registry.parse(changed, external_types=policy.EXTERNAL_TYPES)
        ada, _, _ = emit.raw(api, self.pins)
        callback = ada.split("type Context_Notify is access procedure", 1)[1].split("with Convention", 1)[0]
        self.assertLess(callback.index("Cb"), callback.index("Private_Info"))

    def test_unsupported_callback_signature(self):
        for old, new, diagnostic in (
            (b"void (CL_CALLBACK*", b"cl_int (CL_CALLBACK*", "requires a void prototype"),
            (b"void* user_data)", b"void** user_data)", "pointer-to-pointer"),
            (b"void* user_data)", b"void* user_data[])", "array declarator"),
            (b"size_t cb", b"const size_t cb", "const-qualified"),
        ):
            with self.subTest(new=new), self.assertRaisesRegex(Unsupported, diagnostic):
                artifacts(self.pins, self.data.replace(old, new))

    def test_callback_convention_checked(self):
        for annotation in (b"", b"BOGUS_CALL "):
            with self.subTest(annotation=annotation), self.assertRaisesRegex(Unsupported, "unqualified callback ABI"):
                artifacts(self.pins, self.data.replace(b"CL_CALLBACK*", annotation + b"*"))

    def test_callback_argument_dependency_and_malformed_argument(self):
        for new, message in ((b"unknown_t cb", "unknown dependency 'unknown_t'"),
                             (b"size_t cb,", "malformed callback argument"),
                             (b"size_t user_data", "duplicate callback argument")):
            with self.subTest(new=new):
                self.assert_semantic_rejection(self.data.replace(b"size_t cb", new), message)

    def test_shared_callback_requires_same_signature(self):
        changed = self.data.replace(b"size_t cb, void* user_data)", b"void* user_data, size_t cb)", 1)
        with self.assertRaisesRegex(RegistryError, "conflicting declarations for callback"):
            artifacts(self.pins, changed)

    def test_callback_and_formal_name_collisions(self):
        with patch.dict(policy.CALLBACKS, {key: "context" for key in policy.CALLBACKS}):
            with self.assertRaisesRegex(RegistryError, "Ada identifier collision"):
                emit.raw(self.api, self.pins)
        changed = self.data.replace(b"size_t cb", b"size_t context_notify")
        with self.assertRaisesRegex(RegistryError, "Ada identifier collision"):
            artifacts(self.pins, changed)

    def test_callback_only_type_dependency_requires_mapping(self):
        changed = self.data.replace(b"size_t cb", b"uint64_t cb")
        api = registry.parse(changed, external_types=policy.EXTERNAL_TYPES)
        with self.assertRaisesRegex(RegistryError, "clCreateContext: select Ada mappings for uint64_t"):
            emit.raw(api, self.pins)
    # OPENCL-015: buffer copy, fill, sub-buffer and rectangular commands.

    def test_buffer_command_signatures_and_membership(self):
        size, event = "Size_T", ["UInt", "access constant Event", "access Event"]
        rect = ["access constant Size_T"] * 3 + [size] * 4
        for name, formals, lowered, version in (
            ("clCreateSubBuffer", ["buffer", "flags", "buffer_create_type", "buffer_create_info", "errcode_ret"],
             ["Mem", "Mem_Flags", "Buffer_Create_Type", "System.Address", "access Int"], "1_1"),
            ("clEnqueueCopyBuffer", None, ["Command_Queue", "Mem", "Mem", size, size, size, *event], "1_0"),
            ("clEnqueueFillBuffer", None, ["Command_Queue", "Mem", "System.Address", size, size, size, *event], "1_2"),
            ("clEnqueueReadBufferRect", None, ["Command_Queue", "Mem", "Bool", *rect, "System.Address", *event], "1_1"),
            ("clEnqueueWriteBufferRect", None, ["Command_Queue", "Mem", "Bool", *rect, "System.Address", *event], "1_1"),
            ("clEnqueueCopyBufferRect", None, ["Command_Queue", "Mem", "Mem", *rect, *event], "1_1"),
        ):
            with self.subTest(name=name):
                cmd = self.api.commands[name]
                self.assertIn(name, policy.COMMANDS)
                if formals:
                    self.assertEqual([p.name for p in cmd.parameters], formals)
                self.assertIn(("suffix", "CL_API_SUFFIX__VERSION_" + version), cmd.annotations)
                self.assertEqual([m.owner for m in self.api.memberships["command", name]
                                  if m.kind == "feature" and m.action == "require"], ["CL_VERSION_" + version])
                result, args = commands.lower(self.api, cmd)
                self.assertEqual(result.render(policy.TYPES), "Mem" if name == "clCreateSubBuffer" else "Int")
                self.assertEqual([a.render(policy.TYPES) for a in args], lowered)

    def test_buffer_command_pointer_qualifiers(self):
        fill = self.api.commands["clEnqueueFillBuffer"].parameters
        self.assertEqual((fill[2].name, fill[2].type.base, fill[2].type.const), ("pattern", "void", True))
        for name, host_const in (("clEnqueueReadBufferRect", False), ("clEnqueueWriteBufferRect", True)):
            params = self.api.commands[name].parameters
            self.assertEqual([p.type.const for p in params[3:6]], [True] * 3)
            self.assertEqual(params[10].name, "ptr")
            self.assertEqual(params[10].type.const, host_const)

    def test_buffer_region_record(self):
        ada, emitted, _ = emit.raw(self.api, self.pins)
        self.assertEqual(emitted["type"]["cl_buffer_region"], "Buffer_Region")
        self.assertIn("   type Buffer_Region is record\n      Origin : Size_T;\n      Size   : Size_T;\n"
                      "   end record with Convention => C;", ada)
        self.assertIn("type Buffer_Create_Type is new Interfaces.Unsigned_32;", ada)
        self.assertRegex(ada, r"Buffer_Create_Type_Region : constant Buffer_Create_Type := (?:4640|16#1220#);")
        self.assertLess(ada.index("subtype Size_T is"), ada.index("type Buffer_Region is record"))

    def test_buffer_region_rejects_unqualified_members(self):
        types = dict(self.api.types)
        region = types["cl_buffer_region"]
        origin, size = region.fields
        for fields, label in (((size, origin), "reordered"), ((origin,), "missing"),
                              ((origin, replace(size, type=replace(size.type, base="cl_uint"))), "narrowed"),
                              ((origin, replace(size, type=replace(size.type, pointers=1))), "pointer"),
                              ((origin, replace(size, name="length")), "renamed")):
            types["cl_buffer_region"] = replace(region, fields=fields)
            with self.subTest(label=label), self.assertRaisesRegex(Unsupported, "unexpected native size_t record"):
                emit.raw(replace(self.api, types=types), self.pins)

    def test_buffer_region_is_not_a_command_declarator(self):
        cmd = self.api.commands["clCreateSubBuffer"]
        info = cmd.parameters[3]
        typed = replace(info, type=replace(info.type, base="cl_buffer_region"))
        with self.assertRaisesRegex(Unsupported, "record command declarator"):
            commands.lower(self.api, replace(cmd, parameters=(*cmd.parameters[:3], typed, cmd.parameters[4])))

    def test_buffer_constants_and_selectors(self):
        ada, emitted, _ = emit.raw(self.api, self.pins)
        for name, line in (("CL_MEM_COPY_OVERLAP", "Mem_Copy_Overlap : constant Int := -8;"),
                           ("CL_MEM_ASSOCIATED_MEMOBJECT", "Mem_Associated_Memobject : constant Mem_Info := 16#1107#;"),
                           ("CL_MEM_OFFSET", "Mem_Offset : constant Mem_Info := 16#1108#;"),
                           ("CL_DEVICE_MEM_BASE_ADDR_ALIGN",
                            "Device_Mem_Base_Addr_Align : constant Device_Info := 16#1019#;"),
                           ("CL_COMMAND_FILL_BUFFER", "Command_Fill_Buffer : constant Command_Type := 16#1207#;")):
            with self.subTest(name=name):
                self.assertIn(name, emitted["enum"])
                self.assertIn(line, ada)

    # OPENCL-016: buffer mapping.

    def test_map_command_signatures_and_membership(self):
        event = ["UInt", "access constant Event", "access Event"]
        for name, formals, result, lowered in (
            ("clEnqueueMapImage",
             ["command_queue", "image", "blocking_map", "map_flags", "origin", "region",
              "image_row_pitch", "image_slice_pitch", "num_events_in_wait_list", "event_wait_list",
              "event", "errcode_ret"], "System.Address",
             ["Command_Queue", "Mem", "Bool", "Map_Flags", "access constant Size_T",
              "access constant Size_T", "access Size_T", "access Size_T", *event, "access Int"]),
            ("clEnqueueMapBuffer",
             ["command_queue", "buffer", "blocking_map", "map_flags", "offset", "size",
              "num_events_in_wait_list", "event_wait_list", "event", "errcode_ret"],
             "System.Address",
             ["Command_Queue", "Mem", "Bool", "Map_Flags", "Size_T", "Size_T", *event, "access Int"]),
            ("clEnqueueUnmapMemObject",
             ["command_queue", "memobj", "mapped_ptr", "num_events_in_wait_list", "event_wait_list", "event"],
             "Int", ["Command_Queue", "Mem", "System.Address", *event]),
        ):
            with self.subTest(name=name):
                cmd = self.api.commands[name]
                self.assertEqual([p.name for p in cmd.parameters], formals)
                self.assertIn(("suffix", "CL_API_SUFFIX__VERSION_1_0"), cmd.annotations)
                self.assertEqual([m.owner for m in self.api.memberships["command", name]
                                  if m.kind == "feature" and m.action == "require"], ["CL_VERSION_1_0"])
                lowered_result, args = commands.lower(self.api, cmd)
                self.assertEqual(lowered_result.render(policy.TYPES), result)
                self.assertEqual([a.render(policy.TYPES) for a in args], lowered)
        ada, emitted, _ = emit.raw(self.api, self.pins)
        self.assertIn("      Flags                   : Map_Flags;\n", ada)
        self.assertIn("      Errcode_Ret             : access Int) return System.Address\n"
                      '     with Import, Convention => C, External_Name => "clEnqueueMapBuffer";', ada)
        self.assertIn("      Memory                  : Mem;\n      Mapped_Ptr              : System.Address;\n", ada)
        self.assertEqual(emitted["command"]["clEnqueueUnmapMemObject"], "Enqueue_Unmap_Mem_Object")

    def test_map_pointer_qualifiers(self):
        mapped = self.api.commands["clEnqueueMapBuffer"].result
        self.assertEqual((mapped.base, mapped.pointers, mapped.const), ("void", 1, False))
        unmap = self.api.commands["clEnqueueUnmapMemObject"].parameters[2]
        self.assertEqual((unmap.name, unmap.type.base, unmap.type.pointers, unmap.type.const),
                         ("mapped_ptr", "void", 1, False))
        errcode = self.api.commands["clEnqueueMapBuffer"].parameters[-1]
        self.assertEqual((errcode.type.base, errcode.type.pointers, errcode.type.const), ("cl_int", 1, False))

    def test_pointer_result_exception_is_narrow(self):
        cmd = self.api.commands["clEnqueueMapBuffer"]
        # Not selected: still rejected even with the exact void * form.
        with patch.object(policy, "POINTER_RESULTS", frozenset()), \
                self.assertRaisesRegex(Unsupported, "pointer result"):
            commands.lower(self.api, cmd)
        # Selected, but a qualified, typed, or double pointer result is rejected.
        for kwargs, diagnostic in (({"const": True}, "pointer result"),
                                   ({"base": "cl_int"}, "pointer result"),
                                   ({"pointers": 2}, "pointer-to-pointer")):
            with self.subTest(kwargs=kwargs), self.assertRaisesRegex(Unsupported, diagnostic):
                commands.lower(self.api, replace(cmd, result=replace(cmd.result, **kwargs)))
        self.assertEqual(policy.POINTER_RESULTS, {"clEnqueueMapBuffer", "clEnqueueMapImage"})
        with self.assertRaisesRegex(Unsupported, "pointer result"):
            commands.dependencies(self.api, replace(cmd, name="clOtherPointer"))
        with patch.object(policy, "POINTER_RESULTS", policy.POINTER_RESULTS | {"clOtherPointer"}), \
                self.assertRaisesRegex(RegistryError, "address result selected for an unselected command"):
            emit.raw(self.api, self.pins)

    def test_map_flags_and_constants(self):
        ada, emitted, _ = emit.raw(self.api, self.pins)
        self.assertEqual(emitted["type"]["cl_map_flags"], "Map_Flags")
        self.assertIn("   type Map_Flags is new Interfaces.Unsigned_64;", ada)
        for name, line in (("CL_MAP_READ", "Map_Read : constant Map_Flags := 16#1#;"),
                           ("CL_MAP_WRITE", "Map_Write : constant Map_Flags := 16#2#;"),
                           ("CL_MAP_WRITE_INVALIDATE_REGION",
                            "Map_Write_Invalidate_Region : constant Map_Flags := 16#4#;"),
                           ("CL_MEM_MAP_COUNT", "Mem_Map_Count : constant Mem_Info := 16#1104#;"),
                           ("CL_MAP_FAILURE", "Map_Failure : constant Int := -12;"),
                           ("CL_COMMAND_MAP_BUFFER", "Command_Map_Buffer : constant Command_Type := 16#11FB#;"),
                           ("CL_COMMAND_UNMAP_MEM_OBJECT",
                            "Command_Unmap_Mem_Object : constant Command_Type := 16#11FD#;")):
            with self.subTest(name=name):
                self.assertIn(name, emitted["enum"])
                self.assertIn(line, ada)
        # CL_MAP_WRITE_INVALIDATE_REGION is required by the 1.2 feature, not 1.0.
        self.assertEqual([m.owner for m in self.api.memberships["enum", "CL_MAP_WRITE_INVALIDATE_REGION"]
                          if m.kind == "feature" and m.action == "require"], ["CL_VERSION_1_2"])

    # OPENCL-017: image objects.

    def test_image_command_signatures_and_membership(self):
        event = ["UInt", "access constant Event", "access Event"]
        transfer = ["Command_Queue", "Mem", "Bool", "access constant Size_T", "access constant Size_T",
                    "Size_T", "Size_T", "System.Address", *event]
        for name, version, suffix, result, lowered in (
            ("clCreateImage", "1_2", "1_2", "Mem", ["Context", "Mem_Flags", "access constant Image_Format",
                                                  "access constant Image_Desc", "System.Address", "access Int"]),
            ("clCreateImage2D", "1_0", "1_1_DEPRECATED", "Mem",
             ["Context", "Mem_Flags", "access constant Image_Format", "Size_T", "Size_T", "Size_T",
              "System.Address", "access Int"]),
            ("clCreateImage3D", "1_0", "1_1_DEPRECATED", "Mem",
             ["Context", "Mem_Flags", "access constant Image_Format", *["Size_T"] * 5, "System.Address",
              "access Int"]),
            ("clGetSupportedImageFormats", "1_0", "1_0", "Int",
             ["Context", "Mem_Flags", "Mem_Object_Type", "UInt", "access Image_Format", "access UInt"]),
            ("clGetImageInfo", "1_0", "1_0", "Int",
             ["Mem", "Image_Info", "Size_T", "System.Address", "access Size_T"]),
            ("clEnqueueReadImage", "1_0", "1_0", "Int", transfer),
            ("clEnqueueWriteImage", "1_0", "1_0", "Int", transfer),
        ):
            with self.subTest(name=name):
                cmd = self.api.commands[name]
                self.assertIn(("suffix", "CL_API_SUFFIX__VERSION_" + suffix), cmd.annotations)
                self.assertEqual([m.owner for m in self.api.memberships["command", name]
                                  if m.kind == "feature" and m.action == "require"], ["CL_VERSION_" + version])
                lowered_result, args = commands.lower(self.api, cmd)
                self.assertEqual(lowered_result.render(policy.TYPES), result)
                self.assertEqual([a.render(policy.TYPES) for a in args], lowered)
        # Write sources are const void *; read destinations are writable.
        self.assertTrue(self.api.commands["clEnqueueWriteImage"].parameters[7].type.const)
        self.assertFalse(self.api.commands["clEnqueueReadImage"].parameters[7].type.const)
        ada, emitted, _ = emit.raw(self.api, self.pins)
        self.assertEqual(emitted["command"]["clCreateImage2D"], "Create_Image_2D")
        self.assertIn("     (On_Context  : Context;\n      Flags       : Mem_Flags;\n"
                      "      Format      : access constant Image_Format;\n"
                      "      Descriptor  : access constant Image_Desc;\n", ada)

    def test_image_records_match_reviewed_shapes(self):
        ada, emitted, _ = emit.raw(self.api, self.pins)
        self.assertEqual((emitted["type"]["cl_image_format"], emitted["type"]["cl_image_desc"]),
                         ("Image_Format", "Image_Desc"))
        self.assertIn("   type Image_Format is record\n      Image_Channel_Order     : Channel_Order;\n"
                      "      Image_Channel_Data_Type : Channel_Type;\n   end record with Convention => C;", ada)
        self.assertIn("   type Image_Desc is record\n      Image_Type        : Mem_Object_Type;\n"
                      + "".join(f"      {f:<17} : Size_T;\n" for f in ("Image_Width", "Image_Height", "Image_Depth",
                                                                     "Image_Array_Size", "Image_Row_Pitch",
                                                                     "Image_Slice_Pitch"))
                      + "      Num_Mip_Levels    : UInt;\n      Num_Samples       : UInt;\n"
                      "      Mem_Object        : Mem;\n   end record;\n", ada)
        # The handle member's full view is private, so the C convention is
        # given there, after the handle's completion (an aspect would freeze it).
        private = ada[ada.index("\nprivate\n"):]
        self.assertIn("   pragma Convention (C, Image_Desc);\nend OpenCL.Raw;", private)
        self.assertLess(private.index("type Mem is new System.Address;"),
                        private.index("pragma Convention (C, Image_Desc);"))
        for scalar in ("Channel_Order", "Channel_Type", "Image_Info"):
            self.assertIn(f"   type {scalar} is new Interfaces.Unsigned_32;", ada)
        # Element types are declared before the records that use them.
        self.assertLess(ada.index("type Channel_Type is"), ada.index("type Image_Format is record"))
        self.assertLess(ada.index("type Mem is private"), ada.index("type Image_Desc is record"))
        # The registry spelling of the union is the reviewed one, and is last.
        desc = self.api.types["cl_image_desc"]
        self.assertEqual((desc.raw_members, desc.raw_positions),
                         (("union { cl_mem buffer; cl_mem mem_object; }",), (9,)))

    def test_image_records_fail_closed(self):
        types = dict(self.api.types)
        desc, fmt = types["cl_image_desc"], types["cl_image_format"]
        width, height = desc.fields[1], desc.fields[2]
        swapped = (desc.fields[0], height, width, *desc.fields[3:])
        narrowed = (desc.fields[0], replace(width, type=replace(width.type, base="cl_uint")), *desc.fields[2:])
        for record, change, diagnostic in (
            (desc, {"fields": swapped}, "unexpected record members"),
            (desc, {"fields": narrowed}, "unexpected record members"),
            (desc, {"fields": desc.fields[:-1]}, "unexpected record members"),
            (desc, {"raw_members": ()}, "unexpected union member"),
            (desc, {"raw_members": ("union { cl_mem buffer; cl_uint mem_object; }",)}, "unexpected union member"),
            (desc, {"raw_positions": (0,)}, "unexpected union member or position"),
            (fmt, {"fields": fmt.fields[::-1]}, "unexpected record members"),
            (fmt, {"raw_members": ("union { cl_uint x; }",), "raw_positions": (2,)}, "unexpected unnamed"),
        ):
            types[record.name] = replace(record, **change)
            with self.subTest(change=change), self.assertRaisesRegex(Unsupported, diagnostic):
                emit.raw(replace(self.api, types=types), self.pins)
            types[record.name] = record
        # A narrowed channel scalar typedef is also rejected (only 32/64-bit).
        types["cl_channel_order"] = replace(types["cl_channel_order"], target="cl_ushort")
        with self.assertRaisesRegex(Unsupported, "unqualified fixed-width member"):
            resolve(replace(self.api, types=types), "cl_image_format")

    def test_image_records_are_pointer_only_declarators(self):
        cmd = self.api.commands["clCreateImage"]
        fmt = cmd.parameters[2]
        by_value = replace(fmt, type=replace(fmt.type, pointers=0, const=False))
        with self.assertRaisesRegex(Unsupported, "record command declarator"):
            commands.lower(self.api, replace(cmd, parameters=(*cmd.parameters[:2], by_value, *cmd.parameters[3:])))
        # A by-value record result, and (by the general rule) a record pointer result.
        for pointers, diagnostic in ((0, "record command declarator"), (1, "pointer result")):
            with self.subTest(pointers=pointers), self.assertRaisesRegex(Unsupported, diagnostic):
                commands.lower(self.api, replace(cmd, result=replace(fmt.type, pointers=pointers, const=False)))

    def test_image_constants(self):
        ada, emitted, _ = emit.raw(self.api, self.pins)
        for name, line, owner in (
            ("CL_RGBA", "Order_RGBA : constant Channel_Order := 16#10B5#;", "CL_VERSION_1_0"),
            ("CL_Rx", "Order_Rx : constant Channel_Order := 16#10BA#;", "CL_VERSION_1_1"),
            ("CL_UNORM_INT8", "Unorm_Int8 : constant Channel_Type := 16#10D2#;", "CL_VERSION_1_0"),
            ("CL_FLOAT", "Float_Channel : constant Channel_Type := 16#10DE#;", "CL_VERSION_1_0"),
            ("CL_MEM_OBJECT_IMAGE2D", "Mem_Object_Image2D : constant Mem_Object_Type := 16#10F1#;", "CL_VERSION_1_0"),
            ("CL_MEM_OBJECT_IMAGE1D_BUFFER", "Mem_Object_Image1D_Buffer : constant Mem_Object_Type := 16#10F6#;",
             "CL_VERSION_1_2"),
            ("CL_IMAGE_FORMAT", "Image_Format_Info : constant Image_Info := 16#1110#;", "CL_VERSION_1_0"),
            ("CL_COMMAND_MAP_IMAGE", "Command_Map_Image : constant Command_Type := 16#11FC#;", "CL_VERSION_1_0"),
            ("CL_IMAGE_ELEMENT_SIZE", "Image_Element_Size : constant Image_Info := 16#1111#;", "CL_VERSION_1_0"),
            ("CL_DEVICE_IMAGE_SUPPORT", "Device_Image_Support : constant Device_Info := 16#1016#;", "CL_VERSION_1_0"),
            ("CL_DEVICE_IMAGE2D_MAX_WIDTH", "Device_Image2D_Max_Width : constant Device_Info := 16#1011#;",
             "CL_VERSION_1_0"),
            ("CL_IMAGE_FORMAT_NOT_SUPPORTED", "Image_Format_Not_Supported : constant Int := -10;", "CL_VERSION_1_0"),
            ("CL_INVALID_IMAGE_DESCRIPTOR", "Invalid_Image_Descriptor : constant Int := -65;", "CL_VERSION_1_2"),
        ):
            with self.subTest(name=name):
                self.assertIn(name, emitted["enum"])
                self.assertIn(line, ada)
                self.assertEqual([m.owner for m in self.api.memberships["enum", name]
                                  if m.kind == "feature" and m.action == "require"], [owner])
        # No OpenCL 2.x image constant is selected.
        for name in ("CL_sRGBA", "CL_DEPTH", "CL_ABGR", "CL_UNORM_INT_101010_2"):
            self.assertNotIn(name, emitted["enum"])
        self.assertEqual(emitted["command"]["clEnqueueMapImage"], "Enqueue_Map_Image")

    # OPENCL-018: image copy, fill and buffer/image transfers.

    def test_image_operation_signatures_and_membership(self):
        event = ["UInt", "access constant Event", "access Event"]
        geometry = "access constant Size_T"
        for name, version, lowered in (
            ("clEnqueueCopyImage", "1_0", ["Command_Queue", "Mem", "Mem", geometry, geometry, geometry, *event]),
            ("clEnqueueCopyImageToBuffer", "1_0",
             ["Command_Queue", "Mem", "Mem", geometry, geometry, "Size_T", *event]),
            ("clEnqueueCopyBufferToImage", "1_0",
             ["Command_Queue", "Mem", "Mem", "Size_T", geometry, geometry, *event]),
            ("clEnqueueFillImage", "1_2",
             ["Command_Queue", "Mem", "System.Address", geometry, geometry, *event]),
        ):
            with self.subTest(name=name):
                cmd = self.api.commands[name]
                self.assertIn(("suffix", "CL_API_SUFFIX__VERSION_" + version), cmd.annotations)
                self.assertEqual([m.owner for m in self.api.memberships["command", name]
                                  if m.kind == "feature" and m.action == "require"], ["CL_VERSION_" + version])
                result, args = commands.lower(self.api, cmd)
                self.assertEqual(result.render(policy.TYPES), "Int")
                self.assertEqual([a.render(policy.TYPES) for a in args], lowered)
        # The fill color is read-only, untyped storage.
        self.assertTrue(self.api.commands["clEnqueueFillImage"].parameters[2].type.const)
        ada, emitted, _ = emit.raw(self.api, self.pins)
        self.assertEqual(emitted["command"]["clEnqueueCopyImageToBuffer"], "Enqueue_Copy_Image_To_Buffer")
        self.assertIn("      Src_Image               : Mem;\n      Dst_Image               : Mem;\n", ada)
        self.assertIn("      Fill_Color              : System.Address;\n", ada)

    # OPENCL-019: sampler objects.

    def test_sampler_command_signatures_and_membership(self):
        for name, result, lowered in (
            ("clCreateSampler", "Sampler", ["Context", "Bool", "Addressing_Mode", "Filter_Mode", "access Int"]),
            ("clRetainSampler", "Int", ["Sampler"]),
            ("clReleaseSampler", "Int", ["Sampler"]),
            ("clGetSamplerInfo", "Int",
             ["Sampler", "Sampler_Info", "Size_T", "System.Address", "access Size_T"]),
        ):
            with self.subTest(name=name):
                self.assertEqual([m.owner for m in self.api.memberships["command", name]
                                  if m.kind == "feature" and m.action == "require"], ["CL_VERSION_1_0"])
                lowered_result, args = commands.lower(self.api, self.api.commands[name])
                self.assertEqual(lowered_result.render(policy.TYPES), result)
                self.assertEqual([a.render(policy.TYPES) for a in args], lowered)
        # Deprecated in 2.0, which is not removal from the 1.x feature.
        self.assertIn("DEPRECATED", str(self.api.commands["clCreateSampler"].annotations))
        ada, emitted, _ = emit.raw(self.api, self.pins)
        self.assertEqual(emitted["command"]["clCreateSampler"], "Create_Sampler")
        self.assertNotIn("clCreateSamplerWithProperties", emitted["command"])
        self.assertIn("   type Sampler is private;\n", ada)
        self.assertIn("   Null_Sampler : constant Sampler;\n", ada)
        self.assertIn("      Addressing        : Addressing_Mode;\n      Filtering         : Filter_Mode;\n", ada)

    def test_sampler_constants_and_provenance(self):
        ada, emitted, _ = emit.raw(self.api, self.pins)
        expected = {
            "CL_ADDRESS_NONE": ("Address_None", "Addressing_Mode", "16#1130#", "1_0"),
            "CL_ADDRESS_CLAMP_TO_EDGE": ("Address_Clamp_To_Edge", "Addressing_Mode", "16#1131#", "1_0"),
            "CL_ADDRESS_CLAMP": ("Address_Clamp", "Addressing_Mode", "16#1132#", "1_0"),
            "CL_ADDRESS_REPEAT": ("Address_Repeat", "Addressing_Mode", "16#1133#", "1_0"),
            "CL_ADDRESS_MIRRORED_REPEAT": ("Address_Mirrored_Repeat", "Addressing_Mode", "16#1134#", "1_1"),
            "CL_FILTER_NEAREST": ("Filter_Nearest", "Filter_Mode", "16#1140#", "1_0"),
            "CL_FILTER_LINEAR": ("Filter_Linear", "Filter_Mode", "16#1141#", "1_0"),
            "CL_SAMPLER_REFERENCE_COUNT": ("Sampler_Reference_Count", "Sampler_Info", "16#1150#", "1_0"),
            "CL_SAMPLER_CONTEXT": ("Sampler_Context", "Sampler_Info", "16#1151#", "1_0"),
            "CL_SAMPLER_NORMALIZED_COORDS": ("Sampler_Normalized_Coords", "Sampler_Info", "16#1152#", "1_0"),
            "CL_SAMPLER_ADDRESSING_MODE": ("Sampler_Addressing_Mode", "Sampler_Info", "16#1153#", "1_0"),
            "CL_SAMPLER_FILTER_MODE": ("Sampler_Filter_Mode", "Sampler_Info", "16#1154#", "1_0"),
            "CL_INVALID_SAMPLER": ("Invalid_Sampler", "Int", "-41", "1_0"),
        }
        for name, (spelling, kind, value, version) in expected.items():
            with self.subTest(name=name):
                self.assertIn(name, emitted["enum"])
                self.assertIn(f"{spelling} : constant {kind} := {value};", ada)
                self.assertEqual([m.owner for m in self.api.memberships["enum", name]
                                  if m.kind == "feature" and m.action == "require"], ["CL_VERSION_" + version])
        # No 2.x creation property or mipmap selector.
        for name in ("CL_SAMPLER_MIP_FILTER_MODE", "CL_SAMPLER_LOD_MIN", "CL_SAMPLER_PROPERTIES",
                     "CL_DEVICE_MAX_SAMPLERS"):
            self.assertNotIn(name, emitted["enum"])

    # OPENCL-020: application-controlled user events.

    def test_user_event_command_signatures_and_membership(self):
        for name, result, lowered in (
            ("clCreateUserEvent", "Event", ["Context", "access Int"]),
            ("clSetUserEventStatus", "Int", ["Event", "Int"]),
        ):
            with self.subTest(name=name):
                cmd = self.api.commands[name]
                self.assertIn(("suffix", "CL_API_SUFFIX__VERSION_1_1"), cmd.annotations)
                self.assertEqual([m.owner for m in self.api.memberships["command", name]
                                  if m.kind == "feature" and m.action == "require"], ["CL_VERSION_1_1"])
                lowered_result, args = commands.lower(self.api, cmd)
                self.assertEqual(lowered_result.render(policy.TYPES), result)
                self.assertEqual([a.render(policy.TYPES) for a in args], lowered)
        ada, emitted, _ = emit.raw(self.api, self.pins)
        self.assertEqual(emitted["command"]["clCreateUserEvent"], "Create_User_Event")
        self.assertEqual(emitted["command"]["clSetUserEventStatus"], "Set_User_Event_Status")
        self.assertIn("     (On_Context  : Context;\n      Errcode_Ret : access Int) return Event\n", ada)
        self.assertIn("      Execution_Status : Int) return Int\n", ada)

    def test_user_event_command_type_constant(self):
        ada, emitted, _ = emit.raw(self.api, self.pins)
        self.assertIn("CL_COMMAND_USER", emitted["enum"])
        self.assertIn("Command_User : constant Command_Type := 16#1204#;", ada)
        self.assertEqual([m.owner for m in self.api.memberships["enum", "CL_COMMAND_USER"]
                          if m.kind == "feature" and m.action == "require"], ["CL_VERSION_1_1"])
        # Event callbacks remain outside the selection.
        self.assertNotIn("clSetEventCallback", emitted["command"])

    # OPENCL-021: device partitioning.

    def test_partition_command_signatures_and_membership(self):
        for name, lowered in (
            ("clCreateSubDevices", ["Device_ID", "access constant Device_Partition_Property", "UInt",
                                    "access Device_ID", "access UInt"]),
            ("clRetainDevice", ["Device_ID"]), ("clReleaseDevice", ["Device_ID"]),
        ):
            with self.subTest(name=name):
                cmd = self.api.commands[name]
                self.assertIn(("suffix", "CL_API_SUFFIX__VERSION_1_2"), cmd.annotations)
                self.assertEqual([m.owner for m in self.api.memberships["command", name]
                                  if m.kind == "feature" and m.action == "require"], ["CL_VERSION_1_2"])
                result, args = commands.lower(self.api, cmd)
                self.assertEqual(result.render(policy.TYPES), "Int")
                self.assertEqual([a.render(policy.TYPES) for a in args], lowered)
        ada, emitted, _ = emit.raw(self.api, self.pins)
        self.assertEqual([emitted["command"][n] for n in ("clCreateSubDevices", "clRetainDevice", "clReleaseDevice")],
                         ["Create_Sub_Devices", "Retain_Device", "Release_Device"])
        self.assertIn('External_Name => "clCreateSubDevices"', ada)
        self.assertNotIn("clCreateSubDevicesEXT", emitted["command"])

    def test_partition_word_is_signed_pointer_width_and_affinity_is_unsigned_64(self):
        self.assertEqual(resolve(self.api, "cl_device_partition_property"),
                         (NativeInteger("Interfaces.C.ptrdiff_t", signed_pointer=True),
                          ("intptr_t", "cl_device_partition_property")))
        self.assertEqual(resolve(self.api, "cl_device_affinity_domain"),
                         (Scalar(64, False, 8),
                          ("uint64_t", "cl_ulong", "cl_bitfield", "cl_device_affinity_domain")))
        ada, _, _ = emit.raw(self.api, self.pins)
        self.assertIn("type Device_Partition_Property is new Intptr_T;", ada)
        self.assertIn("type Device_Affinity_Domain is new Interfaces.Unsigned_64;", ada)

    def test_partition_constants_and_membership(self):
        ada, emitted, _ = emit.raw(self.api, self.pins)
        expected = {
            "Device_Info": {"CL_DEVICE_PARENT_DEVICE": 0x1042, "CL_DEVICE_PARTITION_MAX_SUB_DEVICES": 0x1043,
                            "CL_DEVICE_PARTITION_PROPERTIES": 0x1044, "CL_DEVICE_PARTITION_AFFINITY_DOMAIN": 0x1045,
                            "CL_DEVICE_PARTITION_TYPE": 0x1046, "CL_DEVICE_REFERENCE_COUNT": 0x1047},
            "Device_Partition_Property": {
                "CL_DEVICE_PARTITION_EQUALLY": 0x1086, "CL_DEVICE_PARTITION_BY_COUNTS": 0x1087,
                "CL_DEVICE_PARTITION_BY_COUNTS_LIST_END": 0, "CL_DEVICE_PARTITION_BY_AFFINITY_DOMAIN": 0x1088},
            "Device_Affinity_Domain": {
                f"CL_DEVICE_AFFINITY_DOMAIN_{n}": 1 << bit for bit, n in enumerate(
                    ("NUMA", "L4_CACHE", "L3_CACHE", "L2_CACHE", "L1_CACHE", "NEXT_PARTITIONABLE"))},
            "Int": {"CL_DEVICE_PARTITION_FAILED": -18, "CL_INVALID_DEVICE_PARTITION_COUNT": -68},
        }
        for ada_type, values in expected.items():
            for name, value in values.items():
                with self.subTest(name=name):
                    self.assertEqual(evaluate(self.api.constants[name], self.api.constants)[0], value)
                    self.assertIn(f"{emitted['enum'][name]} : constant {ada_type} := ", ada)
                    self.assertIn("CL_VERSION_1_2", [m.owner for m in self.api.memberships["enum", name]])

    def test_image_operation_constants(self):
        ada, emitted, _ = emit.raw(self.api, self.pins)
        for name, line, owner in (
            ("CL_IMAGE_FORMAT_MISMATCH", "Image_Format_Mismatch : constant Int := -9;", "CL_VERSION_1_0"),
            ("CL_COMMAND_COPY_IMAGE", "Command_Copy_Image : constant Command_Type := 16#11F8#;", "CL_VERSION_1_0"),
            ("CL_COMMAND_COPY_IMAGE_TO_BUFFER",
             "Command_Copy_Image_To_Buffer : constant Command_Type := 16#11F9#;", "CL_VERSION_1_0"),
            ("CL_COMMAND_COPY_BUFFER_TO_IMAGE",
             "Command_Copy_Buffer_To_Image : constant Command_Type := 16#11FA#;", "CL_VERSION_1_0"),
            ("CL_COMMAND_FILL_IMAGE", "Command_Fill_Image : constant Command_Type := 16#1208#;", "CL_VERSION_1_2"),
        ):
            with self.subTest(name=name):
                self.assertIn(name, emitted["enum"])
                self.assertIn(line, ada)
                self.assertEqual([m.owner for m in self.api.memberships["enum", name]
                                  if m.kind == "feature" and m.action == "require"], [owner])
