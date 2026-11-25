#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
service="kr.flyjung.DynamicContinent.QA.UsageQueries.$$"
client=kr.flyjung.DynamicContinent.QA.UsageClient
domain="gui/$(id -u)"
cleanup() {
    launchctl bootout "$domain/$service" >/dev/null 2>&1 || true
    rm -rf "$work"
}
trap cleanup EXIT

cat > "$work/codex-usage" <<'WORKER'
#!/bin/bash
set -eu
printf 'invoked\n' >> "$(dirname "$0")/codex-invocations"
printf '{"quota":42}\n'
WORKER
cat > "$work/agy-usage" <<'WORKER'
#!/bin/bash
set -eu
here=$(dirname "$0")
IFS= read -r marker
test "$marker" = 'dynamic-continent-usage-v1'
touch "$here/agy-started"
if ! IFS= read -r further; then
    touch "$here/agy-cancelled"
fi
WORKER
chmod 700 "$work/codex-usage" "$work/agy-usage"


codesign --sign - --identifier kr.flyjung.DynamicContinent.usage "$work/codex-usage"
codesign --sign - --identifier kr.flyjung.DynamicContinent.agy-usage "$work/agy-usage"
codex_pin=$(codesign -dv --verbose=4 "$work/codex-usage" 2>&1 | sed -n 's/^CDHash=//p')
agy_pin=$(codesign -dv --verbose=4 "$work/agy-usage" 2>&1 | sed -n 's/^CDHash=//p')
printf 'enum UsageWorkerPins { static let hashes = ["codex-usage": "%s", "agy-usage": "%s"] }\n' \
    "$codex_pin" "$agy_pin" > "$work/UsageWorkerPins.swift"
xcrun swiftc -swift-version 6 -warnings-as-errors -D USAGE_AGENT_QA -D USAGE_AGENT_SERVICE \
    Sources/Host/UsageAgent.swift Tools/UsageAgentMain.swift "$work/UsageWorkerPins.swift" -o "$work/usage-agent"
codesign --force --sign - --identifier kr.flyjung.DynamicContinent.UsageQueries "$work/usage-agent"
pin=$(codesign -dv --verbose=4 "$work/usage-agent" 2>&1 | sed -n 's/^CDHash=//p')

plist="$work/fixture.plist"
plutil -create xml1 "$plist"
plutil -insert Label -string "$service" "$plist"
plutil -insert Program -string "$work/usage-agent" "$plist"
plutil -insert MachServices -json "{\"$service\":true}" "$plist"
plutil -insert EnvironmentVariables -json "{\"DC_USAGE_QA_SERVICE\":\"$service\",\"DC_USAGE_QA_CLIENT\":\"$client\"}" "$plist"
launchctl bootstrap "$domain" "$plist"

entitlements="$work/fixture-entitlements.plist"
plutil -create xml1 "$entitlements"
plutil -insert 'com\.apple\.security\.app-sandbox' -bool YES "$entitlements"
plutil -insert 'com\.apple\.security\.temporary-exception\.mach-lookup\.global-name' -json "[\"$service\"]" "$entitlements"

app="$work/UsageAgentTest.app/Contents"
mkdir -p "$app/MacOS"
plutil -create xml1 "$app/Info.plist"
plutil -insert CFBundleIdentifier -string "$client" "$app/Info.plist"
plutil -insert CFBundleExecutable -string UsageAgentChecks "$app/Info.plist"
plutil -insert CFBundlePackageType -string APPL "$app/Info.plist"
binary="$app/MacOS/UsageAgentChecks"
xcrun swiftc -swift-version 6 -warnings-as-errors -D USAGE_AGENT_QA \
    Sources/Host/UsageAgent.swift QA/UsageAgentChecks.swift -o "$binary"
codesign --force --sign - --entitlements "$entitlements" "$app/.."
DC_USAGE_QA_SERVICE="$service" "$binary" "$pin" query
DC_USAGE_QA_SERVICE="$service" "$binary" "$pin" bad-pin
DC_USAGE_QA_SERVICE="$service" "$binary" "$pin" cancel
for _ in {1..20}; do
    [[ -e "$work/agy-cancelled" ]] && break
    sleep .1
done
test -e "$work/agy-started" && test -e "$work/agy-cancelled"
echo 'PASS agent cancellation closes the provider lifetime pipe'

plutil -replace CFBundleIdentifier -string "$client.Untrusted" "$app/Info.plist"
codesign --force --sign - --entitlements "$entitlements" "$app/.."
DC_USAGE_QA_SERVICE="$service" "$binary" "$pin" bad-client
test "$(wc -l < "$work/codex-invocations" | tr -d ' ')" -eq 1

printf '#!/bin/bash\ntouch "$(dirname "$0")/unexpected-worker"\nprintf "unexpected"\n' > "$work/replacement"
chmod 700 "$work/replacement"
codesign --sign - --identifier kr.flyjung.DynamicContinent.usage "$work/replacement"
mv -f "$work/replacement" "$work/codex-usage"
plutil -replace CFBundleIdentifier -string "$client" "$app/Info.plist"
codesign --force --sign - --entitlements "$entitlements" "$app/.."
DC_USAGE_QA_SERVICE="$service" "$binary" "$pin" bad-worker
test ! -e "$work/unexpected-worker"
