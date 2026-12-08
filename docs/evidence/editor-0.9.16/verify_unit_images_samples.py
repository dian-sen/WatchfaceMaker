#!/usr/bin/env python3
"""Validate one 0.9.16 unit-image sample directory, without extracting ZIPs.

Usage:
    python verify_unit_images_samples.py --samples DIR
    python verify_unit_images_samples.py --samples DIR --create-archive NEW.zip
    python verify_unit_images_samples.py --samples DIR --archive EXISTING.zip

Requires Pillow. All results, including validation failures, are JSON on stdout.
Only --create-archive writes anything; its ZIP is exclusively created after the
entire sample tree passes validation, then reopened and compared byte for byte.
An existing --archive is read-only. Neither mode searches for other sample runs.

The Dart writer's rgbaSha256 and expectedRgbaSha256 describe pre-PNG
rawStraightRgba, not the RGBA obtained by decoding its re-encoded PNG. The writer
premultiplies RGB with (channel * alpha + 127) // 255 before PNG encoding.
Low-alpha conversion can therefore change straight RGB. Such digest differences
are explicitly reported, NEVER treated as equal or used to increase tolerance.
The original independent digit RGBA buffers are not included in these samples;
Python cannot independently recompute their SHA or the Dart font/Canvas oracle.
Actual BIN structure/property/resource checks remain evidence of the Dart suite,
not a claim made by this metadata/archive verifier. No device validation is done.
"""
from __future__ import annotations

import argparse
import base64
import csv
from datetime import datetime
import hashlib
import io
import json
import math
import os
from pathlib import Path, PurePosixPath
import re
import stat
import struct
import sys
import unicodedata
import zipfile
import zlib

try:
    from PIL import Image, ImageChops, ImageFile
except ImportError:
    Image = ImageChops = ImageFile = None

VERSION = "0.9.16+31"
SCHEMA = "watchfacemaker.unit-images-artifact-summary.v1"
MANIFEST_SCHEMA = "watchfacemaker.unit-images-regression.v1"
TARGETS = {
    "band8pro": (336, 480, 230, 328, 11, False),
    "band9pro": (336, 480, 230, 328, 367, True),
    "band10": (212, 520, 212, 520, 466, False),
}
COUNTS = {"battery": 3, "steps": 6}
CODES = {"battery": "0841", "steps": "0821"}
SAMPLES = [{"battery": 0, "steps": 0},
           {"battery": 7, "steps": 42},
           {"battery": 100, "steps": 999999}]
PREVIEW_DEFAULTS = {"hour": 10, "minute": 8, "second": 0,
                    "year": 2026, "month": 6, "day": 18}
ROWS = [(source, custom, align) for source in COUNTS for custom in (False, True)
        for align in ("left", "center", "right")]
UNIT_SOURCE = {"assetId": "unit-source", "width": 7, "height": 11}
DIGIT_IDS = [f"digit{i}" for i in range(10)]
BASE_FILES = {"candidate.bin", "candidate-report.json", "preview-full.png",
              "preview-embedded.png", "project.json", "portable-project.json",
              "portable-project.wfproject", "original-unit.png", "numeric-resources.csv"}
CSV_FIELDS = ("group,component,source,code,count,x,y,alignment,leadingZero,"
              "digitSpacing,resource,width,height,rgbaSha256,expectedRgbaSha256,"
              "peakAlpha").split(",")
TOLERANCE = 2
MIN_TESTS = 21  # A floor, not an asserted exact suite size; extra tests are allowed.
MAX_IMAGE_BYTES = 1024 * 1024
MAX_TABLE_BYTES = 8 * 1024 * 1024
MAX_BIN_BYTES = 3584 * 1024
MAX_SCENE_BYTES = 8 * 1024 * 1024
MAX_FILE_BYTES = 16 * 1024 * 1024
MAX_TREE_BYTES = 64 * 1024 * 1024
MAX_ARCHIVE_BYTES = 80 * 1024 * 1024
MAX_FILES = 1024
MAX_DIRECTORIES = 128
MAX_PATH_DEPTH = 8
MAX_IMAGE_PIXELS = 4 * 1024 * 1024
MAX_TOTAL_IMAGE_PIXELS = 32 * 1024 * 1024
REPARSE_POINT = 0x400


class VerificationError(ValueError):
    pass


class JsonArgumentParser(argparse.ArgumentParser):
    def error(self, message):
        raise VerificationError("CLI: " + message)


def require(condition, message):
    if not condition:
        raise VerificationError(message)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def sha(value, label):
    require(isinstance(value, str) and re.fullmatch(r"[a-f0-9]{64}", value),
            label + ": invalid SHA-256")
    return value


def integer(value, low=0, high=None, label="integer"):
    require(type(value) is int and value >= low and (high is None or value <= high),
            f"{label}: invalid integer/budget {value!r}")
    return value


def mapping(value, label):
    require(isinstance(value, dict), label + ": expected JSON object")
    return value


def sequence(value, label):
    require(isinstance(value, list), label + ": expected JSON array")
    return value


def canonical(value):
    return json.dumps(value, sort_keys=True, ensure_ascii=False, allow_nan=False,
                      separators=(",", ":"))


def equivalent(actual, expected, label):
    # Unlike Python ==, this does not silently equate JSON true with 1.
    require(canonical(actual) == canonical(expected), label + ": metadata mismatch")


def no_history(value, depth=0):
    require(depth <= 64, "JSON nesting budget")
    if isinstance(value, dict):
        for key, child in value.items():
            require(not any(word in key.casefold() for word in ("history", "recovery")),
                    "local history/recovery JSON field " + key)
            no_history(child, depth + 1)
    elif isinstance(value, list):
        for child in value:
            no_history(child, depth + 1)
    elif isinstance(value, float):
        require(math.isfinite(value), "non-finite JSON number")


def json_value(raw, label):
    def object_pairs(pairs):
        result = {}
        for key, value in pairs:
            require(key not in result, label + ": duplicate JSON key " + key)
            result[key] = value
        return result

    def invalid_constant(value):
        raise VerificationError(label + ": non-finite JSON number " + value)

    value = json.loads(raw.decode("utf-8"), object_pairs_hook=object_pairs,
                       parse_constant=invalid_constant)
    no_history(value)
    return mapping(value, label)


def name_key(name):
    return unicodedata.normalize("NFC", name).casefold()


def safe_name(name):
    require(isinstance(name, str) and 0 < len(name) <= 1024 and
            not PurePosixPath(name).is_absolute() and
            not re.search(r'[\x00-\x1f\x7f<>:"\\|?*\ud800-\udfff]', name),
            "unsafe relative path " + repr(name))
    parts = name.split("/")
    require(len(parts) <= MAX_PATH_DEPTH, "path depth budget " + name)
    for part in parts:
        stem = part.split(".", 1)[0].rstrip(" .").upper()
        require(part not in {"", ".", ".."} and len(part) <= 255 and
                not part.endswith((" ", ".")) and
                not re.fullmatch(r"(?:CON|PRN|AUX|NUL|CLOCK\$|CONIN\$|CONOUT\$|"
                                 r"COM[1-9\u00b9\u00b2\u00b3]|LPT[1-9\u00b9\u00b2\u00b3])", stem) and
                not any(word in part.casefold() for word in ("history", "recovery")),
                "unsafe/device/history path " + repr(name))
    return name


def unique_names(names, label):
    seen = set()
    for name in names:
        safe_name(name)
        key = name_key(name)
        require(key not in seen, label + ": duplicate/case/Unicode-aliased path " + name)
        seen.add(key)


def filesystem_path(path):
    """Use extended Windows paths for I/O; never alter registry/path policies."""
    absolute = os.path.abspath(os.fspath(path))
    if os.name == "nt":
        require(not absolute.startswith("\\\\.\\"), "Windows device namespace is not a file path")
        if absolute.startswith("\\\\?\\"):
            tail = absolute[4:]
            require(re.match(r"[A-Za-z]:\\", tail) is not None or
                    (tail[:4].casefold() == "unc\\" and len(tail[4:].split("\\")) >= 2),
                    "Only extended drive or UNC file paths are allowed, not device namespaces")
            if tail[:4].casefold() == "unc\\":
                absolute = "\\\\?\\UNC\\" + tail[4:]
        else:
            absolute = ("\\\\?\\UNC\\" + absolute[2:] if absolute.startswith("\\\\")
                        else "\\\\?\\" + absolute)
    return Path(absolute)


def display_path(path):
    value = os.fspath(path)
    if os.name == "nt":
        if value.startswith("\\\\?\\UNC\\"):
            value = "\\\\" + value[8:]
        elif value.startswith("\\\\?\\"):
            value = value[4:]
    return value.replace("\\", "/") if os.name == "nt" else value


def no_link(path):
    info = path.lstat()
    require(not stat.S_ISLNK(info.st_mode) and
            not getattr(info, "st_file_attributes", 0) & REPARSE_POINT,
            "symlink/reparse point " + display_path(path))
    return info


def directory_chain(path):
    for ancestor in (path, *path.parents):
        require(stat.S_ISDIR(no_link(ancestor).st_mode),
                "missing/non-directory ancestor " + display_path(ancestor))


def file_fingerprint(info):
    return (info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns)


def same_opened_file(opened, before):
    # On this Windows Python build, lstat ctime is creation time while fstat
    # ctime is change time. Compare stable identity/size/mtime across APIs;
    # still compare ctime within each API before and after the read below.
    a, b = file_fingerprint(opened), file_fingerprint(before)
    return a[:4] == b[:4] if os.name == "nt" else a == b


def read_regular(path, limit=MAX_FILE_BYTES):
    before = no_link(path)
    require(stat.S_ISREG(before.st_mode) and before.st_nlink == 1,
            "nonregular/hard-linked file " + display_path(path))
    integer(before.st_size, 1, limit, display_path(path) + " file bytes")
    flags = os.O_RDONLY | getattr(os, "O_BINARY", 0) | getattr(os, "O_NOFOLLOW", 0)
    fd = os.open(path, flags)
    with os.fdopen(fd, "rb") as stream:
        opened = os.fstat(stream.fileno())
        require(same_opened_file(opened, before) and
                stat.S_ISREG(opened.st_mode) and opened.st_nlink == 1 and
                not getattr(opened, "st_file_attributes", 0) & REPARSE_POINT,
                "file changed/link substituted during open " + display_path(path))
        raw = stream.read(limit + 1)
        after_read = os.fstat(stream.fileno())
    after = no_link(path)
    require(len(raw) == before.st_size and
            file_fingerprint(after_read) == file_fingerprint(opened) and
            file_fingerprint(after) == file_fingerprint(before),
            "file changed during read " + display_path(path))
    return raw


def read_tree(root):
    directory_chain(root)
    files, directories, folded, identities = {}, set(), set(), set()
    total_bytes = 0

    def visit(directory):
        nonlocal total_bytes
        with os.scandir(directory) as entries:
            for entry in entries:
                path = Path(entry.path)
                name = safe_name(path.relative_to(root).as_posix())
                key = name_key(name)
                require(key not in folded, "case/Unicode-aliased tree path " + name)
                folded.add(key)
                info = no_link(path)
                if stat.S_ISDIR(info.st_mode):
                    directories.add(name)
                    require(len(directories) <= MAX_DIRECTORIES, "sample directory count budget")
                    visit(path)
                else:
                    require(stat.S_ISREG(info.st_mode) and info.st_nlink == 1,
                            "nonregular/hard-linked artifact " + name)
                    identity = (info.st_dev, info.st_ino)
                    if info.st_ino:
                        require(identity not in identities, "aliased file identity " + name)
                        identities.add(identity)
                    require(len(files) < MAX_FILES, "sample file count budget")
                    integer(info.st_size, 1, MAX_FILE_BYTES, name + " bytes")
                    total_bytes += info.st_size
                    require(total_bytes <= MAX_TREE_BYTES, "sample aggregate byte budget")
                    files[name] = read_regular(path)
    visit(root)
    expected_dirs = {str(parent) for name in files for parent in PurePosixPath(name).parents
                     if str(parent) != "."}
    require(directories == expected_dirs, "extra/empty sample directories")
    return files


def png_image(raw, size, label):
    require(raw[:8] == b"\x89PNG\r\n\x1a\n", label + ": PNG signature")
    offset, kinds, dimensions = 8, [], None
    while offset < len(raw):
        require(offset + 12 <= len(raw), label + ": truncated PNG chunk")
        length = struct.unpack_from(">I", raw, offset)[0]
        end = offset + length + 12
        require(end <= len(raw), label + ": PNG chunk bounds")
        kind, payload = raw[offset + 4:offset + 8], raw[offset + 8:end - 4]
        require(re.fullmatch(b"[A-Za-z]{4}", kind) and
                zlib.crc32(kind + payload) & 0xffffffff == struct.unpack_from(">I", raw, end - 4)[0],
                label + ": PNG chunk/CRC")
        require(kind not in {b"acTL", b"fcTL", b"fdAT"}, label + ": animated PNG is not a static asset")
        require(not 65 <= kind[0] <= 90 or kind in {b"IHDR", b"PLTE", b"IDAT", b"IEND"},
                label + ": unsupported critical PNG chunk")
        kinds.append(kind)
        if kind == b"IHDR":
            require(len(kinds) == 1 and length == 13, label + ": PNG IHDR framing")
            w, h, depth, color, compression, filtering, interlace = struct.unpack(">IIBBBBB", payload)
            integer(w, 1, 4096, label + " PNG width")
            integer(h, 1, 4096, label + " PNG height")
            require(w * h <= MAX_IMAGE_PIXELS and compression == filtering == 0 and
                    interlace in (0, 1) and depth in {0: (1, 2, 4, 8, 16), 2: (8, 16),
                    3: (1, 2, 4, 8), 4: (8, 16), 6: (8, 16)}.get(color, ()),
                    label + ": PNG geometry/format budget")
            dimensions = (w, h)
        offset = end
        if kind == b"IEND":
            require(length == 0 and offset == len(raw), label + ": PNG trailing data")
            break
    require(kinds and kinds[0] == b"IHDR" and kinds[-1] == b"IEND" and
            kinds.count(b"IHDR") == kinds.count(b"IEND") == 1 and
            kinds.count(b"PLTE") <= 1 and b"IDAT" in kinds, label + ": PNG framing/IEND")
    idat = [i for i, kind in enumerate(kinds) if kind == b"IDAT"]
    require(idat == list(range(idat[0], idat[-1] + 1)), label + ": non-contiguous PNG IDAT")
    require(size is None or dimensions == size, label + ": PNG declared dimensions")
    with Image.open(io.BytesIO(raw)) as value:
        require(value.format == "PNG" and value.size == dimensions and
                getattr(value, "n_frames", 1) == 1, label + ": PNG format/frame/dimensions")
        value.verify()
    with Image.open(io.BytesIO(raw)) as value:
        value.load()
        return value.convert("RGBA")


def source_image(raw, size, mime, label):
    if mime == "image/png":
        return png_image(raw, size, label), {"mimeType": mime, "decodedFormat": "PNG",
                                           "width": size[0], "height": size[1], "frames": 1}
    require(mime == "image/jpeg" and raw[:2] == b"\xff\xd8" and raw[-2:] == b"\xff\xd9",
            label + ": JPEG MIME/signature/EOI")
    with Image.open(io.BytesIO(raw)) as value:
        require(value.format == "JPEG" and value.size == size and
                getattr(value, "n_frames", 1) == 1, label + ": JPEG dimensions/frame count")
        orientation = value.getexif().get(274, 1)
        integer(orientation, 1, 8, label + " EXIF orientation")
        value.verify()
    with Image.open(io.BytesIO(raw)) as value:
        value.load()
        pixels = value.convert("RGBA")
    return pixels, {"mimeType": mime, "decodedFormat": "JPEG", "width": size[0],
                    "height": size[1], "frames": 1, "exifOrientation": orientation}


def check_zip(raw, expected, label):
    require(0 < len(raw) <= MAX_ARCHIVE_BYTES and raw.startswith(b"PK\x03\x04"),
            label + ": ZIP size/signature; executable preambles are not allowed")
    with zipfile.ZipFile(io.BytesIO(raw), mode="r") as archive:
        require(not archive.comment, label + ": ZIP comments are not declared artifacts")
        entries = archive.infolist()
        require(len(entries) == len(expected) <= MAX_FILES, label + ": ZIP member count")
        names = [entry.filename for entry in entries]
        unique_names(names, label)
        require(set(names) == set(expected), label + ": exact ZIP member set")
        offsets, expanded = set(), 0
        for entry in entries:
            name = safe_name(entry.filename)
            mode = entry.external_attr >> 16
            require(entry.orig_filename == name and not entry.is_dir() and not entry.comment and
                    stat.S_IFMT(mode) in {0, stat.S_IFREG} and
                    not entry.external_attr & (REPARSE_POINT | 0x10) and
                    not entry.flag_bits & (1 | 0x40) and
                    entry.compress_type in {zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED},
                    label + ": ZIP unsafe type/reparse/encryption/method " + name)
            require(entry.header_offset >= 0 and entry.header_offset not in offsets,
                    label + ": duplicate/invalid local header offset")
            offsets.add(entry.header_offset)
            require(entry.file_size == len(expected[name]) and
                    0 < entry.file_size <= MAX_FILE_BYTES and
                    0 < entry.compress_size <= MAX_FILE_BYTES,
                    label + ": ZIP declared size budget " + name)
            expanded += entry.file_size
            require(expanded <= MAX_TREE_BYTES, label + ": ZIP expanded byte budget")
            data = archive.read(entry)
            require(data == expected[name] and digest(data) == digest(expected[name]) and
                    len(data) == entry.file_size and
                    zlib.crc32(data) & 0xffffffff == entry.CRC,
                    label + ": ZIP CRC/SHA/byte readback " + name)
        require(archive.testzip() is None, label + ": ZIP testzip CRC")
    return {"entries": len(expected), "expandedBytes": expanded, "extracted": False,
            "exactMembers": True, "crcAndByteSha256Readback": True}


def utc_time(value, label):
    require(isinstance(value, str) and value.endswith("Z"), label + ": expected UTC ISO timestamp")
    parsed = datetime.fromisoformat(value[:-1] + "+00:00")
    require(parsed.tzinfo is not None and parsed.utcoffset().total_seconds() == 0,
            label + ": non-UTC timestamp")
    return parsed


def dart_round(value):
    return math.floor(value + .5) if value >= 0 else math.ceil(value - .5)


def record_comparison(actual, expected, label, summary, declared=None):
    require(actual.size == expected.size, label + ": comparison dimensions")
    maximum = max(high for low, high in ImageChops.difference(actual, expected).getextrema())
    record = {"comparison": label, "pixels": actual.width * actual.height,
              "rgbaChannels": actual.width * actual.height * 4,
              "maximumChannelError": maximum, "tolerance": TOLERANCE}
    if declared is not None:
        record["declaredRawStraightRgbaMaximumChannelError"] = integer(
            declared, 0, TOLERANCE, label + " declared raw channel error")
        record["decodedPngErrorEqualsDeclaredRawError"] = maximum == declared
    summary["pixelComparisons"].append(record)
    summary["maximumChannelError"] = max(summary["maximumChannelError"], maximum)
    require(maximum <= TOLERANCE, f"{label}: RGBA maximum channel error {maximum} > {TOLERANCE}")
    return maximum


def record_raw_hash(pixels, declared, label, role, summary):
    raw_sha = sha(declared, label + " declared rawStraightRgba SHA")
    png_sha = digest(pixels.tobytes())
    equal = png_sha == raw_sha
    stats = summary["rawRgbaHashEvidence"]
    stats["decodedPngHashesComputed"] += 1
    stats["decodedPngHashesEqualDeclaredRawHashes"] += int(equal)
    if not equal:
        alpha_min, alpha_max = pixels.getchannel("A").getextrema()
        partial_alpha = any(0 < a < 255 for a in pixels.getchannel("A").tobytes())
        record = {"image": label, "role": role, "declaredRawStraightRgbaSha256": raw_sha,
                  "decodedPngRgbaSha256": png_sha, "equal": False,
                  "alphaMinimum": alpha_min, "alphaMaximum": alpha_max,
                  "hasPartiallyTransparentPixels": partial_alpha,
                  "attribution": "Writer _image integer RGB premultiplication then PNG straight-RGBA conversion can quantize transparent colors. Original RGBA bytes are not exported; a digest alone cannot prove that this mismatch is solely quantization.",
                  "rawByteEquivalenceProven": False}
        stats["mismatches"].append(record)
        # Quantization is not an explanation for a wholly opaque PNG.
        require(partial_alpha or alpha_max == 0,
                label + ": opaque decoded PNG differs from declared raw RGBA SHA")
    return png_sha


def raw_error_metadata(metadata, label, summary):
    require(metadata.get("rgbaComparedWithTolerance") == TOLERANCE and
            type(metadata.get("rgbaComparedWithTolerance")) is int,
            label + ": raw comparison tolerance must remain exactly 2")
    error = integer(metadata["maximumChannelError"], 0, TOLERANCE, label + " raw channel error")
    actual = sha(metadata["rgbaSha256"], label + " actual raw SHA")
    expected = sha(metadata["expectedRgbaSha256"], label + " independent raw SHA")
    require((actual == expected) == (error == 0), label + ": raw SHA/error declaration contradiction")
    stats = summary["rawRgbaHashEvidence"]
    stats["declaredRawComparisons"].append({
        "comparison": label, "maximumChannelErrorDeclared": error,
        "actualHashEqualsExpectedHash": actual == expected, "rawPixelsIndependentlyRecomputed": False})
    stats["maximumDeclaredRawStraightRgbaChannelError"] = max(
        stats["maximumDeclaredRawStraightRgbaChannelError"], error)
    return actual, expected, error


def verify_assets(project, target, data, images, expected_files, label):
    assets = sequence(project["assets"], label + " assets")
    require(len(assets) == 11, label + ": expected unit source plus ten original digit assets")
    by_id, raw_assets, metadata = {}, {}, []
    paths = []
    for asset in assets:
        mapping(asset, label + " asset")
        asset_id = asset["id"]
        require(isinstance(asset_id, str) and asset_id not in by_id,
                label + ": duplicate/invalid asset id")
        by_id[asset_id] = asset
        name = safe_name(asset["path"])
        paths.append(name)
        mime = asset["mimeType"]
        require(mime in {"image/png", "image/jpeg"}, label + ": source PNG/JPEG MIME")
        extension = "png" if mime == "image/png" else "jpg"
        require(name == f"assets/{sha(asset['sha256'], label + ' asset SHA')}.{extension}",
                label + ": hash-addressed source path")
        raw = data[name]
        require(digest(raw) == asset["sha256"] and
                len(raw) == integer(asset["bytes"], 1, MAX_IMAGE_BYTES, label + " asset bytes"),
                label + ": original source SHA/bytes " + name)
        size = (integer(asset["width"], 1, 512, label + " asset width"),
                integer(asset["height"], 1, 512, label + " asset height"))
        pixels, decoded_meta = source_image(raw, size, mime, label + "/" + name)
        images[name] = pixels
        raw_assets[name] = raw
        expected_files.add(name)
        metadata.append({"id": asset_id, "file": name, "bytes": len(raw),
                         "sha256": digest(raw), **decoded_meta})
    unique_names(paths, label + " source assets")
    require(set(by_id) == {"unit-source", *DIGIT_IDS}, label + ": exact source asset IDs")
    expected_sources = [{"id": a["id"], "file": a["path"], "bytes": a["bytes"],
                         "sha256": a["sha256"], "width": a["width"], "height": a["height"]}
                        for a in assets]
    equivalent(target["sourceAssets"], expected_sources, label + " manifest source assets")
    for asset_id in ("unit-source", *DIGIT_IDS):
        asset = by_id[asset_id]
        size = (7, 11) if asset_id == "unit-source" else (3, 5)
        require((asset["width"], asset["height"]) == size and asset["mimeType"] == "image/png",
                label + ": fixture original unit 7x11/digit 3x5 PNG geometry")
        seed = 0 if asset_id == "unit-source" else int(asset_id[5:]) + 1
        pixels = images[asset["path"]]
        expected_rgba = bytes(channel for y in range(size[1]) for x in range(size[0])
                              for channel in ((29 + x * 41 + seed * 19) % 256,
                                              (61 + y * 37 + seed * 11) % 256,
                                              (211 + x * 17 + y * 23 + seed * 31) % 256,
                                              (0, 64, 128, 192, 255)[(x + y * 2 + seed) % 5]))
        require(pixels.tobytes() == expected_rgba, label + ": original asymmetric fixture pixels " + asset_id)
    require(len({digest(raw_assets[by_id[asset_id]["path"]]) for asset_id in DIGIT_IDS}) == 10,
            label + ": ten distinct original digit images")
    unit_raw = raw_assets[by_id["unit-source"]["path"]]
    require(data["original-unit.png"] == unit_raw, label + ": original-unit raw byte identity")
    images["original-unit.png"] = png_image(data["original-unit.png"], (7, 11), label + "/original-unit.png")
    portable = json_value(data["portable-project.json"], label + " portable JSON")
    embedded = mapping(portable.pop("embeddedAssets"), label + " embeddedAssets")
    equivalent(portable, project, label + " full portable/original project")
    require(set(embedded) == set(by_id), label + ": embedded JSON asset completeness")
    for asset_id, encoded in embedded.items():
        require(isinstance(encoded, str), label + ": base64 asset type")
        decoded = base64.b64decode(encoded, validate=True)
        require(base64.b64encode(decoded).decode("ascii") == encoded and
                decoded == raw_assets[by_id[asset_id]["path"]],
                label + ": embedded JSON original asset bytes " + asset_id)
    check_zip(data["portable-project.wfproject"], {"project.json": data["project.json"], **raw_assets},
              label + " portable wfproject")
    equivalent(target["portableProjects"], {
        "json": "portable-project.json", "wfproject": "portable-project.wfproject",
        "completeProjectRoundTripVerifiedInFreshRepositories": True}, label + " portable declarations")
    return by_id, metadata


def verify_target(target, data, summary):
    mapping(target, "target")
    target_id = target["targetId"]
    width, height, pw, ph, device_type, exclude_table = TARGETS[target_id]
    label = target_id
    equivalent(target["canvas"], {"width": width, "height": height}, label + " canvas")
    equivalent(target["embeddedPreview"], {"width": pw, "height": ph}, label + " embedded preview")
    require(target["candidateOnly"] is True and target["deviceValidated"] is False and
            target["actualBytesReinspected"] is True, label + ": candidate qualification")
    hashes = mapping(target["filesSha256"], label + " filesSha256")
    unique_names(hashes, label + " declared file hashes")
    require(set(hashes) == set(data), label + ": filesSha256 must cover the entire target tree")
    for name, declared in hashes.items():
        require(digest(data[name]) == sha(declared, label + "/" + name),
                label + ": artifact file SHA " + name)
    if "filesBytes" in target:
        sizes = mapping(target["filesBytes"], label + " filesBytes")
        require(set(sizes) == set(data), label + ": complete optional filesBytes set")
        for name, size in sizes.items():
            require(len(data[name]) == integer(size, 1, MAX_FILE_BYTES, label + " declared bytes"),
                    label + ": artifact byte size " + name)
    expected_files, images = set(BASE_FILES), {}
    project = json_value(data["project.json"], label + " canonical project")
    require(project["format"] == "watchface-maker" and type(project["schemaVersion"]) is int and
            project["schemaVersion"] == 2 and project["profile"]["id"] == target_id,
            label + ": project identity/schema")
    equivalent({axis: project["profile"][axis] for axis in ("width", "height")},
               {"width": width, "height": height}, label + " project canvas")
    require(utc_time(project["createdAt"], label + " project createdAt") <=
            utc_time(project["updatedAt"], label + " project updatedAt"), label + ": project time order")
    assets, source_metadata = verify_assets(project, target, data, images, expected_files, label)
    components = sequence(project["components"], label + " components")
    require(len(components) == len(ROWS) + 1 and
            all(type(c["layer"]) is int and isinstance(c["id"], str) and c["id"] for c in components) and
            [c["layer"] for c in components] == list(range(len(components))) and
            len({c["id"] for c in components}) == len(components), label + ": ordered background + 12 rows")
    background = components[0]
    require(background["type"] == "background" and background["visible"] is True and
            type(background["style"]["color"]) is int and background["style"]["color"] == 0xff203040 and
            type(background["style"]["opacity"]) in {int, float} and background["style"]["opacity"] == 1 and
            background.get("unitImage") is None and background.get("digitImages") is None,
            label + ": fixture background")
    equivalent(background["rect"], {"x": 0.0, "y": 0.0, "width": float(width), "height": float(height)},
               label + " background rect")
    bindings = []
    for component in components:
        require(not (component.get("unitImage") is not None and "unitText" in component),
                label + ": unitText cannot coexist with unitImage")
        if component.get("unitImage") is not None:
            binding = {"componentId": component["id"], "unitImage": component["unitImage"]}
            if component.get("digitImages") is not None:
                binding["assetIds0Through9"] = component["digitImages"]["assetIds"]
            bindings.append(binding)
    equivalent(target["sourceBindings"], bindings, label + " source bindings")
    groups = sequence(target["groups"], label + " groups")
    require(len(groups) == len(ROWS), label + ": 12 numeric groups")
    widgets, csv_rows = [], []
    decoded_pixel_bytes = (width * height + pw * ph) * 4
    target_start_comparisons = len(summary["pixelComparisons"])
    target_start_raw_comparisons = len(summary["rawRgbaHashEvidence"]["declaredRawComparisons"])
    for group_index, (component, row, group) in enumerate(zip(components[1:], ROWS, groups)):
        source, custom, alignment = row
        mapping(group, label + " group")
        style, rect = component["style"], component["rect"]
        padded, spacing = group_index % 2 == 1, group_index % 3
        opacity = (1.0, .5, .01, 0.0)[group_index % 4]
        expected_style = {"color": 0x2011ff55 if group_index % 2 == 0 else 0xffdd256b,
                          "backgroundColor": 0, "fontSize": 16.25, "letterSpacing": 0.0,
                          "digitSpacing": spacing, "textRotation": 0,
                          "fontFamily": "sans" if custom else ("sans", "serif", "monospace")[group_index % 3],
                          "bold": group_index % 4 == 0, "opacity": opacity,
                          "alignment": alignment, "cornerRadius": 0.0}
        equivalent(style, expected_style, label + f" row{group_index} source/color/opacity/style")
        equivalent(rect, {"x": 4.25, "y": 9.25 + group_index * 38,
                          "width": width - 8.5, "height": 32.5}, label + f" row{group_index} rect")
        require(component["id"] == f"row{group_index}" and component["type"] == source and
                component["visible"] is True and component["format"] == "" and
                type(component.get("leadingZero", False)) is bool and
                component.get("leadingZero", False) is padded,
                label + ": battery/steps x builtin/custom x alignment ordered component options")
        equivalent(component["unitImage"], UNIT_SOURCE, label + " original unit metadata")
        table = component.get("digitImages")
        if custom:
            equivalent(table, {"assetIds": DIGIT_IDS, "width": 3, "height": 5}, label + " ordered digit table")
            require(sum(integer(assets[asset_id]["bytes"], 1, MAX_IMAGE_BYTES) for asset_id in table["assetIds"])
                    <= MAX_TABLE_BYTES, label + ": slot-counted 8 MiB table budget")
        else:
            require(table is None, label + ": builtin row cannot have a custom table")
        anchor = mapping(group["anchor"], label + " anchor")
        require(group["componentId"] == component["id"] and group["source"] == source and
                group["sourceCode"] == CODES[source] and
                integer(group["count"], 1, 6) == COUNTS[source] and
                group["leadingZero"] is padded and
                integer(group["digitSpacing"], 0, 64) == spacing and anchor["alignment"] == alignment,
                label + ": group source/code/count/zero/spacing/alignment")
        integer(anchor["x"], 0, width, label + " anchor x")
        integer(anchor["y"], 0, height, label + " anchor y")
        cells = sequence(group["digits"], label + " digit cells")
        require(len(cells) == 10, label + ": ten digit resources per group")
        sizes, glyph_hashes = set(), []
        common = [group_index, component["id"], source, CODES[source], COUNTS[source],
                  anchor["x"], anchor["y"], alignment, str(padded).lower(), spacing]
        for digit, cell in enumerate(cells):
            mapping(cell, label + " digit metadata")
            name = f"group-{group_index}-digit-{digit}.png"
            require(integer(cell["digit"], 0, 9) == digit and cell["png"] == name,
                    label + ": ordered output digit identity")
            size = (integer(cell["width"], 1, 512), integer(cell["height"], 1, 512))
            pixels = png_image(data[name], size, label + "/" + name)
            images[name] = pixels
            expected_files.add(name)
            actual_sha, expected_sha, error = raw_error_metadata(cell, label + "/" + name, summary)
            png_sha = record_raw_hash(pixels, actual_sha, label + "/" + name, "actual-digit", summary)
            summary["rawRgbaHashEvidence"]["independentDigitRawHashesWithoutExportedBytes"] += 1
            require(opacity != 0 or (actual_sha == expected_sha == png_sha and error == 0),
                    label + ": opacity-zero digit raw RGBA must also be entirely zero")
            glyph_hashes.append(png_sha)
            sizes.add(size)
            peak = pixels.getchannel("A").getextrema()[1]
            alpha_ceiling = math.ceil(255 * opacity if custom else ((style["color"] >> 24) & 255) * opacity)
            require(peak <= alpha_ceiling and (opacity != 0 or not any(pixels.tobytes())),
                    label + ": glyph color alpha/opacity bound")
            fields = common + [f"digit{digit}", *size, actual_sha, expected_sha, peak]
            csv_rows.append(dict(zip(CSV_FIELDS, map(str, fields))))
        require(len(sizes) == 1, label + ": same-height uniform digit cells")
        digit_width, output_height = next(iter(sizes))
        # Builtin TextPainter metrics can round below a fractional font size
        # (16.25 produces a 16px cell here). Font metrics are verified by the
        # independent Dart painter; Python checks decoded dimensions and fit.
        pixel_height = dart_round(rect["y"] + rect["height"]) - dart_round(rect["y"])
        require(1 <= output_height <= pixel_height,
                label + ": output digit height/paired component bounds")
        if custom:
            require(output_height == math.ceil(style["fontSize"]) and
                    digit_width == math.ceil(output_height * 3 / 5), label + ": 3x5 custom digit output aspect")
            if opacity > .1:
                require(len(set(glyph_hashes)) == 10, label + ": visible custom slots must retain ten distinct images")
        unit = mapping(group["unitImage"], label + " output unit")
        equivalent(unit["source"], component["unitImage"], label + " unit source binding")
        unit_name = f"group-{group_index}-unit.png"
        independent_name = f"group-{group_index}-unit-independent.png"
        require(unit["png"] == unit_name and unit["independentPng"] == independent_name and
                integer(unit["rawSingleResourceIndex"], 1, len(groups)) == group_index + 1 and
                integer(unit["rawResourceType"], 0, 255) == 2,
                label + ": unit resource identity/reference declarations")
        unit_width = integer(unit["width"], 1, 512)
        require(unit["height"] == output_height and type(unit["height"]) is int and
                unit_width == math.ceil(output_height * 7 / 11) and
                unit_width * output_height * 4 <= MAX_IMAGE_BYTES,
                label + ": original 7x11 aspect, same digit height and unit decoded budget")
        for name in (unit_name, independent_name):
            images[name] = png_image(data[name], (unit_width, output_height), label + "/" + name)
            expected_files.add(name)
        actual_sha, expected_sha, declared_error = raw_error_metadata(unit, label + "/" + unit_name, summary)
        require(opacity != 0 or
                (actual_sha == expected_sha == digest(bytes(unit_width * output_height * 4)) and declared_error == 0),
                label + ": opacity-zero unit raw RGBA must also be entirely zero")
        record_raw_hash(images[unit_name], actual_sha, label + "/" + unit_name, "actual-unit", summary)
        record_raw_hash(images[independent_name], expected_sha, label + "/" + independent_name,
                        "independent-unit", summary)
        record_comparison(images[unit_name], images[independent_name], label + "/" + unit_name,
                          summary, declared_error)
        peak = images[unit_name].getchannel("A").getextrema()[1]
        require(peak == integer(unit["peakAlpha"], 0, 255) and peak <= math.ceil(255 * opacity) and
                (opacity != 0 or not any(images[unit_name].tobytes())), label + ": unit peak alpha/opacity")
        fields = common + ["unit", unit_width, output_height, actual_sha, expected_sha, peak]
        csv_rows.append(dict(zip(CSV_FIELDS, map(str, fields))))
        left, top = dart_round(rect["x"]), dart_round(rect["y"])
        rect_width = dart_round(rect["x"] + rect["width"]) - left
        rect_height = dart_round(rect["y"] + rect["height"]) - top
        maximum_width = COUNTS[source] * digit_width + (COUNTS[source] - 1) * spacing + unit_width
        half = math.ceil(maximum_width / 2)
        required_width = maximum_width + int(alignment == "center" and maximum_width % 2 == 1)
        require(required_width <= rect_width and output_height <= rect_height,
                label + ": numeric maximum digit count/spacing/unit bounds")
        x = (left + rect_width if alignment == "right" else
             max(left + half, min(dart_round(left + rect_width / 2), left + rect_width - half))
             if alignment == "center" else left)
        y = top + dart_round((rect_height - output_height) / 2)
        require((anchor["x"], anchor["y"]) == (x, y) and y + output_height <= height,
                label + ": independent integer anchor/height bounds")
        widgets.append({"source": source, "x": x, "y": y, "align": alignment,
                        "leadingZero": padded, "spacing": spacing, "digitWidth": digit_width,
                        "digits": COUNTS[source], "unitWidth": unit_width})
        decoded_pixel_bytes += (10 * digit_width + unit_width) * output_height * 4
    reader = csv.DictReader(io.StringIO(data["numeric-resources.csv"].decode("utf-8"), newline=""))
    require(reader.fieldnames == CSV_FIELDS and list(reader) == csv_rows and
            len(csv_rows) == len(groups) * 11, label + ": exact CSV 10 digits + one unit per group")
    binary = data["candidate.bin"]
    bin_sha = digest(binary)
    require(sha(target["binSha256"], label + " BIN SHA") == bin_sha and
            0 < len(binary) <= MAX_BIN_BYTES, label + ": BIN actual file SHA/size budget")
    report = json_value(data["candidate-report.json"], label + " candidate report")
    require(report["schema"] == "watchfacemaker.bin-candidate.v1" and
            report["candidateOnly"] is True and report["deviceValidated"] is False and
            report["target"]["id"] == target_id and
            report["installation"] == "Do not install. Validate on the named physical device first.",
            label + ": report candidate/target/no-install qualification")
    equivalent(report["target"]["canvas"], target["canvas"], label + " report canvas")
    equivalent(report["target"]["embeddedPreview"], target["embeddedPreview"], label + " report preview")
    equivalent(report["target"]["formatParameters"], {"deviceType": device_type, "headerFlag": 0x800,
               "styleCount": 1, "compressedImages": True, "listLengthExcludesTable": exclude_table},
               label + " target format parameters")
    candidate, budgets = mapping(report["candidate"], label + " candidate"), report["safetyBudgets"]
    require(sha(candidate["sha256"], label + " report BIN SHA") == bin_sha and
            integer(candidate["bytes"], 1, MAX_BIN_BYTES) == len(binary) and
            isinstance(candidate["fileName"], str) and
            safe_name(candidate["fileName"]).endswith(f".{target_id}.candidate.bin"),
            label + ": report candidate SHA/bytes/filename")
    equivalent(budgets, {"encodedBytes": MAX_BIN_BYTES, "decodedResourceBytes": MAX_SCENE_BYTES,
                        "areFirmwareLimits": False}, label + " application safety budgets, not firmware limits")
    decoded_bytes = integer(candidate["decodedResourceBytes"], 1, MAX_SCENE_BYTES, label + " decoded bytes")
    require(decoded_pixel_bytes <= decoded_bytes, label + ": report decoded bytes below declared pixel payload")
    equivalent(report["numericWidgets"], widgets, label + " 12 report numeric widgets/source/options/unit widths")
    equivalent(report["previewSample"], {**PREVIEW_DEFAULTS, **SAMPLES[1]}, label + " report preview sample")
    samples = sequence(target["samples"], label + " samples")
    require(len(samples) == len(SAMPLES), label + ": three preview samples")
    for index, (sample, values) in enumerate(zip(samples, SAMPLES)):
        actual, independent = f"sample-{index}-readback.png", f"sample-{index}-independent.png"
        equivalent(sample["values"], values, label + f" sample {index} values")
        require(sample["readbackPng"] == actual and sample["independentPng"] == independent and
                type(sample["rgbaComparedWithTolerance"]) is int and
                sample["rgbaComparedWithTolerance"] == TOLERANCE,
                label + ": preview pair filenames/tolerance")
        for name in (actual, independent):
            images[name] = png_image(data[name], (width, height), label + "/" + name)
            expected_files.add(name)
        record_comparison(images[actual], images[independent], label + "/" + actual,
                          summary, sample["maximumChannelError"])
    for name, size in (("preview-full.png", (width, height)), ("preview-embedded.png", (pw, ph))):
        images[name] = png_image(data[name], size, label + "/" + name)
    record_comparison(images["preview-full.png"], images["sample-1-independent.png"],
                      label + "/preview-full-vs-independent", summary)
    record_comparison(images["preview-full.png"], images["sample-1-readback.png"],
                      label + "/preview-full-vs-readback", summary)
    if (pw, ph) == (width, height):
        record_comparison(images["preview-embedded.png"], images["preview-full.png"],
                          label + "/embedded-vs-full-same-size", summary)
        record_comparison(images["preview-embedded.png"], images["sample-1-independent.png"],
                          label + "/embedded-vs-independent-same-size", summary)
        record_comparison(images["preview-embedded.png"], images["sample-1-readback.png"],
                          label + "/embedded-vs-readback-same-size", summary)
    require(set(data) == expected_files, label + ": undeclared/missing artifact files")
    require(set(images) == {n for n in data if n.endswith((".png", ".jpg"))},
            label + ": every PNG/JPEG must be decoded")
    pixels = sum(value.width * value.height for value in images.values())
    summary["decodedImagePixels"] += pixels
    require(summary["decodedImagePixels"] <= MAX_TOTAL_IMAGE_PIXELS, "aggregate decoded-image pixel budget")
    target_comparisons = summary["pixelComparisons"][target_start_comparisons:]
    raw_comparisons = summary["rawRgbaHashEvidence"]["declaredRawComparisons"][target_start_raw_comparisons:]
    return {"targetId": target_id, "canvas": target["canvas"], "embeddedPreview": target["embeddedPreview"],
            "candidateOnly": True, "deviceValidated": False, "binSha256": bin_sha, "binBytes": len(binary),
            "decodedResourceBytesDeclared": decoded_bytes, "decodedPixelBytesLowerBound": decoded_pixel_bytes,
            "files": len(data), "pngs": sum(n.endswith(".png") for n in data),
            "candidateBins": sum(n.endswith(".bin") for n in data), "numericGroups": len(groups),
            "digitImages": sum(len(g["digits"]) for g in groups), "unitImages": len(groups),
            "independentUnitImages": len(groups), "csvRows": len(csv_rows),
            "sourceAssets": source_metadata, "canonicalProjectSha256": digest(data["project.json"]),
            "pixelComparisons": len(target_comparisons),
            "maximumChannelError": max(c["maximumChannelError"] for c in target_comparisons),
            "rawRgbaComparisonsDeclared": len(raw_comparisons),
            "maximumDeclaredRawStraightRgbaChannelError": max(c["maximumChannelErrorDeclared"] for c in raw_comparisons),
            "embeddedPreviewComparedAtSameSize": (pw, ph) == (width, height)}


def validate(root, summary):
    summary["phase"] = "sample-tree"
    files = read_tree(root)
    summary.update({"files": len(files), "bytes": sum(map(len, files.values())),
                    "pngs": sum(name.endswith(".png") for name in files),
                    "candidateBins": sum(name.endswith(".bin") for name in files)})
    require("manifest.json" in files, "choose one sample run containing manifest.json; no recursive run discovery")
    require({name.split("/", 1)[0] for name in files} == {"manifest.json", *TARGETS},
            "sample root must contain only manifest.json and the three target directories")
    summary["phase"] = "manifest"
    manifest = json_value(files["manifest.json"], "manifest")
    summary.update({"version": manifest.get("version"), "manifestSha256": digest(files["manifest.json"]),
                    "testsPassed": manifest.get("testsPassed")})
    require(manifest["schema"] == MANIFEST_SCHEMA and manifest["version"] == VERSION,
            "manifest must describe 0.9.16+31 unit-image samples (historical artifacts are not accepted)")
    integer(manifest["testsPassed"], MIN_TESTS, 10000, "manifest dynamic testsPassed")
    utc_time(manifest["createdAtUtc"], "manifest createdAtUtc")
    require(manifest["candidateOnly"] is True and manifest["deviceValidated"] is False and
            isinstance(manifest["oracle"], str) and manifest["oracle"].strip(),
            "manifest candidate qualification/oracle declaration")
    targets = sequence(manifest["targets"], "manifest targets")
    require(len(targets) == len(TARGETS) and
            {target["targetId"] for target in targets} == set(TARGETS), "exactly three distinct target declarations")
    expected = {"manifest.json"}
    for target in targets:
        target_id = target["targetId"]
        summary["phase"] = "target:" + target_id
        prefix = target_id + "/"
        data = {name[len(prefix):]: raw for name, raw in files.items() if name.startswith(prefix)}
        summary["targets"].append(verify_target(target, data, summary))
        expected.update(prefix + name for name in data)
    require(set(files) == expected and summary["candidateBins"] == 3, "exact complete sample file/BIN set")
    summary["phase"] = "unchanged-source-snapshot"
    require(read_tree(root) == files, "sample tree changed during validation; no archive is created")
    hashes = summary["rawRgbaHashEvidence"]
    summary["checks"].update({
        "safeRelativePathsNoTraversalDeviceNamesOrCaseCollisions": True,
        "noSymlinksHardlinksOrReparsePointsIncludingAncestors": True,
        "boundedExactTreeAndUnchangedSourceSnapshot": True,
        "filesSha256CompleteAndRecomputed": True,
        "allPngCrcIendDecodeDimensions": True,
        "sourcePngJpegMimeBytesShaAndDimensions": True,
        "originalUnitAndTenAsymmetric3x5DigitAssets": True,
        "slotCountedSourceTableAndUnitAndSceneBudgets": True,
        "canonicalProjectSourceColorOpacityZeroSpacingAndUnitMetadata": True,
        "reportCandidateTargetPreviewBudgetsAnd12NumericWidgets": True,
        "threePreviewPairsAnd12UnitPairsPerTargetWithinTolerance2": True,
        "numericCsv11OrderedRowsPerGroupMatchesMetadataAndPngAlpha": True,
        "portableJsonEmbeddedAssetsAndWfprojectExactOriginalBytes": True,
        "noLocalHistoryOrRecoveryFieldsOrPaths": True,
        "rawRgbaHashDeclarationsAndErrorMetadataConsistent": True,
        "allDecodedPngHashesEqualDeclaredRawStraightRgba": not hashes["mismatches"],
        "independentDigitRawRgbaHashesRecomputed": False,
        "binStructureParsedByPython": False,
        "archivesNeverExtracted": True,
    })
    summary["verificationLimits"] = [
        "testsPassed and actualBytesReinspected are writer declarations, not a rerun of the Dart suite.",
        "Raw numeric BIN flags, single-resource indexes and raw RGBA resource buffers are checked by the Dart regression, not independently parsed here.",
        "Independent digit rawStraightRgba bytes are absent. Their hashes/error values are syntax- and cross-metadata-checked, not independently recomputed.",
        "Builtin font metrics are measured by the independent Dart TextPainter oracle; Python validates decoded dimensions and fit, not fontSize-to-height equivalence.",
        "For resized 230x328 embedded previews only dimensions/PNG/file SHA are verified here; the original Dart Canvas resize oracle remains Dart evidence.",
    ]
    if hashes["mismatches"]:
        summary["verificationLimits"].append(
            "Decoded PNG/rawStraightRgba hash mismatches are listed individually. No raw byte equivalence is asserted and the RGBA pixel tolerance remains exactly 2.")
    return files


def archive_operation(path, root, files, create, summary):
    archive = filesystem_path(path)
    safe_name(archive.name)  # Reject Windows device/ADS output names before opening anything.
    require(archive != root and root not in archive.parents, "archive must be outside the selected sample tree")
    directory_chain(archive.parent)
    summary["phase"] = "archive-create" if create else "archive-verify"
    summary["archive"] = {"path": display_path(archive), "created": False, "verified": False}
    if create:
        require(not os.path.lexists(archive), "archive already exists; exclusive creation will not overwrite it")
        # ZipFile itself uses mode=x, not a truncating stream opened in mode=w.
        with zipfile.ZipFile(archive, mode="x", compression=zipfile.ZIP_DEFLATED,
                             compresslevel=9, allowZip64=False) as output:
            summary["archive"]["created"] = True
            for name in sorted(files):
                output.writestr(safe_name(name), files[name])
    raw = read_regular(archive, MAX_ARCHIVE_BYTES)
    details = check_zip(raw, files, "candidate archive")
    summary["archive"].update({"sha256": digest(raw), "bytes": len(raw), "verified": True, **details})
    summary["checks"].update({"archiveExclusiveCreate": bool(create),
                              "existingArchiveReadOnly": not create,
                              "zipAllMembersCrcSha256AndSourceByteReadback": True})


def main(argv=None):
    summary = {"schema": SCHEMA, "ok": False, "phase": "initialization", "version": None,
               "sampleDirectory": None, "candidateOnly": True, "deviceValidated": False,
               "archive": None, "targets": [], "pixelComparisons": [], "maximumChannelError": 0,
               "tolerance": TOLERANCE, "decodedImagePixels": 0, "checks": {},
               "rawRgbaHashEvidence": {"decodedPngHashesComputed": 0,
                   "decodedPngHashesEqualDeclaredRawHashes": 0,
                   "independentDigitRawHashesWithoutExportedBytes": 0, "mismatches": [],
                   "declaredRawComparisons": [], "maximumDeclaredRawStraightRgbaChannelError": 0,
                   "digestEqualityIsNotPixelTolerance": True,
                   "rawByteEquivalenceClaimedForMismatches": False}}
    try:
        parser = JsonArgumentParser(description=__doc__)
        parser.add_argument("--samples", required=True, type=Path,
                            help="One completed sample run, containing manifest.json (not its parent)")
        archive_group = parser.add_mutually_exclusive_group()
        archive_group.add_argument("--create-archive", type=Path,
                                   help="Exclusively create a new ZIP outside the samples, then verify it")
        archive_group.add_argument("--archive", type=Path,
                                   help="Verify an existing ZIP read-only against the samples; never overwrite")
        args = parser.parse_args(argv)
        root = filesystem_path(args.samples)
        summary["sampleDirectory"] = display_path(root)
        require(Image is not None, "Pillow is required; run with the project's supplied Python dependencies")
        ImageFile.LOAD_TRUNCATED_IMAGES = False
        files = validate(root, summary)
        if args.create_archive is not None or args.archive is not None:
            archive_operation(args.create_archive if args.create_archive is not None else args.archive,
                              root, files, args.create_archive is not None, summary)
        summary["ok"] = True
        summary["phase"] = "complete"
        summary["status"] = "artifacts-verified-with-explicit-raw-rgba-evidence-limits"
        exit_code = 0
    except Exception as error:
        summary["ok"] = False
        summary["status"] = "failed"
        summary["error"] = {"type": type(error).__name__, "message": str(error)}
        exit_code = 1
    print(json.dumps(summary, ensure_ascii=False, allow_nan=False, indent=2))
    return exit_code


if __name__ == "__main__":
    sys.exit(main())
