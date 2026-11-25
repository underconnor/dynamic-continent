#!/bin/bash
set -euo pipefail
project_dir=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export DC_USAGE_INSTALL_FIXTURE="$work"
mkdir -p "$work/tools" "$work/live"
export PATH="$work/tools:$PATH"

# Redirect only the three install directories and the launchctl program.
python3 - "$project_dir/scripts/install-usage-agent-common.sh" "$work/installer.sh" <<'PY'
from pathlib import Path
import re
import sys
source = Path(sys.argv[1]).read_text()
for name in ("scripts", "directory", "agents"):
    source = re.sub(f'^    {name}="[^"]+"$', f'    {name}="$DC_USAGE_INSTALL_FIXTURE/live/{name}"',
                    source, count=1, flags=re.MULTILINE)
Path(sys.argv[2]).write_text(source)
PY
cat > "$work/tools/launchctl" <<'FIXTURE'
#!/bin/bash
set -eu
fixture=$DC_USAGE_INSTALL_FIXTURE
case "$1" in
    print) test -f "$fixture/loaded";;
    bootout) unlink "$fixture/loaded";;
    bootstrap)
        if [[ -f "$fixture/fail-bootstrap" ]]; then
            unlink "$fixture/fail-bootstrap"
            exit 1
        fi
        test -f "$3"
        touch "$fixture/loaded"
        ;;
    *) exit 12;;
esac
FIXTURE
cat > "$work/tools/mv" <<'FIXTURE'
#!/bin/bash
set -eu
fixture=$DC_USAGE_INSTALL_FIXTURE
if [[ -f "$fixture/fail-marker" && "${*: -1}" == */claude-usage.usage-agent ]]; then
    unlink "$fixture/fail-marker"
    exit 1
fi
exec /bin/mv "$@"
FIXTURE
chmod 700 "$work/tools/launchctl" "$work/tools/mv"

install_fixture() {
    bash -c 'set -euo pipefail; project_dir=$1; source "$2"; install_usage_provider "$3"' fx "$project_dir" "$work/installer.sh" "$1"
}
install_fixture codex-usage
cp -PRp "$work/live" "$work/snapshot"

for failure in fail-bootstrap fail-marker; do
    touch "$work/$failure"
    if install_fixture claude-usage; then
        echo "Installer did not report $failure" >&2
        exit 1
    fi
    test -f "$work/loaded"
    test ! -e "$work/$failure"
    diff -r "$work/snapshot" "$work/live"
done
echo 'PASS bootstrap and marker failures restore prior workers, registration, provider markers and signature pin'

lock="$work/live/directory/.install-lock"
shlock -f "$lock" -p "$$"
if install_fixture claude-usage; then
    echo 'Installer acquired a lock held by another process' >&2
    exit 1
fi
unlink "$lock"
test -f "$work/loaded"
diff -r "$work/snapshot" "$work/live"
echo 'PASS concurrent installation exits without changing the existing setup'
