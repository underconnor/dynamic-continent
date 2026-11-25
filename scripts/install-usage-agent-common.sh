#!/bin/bash
# Sourced only by the provider installer scripts.
usage_cdhash() {
    codesign -dv --verbose=4 "$1" 2>&1 | sed -n 's/^CDHash=//p'
}

install_usage_provider() (
    local requested=$1
    service=kr.flyjung.DynamicContinent.UsageQueries
    scripts="$HOME/Library/Application Scripts/kr.flyjung.DynamicContinent"
    directory="$HOME/Library/Application Support/Dynamic Continent/Usage Helpers"
    agents="$HOME/Library/LaunchAgents"
    plist="$agents/$service.plist"
    domain="gui/$(id -u)"
    mkdir -p "$scripts" "$directory" "$agents"

    install_lock="$directory/.install-lock"
    if ! shlock -f "$install_lock" -p "$$"; then
        echo "Another Dynamic Continent usage helper installer is running." >&2
        return 1
    fi
    stage="" files_changed=false restore_service=false
    targets=("$directory/usage-agent" "$plist" "$scripts/usage-agent-signature")
    finish_installation() {
        local status=$? recovery_failed=false index target
        trap - EXIT INT TERM
        set +e
        if (( status != 0 )); then
            if "$files_changed"; then
                if launchctl print "$domain/$service" >/dev/null 2>&1; then
                    launchctl bootout "$domain/$service" || recovery_failed=true
                fi
                for index in "${!targets[@]}"; do
                    target=${targets[index]}
                    if [[ -f "$stage/backup/$index" ]]; then
                        cp -p "$stage/backup/$index" "$target" || recovery_failed=true
                    elif [[ -e "$target" ]]; then
                        unlink "$target" || recovery_failed=true
                    fi
                done
            fi
            if "$restore_service" && ! launchctl print "$domain/$service" >/dev/null 2>&1; then
                launchctl bootstrap "$domain" "$plist" || recovery_failed=true
            fi
        fi
        if "$recovery_failed"; then
            echo "The previous installation could not be completely restored. Backups are in $stage/backup." >&2
        elif [[ -n "$stage" ]]; then
            rm -rf "$stage"
        fi
        unlink "$install_lock"
        exit "$status"
    }
    trap finish_installation EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    stage=$(mktemp -d "$directory/.install.XXXXXXXX")
    mkdir "$stage/backup"

    local worker identifier signature marker
    local provider_sources=()
    printf 'enum UsageWorkerPins { static let hashes: [String: String] = [\n' > "$stage/UsageWorkerPins.swift"
    for worker in codex-usage claude-usage agy-usage; do
        marker="$scripts/$worker.usage-agent"
        if [[ "$worker" != "$requested" && ! -f "$marker" ]]; then continue; fi
        if [[ -L "$marker" || ( -e "$marker" && $(cat "$marker") != 1 ) ]]; then
            echo "Another item occupies $marker" >&2
            return 1
        fi
        identifier="kr.flyjung.DynamicContinent.$worker"
        case "$worker" in
            codex-usage)
                identifier=kr.flyjung.DynamicContinent.usage
                provider_sources=("$project_dir/Tools/CodexUsageQuery.swift")
                ;;
            claude-usage)
                provider_sources=("$project_dir/Sources/Host/ClaudeUsageData.swift"
                                  "$project_dir/Tools/ClaudeUsageTerminal.swift" "$project_dir/Tools/ClaudeUsageQuery.swift")
                ;;
            agy-usage)
                provider_sources=("$project_dir/Sources/Host/AntigravityUsageData.swift" "$project_dir/Tools/AntigravityUsageQuery.swift")
                ;;
        esac
        if [[ -e "$directory/$worker" || -L "$directory/$worker" ]]; then
            if [[ ! -f "$directory/$worker" || -L "$directory/$worker" ]] || \
                ! codesign --verify --test-requirement="=identifier \"$identifier\"" "$directory/$worker"; then
                echo "Another executable occupies $directory/$worker" >&2
                return 1
            fi
        fi
        xcrun swiftc -swift-version 6 -O "${provider_sources[@]}" -o "$stage/$worker"
        codesign --force --sign - --identifier "$identifier" "$stage/$worker"
        signature=$(usage_cdhash "$stage/$worker")
        [[ "$signature" =~ ^[0-9a-f]{40}$ ]]
        printf '    "%s": "%s",\n' "$worker" "$signature" >> "$stage/UsageWorkerPins.swift"
        chmod 700 "$stage/$worker"
        targets+=("$directory/$worker")
    done
    printf '] }\n' >> "$stage/UsageWorkerPins.swift"
    targets+=("$scripts/$requested.usage-agent")

    if [[ -e "$directory/usage-agent" || -L "$directory/usage-agent" ]]; then
        if [[ ! -f "$directory/usage-agent" || -L "$directory/usage-agent" ]] || \
            ! codesign --verify --test-requirement="=identifier \"$service\"" "$directory/usage-agent"; then
            echo "Another executable occupies $directory/usage-agent" >&2
            return 1
        fi
    fi
    if [[ -e "$scripts/usage-agent-signature" || -L "$scripts/usage-agent-signature" ]]; then
        if [[ ! -f "$scripts/usage-agent-signature" || -L "$scripts/usage-agent-signature" ]] || \
            [[ ! $(cat "$scripts/usage-agent-signature") =~ ^[0-9a-f]{40}$ ]]; then
            echo "Another item occupies $scripts/usage-agent-signature" >&2
            return 1
        fi
    fi
    if [[ -e "$plist" || -L "$plist" ]]; then
        local program label
        program=$(plutil -extract Program raw -o - "$plist")
        label=$(plutil -extract Label raw -o - "$plist")
        if [[ -L "$plist" || "$program" != "$directory/usage-agent" || "$label" != "$service" ]]; then
            echo "Another launch agent occupies $plist" >&2
            return 1
        fi
    fi

    xcrun swiftc -swift-version 6 -O -D USAGE_AGENT_SERVICE \
        "$project_dir/Sources/Host/UsageAgent.swift" "$project_dir/Tools/UsageAgentMain.swift" "$stage/UsageWorkerPins.swift" \
        -o "$stage/usage-agent"
    codesign --force --sign - --identifier "$service" "$stage/usage-agent"
    signature=$(usage_cdhash "$stage/usage-agent")
    [[ "$signature" =~ ^[0-9a-f]{40}$ ]]
    printf '%s\n' "$signature" > "$stage/usage-agent-signature"
    printf '1\n' > "$stage/$requested.usage-agent"
    plutil -create xml1 "$stage/service.plist"
    plutil -insert Label -string "$service" "$stage/service.plist"
    plutil -insert Program -string "$directory/usage-agent" "$stage/service.plist"
    plutil -insert MachServices -json "{\"$service\":true}" "$stage/service.plist"
    chmod 700 "$stage/usage-agent"
    chmod 600 "$stage/service.plist" "$stage/$requested.usage-agent" "$stage/usage-agent-signature"

    local index target
    for index in "${!targets[@]}"; do
        target=${targets[index]}
        if [[ -f "$target" ]]; then cp -p "$target" "$stage/backup/$index"; fi
    done
    if launchctl print "$domain/$service" >/dev/null 2>&1; then
        if [[ ! -f "$plist" ]]; then
            echo "Another launch agent is already registered as $service" >&2
            return 1
        fi
        restore_service=true
        launchctl bootout "$domain/$service"
    fi
    files_changed=true
    for worker in codex-usage claude-usage agy-usage; do
        if [[ -f "$stage/$worker" ]]; then mv -f "$stage/$worker" "$directory/$worker"; fi
    done
    mv -f "$stage/usage-agent" "$directory/usage-agent"
    mv -f "$stage/service.plist" "$plist"
    if ! launchctl bootstrap "$domain" "$plist"; then
        echo "macOS could not load the usage helper. Check System Settings > General > Login Items & Extensions, then rerun this installer." >&2
        return 1
    fi
    mv -f "$stage/usage-agent-signature" "$scripts/usage-agent-signature"
    mv -f "$stage/$requested.usage-agent" "$scripts/$requested.usage-agent"
    printf '%s\n' "$directory/$requested"
)
