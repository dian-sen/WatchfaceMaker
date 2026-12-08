import importlib.util
from pathlib import Path
import unittest

SCRIPT = Path(__file__).resolve().parents[2] / 'tool/verify_maker_identity.py'
spec = importlib.util.spec_from_file_location('verify_maker_identity', SCRIPT)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

class MakerIdentityTest(unittest.TestCase):
    def test_accepts_expected_identity(self):
        text = "package: name='dev.xiaom.watchfacemaker' versionCode='31' versionName='0.9.16'\napplication-label:'Watchface Maker'\nsdkVersion:'26'\nnative-code: 'arm64-v8a'\n"
        module.verify(text)

    def test_rejects_watchface_studio_identity(self):
        text = "package: name='dev.xiaom.watchfaceinstaller' versionCode='31' versionName='0.9.16'\napplication-label:'Watchface Studio'\nsdkVersion:'26'\nnative-code: 'arm64-v8a'\n"
        with self.assertRaisesRegex(AssertionError, 'Unexpected Maker identity'):
            module.verify(text)

    def test_rejects_previous_release(self):
        text = "package: name='dev.xiaom.watchfacemaker' versionCode='30' versionName='0.9.15'\napplication-label:'Watchface Maker'\nsdkVersion:'26'\nnative-code: 'arm64-v8a'\n"
        with self.assertRaisesRegex(AssertionError, 'Unexpected Maker identity/version'):
            module.verify(text)

    def test_rejects_unexpected_version_code(self):
        for version_code in ('30', '32'):
            with self.subTest(version_code=version_code):
                text = f"package: name='dev.xiaom.watchfacemaker' versionCode='{version_code}' versionName='0.9.16'\napplication-label:'Watchface Maker'\nsdkVersion:'26'\nnative-code: 'arm64-v8a'\n"
                with self.assertRaisesRegex(AssertionError, 'Unexpected Maker identity/version'):
                    module.verify(text)

    def test_rejects_unexpected_version_name(self):
        for version_name in ('0.9.15', '0.9.17'):
            with self.subTest(version_name=version_name):
                text = f"package: name='dev.xiaom.watchfacemaker' versionCode='31' versionName='{version_name}'\napplication-label:'Watchface Maker'\nsdkVersion:'26'\nnative-code: 'arm64-v8a'\n"
                with self.assertRaisesRegex(AssertionError, 'Unexpected Maker identity/version'):
                    module.verify(text)


if __name__ == '__main__':
    unittest.main()
