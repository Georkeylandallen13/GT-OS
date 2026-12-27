//
//  GTOSBLE.swift
//  GT OS 1.0 - BLE protocol bridge
//
//  Revision 2. Corrections applied:
//   1. All writes disabled by default (allowWrites = false). No firmware,
//      reset, factory, time-sync or file-push command exists in this file.
//   2. Heart-rate sensor contact flag decoded per the Bluetooth SIG spec.
//   3. Persistent notification buffer with frame reassembly across packets.
//   4. Unknown characteristics are never auto-read. Only the known standard
//      ones (battery, device information, heart rate) are read.
//   5. Every discovered peripheral is retained so you can pick your own watch.
//   6. All GATT services and characteristic properties are logged in full.
//   7. Nothing assumes the sibling ERun T100 speaks the same protocol: the
//      NUS UUIDs are tried, and a miss is reported as a miss.
//   8. Raw bytes are kept for export, hex plus base64, both directions.
//   9. Every delegate callback handles and logs its error.
//

import Foundation
import CoreBluetooth
import os.log

// MARK: - UUIDs

public enum GTOSUUID {
    /// Nordic UART. INFERRED for this model from a capture on a sibling
    /// device (ERun T100 on HryFine). Presence is proved at runtime or not
    /// at all, and a miss prints as a miss.
    public static let nusService = CBUUID(string: "6E400001-B5A3-F393-E0A9-E50E24DCCA9F")
    public static let nusRX      = CBUUID(string: "6E400002-B5A3-F393-E0A9-E50E24DCCA9F") // phone to watch
    public static let nusTX      = CBUUID(string: "6E400003-B5A3-F393-E0A9-E50E24DCCA9F") // watch to phone

    /// Standard SIG services. Read only, and named in the spec.
    public static let batteryService   = CBUUID(string: "180F")
    public static let batteryLevel     = CBUUID(string: "2A19")
    public static let deviceInfo       = CBUUID(string: "180A")
    public static let manufacturerName = CBUUID(string: "2A29")
    public static let modelNumber      = CBUUID(string: "2A24")
    public static let serialNumber     = CBUUID(string: "2A25")
    public static let hardwareRevision = CBUUID(string: "2A27")
    public static let firmwareRevision = CBUUID(string: "2A26")
    public static let softwareRevision = CBUUID(string: "2A28")
    public static let heartRateService  = CBUUID(string: "180D")
    public static let heartRateMeasure  = CBUUID(string: "2A37")
    public static let heartRateLocation = CBUUID(string: "2A38")

    /// Every characteristic this class is allowed to read on its own.
    public static let autoReadAllowed: Set<CBUUID> = [
        batteryLevel, manufacturerName, modelNumber, serialNumber,
        hardwareRevision, firmwareRevision, softwareRevision,
        heartRateLocation
    ]

    /// Vendor services confirmed on this exact watch by an nRF Connect dump.
    public static let vendorFF10      = CBUUID(string: "0000FF10-0000-1000-8000-00805F9B34FB")
    public static let vendorFFF1      = CBUUID(string: "0000FFF1-0000-1000-8000-00805F9B34FB")
    public static let vendorFF12      = CBUUID(string: "0000FF12-0000-1000-8000-00805F9B34FB")
    public static let vendorFF13      = CBUUID(string: "0000FF13-0000-1000-8000-00805F9B34FB")
    public static let vendorFF14      = CBUUID(string: "0000FF14-0000-1000-8000-00805F9B34FB")
    public static let vendorFF00      = CBUUID(string: "0000FF00-0000-1000-8000-00805F9B34FB")
    public static let vendorFF01      = CBUUID(string: "0000FF01-0000-1000-8000-00805F9B34FB")
    public static let vendorFF02      = CBUUID(string: "0000FF02-0000-1000-8000-00805F9B34FB")

    /// Services worth subscribing to for notifications. These are the four
    /// characteristics that carried a 0x2902 descriptor on the real device.
    public static let notifyAllowed: Set<CBUUID> = [nusTX, heartRateMeasure, vendorFF14, vendorFF01]
}

// MARK: - Provenance

public enum Provenance: String {
    case confirmedOnThisDevice = "confirmed (this device)"
    case inferred              = "inferred"
    case unknown               = "unknown"
}

public struct GTOSFact: Identifiable {
    public let id = UUID()
    public let key: String
    public let value: String
    public let provenance: Provenance
    public var line: String { "\(key) = \(value)  [\(provenance.rawValue)]" }
}

// MARK: - Log

public struct GTOSLogEntry: Identifiable {
    public let id = UUID()
    public let at: Date
    public let direction: Direction
    public let note: String
    public let hex: String
    public let base64: String
    public enum Direction: String { case rx, tx, info, error }

    public var line: String {
        let t = GTOSLog.clock.string(from: at)
        return "\(t) \(direction.rawValue.uppercased()) \(note) \(hex)"
    }
}

public final class GTOSLog {
    static let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    public private(set) var entries: [GTOSLogEntry] = []
    private let log = OSLog(subsystem: "com.keyland.gtos", category: "ble")
    public var onChange: (() -> Void)?

    public func add(_ direction: GTOSLogEntry.Direction, _ data: Data?, _ note: String) {
        let hex = data.map { d in d.map { String(format: "%02X", $0) }.joined(separator: " ") } ?? ""
        let b64 = data.map { $0.base64EncodedString() } ?? ""
        entries.append(GTOSLogEntry(at: Date(), direction: direction, note: note, hex: hex, base64: b64))
        if entries.count > 8000 { entries.removeFirst(entries.count - 8000) }
        os_log("%{public}@", log: log, type: .info, "[\(direction.rawValue)] \(note) \(hex)")
        onChange?()
    }

    /// Plain text log, the thing to paste back when something is odd.
    public func text() -> String { entries.map { $0.line }.joined(separator: "\n") }

    /// JSON with every raw byte kept, hex and base64, for real analysis.
    public func json() -> Data {
        let rows: [[String: Any]] = entries.map { e in
            [
                "t": ISO8601DateFormatter().string(from: e.at),
                "dir": e.direction.rawValue,
                "note": e.note,
                "hex": e.hex,
                "b64": e.base64
            ]
        }
        return (try? JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted])) ?? Data()
    }

    public func clear() { entries.removeAll(); onChange?() }
}

// MARK: - Framing

/// One parsed frame. Shape is [header][command][length][payload...], which is
/// what the sibling capture showed. Whether this firmware matches is a
/// question the log answers, not this file.
public struct GTOSFrame: Identifiable {
    public let id = UUID()
    public let header: UInt8
    public let command: UInt8
    public let payload: Data
    public let raw: Data
}

/// Reassembles frames across notification boundaries. Keeps its buffer
/// between calls, so a frame split over two packets still gets parsed, and a
/// partial tail waits for the rest instead of being thrown away.
public final class GTOSFrameAssembler {

    public private(set) var buffer = Data()
    private var rejected = 0

    public init() {}

    public func reset() { buffer.removeAll() }

    public func push(_ chunk: Data) -> (frames: [GTOSFrame], keptBack: Int, rejectedBytes: Int) {
        buffer.append(chunk)
        rejected = 0
        var out: [GTOSFrame] = []

        while buffer.count >= 3 {
            let bytes = [UInt8](buffer)
            let len = Int(bytes[2])
            // A sane length is the only way to trust the boundary. Anything
            // absurd means the stream is not in this format, so stop and say so
            // rather than invent frames.
            if len > 240 || 3 + len > bytes.count { break }
            let payload = Data(bytes[3..<(3 + len)])
            let raw = Data(bytes[0..<(3 + len)])
            out.append(GTOSFrame(header: bytes[0], command: bytes[1], payload: payload, raw: raw))
            buffer.removeFirst(3 + len)
        }

        if buffer.count > 512 {
            // Nothing plausible is coming. Drop it, but report the count so a
            // wrong protocol shows up as a number rather than silence.
            rejected = buffer.count
            buffer.removeAll()
        }
        return (out, buffer.count, rejected)
    }

    /// Signal quality hint, not proof: how much of the stream parses cleanly.
    public var looksLikeFramedStream: Bool { rejected == 0 }
}

// MARK: - Heart rate

public enum GTOSHeartRate {

    public struct Reading {
        public let bpm: Int
        /// nil means the watch did not report contact either way.
        public let contact: Bool?
        public let contactSupported: Bool
    }

    /// Bluetooth SIG 0x2A37.
    ///   bit 0      value format: 0 = UInt8, 1 = UInt16
    ///   bits 1..2  sensor contact: 0 not supported, 1 supported no contact,
    ///              2 supported and contact detected, 3 no data
    ///   bit 3      energy expended present
    ///   bit 4      RR intervals present
    public static func decode(_ data: Data) -> Reading? {
        guard let flags = data.first else { return nil }
        let f = Int(flags)
        let wide = (f % 2) == 1
        let contactBits = (f / 2) % 4

        var index = 1
        let bpm: Int
        if wide {
            guard data.count >= index + 2 else { return nil }
            bpm = Int(data[index]) + Int(data[index + 1]) * 256
            index += 2
        } else {
            guard data.count >= index + 1 else { return nil }
            bpm = Int(data[index])
            index += 1
        }

        let supported: Bool
        let contact: Bool?
        switch contactBits {
        case 0: supported = false; contact = nil
        case 1: supported = true;  contact = false
        case 2: supported = true;  contact = true
        default: supported = true; contact = nil
        }

        // Energy expended and RR intervals follow; skipped here, the log keeps
        // the raw frame so nothing is lost.
        return Reading(bpm: bpm, contact: contact, contactSupported: supported)
    }
}

// MARK: - Model types

public struct GTOSDiscovered: Identifiable {
    public let id: UUID
    public let name: String
    public let rssi: Int
    public var peripheral: CBPeripheral
    public var lastSeen: Date
}

public struct GTOSCharacteristicInfo: Identifiable {
    public let id: UUID
    public let service: CBUUID
    public let uuid: CBUUID
    public let properties: String
    public let rawProperties: UInt
}

// MARK: - Delegate

public protocol GTOSBLEDelegate: AnyObject {
    func ble(stateChanged ok: Bool, description: String)
    func ble(found device: GTOSDiscovered)
    func ble(connected name: String)
    func ble(disconnected error: String?)
    func ble(learned fact: GTOSFact)
    func ble(battery percent: Int)
    func ble(heartRate bpm: Int, contact: Bool)
    func ble(gatt services: [CBUUID: [GTOSCharacteristicInfo]])
    func ble(changed: Void)
}

// MARK: - Bridge

public final class GTOSBLE: NSObject {

    public weak var delegate: GTOSBLEDelegate?
    public let logger = GTOSLog()
    public private(set) var facts: [GTOSFact] = []
    public private(set) var devices: [GTOSDiscovered] = []
    public private(set) var services: [CBUUID: [GTOSCharacteristicInfo]] = [:]
    public private(set) var battery: Int?

    /// Off. Every write path is guarded by it. Nothing in this file can
    /// reset, flash, or push files even with it on, because no such command
    /// has been written here.
    public var allowWrites = false

    public private(set) var connectedName: String?
    public var isConnected: Bool { peripheral?.state == .connected }

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var nusRXChar: CBCharacteristic?
    private var nusTXChar: CBCharacteristic?
    private var hrChar: CBCharacteristic?
    private let assembler = GTOSFrameAssembler()

    public override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main, options: [
            CBCentralManagerOptionShowPowerAlertKey: true
        ])
    }

    // MARK: Scan

    public func scan(seconds: TimeInterval = 12) {
        guard central.state == .poweredOn else {
            logger.add(.error, nil, "scan refused, bluetooth state \(central.state.rawValue)")
            return
        }
        devices.removeAll()
        logger.add(.info, nil, "scan started, \(Int(seconds))s")
        central.scanForPeripherals(withServices: nil,
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let strongSelf = self else { return }
            strongSelf.central.stopScan()
            strongSelf.logger.add(.info, nil, "scan stopped, \(strongSelf.devices.count) devices kept")
            strongSelf.delegate?.ble(changed: ())
        }
    }

    public func stopScan() { central.stopScan() }

    // MARK: Connect

    public func connect(_ id: UUID) {
        guard let d = devices.first(where: { $0.id == id }) else {
            logger.add(.error, nil, "connect: no retained peripheral \(id.uuidString)")
            return
        }
        disconnect()
        peripheral = d.peripheral
        d.peripheral.delegate = self
        logger.add(.info, nil, "connecting \(d.name) \(id.uuidString)")
        central.connect(d.peripheral, options: nil)
    }

    public func disconnect() {
        if let p = peripheral { central.cancelPeripheralConnection(p) }
    }

    // MARK: Write (guarded)

    /// The only way anything leaves the phone. Guarded by allowWrites, size
    /// capped, logged byte for byte before it goes.
    @discardableResult
    public func write(_ payload: Data, note: String) -> Bool {
        guard allowWrites else {
            logger.add(.info, nil, "write blocked, allowWrites is off: \(note)")
            return false
        }
        guard let p = peripheral, let ch = nusRXChar else {
            logger.add(.error, nil, "write failed, no NUS RX characteristic: \(note)")
            return false
        }
        guard payload.count <= 200 else {
            logger.add(.error, nil, "write refused, \(payload.count) bytes over the 200 cap")
            return false
        }
        logger.add(.tx, payload, note)
        p.writeValue(payload, for: ch, type: .withoutResponse)
        return true
    }

    // MARK: Facts

    private func learn(_ key: String, _ value: String, _ provenance: Provenance) {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        facts.append(GTOSFact(key: key, value: value, provenance: provenance))
        logger.add(.info, nil, "\(key) = \(value) [\(provenance.rawValue)]")
        delegate?.ble(learned: facts.last!)
    }

    public func exportLog() -> Data { logger.json() }
    public func exportLogText() -> String { logger.text() }
}

// MARK: - Central delegate

extension GTOSBLE: CBCentralManagerDelegate {

    public func centralManagerDidUpdateState(_ c: CBCentralManager) {
        let ok = c.state == .poweredOn
        logger.add(.info, nil, "central state \(c.state.rawValue)")
        delegate?.ble(stateChanged: ok, description: Self.describe(c.state))
    }

    static func describe(_ s: CBManagerState) -> String {
        switch s {
        case .poweredOn:  return "Bluetooth on"
        case .poweredOff: return "Bluetooth off. Turn it on in Settings."
        case .unauthorized: return "Bluetooth permission denied. Allow it in Settings."
        case .unsupported: return "This device has no Bluetooth LE."
        case .resetting:  return "Bluetooth is resetting."
        case .unknown:    return "Bluetooth state unknown."
        @unknown default: return "Bluetooth state \(s.rawValue)."
        }
    }

    public func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral,
                               advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let adv = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let name = (adv?.isEmpty == false ? adv : nil) ?? p.name ?? "unnamed"

        if let i = devices.firstIndex(where: { $0.id == p.identifier }) {
            devices[i].peripheral = p
            devices[i].lastSeen = Date()
            if devices[i].name == "unnamed", name != "unnamed" { devices[i] = GTOSDiscovered(id: p.identifier, name: name, rssi: RSSI.intValue, peripheral: p, lastSeen: Date()) }
        } else {
            // Retained on purpose, so a device that stops advertising can
            // still be picked from the list.
            devices.append(GTOSDiscovered(id: p.identifier, name: name,
                                          rssi: RSSI.intValue, peripheral: p, lastSeen: Date()))
            logger.add(.info, nil, "found \(name) rssi \(RSSI.intValue) localName \(adv ?? "none")")
        }
        delegate?.ble(changed: ())
    }

    public func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        connectedName = p.name ?? "watch"
        logger.add(.info, nil, "connected, discovering services")
        delegate?.ble(connected: connectedName ?? "watch")
        p.discoverServices(nil)
    }

    public func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        let why = error?.localizedDescription ?? "no reason given"
        logger.add(.error, nil, "connect failed: \(why)")
        delegate?.ble(disconnected: why)
    }

    public func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        let why = error?.localizedDescription
        logger.add(.info, nil, "disconnected \(why ?? "clean")")
        nusRXChar = nil; nusTXChar = nil; hrChar = nil
        assembler.reset()
        connectedName = nil
        delegate?.ble(disconnected: why)
    }
}

// MARK: - Peripheral delegate

extension GTOSBLE: CBPeripheralDelegate {

    public func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        if let error = error {
            logger.add(.error, nil, "discoverServices failed: \(error.localizedDescription)")
            return
        }
        guard let list = p.services else {
            logger.add(.error, nil, "discoverServices returned nothing")
            return
        }
        logger.add(.info, nil, "\(list.count) services found")
        for s in list {
            logger.add(.info, nil, "service \(s.uuid.uuidString) \(Self.label(s.uuid))")
            p.discoverCharacteristics(nil, for: s)
        }
        let hasNUS = list.contains { $0.uuid == GTOSUUID.nusService }
        learn("NUS channel present", hasNUS ? "yes" : "no", .confirmedOnThisDevice)
        if !hasNUS {
            logger.add(.info, nil, "watch does not expose the sibling NUS service, so the T100 command map does not apply")
        }
    }

    static func label(_ u: CBUUID) -> String {
        switch u {
        case GTOSUUID.nusService:       return "NUS (OEM channel, inferred)"
        case GTOSUUID.batteryService:   return "battery"
        case GTOSUUID.deviceInfo:       return "device information"
        case GTOSUUID.heartRateService: return "heart rate"
        default:                        return "unclassified"
        }
    }

    public func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        if let error = error {
            logger.add(.error, nil, "discoverCharacteristics \(s.uuid) failed: \(error.localizedDescription)")
            return
        }
        guard let chars = s.characteristics else { return }
        var infos: [GTOSCharacteristicInfo] = []

        for ch in chars {
            let props = Self.props(ch.properties)
            infos.append(GTOSCharacteristicInfo(id: UUID(), service: s.uuid, uuid: ch.uuid,
                                                properties: props, rawProperties: ch.properties.rawValue))
            logger.add(.info, nil, "  char \(ch.uuid.uuidString) [\(props)]")

            if ch.uuid == GTOSUUID.nusRX { nusRXChar = ch }
            if ch.uuid == GTOSUUID.nusTX {
                nusTXChar = ch
                p.setNotifyValue(true, for: ch)
            }
            if ch.uuid == GTOSUUID.heartRateMeasure {
                hrChar = ch
                p.setNotifyValue(true, for: ch)
            }
            // Only the known standard characteristics are read. Anything else
            // is listed and left alone.
            if GTOSUUID.autoReadAllowed.contains(ch.uuid) {
                p.readValue(for: ch)
            }
        }
        services[s.uuid] = infos
        delegate?.ble(gatt: services)
        delegate?.ble(changed: ())
    }

    static func props(_ p: CBCharacteristicProperties) -> String {
        var parts: [String] = []
        if p.contains(.read) { parts.append("read") }
        if p.contains(.write) { parts.append("write") }
        if p.contains(.writeWithoutResponse) { parts.append("writeNoResp") }
        if p.contains(.notify) { parts.append("notify") }
        if p.contains(.indicate) { parts.append("indicate") }
        if p.contains(.broadcast) { parts.append("broadcast") }
        if p.contains(.authenticatedSignedWrites) { parts.append("signedWrite") }
        if p.contains(.extendedProperties) { parts.append("extended") }
        return parts.isEmpty ? "none" : parts.joined(separator: " ")
    }

    public func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor ch: CBCharacteristic, error: Error?) {
        if let error = error {
            logger.add(.error, nil, "notify \(ch.uuid) failed: \(error.localizedDescription)")
        } else {
            logger.add(.info, nil, "notify \(ch.uuid) \(ch.isNotifying ? "on" : "off")")
        }
    }

    public func peripheral(_ p: CBPeripheral, didUpdateValueFor ch: CBCharacteristic, error: Error?) {
        if let error = error {
            logger.add(.error, nil, "read \(ch.uuid) failed: \(error.localizedDescription)")
            return
        }
        guard let data = ch.value else {
            logger.add(.error, nil, "read \(ch.uuid) returned nothing")
            return
        }

        switch ch.uuid {
        case GTOSUUID.manufacturerName:
            learn("manufacturer", Self.text(data), .confirmedOnThisDevice)
        case GTOSUUID.modelNumber:
            learn("model", Self.text(data), .confirmedOnThisDevice)
        case GTOSUUID.serialNumber:
            learn("serial", Self.text(data), .confirmedOnThisDevice)
        case GTOSUUID.hardwareRevision:
            learn("hardware revision", Self.text(data), .confirmedOnThisDevice)
        case GTOSUUID.firmwareRevision:
            learn("firmware revision", Self.text(data), .confirmedOnThisDevice)
        case GTOSUUID.softwareRevision:
            learn("software revision", Self.text(data), .confirmedOnThisDevice)
        case GTOSUUID.heartRateLocation:
            learn("heart rate sensor location", Self.text(data), .confirmedOnThisDevice)

        case GTOSUUID.batteryLevel:
            guard let b = data.first else { return }
            battery = Int(b)
            logger.add(.rx, data, "battery \(b)%")
            learn("battery", "\(b)%", .confirmedOnThisDevice)
            delegate?.ble(battery: Int(b))

        case GTOSUUID.heartRateMeasure:
            guard let r = GTOSHeartRate.decode(data) else {
                logger.add(.rx, data, "0x2A37 did not decode")
                return
            }
            let contactText = r.contactSupported ? (r.contact == true ? "contact" : "no contact") : "contact not reported"
            logger.add(.rx, data, "HR \(r.bpm) bpm, \(contactText)")
            learn("heart rate", "\(r.bpm) bpm", .confirmedOnThisDevice)
            delegate?.ble(heartRate: r.bpm, contact: r.contact == true)

        case GTOSUUID.nusTX:
            logger.add(.rx, data, "NUS \(data.count)B")
            let result = assembler.push(data)
            if result.rejectedBytes > 0 {
                logger.add(.info, nil, "framing mismatch, dropped \(result.rejectedBytes)B, so this watch is not speaking the captured format")
            }
            for f in result.frames {
                logger.add(.info, nil, String(format: "frame hdr %02X cmd %02X payload %d", f.header, f.command, f.payload.count))
                // Command meanings are NOT decoded. Add a case only when a
                // reply has been reproduced on this watch and recorded.
            }
            if result.keptBack > 0 {
                logger.add(.info, nil, "\(result.keptBack)B held for the next notification")
            }

        default:
            // Logged, never interpreted, never written to.
            logger.add(.rx, data, "value from \(ch.uuid.uuidString)")
        }
    }

    static func text(_ d: Data) -> String {
        if let s = String(data: d, encoding: .utf8) { return s }
        return d.map { String(format: "%02X", $0) }.joined()
    }
}
