"""Fail closed unless the APK has the pinned Maker test certificate and v2 signature."""
from pathlib import Path
import re
import sys


def verify(text: str, expected: str) -> None:
    expected = expected.strip().lower()
    assert re.fullmatch(r'[0-9a-f]{64}', expected), 'Invalid certificate pin'
    certs = re.findall(r'^Signer #\d+ certificate SHA-256 digest:\s*([0-9a-fA-F]+)\s*$', text, re.MULTILINE)
    assert [cert.lower() for cert in certs] == [expected], 'Unexpected Maker test certificate or signer count'
    assert re.search(r'^Verified using v2 scheme .*:\s*true\s*$', text, re.MULTILINE), 'APK v2 signature required'


def main() -> None:
    text = Path(sys.argv[1]).read_text()
    pin = Path(__file__).with_name('maker_test_certificate.sha256').read_text()
    verify(text, pin)
    print('Pinned Maker test certificate and APK v2 signature: PASS')


if __name__ == '__main__':
    main()
