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
path = qa.parent / 'Sources/Host/DynamicContinentApp.swift'
source = path.read_text()


def between(start, end):
    if source.count(start) != 1 or source.count(end) != 1:
        raise SystemExit(f'Production source boundary changed: {start.strip()} or {end.strip()}')
    begin = source.index(start)
    return source[begin:source.index(end, begin + len(start))]


case = '        case .openPrompter:\n'
handler = between(case, '        case .openChecklist:').removeprefix(case)
popover_close = '    func popoverDidClose('
methods = between('    private func rememberReadingApplication(', popover_close)
close_start = source.index(popover_close)
close_end = source.index('\n    }\n', close_start) + len('\n    }\n')
methods += source[close_start:close_end]
fields = '\n'.join(line for line in source.splitlines() if line.startswith((
    '    private var toolPopover:', '    private var returnToApplication:', '    private var readingAppObservation:',
)))
if len(fields.splitlines()) != 3:
    raise SystemExit('Production app-memory fields changed')
staged = 'final class CheckedHost {\n' + fields + '''
    private let statusItem: FixtureStatusItem? = nil
    let notch = FixtureNotch()
    func refreshDisplayedWidgets() {}
    var popover: NSPopover? { toolPopover }
    var remembered: NSRunningApplication? { returnToApplication }
    var observing: Bool { readingAppObservation != nil }

    func subscribeForFixture(_ popover: NSPopover) {
        observeReadingApplication(for: popover)
    }

    func openPrompter() {
''' + handler + '    }\n\n' + methods + '\n}\n'
for original, fixture in [
    ('NSWorkspace.shared.notificationCenter', 'FixtureWorkspace.notifications'),
    ('NSWorkspace.shared.frontmostApplication', 'FixtureWorkspace.frontmost'),
    ('NSRunningApplication', 'FixtureApplication'),
    ('NSApp.activate()', 'FixtureWorkspace.activateHost()'),
    ('NSApp.isActive', 'FixtureWorkspace.hostIsActive'),
    ('NSApp.keyWindow', 'FixtureWorkspace.keyWindow'),
    (' is NotchPanel', ' is FixtureNotchWindow'),
    ('content(popover).environment(\\.locale, DCLanguage.current.locale)', 'content(popover)'),
    ('NSHostingController(rootView:', 'FixtureHostingController(rootView:'),
    ('NSPopover', 'FixturePopover'),
    ('ShelfPrompter(', 'FixturePrompter('),
]:
    if original not in staged:
        raise SystemExit(f'Production environment seam changed: {original}')
    staged = staged.replace(original, fixture)
for real_api in ['NSWorkspace.shared', 'NSApp.', 'NSApplication', 'NSPopover', 'NSHostingController', 'NSRunningApplication', 'NSScreen']:
    if real_api in staged:
        raise SystemExit(f'Real desktop API in generated fixture: {real_api}')

with tempfile.TemporaryDirectory(prefix='dc-host-reading-checks-') as directory:
    generated = Path(directory) / 'GeneratedHost.swift'
    executable = Path(directory) / 'HostReadingMemoryChecks'
    generated.write_text('import AppKit\nimport Combine\nimport SwiftUI\n\n@MainActor\n' + staged)
    subprocess.run([
        'xcrun', 'swiftc', '-swift-version', '6', str(generated), str(qa / 'HostReadingMemoryChecks.swift'),
        '-o', str(executable),
    ], check=True)
    print('Production HostAppDelegate source SHA256:', sha256(source.encode()).hexdigest(), flush=True)
    subprocess.run([str(executable)], check=True, timeout=10)
