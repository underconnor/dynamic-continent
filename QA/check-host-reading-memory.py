#!/usr/bin/env python3
"""Run with `python3 QA/check-host-reading-memory.py`.

Compile the current host prompter methods with synthetic app identities and a
private notification center. No NSApplication, actual workspace or window is used.
"""

from hashlib import sha256
from pathlib import Path
import subprocess
import tempfile


qa = Path(__file__).resolve().parent
path = qa.parent / 'Sources/Host/ShelfToolSession.swift'
source = path.read_text()
staged = source
for real, fixture in [
    ('NSWorkspace.shared.notificationCenter', 'FixtureWorkspace.notifications'),
    ('NSWorkspace.shared.frontmostApplication', 'FixtureWorkspace.frontmost'),
    ('NSRunningApplication', 'FixtureApplication'),
    ('NSApp.activate()', 'FixtureWorkspace.activateHost()'),
    ('NotchDropController', 'FixtureNotch'),
    ('NSView', 'FixtureHostedView'),
]:
    if real not in staged:
        raise SystemExit(f'Production environment seam changed: {real}')
    staged = staged.replace(real, fixture)
assert 'NSWorkspace.shared' not in staged and 'NSApp.' not in staged

with tempfile.TemporaryDirectory(prefix='dc-host-reading-checks-') as directory:
    generated = Path(directory) / 'GeneratedHost.swift'
    executable = Path(directory) / 'HostReadingMemoryChecks'
    generated.write_text(staged)
    subprocess.run([
        'xcrun', 'swiftc', '-swift-version', '6', str(generated), str(qa / 'HostReadingMemoryChecks.swift'),
        '-o', str(executable),
    ], check=True)
    print('Production ShelfToolSession source SHA256:', sha256(source.encode()).hexdigest(), flush=True)
    subprocess.run([str(executable)], check=True, timeout=10)
