"""Packaging-only synthetic fixtures; actual BIN correctness is tested in Dart."""
import base64
import copy
import importlib.util
import io
import json
from pathlib import Path
import struct
import tempfile
import unittest
import zipfile
import zlib

SCRIPT = Path(__file__).resolve().parents[2] / "tool/package_maker_adaptation_samples.py"
spec = importlib.util.spec_from_file_location("package_maker_adaptation_samples", SCRIPT)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


def _png(width, height):
    def chunk(kind, payload):
        return struct.pack(">I", len(payload)) + kind + payload + struct.pack(">I", zlib.crc32(kind + payload))
    header = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    pixels = (b"\x00" + b"\x12\x34\x56\xff" * width) * height
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(pixels)) + chunk(b"IEND", b"")


ASSET_BYTES = _png(3, 2)
ASSET_SHA = module.digest(ASSET_BYTES)
ASSET = {"id": "photo", "path": f"assets/{ASSET_SHA}.png", "sha256": ASSET_SHA,
         "bytes": len(ASSET_BYTES), "mimeType": "image/png", "width": 3, "height": 2}


def _project(profile, target):
    width, height = module.TARGETS[profile]["canvas"]
    components = []
    for index, kind in enumerate(("background", "image", "text", "time", "date", "battery", "steps", "seconds")):
        components.append({"id": kind, "type": kind, "layer": index, "visible": True, "locked": index == 0,
                           "text": "TEST", "format": "", "assetId": "photo" if index < 2 else None,
                           "crop": {"zoom": 1.4, "x": .3, "y": .7},
                           "rect": {"x": 0, "y": 0, "width": width, "height": height} if index == 0 else
                           {"x": 12.5, "y": 20.75 + index * 40, "width": 100.5, "height": 32.5},
                           "style": {"fontSize": 24.0, "cornerRadius": 0.0, "opacity": .9, "bold": False}})
    return {"schemaVersion": 2, "id": f"source-{target}", "name": "Packaging fixture",
            "profile": {"id": profile, "name": profile, "width": width, "height": height},
            "createdAt": "2021-01-01T00:00:00Z", "updatedAt": "2022-01-01T00:00:00Z",
            "assets": [copy.deepcopy(ASSET)], "components": components}


def _adapt(original, target):
    value = copy.deepcopy(original)
    value.update(id=f"adapted-{target}", name=original["name"] + " 适配版", updatedAt="2026-12-02T00:00:00Z")
    width, height = module.TARGETS[target]["canvas"]
    source = original["profile"]
    scale = min(width / source["width"], height / source["height"])
    dx = max(0.0, (width - source["width"] * scale) / 2)
    dy = max(0.0, (height - source["height"] * scale) / 2)
    value["profile"] = {"id": target, "name": target, "width": width, "height": height}
    for component in value["components"]:
        if component["type"] == "background":
            component["rect"] = {"x": 0, "y": 0, "width": width, "height": height}
        else:
            rect = component["rect"]
            component["rect"] = {"x": dx + rect["x"] * scale, "y": dy + rect["y"] * scale,
                                 "width": rect["width"] * scale, "height": rect["height"] * scale}
        if component["type"] not in {"background", "image"}:
            component["style"]["fontSize"] *= scale
        component["style"]["cornerRadius"] *= scale
    return value


def _write_json(path, value):
    path.write_text(json.dumps(value, ensure_ascii=False), encoding="utf-8")


def _write_project(folder, label, project):
    portable = dict(project, embeddedAssets={"photo": base64.b64encode(ASSET_BYTES).decode("ascii")})
    _write_json(folder / f"{label}.project.json", portable)
    raw = folder / f"{label}-project"
    (raw / "assets").mkdir(parents=True, exist_ok=True)
    _write_json(raw / "project.json", project)
    (raw / ASSET["path"]).write_bytes(ASSET_BYTES)
    output = io.BytesIO()
    with zipfile.ZipFile(output, "w", compression=zipfile.ZIP_STORED) as package:
        package.writestr("project.json", json.dumps(project, ensure_ascii=False).encode("utf-8"))
        package.writestr(ASSET["path"], ASSET_BYTES)
    (folder / f"{label}.wfproject").write_bytes(output.getvalue())


def _write_entry(folder, label, project):
    profile = project["profile"]["id"]
    facts = module.TARGETS[profile]
    binary = b"packaging-only fixture, not a firmware BIN:" + profile.encode("ascii")
    (folder / f"{label}.candidate.bin").write_bytes(binary)
    (folder / f"{label}.preview.png").write_bytes(_png(*facts["canvas"]))
    (folder / f"{label}.embedded.png").write_bytes(_png(*facts["preview"]))
    report = {"schema": "watchfacemaker.bin-candidate.v1", "candidateOnly": True, "deviceValidated": False,
              "target": {"id": profile, "canvas": dict(zip(("width", "height"), facts["canvas"])),
                         "embeddedPreview": dict(zip(("width", "height"), facts["preview"])),
                         "formatParameters": {"deviceType": facts["deviceType"], "headerFlag": 0x800,
                                              "styleCount": 1, "compressedImages": True,
                                              "listLengthExcludesTable": facts["tableExcluded"]}},
              "candidate": {"fileName": f"123456789.{profile}.candidate.bin", "faceName": project["name"],
                            "bytes": len(binary), "sha256": module.digest(binary)},
              "numericWidgets": [{"source": source} for source in sorted(module.SOURCES)],
              "previewSample": {source: 1 for source in module.SOURCES},
              "safetyBudgets": {"areFirmwareLimits": False}, "installation": "Do not install."}
    _write_json(folder / f"{label}.report.json", report)
    _write_project(folder, label, project)


class AdaptationSamplePackageTest(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="maker-adaptation-package-")
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name).resolve()
        self.source = self.root / "samples"
        self.archive = self.root / "result.zip"
        self.projects = {}
        for target in module.TARGETS:
            folder = self.source / target
            folder.mkdir(parents=True)
            profile = "band8pro" if target == "band9pro" else "band9pro"
            original = _project(profile, target)
            adapted = _adapt(original, target)
            self.projects[target] = (original, adapted)
            _write_entry(folder, "source", original)
            _write_entry(folder, "adapted", adapted)

    def reject(self, pattern):
        with self.assertRaisesRegex(ValueError, pattern):
            module.package(self.source, self.archive)
        self.assertFalse(self.archive.exists())
        self.assertFalse((self.source / "manifest.json").exists())

    def report(self, mutate):
        path = self.source / "band10/adapted.report.json"
        value = json.loads(path.read_text(encoding="utf-8"))
        mutate(value)
        _write_json(path, value)

    def test_verified_archive_round_trip(self):
        result = module.package(self.source, self.archive)
        self.assertEqual((result["groups"], result["files"]), (3, 49))
        self.assertEqual(result["version"], "0.9.9+24")
        self.assertFalse(result["deviceValidated"])
        self.assertEqual(result["sha256"], module.digest(self.archive.read_bytes()))
        with zipfile.ZipFile(self.archive) as archive:
            self.assertIsNone(archive.testzip())
            self.assertEqual(len(archive.infolist()), 49)
            manifest = json.loads(archive.read("manifest.json"))
            self.assertEqual(archive.read("manifest.json"), (self.source / "manifest.json").read_bytes())
            self.assertEqual(manifest["version"], "0.9.9+24")
            for group in manifest["groups"]:
                for record in group["files"]:
                    raw = archive.read(record["path"])
                    self.assertEqual(len(raw), record["bytes"])
                    self.assertEqual(module.digest(raw), record["sha256"])

    def test_rejects_candidate_tampering(self):
        (self.source / "band10/adapted.candidate.bin").write_bytes(b"changed")
        self.reject("Candidate digest mismatch")

    def test_rejects_hardware_validation_claim(self):
        self.report(lambda value: value.update(deviceValidated=True))
        self.reject("Invalid validation claim")

    def test_rejects_non_candidate_claim(self):
        self.report(lambda value: value.update(candidateOnly=False))
        self.reject("Invalid validation claim")

    def test_rejects_disabled_or_wrong_target(self):
        self.report(lambda value: value["target"].update(id="band11"))
        self.reject("Target mismatch")

    def test_rejects_unsafe_candidate_filename(self):
        self.report(lambda value: value["candidate"].update(fileName="../outside.bin"))
        self.reject("Unsafe candidate filename")

    def test_rejects_preview_dimensions(self):
        (self.source / "band10/adapted.preview.png").write_bytes(_png(3, 2))
        self.reject("Preview dimensions mismatch")

    def test_rejects_truncated_png(self):
        path = self.source / "band10/adapted.preview.png"
        path.write_bytes(path.read_bytes()[:-1])
        self.reject("Truncated PNG")

    def test_rejects_png_crc_corruption(self):
        path = self.source / "band10/adapted.preview.png"
        value = bytearray(path.read_bytes())
        value[29] ^= 1
        path.write_bytes(value)
        self.reject("PNG CRC mismatch")

    def test_rejects_missing_numeric_source(self):
        self.report(lambda value: value["previewSample"].pop("second"))
        self.reject("eight numeric sources")

    def test_rejects_embedded_asset_tampering(self):
        path = self.source / "band10/adapted.project.json"
        value = json.loads(path.read_text(encoding="utf-8"))
        value["embeddedAssets"]["photo"] = base64.b64encode(b"changed").decode("ascii")
        _write_json(path, value)
        self.reject("Embedded asset digest mismatch")

    def test_rejects_raw_asset_tampering(self):
        (self.source / "band10/adapted-project" / ASSET["path"]).write_bytes(b"changed")
        self.reject("Raw asset digest mismatch")

    def test_rejects_raw_portable_mismatch(self):
        path = self.source / "band10/adapted-project/project.json"
        value = json.loads(path.read_text(encoding="utf-8"))
        value["name"] = "different"
        _write_json(path, value)
        self.reject("Portable and raw project manifests differ")

    def test_rejects_engineering_zip_asset_tampering(self):
        folder = self.source / "band10"
        with zipfile.ZipFile(folder / "adapted.wfproject", "w", compression=zipfile.ZIP_STORED) as archive:
            archive.writestr("project.json", json.dumps(self.projects["band10"][1]).encode("utf-8"))
            archive.writestr(ASSET["path"], b"changed")
        self.reject("Engineering ZIP asset differs")

    def test_rejects_engineering_zip_traversal(self):
        folder = self.source / "band10"
        with zipfile.ZipFile(folder / "adapted.wfproject", "w", compression=zipfile.ZIP_STORED) as archive:
            archive.writestr("project.json", b"{}")
            archive.writestr("../outside", b"unsafe")
        self.reject("Unexpected engineering ZIP entries")

    def test_rejects_alias_project_id(self):
        original, adapted = self.projects["band10"]
        adapted["id"] = original["id"]
        _write_project(self.source / "band10", "adapted", adapted)
        self.reject("independent ID")

    def test_rejects_geometry_change_and_strict_negative_boundary(self):
        for x in (13.0, -1e-13):
            with self.subTest(x=x):
                adapted = copy.deepcopy(self.projects["band10"][1])
                adapted["components"][1]["rect"]["x"] = x
                _write_project(self.source / "band10", "adapted", adapted)
                self.reject("Adapted geometry")

    def test_rejects_unused_image_font_scaling(self):
        adapted = self.projects["band10"][1]
        adapted["components"][1]["style"]["fontSize"] *= 212 / 336
        _write_project(self.source / "band10", "adapted", adapted)
        self.reject("Adapted style mismatch")

    def test_rejects_local_history(self):
        path = self.source / "band10/adapted.project.json"
        value = json.loads(path.read_text(encoding="utf-8"))
        value["localRestorePoints"] = []
        _write_json(path, value)
        self.reject("must not include local history")

    def test_rejects_unexpected_target_file(self):
        (self.source / "band10/extra.txt").write_text("unexpected", encoding="utf-8")
        self.reject("Unexpected or missing target entries")

    def test_rejects_unexpected_raw_empty_directory(self):
        (self.source / "band10/adapted-project/unexpected").mkdir()
        self.reject("Unexpected raw project entries")

    def test_rejects_missing_target(self):
        (self.source / "band10").rename(self.root / "moved-band10")
        self.reject("exactly three candidate targets")

    def test_does_not_overwrite_archive_or_manifest(self):
        self.archive.write_bytes(b"preserve archive")
        with self.assertRaisesRegex(ValueError, "Archive already exists"):
            module.package(self.source, self.archive)
        self.assertEqual(self.archive.read_bytes(), b"preserve archive")
        manifest = self.source / "manifest.json"
        manifest.write_bytes(b"preserve manifest")
        new_archive = self.root / "new-result.zip"
        with self.assertRaisesRegex(ValueError, "Manifest already exists"):
            module.package(self.source, new_archive)
        self.assertEqual(manifest.read_bytes(), b"preserve manifest")
        self.assertFalse(new_archive.exists())


if __name__ == "__main__":
    unittest.main()
