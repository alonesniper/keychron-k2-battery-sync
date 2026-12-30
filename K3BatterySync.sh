#!/bin/bash
# K3BatterySync.sh — Manage K3 Battery Sync
#
#   ./K3BatterySync.sh install     Install the LaunchAgent and start it now and at login
#   ./K3BatterySync.sh uninstall   Remove the LaunchAgent and offer to open permission settings
#   ./K3BatterySync.sh start       Start the service and re-enable startup at login
#   ./K3BatterySync.sh restart     Reload the service after changing permissions
#   ./K3BatterySync.sh status      Show the current status
#   ./K3BatterySync.sh stop        Stop the service and disable startup at login
#
#   ./K3BatterySync.sh hide        Hide the menu bar icon and keep syncing
#   ./K3BatterySync.sh show        Show the menu bar icon
#
#   ./K3BatterySync.sh debug on    Enable debug logging (off by default)
#   ./K3BatterySync.sh debug off   Disable debug logging
#
# Component names
#   K3 Battery Sync         Product name
#   K3BatterySync.sh        Control script
#   K3BatterySyncService    Executable started by launchd
#
# The service needs Input Monitoring permission to read the battery report.
# The installer prints instructions for granting access.
set -euo pipefail
cd "$(dirname "$0")"

LABEL="com.lokhsu.k3batterysync"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
BIN="$(pwd)/K3BatterySyncService"
# Log file for the service’s standard output.
LOG="$HOME/Library/Logs/k3batterysync.log"

DOMAIN="gui/$(id -u)"

INPUT_MONITORING_PANE="x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"

need_binary() {
    [ -x "$BIN" ] || { echo "✗ Cannot run ${BIN}. Run ./build.sh first." >&2; exit 1; }
}

install() {
    need_binary

    mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"

    cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>$BIN</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>LimitLoadToSessionType</key>
    <string>Aqua</string>
    <key>KeepAlive</key>
    <dict>
        <key>SuccessfulExit</key>
        <false/>
    </dict>
    <key>StandardOutPath</key>
    <string>$LOG</string>
</dict>
</plist>
EOF

    restart
    echo
    echo "==> Installed $PLIST"
    echo "==> Log: $LOG"
    echo
    echo "⚠️  Enable Input Monitoring to read the keyboard battery level."
    echo "    Open System Settings → Privacy & Security → Input Monitoring."
    echo "    Enable K3BatterySyncService, then run ./K3BatterySync.sh restart."
    echo "    If missing or rebuilt, remove any old entry, click +, press Command-Shift-G, and add $BIN"
    echo "    The service exits if permission is missing."
    echo
}

restart() {
    need_binary

    # launchd rejects bootstrap for a disabled job. Enable it first.
    launchctl enable "$DOMAIN/$LABEL"

    launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true

    # Retry if bootstrap reports an I/O error immediately after bootout.
    for _ in 1 2 3 4 5; do
        if launchctl bootstrap "$DOMAIN" "$PLIST" 2>/dev/null; then
            echo "==> LaunchAgent loaded"
            return
        fi
        sleep 1
    done

    echo "✗ Could not start the service. Check launchctl print $DOMAIN/$LABEL" >&2
    exit 1
}

# Unload the job and keep it disabled across logins and restarts.
stop() {
    launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
    launchctl disable "$DOMAIN/$LABEL"
    echo "==> Service stopped. The keyboard battery entry has been removed."
    echo "    Startup at login is disabled. Input Monitoring permission is unchanged."
    echo "    To start again, run ./K3BatterySync.sh start"
}

start() {
    need_binary
    [ -f "$PLIST" ] || { echo "✗ LaunchAgent missing. Run ./K3BatterySync.sh install first." >&2; exit 1; }
    restart
}

# Allow the user to dismiss the dialog without aborting the script under set -e.
ask_remove_grant() {
    local answer
    answer=$(osascript \
        -e 'on run argv' \
        -e 'display dialog (item 1 of argv) with title (item 2 of argv) buttons {"Open Settings", "Not Now"} default button "Open Settings" with icon caution' \
        -e 'return button returned of result' \
        -e 'end run' \
        $'K3 Battery Sync has been uninstalled.\n\nOpen Input Monitoring to remove access for K3BatterySyncService?' \
        "K3 Battery Sync") || true

    if [ "$answer" = "Open Settings" ]; then
        echo "==> In Input Monitoring, select K3BatterySyncService and click − to remove it."
        open "$INPUT_MONITORING_PANE"
    elif [ -z "$answer" ]; then
        echo "    To remove access later, open System Settings → Privacy & Security → Input Monitoring."
    fi
}

uninstall() {
    launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
    rm -f "$PLIST"
    echo "==> Uninstalled. The log remains at ${LOG}."
    ask_remove_grant
}

status() {
    if launchctl print-disabled "$DOMAIN" 2>/dev/null \
        | grep -q "\"${LABEL}\"[[:space:]]*=>[[:space:]]*disabled"; then
        echo "LaunchAgent: disabled (run ./K3BatterySync.sh start to enable startup at login)"
    elif launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1; then
        echo "LaunchAgent: loaded"
    else
        echo "LaunchAgent: not loaded"
    fi
    echo -n "Process:     "; pgrep -fl K3BatterySyncService || echo "(not running)"
    echo
    echo "Status file:"
    cat "$HOME/Library/Application Support/K3BatterySync/status.json" 2>/dev/null | sed 's/^/  /' \
        || echo "  (no status file yet)"
}

hide() { need_binary; "$BIN" --hide; }
show() { need_binary; "$BIN" --show; }

debug() {
    case "${1:-}" in
        on|off) need_binary; "$BIN" --debug "$1" ;;
        *) echo "Usage: $0 debug {on|off}" >&2; exit 1 ;;
    esac
}

case "${1:-}" in
    install)   install ;;
    restart)   restart ;;
    stop)      stop ;;
    start)     start ;;
    uninstall) uninstall ;;
    status)    status ;;
    hide)      hide ;;
    show)      show ;;
    debug)     debug "${2:-}" ;;
    *)
        echo "Usage: $0 {install|restart|stop|start|status|uninstall|hide|show|debug on|debug off}" >&2
        exit 1
        ;;
esac
