"""Apply the audited CN 95039 update using extracted current client originals.

37 original resources were compared against CN 93854. Only the version marker,
seven Spanish strings, and councilmember1 texture dependencies changed. The
council model is not overridden by FarmHub. All other existing features retain
their audited assets; the Chinese name labels are rebuilt on the new strings.
"""
import hashlib
import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
MOD = ROOT / 'mods/FarmHub/FarmHub.mpq'


def sha(data):
    return hashlib.sha256(data).hexdigest()


def build():
    manifest_path = ROOT / 'client-update-assets.json'
    manifest = json.loads(manifest_path.read_text(encoding='utf-8'))
    baseline = ROOT / manifest['baseline']
    for relative, expected in manifest['originalSha256'].items():
        assert sha((baseline / relative).read_bytes()) == expected, relative
    changed = {p for p, h in manifest['originalSha256'].items()
               if h != manifest['previousClientSha256'][p]}
    assert changed == set(manifest['changedClientFiles'])
    assert not (MOD / 'data/hd/character/enemy/councilmember1.json').exists()
    version = (baseline / 'data/global/DataVersionBuild.txt').read_bytes()
    assert version == b'95039'
    subprocess.run([sys.executable, str(ROOT / 'build-item-labels.py')], check=True)
    (MOD / 'data/global/DataVersionBuild.txt').write_bytes(version)
    # Source overrides unrelated to this update must retain their previous bytes.
    previous = manifest['previousCommit']
    # The D2RNav overlay has its own source, builder and audit. Keep the
    # 95039 migration record scoped to the files that existed at migration.
    routes = json.loads((ROOT / 'routes-assets.json').read_bytes())['files']
    assert not manifest['files'].keys() & routes.keys()
    actual = {f.relative_to(MOD).as_posix() for f in MOD.rglob('*') if f.is_file()}
    expected = manifest['files'].keys() | routes.keys()
    assert actual == expected, actual ^ expected
    for relative, digest in routes.items():
        assert sha((MOD / relative).read_bytes()) == digest, relative
    # The four Wild Temple scenes now derive from the original CN layouts.
    subprocess.run([sys.executable, str(ROOT / 'build-navigation.py'), '--check'], check=True)
    scenes = json.loads((ROOT / 'navigation-assets.json').read_bytes())['originalSha256']
    assert len(scenes) == 4 and all(p.startswith('data/hd/env/preset/expansion/wildtemple/nihl') for p in scenes)
    for relative in manifest['files']:
        if relative in scenes:
            continue
        file = MOD / relative
        if relative in ('data/global/DataVersionBuild.txt', 'data/local/lng/strings/item-names.json'):
            continue
        old = subprocess.check_output(['git', 'show', f'{previous}:mods/FarmHub/FarmHub.mpq/{relative}'], cwd=ROOT)
        assert file.read_bytes() == old, f'Unexpected unrelated override change: {relative}'
    manifest['files'] = {p: sha((MOD / p).read_bytes()) for p in manifest['files']}
    manifest_path.write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8', newline='\n')
    print('Audited 37 client originals and preserved all unrelated overrides for CN 95039.')


if __name__ == '__main__':
    build()
