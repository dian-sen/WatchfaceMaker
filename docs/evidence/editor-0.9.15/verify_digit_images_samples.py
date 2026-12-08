"""Verify 0.9.15 digit-image evidence; optionally create a fresh candidate ZIP.

Python checks metadata, files, decoded PNGs and exported editable projects.
Actual BIN structure, property bytes and resource readback belong to the Flutter
suite test/features/maker/maker_digit_images_test.dart; Python does not parse BIN.
"""
from __future__ import annotations

import argparse
import base64
import csv
import hashlib
import io
import json
import math
import os
from pathlib import Path, PurePosixPath
import re
import stat
import struct
import zipfile
import zlib

from PIL import Image, ImageChops

VERSION = "0.9.15+30"
TARGETS = {"band8pro": (336, 480, 230, 328),
           "band9pro": (336, 480, 230, 328), "band10": (212, 520, 212, 520)}
COUNTS = {"hour": 2, "minute": 2, "second": 2, "year": 4,
          "month": 2, "day": 2, "battery": 3, "steps": 6}
CODES = {"hour": "0811", "minute": "1011", "second": "1811", "year": "0812",
         "month": "1012", "day": "1812", "battery": "0841", "steps": "0821"}
SAMPLES = [dict(zip(COUNTS, values)) for values in (
    (0, 0, 0, 1, 1, 1, 0, 0), (9, 8, 7, 2026, 6, 5, 7, 42),
    (23, 59, 59, 9999, 12, 31, 100, 999999))]
ROWS = [("time", "HH:mm", "left", False, None, ["hour", "minute"]),
        ("time", "HH:mm:ss", "center", False, None, ["hour", "minute", "second"]),
        ("seconds", "", "right", False, None, ["second"]),
        ("date", "yyyy-MM-dd", "right", False, None, ["year", "month", "day"]),
        ("date", "dd/MM", "left", False, None, ["day", "month"]),
        ("battery", "", "center", True, "mAh", ["battery"]),
        ("steps", "", "right", False, "km", ["steps"]),
        ("battery", "", "left", False, "", ["battery"]),
        ("steps", "", "center", True, "", ["steps"])]
BASE_FILES = {"candidate.bin", "candidate-report.json", "preview-full.png",
              "preview-embedded.png", "project.json", "portable-project.json",
              "portable-project.zip", "numeric-resources.csv"}
CSV_FIELDS = ("group,component,source,code,count,x,y,alignment,leadingZero,"
              "digitSpacing,digit,width,height,rgbaSha256,peakAlpha").split(",")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def sha(value):
    require(isinstance(value, str) and re.fullmatch(r"[a-f0-9]{64}", value), "SHA syntax")
    return value


def integer(value, low=0, high=None):
    require(type(value) is int and value >= low and (high is None or value <= high),
            "integer/budget: " + str(value))
    return value


def no_history(value):
    if isinstance(value, dict):
        require(not any("history" in k.lower() or "recovery" in k.lower() for k in value),
                "local history/recovery in export")
        for child in value.values():
            no_history(child)
    elif isinstance(value, list):
        for child in value:
            no_history(child)


def json_value(raw):
    def object_pairs(pairs):
        result = {}
        for key, value in pairs:
            require(key not in result, "duplicate JSON key " + key)
            result[key] = value
        return result
    value = json.loads(raw, object_pairs_hook=object_pairs)
    no_history(value)
    return value


def safe_name(name):
    require(isinstance(name, str) and name and not PurePosixPath(name).is_absolute() and
            not re.search(r'[\x00-\x1f<>:"\\|?*]', name), "unsafe path " + str(name))
    for part in name.split("/"):
        require(part not in {"", ".", ".."} and not part.endswith((" ", ".")) and
                not re.fullmatch(r"(?i)(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\..*)?", part) and
                "history" not in part.lower() and "recovery" not in part.lower(),
                "unsafe/history path " + name)
    return name


def filesystem_path(path):
    """Use Windows long paths without changing the machine's path policy."""
    absolute = os.path.abspath(path)
    if os.name == "nt" and not absolute.startswith("\\\\?\\"):
        absolute = "\\\\?\\UNC\\" + absolute[2:] if absolute.startswith("\\\\") else "\\\\?\\" + absolute
    return Path(absolute)


def no_link(path):
    info = path.lstat()
    require(not stat.S_ISLNK(info.st_mode) and
            not getattr(info, "st_file_attributes", 0) & 0x400,
            "symlink/reparse point " + str(path))
    return info


def read_tree(root):
    for ancestor in (root, *root.parents):
        require(stat.S_ISDIR(no_link(ancestor).st_mode), "sample directory missing")
    files, directories, folded = {}, set(), set()

    def visit(directory):
        with os.scandir(directory) as entries:
            for entry in entries:
                path = Path(entry.path)
                name = safe_name(path.relative_to(root).as_posix())
                require(name.casefold() not in folded, "case-aliased path " + name)
                folded.add(name.casefold())
                mode = no_link(path).st_mode
                if stat.S_ISDIR(mode):
                    directories.add(name)
                    visit(path)
                else:
                    require(stat.S_ISREG(mode), "nonregular artifact " + name)
                    files[name] = path.read_bytes()
    visit(root)
    expected_dirs = {str(parent) for name in files for parent in PurePosixPath(name).parents
                     if str(parent) != "."}
    require(directories == expected_dirs, "extra/empty sample directories")
    return files


def png_image(raw, size, label):
    require(raw[:8] == b"\x89PNG\r\n\x1a\n", label + ": PNG signature")
    offset, kinds = 8, []
    while offset < len(raw):
        require(offset + 12 <= len(raw), label + ": truncated PNG chunk")
        length = struct.unpack_from(">I", raw, offset)[0]
        end = offset + length + 12
        require(end <= len(raw), label + ": PNG chunk bounds")
        kind, payload = raw[offset + 4:offset + 8], raw[offset + 8:end - 4]
        require(re.fullmatch(b"[A-Za-z]{4}", kind) and
                zlib.crc32(kind + payload) & 0xffffffff == struct.unpack_from(">I", raw, end - 4)[0],
                label + ": PNG chunk/CRC")
        kinds.append(kind)
        if kind == b"IHDR":
            require(len(kinds) == 1 and length == 13 and
                    struct.unpack_from(">II", payload) == size, label + ": PNG IHDR/dimensions")
        offset = end
        if kind == b"IEND":
            require(length == 0 and offset == len(raw), label + ": PNG trailing data")
            break
    require(kinds and kinds[0] == b"IHDR" and kinds[-1] == b"IEND" and b"IDAT" in kinds,
            label + ": PNG framing/IEND")
    with Image.open(io.BytesIO(raw)) as image:
        require(image.format == "PNG" and image.size == size and
                getattr(image, "n_frames", 1) == 1, label + ": PNG decode/dimensions")
        image.load()
        return image.convert("RGBA")


def compare(actual, expected, label):
    require(actual.size == expected.size, label + ": comparison dimensions")
    maximum = max(high for low, high in ImageChops.difference(actual, expected).getextrema())
    require(maximum <= 2, label + ": RGBA channel error " + str(maximum))
    return {"comparison": label, "pixels": actual.width * actual.height,
            "rgbaChannels": actual.width * actual.height * 4,
            "maxChannelError": maximum, "tolerance": 2}


def check_zip(raw, files, label):
    with zipfile.ZipFile(io.BytesIO(raw)) as archive:
        entries = archive.infolist()
        require(len(entries) == len(files) and {i.filename for i in entries} == set(files),
                label + ": exact ZIP entries")
        for entry in entries:
            name = safe_name(entry.filename)
            mode = entry.external_attr >> 16
            require(not entry.is_dir() and stat.S_IFMT(mode) in {0, stat.S_IFREG} and
                    not entry.flag_bits & 1, label + ": ZIP symlink/encryption")
            data = archive.read(entry)
            require(data == files[name] and entry.file_size == len(data) and
                    zlib.crc32(data) & 0xffffffff == entry.CRC, label + ": ZIP byte/CRC " + name)
        require(archive.testzip() is None, label + ": ZIP CRC")


def verify_target(target, data):
    target_id = target["targetId"]
    width, height, pw, ph = TARGETS[target_id]
    require(target["canvas"] == {"width": width, "height": height} and
            target["embeddedPreview"] == {"width": pw, "height": ph}, target_id + ": dimensions")
    require(target["candidateOnly"] is True and target["deviceValidated"] is False and
            target["actualBytesReinspected"] is True, target_id + ": candidate qualification")
    expected = set(BASE_FILES)
    expected |= {f"sample-{i}-{kind}.png" for i in range(3) for kind in ("readback", "independent")}
    if "candidate.sha256" in data:
        expected.add("candidate.sha256")
    project = json_value(data["project.json"])
    require(target["portableProjects"] == {"json": "portable-project.json",
            "zip": "portable-project.zip", "completeProjectRoundTripVerifiedInFreshRepositories": True},
            target_id + ": portable project declarations")
    require(project["format"] == "watchface-maker" and project["schemaVersion"] == 2 and
            project["profile"]["id"] == target_id and
            (project["profile"]["width"], project["profile"]["height"]) == (width, height),
            target_id + ": project identity")
    assets = project["assets"]
    require(len(assets) == 10 and len({a["id"] for a in assets}) == 10 and
            len({a["path"] for a in assets}) == 10, target_id + ": ten unique source assets")
    assets_by_id = {a["id"]: a for a in assets}
    asset_files, images = {}, {}
    for asset in assets:
        name = safe_name(asset["path"])
        raw = data[name]
        require(name == "assets/" + sha(asset["sha256"]) + ".png" and
                digest(raw) == asset["sha256"] and len(raw) == integer(asset["bytes"], 1, 1024 * 1024) and
                asset["mimeType"] == "image/png", target_id + ": raw asset SHA/size/MIME")
        size = (integer(asset["width"], 1, 512), integer(asset["height"], 1, 512))
        images[name] = png_image(raw, size, target_id + "/" + name)
        asset_files[name] = raw
        expected.add(name)
    require(target["sourceAssets"] == [
        {"id": a["id"], "file": a["path"], "bytes": a["bytes"], "sha256": a["sha256"],
         "width": a["width"], "height": a["height"]} for a in assets],
        target_id + ": manifest/raw source asset declarations")
    portable = json_value(data["portable-project.json"])
    embedded = portable.pop("embeddedAssets")
    require(portable == project and set(embedded) == set(assets_by_id), target_id + ": portable project/assets")
    for asset in assets:
        require(base64.b64decode(embedded[asset["id"]], validate=True) == asset_files[asset["path"]],
                target_id + ": portable/raw asset bytes")
    check_zip(data["portable-project.zip"], {"project.json": data["project.json"], **asset_files},
              target_id + ": editable project")
    components = sorted(project["components"], key=lambda c: c["layer"])
    require(len(components) == 10 and components[0]["type"] == "background" and
            components[0]["style"]["color"] == 0xff203040, target_id + ": fixture background/rows")
    groups, group_index, csv_rows, widgets = target["groups"], 0, [], []
    require(target["orderedSourceTables"] == [
        {"componentId": c["id"], "assetIds0Through9": c["digitImages"]["assetIds"]}
        for c in project["components"] if c.get("digitImages") is not None],
        target_id + ": manifest/raw ordered source tables")
    require(len(groups) == sum(len(row[5]) for row in ROWS), target_id + ": numeric group count")
    for row_index, (component, row) in enumerate(zip(components[1:], ROWS)):
        kind, fmt, alignment, padded, unit, sources = row
        style, table = component["style"], component["digitImages"]
        require(component["id"] == f"row{row_index}" and component["visible"] is True and
                (component["type"], component["format"], style["alignment"], component.get("unitText")) ==
                (kind, fmt, alignment, unit) and component.get("leadingZero", False) is padded and
                integer(style["digitSpacing"]) == row_index % 3, target_id + ": raw component options")
        refs = table["assetIds"]
        require(refs == [f"digit{i}" for i in range(10)] and
                all(ref in assets_by_id for ref in refs), target_id + ": ten ordered slot refs")
        source_size = (integer(table["width"], 1, 512), integer(table["height"], 1, 512))
        require(all((assets_by_id[ref]["width"], assets_by_id[ref]["height"]) == source_size for ref in refs),
                target_id + ": slot dimensions")
        # Charge each slot, including repeated references, rather than unique assets.
        require(sum(integer(assets_by_id[ref]["bytes"], 1, 1024 * 1024) for ref in refs) <= 8 * 1024 * 1024,
                target_id + ": 8 MiB slot-counted table budget")
        for source in sources:
            group = groups[group_index]
            anchor, cells = group["anchor"], group["digits"]
            expected_zero = len(sources) > 1 or kind == "seconds" or padded
            require((group["componentId"], group["source"], integer(group["count"]),
                     integer(group["digitSpacing"]), anchor["alignment"]) ==
                    (component["id"], source, COUNTS[source], style["digitSpacing"],
                     "left" if len(sources) > 1 else alignment) and
                    group["leadingZero"] is expected_zero, target_id + ": group source/count/gap/zero")
            integer(anchor["x"], 0, width)
            integer(anchor["y"], 0, height)
            require(len(cells) == 10, target_id + ": ten glyph cells")
            sizes = set()
            for digit, cell in enumerate(cells):
                name = f"group-{group_index}-digit-{digit}.png"
                require(integer(cell["digit"], 0, 9) == digit and cell["png"] == name and
                        cell["rgbaMatchesIndependentOracle"] is True, target_id + ": ordered glyph identity")
                size = (integer(cell["width"], 1, 512), integer(cell["height"], 1, 512))
                glyph = png_image(data[name], size, target_id + "/" + name)
                rgba_hash = digest(glyph.tobytes())
                require(rgba_hash == sha(cell["rgbaSha256"]) == sha(cell["expectedRgbaSha256"]),
                        target_id + "/" + name + ": PNG/actual/independent RGBA SHA")
                images[name] = glyph
                expected.add(name)
                sizes.add(size)
                fields = [group_index, component["id"], source, CODES[source], COUNTS[source],
                          anchor["x"], anchor["y"], anchor["alignment"], str(expected_zero).lower(),
                          style["digitSpacing"], digit, *size, rgba_hash, glyph.getchannel("A").getextrema()[1]]
                csv_rows.append(dict(zip(CSV_FIELDS, map(str, fields))))
            require(len(sizes) == 1, target_id + ": uniform group cells")
            cell_width, cell_height = next(iter(sizes))
            require(cell_width == math.ceil(cell_height * source_size[0] / source_size[1]) and
                    cell_height >= math.ceil(style["fontSize"]), target_id + ": source-aspect glyph size")
            marker = group["unit"]
            if len(sources) == 1 and unit:
                require(integer(marker["width"], 1, width) and marker["height"] == cell_height,
                        target_id + ": unit dimensions")
                sha(marker["rgbaSha256"])
            else:
                require(marker is None, target_id + ": unexpected unit")
            widgets.append({"source": source, "x": anchor["x"], "y": anchor["y"],
                            "align": anchor["alignment"], "leadingZero": expected_zero,
                            "spacing": style["digitSpacing"], "digitWidth": cell_width,
                            "digits": COUNTS[source], "unitWidth": marker["width"] if marker else 0})
            group_index += 1
    reader = csv.DictReader(io.StringIO(data["numeric-resources.csv"].decode("utf-8")))
    require(reader.fieldnames == CSV_FIELDS and list(reader) == csv_rows, target_id + ": CSV numeric resources")
    bin_sha = digest(data["candidate.bin"])
    require(sha(target["binSha256"]) == bin_sha and data["candidate.bin"], target_id + ": BIN SHA/bytes")
    if "candidate.sha256" in data:
        require(data["candidate.sha256"].decode("ascii") == bin_sha + "  candidate.bin\n",
                target_id + ": BIN SHA sidecar")
    report = json_value(data["candidate-report.json"])
    require(report["schema"] == "watchfacemaker.bin-candidate.v1" and
            report["candidateOnly"] is True and report["deviceValidated"] is False and
            report["target"]["id"] == target_id and report["target"]["canvas"] == target["canvas"] and
            report["target"]["embeddedPreview"] == target["embeddedPreview"], target_id + ": report identity")
    candidate, budgets = report["candidate"], report["safetyBudgets"]
    require(sha(candidate["sha256"]) == bin_sha and integer(candidate["bytes"], 1) == len(data["candidate.bin"]) and
            candidate["fileName"].endswith("." + target_id + ".candidate.bin") and
            report["installation"].startswith("Do not install."), target_id + ": report BIN metadata")
    require(candidate["bytes"] <= integer(budgets["encodedBytes"], 1) and
            integer(candidate["decodedResourceBytes"], 1) <= integer(budgets["decodedResourceBytes"], 1) and
            budgets["areFirmwareLimits"] is False and report["numericWidgets"] == widgets and
            report["previewSample"] == SAMPLES[1], target_id + ": report options/software budgets")
    checks = []
    require(len(target["samples"]) == 3, target_id + ": three samples")
    for index, sample in enumerate(target["samples"]):
        actual, independent = f"sample-{index}-readback.png", f"sample-{index}-independent.png"
        require(sample["values"] == SAMPLES[index] and sample["readbackPng"] == actual and
                sample["independentPng"] == independent and sample["matchesIndependentOracle"] is True,
                target_id + ": sample metadata")
        for name in (actual, independent):
            images[name] = png_image(data[name], (width, height), target_id + "/" + name)
        checks.append(compare(images[actual], images[independent], target_id + "/" + actual))
    for name, size in (("preview-full.png", (width, height)), ("preview-embedded.png", (pw, ph))):
        images[name] = png_image(data[name], size, target_id + "/" + name)
    checks.append(compare(images["preview-full.png"], images["sample-1-independent.png"], target_id + "/preview-full.png"))
    require(set(data) == expected and set(images) == {n for n in data if n.endswith(".png")},
            target_id + ": exact artifact/PNG set")
    hashes = target["filesSha256"]
    require(set(hashes) == expected - {"candidate.sha256"} or set(hashes) == expected,
            target_id + ": exact declared SHA set")
    for name, value in hashes.items():
        safe_name(name)
        require(digest(data[name]) == sha(value), target_id + ": artifact SHA " + name)
    if "filesBytes" in target:
        require(set(target["filesBytes"]) == set(hashes), target_id + ": exact declared byte set")
        for name, value in target["filesBytes"].items():
            require(len(data[name]) == integer(value, 1), target_id + ": artifact size " + name)
    return {"targetId": target_id, "binSha256": bin_sha, "files": len(data), "pngs": len(images),
            "numericGroups": len(groups), "glyphs": len(csv_rows), "rawAssets": len(assets)}, checks


def validate(root):
    files = read_tree(filesystem_path(root))
    manifest = json_value(files["manifest.json"])
    require(manifest["schema"] == "watchfacemaker.digit-images-regression.v1" and
            manifest["version"] == VERSION and integer(manifest["testsPassed"]) == 42,
            "manifest schema/version/42 passed tests")
    require(manifest["candidateOnly"] is True and manifest["deviceValidated"] is False and
            manifest["createdAtUtc"].endswith("Z"), "manifest candidate/UTC qualification")
    targets = manifest["targets"]
    require(len(targets) == 3 and {t["targetId"] for t in targets} == set(TARGETS), "exactly three targets")
    expected, results, comparisons = {"manifest.json"}, [], []
    manifest_sha = digest(files["manifest.json"])
    if "manifest.sha256" in files:
        require(files["manifest.sha256"].decode("ascii") == manifest_sha + "  manifest.json\n", "manifest sidecar")
        expected.add("manifest.sha256")
    for target in targets:
        prefix = target["targetId"] + "/"
        data = {name[len(prefix):]: raw for name, raw in files.items() if name.startswith(prefix)}
        result, checks = verify_target(target, data)
        results.append(result)
        comparisons.extend(checks)
        expected |= {prefix + name for name in data}
    require(set(files) == expected, "extra/unlisted sample files")
    return files, {"schema": "watchfacemaker.digit-images-archive-summary.v1", "version": VERSION,
                   "sampleDirectory": root.as_posix(), "manifestSha256": manifest_sha,
                   "testsPassed": 42, "files": len(files), "bytes": sum(map(len, files.values())),
                   "candidateBins": sum(n.endswith(".bin") for n in files),
                   "pngs": sum(n.endswith(".png") for n in files), "targets": results,
                   "candidateOnly": True, "deviceValidated": False, "pixelComparisons": comparisons,
                   "checks": {"declaredSha256AndBytes": True, "optionalShaSidecars": True,
                              "pngCrcIendDecodeDimensions": True, "sampleRgbaTolerance2": True,
                              "glyphPngAndIndependentRgbaHashes": True, "numericGroupsAndCsv": True,
                              "slotCountedImageBudgets": True, "portableZipRawAssets": True,
                              "exactArtifactSet": True, "safePathsNoSymlinks": True, "noLocalHistory": True},
                   "binaryFormatEvidence": "Flutter maker_digit_images_test.dart checks actual emitted BIN structure, property bytes and resource readback; Python does not parse BIN"}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    parser.add_argument("--archive", type=Path, help="Create a fresh ZIP; refuse an existing output")
    args = parser.parse_args()
    files, summary = validate(args.root)
    if args.archive:
        archive, root = filesystem_path(args.archive), filesystem_path(args.root)
        require(archive != root and root not in archive.parents, "archive must be outside the evidence directory")
        for ancestor in archive.parents:
            require(stat.S_ISDIR(no_link(ancestor).st_mode), "archive parent missing/not a directory")
        require(not os.path.lexists(archive), "archive already exists")
        with archive.open("xb") as stream:
            with zipfile.ZipFile(stream, "w", compression=zipfile.ZIP_DEFLATED) as output:
                for name in sorted(files):
                    output.writestr(name, files[name])
        require(stat.S_ISREG(no_link(archive).st_mode), "archive missing/nonregular")
        raw = archive.read_bytes()
        check_zip(raw, files, "candidate archive")
        summary["archive"] = {"path": args.archive.as_posix(), "sha256": digest(raw),
                              "bytes": len(raw), "entries": len(files)}
        summary["checks"].update({"exclusiveArchive": True, "zipCrcAndAllEntryByteReadback": True})
    print(json.dumps(summary, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
