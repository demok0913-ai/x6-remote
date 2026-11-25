import importlib.util
from pathlib import Path
import plistlib
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('x6_build', ROOT / 'scripts/build-app.py')
build = importlib.util.module_from_spec(spec)
spec.loader.exec_module(build)


class X6PackagingTests(unittest.TestCase):
    def test_localized_bundle_metadata_uses_x6_identity(self):
        with tempfile.TemporaryDirectory() as directory:
            resources = Path(directory)
            build.copy_x6_localizations(ROOT / 'Resources', resources)
            for language in ['en', 'zh-Hans']:
                path = resources / (language + '.lproj') / 'InfoPlist.strings'
                xml = __import__('subprocess').check_output(['plutil', '-convert', 'xml1', '-o', '-', str(path)])
                info = plistlib.loads(xml)
                self.assertEqual(info['CFBundleDisplayName'], 'X6遥控')
                self.assertEqual(info['CFBundleName'], 'X6遥控')
                self.assertNotIn('SayAll', path.read_text())
                self.assertNotIn('无线麦', path.read_text())
                self.assertTrue((path.parent / 'Localizable.strings').is_file())


if __name__ == '__main__':
    unittest.main()
