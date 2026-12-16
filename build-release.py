"""Create a deterministic FarmHub player ZIP after checking Battle.net's CN build."""
import hashlib
import json
from pathlib import Path
import subprocess
import sys
from urllib.request import urlopen
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED

ROOT = Path(__file__).resolve().parent
MOD = ROOT / 'mods/FarmHub/FarmHub.mpq'
VERSION = '1.6.0'
CLIENT = '3.4.95039'
PRODUCT = 'osic'
BUILD_CONFIG = '21b8dcd36b569e3751cb06ecad808de4'
ENDPOINT = f'https://cn.version.battlenet.com.cn/v2/products/{PRODUCT}/versions'


def cn_record(text):
    lines = [s for s in text.splitlines() if s and not s.startswith('#')]
    header = [s.split('!')[0] for s in lines[0].split('|')]
    records = [dict(zip(header, row.split('|'), strict=True)) for row in lines[1:]]
    cn, = [row for row in records if row['Region'] == 'cn']
    if cn['VersionsName'] != CLIENT or cn['BuildId'] != CLIENT.split('.')[-1]:
        raise ValueError(f"Battle.net CN now serves {cn['VersionsName']}. Re-audit the client before release.")
    if cn['BuildConfig'] != BUILD_CONFIG:
        raise ValueError('Battle.net CN build configuration changed. Re-audit before release.')
    return cn


def payload(cn):
    files = {}
    for source in ('client-update-assets.json', 'routes-assets.json'):
        audit = json.loads((ROOT / source).read_bytes())
        if audit['build'] != cn['BuildId']:
            raise ValueError(f'Client mismatch in {source}')
        for rel, digest in audit['files'].items():
            path = MOD / rel
            key = path.relative_to(ROOT).as_posix()
            data = path.read_bytes()
            if key in files or hashlib.sha256(data).hexdigest() != digest:
                raise ValueError(f'Duplicate or modified resource: {key}')
            files[key] = data
    if len({k.casefold() for k in files}) != 188 or len(files) != 188:
        raise ValueError('Expected 188 distinct runtime files')
    record = dict(version=VERSION, product=PRODUCT, client=CLIENT, buildConfig=cn['BuildConfig'],
                  source=ENDPOINT, files=len(files), inGameVerification='pending')
    files['release-info.json'] = (json.dumps(record, indent=2) + '\n').encode()
    for name in ('README.md', 'install.ps1', 'verify.ps1', 'item-label-rules.json',
                 'docs/DOWNLOADS.md', 'docs/MAINTENANCE.md', 'docs/D2RNav-LICENSE.md',
                 'shaders/routes.hlsl', 'build-*.py', '*-assets.json'):
        paths = list(ROOT.glob(name))
        if not paths:
            raise FileNotFoundError(name)
        for path in paths:
            files[path.relative_to(ROOT).as_posix()] = path.read_bytes()
    return files


def build():
    with urlopen(ENDPOINT, timeout=20) as response:
        cn = cn_record(response.read().decode('utf-8-sig'))
    print('Battle.net CN', cn['VersionsName'], cn['BuildConfig'])
    subprocess.run([sys.executable, str(ROOT / 'build-navigation.py'), '--check'], check=True)
    assets = payload(cn)
    output = ROOT / f'FarmHub-v{VERSION}.zip'
    with ZipFile(output, 'w') as archive:
        for name, data in sorted(assets.items()):
            info = ZipInfo(name)
            info.create_system = 0
            info.external_attr = 0o644 << 16
            archive.writestr(info, data, ZIP_DEFLATED, compresslevel=9)
    with ZipFile(output) as archive:
        for name, data in assets.items():
            if archive.read(name) != data:
                raise ValueError(f'ZIP verification failed: {name}')
    digest = hashlib.sha256(output.read_bytes()).hexdigest()
    output.with_suffix('.zip.sha256').write_bytes(f'{digest}  {output.name}\n'.encode())
    print(output.name, digest)


if __name__ == '__main__':
    build()
