"""Verify and archive three source/adapted candidate pairs, not hardware compatibility.

Generate the inputs with MAKER_ADAPTATION_SAMPLE_DIR and the Flutter adaptation
regressions first. This tool checks evidence integrity and independent-copy
geometry; it does not replace the Dart BIN parser or certify a physical device.
"""
import argparse
import base64
import binascii
import hashlib
import io
import json
import math
from pathlib import Path
import re
import struct
import zipfile
import zlib

TARGETS = {
    "band8pro": {"canvas": (336, 480), "preview": (230, 328), "deviceType": 11, "tableExcluded": False},
    "band9pro": {"canvas": (336, 480), "preview": (230, 328), "deviceType": 367, "tableExcluded": True},
    "band10": {"canvas": (212, 520), "preview": (212, 520), "deviceType": 466, "tableExcluded": False},
}
SOURCES = {"hour", "minute", "second", "year", "month", "day", "battery", "steps"}
VERSION = "0.9.9+24"
SUFFIXES = ("candidate.bin", "preview.png", "embedded.png", "report.json", "project.json", "wfproject")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def _unique_object(pairs):
    value = {}
    for key, item in pairs:
        require(key not in value, f"Duplicate JSON key: {key}")
        value[key] = item
    return value


def parse_json(data):
    try:
        value = json.loads(data.decode("utf-8"), object_pairs_hook=_unique_object)
    except (UnicodeDecodeError, json.JSONDecodeError) as error:
        raise ValueError("Invalid UTF-8 JSON") from error
    require(isinstance(value, dict), "Expected a JSON object")
    return value


def png_size(data):
    require(data[:8] == b"\x89PNG\r\n\x1a\n", "Invalid PNG signature")
    position = 8
    dimensions = None
    has_image = False
    while position < len(data):
        require(position + 12 <= len(data), "Truncated PNG chunk")
        length = struct.unpack_from(">I", data, position)[0]
        end = position + 12 + length
        require(end <= len(data), "Truncated PNG data")
        kind = data[position + 4:position + 8]
        payload = data[position + 8:position + 8 + length]
        crc = struct.unpack_from(">I", data, position + 8 + length)[0]
        require(zlib.crc32(kind + payload) & 0xFFFFFFFF == crc, "PNG CRC mismatch")
        if dimensions is None:
            require(kind == b"IHDR" and length == 13, "Invalid PNG IHDR")
            dimensions = struct.unpack_from(">II", payload)
            require(all(0 < size <= 4096 for size in dimensions), "Invalid PNG dimensions")
        elif kind == b"IHDR":
            raise ValueError("Duplicate PNG IHDR")
        has_image = has_image or kind == b"IDAT"
        position = end
        if kind == b"IEND":
            require(length == 0 and has_image and end == len(data), "Invalid PNG ending")
            return dimensions
    raise ValueError("Missing PNG IEND")


def _read(path, source, files):
    require(path.is_file() and not path.is_symlink(), f"Not a regular evidence file: {path}")
    data = path.read_bytes()
    key = path.relative_to(source).as_posix()
    require(key not in files, f"Duplicate evidence path: {key}")
    files[key] = data
    return data


def _verify_entry(source, folder, label, expected_profile, files):
    data = {suffix: _read(folder / f"{label}.{suffix}", source, files) for suffix in SUFFIXES}
    report = parse_json(data["report.json"])
    require(report.get("schema") == "watchfacemaker.bin-candidate.v1", "Unexpected candidate report schema")
    require(report.get("candidateOnly") is True and report.get("deviceValidated") is False,
            "Invalid validation claim")
    target = report["target"]
    require(target["id"] == expected_profile and expected_profile in TARGETS, "Target mismatch")
    facts = TARGETS[expected_profile]
    require(target["canvas"] == dict(zip(("width", "height"), facts["canvas"])), "Target canvas mismatch")
    require(target["embeddedPreview"] == dict(zip(("width", "height"), facts["preview"])),
            "Embedded preview target mismatch")
    require(target["formatParameters"] == {
        "deviceType": facts["deviceType"], "headerFlag": 0x800, "styleCount": 1,
        "compressedImages": True, "listLengthExcludesTable": facts["tableExcluded"],
    }, "Target format parameters mismatch")
    candidate = report["candidate"]
    filename = candidate["fileName"]
    require(isinstance(filename, str) and re.fullmatch(r"[0-9]+\." + re.escape(expected_profile)
            + r"\.candidate\.bin", filename) is not None, "Unsafe candidate filename")
    binary = data["candidate.bin"]
    require(type(candidate["bytes"]) is int and len(binary) == candidate["bytes"]
            and digest(binary) == candidate["sha256"], "Candidate digest mismatch")
    require(0 < len(binary) <= 3584 * 1024, "Candidate exceeds application safety budget")
    require(png_size(data["preview.png"]) == facts["canvas"], "Preview dimensions mismatch")
    require(png_size(data["embedded.png"]) == facts["preview"], "Embedded preview dimensions mismatch")
    require(set(report["previewSample"]) == SOURCES and
            {widget["source"] for widget in report["numericWidgets"]} == SOURCES,
            "Expected all eight numeric sources in this evidence fixture")
    require(report["safetyBudgets"]["areFirmwareLimits"] is False and
            "Do not install." in report["installation"], "Missing non-installable safety notice")

    portable = parse_json(data["project.json"])
    require(portable["schemaVersion"] == 2 and portable["profile"]["id"] == expected_profile,
            "Project profile mismatch")
    require((portable["profile"]["width"], portable["profile"]["height"]) == facts["canvas"],
            "Project canvas mismatch")
    require(portable["name"] == candidate["faceName"], "Project and candidate names differ")
    require("localRestorePoints" not in portable, "Portable project must not include local history")
    assets = portable["assets"]
    require(len(assets) > 0 and len({asset["id"] for asset in assets}) == len(assets), "Invalid asset IDs")
    embedded = portable["embeddedAssets"]
    require(set(embedded) == {asset["id"] for asset in assets}, "Embedded asset set mismatch")
    asset_bytes = {}
    for asset in assets:
        sha = asset["sha256"]
        require(isinstance(sha, str) and re.fullmatch(r"[a-f0-9]{64}", sha) is not None
                and asset["mimeType"] == "image/png" and asset["path"] == f"assets/{sha}.png",
                "Unsafe or inconsistent asset path")
        try:
            raw = base64.b64decode(embedded[asset["id"]], validate=True)
        except (binascii.Error, ValueError) as error:
            raise ValueError("Invalid embedded asset base64") from error
        require(type(asset["bytes"]) is int and len(raw) == asset["bytes"] and digest(raw) == sha,
                "Embedded asset digest mismatch")
        require(png_size(raw) == (asset["width"], asset["height"]), "Embedded asset dimensions mismatch")
        require(asset["path"] not in asset_bytes, "Duplicate asset path")
        asset_bytes[asset["path"]] = raw

    raw_folder = folder / f"{label}-project"
    require(raw_folder.is_dir() and not raw_folder.is_symlink(), "Invalid raw project folder")
    expected_paths = {"project.json", "assets", *asset_bytes}
    entries = list(raw_folder.rglob("*"))
    require(all(not path.is_symlink() for path in entries), "Symlink in raw project evidence")
    require({path.relative_to(raw_folder).as_posix() for path in entries} == expected_paths,
            "Unexpected raw project entries")
    manifest = parse_json(_read(raw_folder / "project.json", source, files))
    require("embeddedAssets" not in manifest and "localRestorePoints" not in manifest,
            "Raw project must not include embedded assets or local history")
    require(manifest == {key: value for key, value in portable.items() if key != "embeddedAssets"},
            "Portable and raw project manifests differ")
    for path, raw in asset_bytes.items():
        require(_read(raw_folder / path, source, files) == raw, "Raw asset digest mismatch")
    try:
        with zipfile.ZipFile(io.BytesIO(data["wfproject"])) as package:
            infos = package.infolist()
            require(len(infos) == len(asset_bytes) + 1 and
                    {info.filename for info in infos} == {"project.json", *asset_bytes},
                    "Unexpected engineering ZIP entries")
            require(all(not info.is_dir() and not info.flag_bits & 1 and
                        info.compress_type == zipfile.ZIP_STORED for info in infos),
                    "Unsafe engineering ZIP metadata")
            require(package.testzip() is None, "Engineering ZIP CRC failed")
            require(parse_json(package.read("project.json")) == manifest, "Engineering ZIP project differs")
            for path, raw in asset_bytes.items():
                require(package.read(path) == raw, "Engineering ZIP asset differs")
    except zipfile.BadZipFile as error:
        raise ValueError("Invalid engineering ZIP") from error
    return manifest


def _check_transform(original, adapted, target):
    require(original["id"] != adapted["id"], "Adapted project must have an independent ID")
    suffix = " 适配版"
    prefix = ""
    for rune in original["name"]:
        if len((prefix + rune + suffix).encode("utf-8")) > 60:
            break
        prefix += rune
    require(adapted["name"] == prefix + suffix, "Adapted project name mismatch")
    ignored = {"id", "name", "profile", "updatedAt", "components"}
    require({key: value for key, value in original.items() if key not in ignored} ==
            {key: value for key, value in adapted.items() if key not in ignored},
            "Adaptation changed source metadata or assets")
    source_size = (original["profile"]["width"], original["profile"]["height"])
    target_size = TARGETS[target]["canvas"]
    scale = min(target_size[0] / source_size[0], target_size[1] / source_size[1])
    dx = max(0.0, (target_size[0] - source_size[0] * scale) / 2)
    dy = max(0.0, (target_size[1] - source_size[1] * scale) / 2)
    require(len(original["components"]) == len(adapted["components"]), "Component count differs")
    for old, new in zip(original["components"], adapted["components"]):
        require({key: value for key, value in old.items() if key not in {"rect", "style"}} ==
                {key: value for key, value in new.items() if key not in {"rect", "style"}},
                "Component fields, crop or ordering changed")
        rect = new["rect"]
        require(all(isinstance(value, (int, float)) and not isinstance(value, bool)
                    and math.isfinite(value) for value in rect.values()), "Nonfinite geometry")
        require(rect["x"] >= 0 and rect["y"] >= 0 and rect["width"] >= .01 and rect["height"] >= .01
                and rect["x"] + rect["width"] <= target_size[0]
                and rect["y"] + rect["height"] <= target_size[1], "Adapted geometry is out of bounds")
        expected = ({"x": 0, "y": 0, "width": target_size[0], "height": target_size[1]}
                    if old["type"] == "background" else {
                        "x": dx + old["rect"]["x"] * scale, "y": dy + old["rect"]["y"] * scale,
                        "width": old["rect"]["width"] * scale, "height": old["rect"]["height"] * scale})
        require(set(rect) == set(expected) and all(math.isclose(rect[key], value, rel_tol=0, abs_tol=1e-8)
                for key, value in expected.items()), "Adapted geometry mismatch")
        style = dict(old["style"])
        if old["type"] not in {"background", "image"}:
            style["fontSize"] *= scale
        style["cornerRadius"] *= scale
        require(set(new["style"]) == set(style) and all(
            math.isclose(new["style"][key], value, rel_tol=0, abs_tol=1e-8)
            if key in {"fontSize", "cornerRadius"} else new["style"][key] == value
            for key, value in style.items()), "Adapted style mismatch")
    return {"scale": scale, "offsetX": dx, "offsetY": dy, "background": "fill; normalized crop preserved"}


def validate(source):
    source = Path(source)
    require(source.is_dir() and not source.is_symlink(), "Invalid evidence source directory")
    source = source.resolve(strict=True)
    require({path.name for path in source.iterdir()} == set(TARGETS), "Expected exactly three candidate targets")
    groups = []
    files = {}
    for target in sorted(TARGETS):
        folder = source / target
        require(folder.is_dir() and not folder.is_symlink(), "Invalid target folder")
        names = {f"{label}.{suffix}" for label in ("source", "adapted") for suffix in SUFFIXES}
        names.update({"source-project", "adapted-project"})
        require({path.name for path in folder.iterdir()} == names, "Unexpected or missing target entries")
        source_profile = "band8pro" if target == "band9pro" else "band9pro"
        start = set(files)
        original = _verify_entry(source, folder, "source", source_profile, files)
        adapted = _verify_entry(source, folder, "adapted", target, files)
        transform = _check_transform(original, adapted, target)
        records = [{"path": path, "bytes": len(files[path]), "sha256": digest(files[path])}
                   for path in sorted(set(files) - start)]
        groups.append({"target": target, "sourceProfile": source_profile,
                       "sourceId": original["id"], "adaptedId": adapted["id"],
                       "transform": transform, "files": records})
    return source, groups, files


def package(source, archive):
    source = Path(source)
    archive = Path(archive).resolve()
    require(not archive.exists(), "Archive already exists; use a new destination")
    require(not archive.is_relative_to(source.resolve()), "Archive must be outside the sample directory")
    require(not (source / "manifest.json").exists(), "Manifest already exists; use fresh samples")
    source, groups, files = validate(source)
    manifest = {"schema": "watchfacemaker.adaptation-evidence.v1", "version": VERSION,
                "candidateOnly": True, "deviceValidated": False,
                "installation": "Do not install. Physical-device compatibility is unverified.",
                "checks": ["candidate SHA-256 and bytes", "PNG dimensions and CRC", "eight numeric sources",
                           "embedded/raw/ZIP asset equality", "independent adaptation geometry and style",
                           "archive readback SHA-256 and CRC"], "groups": groups}
    manifest_bytes = (json.dumps(manifest, ensure_ascii=False, indent=2) + "\n").encode("utf-8")
    with (source / "manifest.json").open("xb") as output:
        output.write(manifest_bytes)
    files["manifest.json"] = manifest_bytes
    archive.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(archive, "x", compression=zipfile.ZIP_DEFLATED, compresslevel=6) as output:
        for path, data in sorted(files.items()):
            output.writestr(path, data)
    with zipfile.ZipFile(archive) as output:
        require(output.testzip() is None and len(output.infolist()) == len(files)
                and set(output.namelist()) == set(files), "Archive integrity failed")
        for path, data in files.items():
            raw = output.read(path)
            require(len(raw) == len(data) and digest(raw) == digest(data), "Archived digest mismatch")
    raw = archive.read_bytes()
    return {"schema": manifest["schema"], "version": VERSION, "groups": len(groups), "files": len(files),
            "archive": str(archive), "bytes": len(raw), "sha256": digest(raw),
            "candidateOnly": True, "deviceValidated": False}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="Fresh completed MAKER_ADAPTATION_SAMPLE_DIR")
    parser.add_argument("archive", type=Path, help="New ZIP destination outside the sample directory")
    arguments = parser.parse_args()
    print(json.dumps(package(arguments.source, arguments.archive), ensure_ascii=False))
