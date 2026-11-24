#!/usr/bin/env python3
"""Run with `python3 QA/check-airdrop-presentation.py`.

Compile the current host model with isolated session files and a synthetic sharing
service. Replace the storage path and GUI activation boundaries for this check.
"""
from pathlib import Path
import subprocess
import tempfile

qa = Path(__file__).resolve().parent
repo = qa.parent
source = (repo / 'Sources/Host/HostSessionModel.swift').read_text()


def replace_slice(start, end, replacement):
    global source
    if source.count(start) != 1 or source.count(end) != 1:
        raise SystemExit('Host test seam changed: ' + start.strip())
    first = source.index(start)
    last = source.index(end, first + len(start))
    source = source[:first] + replacement + source[last:]


replace_slice('    init() {\n', '        } catch {\n            store = nil',
              '    init(checkDirectory: URL) {\n        do {\n            store = try SessionStore(directory: checkDirectory)\n')
replace_slice('    private func activateForAirDrop(_ id: UUID) {\n', '    private func clearAirDropFocus(',
              '    private func activateForAirDrop(_ id: UUID) {}\n\n')
window = 'func shareDroppedFiles(_ urls: [URL], from _: NSWindow)'
if source.count(window) != 1:
    raise SystemExit('Host test seam changed: ' + window)
source = source.replace(window, 'func shareDroppedFiles(_ urls: [URL], from _: NSWindow?)')
source += '\nextension HostSessionModel {\n    var checkedDropOutcome: ShareOutcome? { store?.lastDropOutcome }\n}\n'

with tempfile.TemporaryDirectory(prefix='dc-airdrop-presentation-') as directory:
    work = Path(directory)
    model = work / 'HostSessionModel.swift'
    model.write_text(source)
    subprocess.run([
        'xcrun', 'swiftc', '-swift-version', '6', '-emit-library', '-emit-module', '-module-name', 'IslandCore',
        '-emit-module-path', str(work / 'IslandCore.swiftmodule'), '-Xlinker', '-install_name',
        '-Xlinker', '@rpath/libIslandCore.dylib', '-o', str(work / 'libIslandCore.dylib'),
        *map(str, sorted((repo / 'Sources/Core').glob('*.swift'))),
    ], check=True)
    executable = work / 'AirDropPresentationChecks'
    subprocess.run([
        'xcrun', 'swiftc', '-swift-version', '6', '-I', str(work), '-L', str(work), '-lIslandCore',
        '-Xlinker', '-rpath', '-Xlinker', str(work),
        str(repo / 'Sources/ActivityHost/NativeActivityBridge.swift'), str(repo / 'Sources/Host/DCLocalization.swift'), str(repo / 'Sources/Host/DCShelfError.swift'), str(model),
        str(qa / 'AirDropPresentationChecks.swift'), '-o', str(executable),
    ], check=True)
    subprocess.run([str(executable), str(work)], check=True, timeout=15)
