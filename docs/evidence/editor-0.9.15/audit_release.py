"""Audit release links, source fingerprints and preserved historical artifacts."""
from __future__ import annotations

import hashlib
import json
import os
from pathlib import Path
import re
import unicodedata
from urllib.parse import unquote, urlsplit

ROOT = Path(__file__).resolve().parents[3]
DOCS = ["README.md", "docs/editor-0.9.15.md", "docs/maker-feature-status.md",
        "docs/android-maker-implementation.md", "docs/watchface-maker-product-plan.md",
        "docs/editor-comparison-and-repairs.md", "docs/maker-reference-feature-matrix.md",
        "docs/evidence/editor-0.9.15/README.md"]
PRESERVED = {
    "docs/evidence/editor-0.9.14/watchface-maker-0.9.14-text-rotation-candidates.zip":
        (304283, "9b0bb34aac1964ef3dada3e2109e85a068eacc6c674bdfcb989d934a3b60fc80"),
    "pubspec.lock": (57505, "8a2c7a961e2f91b8dc08195f6faca8f5846361ded9e033b9175d54465975ccd0"),
    "docs/evidence/editor-0.9.13/watchface-maker-0.9.13-number-options-candidates.zip":
        (263717, "0a6d99cb271102e615f12d23ced720f8241c0ec64f181abdfae92e4db2ca0a28"),
    "docs/evidence/editor-0.9.13/number-options-samples/0.9.13+28-number-options-2026-12-03T17-56-48.145149Z/manifest.json":
        (16683, "bd7f53530f47106942f7a6585312e5a311ae883af514c150342be7830290ab5d"),
}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def filesystem_path(path):
    absolute = os.path.abspath(path)
    if os.name == "nt" and not absolute.startswith("\\\\?\\"):
        absolute = "\\\\?\\UNC\\" + absolute[2:] if absolute.startswith("\\\\") else "\\\\?\\" + absolute
    return Path(absolute)


def fingerprint(path):
    raw = filesystem_path(path).read_bytes()
    return {"bytes": len(raw), "sha256": hashlib.sha256(raw).hexdigest()}


def slug(text):
    text = re.sub(r"<[^>]*>", "", text).strip().lower()
    text = text.replace(chr(96), "").replace("*", "")
    return "".join(c for c in text if c in "-_" or c.isspace()
                   or unicodedata.category(c)[0] in "LN").replace(" ", "-")


def anchors(path):
    text = path.read_text(encoding="utf-8-sig")
    found = set(re.findall(r"<a\s+id=\"([^\"]+)", text))
    seen = {}
    for heading in re.findall(r"^#{1,6}\s+(.+)$", text, flags=re.M):
        key = slug(heading)
        count = seen.get(key, 0)
        seen[key] = count + 1
        found.add(key if count == 0 else key + "-" + str(count))
    return found


def main():
    require(re.search(r"^version:\s*0\.9\.15\+30\s*$", (ROOT / "pubspec.yaml").read_text(encoding="utf-8"), re.M), "application version")
    checked, anchor_count = [], 0
    for name in DOCS:
        path = ROOT / name
        text = path.read_text(encoding="utf-8-sig")
        require("\x00" not in text and "\ufffd" not in text, "document encoding " + name)
        for raw in re.findall(r"\[[^\]]*\]\(([^)]+)\)", text):
            target = raw[1:-1] if raw.startswith("<") and raw.endswith(">") else raw
            url = urlsplit(target)
            if url.scheme or url.netloc:
                continue
            dest = (path.parent / unquote(url.path)).resolve() if url.path else path
            require(filesystem_path(dest).is_file(), name + ": missing link " + target)
            require(ROOT in dest.parents, "link outside project " + target)
            if url.fragment:
                line = re.fullmatch(r"L(\d+)(?:-L?(\d+))?", url.fragment)
                if line:
                    length = len(dest.read_text(encoding="utf-8-sig").splitlines())
                    require(1 <= int(line[1]) <= length and (not line[2] or int(line[1]) <= int(line[2]) <= length), "line anchor " + target)
                elif dest.suffix == ".md":
                    require(unquote(url.fragment) in anchors(dest), name + ": heading anchor " + target)
                anchor_count += 1
            checked.append({"from": name, "to": target})
    preserved = {}
    for name, (size, sha) in PRESERVED.items():
        actual = fingerprint(ROOT / name)
        require(actual == {"bytes": size, "sha256": sha}, "preserved fingerprint " + name)
        preserved[name] = actual
    sdk = Path("D:/WatchfaceTools/flutter/bin/cache/dart-sdk/version")
    sdk_fingerprint = fingerprint(sdk)
    require(sdk_fingerprint == {"bytes": 8, "sha256": "5b66c9e6b5551aec6443a157a44417f1ff5136114c8a1fc608a44a568a0ee0f3"}, "Dart SDK version fingerprint")
    source = sorted((ROOT / "lib/src/features/maker").rglob("*.dart")) + sorted((ROOT / "test/features/maker").rglob("*.dart"))
    require(len(source) == 88, "Maker source/test file count")
    source_hashes = {p.relative_to(ROOT).as_posix(): fingerprint(p) for p in source}
    evidence = ROOT / "docs/evidence/editor-0.9.15"
    summary = json.loads((evidence / "verification-summary.json").read_text(encoding="utf-8-sig"))
    require(summary["version"] == "0.9.15+30", "verification version")
    results = summary["commandResults"]
    require(len(results) >= 11 and all(r["exitCode"] == 0 for r in results), "all selected final stages passed")
    utf8_logs = []
    for result in results:
        text = (ROOT / result["log"]).read_text(encoding="utf-8-sig")
        require("\x00" not in text, "UTF-8 log " + result["log"])
        utf8_logs.append(result["log"])
    archive = {"archive": summary["artifacts"]["archive"]}
    actual = fingerprint(ROOT / archive["archive"]["path"])
    require(actual == {"bytes": archive["archive"]["bytes"], "sha256": archive["archive"]["sha256"]}, "archive summary fingerprint")
    print(json.dumps({"schema": "watchfacemaker.release-audit.v1", "version": "0.9.15+30",
                      "documents": DOCS, "localLinks": len(checked), "anchors": anchor_count,
                      "brokenLinks": [], "preservedFiles": preserved,
                      "dartSdkVersionFile": {"path": sdk.as_posix(), **sdk_fingerprint},
                      "sourceAndTestFiles": len(source), "sourceSha256": source_hashes,
                      "utf8Logs": utf8_logs, "archive": archive["archive"],
                      "checks": {"localLinksAndAnchors": True, "preservedHashes": True,
                                 "sdkAndLockUnchanged": True, "allStagesExitZero": True,
                                 "utf8LogsReadable": True, "candidateArchiveHash": True}},
                     ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
