#if DEBUG
    import BCRFoundation
    import BCRSurfaceDomain
    import BCRCoreMIDIDriver
    import BCRConfigurationAdapter
    import BCRPersistenceAdapter
    import CryptoKit
    import Foundation

    /// Opt-in, in-memory device for native connection/alignment acceptance. Never opens CoreMIDI.
    @MainActor
    final class IntegrationMIDIFixture: MIDIService, ActivePresetNameProbing {
        private(set) var connection = MIDIConnectionSnapshot()
        static let readDelay: Duration = .milliseconds(200)
        static let writeDelay: Duration = .milliseconds(400)
        static let frameDelay: Duration = .milliseconds(20)
        private let time: HostTime
        private let startupDelay: Duration
        private var presetNumber: Int
        private var memory: [Int: Data]
        private var names: [String]
        private(set) var memoryReads = 0
        private(set) var workingCopyReads = 0
        var onMessages: (@MainActor ([MIDIVoiceMessage]) -> Void)?
        var onConnection: (@MainActor (MIDIConnectionSnapshot) -> Void)?
        let supportsSnapshotReadback = true
        let supportsStartupConfiguration = true
        let hardwareMap: HardwareMap
        private let stateURL: URL
        private let original: Data
        private var preset: Data
        var failNextSnapshot = false
        private(set) var voiceWrites = 0
        private(set) var presetWrites = 0
        private var reads = 0

        init(directory: URL, environment: [String: String] = [:], time: HostTime = .live) throws {
            guard let delay = Int(environment["BCR_FIXTURE_STARTUP_DELAY_MS"] ?? "0"), (0 ... 60000).contains(delay),
                  let number = Int(environment["BCR_FIXTURE_PRESET_NUMBER"] ?? "8"), (1 ... 32).contains(number),
                  ["0", "1"].contains(environment["BCR_FIXTURE_DUPLICATE_NAMES"] ?? "0")
            else {
                throw ConfigurationFileError(reason: L10n.text("假设备启动参数无效"))
            }
            self.time = time
            startupDelay = .milliseconds(delay)
            presetNumber = number
            let duplicateNames = environment["BCR_FIXTURE_DUPLICATE_NAMES"] == "1"
            names = (1 ... 32).map { slot in
                (slot == number || (duplicateNames && [1, 8].contains(slot)))
                    ? "UI Fixture" : "Fixture \(slot)"
            }
            stateURL = directory.appending(path: "connection-fixture.json")
            var map = HardwareMap()
            var lines = ["$rev R1", "$preset", ".name 'UI Fixture'", ".egroups 4", ".fkeys on",
                         duplicateNames ? ".lock on" : ".lock off"]
            for number in 1 ... 56 {
                lines += ["$encoder \(number)", ".easypar CC 1 \(number) 0 127 absolute", ".mode 1dot"]
                let control: BCRControlID = number <= 32
                    ? .pushEncoder(group: (number - 1) / 8 + 1, (number - 1) % 8 + 1)
                    : .encoder(row: (number - 33) / 8 + 1, (number - 33) % 8 + 1)
                try map.bind(
                    control,
                    to: .init(kind: .controlChange, channel: 0, number: UInt8(number)),
                    ringMode: .oneDot
                )
            }
            hardwareMap = map
            func dump(_ lines: [String]) -> Data {
                Data((lines + ["$end"]).enumerated().flatMap { index, line in
                    [0xF0, 0, 0x20, 0x32, 0, 0x15, 0x20, UInt8(index >> 7), UInt8(index & 127)]
                        + Array(line.utf8) + [0xF7]
                })
            }
            let otherLines = lines
            if environment["BCR_FIXTURE_DISTINCT_BUTTON"] == "1" {
                lines += ["$button 33", ".easypar CC 1 90 127 0 toggleoff"]
            }
            let bytes = dump(lines)
            let other = dump(otherLines.map { $0 == ".fkeys on" ? ".fkeys off" : $0 })
            let slotNames = names
            memory = Dictionary(uniqueKeysWithValues: (1 ... 32).map { slot in
                if slot == number { return (slot, bytes) }
                if slotNames[slot - 1] == "UI Fixture" { return (slot, other) }
                return (slot, dump(lines.map { $0 == ".name 'UI Fixture'" ? ".name '\(slotNames[slot - 1])'" : $0 }))
            })
            original = bytes
            preset = bytes
            try record()
        }

        func start() throws {
            connection = MIDIConnectionSnapshot(connectedSource: "Fixture BCR2000 Port 1",
                                                connectedDestination: "Fixture BCR2000 Port 1")
            try record()
            onConnection?(connection)
        }

        func startWhenReady() async throws {
            try await time.sleep(startupDelay)
            try start()
        }

        func selectEndpoints(_ selection: MIDIEndpointSelection) {}
        func send(_ message: MIDIVoiceMessage) throws { voiceWrites += 1; try record() }

        func readSnapshot(expected: Set<MIDIControlID>) async throws -> [MIDIVoiceMessage] {
            reads += 1; try record()
            try await time.sleep(Self.readDelay)
            if failNextSnapshot { failNextSnapshot = false; throw HardwareSnapshotError.invalid }
            return expected.map { MIDI1UMPCodec.feedback(control: $0, value: 40) }
        }

        func readSnapshot(expected: Set<MIDIControlID>,
                          observing: Set<MIDIControlID>) async throws -> [MIDIVoiceMessage]
        {
            let addresses = try BCRMemoryPreset(dump: preset).map.entries.map(\.midi)
            guard expected.isSubset(of: addresses) else { throw HardwareSnapshotError.invalid }
            return try await readSnapshot(expected: expected.union(observing.intersection(addresses)))
        }

        func probeActivePresetName(_ receive: @escaping @MainActor (UInt8, String) -> Void) throws -> Bool {
            receive(0, try BCRDisplayProfile.read(fromPresetDump: preset).name ?? "")
            return true
        }

        func selectOnPanel(_ slot: Int) throws {
            guard let stored = memory[slot] else { throw MIDIStartupError.invalidProgram }
            presetNumber = slot; preset = stored
            try record()
        }

        func readPresetNames() async throws -> BCRPresetNames {
            reads += 1; try record()
            return try BCRPresetNames(
                temporary: BCRDisplayProfile.read(fromPresetDump: preset).name ?? "",
                memory: names
            )
        }

        func readCurrentPreset() async throws -> Data {
            workingCopyReads += 1; reads += 1; try record()
            try await time.sleep(Self.readDelay)
            return preset
        }

        func readMemoryPreset(_ number: Int) async throws -> Data {
            guard let dump = memory[number] else { throw MIDIStartupError.invalidProgram }
            reads += 1; memoryReads += 1; try record()
            try await time.sleep(Self.readDelay)
            return dump
        }

        func sendPresetFrames(_ frames: [[UInt8]], progress: @escaping @MainActor (Int) -> Void) async throws {
            presetWrites += 1; try record()
            try await time.sleep(Self.writeDelay)
            for index in frames.indices {
                if index % 30 == 0 { try await time.sleep(Self.frameDelay) }
                progress(index + 1)
            }
            let lines = frames.map { String(decoding: $0.dropFirst(9).dropLast(), as: UTF8.self) }
            if lines.count == 3, lines[1].hasPrefix("$recall "), let slot = Int(lines[1].dropFirst(8)),
               let saved = memory[slot]
            {
                presetNumber = slot; preset = saved
            } else if lines.count == 3, lines[1].hasPrefix("$store "), let slot = Int(lines[1].dropFirst(7)),
                      (1 ... 32).contains(slot)
            {
                memory[slot] = preset; presetNumber = slot
                names[slot - 1] = try BCRDisplayProfile.read(fromPresetDump: preset).name ?? ""
            } else { preset = Data(frames.joined()) }
            try record()
        }

        private func record() throws {
            try FileManager.default.createDirectory(
                at: stateURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONSerialization.data(withJSONObject: [
                "fixture": true, "activeSlot": presetNumber, "midiReady": connection.isConnected,
                "memoryReads": memoryReads,
                "voiceWrites": voiceWrites, "presetWrites": presetWrites, "reads": reads,
                "matchesOriginal": preset == original,
                "presetSHA256": SHA256.hash(data: preset).map { String(format: "%02x", $0) }.joined()
            ], options: [.sortedKeys])
            try data.write(to: stateURL, options: .atomic)
        }
    }
#endif
