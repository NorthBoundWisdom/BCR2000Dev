import BCRFoundation
import BCRPersistenceAdapter
import BCRSurfaceDomain
import BCRTestSupport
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

    #if DEBUG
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
            bank.perform(.enter(2))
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
            bank.perform(.enter(2))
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
