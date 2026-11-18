"""Read-only native-face evidence report; never rewrite an input or imply compatibility."""
import argparse
import hashlib
import json
from pathlib import Path
import struct

MAX_BYTES = 8 * 1024 * 1024
SECTIONS = {0: 0x08, 2: 0x18, 3: 0x20, 4: 0x28, 5: 0x30, 7: 0x40, 8: 0x48, 9: 0x50}


def audit(raw):
    if len(raw) < 0x100 or len(raw) > MAX_BYTES or raw[:4] != bytes.fromhex('5aa53412'):
        raise ValueError('Not a bounded supported-magic input')

    def bounded(offset, length):
        if offset < 0 or length < 0 or offset > len(raw) or length > len(raw) - offset:
            raise ValueError('Range outside input')

    def u16(offset):
        bounded(offset, 2)
        return struct.unpack_from('<H', raw, offset)[0]

    def u32(offset):
        bounded(offset, 4)
        return struct.unpack_from('<I', raw, offset)[0]

    def ref(offset):
        bounded(offset, 4)
        return int.from_bytes(raw[offset:offset + 3], 'little'), raw[offset + 3]

    count = u16(0x1c)
    if not 1 <= count <= 32:
        raise ValueError('Face count outside audit budget')
    first_table = u32(0xa8 + 0x0c)
    named = first_table >= 0xa8 + count * (0x58 + 0x48) and first_table > 0xa8 + count * 0x58
    stride = 0x58 + (0x48 if named else 0)
    bounded(0xa8, count * stride)
    faces = []
    for index in range(count):
        header = 0xa8 + index * stride
        definitions = {}
        counts = {}
        for kind, delta in SECTIONS.items():
            n, table = u32(header + delta), u32(header + delta + 4)
            if n > 512:
                raise ValueError('Definition count outside audit budget')
            bounded(table, n * 16)
            counts[str(kind)] = n
            for slot in range(n):
                at = table + slot * 16
                ident, declared = u16(at), raw[at + 3]
                offset, length = u32(at + 8), u32(at + 12)
                bounded(offset, length)
                if declared != kind or (kind, ident) in definitions:
                    raise ValueError('Definition type mismatch or duplicate ID')
                definitions[kind, ident] = (offset, length)
        widgets, images = [], []
        for (kind, ident), (offset, length) in definitions.items():
            if kind in (2, 3):
                if length < 12:
                    raise ValueError('Truncated image block')
                payload = u32(offset + 8)
                mode = raw[offset + 2]
                table_bytes = raw[offset + 1] * 4 if kind == 3 and mode in (4, 8) else 0
                convention = 'single-or-raw'
                if table_bytes:
                    if length == 12 + payload:
                        convention = 'includesTable'
                    elif length == 12 + table_bytes + payload:
                        convention = 'excludesTable'
                    else:
                        convention = 'unrecognized'
                images.append({'type': kind, 'id': ident, 'sign': raw[offset], 'flagsOrCount': raw[offset + 1], 'mode': mode, 'width': u16(offset + 4), 'height': u16(offset + 6), 'lengthConvention': convention})
            if kind != 0 or length < 8:
                continue
            widget_id, widget_type = ref(offset)
            if widget_type != 7:
                continue
            target = definitions.get((7, widget_id))
            if not target:
                raise ValueError('Missing widget definition by ID')
            at, size = target
            if size < 12:
                continue
            source = raw[at:at + 2].hex()
            if source not in ('0811', '1011'):
                continue
            list_id, list_type = ref(at + 8)
            widgets.append({'elementId': ident, 'widgetId': widget_id, 'source': source, 'digits': raw[at + 2], 'alignmentBits': raw[at + 3] & 3, 'leadingZero': bool(raw[at + 3] & 4), 'x': struct.unpack_from('<h', raw, offset + 4)[0], 'y': struct.unpack_from('<h', raw, offset + 6)[0], 'listType': list_type, 'listId': list_id, 'listDefinedInFace': (list_type, list_id) in definitions})
        faces.append({'face': index, 'sectionCounts': counts, 'clockWidgets': widgets, 'imageHeaders': images})
    return {'sha256': hashlib.sha256(raw).hexdigest(), 'bytes': len(raw), 'faceCount': count, 'styleCount': u16(0x1e), 'namedFacesInferred': named, 'deviceValidated': False, 'faces': faces}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('inputs', nargs='+', type=Path)
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()
    if args.output and args.output.resolve() in {p.resolve() for p in args.inputs}:
        raise SystemExit('Refusing to overwrite an input')
    reports = []
    for path in args.inputs:
        with path.open('rb') as f:
            data = f.read(MAX_BYTES + 1)
        reports.append({'inputName': path.name, **audit(data)})
    text = json.dumps(reports, indent=2) + '\n'
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(text)
        print('Read-only reports:', len(reports), 'output:', args.output)
    else:
        print(text, end='')


if __name__ == '__main__':
    main()
