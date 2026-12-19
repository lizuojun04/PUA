"""Run one pinned PyPI MCP server without installing into the guest Python."""
import fcntl
import os
from pathlib import Path
import re
import subprocess
import sys
import venv

name, version, *args = sys.argv[1:]
if not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9_.-]*', name) or not re.fullmatch(r'[0-9][A-Za-z0-9_.+-]*', version):
    raise SystemExit('Invalid package specifier')
root = Path.home() / '.cache' / 'dsh-go' / 'mcp' / name / version
root.mkdir(parents=True, exist_ok=True)
python = root / 'bin' / 'python'
with (root / '.lock').open('w') as lock:
    fcntl.flock(lock, fcntl.LOCK_EX)
    if not (root / '.ready').is_file():
        venv.create(root, symlinks=True, with_pip=False)
        subprocess.run(
            [sys.executable, '-I', '-m', 'pip', '--python', str(python), 'install',
             '--disable-pip-version-check', '--no-input', f'{name}=={version}'],
            env={key: os.environ[key] for key in ('HOME', 'PATH', 'TMPDIR', 'LANG', 'SSL_CERT_FILE') if key in os.environ},
            stdout=sys.stderr, check=True,
        )
        (root / '.ready').touch()
os.environ['PATH'] = str(root / 'bin') + os.pathsep + os.environ['PATH']
# Resolve the package's declared console entry, including packages whose
# executable name differs from the PyPI project name.
entry = """
from importlib.metadata import distribution
import sys
name = sys.argv.pop(1)
commands = [e for e in distribution(name).entry_points if e.group == 'console_scripts']
command = next((e for e in commands if e.name == name), None)
if command is None and len(commands) == 1:
    command = commands[0]
if command is None:
    raise SystemExit('No unambiguous console script')
if __import__("os").environ.get("DSH_GO_PREPARE_MCP") == "1":
    sys.exit(0)
sys.argv[0] = command.name
sys.exit(command.load()())
"""
os.execv(python, [str(python), '-I', '-c', entry, name, *args])
