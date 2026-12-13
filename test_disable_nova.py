import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

import disable_nova


class DisableNovaTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)

    def make_firefox(self, path, platform):
        resources = disable_nova.resources_dir(path, platform)
        resources.mkdir(parents=True)
        executable = (resources.parent / "MacOS" / "firefox" if platform == "darwin"
                      else resources / ("firefox.exe" if platform == "win32" else "firefox"))
        executable.parent.mkdir(parents=True, exist_ok=True)
        executable.touch()
        (resources / "omni.ja").touch()
        return resources

    def test_platform_paths_and_detection(self):
        for platform, path in (
            ("linux", self.root / "linux"),
            ("win32", self.root / "windows"),
            ("darwin", self.root / "Firefox.app"),
        ):
            with self.subTest(platform=platform):
                resources = self.make_firefox(path, platform)
                self.assertTrue(disable_nova.is_firefox(resources, platform))
                (resources / "omni.ja").unlink()
                self.assertFalse(disable_nova.is_firefox(resources, platform))

    def test_windows_discovery_deduplicates_paths(self):
        program_files = self.root / "Program Files"
        resources = self.make_firefox(program_files / "Mozilla Firefox", "win32")
        with mock.patch.dict(os.environ, {"PROGRAMFILES": str(program_files),
                                         "PROGRAMFILES(X86)": str(program_files)}, clear=True):
            self.assertEqual(disable_nova.find_firefox("win32"), [resources])

    def test_install_is_idempotent_and_preserves_conflicts(self):
        disable_nova.install(self.root)
        disable_nova.install(self.root)
        config = self.root / "mozilla.cfg"
        autoconfig = self.root / "defaults" / "pref" / "autoconfig.js"
        self.assertEqual(config.read_text(), disable_nova.CONFIG)
        self.assertEqual(autoconfig.read_text(), disable_nova.AUTOCONFIG)
        autoconfig.write_text("existing configuration")
        config.unlink()
        with self.assertRaises(ValueError):
            disable_nova.install(self.root)
        self.assertFalse(config.exists())
        self.assertEqual(autoconfig.read_text(), "existing configuration")

    def test_install_rolls_back_after_write_failure(self):
        original_open = Path.open

        def fail_autoconfig(path, *args, **kwargs):
            if path.name == "autoconfig.js":
                raise PermissionError("denied")
            return original_open(path, *args, **kwargs)

        with mock.patch.object(Path, "open", fail_autoconfig):
            with self.assertRaises(PermissionError):
                disable_nova.install(self.root)
        self.assertFalse((self.root / "mozilla.cfg").exists())

    @unittest.skipUnless(sys.platform.startswith("linux"), "Linux CLI fixture")
    def test_cli_with_explicit_path_and_invalid_path(self):
        resources = self.make_firefox(self.root / "firefox", "linux")
        script = Path(disable_nova.__file__)
        for _ in range(2):
            result = subprocess.run([sys.executable, str(script), "--firefox-dir", str(resources)],
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
        result = subprocess.run([sys.executable, str(script), "--firefox-dir", str(self.root)],
                                capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("не найден", result.stderr)


if __name__ == "__main__":
    unittest.main()
