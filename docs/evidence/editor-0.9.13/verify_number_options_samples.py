"""Validate generated 0.9.13 evidence; optionally archive it without overwriting.

This checks artifacts and archive integrity. Flutter's actual BIN inspection and
independent glyph/pixel tests remain the evidence for the binary format.
"""
from __future__ import annotations

import argparse
import hashlib
import io
import json
from pathlib import Path
import re
import struct
import zipfile
import zlib

from PIL import Image

TARGETS = {
    "band8pro": (336, 480, 230, 328),
    "band9pro": (336, 480, 230, 328),
    "band10": (212, 520, 212, 520),
}
ARTIFACTS = {
    "candidate.bin", "candidate.sha256", "project.json", "report.json",
    "full.preview.png", "decoded.embedded.png", "oracle.full.png",
    "oracle.embedded.png", "zero.preview.png", "zero.oracle.png",
    "mid.preview.png", "mid.oracle.png", "max.preview.png", "max.oracle.png",
}
COUNTS = {"hour": 2, "minute": 2, "second": 2, "year": 4,
          "month": 2, "day": 2, "battery": 3, "steps": 6}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def png_pixels(data, dimensions):
    require(data[:8] == b"\x89PNG\r\n\x1a\n", "PNG signature")
    offset, kinds = 8, []
    while offset < len(data):
        require(offset + 12 <= len(data), "truncated PNG chunk")
        length = struct.unpack_from(">I", data, offset)[0]
        end = offset + length + 12
        require(end <= len(data), "PNG chunk bounds")
        kind = data[offset + 4:offset + 8]
        payload = data[offset + 8:end - 4]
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
        return image.convert("RGBA").tobytes()


def sources(component):
    kind = component["type"]
    if kind == "time":
        return ["hour", "minute", "second"]
    if kind == "date":
        return ["year", "month", "day"]
    return [{"seconds": "second"}.get(kind, kind)]


def validate(root):
    require(root.is_dir() and not root.is_symlink(), "sample directory missing/symlink")
    manifest_bytes = (root / "manifest.json").read_bytes()
    manifest = json.loads(manifest_bytes)
    require(manifest["schema"] == "watchfacemaker.number-options-evidence.v1", "schema")
    require(manifest["version"] == "0.9.13+28", "version")
    require(manifest["allTestsPassed"] is True and manifest["testsPassed"] == 31,
            "complete 31-case evidence required")
    require(manifest["candidateOnly"] is True and manifest["deviceValidated"] is False,
            "candidate qualification")
    require(manifest["simulationChangesBinBytes"] is False, "immutable BIN")
    require(manifest["alpha"]["intrinsicColorAlpha"] == 128 and
            manifest["alpha"]["opacities"] == [0, 0.01, 0.5, 1], "alpha coverage")
    require(len(manifest["profiles"]) == 3 and
            {p["id"] for p in manifest["profiles"]} == set(TARGETS), "three unique targets")
    files = {"manifest.json": manifest_bytes}
    for profile in manifest["profiles"]:
        target = profile["id"]
        width, height, pw, ph = TARGETS[target]
        require((profile["width"], profile["height"]) == (width, height), "canvas")
        require(profile["embeddedPreview"] == {"width": pw, "height": ph}, "embedded size")
        require(profile["candidateOnly"] is True and profile["deviceValidated"] is False,
                "target qualification")
        require(set(profile["artifactsSha256"]) == ARTIFACTS, "exact artifact set")
        data, pixels = {}, {}
        for name, sha in profile["artifactsSha256"].items():
            require(re.fullmatch(r"[a-f0-9]{64}", sha) is not None, "SHA syntax")
            path = root / target / name
            require(path.is_file() and not path.is_symlink(), "artifact missing/symlink")
            raw = path.read_bytes()
            require(digest(raw) == sha, "SHA mismatch: " + target + "/" + name)
            files[target + "/" + name] = raw
            data[name] = raw
            if name.endswith(".png"):
                size = (pw, ph) if name in {"decoded.embedded.png", "oracle.embedded.png"} else (width, height)
                pixels[name] = png_pixels(raw, size)
        sha = digest(data["candidate.bin"])
        require(profile["candidateSha256"] == sha, "candidate manifest SHA")
        require(data["candidate.sha256"].decode("ascii") == sha + "  candidate.bin\n", "SHA sidecar")
        project = json.loads(data["project.json"])
        require(project["profile"]["id"] == target and
                (project["profile"]["width"], project["profile"]["height"]) == (width, height), "project target")
        require(project["assets"] == [] and project["embeddedAssets"] == {}, "no photo fixture")
        require(not any("history" in key.lower() for key in project), "local history excluded")
        require(len(project["components"]) == 13, "sample component count")
        ordered = sorted(project["components"], key=lambda c: c["layer"])
        description = [{"id": c["id"], "type": c["type"], "format": c["format"],
                        "alignment": c["style"]["alignment"], "leadingZero": c.get("leadingZero", False),
                        "unitText": c.get("unitText"), "opacity": c["style"]["opacity"],
                        "color": c["style"]["color"], "digitSpacing": c["style"]["digitSpacing"]}
                       for c in ordered]
        require(profile["components"] == description, "component manifest metadata")
        report = json.loads(data["report.json"])
        require(report["schema"] == "watchfacemaker.bin-candidate.v1" and
                report["candidateOnly"] is True and report["deviceValidated"] is False, "report qualification")
        require(report["target"]["id"] == target and
                report["target"]["canvas"] == {"width": width, "height": height} and
                report["target"]["embeddedPreview"] == {"width": pw, "height": ph}, "report target")
        require(report["candidate"]["sha256"] == sha and
                report["candidate"]["bytes"] == len(data["candidate.bin"]), "report candidate metadata")
        require(report["candidate"]["fileName"].endswith("." + target + ".candidate.bin"), "candidate filename")
        require(report["installation"].startswith("Do not install."), "installation boundary")
        require(len(data["candidate.bin"]) <= report["safetyBudgets"]["encodedBytes"] and
                report["candidate"]["decodedResourceBytes"] <= report["safetyBudgets"]["decodedResourceBytes"] and
                report["safetyBudgets"]["areFirmwareLimits"] is False, "software budgets")
        expected = []
        for component in ordered:
            kind = component["type"]
            if kind in {"background", "text"}:
                continue
            for source in sources(component):
                options = kind in {"battery", "steps"}
                unit = component.get("unitText", "%" if kind == "battery" else "") if options else ""
                expected.append((source, COUNTS[source], component["style"]["digitSpacing"],
                                 component.get("leadingZero", False) if options else True, bool(unit)))
        require(len(expected) == len(report["numericWidgets"]) == 15, "numeric widget count")
        for widget, (source, count, gap, padding, has_unit) in zip(report["numericWidgets"], expected):
            require((widget["source"], widget["digits"], widget["spacing"], widget["leadingZero"])
                    == (source, count, gap, padding), "numeric semantics")
            require((widget["unitWidth"] > 0) == has_unit, "unit resource metadata")
        for actual, oracle in [("full.preview.png", "oracle.full.png"),
                               ("decoded.embedded.png", "oracle.embedded.png")]:
            require(pixels[actual] == pixels[oracle], "oracle pixel mismatch")
        for sample in ("zero", "mid", "max"):
            require(pixels[sample + ".preview.png"] == pixels[sample + ".oracle.png"], "simulation oracle")
        require(pixels["mid.preview.png"] == pixels["full.preview.png"], "generation sample")
        require(pixels["zero.preview.png"] != pixels["max.preview.png"], "dynamic scene changes")
    actual_paths = set()
    for path in root.rglob("*"):
        require(not path.is_symlink(), "symlink in sample")
        if path.is_file():
            actual_paths.add(path.relative_to(root).as_posix())
    require(actual_paths == set(files), "unlisted/extra files")
    return files, {
        "schema": "watchfacemaker.number-options-archive-summary.v1",
        "version": "0.9.13+28", "sampleDirectory": root.as_posix(),
        "manifestSha256": digest(manifest_bytes), "files": len(files),
        "candidateBins": 3, "pngs": 30, "candidateOnly": True, "deviceValidated": False,
        "checks": {"artifactSha256": True, "pngCrcDecodeDimensions": True,
                   "oraclePixels": True, "projectReportMetadata": True,
                   "exactArtifactSet": True, "noLocalHistory": True},
        "binaryFormatEvidence": "31-case Flutter suite with actual BIN inspection; this script does not parse BIN",
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("sample", type=Path)
    parser.add_argument("--archive", type=Path, help="Create a new ZIP; existing files are never overwritten")
    args = parser.parse_args()
    files, summary = validate(args.sample)
    if args.archive:
        archive = args.archive
        require(not archive.exists() and not archive.is_symlink(), "archive already exists")
        with zipfile.ZipFile(archive, "x", compression=zipfile.ZIP_DEFLATED) as output:
            for name in sorted(files):
                output.writestr(name, files[name])
        with zipfile.ZipFile(archive) as check:
            require(check.testzip() is None, "ZIP CRC")
            require(set(check.namelist()) == set(files) and len(check.namelist()) == len(files), "ZIP entries")
            for name, data in files.items():
                require(check.read(name) == data, "ZIP byte readback")
        raw = archive.read_bytes()
        summary["archive"] = {"path": archive.as_posix(), "bytes": len(raw),
                              "sha256": digest(raw), "entries": len(files)}
        summary["checks"].update({"zipCrc": True, "zipByteReadback": True})
    print(json.dumps(summary, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
