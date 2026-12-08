"""Verify and archive three-target before/current/restored candidate evidence."""
import argparse
import base64
import json
from pathlib import Path
import zipfile

from package_maker_template_samples import TARGETS, digest, png_size, require

STAGES = ("before", "current", "restored")
SUFFIXES = ("candidate.bin", "preview.png", "embedded.png", "report.json", "project.json")


def content(project):
    return {key: value for key, value in project.items() if key != "updatedAt"}


def package(source, archive):
    source = source.resolve(strict=True)
    archive = archive.resolve()
    require(not archive.exists(), "Archive already exists; use a new destination")
    paths = [source / target / f"{stage}.{suffix}"
             for target in sorted(TARGETS) for stage in STAGES for suffix in SUFFIXES]
    actual = {path for path in source.rglob("*") if path.is_file()}
    require(actual == set(paths), "Expected exactly three targets by three stages by five files")
    groups = []
    for target in sorted(TARGETS):
        projects, previews, embedded_previews = {}, {}, {}
        for stage in STAGES:
            folder = source / target
            stage_paths = {suffix: folder / f"{stage}.{suffix}" for suffix in SUFFIXES}
            report = json.loads(stage_paths["report.json"].read_text(encoding="utf-8"))
            require(report["candidateOnly"] is True and report["deviceValidated"] is False,
                    "Invalid validation claim")
            require(report["target"]["id"] == target, "Target mismatch")
            binary = stage_paths["candidate.bin"].read_bytes()
            require(len(binary) == report["candidate"]["bytes"] and
                    digest(binary) == report["candidate"]["sha256"], "Candidate digest mismatch")
            for suffix, size_key in (("preview.png", "canvas"), ("embedded.png", "embeddedPreview")):
                dimensions = report["target"][size_key]
                require(png_size(stage_paths[suffix].read_bytes()) ==
                        (dimensions["width"], dimensions["height"]), "Preview dimensions mismatch")
            previews[stage] = stage_paths["preview.png"].read_bytes()
            embedded_previews[stage] = stage_paths["embedded.png"].read_bytes()
            require(png_size(previews[stage]) == TARGETS[target], "Unexpected target canvas")
            project = json.loads(stage_paths["project.json"].read_text(encoding="utf-8"))
            require("localRestorePoints" not in project, "Local history escaped into export")
            require(project["schemaVersion"] == 2 and project["profile"]["id"] == target,
                    "Project profile mismatch")
            require(project["name"] == report["candidate"]["faceName"], "Candidate name mismatch")
            embedded = project.get("embeddedAssets", {})
            require(set(embedded) == {asset["id"] for asset in project["assets"]},
                    "Embedded asset set mismatch")
            for asset in project["assets"]:
                raw = base64.b64decode(embedded[asset["id"]], validate=True)
                require(len(raw) == asset["bytes"] and digest(raw) == asset["sha256"],
                        "Embedded asset digest mismatch")
                require(png_size(raw) == (asset["width"], asset["height"]),
                        "Embedded asset dimensions mismatch")
            projects[stage] = project
            records = []
            for path in stage_paths.values():
                raw = path.read_bytes()
                records.append({"path": path.relative_to(source).as_posix(),
                                "bytes": len(raw), "sha256": digest(raw)})
            groups.append({"target": target, "stage": stage, "files": records})
        require(content(projects["before"]) == content(projects["restored"]),
                "Restored project content differs from original")
        require(projects["before"]["assets"] != projects["current"]["assets"],
                "Current photo fixture must differ from original")
        for images in (previews, embedded_previews):
            require(images["before"] == images["restored"], "Restored preview differs from original")
            require(images["before"] != images["current"], "Current preview must differ from original")
    manifest = {"schema": "watchfacemaker.restore-evidence.v1", "version": "0.9.8+23",
                "candidateOnly": True, "deviceValidated": False, "groups": groups}
    manifest_path = source / "manifest.json"
    manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + chr(10), encoding="utf-8")
    paths.append(manifest_path)
    archive.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(archive, "x", compression=zipfile.ZIP_DEFLATED, compresslevel=6) as output:
        for path in paths:
            output.write(path, path.relative_to(source).as_posix())
    with zipfile.ZipFile(archive) as result:
        require(result.testzip() is None and len(result.infolist()) == 46, "Archive integrity failed")
        for group in groups:
            for record in group["files"]:
                raw = result.read(record["path"])
                require(len(raw) == record["bytes"] and digest(raw) == record["sha256"],
                        "Archived digest mismatch")
        require(result.read("manifest.json") == manifest_path.read_bytes(), "Archived manifest mismatch")
    raw = archive.read_bytes()
    print(json.dumps({"groups": len(groups), "files": len(paths), "archive": str(archive),
                      "bytes": len(raw), "sha256": digest(raw)}, ensure_ascii=False))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="Fresh MAKER_RESTORE_SAMPLE_DIR with nine completed groups")
    parser.add_argument("archive", type=Path, help="New ZIP destination")
    args = parser.parse_args()
    package(args.source, args.archive)
