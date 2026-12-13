#!/usr/bin/env python3
"""Fetch pinned, checksum-verified static FFmpeg tools for both Mac architectures."""
import concurrent.futures, hashlib, pathlib, urllib.request, zipfile, io, subprocess
root = pathlib.Path(__file__).resolve().parent.parent
builds = {'arm64': ('arm64', '1795207104_9.1'), 'x86_64': ('amd64', '1795212433_9.1')}
def fetch(item):
    arch, tool = item
    dest = root / 'vendor' / arch / tool
    if dest.exists():
        return f'Already present: {arch}/{tool}'
    remote, version = builds[arch]
    url = f'https://ffmpeg.martin-riedl.de/download/macos/{remote}/{version}/{tool}.zip'
    checksum = subprocess.check_output(['curl', '-fsSL', '--retry', '3', '--max-time', '60', url + '.sha256']).decode().split()[0]
    data = subprocess.check_output(['curl', '-fsSL', '--retry', '3', '--max-time', '180', url])
    if hashlib.sha256(data).hexdigest() != checksum:
        raise RuntimeError('Checksum mismatch: ' + url)
    dest.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        name = next(n for n in archive.namelist() if pathlib.PurePosixPath(n).name == tool)
        dest.write_bytes(archive.read(name))
    dest.chmod(0o755)
    (dest.parent / (tool + '.provenance.txt')).write_text(f'{url}\nArchive SHA256: {checksum}\n')
    return f'Verified and downloaded: {arch}/{tool}'
with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
    for result in pool.map(fetch, [(arch, tool) for arch in builds for tool in ['ffmpeg', 'ffprobe']]):
        print(result, flush=True)
