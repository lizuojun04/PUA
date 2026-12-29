from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


class BridgeStageTests(unittest.TestCase):
    def test_bridge_is_self_contained(self):
        runtime = Path(__file__).resolve().parents[1]
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / 'bridge'
            subprocess.run([sys.executable, runtime / 'lib/bridge_dependencies.py', '--out', out], check=True)
            self.assertFalse((out / 'node_modules').exists())
            self.assertFalse(any(p.is_symlink() for p in out.rglob('*')))
            subprocess.run(['node', '--input-type=module', '-e', "import './lib/index.js'"], check=True, cwd=out)


if __name__ == '__main__':
    unittest.main()
