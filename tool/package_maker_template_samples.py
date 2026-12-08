"""Verify and archive the three-target, ten-template candidate evidence matrix."""
import argparse
import base64
import hashlib
import json
from pathlib import Path
import struct
import zipfile

TARGETS = {"band8pro": (336, 480), "band9pro": (336, 480), "band10": (212, 520)}
TEMPLATES = (
    "blank", "minimal", "activity", "photo", "photoBottom", "secondsClock",
    "dashboard", "leftAligned", "dateFocus", "compact",
)


def require(condition, message):
    if not condition:
        raise ValueError(message)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def png_size(data):
    require(data[:8] == b"\x89PNG\r\n\x1a\n" and data[12:16] == b"IHDR", "Invalid PNG header")
    return struct.unpack(">II", data[16:24])


def package(source, archive):
    source = source.resolve(strict=True)
    archive = archive.resolve()
    require(not archive.exists(), "Archive already exists; use a new destination")
    expected = {(target, template) for target in TARGETS for template in TEMPLATES}
    found = {(p.parent.parent.name, p.parent.name) for p in source.glob("*/*/sample.project.json")}
    require(found == expected, "Expected exactly three targets by ten templates")
    groups = []
    files = []
    for target, template in sorted(expected):
        folder = source / target / template
        reports = list(folder.glob("*.bin.report.json"))
        require(len(reports) == 1, f"Expected one report: {folder}")
        report = json.loads(reports[0].read_text(encoding="utf-8"))
        candidate = report["candidate"]
        require(report["candidateOnly"] is True and report["deviceValidated"] is False, "Invalid validation claim")
        require(report["target"]["id"] == target, "Target mismatch")
        binary = folder / candidate["fileName"]
        require(binary.parent == folder, "Unsafe candidate filename")
        paths = [folder / "sample.project.json", binary, Path(str(binary) + ".preview.png"),
                 Path(str(binary) + ".embedded.png"), reports[0]]
        require(set(folder.iterdir()) == set(paths), f"Unexpected or missing files: {folder}")
        data = binary.read_bytes()
        require(len(data) == candidate["bytes"] and digest(data) == candidate["sha256"], "Candidate digest mismatch")
        for suffix, size_key in ((".preview.png", "canvas"), (".embedded.png", "embeddedPreview")):
            dimensions = report["target"][size_key]
            require(png_size(Path(str(binary) + suffix).read_bytes()) ==
                    (dimensions["width"], dimensions["height"]), "Preview dimensions mismatch")
        require(png_size(paths[2].read_bytes()) == TARGETS[target], "Unexpected target canvas")
        project = json.loads(paths[0].read_text(encoding="utf-8"))
        require(project["schemaVersion"] == 2 and project["profile"]["id"] == target, "Project profile mismatch")
        require(project["name"] == candidate["faceName"], "Project and candidate names differ")
        embedded = project.get("embeddedAssets", {})
        require(set(embedded) == {a["id"] for a in project["assets"]}, "Embedded asset set mismatch")
        for asset in project["assets"]:
            raw = base64.b64decode(embedded[asset["id"]], validate=True)
            require(len(raw) == asset["bytes"] and digest(raw) == asset["sha256"], "Embedded asset digest mismatch")
            require(png_size(raw) == (asset["width"], asset["height"]), "Embedded asset dimensions mismatch")
        records = []
        for path in paths:
            raw = path.read_bytes()
            records.append({"path": path.relative_to(source).as_posix(), "bytes": len(raw), "sha256": digest(raw)})
            files.append(path)
        groups.append({"target": target, "template": template, "files": records})
    manifest = {"schema": "watchfacemaker.template-evidence.v1", "version": "0.9.7+22",
                "candidateOnly": True, "deviceValidated": False, "groups": groups}
    manifest_path = source / "manifest.json"
    require(not manifest_path.exists(), "Manifest already exists; generate into a fresh sample directory")
    manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    files.append(manifest_path)
    archive.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(archive, "x", compression=zipfile.ZIP_DEFLATED, compresslevel=6) as output:
        for path in files:
            output.write(path, path.relative_to(source).as_posix())
    with zipfile.ZipFile(archive) as result:
        require(result.testzip() is None and len(result.infolist()) == 151, "Archive integrity failed")
        for group in groups:
            for record in group["files"]:
                raw = result.read(record["path"])
                require(len(raw) == record["bytes"] and digest(raw) == record["sha256"], "Archived digest mismatch")
        require(result.read("manifest.json") == manifest_path.read_bytes(), "Archived manifest mismatch")
    raw = archive.read_bytes()
    print(json.dumps({"groups": len(groups), "files": len(files), "archive": str(archive),
                      "bytes": len(raw), "sha256": digest(raw)}, ensure_ascii=False))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="Fresh MAKER_TEMPLATE_SAMPLE_DIR with 30 completed groups")
    parser.add_argument("archive", type=Path, help="New ZIP destination")
    args = parser.parse_args()
    package(args.source, args.archive)
