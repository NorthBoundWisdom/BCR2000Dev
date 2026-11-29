import BCRFoundation
import BCRExamples
import BCRPersistenceAdapter
import BCRSurfaceDomain
import BCRTestSupport
import BCRTimingTestSupport
import Combine
import Foundation
import XCTest
@testable import BCRAgentConsole

@MainActor
final class PresetBankTests: XCTestCase {
    func testSlotCommandsRejectGoldenAndOutOfRangeTargets() throws {
        for slot in [-1, 0, 1, 33] { XCTAssertThrowsError(try BCRMemoryPreset.store(slot, device: 0)) }
        for slot in [2, 32] {
            let frames = try BCRMemoryPreset.store(slot, device: 0)
            XCTAssertEqual(String(decoding: frames[1][9 ..< frames[1].count - 1], as: UTF8.self), "$store \(slot)")
        }
        XCTAssertThrowsError(try BCRMemoryPreset.recall(0, device: 0))
    }

    func testFileImportRejectsBankCommandsAndCustomOutputBeforeWrite() throws {
        for unsafe in ["$store 1", "$recall 1", "$global", "$preset", "$end", ".tx $F0 $F7"] {
            let dump = BCLFixtures.dump(["$rev R1", "$preset", ".name 'Imported'", ".egroups 4", "$encoder 1",
                                         ".easypar CC 1 10 0 127 absolute", unsafe, "$end"])
            XCTAssertThrowsError(try BCRMemoryPreset(dump: dump))
        }
    }

    func testCustomOrCompoundOutputsCannotExcludeSnapshotAddresses() throws {
        for line in [".tx $B0 $12 $7F", ".easypar NRPN 1 14 0 127 absolute", ".easypar CC 1 1 0 127 absolute/14",
                     ".easypar PC 1 off off 1"]
        {
            let dump = BCLFixtures.dump(["$rev R1", "$preset", ".egroups 4", "$encoder 1", line, "$end"])
            XCTAssertNil(try BCRMemoryPreset.directSnapshotAddresses(of: dump))
        }
    }

    #if DEBUG
        func testPhysicalArrowsFollowWithoutWritesAndSoftwareArrowOnlyRecalls() async throws {
            let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: dir) }
            let device = try IntegrationMIDIFixture(directory: dir, environment: ["BCR_FIXTURE_PRESET_NUMBER": "1"],
                                                    time: .immediate)
            let stores = ConsoleStores(hardwareMap: JSONFileStore(fileURL: dir.appending(path: "map.json")),
                                       configuration: JSONFileStore(fileURL: dir.appending(path: "config.json")))
            let model = ConsoleViewModel(stores: stores, midiService: device, timing: .immediate)
            try await model.waitForBackgroundWork()
            let bank = model.presetBank
            bank.open()
            bank.perform(.learn(1))
            try await XCTUnwrap(bank.task).value
            bank.perform(.copy(source: 1, target: 2))
            try await XCTUnwrap(bank.task).value
            XCTAssertEqual(model.display.preset, 2)
            let writes = device.presetWrites, voice = device.voiceWrites
            let memory = device.memoryReads, working = device.workingCopyReads
            var phases: [String] = []
            let observation = bank.$status.sink { if let key = $0?.key { phases.append(key) } }
            defer { observation.cancel() }
            try device.selectOnPanel(1)
            // No incoming CC and no manual refresh: exercise the actual periodic monitor.
            try await waitUntil("physical preset arrow") { model.display.preset == 1 && model.source == .hardware }
            XCTAssertEqual(device.presetWrites, writes)
            XCTAssertEqual(device.voiceWrites, voice)
            XCTAssertTrue(phases.contains { $0.hasPrefix("硬件 → 软件") })
            XCTAssertFalse(phases.contains { $0.hasPrefix("软件 → 硬件") })
            phases.removeAll()
            XCTAssertEqual(bank.adjacentSlot(1), 2)
            bank.enterAdjacent(1)
            try await XCTUnwrap(bank.task).value
            XCTAssertEqual(model.display.preset, 2)
            XCTAssertTrue(phases.contains { $0.hasPrefix("软件 → 硬件") })
            XCTAssertTrue(phases.contains { $0.hasPrefix("硬件 → 软件") && $0.contains("旋钮值") })
            XCTAssertEqual(device.presetWrites, writes + 1)
            XCTAssertEqual(device.voiceWrites, voice)
            XCTAssertEqual(device.memoryReads, memory)
            XCTAssertEqual(device.workingCopyReads, working)
            try device.selectOnPanel(3)
            bank.pollHardwareName()
            XCTAssertEqual(model.source, .mock)
            XCTAssertNil(model.display.preset)
            XCTAssertEqual(device.presetWrites, writes + 1)
        }

        func testGoldenHidesWorkingLabelsAcrossSwitchesAndReadOnRestart() async throws {
            let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: dir) }
            let env = ["BCR_FIXTURE_PRESET_NUMBER": "1", "BCR_FIXTURE_DISTINCT_BUTTON": "1"]
            let midi = try IntegrationMIDIFixture(directory: dir, environment: env, time: .immediate)
            let stores = ConsoleStores(hardwareMap: JSONFileStore(fileURL: dir.appending(path: "map.json")),
                                       configuration: JSONFileStore(fileURL: dir.appending(path: "config.json")))
            let button = BCRControlID.button(row: 1, 1), custom = BCRControlID.button(row: 2, 3)
            let knob = BCRControlID.pushEncoder(group: 1, 1)
            var working = SurfaceConfiguration.robotArmDemo()
            try working.addParameter(.init(
                id: "custom",
                name: "Flashroll start",
                group: "Flashroll",
                minimum: 0,
                maximum: 1
            ))
            try working.assign(.init(control: custom, target: .parameter("custom")))
            try stores.configuration.save(working)
            let saved = try Data(contentsOf: stores.configuration.fileURL)
            let model = ConsoleViewModel(stores: stores, midiService: midi, timing: .immediate)
            try await model.waitForBackgroundWork()
            let bank = model.presetBank
            bank.open(); bank.perform(.learn(1))
            try await XCTUnwrap(bank.task).value
            bank.perform(.copy(source: 1, target: 2))
            try await XCTUnwrap(bank.task).value
            XCTAssertEqual(model.presentation(of: custom).label, "Flashroll start")
            XCTAssertEqual(model.presentation(of: button).label, "Agent 1")
            let values = model.engine.parameterValues
            bank.enterAdjacent(-1)
            try await XCTUnwrap(bank.task).value
            XCTAssertTrue(model.engine.observesControlsOnly)
            XCTAssertEqual(
                model.presentation(of: button).label,
                model.engine.hardwareMap.midi(for: button)?.description
            )
            XCTAssertFalse(model.presentation(of: custom).accessibilitySummary.contains("Flashroll"))
            midi.onMessages?([.controlChange(channel: 0, number: 1, value: 99),
                              .controlChange(channel: 0, number: 90, value: 127)])
            XCTAssertEqual(model.presentation(of: knob).detail, "99")
            XCTAssertEqual(model.presentation(of: button).detail, "127")
            XCTAssertEqual(model.engine.parameterValues, values)
            bank.enterAdjacent(1)
            try await XCTUnwrap(bank.task).value
            XCTAssertEqual(model.presentation(of: custom).label, "Flashroll start")
            XCTAssertEqual(model.presentation(of: button).label, "Agent 1")

            let device = try IntegrationMIDIFixture(directory: dir, environment: env, time: .immediate)
            let reopened = ConsoleViewModel(stores: stores, midiService: device, timing: .immediate)
            let original = reopened.engine.parameterValues
            try await waitUntil { reopened.pendingHardwareConnection != nil }
            reopened.connectHardware(try XCTUnwrap(reopened.pendingHardwareConnection).id, mode: .write)
            try await reopened.waitForBackgroundWork()
            XCTAssertEqual(reopened.source, .mock); XCTAssertEqual(device.voiceWrites, 0)
            reopened.requestSource(.hardware)
            try await waitUntil { reopened.pendingHardwareConnection != nil }
            reopened.connectHardware(try XCTUnwrap(reopened.pendingHardwareConnection).id, mode: .read)
            try await reopened.waitForBackgroundWork()
            XCTAssertEqual(reopened.display.preset, 1)
            XCTAssertTrue(reopened.engine.observesControlsOnly)
            XCTAssertEqual(reopened.engine.parameterValues, original)
            XCTAssertEqual(device.voiceWrites, 0)
            XCTAssertEqual(try Data(contentsOf: stores.configuration.fileURL), saved)
        }

        func testDuplicatePhysicalNameDoesNotSelectTheOnlyLearnedCandidate() async throws {
            let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: dir) }
            let device = try IntegrationMIDIFixture(directory: dir, environment: [
                "BCR_FIXTURE_PRESET_NUMBER": "1", "BCR_FIXTURE_DUPLICATE_NAMES": "1", "BCR_FIXTURE_DISTINCT_BUTTON": "1"
            ], time: .immediate)
            let model = ConsoleViewModel(stores: ConsoleStores(
                hardwareMap: JSONFileStore(fileURL: dir.appending(path: "map.json")),
                configuration: JSONFileStore(fileURL: dir.appending(path: "config.json"))
            ), midiService: device, timing: .immediate)
            try await model.waitForBackgroundWork()
            let bank = model.presetBank
            bank.open(); bank.perform(.learn(1))
            try await XCTUnwrap(bank.task).value
            bank.perform(.copy(source: 1, target: 2))
            try await XCTUnwrap(bank.task).value
            let storedReads = device.memoryReads
            let fullReads = device.workingCopyReads
            for _ in 0 ..< 2 {
                try device.selectOnPanel(1)
                bank.pollHardwareName()
                try await XCTUnwrap(bank.task).value
                XCTAssertEqual(model.display.preset, 1)
                try device.selectOnPanel(2)
                bank.pollHardwareName()
                try await XCTUnwrap(bank.task).value
                XCTAssertEqual(model.display.preset, 2)
            }
            XCTAssertEqual(device.workingCopyReads, fullReads, "P1 has a positively observed CC that P8 cannot emit")
            XCTAssertEqual(device.memoryReads, storedReads + 1, "Only P8 was not verified this connection")
            let writes = device.presetWrites
            try device.selectOnPanel(8)
            bank.pollHardwareName()
            try await XCTUnwrap(bank.task).value
            XCTAssertEqual(model.source, .mock)
            XCTAssertNil(model.display.preset)
            XCTAssertGreaterThan(
                device.workingCopyReads,
                fullReads,
                "No distinctive CC: fall back to a full comparison"
            )
            XCTAssertEqual(device.presetWrites, writes)
        }

        func testLearnCopyRecallExportAndImportWithNoDeviceWriteToGolden() async throws {
            let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: dir) }
            let device = try IntegrationMIDIFixture(directory: dir, environment: ["BCR_FIXTURE_PRESET_NUMBER": "1"],
                                                    time: .immediate)
            let stores = ConsoleStores(hardwareMap: JSONFileStore(fileURL: dir.appending(path: "map.json")),
                                       configuration: JSONFileStore(fileURL: dir.appending(path: "config.json")))
            let model = ConsoleViewModel(stores: stores, midiService: device, timing: .immediate)
            try await model.waitForBackgroundWork()
            let bank = model.presetBank
            let golden = try await device.readMemoryPreset(1)
            bank.open()
            XCTAssertTrue(bank.slots.isEmpty)
            let raw = dir.appending(path: "raw.syx")
            bank.perform(.exportDevice(1, raw))
            try await XCTUnwrap(bank.task).value
            XCTAssertTrue(bank.slots.isEmpty)
            XCTAssertEqual(try Data(contentsOf: raw), golden)
            bank.perform(.learn(1))
            try await XCTUnwrap(bank.task).value
            XCTAssertEqual(bank.slots[1]?.name, "UI Fixture")
            bank.perform(.copy(source: 1, target: 1))
            XCTAssertNil(bank.task)
            let oldTwo = try await device.readMemoryPreset(2)
            device.failNextSnapshot = true
            bank.perform(.copy(source: 1, target: 2))
            try await XCTUnwrap(bank.task).value
            XCTAssertTrue(bank.isPresented)
            XCTAssertEqual(model.source, .mock)
            XCTAssertNil(model.display.preset)
            XCTAssertNotNil(bank.slots[2], "A verified permanent store survives an interrupted activation")
            bank.enter(2)
            try await XCTUnwrap(bank.task).value
            XCTAssertFalse(bank.isPresented, bank.status.map { L10n.text($0) } ?? "")
            XCTAssertEqual(model.source, .hardware)
            XCTAssertEqual(model.display.preset, 2)
            XCTAssertEqual(model.displayValue(of: .pushEncoder(group: 1, 1)), 40)
            let two = try await device.readMemoryPreset(2)
            XCTAssertNotEqual(two, oldTwo)
            let active = try await device.readCurrentPreset()
            XCTAssertEqual(active, two)
            bank.open()
            bank.perform(.copy(source: 1, target: 2))
            XCTAssertNil(bank.task)
            let url = dir.appending(path: "export.syx")
            try bank.export(2, to: url)
            let imported = try bank.readImport(url)
            bank.perform(.load(imported, target: 1))
            XCTAssertNil(bank.task)
            bank.perform(.load(imported, target: 2))
            try await XCTUnwrap(bank.task).value
            XCTAssertEqual(bank.slots[2]?.name, "P02 UI Fixture")
            bank.open()
            bank.perform(.load(imported, target: 32))
            try await XCTUnwrap(bank.task).value
            XCTAssertEqual(model.display.preset, 32)
            bank.open()
            XCTAssertEqual(Set(bank.slots.keys), [1, 2, 32])
            bank.enter(2)
            try await XCTUnwrap(bank.task).value
            XCTAssertEqual(model.display.preset, 2)
            let finalGolden = try await device.readMemoryPreset(1)
            XCTAssertEqual(finalGolden, golden)
            let restarted = ConsoleViewModel(stores: stores, startsMIDI: false)
            restarted.presetBank.open()
            XCTAssertEqual(Set(restarted.presetBank.slots.keys), [1, 2, 32])
            let offline = dir.appending(path: "offline.syx")
            try restarted.presetBank.export(2, to: offline)
            XCTAssertEqual(try Data(contentsOf: offline), try Data(contentsOf: url))
        }
    #endif
}
