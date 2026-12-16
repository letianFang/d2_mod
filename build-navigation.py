"""Rebuild Nihlathak overlays on CN originals; optionally refresh legacy assets."""
import argparse
import copy
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess

ROOT = Path(__file__).resolve().parent
REFERENCE = ROOT / '.reference-d2r-advanced'
SOURCE = REFERENCE / 'mods/D2rAdvanced/D2rAdvanced.mpq'
TARGET = ROOT / 'mods/FarmHub/FarmHub.mpq'
BASE = ROOT / '.original-build-95039'
MANIFEST = ROOT / 'navigation-assets.json'
AUDIT = ROOT / 'client-update-assets.json'
DIRECTIONS = {'n': '0045', 'e': '0315', 's': '0225', 'w': '0135'}


def write(relative, value):
    path = TARGET / relative
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2) + '\n', encoding='utf-8', newline='\r\n')


def copy_asset(relative):
    path = SOURCE / relative
    if not path.is_file():
        raise FileNotFoundError(path)
    destination = TARGET / relative
    destination.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(path, destination)


tiles = [
    'act_3_mephisto_down_l', 'act_3_mephisto_down_r',
    'act_5_baal_temple_down_l', 'act_5_baal_temple_down_r',
    'act_5_temple_down', 'act_1_catacombs_down',
    'act_1_crypt_down',
]


def refresh_reference(commit):
    actual = subprocess.check_output(['git', '-C', str(REFERENCE), 'rev-parse', 'HEAD'], text=True).strip()
    if actual != commit:
        raise ValueError(f'Expected d2r-advanced {commit}')
    beam = 'data/hd/vfx/particles/overlays/object/horadric_light/fx_horadric_light.particles'
    prefab = 'data/hd/env/porory/beacon/pf_beacon_downstairs.json'
    for tile in tiles:
        relative = f'data/hd/roomtiles/{tile}.json'
        value = json.loads((SOURCE / relative).read_text(encoding='utf-8-sig'))
        original_vfx = next(e for e in value['entities'] if e['name'] == 'entity_vfx1')
        light = copy.deepcopy(original_vfx)
        light['name'] = 'FarmHubEntranceBeam'
        light['id'] = 3900000001
        next(c for c in light['components'] if c['type'] == 'VfxDefinitionComponent')['filename'] = beam
        value['entities'].append(light)
        beacon = next((e for e in value['entities'] if any(c['type'] == 'PrefabPlacementDefinitionComponent' for c in e['components'])), None)
        if beacon is None:
            template = json.loads((SOURCE / 'data/hd/roomtiles/act_5_temple_down.json').read_text())
            beacon = copy.deepcopy(template['entities'][-1])
            value['entities'].append(beacon)
        next(c for c in beacon['components'] if c['type'] == 'PrefabPlacementDefinitionComponent')['prefab'] = prefab
        value['dependencies']['particles'].append({'path': beam})
        value['dependencies']['json'].append({'path': prefab})
        write(relative, value)

    # Keep the established beacon dimensions and placement until in-game QA.
    value = json.loads(re.sub(r'(?m)^\s*//[^\n]*', '', (SOURCE / prefab).read_text()))
    for i, entity in enumerate(value['entities']):
        entity['id'] = 3900000100 + i
    texture = 'data/hd/env/porory/beacon/texture/beacon_c03_s07_o100.texture'
    value['dependencies']['textures'].append({'path': texture})
    write(prefab, value)
    # D2R texture references can resolve to separate alpha and RGB resources.
    for path in (SOURCE / texture).parent.glob('beacon_c03_s07_o100*.texture'):
        copy_asset(path.relative_to(SOURCE).as_posix())

    for angle in DIRECTIONS.values():
        particle = f'data/hd/directionarrows/particles/directionarrows_{angle}.particles'
        copy_asset(particle)
        # Include custom texture references even if they are unused compiled material slots.
        refs = set(re.findall(rb'data/[A-Za-z0-9_./$-]+\.texture', (SOURCE / particle).read_bytes()))
        for ref in refs:
            relative_texture = ref.decode()
            if relative_texture.startswith(('data/hd/directionarrows/', 'data/hd/nickname/')):
                candidates = list((SOURCE / relative_texture).parent.glob(Path(relative_texture).stem + '*.texture'))
                if not candidates:
                    # Reference contains stale, unused nickname material slots. Supply
                    # a valid fallback texture without altering the binary particle format.
                    fallback = SOURCE / 'data/hd/directionarrows/textures/directionarrows_0045.texture'
                    destination = TARGET / relative_texture
                    destination.parent.mkdir(parents=True, exist_ok=True)
                    shutil.copyfile(fallback, destination)
                    continue
                for candidate in candidates:
                    copy_asset(candidate.relative_to(SOURCE).as_posix())


def arrow(i, particle):
    # Keep the eleven original FarmHub transforms and IDs in each layout.
    return {
        'type': 'Entity', 'name': f'FarmHubNihlathakArrow{i:02}', 'id': 3900000200 + i,
        'components': [
            {'type': 'VfxDefinitionComponent', 'name': 'entity_root_VfxDefinition',
             'filename': particle, 'hardKillOnDestroy': False},
            {'type': 'TransformDefinitionComponent', 'name': 'component_transform1',
             'position': {'x': round(420 + 3.4 * i, 1), 'y': 20, 'z': 453},
             'orientation': {'x': 0.0, 'y': 0.0, 'z': 0.0, 'w': 1.0},
             'scale': {'x': 1, 'y': 1, 'z': 1}, 'inheritOnlyPosition': False},
        ],
    }


def scene_bytes(original, angle):
    scene = json.loads(original)
    particle = f'data/hd/directionarrows/particles/directionarrows_{angle}.particles'
    additions = [arrow(i, particle) for i in range(11)]
    entities = scene['entities']
    particles = scene['dependencies']['particles']
    ids = {e['id'] for e in entities}
    if any(e['id'] in ids for e in additions) or {'path': particle} in particles:
        raise ValueError('Expected an unmodified Wild Temple scene')
    # Insert only two fragments. Re-encoding the full scene changes float literals.
    data = original
    for end, items in [(b'],"models":', [{'path': particle}]), (b'],"terrain":', additions)]:
        if data.count(end) != 1:
            raise ValueError(f'Unexpected CN scene layout at {end!r}')
        fragment = json.dumps(items, separators=(',', ':')).encode()[1:-1]
        data = data.replace(end, b',' + fragment + end, 1)
    particles.append({'path': particle})
    entities.extend(additions)
    if json.loads(data) != scene:
        raise ValueError('Unrelated scene data changed')
    return data


def build(check, refresh):
    manifest = json.loads(MANIFEST.read_bytes())
    audit = json.loads(AUDIT.read_bytes())
    if (BASE / 'data/global/DataVersionBuild.txt').read_bytes() != b'95039':
        raise ValueError('Expected CN 95039')
    if refresh:
        refresh_reference(manifest['referenceCommit'])
    outputs = {}
    originals = {}
    for direction, angle in DIRECTIONS.items():
        rel = f'data/hd/env/preset/expansion/wildtemple/nihl{direction}.json'
        raw = (BASE / rel).read_bytes()
        originals[rel] = hashlib.sha256(raw).hexdigest()
        if originals[rel] != audit['originalSha256'][rel]:
            raise ValueError(f'Unexpected original: {rel}')
        data = scene_bytes(raw, angle)
        outputs[TARGET / rel] = data
        manifest['files'][rel] = audit['files'][rel] = hashlib.sha256(data).hexdigest()
    for rel, expected in manifest['files'].items():
        if rel not in originals and hashlib.sha256((TARGET / rel).read_bytes()).hexdigest() != expected:
            raise ValueError(f'Legacy navigation asset changed: {rel}')
    manifest.update(version='1.6.0', build='95039', directionAngles=DIRECTIONS, originalSha256=originals)
    for path, value in [(MANIFEST, manifest), (AUDIT, audit)]:
        outputs[path] = (json.dumps(value, indent=2) + '\n').encode()
    for path, data in outputs.items():
        if check:
            if path.read_bytes() != data:
                raise ValueError(f'Navigation rebuild mismatch: {path}')
        else:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
    print('Checked four CN 95039 layouts and 44 Nihlathak arrows.')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument('--check', action='store_true', help='compare without writing')
    mode.add_argument('--refresh-reference', action='store_true', help='also rebuild legacy beacons and particles')
    args = parser.parse_args()
    build(args.check, args.refresh_reference)
