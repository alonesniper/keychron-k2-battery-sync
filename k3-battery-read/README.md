# k3batt — Bluetooth battery report diagnostic

Use this optional tool to check whether a keyboard reports a battery percentage in byte 1 of HID input report 3. The [main service](../README.md) supports the standard Keychron K2 and the K3. This tool only prints readings to the terminal.

## Build and run

From the repository root, run the following commands. Choose one of the sample invocations and press Control-C to stop polling.

```bash
cd k3-battery-read
swiftc -swift-version 5 poll.swift -o k3batt
./k3batt                    # Keychron K3 every 30 seconds
./k3batt "Keychron K2"      # Keychron K2 every 30 seconds
./k3batt "Keychron K3" 5    # Keychron K3 every 5 seconds
```

Use the exact product name shown in **System Information → Bluetooth**. The first argument selects the keyboard and the second sets the interval in seconds.

## Interpret the output

Each line shows the time, the value of byte 1 as a percentage, and the raw report in hexadecimal. An arrow shows changes since the previous reading. **The raw bytes may contain the keyboard's Bluetooth address.** Redact them before sharing output.

A plausible percentage suggests the keyboard may use the same report layout. If a read fails, check the product name, Bluetooth connection, and Input Monitoring permission for your terminal. Some keyboards use a different report or provide no battery data.

The installed LaunchAgent may need separate [Input Monitoring permission](../README.md#allow-input-monitoring).
