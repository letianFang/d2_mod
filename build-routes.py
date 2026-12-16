"""Build the FarmHub route arrows using the pinned D2RNav Head exporter."""
import argparse
import hashlib
import io
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent
SOURCE = ROOT / '.reference-D2RNav'
REVISION = 'a74017b32635ef35f0658907f8d2f4ac38c7d26b'
PACKAGE = '15fb2d52b47487c18b4f9e6616858852acb53f63769b9458d1861a20e57e390f'
MOD = ROOT / 'mods/FarmHub/FarmHub.mpq'
SHADER = ROOT / 'shaders/routes.hlsl'
MANIFEST = ROOT / 'routes-assets.json'
VERSION = 'data/global/DataVersionBuild.txt'


def sha(data):
    return hashlib.sha256(data).hexdigest()


# Each supported area selects exactly one destination ID. The active slot
# depends on the pinned Head package's target order, including empty slots.
DESTINATIONS = {
    6: 20, 20: 21, 21: 22, 22: 23, 23: 24, 24: 25, 25: 142,  # Countess
    46: 162, 74: 154,  # True tomb, Summoner
    101: 102, 123: 124,  # Durance 3, Halls of Vaught
}


def select_routes(targets):
    routes = []
    for area, target in DESTINATIONS.items():
        ids = [t[0] if isinstance(t, list) else t for t in targets[str(area)]]
        if ids.count(target) != 1 or len(ids) > 8:
            raise ValueError(f'Invalid target {target} in area {area}')
        routes.append(dict(area=area, target=target, slot=ids.index(target)))
    return routes


def route_table(routes):
    lines = ['uint2 farmRoute(uint area) {']
    for route in routes:
        lines.append('    if (area == {area}u) return uint2({target}u, {slot}u);'.format(**route))
    return '\n'.join([*lines, '    return uint2(0, 0);', '}', ''])


def compile_shader(fxc, routes):
    wf = SOURCE / 'scripts/wayfinder'
    with tempfile.TemporaryDirectory() as tmp:
        # Relative paths work with either the SDK or a local FXC wrapper.
        for header in ('receiver.hlsli', 'core/contract.hlsli', 'display.hlsli',
                       'render/target.hlsli', 'render/offset.hlsli', 'render/projection.hlsli'):
            shutil.copyfile(wf / header, Path(tmp) / Path(header).name)
        (Path(tmp) / 'route_table.hlsli').write_bytes(route_table(routes).encode('ascii'))
        shutil.copyfile(SHADER, Path(tmp) / SHADER.name)
        subprocess.run([fxc, '/nologo', '/O3', '/WX', '/T', 'ps_5_0', '/E', 'main',
                        '/Fo', 'routes.cso', SHADER.name], cwd=tmp, check=True)
        return (Path(tmp) / 'routes.cso').read_bytes()


def build(fxc, check):
    revision = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=SOURCE, text=True).strip()
    if revision != REVISION or subprocess.check_output(['git', 'status', '--porcelain'], cwd=SOURCE):
        raise ValueError(f'Use a clean .reference-D2RNav checkout at {REVISION}')
    sys.path.insert(0, str(SOURCE))
    from tools.display import exporter
    import nav

    archive = SOURCE / 'packages/D2RNavHead.zip'
    if sha(archive.read_bytes()) != PACKAGE:
        raise ValueError('Expected D2RNavHead 2.1.0 for build 95039')
    targets = json.loads((SOURCE / 'config/targets.json').read_bytes())
    routes = select_routes(targets)
    baseline = (ROOT / '.original-build-95039' / VERSION).read_bytes()
    if baseline != b'95039' or (MOD / VERSION).read_bytes() != baseline:
        raise ValueError('Recheck navigation against this client build')

    code = compile_shader(fxc, routes)
    # The upstream exporter checks DXBC inputs/outputs, register bindings,
    # SHAD sizes and that no other entry in the entire package changed.
    custom = exporter.package('head', code)
    files = nav.read_zip(io.BytesIO(custom), nav.prefix('head'))
    original = nav.read_zip(archive, nav.prefix('head'))
    if files.pop(VERSION.lower()) != baseline or len(files) != 128:
        raise ValueError('Unexpected version or file count')
    del files['modinfo.json']
    existing = json.loads((ROOT / 'client-update-assets.json').read_bytes())['files']
    overlap = set(p.casefold() for p in files) & set(p.casefold() for p in existing)
    if overlap or any(not p.startswith(('data/hd/', 'data/global/tiles/')) for p in files):
        raise ValueError(f'Unexpected navigation override or FarmHub collision: {overlap}')
    if [p for p in files if files[p] != original[p]] != [nav.PS]:
        raise ValueError('Only the Resolve shader should change')

    manifest = {
        'build': '95039', 'routes': routes,
        'reference': 'https://github.com/gjy991229/D2RNav',
        'referenceCommit': REVISION, 'package': 'D2RNavHead 2.1.0',
        'packageSha256': PACKAGE,
        'originalSha256': {VERSION: sha(baseline), nav.PS: sha(original[nav.PS])},
        'shaderSourceSha256': sha(SHADER.read_bytes()),
        'shaderBytecodeSha256': sha(code),
        'files': {p: sha(data) for p, data in sorted(files.items())},
        'runtimeVerification': 'pending',
    }
    outputs = {MOD / p: data for p, data in files.items()}
    outputs[MANIFEST] = (json.dumps(manifest, indent=2) + '\n').encode()
    if check:
        for path, expected in outputs.items():
            if path.read_bytes() != expected:
                raise ValueError(f'Rebuild mismatch: {path}')
    else:
        for path, data in outputs.items():
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
    print(f'{"Verified" if check else "Built"} {len(files)} route navigation files for CN 95039.')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--fxc', default='fxc.exe', help='Windows SDK 10.0.26100.0 x64 FXC')
    parser.add_argument('--check', action='store_true', help='rebuild and compare without writing')
    args = parser.parse_args()
    compiler = shutil.which(args.fxc)
    if not compiler:
        parser.error('Pass --fxc with the path to the Windows SDK compiler.')
    build(str(Path(compiler).resolve()), args.check)
