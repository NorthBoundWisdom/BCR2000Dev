import BCRCoreMIDIDriver
import BCRFoundation
import BCRPersistenceAdapter
import BCRSurfaceDomain
import Combine
import Darwin
import Foundation

@MainActor
final class ConsolePresetBank: ObservableObject, ConsoleDeviceOwner {
    private struct SlotFile: Codable, Sendable {
        let version: Int
        let dump: Data
        let map: HardwareMap
    }

    enum Action {
        case learn(Int)
        case exportDevice(Int, URL)
        case enter(Int)
        case copy(source: Int, target: Int)
        case load(BCRMemoryPreset, target: Int)
    }

    let context: ConsoleDeviceContext
    private let preset: ConsolePresetWork
    private let directory: URL
    @Published private(set) var slots: [Int: BCRMemoryPreset] = [:]
    @Published private(set) var ready = false
    @Published private(set) var busy = false
    @Published private(set) var status: LocalizedMessage?
    @Published private(set) var isPresented = false
    private(set) var task: Task<Void, Never>?
    var connectionBusy: @MainActor () -> Bool = { false }

    init(context: ConsoleDeviceContext, preset: ConsolePresetWork, directory: URL) {
        self.context = context; self.preset = preset
        self.directory = directory.appending(path: "preset-slots", directoryHint: .isDirectory)
    }

    var available: Bool {
        ready && canConfigureMIDI && connection.isConnected && midi.supportsStartupConfiguration &&
            midi.supportsSnapshotReadback && !isLearning && !connectionBusy() &&
            !preset.presetSourceSwitchBlocked && preset.presetAlignment == nil &&
            (session.motionSafety == nil || session.motionSafety?.status == .disconnected)
    }

    private func file(_ slot: Int) -> JSONFileStore<SlotFile> {
        JSONFileStore(fileURL: directory.appending(path: "slot-\(slot).json"))
    }

    // Multiple GUI instances can share the same support directory and MIDI endpoint.
    private func lockBank() throws -> FileHandle {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fd = Darwin.open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            guard errno == EWOULDBLOCK else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            throw PresetOperationError("另一个实例正在操作预设，请稍后重试。")
        }
        return handle
    }

    func open() {
        guard !busy else { return }
        isPresented = true; status = nil; ready = false
        do {
            var loaded: [Int: BCRMemoryPreset] = [:]
            for slot in 1 ... 32 {
                guard let saved = try file(slot).load() else { continue }
                guard saved.version == 1 else { throw PresetOperationError("预设档案版本不受支持。") }
                loaded[slot] = try BCRMemoryPreset(dump: saved.dump, learned: saved.map)
            }
            slots = loaded; ready = true
        } catch { slots = [:]; show(error) }
    }

    func close() { if !busy { isPresented = false } }
    func show(_ error: any Error) { status = "预设管理：\(error: error)" }

    private func register(
        _ value: BCRMemoryPreset,
        at slot: Int,
        device: UInt8,
        replacing previous: Data? = nil
    ) throws {
        let record = SlotFile(version: 1, dump: Data(value.definitionFrames(device: device).joined()), map: value.map)
        try file(slot).writeEncoded(JSONEncoder().encode(record), expectedOriginal: previous, requireUnchanged: true)
        slots[slot] = value
    }

    func export(_ slot: Int, to url: URL) throws {
        guard ready, !busy, let known = slots[slot] else { throw PresetOperationError("请选择已学习的预设。") }
        try Data(known.definitionFrames(device: 0x7F).joined()).write(to: url, options: .atomic)
    }

    func readImport(_ url: URL) throws -> BCRMemoryPreset {
        guard let data = try LocalDataFile.read(url, maximumBytes: BCRPresetInspection.maximumFileBytes) else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try BCRMemoryPreset(dump: data)
    }

    func perform(_ action: Action) {
        guard isPresented, available, !busy else { show(PresetOperationError("请连接设备并结束学习、输出或其他预设操作。")); return }
        let target: Int
        let writing: Bool
        switch action {
        case let .learn(slot), let .exportDevice(slot, _), let .enter(slot): target = slot; writing = false
        case let .copy(_, slot), let .load(_, slot): target = slot; writing = true
        }
        let lock: FileHandle
        let previous: Data?
        do {
            try session.requireHardwareAccess("gui_preset_manager")
            guard (1 ... 32).contains(target) else { throw PresetOperationError("无效的预设编号。") }
            lock = try lockBank()
            previous = try file(target).readEncoded()
            if writing, target == 1 { throw PresetOperationError("P1 是只读基准。请先进入已确认编号的工作预设。") }
            if case .copy = action, slots[target] != nil || previous != nil {
                throw PresetOperationError("只能覆盖 P2 至 P32 中未学习的槽位。")
            }
            if case .load = action, (slots[target] == nil) != (previous == nil) {
                throw PresetOperationError("设备、映射或配置已变化，请重新核对槽位。")
            }
            if case .learn = action, target == 1, previous != nil { throw PresetOperationError("该槽位已经学习。") }
            if case let .copy(source, _) = action, slots[source] == nil { throw PresetOperationError("请选择已学习的预设。") }
            if case .enter = action, slots[target] == nil { throw PresetOperationError("请选择已学习的预设。") }
        } catch { show(error); return }

        let route = connection, generation = session.connectionGeneration
        let id = preset.gate.begin(route: route, managingSlots: true)
        let previousRead = preset.displayReadTask
        previousRead?.cancel()
        busy = true; status = "正在读取设备预设…"
        let activating: Bool
        switch action {
        case .learn, .exportDevice: activating = false
        default: activating = true
        }
        if activating {
            session.selectSource(.mock)
            preset.clearNumberContext(); preset.invalidateDisplayNumber()
        }
        let originalSource = source, map = session.learnedHardwareMap
        let revision = session.configurationRevision, parameterRevision = session.parameterSnapshot().revision
        func check() throws {
            try Task.checkCancellation()
            guard preset.gate.id == id, connection.hasSameRoute(as: route), connection.isConnected,
                  session.connectionGeneration == generation, source == originalSource,
                  !isLearning, session.learnedHardwareMap == map, session.configurationRevision == revision,
                  session.motionSafety == nil || session.motionSafety?.status == .disconnected
            else {
                throw PresetOperationError("设备、映射或配置已变化，请重新核对槽位。")
            }
        }

        task = Task { @MainActor in
            defer {
                withExtendedLifetime(lock) { preset.gate.finish(id); busy = false; task = nil }
            }
            await previousRead?.value
            var storeAttempted = false
            var storedAndRegistered = false
            do {
                try check()
                let stored = try await withDisplayTransfer { try await midi.readMemoryPreset(target) }
                try check()
                let device = try BCRPresetAlignment.deviceIdentifier(of: stored)
                let value: BCRMemoryPreset
                switch action {
                case let .exportDevice(_, url):
                    try stored.write(to: url, options: .atomic)
                    status = "已导出实机 P\(target)。"
                    return
                case .learn:
                    let entry = try BCRMemoryPreset(
                        dump: stored,
                        learned: slots[target]?.map ?? (target == 1 ? map : HardwareMap())
                    )
                    try register(entry, at: target, device: device, replacing: previous)
                    status = "已读取并学习 P\(target)。"
                    return
                case .enter:
                    guard let entry = slots[target], try entry.matches(
                        BCRMemoryPreset(dump: stored),
                        includingDefaults: true
                    )
                    else { throw PresetOperationError("实机存储内容与已学习档案不同。") }
                    value = entry
                case let .copy(source, _):
                    guard let entry = slots[source] else { throw PresetOperationError("请选择已学习的预设。") }
                    let live = try await withDisplayTransfer { try await midi.readMemoryPreset(source) }
                    try check()
                    guard try BCRPresetAlignment.deviceIdentifier(of: live) == device,
                          try entry.matches(BCRMemoryPreset(dump: live), includingDefaults: true)
                    else {
                        throw PresetOperationError("实机存储内容与已学习档案不同。")
                    }
                    value = try entry.copy(for: target, device: device)
                case let .load(entry, _):
                    value = try entry.copy(for: target, device: device)
                }
                let recall = try BCRMemoryPreset.recall(target, device: device)
                @MainActor func send(_ frames: [[UInt8]]) async throws {
                    try check()
                    try await withDisplayTransfer(.write) {
                        try await midi.sendPresetFrames(frames) { done in
                            self.status = "P\(target) · \(done)/\(frames.count)"
                            do { try check() } catch { self.task?.cancel() }
                        }
                    }
                    try check()
                }
                // Select the target before editing its working copy. P1's stored definition is never a write target.
                try await send(recall)
                if writing {
                    let recalled = try await withDisplayTransfer { try await midi.readCurrentPreset() }
                    try check()
                    guard try BCRPresetAlignment.deviceIdentifier(of: recalled) == device,
                          try BCRPresetAlignment.identityLines(of: recalled) == BCRPresetAlignment
                              .identityLines(of: stored)
                    else { throw PresetOperationError("活动预设与目标槽位不一致。") }
                    try await send(value.definitionFrames(device: device))
                    let staged = try await withDisplayTransfer { try await midi.readCurrentPreset() }
                    try check()
                    guard try BCRPresetAlignment.deviceIdentifier(of: staged) == device,
                          try value.matches(BCRMemoryPreset(dump: staged), includingDefaults: true)
                    else {
                        throw PresetOperationError("回读与写入内容不一致")
                    }
                    storeAttempted = true
                    try await send(BCRMemoryPreset.store(target, device: device))
                    status = "正在读回存储槽 P\(target)…"
                    let saved = try await withDisplayTransfer { try await midi.readMemoryPreset(target) }
                    try check()
                    guard try BCRPresetAlignment.deviceIdentifier(of: saved) == device,
                          try value.matches(BCRMemoryPreset(dump: saved), includingDefaults: true)
                    else {
                        throw PresetOperationError("回读与写入内容不一致")
                    }
                    try register(value, at: target, device: device, replacing: previous)
                    storedAndRegistered = true
                    try await send(recall)
                }
                status = "正在核对活动预设与旋钮值…"
                let current = try await withDisplayTransfer { try await midi.readCurrentPreset() }
                try check()
                guard try BCRPresetAlignment.deviceIdentifier(of: current) == device,
                      try value.matches(BCRMemoryPreset(dump: current), includingDefaults: false)
                else {
                    throw PresetOperationError("活动预设与目标槽位不一致。")
                }
                let names = try await withDisplayTransfer { try await midi.readPresetNames() }
                try check()
                guard names.memory.count == 32, names.temporaryName == (value.name.isEmpty ? nil : value.name),
                      names.memory[target - 1].trimmingCharacters(in: .whitespaces) == value.name
                else {
                    throw PresetOperationError("活动预设与目标槽位不一致。")
                }
                let expected = Set(value.map.entries.filter { $0.control.isContinuous }.map(\.midi))
                let messages = try await withDisplayTransfer { try await midi.readSnapshot(expected: expected) }
                try check()
                guard session.parameterSnapshot().revision == parameterRevision
                else { throw HardwareSnapshotError.invalid }
                try session.adoptHardwareSnapshot(messages, installing: value.map)
                try preset.didActivateSlot(target, dump: current, names: names, route: route)
                presentation.notice = ConsoleNotice(level: .info, message: "已进入实机预设 P\(target)。")
                isPresented = false
            } catch {
                if activating, source == .hardware { session.selectSource(.mock) }
                if storedAndRegistered {
                    status = "P\(target) 已保存并回读。进入失败，请重新选择进入。\(error: error)"
                } else if storeAttempted {
                    status = "目标槽 P\(target) 已尝试写入，请核对实机。\(error: error)"
                } else { show(error) }
            }
        }
    }
}
