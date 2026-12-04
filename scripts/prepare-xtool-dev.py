#!/usr/bin/env python3
"""Sync this checkout to an existing xtool dev rig and stamp its source version."""
import argparse
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
from zoneinfo import ZoneInfo

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--rig', required=True, type=Path, help='Existing development-only xtool wrapper')
parser.add_argument('--metadata', required=True, type=Path, help='Private build receipt outside the checkout')
parser.add_argument('--time-zone', default='UTC', help='Time zone for the numeric build timestamp')
args = parser.parse_args()
root = Path(__file__).resolve().parent.parent
rig = args.rig.expanduser().resolve()
metadata = args.metadata.expanduser().resolve()
if metadata.is_relative_to(root):
    parser.error('--metadata must be outside the source checkout')
if not all((rig / name).is_file() for name in ('xtool.yml', 'Package.swift', 'Info.plist')):
    parser.error('--rig must contain an existing xtool wrapper')
config = (rig / 'xtool.yml').read_text()
if not re.search(r'^bundleID:\s*[^\s]+\.dev\s*$', config, re.M):
    parser.error('xtool bundleID must end in .dev')
project = (root / 'project.yml').read_text()
match = re.search(r'^\s+MARKETING_VERSION:\s*[\'"]?(\d+\.\d+\.\d+)[\'"]?\s*$', project, re.M)
if not match:
    parser.error('project.yml must declare a numeric MARKETING_VERSION')
version = match.group(1)
commit = subprocess.check_output(['git', '-C', str(root), 'rev-parse', '--short', 'HEAD'], text=True).strip()
digest = hashlib.sha256()
for path in sorted(list((root / 'Sources').rglob('*.swift')) + [root / 'project.yml']):
    digest.update(str(path.relative_to(root)).encode() + b'\0' + path.read_bytes() + b'\0')
revision = commit + '.' + digest.hexdigest()[:8]
now = datetime.now(timezone.utc)
stamp = now.astimezone(ZoneInfo(args.time_zone)).strftime('%Y%m%d%H%M%S')
info_path = rig / 'Info.plist'
info = plistlib.loads(info_path.read_bytes())
if int(info.get('CFBundleVersion', '0')) > int(stamp):
    parser.error('Build timestamp would go backwards; check --time-zone and the clock')
for name in ('App', 'Core'):
    subprocess.run(['rsync', '-a', '--delete', str(root / 'Sources' / name) + '/', str(rig / 'Sources' / name) + '/'], check=True)
shutil.copy2(root / 'Assets.xcassets/AppMark.imageset/AppMark.png', rig / 'Resources/AppMark.png')
if '- Resources/AppMark.png' not in config:
    if '- Resources/microphone-server.jar' not in config:
        parser.error('xtool.yml is missing the Android microphone resource')
    (rig / 'xtool.yml').write_text(config.replace('- Resources/microphone-server.jar', '- Resources/microphone-server.jar\n- Resources/AppMark.png'))
info.update(CFBundleShortVersionString=version + '+' + revision, CFBundleVersion=stamp,
            ScrcpySourceRevision=revision, ScrcpyBuildTime=now.isoformat(timespec='seconds'),
            NSLocationWhenInUseUsageDescription='Find your approximate city when an AI task needs it. Only the city is shared with your selected AI provider.',
            NSLocationDefaultAccuracyReduced=True,
            ScrcpyBuildTimeZone=args.time_zone, UIBackgroundModes=['audio'])
info_path.write_bytes(plistlib.dumps(info, sort_keys=False))
receipt = dict(worktree=str(root), sourceCommit=commit, sourceDigest=digest.hexdigest(),
               revision=revision, buildTime=info['ScrcpyBuildTime'], version=info['CFBundleShortVersionString'], build=stamp)
metadata.write_text(json.dumps(receipt, indent=2) + '\n')
print(receipt['version'], receipt['build'], receipt['buildTime'])
