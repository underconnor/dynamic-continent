#!/bin/bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
app="$work/ScreenRecordingChecks.app/Contents"
mkdir -p "$app/MacOS"
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>kr.flyjung.DynamicContinent.QA.ScreenRecording</string>
<key>CFBundleExecutable</key><string>ScreenRecordingChecks</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
host="$repo/Sources/Host"
binary="$app/MacOS/ScreenRecordingChecks"
recorder="$host/ShelfScreenRecorder.swift"
flags=(-swift-version 6)
if [[ "${1:-}" == --terminal-callbacks ]]; then
    flags+=(-D RECORDING_STOP_FIXTURE)
    recorder="$work/ShelfScreenRecorder.swift"
    # Accelerate the deadline and stage a stream that never captures actual content.
    sed 's/\.seconds(30)/.milliseconds(200)/' "$host/ShelfScreenRecorder.swift" > "$recorder"
    cat >> "$recorder" <<'SWIFT'

extension ShelfScreenRecorder {
    var isFinalizingForCheck: Bool { stopping && finalizationTask != nil }

    func seedForStopCheck(url: URL, completion: @escaping (Outcome) -> Void) -> (SCStream, SCRecordingOutput) {
        precondition(self.completion == nil && stream == nil)
        let stream = SCStream(filter: SCContentFilter(), configuration: SCStreamConfiguration(), delegate: nil)
        let configuration = SCRecordingOutputConfiguration()
        configuration.outputURL = url
        let output = SCRecordingOutput(configuration: configuration, delegate: self)
        self.stream = stream
        recordingOutput = output
        self.completion = completion
        return (stream, output)
    }
}
SWIFT
fi
xcrun swiftc "${flags[@]}" "$host/DCLocalization.swift" "$host/ShelfScreenCapture.swift" "$recorder" \
    "$repo/QA/ScreenRecordingChecks.swift" -o "$binary"
codesign --force --sign - "${app%/Contents}"
"$binary" "$work"
