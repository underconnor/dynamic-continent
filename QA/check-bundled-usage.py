#!/usr/bin/env python3
"""Validate the signed helper topology in a distribution copy of the app."""

from pathlib import Path
import plistlib
import subprocess
import sys


app = Path(sys.argv[1])
identity = 'kr.flyjung.DynamicContinent'
setup_id = identity + '.UsageSetup'
agent = setup_id + '.UsageQueries'
group = 'W5CNT3DMCU.' + identity + '.UsageControl'
helper = app / 'Contents/Library/LoginItems/Dynamic Continent Usage.app'
contents = helper / 'Contents'
executables = contents / 'MacOS'


def entitlements(path):
    output = subprocess.check_output(
        ['codesign', '-d', '--entitlements', '-', '--xml', path], stderr=subprocess.DEVNULL
    )
    return plistlib.loads(output) if output else {}


assert helper.is_dir(), 'The public bundle has no nested Usage setup app'
launch_agent = plistlib.loads((contents / 'Library/LaunchAgents' / f'{agent}.plist').read_bytes())
assert launch_agent == {'Label': agent, 'BundleProgram': 'Contents/MacOS/usage-agent', 'MachServices': {agent: True}}
host_entitlements = entitlements(app)
assert host_entitlements['com.apple.security.app-sandbox'] is True
assert host_entitlements['com.apple.security.application-groups'] == [group]
assert host_entitlements['com.apple.security.temporary-exception.mach-lookup.global-name'] == [agent]
helper_entitlements = entitlements(helper)
assert not helper_entitlements.get('com.apple.security.app-sandbox')
assert helper_entitlements['com.apple.security.application-groups'] == [group]
for path, identifier in [(helper, setup_id), (executables / 'usage-agent', agent),
                         (executables / 'codex-usage', setup_id + '.codex-usage'),
                         (executables / 'claude-usage', setup_id + '.claude-usage'),
                         (executables / 'agy-usage', setup_id + '.agy-usage')]:
    rule = f'anchor apple generic and certificate leaf[subject.OU] = "W5CNT3DMCU" and identifier "{identifier}"'
    subprocess.run(['codesign', '--verify', '--strict', '-R=' + rule, path], check=True)
    assert not entitlements(path).get('com.apple.security.app-sandbox')
print('PASS sandboxed host, signed setup app, exact launchd plist and same-team signed usage agent/workers')
