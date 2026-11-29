import Foundation
import XCTest
@testable import BCRSurfaceDomain

final class GoldenPresetTests: XCTestCase {
    func testP1DefinitionReproducesTheCompleteLearnedMap() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let directory = root.appending(path: "presets/p1-golden")
        let bcl = try String(contentsOf: directory.appending(path: "preset.bcl"), encoding: .utf8)
        let lines = bcl.split(whereSeparator: \.isNewline).map(String.init)
        let preset = try BCRMemoryPreset(dump: Data(BCRMemoryPreset.frames(lines, device: 0).joined()))
        let map = try JSONDecoder().decode(
            HardwareMap.self,
            from: Data(contentsOf: directory.appending(path: "hardware-map.json"))
        )
        XCTAssertEqual(preset.name, "Reason Redrum 1")
        XCTAssertEqual(Set(map.entries.map(\.control)), Set(BCRLayout.allControls))
        XCTAssertEqual(preset.map, map)
    }
}
