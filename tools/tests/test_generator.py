# SPDX-License-Identifier: Apache-2.0

from dataclasses import replace
from pathlib import Path
import unittest

from generate_bindings import artifacts
from generator import commands, policy, provenance, registry
from generator.ada_types import Scalar, resolve
from generator.constants import evaluate, literal
from generator.dependencies import order
from generator.model import Constant, RegistryError, Unsupported
from generator.names import Namespace, normalize

ROOT = Path(__file__).resolve().parents[2]
FIXTURE = b"""<registry>
  <types>
    <type category="basetype" name="int32_t"/>
    <type category="basetype" name="uint64_t"/>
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
        self.assertEqual((len(self.api.types), len(self.api.constants), len(self.api.commands)), (7, 6, 3))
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
        self.assertEqual(resolve(self.api, "cl_device_type")[1],
                         ("uint64_t", "cl_ulong", "cl_bitfield", "cl_device_type"))
        membership, = self.api.memberships["enum", "CL_PLATFORM_NOT_FOUND_KHR"]
        self.assertEqual(membership.owner, "cl_khr_icd")

    def test_deterministic_emission(self):
        self.assertEqual(artifacts(self.pins, self.data), artifacts(self.pins, self.data))

    def test_duplicate_c_handle_mapping_rejected(self):
        from generator.emit import raw

        types = dict(self.api.types)
        types["cl_device_id"] = replace(types["cl_device_id"], target=types["cl_platform_id"].target)
        with self.assertRaisesRegex(RegistryError, "distinct C struct tags"):
            raw(replace(self.api, types=types), self.pins)