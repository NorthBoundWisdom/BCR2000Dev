import BCRSurfaceDomain
import Foundation

/// Name requests have 33 indexed replies and no cancel command. Keep the exchange
/// alive after cancellation until all replies arrive or the transport becomes idle.
struct PresetNamesStream {
    static let activeNameRequest: [UInt8] = [0xF0, 0, 0x20, 0x32, 0x7F, 0x15, 0x42, 0x7F, 0xF7]
    static func activeName(_ frame: [UInt8]) -> (device: UInt8, name: String)? {
        guard frame.count == 34, frame.prefix(4) == [0xF0, 0, 0x20, 0x32], frame[4] < 16,
              frame[5 ... 8] == [0x15, 0x21, 0, 0x7F], frame.last == 0xF7,
              frame[9 ..< 33].allSatisfy({ (32 ... 126).contains($0) }) else { return nil }
        return (frame[4], String(decoding: frame[9 ..< 33], as: UTF8.self).trimmingCharacters(in: .whitespaces))
    }

    private var names: [Int: String] = [:]
    private(set) var failure: (any Error)?

    mutating func fail(_ error: any Error) { if failure == nil { failure = error } }

    mutating func receive(index: Int, name: String) -> Result<BCRPresetNames, any Error>? {
        names[index] = name
        guard let temporary = names[0x7F], (0 ... 31).allSatisfy({ names[$0] != nil }) else { return nil }
        if let failure { return .failure(failure) }
        return .success(BCRPresetNames(temporary: temporary, memory: (0 ... 31).map { names[$0]! }))
    }
}
