# GT OS 1.0 — BLE test app

Open `GTOS.xcodeproj` in Xcode, set your team, run.

This is a diagnostic app for the Olywear GT4 Pro-1. It shows only what the
watch actually sends. There is no demo data anywhere in it.

## What is in the project

    GTOS.xcodeproj
    GTOS/GTOSApp.swift    SwiftUI app: Devices, GATT, Readings, Log
    GTOS/GTOSBLE.swift    CoreBluetooth bridge
    GTOS/Info.plist       includes the Bluetooth usage strings

Deployment target iOS 16. Swift 5 language mode, strict concurrency set to
Minimal, which is what the delegate pattern needs. Do not flip to Swift 6 mode
expecting a free pass: the CoreBluetooth delegate callbacks are not actor
annotated and the compiler will demand isolation changes that do nothing for
behaviour here.

## Install on your iPhone

1. Open `GTOS.xcodeproj`.
2. Select the GTOS target, Signing and Capabilities, choose your Apple ID team.
   A free account works, the build expires after 7 days and you re-run it.
3. Change the bundle identifier if Xcode complains it is taken, e.g.
   `com.yourname.gtos`.
4. Plug in the iPhone, unlock it, trust the computer.
5. Pick the iPhone as the run destination, press Run.
6. First launch: allow Bluetooth, and on iOS 16 and later allow "GTOS" under
   Settings, Privacy and Security, Bluetooth if the prompt was dismissed.
7. To keep it after unplugging: Settings, General, VPN and Device Management,
   trust your developer certificate.

## Testing guide, GT4 Pro-1

1. Charge the watch. Wake it and leave the screen on for the first run, some of
   these watches stop advertising when the screen sleeps.
2. Disconnect it from the Olywear app first. A watch already bonded to the
   phone app often refuses a second central.
3. Devices tab, Scan. Wait the full 12 seconds.
4. Watches in this family usually advertise with no name. You will see
   `unnamed`. Pick the entry with the strongest RSSI, typically -40 to -70.
   Tap it. If several are unnamed, note each identifier and try them one by one.
5. GATT tab. Let discovery finish, then read the list. Every service and every
   property is listed, including ones the app does nothing with.
6. Readings tab. Battery should appear within a second of connecting. Heart
   rate only appears if the watch exposes 0x2A37 or starts notifying; if the row
   says no reading, nothing came, and that is the truth.
7. Leave it connected 60 seconds so the notify streams have time to show up.
8. Log tab, Export, share the JSON. That file has every byte in both
   directions, hex and base64.

## What to send back

The exported JSON, and which row in Devices you picked. That is enough to tell:

- whether the NUS channel exists (line `NUS channel present = yes/no`)
- whether standard heart rate exists
- the real model and firmware strings
- whether the captured frame format applies, or whether notifications come in
  a different shape (`framing mismatch, dropped NB`)

## Safety

`allowWrites` is false in `GTOSBLE.swift`. Nothing is transmitted. There is no
firmware, reset, factory, time-sync or file-push code in either file, so even
with the flag flipped the only thing that can leave the phone is a payload you
write yourself in a call to `write(_:note:)`.
