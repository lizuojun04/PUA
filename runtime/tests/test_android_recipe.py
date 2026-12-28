#!/usr/bin/env python3
"""Runtime identity follows Android inputs, independent of platform-only overlays."""
import importlib.util
import json
from pathlib import Path
import shutil
import tempfile
import unittest

RUNTIME = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("android_recipe", RUNTIME / "lib/android_recipe.py")
recipe = importlib.util.module_from_spec(spec)
spec.loader.exec_module(recipe)
VERSION = "0.3.0-rc.2"


class AndroidRecipe(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.runtime = Path(self.temporary.name)
        for directory in ("lib", "patches/companion", "bridge", "boot", "direct", "session-deletion"):
            (self.runtime / directory).mkdir(parents=True, exist_ok=True)
        for name in ("lib/rtbuild.py", "lib/android_recipe.py"):
            shutil.copyfile(RUNTIME / name, self.runtime / name)
        (self.runtime / "build-runtime.sh").write_text("build input\n")
        (self.runtime / "session-deletion/core.mjs").write_text("export const version = 1;\n")
        self.names = ["common.diff", "companion/extension.diff"]
        for name in self.names:
            (self.runtime / "patches" / name).write_text("# " + name + "\n")
        (self.runtime / "patches/series").write_text("\n".join(self.names) + "\n")
        self.pins = {"schema": 2, "patches": {name: {VERSION: {"file": {"before": "a", "after": "b"}}}
                                              for name in self.names}}
        self.save()

    def save(self):
        (self.runtime / "patches/pins.json").write_text(json.dumps(self.pins))

    def inputs(self):
        return recipe.recipe_inputs(self.runtime, VERSION)

    def test_shared_host_plugins_participate_in_android_identity(self):
        source = self.runtime / 'agent-host/lib/agents/harnesses'
        source.mkdir(parents=True)
        plugin = source / 'driver.js'
        plugin.write_text('export const a = 1;')
        bridge = self.runtime / 'bridge/pua-bridge/lib/agents'
        bridge.mkdir(parents=True)
        (bridge / 'harnesses').symlink_to(source)
        before = self.inputs()
        plugin.write_text('export const a = 2;')
        self.assertNotEqual(before, self.inputs())

    def test_stale_metadata_do_not_rebuild_android(self):
        original = self.inputs()
        self.pins["patches"]["common.diff"]["0.2.2-rc.1"] = {"old": "unrelated"}
        self.save()
        self.assertEqual(self.inputs(), original)
        (self.runtime / "locks").mkdir()
        (self.runtime / "locks/android-recipe-compat.json").write_text("not a valid alias table")
        self.assertEqual(self.inputs(), original)

    def test_installed_bridge_dependencies_do_not_replace_the_locked_input(self):
        bridge = self.runtime / "bridge/pua-bridge"
        bridge.mkdir()
        lock = bridge / "package-lock.json"
        lock.write_text('{"lockfileVersion": 3}\n')
        before = self.inputs()
        installed = bridge / "node_modules/dependency/index.js"
        installed.parent.mkdir(parents=True)
        installed.write_text("installed dependency bytes\n")
        self.assertEqual(self.inputs(), before)
        lock.write_text('{"lockfileVersion": 3, "changed": true}\n')
        self.assertNotEqual(self.inputs(), before)

    def test_common_companion_seam_and_helper_changes_rebuild_android(self):
        for name in ("patches/common.diff", "patches/companion/extension.diff",
                     "session-deletion/core.mjs", "lib/android_recipe.py", "build-runtime.sh"):
            with self.subTest(name=name):
                before = self.inputs()
                file = self.runtime / name
                file.write_bytes(file.read_bytes() + b"# changed input\n")
                self.assertNotEqual(self.inputs(), before)
        before = self.inputs()
        self.pins["patches"]["common.diff"][VERSION]["file"]["after"] = "changed common pin"
        self.save()
        self.assertNotEqual(self.inputs(), before)


if __name__ == "__main__":
    unittest.main(verbosity=2)
