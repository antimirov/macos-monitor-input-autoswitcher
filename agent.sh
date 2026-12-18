#!/bin/bash
set -euo pipefail

label=local.hp-desk-input
version=0.1.0
domain="gui/$(id -u)"
dir="$HOME/Library/Application Support/HPDeskInput"
plist="$HOME/Library/LaunchAgents/$label.plist"
log="$HOME/Library/Logs/$label.log"
app="$HOME/Applications/HP Desk Input.app"
toggle="$HOME/Applications/HP Auto Switch.app"
binary="Contents/MacOS/HPDeskInput"

check_destination() {
    local destination="${1:-$app}" identifier="${2:-$label}"
    if [[ -e "$destination" ]] && [[ $(plutil -extract CFBundleIdentifier raw "$destination/Contents/Info.plist") != "$identifier" ]]; then
        echo "Cannot replace unrelated app: $destination" >&2
        exit 1
    fi
}

build_toggle() {
    local helper="$work/HP Auto Switch.app"
    local info="$helper/Contents/Info.plist"
    mkdir -p "$helper/Contents/MacOS" "$helper/Contents/Resources"
    cp AppIcon.icns "$helper/Contents/Resources/"
    xcrun swiftc -warnings-as-errors ToggleSwitch.swift DeskSettings.swift -o "$helper/Contents/MacOS/ToggleSwitch"
    plutil -create xml1 "$info"
    plutil -insert CFBundleIdentifier -string "$label.toggle" "$info"
    plutil -insert CFBundleExecutable -string ToggleSwitch "$info"
    plutil -insert CFBundlePackageType -string APPL "$info"
    plutil -insert CFBundleName -string 'HP Auto Switch' "$info"
    plutil -insert CFBundleDisplayName -string 'HP Auto Switch' "$info"
    plutil -insert CFBundleIconFile -string AppIcon.icns "$info"
    plutil -insert CFBundleVersion -string 1 "$info"
    plutil -insert CFBundleShortVersionString -string "$version" "$info"
    plutil -insert LSUIElement -bool YES "$info"
    codesign --force --sign - "$helper"
    codesign --verify --strict "$helper"
    "$helper/Contents/MacOS/ToggleSwitch" --self-test
}

build_local() {
    mkdir -p "$stage/Contents/MacOS" "$stage/Contents/Resources"
    cp AppIcon.icns "$stage/Contents/Resources/"
    xcrun swiftc -warnings-as-errors HPDeskInput.swift DeskSettings.swift Dashboard.swift -o "$stage/$binary"
    local info="$stage/Contents/Info.plist"
    plutil -create xml1 "$info"
    plutil -insert CFBundleIdentifier -string "$label" "$info"
    plutil -insert CFBundleExecutable -string HPDeskInput "$info"
    plutil -insert CFBundlePackageType -string APPL "$info"
    plutil -insert CFBundleName -string 'HP Desk Input' "$info"
    plutil -insert CFBundleIconFile -string AppIcon.icns "$info"
    plutil -insert CFBundleVersion -string 2 "$info"
    plutil -insert CFBundleShortVersionString -string "$version" "$info"
    plutil -insert LSUIElement -bool YES "$info"
    codesign --force --sign - "$stage"
}

build_native() {
    : "${DEVELOPMENT_TEAM:?Set DEVELOPMENT_TEAM to an approved Apple development team ID}"
    DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}" \
        xcodebuild -quiet -project HPDeskInput.xcodeproj -target HPDeskInput -configuration Release \
        DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" SYMROOT="$work/products" OBJROOT="$work/build" build
    mv "$work/products/Release/HPDeskInput.app" "$stage"
    codesign --verify --strict "$stage/Contents/PlugIns/DeskControls.appex"
}

rollback() {
    set +e
    stop
    rm -f "$dir/upgrade"
    if [[ -e "$work/previous.app" ]]; then
        mv "$app" "$work/failed.app"
        mv "$work/previous.app" "$app"
    elif [[ ! -e "$stage" ]]; then
        mv "$app" "$work/failed.app"
    fi
    if [[ -e "$work/previous.plist" ]]; then
        cp "$work/previous.plist" "$plist"
        if [[ "$running" == yes ]]; then launchctl bootstrap "$domain" "$plist"; fi
    else
        rm -f "$plist"
    fi
    echo "Upgrade failed. Recovery files retained at $work" >&2
}

stop() {
    if launchctl print "$domain/$label" >/dev/null 2>&1; then
        launchctl bootout "$domain/$label"
    fi
}

case "${1:-}" in
    install-toggle)
        cd "$(dirname "$0")"
        check_destination
        check_destination "$toggle" "$label.toggle"
        if [[ ! -x "$app/$binary" ]] || plutil -extract DeskAppGroup raw "$app/Contents/Info.plist" >/dev/null 2>&1; then
            echo 'HP Auto Switch requires the local HP Desk Input app.' >&2
            exit 1
        fi
        work=$(mktemp -d "$HOME/Applications/.hp-toggle.XXXXXXXX")
        trap 'rm -rf "$work"' EXIT
        build_toggle
        if [[ -e "$toggle" ]]; then mv "$toggle" "$work/previous.app"; fi
        if ! mv "$work/HP Auto Switch.app" "$toggle"; then
            if [[ -e "$work/previous.app" ]]; then mv "$work/previous.app" "$toggle"; fi
            exit 1
        fi
        echo "Installed $toggle"
        ;;
    install|install-native|test|test-native)
        cd "$(dirname "$0")"
        if [[ "$1" == install* && ! -x /opt/homebrew/bin/m1ddc ]]; then
            echo 'Missing m1ddc. Install it with brew install m1ddc.' >&2
            exit 1
        fi
        work=$(mktemp -d "${TMPDIR:-/tmp}/hp-desk.XXXXXXXX")
        trap 'rm -rf "$work"' EXIT
        stage="$work/HP Desk Input.app"
        if [[ "$1" == *-native ]]; then build_native; else build_local; fi
        plutil -lint "$stage/Contents/Info.plist"
        codesign --verify --strict "$stage"
        "$stage/$binary" --self-test
        "$stage/$binary" --ui-test
        if [[ "$1" == *-native ]]; then "$stage/$binary" --check-settings; fi
        if [[ "$1" == test-native ]]; then exit 0; fi
        if [[ "$1" == test ]]; then build_toggle; exit 0; fi
        check_destination
        mkdir -p "$dir" "$HOME/Applications" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
        temp="$work/agent.new.plist"
        plutil -create xml1 "$temp"
        plutil -insert Label -string "$label" "$temp"
        plutil -insert ProgramArguments -array "$temp"
        plutil -insert ProgramArguments.0 -string "$app/$binary" "$temp"
        plutil -insert ProgramArguments.1 -string --watch "$temp"
        plutil -insert RunAtLoad -bool YES "$temp"
        plutil -insert KeepAlive -dictionary "$temp"
        plutil -insert KeepAlive.SuccessfulExit -bool NO "$temp"
        plutil -insert StandardErrorPath -string "$log" "$temp"
        plutil -lint "$temp"
        running=no
        if [[ -f "$plist" ]]; then cp "$plist" "$work/previous.plist"; fi
        if launchctl print "$domain/$label" >/dev/null 2>&1; then running=yes; fi
        stop
        trap rollback EXIT
        if [[ -e "$app" ]]; then mv "$app" "$work/previous.app"; fi
        if [[ "$running" == yes ]]; then touch "$dir/upgrade"; fi
        mv "$stage" "$app"
        mv "$temp" "$plist"
        launchctl bootstrap "$domain" "$plist"
        launchctl print "$domain/$label" | grep -E '^[[:space:]]*pid = [0-9]+'
        trap 'rm -rf "$work"' EXIT
        rm -f "$dir/HPDeskInput"
        echo "Installed $app"
        ;;
    status)
        launchctl print "$domain/$label" | grep -E 'state =|pid =|last exit code ='
        if [[ -f "$log" ]]; then tail -n 8 "$log"; fi
        ;;
    uninstall)
        check_destination
        check_destination "$toggle" "$label.toggle"
        stop
        rm -f "$plist" "$dir/HPDeskInput" "$dir/upgrade"
        rm -rf "$app" "$toggle"
        echo "Agent removed. Left m1ddc and the log at $log in place."
        ;;
    *)
        echo 'Usage: bash agent.sh test|test-native|install|install-toggle|install-native|status|uninstall' >&2
        exit 1
        ;;
esac
