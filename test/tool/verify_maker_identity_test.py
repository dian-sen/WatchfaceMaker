import importlib.util
from pathlib import Path
import unittest

SCRIPT = Path(__file__).resolve().parents[2] / 'tool/verify_maker_identity.py'
spec = importlib.util.spec_from_file_location('verify_maker_identity', SCRIPT)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

class MakerIdentityTest(unittest.TestCase):
    def test_accepts_expected_identity(self):
        text = "package: name='dev.xiaom.watchfacemaker' versionCode='16' versionName='0.9.1'\napplication-label:'Watchface Maker'\nsdkVersion:'26'\nnative-code: 'arm64-v8a'\n"
        module.verify(text)

    def test_rejects_watchface_studio_identity(self):
        text = "package: name='dev.xiaom.watchfaceinstaller' versionCode='16' versionName='0.9.1'\napplication-label:'Watchface Studio'\nsdkVersion:'26'\nnative-code: 'arm64-v8a'\n"
        with self.assertRaisesRegex(AssertionError, 'Unexpected Maker identity'):
            module.verify(text)

if __name__ == '__main__':
    unittest.main()
