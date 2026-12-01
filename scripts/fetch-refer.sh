#!/usr/bin/env bash
# Clone the feeds.toml sources into refer/. Commits are checked, not just tags.
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$ROOT"
python3 - <<'PY'
import subprocess, tomllib
from pathlib import Path
feeds = tomllib.loads(Path('feeds.toml').read_text())
for source in feeds['source']:
    name, git, ref, commit = source['name'], source['git'], source['ref'], source['commit']
    dest = Path('refer') / name
    if not (dest / '.git').is_dir():
        dest.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run(['git', 'clone', '--depth', '1', '--branch', ref, git, str(dest)], check=True)
    actual = subprocess.check_output(['git', '-C', dest, 'rev-parse', 'HEAD'], text=True).strip()
    if actual != commit:
        raise SystemExit(f'{name}: HEAD {actual} != pinned {commit}')
    print(f'{name} {actual}')
PY
