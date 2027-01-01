import AppKit
import IOBluetooth

// Sony MDR v2, WF-1000XM5.
func mode(_ p: [UInt8]) -> String? {
    guard p.count >= 7, p[0] == 0x67 || p[0] == 0x69, p[1] == 0x17 else { return nil }
    switch (p[3], p[4]) {
    case (0, _): return "OFF"
    case (1, 0): return "ANC"
    case (1, 1): return "AMB"
    default: return nil
    }
}

func packet(_ kind: UInt8, _ bit: UInt8, _ payload: [UInt8]) -> [UInt8] {
    var raw: [UInt8] = [kind,bit,0,0,0,UInt8(payload.count)] + payload
    raw.append(raw.reduce(0, &+))
    var bytes: [UInt8] = [62]
    for b in raw {
        if (60...62).contains(b) { bytes += [61,b-16] }
        else { bytes.append(b) }
    }
    return bytes + [60]
}

struct Decoder {
    var buffer: [UInt8] = []
    var escaped = false
    var started = false
    mutating func take(_ byte: UInt8) -> [UInt8]? {
        if byte == 62 { buffer.removeAll(); started = true; escaped = false; return nil }
        guard started else { return nil }
        if escaped {
            escaped = false
            guard (44...46).contains(byte) else { started = false; return nil }
            buffer.append(byte+16)
        } else if byte == 61 { escaped = true }
        else if byte == 60 {
            started = false
            guard buffer.count >= 7, buffer.dropLast().reduce(0, &+) == buffer.last,
                  buffer[2...5].reduce(0, { $0 * 256 + Int($1) }) == buffer.count - 7 else { return nil }
            return buffer
        } else { buffer.append(byte) }
        if buffer.count > 65536 { started = false }
        return nil
    }
}

let probe = CommandLine.arguments.contains("--probe")
let traceUntil = Date().addingTimeInterval(120)
func trace(_ s: String) { if probe || (CommandLine.arguments.contains("--check") && Date() < traceUntil) { print(s); fflush(stdout) } }

final class Monitor: NSObject, IOBluetoothRFCOMMChannelDelegate {
    var item: NSStatusItem?
    var state: [UInt8]?
    var switching = false
    var link: IOBluetoothRFCOMMChannel?
    var device: IOBluetoothDevice?
    var decoder = Decoder()
    var bit: UInt8 = 0
    var deadline = Date.distantFuture
    var refresh = Date.distantFuture
    var retry = Date.distantPast
    let service = withUnsafeBytes(of: UUID(uuidString:"956C7B26-D49A-4BA8-B03F-B17D393CB6E2")!.uuid) {
        IOBluetoothSDPUUID(bytes:$0.baseAddress, length:16)
    }

    func display(_ label: String?) {
        guard let label else {
            state = nil
            switching = false
            if let item { NSStatusBar.system.removeStatusItem(item) }
            item = nil
            return
        }
        trace("Mode: \(label)")
        if item == nil {
            item = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
            let menu = NSMenu()
            for title in ["ANC", "AMB", "OFF"] {
                let choice = menu.addItem(withTitle:title, action:#selector(selectMode(_:)), keyEquivalent:"")
                choice.target = self
            }
            menu.addItem(.separator())
            menu.addItem(withTitle:"Завершить SonyMode", action:#selector(NSApplication.terminate(_:)), keyEquivalent:"q")
            item?.menu = menu
        }
        item?.button?.title = label
        for choice in item?.menu?.items.prefix(3) ?? [] {
            choice.state = choice.title == label ? .on : .off
        }
    }

    @objc func selectMode(_ choice: NSMenuItem) {
        guard !switching, let state, let current = mode(state), current != choice.title,
              choice.menu === item?.menu, device?.isConnected() == true else { return }
        // Keep the headset's ambient level and voice focus.
        var command = Array(state.prefix(7))
        command[0] = 0x68
        command[2] = 1
        command[3] = choice.title == "OFF" ? 0 : 1
        command[4] = choice.title == "AMB" ? 1 : 0
        switching = true
        transmit(command)
        // Some firmware only acknowledges a write. Always read back the result.
        refresh = Date().addingTimeInterval(0.5)
    }

    func reset() {
        display(nil)
        let old = link
        link = nil
        device = nil
        retry = Date().addingTimeInterval(4)
        old?.close()
    }

    func tick() {
        if link != nil {
            if device?.isConnected() != true || Date() > deadline { trace("Disconnected or timed out"); reset() }
            else if Date() > refresh { query(0x66,0x17) }
            return
        }
        guard Date() >= retry else { return }
        let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []
        guard let sony = paired.first(where: { $0.name == "WF-1000XM5" && $0.isConnected() }) else {
            trace("No connected WF-1000XM5, paired count \(paired.count)"); return
        }
        var id: BluetoothRFCOMMChannelID = 0
        guard sony.getServiceRecord(for:service)?.getRFCOMMChannelID(&id) == 0 else {
            trace("Missing service"); return
        }
        device = sony
        decoder = Decoder()
        bit = 0
        refresh = .distantFuture
        deadline = Date().addingTimeInterval(8)
        var opened: IOBluetoothRFCOMMChannel?
        let result = sony.openRFCOMMChannelAsync(&opened, withChannelID:id, delegate:self)
        trace("Channel \(id), result \(result)")
        link = opened
        if result != 0 || opened == nil { reset() }
    }

    func send(_ bytes: [UInt8]) {
        var data = bytes
        if link?.writeSync(&data, length:UInt16(data.count)) != 0 { reset() }
    }

    func query(_ a: UInt8, _ b: UInt8) {
        transmit([a,b])
    }

    func transmit(_ payload: [UInt8]) {
        refresh = .distantFuture
        deadline = Date().addingTimeInterval(5)
        let request = packet(12, bit, payload)
        bit ^= 1
        send(request)
    }

    func rfcommChannelOpenComplete(_ channel: IOBluetoothRFCOMMChannel!, status: IOReturn) {
        guard channel === link else { return }
        trace("Open \(status)")
        if status == 0 { query(0,0) } else { reset() }
    }

    func rfcommChannelClosed(_ channel: IOBluetoothRFCOMMChannel!) {
        if channel === link { trace("Closed"); reset() }
    }

    func rfcommChannelData(_ channel: IOBluetoothRFCOMMChannel!, data ptr: UnsafeMutableRawPointer!, length: Int) {
        for b in Array(UnsafeRawBufferPointer(start:ptr,count:length)) {
            guard channel === link, let frame = decoder.take(b), [12,14].contains(frame[0]) else { continue }
            send(packet(1,frame[1]^1,[]))
            guard channel === link, frame[0] == 12 else { continue }
            let p = Array(frame.dropFirst(6).dropLast())
            trace("RX " + p.prefix(8).map { String(format:"%02X",$0) }.joined(separator:" "))
            switch p.first {
            case 1: query(6,0)
            case 7: query(0x66,0x17)
            case 0x67,0x69:
                guard p.dropFirst().first == 0x17 else { continue }
                state = p
                display(mode(p))
                switching = false
                deadline = .distantFuture
                refresh = Date().addingTimeInterval(15)
            default: break
            }
        }
    }
}

let app = NSApplication.shared
let monitor = Monitor()
Timer.scheduledTimer(withTimeInterval:1, repeats:true) { _ in monitor.tick() }
if probe {
    Timer.scheduledTimer(withTimeInterval:12, repeats:false) { _ in monitor.reset(); app.terminate(nil) }
}
app.run()
