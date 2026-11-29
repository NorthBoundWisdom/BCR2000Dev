import BCRFoundation
import Foundation

/// One BCR2000 preset definition. Slot commands are generated separately from imported data.
public struct BCRMemoryPreset: Sendable {
    public let lines: [String]
    public let name: String
    public let map: HardwareMap

    public init(dump: Data, learned: HardwareMap = .init()) throws {
        let raw = try BCRPresetEncoderLearning.decodeLines(dump, source: .offlineArchive)
        guard raw.count < 0x4000, raw.starts(with: ["$rev R1", "$preset"]), raw.last == "$end",
              raw.allSatisfy({ $0.utf8.count <= 512 }) else { throw Self.invalid }
        var presetSettings = true
        var selectors = Set<String>()
        var name: String?
        var initialized = false
        let settings: Set<Substring> = [".snapshot", ".request", ".egroups", ".fkeys", ".lock", ".init"]
        let properties: Set<Substring> = [".easypar", ".showvalue", ".default", ".mode", ".resolution", ".minmax"]
        for line in raw.dropFirst(2).dropLast() {
            let words = line.split(separator: " ")
            guard let command = words.first else { throw Self.invalid }
            if command == "$encoder" || command == "$button" {
                let limit = command == "$encoder" ? 56 : 64
                guard words.count == 2, let id = Int(words[1]), (1 ... limit).contains(id),
                      line == "\(command) \(id)", selectors.insert(line).inserted else { throw Self.invalid }
                presetSettings = false
            } else if presetSettings, command == ".name" {
                guard name == nil, line.hasPrefix(".name '"), line.hasSuffix("'"),
                      line.count >= 8 else { throw Self.invalid }
                let value = line.dropFirst(7).dropLast()
                guard value.count <= 24, !value.contains("'") else { throw Self.invalid }
                name = value.trimmingCharacters(in: .whitespaces)
            } else {
                guard (presetSettings ? settings : properties).contains(command), !line.contains(";") else {
                    throw Self.invalid
                }
                if command == ".init" {
                    guard line == ".init", !initialized else { throw Self.invalid }
                    initialized = true
                }
            }
        }
        guard !selectors.isEmpty else { throw Self.invalid }
        var canonical = try BCRPresetAlignment.canonicalLines(raw)
        if !initialized, let first = canonical.firstIndex(where: { selectors.contains($0) }) {
            canonical.insert(".init", at: first)
        }
        let normalized = Data(Self.frames(canonical, device: 0).joined())
        let report = try BCRPresetInspection.inspect(normalized, format: .sysEx)
        guard let preset = report.presets.first, preset.encoderGroups == 4 else { throw Self.invalid }
        var map = HardwareMap()
        let duplicates = Set(preset.duplicateAddresses.compactMap { $0.first?.address })
        for element in preset.elements where element.kind == .encoder {
            guard element.bindings.count == 1, let binding = element.bindings.first,
                  binding.address.message == .cc, !duplicates.contains(binding.address),
                  binding.mode == "absolute", binding.value1 == 0, binding.value2 == 127,
                  element.unsupportedEasyparLines.isEmpty else { throw Self.invalid }
            let n = element.number - 1
            let control: BCRControlID = n < 32 ? .pushEncoder(group: n / 8 + 1, n % 8 + 1)
                : .encoder(row: (n - 32) / 8 + 1, n % 8 + 1)
            try map.bind(control, to: .init(kind: .controlChange, channel: UInt8(binding.address.channel - 1),
                                            number: binding.address.number))
        }
        guard !map.entries.isEmpty else { throw Self.invalid }
        map = try BCRPresetAlignment.syncingRingModes(map, with: normalized).map
        map = try BCRPresetButtonLearning.prepare(dump: normalized, existingMap: map).hardwareMap
        for entry in map.entries where !entry.control.isContinuous {
            let address = BCRPresetInspection.Address(message: entry.midi.kind == .note ? .note : .cc,
                                                      channel: Int(entry.midi.channel) + 1,
                                                      number: Int(entry.midi.number))
            if duplicates.contains(address) { map.unbind(entry.control); continue }
            if learned.midi(for: entry.control) == entry.midi, !learned.isVisualizationOnly(entry.control) {
                try map.bind(entry.control, to: entry.midi, pressMode: entry.pressMode)
            }
        }
        self.name = name ?? ""; lines = canonical; self.map = map
    }

    private static var invalid: BCRPresetAlignment.Failure {
        .invalidMessage("需要单个四组 BCR2000 预设、独立的普通绝对 CC 旋钮，且不能包含自定义发送或设备管理命令。")
    }

    /// A complete upper bound on the addresses a simple memory preset can emit.
    /// Custom output, multi-CC encodings and unsupported bindings cannot exclude any address.
    public static func directSnapshotAddresses(of dump: Data) throws -> Set<MIDIControlID>? {
        let lines = try BCRPresetAlignment.canonicalLines(of: dump)
        guard !lines.contains(where: { $0.split(separator: " ").first == ".tx" }) else { return nil }
        let report = try BCRPresetInspection.inspect(dump, format: .sysEx)
        guard let preset = report.presets.first, report.presets.count == 1,
              preset.elements.allSatisfy({ $0.unsupportedEasyparLines.isEmpty }) else { return nil }
        let bindings = preset.elements.flatMap(\.bindings)
        guard bindings.count == lines.filter({ $0.split(separator: " ").first == ".easypar" }).count,
              bindings.allSatisfy({ $0.address.message == .cc && $0.dataBits == 7 && !$0.mode.hasSuffix("/14") })
        else { return nil }
        return Set(bindings.map { MIDIControlID(
            kind: .controlChange,
            channel: UInt8($0.address.channel - 1),
            number: $0.address.number
        ) })
    }

    public func copy(for slot: Int, device: UInt8) throws -> Self {
        guard (2 ... 32).contains(slot) else { throw Self.invalid }
        let prefix = String(format: "P%02d ", slot)
        let priorPrefix = name.prefix(4)
        let digits = priorPrefix.dropFirst().dropLast()
        let isBankPrefix = priorPrefix.count == 4 && priorPrefix.first == "P" && priorPrefix.last == " " &&
            digits.allSatisfy(\.isNumber) && Int(digits).map { (1 ... 32).contains($0) } == true
        let base = isBankPrefix ? String(name.dropFirst(4)) : name
        let label = String((prefix + base).prefix(24)).padding(toLength: 24, withPad: " ", startingAt: 0)
        let title = ".name '\(label)'"
        var renamed = lines
        if let index = renamed.firstIndex(where: { $0.hasPrefix(".name '") }) { renamed[index] = title }
        else { renamed.insert(title, at: 2) }
        return try Self(dump: Data(Self.frames(renamed, device: device).joined()), learned: map)
    }

    public func matches(_ other: Self, includingDefaults: Bool) -> Bool {
        if includingDefaults { return lines == other.lines }
        return lines.filter { !$0.hasPrefix(".default ") } == other.lines.filter { !$0.hasPrefix(".default ") }
    }

    public func definitionFrames(device: UInt8) -> [[UInt8]] { Self.frames(lines, device: device) }

    public static func recall(_ slot: Int, device: UInt8) throws -> [[UInt8]] {
        guard (1 ... 32).contains(slot), device < 16 else { throw invalid }
        return frames(["$rev R1", "$recall \(slot)", "$end"], device: device)
    }

    public static func store(_ slot: Int, device: UInt8) throws -> [[UInt8]] {
        guard (2 ... 32).contains(slot), device < 16 else { throw invalid }
        return frames(["$rev R1", "$store \(slot)", "$end"], device: device)
    }

    static func frames(_ lines: [String], device: UInt8) -> [[UInt8]] {
        lines.enumerated().map { index, line in
            [0xF0, 0, 0x20, 0x32, device, 0x15, 0x20, UInt8(index >> 7), UInt8(index & 127)]
                + Array(line.utf8) + [0xF7]
        }
    }
}
