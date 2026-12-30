# Keychron K2 and K3 Battery Sync for macOS

**Forked from [LokHsu/keychron-k3-battery-sync](https://github.com/LokHsu/keychron-k3-battery-sync).** LokHsu built the original K3 battery reader, macOS integration, alerts, and background service. This fork adds support for the standard Bluetooth **Keychron K2** and retains K3 support.

See your keyboard's battery percentage in **System Settings → Bluetooth** and the **Batteries widget**. The menu bar icon is hidden by default, and syncing continues while the icon is hidden. No firmware update is required.

<img src="assets/keychron-k3-battery-sync.jpg" alt="Keychron K3 battery level in the macOS Batteries widget" width="720">

*The original illustration from LokHsu's project shows the K3.*

## Compatibility

| Keyboard | Support |
| --- | --- |
| Standard Keychron K2 | Tested over Bluetooth on macOS. Both Bluetooth settings and the Batteries widget showed the percentage reported by the keyboard. |
| Keychron K3 | Original support retained. This fork has not been retested on K3 hardware. |
| Pro, Max, and other variants | Unsupported. |

The service matches the exact Bluetooth HID product name, `Keychron K2` or `Keychron K3`. It syncs one keyboard at a time and prefers the K3 when both are connected.

## Build and install

You need macOS, Git, and the Swift compiler. Xcode or the Xcode Command Line Tools provide the build tools.

Choose a permanent location for the checkout. The installer saves the executable's absolute path in a per-user LaunchAgent. Moving or deleting the checkout breaks startup at login.

If you already use the upstream service, run `./K3BatterySync.sh stop` in the old checkout first. Both versions use the same service name.

```bash
git clone https://github.com/alonesniper/keychron-k2-battery-sync.git
cd keychron-k2-battery-sync
./build.sh
./K3BatterySync.sh hide
./K3BatterySync.sh install
```

The `hide` command saves your preference before the first launch. The installer starts the service immediately and enables automatic startup when you log in.

### Allow Input Monitoring

macOS requires Input Monitoring to read the keyboard's HID battery report. The service requests the battery report and does not log keystrokes. The LaunchAgent may need its own permission even if the program works in Terminal.

1. Open **System Settings → Privacy & Security → Input Monitoring** and enable `K3BatterySyncService`.
2. If the service is missing, run `echo "$PWD/K3BatterySyncService"` in the checkout. Copy the full path, click **+** in Input Monitoring, press **Command-Shift-G**, paste the path, and add the executable. Make sure it is enabled.
3. Restart the service and check its status from the checkout.

```bash
./K3BatterySync.sh restart
./K3BatterySync.sh status
```

Without permission, the service exits. If rebuilding invalidates the permission, remove the old entry, add the new executable, and restart the service.

### Verify sync

Connect the keyboard over Bluetooth. Check that the service is running, `input_monitoring` is `granted`, and `product` and `percent` show the keyboard and its latest reading. You can also run `pmset -g accps` to check the accessory power source, then compare the result with Bluetooth settings or the Batteries widget.

## Manage the service

Run these commands from the checkout.

| Command | Effect |
| --- | --- |
| `./K3BatterySync.sh status` | Show the LaunchAgent, running processes, and last saved status. |
| `./K3BatterySync.sh restart` | Reload the installed LaunchAgent and enable startup at login. |
| `./K3BatterySync.sh stop` | Stop the service and disable startup at login. |
| `./K3BatterySync.sh start` | Start the installed service and re-enable startup at login. |
| `./K3BatterySync.sh hide` | Hide the menu bar icon and keep syncing. |
| `./K3BatterySync.sh show` | Show the menu bar icon. |
| `./K3BatterySync.sh debug on` | Enable debug logging to `~/Library/Logs/k3batterysync.log`. |
| `./K3BatterySync.sh debug off` | Disable debug logging (the default). |
| `./K3BatterySync.sh uninstall` | Stop the service and remove the LaunchAgent. |

Uninstalling leaves the checkout, preferences, and log in place. The script offers to open Input Monitoring so you can remove the permission yourself.

## How it works

The service reads HID input report 3 on connection, screen wake, and unlock. It also polls every 120 seconds while connected and unlocked. Low-battery alerts fire once per model at 20% and 10% and reset when the reading reaches 22% or higher.

The K2 returns eight bytes. Byte 1 contains the percentage, and bytes 2 through 7 contain the Bluetooth address. The service publishes the keyboard's name and uses the uppercase, colon-separated address as its accessory identifier. It skips incomplete K2 reports and keeps the address out of the menu and status file.

### Limitations

- The percentage comes from the keyboard firmware. It does not measure exact battery capacity or indicate whether the keyboard is charging.
- The battery icon in the Control Center drop-down has not been verified.
- macOS updates may affect the private IOKit interfaces used to publish accessory power sources. The entry disappears when the keyboard disconnects or the service exits.

## Project files

- [build.sh](build.sh) builds `K3BatterySyncService`. [K3BatterySync.sh](K3BatterySync.sh) manages it.
- [main.swift](Sources/main.swift) handles the menu bar, polling, and service lifecycle.
- [K3.swift](Sources/K3.swift) reads HID report 3 and checks permissions. [Watcher.swift](Sources/Watcher.swift) monitors connections and disconnections.
- [PowerSource.swift](Sources/PowerSource.swift) registers the keyboard as an accessory power source.
- [Notifier.swift](Sources/Notifier.swift) sends alerts. [Prefs.swift](Sources/Prefs.swift) saves preferences and notifies the running service of changes.
- [k3-battery-read](k3-battery-read/) is an optional diagnostic tool for inspecting HID report 3.

## Credits

- [LokHsu's original K3 project](https://github.com/LokHsu/keychron-k3-battery-sync) provides the K3 implementation used in this fork.
- [bkovacev/keychron-macos](https://github.com/bkovacev/keychron-macos) uses the same macOS accessory power source mechanism.
