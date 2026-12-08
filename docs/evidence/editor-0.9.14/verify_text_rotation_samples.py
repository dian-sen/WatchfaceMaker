"""Verify 0.9.14 rotation evidence and optionally create a new candidate ZIP.

This validates files, metadata and decoded PNG pixels. Actual BIN structure and
resource readback are checked by the Flutter suite, not by this Python script.
"""
from __future__ import annotations

import argparse
import base64
import hashlib
import io
import json
import math
import os
from pathlib import Path, PurePosixPath
import re
import struct
import zipfile
import zlib

from PIL import Image, ImageChops

VERSION = "0.9.14+29"
TARGETS = {"band8pro": (336, 480, 230, 328),
           "band9pro": (336, 480, 230, 328), "band10": (212, 520, 212, 520)}
BASE_FILES = {
    "candidate.bin", "candidate.sha256", "candidate.report.json",
    "candidate.preview.png", "candidate.embedded.png", "editor.preview.png",
    "direct-canvas.preview.png", "direct-canvas.oracle.png", "oracle.preview.png",
    "oracle.embedded.png", "comparison.oracle-left.actual-right.png",
    "sample.portable.json", "sample.wfproject", "raw/project.json",
}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def no_history(value):
    if isinstance(value, dict):
        require(not any("history" in k.lower() or "recovery" in k.lower() for k in value),
                "local history in exported project")
        for child in value.values():
            no_history(child)
    elif isinstance(value, list):
        for child in value:
            no_history(child)


def png_image(data, dimensions):
    require(data[:8] == b"\x89PNG\r\n\x1a\n", "PNG signature")
    offset, kinds = 8, []
    while offset < len(data):
        require(offset + 12 <= len(data), "truncated PNG chunk")
        length = struct.unpack_from(">I", data, offset)[0]
        end = offset + length + 12
        require(end <= len(data), "PNG chunk bounds")
        kind, payload = data[offset + 4:offset + 8], data[offset + 8:end - 4]
        crc = struct.unpack_from(">I", data, end - 4)[0]
        require(zlib.crc32(kind + payload) & 0xffffffff == crc, "PNG CRC")
        kinds.append(kind)
        offset = end
        if kind == b"IEND":
            require(length == 0 and offset == len(data), "PNG trailing data")
            break
    require(kinds and kinds[0] == b"IHDR" and kinds[-1] == b"IEND", "PNG framing")
    with Image.open(io.BytesIO(data)) as image:
        require(image.format == "PNG" and image.size == dimensions, "PNG dimensions")
        image.load()
        return image.convert("RGBA")


def compare(actual, expected, label, tolerance=2):
    require(actual.size == expected.size, label + ": pixel dimensions")
    difference = ImageChops.difference(actual, expected)
    maximum = max(channel[1] for channel in difference.getextrema())
    require(maximum <= tolerance, label + ": channel error " + str(maximum))
    return {"comparison": label, "maxChannelError": maximum, "tolerance": tolerance}


def dart_round(value):
    require(value >= 0 and math.isfinite(value), "invalid positive geometry")
    return math.floor(value + .5)


def check_zip(raw, files, label):
    with zipfile.ZipFile(io.BytesIO(raw)) as archive:
        require(archive.testzip() is None, label + ": ZIP CRC")
        require(set(archive.namelist()) == set(files) and
                len(archive.namelist()) == len(files), label + ": exact ZIP entries")
        for name, data in files.items():
            require(archive.read(name) == data, label + ": ZIP byte readback " + name)


def filesystem_path(path):
    """Read existing long Windows sample paths without changing host policy."""
    absolute = os.path.abspath(path)
    if os.name == "nt" and not absolute.startswith("\\\\?\\"):
        if absolute.startswith("\\\\"):
            absolute = "\\\\?\\UNC\\" + absolute[2:]
        else:
            absolute = "\\\\?\\" + absolute
    return Path(absolute)


def validate(root):
    display_root = root.as_posix()
    root = filesystem_path(root)
    require(root.is_dir() and not root.is_symlink(), "sample directory missing/symlink")
    manifest_bytes = (root / "manifest.json").read_bytes()
    manifest = json.loads(manifest_bytes)
    manifest_sha = digest(manifest_bytes)
    manifest_sidecar = (root / "manifest.sha256").read_bytes()
    require(manifest_sidecar.decode("ascii") == manifest_sha + "  manifest.json\n", "manifest sidecar")
    require(manifest["schema"] == "watchfacemaker.text-rotation-evidence.v1" and
            manifest["version"] == VERSION, "current manifest identity")
    require(manifest["completeSuite"] is True and manifest["testsPassed"] == 28 and
            manifest["testsPassed"] == manifest["testsScheduled"], "complete suite required")
    require(manifest["testSuite"] == "test/features/maker/maker_text_rotation_test.dart", "test suite")
    require(manifest["generatedAtUtc"].endswith("Z"), "UTC sample identity")
    require(manifest["candidateOnly"] is True and manifest["deviceValidated"] is False,
            "candidate qualification")
    profiles = manifest["profiles"]
    require(len(profiles) == 3 and {p["id"] for p in profiles} == set(TARGETS), "three targets")
    files = {"manifest.json": manifest_bytes, "manifest.sha256": manifest_sidecar}
    hashes, lengths = manifest["artifactsSha256"], manifest["artifactBytes"]
    require(set(hashes) == set(lengths), "hash and size sets")
    for name, sha in hashes.items():
        path_parts = PurePosixPath(name)
        require(not path_parts.is_absolute() and ".." not in path_parts.parts and
                "\\" not in name and ":" not in name, "safe artifact path")
        require(re.fullmatch(r"[a-f0-9]{64}", sha) is not None, "SHA syntax")
        path = root / name
        require(path.is_file() and not path.is_symlink(), "missing/symlink artifact " + name)
        data = path.read_bytes()
        require(digest(data) == sha and len(data) == lengths[name], "SHA/size mismatch " + name)
        files[name] = data
    pixel_checks, expected_files = [], {"manifest.json", "manifest.sha256"}
    for profile in profiles:
        target = profile["id"]
        width, height, pw, ph = TARGETS[target]
        require((profile["width"], profile["height"]) == (width, height), "canvas")
        require(profile["candidateOnly"] is True and profile["deviceValidated"] is False,
                "profile qualification")
        prefix = target + "/"
        data = {name[len(prefix):]: raw for name, raw in files.items() if name.startswith(prefix)}
        require(BASE_FILES <= set(data), "missing target base artifacts")
        project = json.loads(data["raw/project.json"])
        no_history(project)
        require(project["profile"]["id"] == target and
                (project["profile"]["width"], project["profile"]["height"]) == (width, height), "project target")
        components = sorted(project["components"], key=lambda c: c["layer"])
        text = [c for c in components if c["type"] == "text"]
        statics = [c for c in components if c["type"] in {"text", "image"}]
        require(len(text) == 4 and [c["style"]["textRotation"] for c in text] == [0, 90, 180, 270], "four corners")
        require(len(statics) == 5 and len(project["assets"]) == 1, "photo/static fixture")
        require(all(c["style"]["textRotation"] == 0 for c in components if c["type"] != "text"), "text-only rotation")
        description = [{"componentId": c["id"], "rotation": c["style"]["textRotation"],
                        "text": c["text"], "alignment": c["style"]["alignment"],
                        "letterSpacing": c["style"]["letterSpacing"], "opacity": c["style"]["opacity"],
                        "rect": c["rect"]} for c in text]
        require(profile["corners"] == description, "manifest corner metadata")
        asset_files = {a["path"]: data["raw/" + a["path"]] for a in project["assets"]}
        portable = json.loads(data["sample.portable.json"])
        embedded = portable.pop("embeddedAssets")
        require(portable == project, "portable project content")
        require(set(embedded) == {a["id"] for a in project["assets"]}, "portable embedded assets")
        for asset in project["assets"]:
            require(base64.b64decode(embedded[asset["id"]], validate=True) == asset_files[asset["path"]], "portable photo bytes")
        packed_files = {"project.json": None, **asset_files}
        with zipfile.ZipFile(io.BytesIO(data["sample.wfproject"])) as packed:
            require(packed.testzip() is None and len(packed.namelist()) == len(packed_files) and
                    set(packed.namelist()) == set(packed_files), "editable ZIP exact entries/CRC")
            require(json.loads(packed.read("project.json")) == project, "editable ZIP project content")
            for name, raw in asset_files.items():
                require(packed.read(name) == raw, "editable ZIP photo bytes")
        expected = set(BASE_FILES) | {"raw/" + name for name in asset_files}
        for c in statics:
            expected |= {"resources/" + c["id"] + ".actual.png", "resources/" + c["id"] + ".oracle.png"}
        require(set(data) == expected, "exact target artifact set")
        expected_files |= {prefix + name for name in expected}
        sha = digest(data["candidate.bin"])
        require(profile["candidateSha256"] == sha and
                data["candidate.sha256"].decode("ascii") == sha + "  candidate.bin\n", "candidate sidecar")
        report = json.loads(data["candidate.report.json"])
        require(report["schema"] == "watchfacemaker.bin-candidate.v1" and
                report["candidateOnly"] is True and report["deviceValidated"] is False, "report qualification")
        require(report["target"]["id"] == target and report["target"]["canvas"] == {"width": width, "height": height} and
                report["target"]["embeddedPreview"] == {"width": pw, "height": ph}, "report dimensions")
        require(report["candidate"]["sha256"] == sha and report["candidate"]["bytes"] == len(data["candidate.bin"]), "report BIN metadata")
        require(report["candidate"]["fileName"].endswith("." + target + ".candidate.bin") and
                report["installation"].startswith("Do not install."), "installation boundary")
        require(len(data["candidate.bin"]) <= report["safetyBudgets"]["encodedBytes"] and
                report["candidate"]["decodedResourceBytes"] <= report["safetyBudgets"]["decodedResourceBytes"] and
                report["safetyBudgets"]["areFirmwareLimits"] is False, "software budgets")
        require(len(report["numericWidgets"]) == 1, "numeric fixture count")
        number = report["numericWidgets"][0]
        require((number["source"], number["digits"], number["spacing"], number["leadingZero"]) ==
                ("second", 2, 3, True), "unrotated numeric fixture")
        dimensions = {name: (width, height) for name in data if name.endswith(".png")}
        for name in ("candidate.embedded.png", "oracle.embedded.png"):
            dimensions[name] = (pw, ph)
        dimensions["comparison.oracle-left.actual-right.png"] = (width * 2, height)
        for asset in project["assets"]:
            dimensions["raw/" + asset["path"]] = (asset["width"], asset["height"])
        for c in statics:
            rect = c["rect"]
            size = (dart_round(rect["x"] + rect["width"]) - dart_round(rect["x"]),
                    dart_round(rect["y"] + rect["height"]) - dart_round(rect["y"]))
            for kind in ("actual", "oracle"):
                dimensions["resources/" + c["id"] + "." + kind + ".png"] = size
        images = {name: png_image(data[name], size) for name, size in dimensions.items()}
        for actual, oracle in [("candidate.preview.png", "oracle.preview.png"),
                               ("editor.preview.png", "oracle.preview.png"),
                               ("candidate.embedded.png", "oracle.embedded.png"),
                               ("direct-canvas.preview.png", "direct-canvas.oracle.png")]:
            pixel_checks.append(compare(images[actual], images[oracle], prefix + actual))
        for c in statics:
            stem = "resources/" + c["id"]
            pixel_checks.append(compare(images[stem + ".actual.png"], images[stem + ".oracle.png"], prefix + stem))
        board = images["comparison.oracle-left.actual-right.png"]
        compare(board.crop((0, 0, width, height)), images["oracle.preview.png"], "comparison left", 0)
        compare(board.crop((width, 0, width * 2, height)), images["candidate.preview.png"], "comparison right", 0)
    actual_paths = set()
    for path in root.rglob("*"):
        require(not path.is_symlink(), "symlink in sample")
        if path.is_file():
            actual_paths.add(path.relative_to(root).as_posix())
    require(actual_paths == expected_files == set(files), "unlisted/extra sample files")
    return files, {"schema": "watchfacemaker.text-rotation-archive-summary.v1", "version": VERSION,
                   "sampleDirectory": display_root, "manifestSha256": manifest_sha,
                   "modelTests": manifest["testsPassed"], "files": len(files),
                   "candidateBins": sum(n.endswith(".bin") for n in files),
                   "pngs": sum(n.endswith(".png") for n in files),
                   "candidateOnly": True, "deviceValidated": False, "pixelComparisons": pixel_checks,
                   "checks": {"artifactSha256AndBytes": True, "manifestAndCandidateSidecars": True,
                              "pngCrcDecodeDimensions": True, "oraclePixels": True,
                              "portableAndEditableZipAssets": True, "projectReportMetadata": True,
                              "exactArtifactSet": True, "noLocalHistory": True},
                   "binaryFormatEvidence": "Flutter actual BIN inspection and independent pixels; Python does not parse BIN"}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("sample", type=Path)
    parser.add_argument("--archive", type=Path, help="Create new ZIP; existing files are never overwritten")
    parser.add_argument("--check-archive", type=Path, help="Read and verify an existing ZIP")
    args = parser.parse_args()
    require(not (args.archive and args.check_archive), "choose create or read-only archive check")
    files, summary = validate(args.sample)
    archive = args.archive or args.check_archive
    if args.archive:
        require(not archive.exists() and not archive.is_symlink(), "archive already exists")
        with zipfile.ZipFile(archive, "x", compression=zipfile.ZIP_DEFLATED) as output:
            for name in sorted(files):
                output.writestr(name, files[name])
    if archive:
        require(archive.is_file() and not archive.is_symlink(), "archive missing/symlink")
        raw = archive.read_bytes()
        check_zip(raw, files, "candidate archive")
        summary["archive"] = {"path": archive.as_posix(), "bytes": len(raw),
                              "sha256": digest(raw), "entries": len(files)}
        summary["checks"].update({"zipCrc": True, "zipByteReadback": True})
    print(json.dumps(summary, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
