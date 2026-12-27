//
//  GTOSApp.swift
//  GT OS 1.0 - iPhone test app for the GT4 Pro-1
//
//  Four screens: scanner, GATT explorer, live readings, diagnostic log.
//  Nothing on any screen is invented. A value appears only after a real read
//  or a real notification, and every value carries where it came from.
//

import SwiftUI
import CoreBluetooth
import UIKit

// MARK: - Model

public final class GTOSModel: ObservableObject {

    @Published public var devices: [GTOSDiscovered] = []
    @Published public var facts: [GTOSFact] = []
    @Published public var services: [CBUUID: [GTOSCharacteristicInfo]] = [:]
    @Published public var battery: Int?
    @Published public var heartRate: Int?
    @Published public var heartContact = false
    @Published public var stateText = "starting"
    @Published public var connectedName: String?
    @Published public var scanning = false
    @Published public var logText = ""
    @Published public var errorText: String?

    public let ble = GTOSBLE()
    private var refresh: Timer?

    public init() {
        ble.delegate = self
        // Pull the log into the view on a slow tick rather than on every byte;
        // a busy notify stream would otherwise rebuild the view constantly.
        // Main queue, not a Task: CoreBluetooth hands us callbacks on the main
        // queue already, so there is no actor hop to make.
        refresh = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in
            self?.pullLog()
        }
    }

    deinit { refresh?.invalidate() }

    public func pullLog() {
        let t = ble.logger.text()
        if t != logText { logText = t }
    }

    public func startScan() {
        devices = []
        ble.scan(seconds: 12)
        scanning = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 12.5) { [weak self] in
            self?.scanning = false
        }
    }

    public func stopScan() {
        ble.stopScan()
        scanning = false
    }

    public func connect(_ d: GTOSDiscovered) {
        errorText = nil
        services = [:]
        facts = []
        battery = nil
        heartRate = nil
        ble.connect(d.id)
    }

    public func disconnect() { ble.disconnect() }

    public func logFileURL() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("gtos-ble-log-\(Int(Date().timeIntervalSince1970)).json")
        try? ble.exportLog().write(to: url)
        return url
    }
}

// MARK: - Delegate

extension GTOSModel: GTOSBLEDelegate {

    public func ble(stateChanged ok: Bool, description: String) {
        stateText = description
    }

    public func ble(found device: GTOSDiscovered) {
        devices = ble.devices
    }

    public func ble(connected name: String) {
        connectedName = name
        devices = ble.devices
    }

    public func ble(disconnected error: String?) {
        connectedName = nil
        if let error = error { errorText = error }
        services = [:]
    }

    public func ble(learned fact: GTOSFact) {
        facts = ble.facts
    }

    public func ble(battery percent: Int) {
        battery = percent
    }

    public func ble(heartRate bpm: Int, contact: Bool) {
        heartRate = bpm
        heartContact = contact
    }

    public func ble(gatt services: [CBUUID: [GTOSCharacteristicInfo]]) {
        self.services = services
    }

    public func ble(changed: Void) {
        devices = ble.devices
    }
}

// MARK: - App

@main
struct GTOSApp: App {
    @StateObject private var model = GTOSModel()

    var body: some Scene {
        WindowGroup {
            ContentView().environmentObject(model)
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var model: GTOSModel

    var body: some View {
        TabView {
            ScanView()
                .tabItem { Label("Devices", systemImage: "dot.radiowaves.left.and.right") }
            GATTView()
                .tabItem { Label("GATT", systemImage: "list.bullet.rectangle") }
            ReadingsView()
                .tabItem { Label("Readings", systemImage: "heart.text.square") }
            LogView()
                .tabItem { Label("Log", systemImage: "doc.plaintext") }
        }
    }
}

// MARK: - Scan

struct ScanView: View {
    @EnvironmentObject var model: GTOSModel

    var body: some View {
        NavigationStack {
            List {
                Section("Bluetooth") {
                    Text(model.stateText).font(.footnote).foregroundStyle(.secondary)
                    if let e = model.errorText {
                        Text(e).font(.footnote).foregroundStyle(.red)
                    }
                }

                Section("Nearby") {
                    if model.devices.isEmpty {
                        Text(model.scanning ? "scanning" : "nothing found yet")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(model.devices.sorted { $0.rssi > $1.rssi }) { d in
                        Button {
                            model.connect(d)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(d.name).font(.body)
                                    Text(d.id.uuidString.prefix(8)).font(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text("\(d.rssi)").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                if let name = model.connectedName {
                    Section("Connected") {
                        Text(name)
                        Button("Disconnect", role: .destructive) { model.disconnect() }
                    }
                }
            }
            .navigationTitle("GT4 Pro-1")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button(model.scanning ? "Stop" : "Scan") {
                        if model.scanning { model.stopScan() } else { model.startScan() }
                    }
                }
            }
        }
    }
}

// MARK: - GATT

struct GATTView: View {
    @EnvironmentObject var model: GTOSModel

    private var ordered: [CBUUID] {
        model.services.keys.sorted { $0.uuidString < $1.uuidString }
    }

    var body: some View {
        NavigationStack {
            List {
                if ordered.isEmpty {
                    Text(model.connectedName == nil ? "not connected" : "discovering")
                        .foregroundStyle(.secondary)
                }
                ForEach(ordered, id: \.self) { svc in
                    Section(svc.uuidString) {
                        ForEach(model.services[svc] ?? []) { ch in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ch.uuid.uuidString).font(.system(.footnote, design: .monospaced))
                                Text(ch.properties).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                if !model.facts.isEmpty {
                    Section("Confirmed on this watch") {
                        ForEach(model.facts) { f in
                            HStack {
                                Text(f.key).font(.footnote)
                                Spacer()
                                Text(f.value).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("GATT")
        }
    }
}

// MARK: - Readings

struct ReadingsView: View {
    @EnvironmentObject var model: GTOSModel

    var body: some View {
        NavigationStack {
            List {
                Section("Battery") {
                    if let b = model.battery {
                        Text("\(b)%").font(.largeTitle)
                    } else {
                        Text("no reading received").foregroundStyle(.secondary)
                    }
                }
                Section("Heart rate") {
                    if let hr = model.heartRate {
                        Text("\(hr) bpm").font(.largeTitle)
                        Text(model.heartContact ? "sensor in contact" : "no contact reported")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("no reading received").foregroundStyle(.secondary)
                    }
                }
                Section {
                    Text("Only values actually received appear here. If a row says no reading, nothing came from the watch yet, and that is the honest state.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Readings")
        }
    }
}

// MARK: - Log

struct LogView: View {
    @EnvironmentObject var model: GTOSModel
    @State private var shareItem: IdentifiedURL?

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(model.logText.isEmpty ? "empty" : model.logText)
                    .font(.system(size: 10, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .navigationTitle("Log")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Export") { shareItem = IdentifiedURL(url: model.logFileURL()) }
                }
            }
            .sheet(item: $shareItem) { wrapper in
                ShareSheet(items: [wrapper.url])
            }
        }
    }
}

struct IdentifiedURL: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ v: UIActivityViewController, context: Context) {}
}
