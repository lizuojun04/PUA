#!/usr/bin/env python3
import argparse
import shutil
from pathlib import Path

BRIDGE = Path(__file__).resolve().parents[1] / 'bridge' / 'pua-bridge'


def stage(out):
    shared = BRIDGE.parents[1] / 'agent-host/lib'
    for path in (BRIDGE / 'lib').rglob('*'):
        if path.is_symlink() and not path.resolve(strict=True).is_relative_to(shared):
            raise ValueError(f'Unexpected bridge source link: {path}')
    shutil.copytree(BRIDGE, out, symlinks=False, ignore=shutil.ignore_patterns('node_modules'))


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--out', required=True, type=Path)
    stage(parser.parse_args().out)
