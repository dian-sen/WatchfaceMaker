"""Validate the packaged APK identity required for side-by-side install."""
import pathlib
import re
import sys


def verify(text: str) -> None:
    assert re.search(
        r"package: name='dev\.xiaom\.watchfacemaker' versionCode='31' versionName='0\.9\.16'",
        text,
    ), 'Unexpected Maker identity/version'
    assert "application-label:'Watchface Maker'" in text, 'Unexpected Maker label'
    assert "sdkVersion:'26'" in text, 'Unexpected minSdk'
    assert "native-code: 'arm64-v8a'" in text, 'Unexpected ABI'


def main() -> None:
    verify(pathlib.Path(sys.argv[1]).read_text())
    print('Watchface Maker identity, version, minSdk and ARM64: PASS')


if __name__ == '__main__':
    main()
