import importlib.util
from pathlib import Path
import struct
import unittest

SCRIPT=Path(__file__).resolve().parents[2]/'tool/audit_n67_runtime.py'
spec=importlib.util.spec_from_file_location('audit_n67_runtime',SCRIPT)
module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module)

def minimal_runtime():
    b=bytearray(0x148+5*16)
    b[:4]=bytes.fromhex('5aa53412');b[4:7]=bytes.fromhex('000001')
    struct.pack_into('<I',b,0x10,0x800);struct.pack_into('<H',b,0x1c,1);struct.pack_into('<H',b,0x1e,1)
    struct.pack_into('<I',b,0x20,len(b));b[0x28:0x34]=b'120917344232'
    b[0x68:0x6c]=bytes([255,255,255,255]);struct.pack_into('<I',b,0x74,len(b)-8);struct.pack_into('<I',b,0x78,8);b.extend(b'\0'*8)
    face=0xa8;struct.pack_into('<I',b,face,0x80000000)
    struct.pack_into('<I',b,face+8,1);struct.pack_into('<I',b,face+12,0x148)
    table=0x148;struct.pack_into('<H',b,table,7);b[table+3]=0;struct.pack_into('<I',b,table+8,table+16);struct.pack_into('<I',b,table+12,16)
    struct.pack_into('<I',b,face+0x40,1);struct.pack_into('<I',b,face+0x44,table+16)
    wt=table+16;struct.pack_into('<H',b,wt,4);b[wt+3]=7;struct.pack_into('<I',b,wt+12,20)
    p=table+32;b[p:p+2]=bytes.fromhex('0811');b[p+2]=2;b[p+3]=0x15
    return b

class AuditN67RuntimeTests(unittest.TestCase):
 def test_twelve_digit_id_version_and_name_record_extent_are_reported(self):
  b=minimal_runtime();r=module.audit(b)
  self.assertEqual(r['id'],'120917344232');self.assertEqual(r['versionBytes'],'000001')
  self.assertEqual(r['nameRecord']['length'],8);self.assertTrue(r['namedFacesInferred'])
  self.assertFalse(r['deviceValidated'])
 def test_partial_name_sentinel_must_not_dereference_arbitrary_pointer(self):
  b=minimal_runtime();b[0x6b]=0xfe;struct.pack_into('<I',b,0x74,0xffffffff)
  r=module.audit(b);self.assertIsNone(r['nameRecord'])
 def test_duplicate_definitions_and_out_of_range_table_rejected(self):
  b=minimal_runtime();struct.pack_into('<I',b,0xa8+0x40,2)
  b[0x168:0x178]=b[0x158:0x168]
  with self.assertRaisesRegex(ValueError,'duplicate definition ID'):module.audit(b)
  b=minimal_runtime();struct.pack_into('<I',b,0xa8+12,len(b))
  with self.assertRaisesRegex(ValueError,'range outside'):module.audit(b)
 def test_invalid_header_face_budget_and_truncated_tables_rejected(self):
  with self.assertRaises(ValueError):module.audit(bytes(0x148))
  b=minimal_runtime();struct.pack_into('<H',b,0x1c,33)
  with self.assertRaisesRegex(ValueError,'face count'):module.audit(b)
  b=minimal_runtime();struct.pack_into('<I',b,0xa8+8,0xffffffff)
  with self.assertRaisesRegex(ValueError,'definition count'):module.audit(b)
 def test_restricted_fixture_id_is_reported_without_install_certification(self):
  b=minimal_runtime();r=module.audit(b)
  self.assertFalse(r['deviceValidated']);self.assertEqual(r['id'],'120917344232')
  self.assertTrue(r['id'].startswith('1209'))

if __name__=='__main__':unittest.main()
