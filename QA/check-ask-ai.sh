#!/bin/bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
fixture_pid=""
cleanup() {
    if [[ -n "$fixture_pid" ]]; then
        kill "$fixture_pid" 2>/dev/null || true
        wait "$fixture_pid" 2>/dev/null || true
    fi
    rm -rf "$work"
}
trap cleanup EXIT

python3 - "$work/port" <<'PY' &
import json
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path


class Fixture(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, body, status=200):
        payload = json.dumps(body).encode()
        self.send_response(status)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    def do_GET(self):
        assert self.path == '/api/tags'
        assert self.headers.get('Authorization') is None
        self.reply({'models': [{'name': 'fixture:latest'}, {'name': 'a:latest'}, {'name': 'fixture:latest'}]})

    def do_POST(self):
        assert self.headers.get('Content-Type') == 'application/json'
        body = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        assert body['stream'] is False
        system, question = body['messages']
        assert system['role'] == 'system' and 'two to four short sentences' in system['content']
        assert question['role'] == 'user'

        if self.path == '/v1/chat/completions':
            assert body['model'] == 'fixture-model' and body['max_tokens'] == 256
            assert set(body) == {'stream', 'model', 'messages', 'max_tokens'}
            if self.headers.get('Authorization') is None:
                assert question['content'] == 'What is 2 + 2?'
                assert 'User\'s default instructions' not in system['content']
                self.reply({'choices': [{'message': {'content': 'Four.'}}]})
                return
            if self.headers['Authorization'] == 'Bearer synthetic-refused-key':
                self.reply({'error': 'synthetic-refused-key'}, status=401)
                return
            assert self.headers['Authorization'] == 'Bearer synthetic-key'
            answer = {'choices': [{'message': {'content': 'Paper.'}}]}
        else:
            assert self.path == '/api/chat' and body['options'] == {'num_predict': 256}
            assert self.headers.get('Authorization') is None
            if body['model'] == 'redirect':
                self.send_response(307)
                self.send_header('Location', '/should-not-be-contacted')
                self.end_headers()
                return
            if body['model'] == 'absent':
                self.reply({'error': 'fixture'}, status=404)
                return
            if body['model'] == 'corrupt':
                self.reply({'unexpected': True})
                return
            if body['model'] == 'blank':
                self.reply({'message': {'content': ' '}})
                return
            if body['model'] == 'slow':
                time.sleep(5)
                try:
                    self.reply({'message': {'content': 'Slow reply.'}})
                except BrokenPipeError:
                    pass
                return
            assert body['model'] == 'fixture:latest'
            answer = {'message': {'content': '  Paper.  '}, 'done': True}

        assert system['content'].endswith('Use one sentence.')
        assert question['content'] == 'Reference context:\nFixture material: paper.\n\nQuestion:\nWhat is the fixture material?'
        self.reply(answer)


server = ThreadingHTTPServer(('127.0.0.1', 0), Fixture)
Path(sys.argv[1]).write_text(str(server.server_port))
server.serve_forever()
PY
fixture_pid=$!

app="$work/AskAIChecks.app/Contents"
mkdir -p "$app/MacOS"
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>kr.flyjung.DynamicContinent.QA.AskAI</string>
<key>CFBundleExecutable</key><string>AskAIChecks</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSBackgroundOnly</key><true/>
</dict></plist>
PLIST
binary="$app/MacOS/AskAIChecks"
xcrun swiftc -swift-version 6 "$repo/Sources/Host/DCLocalization.swift" "$repo/Sources/Host/ShelfLanguageAIConnection.swift" \
    "$repo/Sources/Host/ShelfLanguageServices.swift" "$repo/QA/ShelfAskAIChecks.swift" -o "$binary"
codesign --force --sign - --entitlements "$repo/Config/Host.entitlements" "$work/AskAIChecks.app"
"$binary" "$(cat "$work/port")"
