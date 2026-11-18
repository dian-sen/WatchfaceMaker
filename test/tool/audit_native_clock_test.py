import importlib.util
from pathlib import Path
import struct
import unittest

SCRIPT = Path(__file__).resolve().parents[2] / 'tool/audit_native_clock.py'
spec = importlib.util.spec_from_file_location('audit_native_clock', SCRIPT)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


def fixture():
    raw = bytearray(512)
    raw[:4] = bytes.fromhex('5aa53412')
    def u16(p, v): struct.pack_into('<H', raw, p, v)
    def u32(p, v): struct.pack_into('<I', raw, p, v)
    u16(0x1c, 1)
    u16(0x1e, 1)
    for delta in module.SECTIONS.values():
        u32(0xa8 + delta + 4, 256)
    for kind, table in [(0, 256), (3, 272), (7, 288)]:
        delta = module.SECTIONS[kind]
        u32(0xa8 + delta, 1)
        u32(0xa8 + delta + 4, table)
    def definition(table, ident, kind, offset, length):
        u16(table, ident)
        raw[table + 3] = kind
        u32(table + 8, offset)
        u32(table + 12, length)
    definition(256, 70, 0, 320, 16)
    definition(272, 42, 3, 384, 12)
    definition(288, 99, 7, 352, 20)
    raw[320] = 99
    raw[323] = 7
    u16(324, 20)
    u16(326, 40)
    raw[352:356] = bytes.fromhex('08110215')
    raw[360] = 42
    raw[363] = 3
    raw[385] = 10
    u16(388, 1)
    u16(390, 1)
    return raw


class ClockAuditTest(unittest.TestCase):
    def test_sparse_definition_ids_are_not_slots(self):
        report = module.audit(fixture())
        widget = report['faces'][0]['clockWidgets'][0]
        self.assertEqual(widget['widgetId'], 99)
        self.assertEqual(widget['listId'], 42)
        self.assertTrue(widget['listDefinedInFace'])
        self.assertEqual(widget['source'], '0811')
        self.assertEqual(widget['alignmentBits'], 1)
        self.assertFalse(report['deviceValidated'])

    def test_out_of_bounds_definition_rejected(self):
        raw = fixture()
        struct.pack_into('<I', raw, 256 + 8, len(raw))
        with self.assertRaisesRegex(ValueError, 'Range outside'):
            module.audit(raw)

    def test_duplicate_ids_rejected(self):
        raw = fixture()
        struct.pack_into('<I', raw, 0xa8 + 0x08, 2)
        raw[272:288] = raw[256:272]
        with self.assertRaisesRegex(ValueError, 'duplicate ID'):
            module.audit(raw)

    def test_invalid_magic_and_face_count_rejected(self):
        with self.assertRaises(ValueError):
            module.audit(bytes(512))
        raw = fixture()
        struct.pack_into('<H', raw, 0x1c, 65535)
        with self.assertRaisesRegex(ValueError, 'Face count'):
            module.audit(raw)


if __name__ == '__main__':
    unittest.main()
