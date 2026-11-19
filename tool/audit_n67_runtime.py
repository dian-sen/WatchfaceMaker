"""Bounded, read-only n67/Vela runtime structure audit.

Never rewrites an input, decodes arbitrary scripts, or claims firmware support.
Output contains hashes and structural metadata, not raw image bytes.
"""
import argparse, hashlib, json, re, struct
from pathlib import Path

MAX_BYTES = 8 * 1024 * 1024
SECTIONS = {0: 0x08, 2: 0x18, 3: 0x20, 7: 0x40, 9: 0x50}

def audit(data):
    if len(data) < 0x148 or len(data) > MAX_BYTES or data[:4] != bytes.fromhex('5aa53412'):
        raise ValueError('unsupported magic, size, or truncated header')
    def u16(o):
        if o < 0 or o + 2 > len(data): raise ValueError('u16 out of range')
        return struct.unpack_from('<H', data, o)[0]
    def i16(o):
        if o < 0 or o + 2 > len(data): raise ValueError('i16 out of range')
        return struct.unpack_from('<h', data, o)[0]
    def u32(o):
        if o < 0 or o + 4 > len(data): raise ValueError('u32 out of range')
        return struct.unpack_from('<I', data, o)[0]
    def bounded(o, n):
        if o < 0 or n < 0 or o > len(data) or n > len(data) - o:
            raise ValueError(f'range outside input: {o}+{n}')
    def ref(o):
        bounded(o, 4)
        return int.from_bytes(data[o:o+3], 'little'), data[o+3]
    def text(raw):
        raw = raw.split(b'\0', 1)[0]
        try: return raw.decode('utf-8', errors='strict')
        except UnicodeDecodeError: return None
    face_count, style_count = u16(0x1c), u16(0x1e)
    if not 1 <= face_count <= 32: raise ValueError('face count outside budget')
    first_type0 = u32(0xa8 + 0x0c)
    named = first_type0 >= 0xa8 + 0x58 + 0x48
    stride = 0xa0 if named else 0x58
    bounded(0xa8, face_count * stride)
    top_id = text(data[0x28:0x28+16])
    inline_name = text(data[0x68:0x68+60])
    name_ptr, name_len = u32(0x74), u32(0x78)
    name_record = None
    if data[0x68:0x6c] == bytes([255, 255, 255, 255]) and (name_ptr or name_len):
        bounded(name_ptr, name_len)
        name_record = {'offset': name_ptr, 'length': name_len,
                       'sha256': hashlib.sha256(data[name_ptr:name_ptr+name_len]).hexdigest(),
                       'utf8_strings': [x for x in re.split(r'\x00+', data[name_ptr:name_ptr+name_len].decode('utf-8', 'ignore')) if x and any(c.isalpha() for c in x)]}
    faces = []
    for fi in range(face_count):
        base = 0xa8 + fi * stride
        face_name = text(data[base+0x58:base+0x98]) if named else None
        tail = data[base+0x98:base+0xa0] if named else b''
        sections, defs = {}, {}
        for kind, delta in SECTIONS.items():
            count, table = u32(base + delta), u32(base + delta + 4)
            if count > 512: raise ValueError('definition count outside budget')
            bounded(table, count * 16)
            sections[str(kind)] = {'count': count, 'offset': table}
            for slot in range(count):
                at = table + slot * 16
                ident, typ = u16(at), data[at+3]
                off, length = u32(at+8), u32(at+12)
                if typ != kind: raise ValueError('definition type mismatch')
                if (kind, ident) in defs: raise ValueError('duplicate definition ID')
                bounded(off, length)
                defs[kind, ident] = {'slot': slot, 'offset': off, 'length': length}
        images = []
        for (kind, ident), d in defs.items():
            if kind not in (2, 3): continue
            off, length = d['offset'], d['length']
            if length < 12: raise ValueError('truncated image definition')
            sign, flags, mode = data[off], data[off+1], data[off+2]
            declared = u32(off+8)
            table_bytes = flags * 4 if kind == 3 and mode in (4, 8) else 0
            convention = 'single-or-raw'
            if kind == 3 and table_bytes:
                if length == 12 + declared: convention = 'includesTable'
                elif length == 12 + table_bytes + declared: convention = 'excludesTable'
                else: convention = 'unrecognized'
            images.append({'type': kind, 'id': ident, 'slot': d['slot'], 'offset': off, 'length': length, 'sign': sign, 'flagsOrCount': flags, 'mode': mode, 'width': u16(off+4), 'height': u16(off+6), 'declaredLength': declared, 'lengthConvention': convention})
        clocks = []
        for (kind, ident), d in defs.items():
            if kind != 0 or d['length'] < 8: continue
            widget_id, widget_type = ref(d['offset'])
            if widget_type != 7 or (widget_type, widget_id) not in defs: continue
            prop = defs[widget_type, widget_id]
            if prop['length'] < 12: continue
            po = prop['offset']; source = data[po:po+2].hex()
            if source not in ('0811', '1011'): continue
            list_id, list_type = ref(po+8)
            clocks.append({'elementId': ident, 'widgetId': widget_id, 'source': source, 'digits': data[po+2], 'flags': data[po+3], 'leadingZero': bool(data[po+3] & 4), 'align': data[po+3] & 3, 'x': i16(d['offset']+4), 'y': i16(d['offset']+6), 'listId': list_id, 'listType': list_type, 'listDefinedInFace': (list_type, list_id) in defs})
        type9 = []
        for (kind, ident), d in defs.items():
            if kind == 9:
                raw = data[d['offset']:d['offset']+d['length']]
                type9.append({'id': ident, 'length': d['length'], 'sha256': hashlib.sha256(raw).hexdigest(), 'prefixUtf8': raw[:64].decode('utf-8', 'ignore').split('\0', 1)[0]})
        faces.append({'index': fi, 'name': face_name, 'namedTailHex': tail.hex(), 'sections': sections, 'definitions': len(defs), 'images': images, 'clockWidgets': clocks, 'type9': type9})
    return {'sha256': hashlib.sha256(data).hexdigest(), 'bytes': len(data), 'magic': data[:4].hex(), 'versionBytes': data[4:7].hex(), 'flags': hex(u32(0x10)), 'faceCount': face_count, 'styleCount': style_count, 'namedFacesInferred': named, 'id': top_id, 'inlineName': inline_name, 'nameRecord': name_record, 'previewOffset': u32(0x20), 'deviceValidated': False, 'faces': faces}

def main():
    ap = argparse.ArgumentParser(); ap.add_argument('inputs', nargs='+', type=Path); ap.add_argument('--output', type=Path); args = ap.parse_args()
    if args.output and args.output.resolve() in {p.resolve() for p in args.inputs}: raise SystemExit('refusing to overwrite input')
    reports=[]
    for p in args.inputs:
        raw=p.read_bytes()
        reports.append({'inputName': p.name, **audit(raw)})
    out=json.dumps(reports, ensure_ascii=False, indent=2)+'\n'
    if args.output: args.output.parent.mkdir(parents=True, exist_ok=True); args.output.write_text(out); print('wrote',args.output)
    else: print(out,end='')
if __name__ == '__main__': main()
