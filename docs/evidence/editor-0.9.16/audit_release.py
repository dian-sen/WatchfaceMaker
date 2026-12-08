"""Audit 0.9.16 software evidence without altering any historical artifacts."""
from __future__ import annotations

import hashlib
import json
import os
from pathlib import Path
import re
import unicodedata
from urllib.parse import unquote, urlsplit

ROOT = Path(__file__).resolve().parents[3]
EVIDENCE = ROOT / "docs/evidence/editor-0.9.16"
VERSION = "0.9.16+31"
DOCS = ["README.md", "docs/editor-0.9.16.md", "docs/maker-feature-status.md",
        "docs/android-maker-implementation.md", "docs/watchface-maker-product-plan.md",
        "docs/editor-comparison-and-repairs.md", "docs/maker-reference-feature-matrix.md",
        "docs/evidence/editor-0.9.16/README.md"]
ALLOWED_BASELINE_CHANGES = {
    "lib/src/features/maker/domain/maker_models.dart",
    "lib/src/features/maker/domain/watchface_project.dart",
    "lib/src/features/maker/data/maker_project_repository.dart",
    "lib/src/features/maker/compiler/maker_project_scene_adapter.dart",
    "lib/src/features/maker/compiler/maker_scene_rasterizer.dart",
    "lib/src/features/maker/compiler/maker_project_rasterizer.dart",
    "lib/src/features/maker/presentation/maker_text_metrics.dart",
    "lib/src/features/maker/presentation/maker_image_plan.dart",
    "lib/src/features/maker/presentation/maker_editor_page.dart",
    "pubspec.yaml", "README.md", "tool/verify_maker_identity.py",
    "test/tool/verify_maker_identity_test.py",
    "docs/maker-feature-status.md", "docs/android-maker-implementation.md",
    "docs/watchface-maker-product-plan.md", "docs/editor-comparison-and-repairs.md",
    "docs/maker-reference-feature-matrix.md",
}
NEW_MAKER_DART = {
    "lib/src/features/maker/presentation/maker_unit_image_dialog.dart",
    "test/features/maker/maker_unit_image_test.dart",
    "test/features/maker/maker_unit_image_repository_test.dart",
    "test/features/maker/maker_unit_image_ui_test.dart",
}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def filesystem_path(path):
    absolute = os.path.abspath(path)
    prefix = chr(92) * 2 + "?" + chr(92)
    if os.name == "nt" and not absolute.startswith(prefix):
        absolute = prefix + "UNC" + chr(92) + absolute[2:] if absolute.startswith(chr(92) * 2) else prefix + absolute
    return Path(absolute)


def raw(path):
    return filesystem_path(path).read_bytes()


def text(path):
    value = raw(path).decode("utf-8-sig")
    require("\x00" not in value and "\ufffd" not in value, "invalid UTF-8 content " + str(path))
    return value


def fingerprint(path):
    value = raw(path)
    return {"bytes": len(value), "sha256": hashlib.sha256(value).hexdigest()}


def slug(value):
    value = re.sub(r"<[^>]*>", "", value).strip().lower().replace(chr(96), "").replace("*", "")
    return "".join(c for c in value if c in "-_" or c.isspace() or unicodedata.category(c)[0] in "LN").replace(" ", "-")


def anchors(path):
    value = text(path)
    found = set(re.findall(r'<a\s+id="([^"]+)', value))
    seen = {}
    for heading in re.findall(r"^#{1,6}\s+(.+)$", value, re.M):
        key = slug(heading)
        count = seen.get(key, 0)
        seen[key] = count + 1
        found.add(key if count == 0 else key + "-" + str(count))
    return found


def main():
    baseline = json.loads(text(EVIDENCE / "baseline-hashes.json"))
    require(len(baseline) == 904, "pre-change baseline completeness")
    baseline_by_name, changed, preserved, historical_archives, sdk = {}, [], [], {}, {}
    for entry in baseline:
        path = Path(entry["path"])
        expected = {"bytes": entry["bytes"], "sha256": entry["sha256"]}
        actual = fingerprint(path)
        try:
            name = path.relative_to(ROOT).as_posix()
        except ValueError:
            name = path.as_posix()
            require(name in {"D:/WatchfaceTools/flutter/bin/cache/dart-sdk/version",
                             "D:/WatchfaceTools/flutter/bin/internal/engine.version"}, "unexpected external baseline " + name)
            sdk[name] = actual
        require(name not in baseline_by_name, "duplicate baseline " + name)
        baseline_by_name[name] = expected
        if actual != expected:
            require(name in ALLOWED_BASELINE_CHANGES, "unexpected baseline modification " + name)
            changed.append({"path": name, "before": expected, "after": actual})
        else:
            preserved.append(name)
        if name.endswith(".zip") and name.startswith("docs/"):
            require(actual == expected, "historical archive changed " + name)
            historical_archives[name] = actual
    require(all(name in preserved for name in sdk), "Flutter/Dart version fingerprint changed")
    require("pubspec.lock" in preserved, "dependency lockfile changed")
    pubspec = raw(ROOT / "pubspec.yaml")
    version_line = b"version: 0.9.16+31"
    require(pubspec.count(version_line) == 1, "application version")
    restored_pubspec = pubspec.replace(version_line, b"version: 0.9.15+30")
    require({"bytes": len(restored_pubspec), "sha256": hashlib.sha256(restored_pubspec).hexdigest()} ==
            baseline_by_name["pubspec.yaml"], "pubspec changed beyond version line")
    require(len(historical_archives) >= 10, "historical archives missing from baseline")
    source = sorted((ROOT / "lib/src/features/maker").rglob("*.dart")) + sorted((ROOT / "test/features/maker").rglob("*.dart"))
    source_names = {path.relative_to(ROOT).as_posix() for path in source}
    old_source_names = {name for name in baseline_by_name if name.endswith(".dart") and
                        (name.startswith("lib/src/features/maker/") or name.startswith("test/features/maker/"))}
    require(source_names - old_source_names == NEW_MAKER_DART and not old_source_names - source_names,
            "new Maker files outside declared feature scope")
    require(len(source) == 92, "Maker Dart source/test count")
    source_hashes = {path.relative_to(ROOT).as_posix(): fingerprint(path) for path in source}
    checked, anchor_count = [], 0
    for name in DOCS:
        path = ROOT / name
        content = text(path)
        for target in re.findall(r"\[[^\]]*\]\(([^)]+)\)", content):
            target = target[1:-1] if target.startswith("<") and target.endswith(">") else target
            url = urlsplit(target)
            if url.scheme or url.netloc:
                continue
            dest = (path.parent / unquote(url.path)).resolve() if url.path else path
            require(filesystem_path(dest).is_file(), name + ": missing link " + target)
            require(ROOT in dest.parents or dest == ROOT, "link outside project " + target)
            if url.fragment:
                lines = re.fullmatch(r"L(\d+)(?:-L?(\d+))?", url.fragment)
                if lines:
                    length = len(text(dest).splitlines())
                    require(1 <= int(lines[1]) <= length and
                            (not lines[2] or int(lines[1]) <= int(lines[2]) <= length), "line anchor " + target)
                elif dest.suffix == ".md":
                    require(unquote(url.fragment) in anchors(dest), "heading anchor " + target)
                anchor_count += 1
            checked.append({"from": name, "to": target})
    summary = json.loads(text(EVIDENCE / "verification-summary.json"))
    require(summary["version"] == VERSION and summary["status"] == "passed-software-scope", "verification version/status")
    results = summary["commandResults"]
    require(len(results) >= 13 and len({result["name"] for result in results}) == len(results), "selected stages")
    require(all(result["exitCode"] == 0 for result in results), "selected final stages must all pass")
    logs = []
    for result in results:
        log = result["log"].replace("\\", "/")
        content = text(ROOT / log)
        require(content.strip(), "empty command log " + log)
        logs.append(log)
        arguments = result.get("arguments", [])
        if "test" in arguments:
            require("--no-pub" in arguments and "--concurrency=1" in arguments, "test environment " + result["name"])
        require(not any(arg in {"build", "install", "publish", "upgrade", "pub"} for arg in arguments),
                "prohibited build/install/dependency stage " + result["name"])
    inputs = set(summary["scope"]["nonUiInputs"]) | set(summary["scope"]["makerUiFiles"])
    require(len(inputs) == summary["scope"]["uniqueTestInputs"] == 55, "test coverage input count")
    for name in inputs:
        require(filesystem_path(ROOT / name).is_file(), "missing test input " + name)
    actual_inputs = {path.relative_to(ROOT).as_posix() for path in (ROOT / "test/features/maker").glob("*_test.dart")}
    require(actual_inputs <= inputs, "Maker suite omission")
    flutter = summary["results"]["flutter"]
    require(flutter["failed"] == 0 and flutter["skipped"] == 4, "Flutter status")
    require(sum(group["passed"] for group in flutter["groups"]) == flutter["passed"] and
            sum(group["skipped"] for group in flutter["groups"]) == flutter["skipped"], "unique Flutter count")
    require(summary["results"]["python"]["passed"] == 45 and summary["results"]["python"]["failed"] == 0, "Python status")
    archive = summary["artifacts"]["archive"]
    require(fingerprint(ROOT / archive["path"]) == {"bytes": archive["bytes"], "sha256": archive["sha256"]}, "candidate archive summary")
    sample_summary = json.loads(text(EVIDENCE / "unit-images-archive-summary.json"))
    require(sample_summary["version"] == VERSION, "sample validator version")
    require(sample_summary["archive"]["sha256"] == archive["sha256"], "sample/archive validator hash")
    require(summary["artifacts"]["targets"] == ["band8pro", "band9pro", "band10"], "candidate qualification")
    for key in ("androidBuild", "apk", "installation", "publishing", "deviceValidation", "sdkDependencyChanges"):
        require(summary["constraints"][key] is False, "constraint " + key)
    print(json.dumps({"schema": "watchfacemaker.release-audit.v1", "version": VERSION,
        "documents": DOCS, "localLinks": len(checked), "anchors": anchor_count, "brokenLinks": [],
        "sourceAndTestFiles": len(source), "sourceSha256": source_hashes,
        "testInputsPresent": len(inputs), "baselineFiles": len(baseline),
        "changedComparedWithBaseline": changed, "preservedBaselineFiles": len(preserved),
        "preservedHistoricalArchives": historical_archives, "sdkVersionFiles": sdk,
        "pubspecLock": fingerprint(ROOT / "pubspec.lock"), "utf8Logs": logs, "archive": archive,
        "checks": {"localLinksAndAnchors": True, "preservedHashes": True, "sdkAndLockUnchanged": True,
            "onlyVersionChangedInPubspec": True, "declaredSourceChangesOnly": True,
            "allStagesExitZero": True, "utf8LogsReadable": True, "testInputsComplete": True,
            "candidateArchiveHash": True, "noAndroidBuildInstallPublishClaims": True}}, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
