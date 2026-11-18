import importlib.util
from pathlib import Path
import unittest

SCRIPT = Path(__file__).resolve().parents[2] / 'tool/verify_maker_test_signature.py'
spec = importlib.util.spec_from_file_location('verify_maker_test_signature', SCRIPT)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
PIN = 'a' * 64
GOOD = f'Verified using v2 scheme (APK Signature Scheme v2): true\nSigner #1 certificate SHA-256 digest: {PIN}\n'


class MakerSignatureTest(unittest.TestCase):
    def test_accepts_pinned_v2(self):
        module.verify(GOOD, PIN)

    def test_rejects_changed_certificate(self):
        with self.assertRaisesRegex(AssertionError, 'Unexpected Maker test certificate'):
            module.verify(GOOD, 'b' * 64)

    def test_rejects_multiple_signers(self):
        with self.assertRaisesRegex(AssertionError, 'signer count'):
            module.verify(GOOD + f'Signer #2 certificate SHA-256 digest: {PIN}\n', PIN)

    def test_rejects_missing_v2(self):
        with self.assertRaisesRegex(AssertionError, 'v2 signature'):
            module.verify(GOOD.replace(': true', ': false'), PIN)

    def test_rejects_invalid_pin(self):
        with self.assertRaisesRegex(AssertionError, 'Invalid certificate pin'):
            module.verify(GOOD, 'bad')


if __name__ == '__main__':
    unittest.main()
