"""Overlay the rebuilt components on the exact upstream RootHide package."""
import hashlib
import io
import lzma
from pathlib import Path
import subprocess
import sys
import tarfile

base = Path(sys.argv[1]).resolve()
if hashlib.sha256(base.read_bytes()).hexdigest() != 'd193c611f4de2ae482e19486509e3ddc67d13cc2be2e33649f3a6f866c2d1387':
    sys.exit('Expected the official 0.5.5 iphoneos-arm64e package')
out = Path('build/store5')
app = 'Applications/EncoreLite.app/'
lib = 'Library/MobileSubstrate/DynamicLibraries/'
changes = {
    app+'EncoreLite': (out/'EncoreLite').read_bytes(),
    lib+'EncoreInstaller.dylib': (out/'EncoreInstaller.dylib').read_bytes(),
    lib+'EncoreInstaller.plist': Path('tweak/installer/EncoreInstaller.plist').read_bytes(),
    'usr/libexec/encore-lite/widget-memory': (out/'widget-memory').read_bytes(),
}
for lang in ('en', 'zh-Hans'):
    path = lang+'.lproj/Localizable.strings'
    changes[app+path] = subprocess.check_output(['plutil', '-convert', 'binary1', '-o', '-', 'tweak/app/'+path])
files = {}


def repack(member, replacements):
    src = subprocess.check_output(['ar', 'p', base, member])
    buf = io.BytesIO()
    with tarfile.open(fileobj=io.BytesIO(src)) as old, tarfile.open(fileobj=buf, mode='w', format=tarfile.GNU_FORMAT) as new:
        for entry in old:
            name = entry.name.removeprefix('./')
            if name in (lib+'EncoreStore.plist', lib+'EncoreStore.dylib'):
                continue
            if not entry.isfile():
                new.addfile(entry)
                continue
            data = replacements.pop(name) if name in replacements else old.extractfile(entry).read()
            if member == 'data.tar.xz':
                files[name] = data
            entry.size = len(data)
            new.addfile(entry, io.BytesIO(data))
    if replacements:
        sys.exit('Missing upstream files: '+str(list(replacements)))
    return lzma.compress(buf.getvalue(), preset=3)


data = repack('data.tar.xz', changes)
control = Path('tweak/package/control').read_text().replace('@ARCHITECTURE@', 'iphoneos-arm64e').rstrip()
control += f'\nInstalled-Size: {sum(map(len, files.values()))//1024}\n'
postrm = Path('tweak/package/postrm').read_text().replace('@ROOT@', '').replace('@STATE@', '/var/lib/encore-lite')
md5 = ''.join(f'{hashlib.md5(files[name]).hexdigest()}  {name}\n' for name in sorted(files))
meta = repack('control.tar.xz', {'control': control.encode(), 'postrm': postrm.encode(), 'md5sums': md5.encode()})
with (out/'dev.px86.encore-lite_0.5.5+store5_iphoneos-arm64e.deb').open('wb') as target:
    target.write(b'!<arch>\n')
    for name, blob in [('debian-binary', b'2.0\n'), ('control.tar.xz', meta), ('data.tar.xz', data)]:
        target.write(f'{name:<16}{1797984000:<12}{0:<6}{0:<6}{100644:<8}{len(blob):<10}`\n'.encode())
        target.write(blob)
        if len(blob) % 2:
            target.write(b'\n')
