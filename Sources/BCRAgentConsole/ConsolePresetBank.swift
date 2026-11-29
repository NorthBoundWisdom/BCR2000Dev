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
    private var monitor: Task<Void, Never>?
    private var unansweredProbes = 0
    private struct Verification {
        let generation: UInt64
        let edits: UInt64
        let device: UInt8
        let value: BCRMemoryPreset
    }

    private var verified: [Int: Verification] = [:]
    private struct StoredDefinition {
        let generation: UInt64
        let edits: UInt64
        let device: UInt8
        let dump: Data
        let name: String?
        let possibleCCs: Set<MIDIControlID>?
    }

    private var memoryDefinitions: [Int: StoredDefinition] = [:]

    private func recordMemory(_ dump: Data, slot: Int, device: UInt8) {
        memoryDefinitions[slot] = StoredDefinition(
            generation: session.connectionGeneration,
            edits: preset.gate.editingRevision,
            device: device,
            dump: dump,
            name: try? BCRDisplayProfile.read(fromPresetDump: dump).name,
            possibleCCs: try? BCRMemoryPreset.directSnapshotAddresses(of: dump)
        )
    }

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

    var hasRegisteredReference: Bool {
        FileManager.default.fileExists(atPath: file(1).fileURL.path)
    }

    /// Resolve the slot before startup can project its snapshot onto working parameters or LEDs.
    func connectToPossibleReference(_ names: BCRPresetNames) throws {
        guard !busy, !preset.presetSourceSwitchBlocked, let name = names.temporaryName else {
            throw PresetOperationError("预设编号无法唯一确认，请核对实机。")
        }
        try loadLibrary()
        switchPreset(.hardware(name, nil, names.memory))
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
        do { try loadLibrary() } catch { slots = [:]; show(error) }
    }

    private func loadLibrary() throws {
        var loaded: [Int: BCRMemoryPreset] = [:]
        for slot in 1 ... 32 {
            guard let saved = try file(slot).load() else { continue }
            guard saved.version == 1 else { throw PresetOperationError("预设档案版本不受支持。") }
            loaded[slot] = try BCRMemoryPreset(dump: saved.dump, learned: saved.map)
        }
        slots = loaded; ready = true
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
        noteVerification(slot, value: value, device: device)
    }

    private func noteVerification(_ slot: Int, value: BCRMemoryPreset, device: UInt8) {
        verified[slot] = Verification(generation: session.connectionGeneration, edits: preset.gate.editingRevision,
                                      device: device, value: value)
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

    func enter(_ slot: Int) {
        guard isPresented, available, !busy else { show(PresetOperationError("请连接设备并结束学习、输出或其他预设操作。")); return }
        switchPreset(.software(slot))
    }

    func perform(_ action: Action) {
        guard isPresented, available, !busy else { show(PresetOperationError("请连接设备并结束学习、输出或其他预设操作。")); return }
        let target: Int
        let writing: Bool
        switch action {
        case let .learn(slot), let .exportDevice(slot, _): target = slot; writing = false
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
        } catch { show(error); return }

        let route = connection, generation = session.connectionGeneration
        let id = preset.gate.begin(route: route, managingSlots: true)
        let previousRead = preset.displayReadTask
        previousRead?.cancel()
        busy = true; status = "硬件 → 软件：读取 P\(target) 的存储定义…"
        if writing {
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
                recordMemory(stored, slot: target, device: device)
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
                case let .copy(source, _):
                    guard let entry = slots[source] else { throw PresetOperationError("请选择已学习的预设。") }
                    status = "硬件 → 软件：核对来源 P\(source) 的定义…"
                    let live = try await withDisplayTransfer { try await midi.readMemoryPreset(source) }
                    try check()
                    guard try BCRPresetAlignment.deviceIdentifier(of: live) == device,
                          try entry.matches(BCRMemoryPreset(dump: live), includingDefaults: true)
                    else {
                        throw PresetOperationError("实机存储内容与已学习档案不同。")
                    }
                    recordMemory(live, slot: source, device: device)
                    noteVerification(source, value: entry, device: device)
                    value = try entry.copy(for: target, device: device)
                case let .load(entry, _):
                    value = try entry.copy(for: target, device: device)
                }
                let recall = try BCRMemoryPreset.recall(target, device: device)
                @MainActor func send(_ frames: [[UInt8]], label: LocalizedMessage) async throws {
                    status = label
                    try check()
                    try await withDisplayTransfer(.write) {
                        try await midi.sendPresetFrames(frames) { done in
                            self.status = "\(label)（\(done)/\(frames.count)）"
                            do { try check() } catch { self.task?.cancel() }
                        }
                    }
                    try check()
                }
                // Select the target before editing its working copy. P1's stored definition is never a write target.
                verified[target] = nil; memoryDefinitions[target] = nil
                try await send(recall, label: "软件 → 硬件：切换到 P\(target)（仅选槽）…")
                status = "硬件 → 软件：核对目标 P\(target) 的活动定义…"
                let recalled = try await withDisplayTransfer { try await midi.readCurrentPreset() }
                try check()
                guard try BCRPresetAlignment.deviceIdentifier(of: recalled) == device,
                      try BCRPresetAlignment.identityLines(of: recalled) == BCRPresetAlignment
                          .identityLines(of: stored)
                else { throw PresetOperationError("活动预设与目标槽位不一致。") }
                try await send(value.definitionFrames(device: device), label: "软件 → 硬件：传输 P\(target) 的临时定义…")
                status = "硬件 → 软件：核对 P\(target) 的写入内容…"
                let staged = try await withDisplayTransfer { try await midi.readCurrentPreset() }
                try check()
                guard try BCRPresetAlignment.deviceIdentifier(of: staged) == device,
                      try value.matches(BCRMemoryPreset(dump: staged), includingDefaults: true)
                else {
                    throw PresetOperationError("回读与写入内容不一致")
                }
                storeAttempted = true
                try await send(BCRMemoryPreset.store(target, device: device), label: "软件 → 硬件：保存到永久槽 P\(target)…")
                status = "硬件 → 软件：读回永久槽 P\(target)…"
                let saved = try await withDisplayTransfer { try await midi.readMemoryPreset(target) }
                try check()
                guard try BCRPresetAlignment.deviceIdentifier(of: saved) == device,
                      try value.matches(BCRMemoryPreset(dump: saved), includingDefaults: true)
                else {
                    throw PresetOperationError("回读与写入内容不一致")
                }
                recordMemory(saved, slot: target, device: device)
                try register(value, at: target, device: device, replacing: previous)
                storedAndRegistered = true
                try await send(recall, label: "软件 → 硬件：切换到 P\(target)（仅选槽）…")
                status = "硬件 → 软件：核对 P\(target) 的活动定义…"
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
                status = "硬件 → 软件：读取 P\(target) 的旋钮值…"
                let messages = try await withDisplayTransfer { try await midi.readSnapshot(expected: expected) }
                try check()
                guard session.parameterSnapshot().revision == parameterRevision
                else { throw HardwareSnapshotError.invalid }
                try session.adoptHardwareSnapshot(messages, installing: value.map)
                try preset.didActivateSlot(target, dump: current, names: names, route: route)
                presentation.notice = ConsoleNotice(level: .info, message: "已进入实机预设 P\(target)。")
                isPresented = false
            } catch {
                if writing, source == .hardware { session.selectSource(.mock) }
                if storedAndRegistered {
                    status = "P\(target) 已保存并回读。进入失败，请重新选择进入。\(error: error)"
                } else if storeAttempted {
                    status = "目标槽 P\(target) 已尝试写入，请核对实机。\(error: error)"
                } else { show(error) }
            }
        }
    }
}

extension ConsolePresetBank {
    private enum SwitchRequest {
        case software(Int)
        case hardware(String, UInt8?, [String]?)
    }

    /// Reuse the definition already read by the normal connection flow on this route.
    func checkedWorkingCopy(_ slot: Int, dump: Data) {
        guard let value = slots[slot], let current = try? BCRMemoryPreset(dump: dump),
              value.matches(current, includingDefaults: false),
              let device = try? BCRPresetAlignment.deviceIdentifier(of: dump) else { return }
        noteVerification(slot, value: value, device: device)
    }

    func adjacentSlot(_ offset: Int) -> Int? {
        guard source == .hardware, available, !busy, preset.deviceKeysLocked != true,
              let current = preset.display.preset, [-1, 1].contains(offset) else { return nil }
        let next = (current - 1 + offset + 32) % 32 + 1
        return slots[next] == nil ? nil : next
    }

    func enterAdjacent(_ offset: Int) {
        guard let next = adjacentSlot(offset) else { return }
        switchPreset(.software(next))
    }

    func monitorHardware(_ enabled: Bool) {
        monitor?.cancel(); monitor = nil; unansweredProbes = 0
        guard enabled, canConfigureMIDI, midi is any ActivePresetNameProbing else { return }
        if !ready {
            do { try loadLibrary() } catch { notice = ConsoleNotice(
                level: .warning,
                message: "硬件 → 软件：无法读取已学习档案。\(error: error)"
            ) }
        }
        monitor = Task { @MainActor [weak self, clock = timing.presentation] in
            while !Task.isCancelled {
                do { try await clock.sleep(.seconds(1)) } catch { return }
                guard let self else { return }
                self.pollHardwareName()
            }
        }
    }

    func pollHardwareName() {
        guard source == .hardware, !busy, !isLearning, !connectionBusy(),
              !preset.presetSourceSwitchBlocked, preset.presetAlignment == nil, preset.displayReadTask == nil,
              let baseline = preset.verifiedDisplayNames, baseline.route.hasSameRoute(as: connection),
              let probe = midi as? any ActivePresetNameProbing else { unansweredProbes = 0; return }
        let generation = session.connectionGeneration
        do {
            unansweredProbes = min(4, unansweredProbes + 1)
            let sent = try probe.probeActivePresetName { [weak self] device, name in
                guard let self, self.session.connectionGeneration == generation,
                      self.preset.verifiedDisplayNames?.names == baseline.names else { return }
                self.unansweredProbes = 0
                if self.notice?.localizedMessage == "硬件 → 软件：未收到预设名称，正在重试。" { self.notice = nil }
                guard name != (baseline.names.temporaryName ?? "") else { return }
                _ = self.followHardwareName(name, device: device)
            }
            if !sent { unansweredProbes = 0 }
            if unansweredProbes == 3 {
                notice = ConsoleNotice(level: .warning, message: "硬件 → 软件：未收到预设名称，正在重试。")
            }
        } catch { notice = ConsoleNotice(level: .warning, message: "硬件 → 软件：预设名称查询失败。\(error: error)") }
    }

    @discardableResult
    func followHardwareName(_ name: String, device: UInt8? = nil) -> Bool {
        guard source == .hardware, !busy, !isLearning, !connectionBusy(),
              !preset.presetSourceSwitchBlocked, preset.presetAlignment == nil else { return false }
        do {
            if !ready { try loadLibrary() }
            guard available, !name.isEmpty, slots.values.contains(where: { $0.name == name }) else {
                preset.pauseForPresetChange("硬件 → 软件：实机已切换至「\(name)」，已暂停旧映射。请在预设管理中核对后进入。")
                return true
            }
            switchPreset(.hardware(name, device, preset.verifiedDisplayNames?.names.memory))
        } catch { preset.pauseForPresetChange("硬件 → 软件：无法读取已学习档案。\(error: error)") }
        return true
    }

    private func switchPreset(_ request: SwitchRequest) {
        let lock: FileHandle
        do {
            try session.requireHardwareAccess("gui_preset_switch")
            lock = try lockBank()
        } catch {
            if case .hardware = request { preset.pauseForPresetChange("硬件 → 软件：预设跟随已暂停。\(error: error)") }
            else { show(error) }
            return
        }
        if case let .software(number) = request,
           slots[number] == nil { show(PresetOperationError("请选择已学习的预设。")); return }
        let route = connection, generation = session.connectionGeneration
        let id = preset.gate.begin(route: route, managingSlots: true)
        let previous = preset.displayReadTask
        previous?.cancel()
        busy = true
        session.selectSource(.mock)
        preset.clearNumberContext(); preset.invalidateDisplayNumber()
        let map = session.learnedHardwareMap, revision = session.configurationRevision
        let parameters = session.parameterSnapshot().revision
        func check() throws {
            try Task.checkCancellation()
            guard preset.gate.id == id, source == .mock, connection.isConnected, connection.hasSameRoute(as: route),
                  session.connectionGeneration == generation, !isLearning, session.learnedHardwareMap == map,
                  revision == session.configurationRevision, parameters == session.parameterSnapshot().revision,
                  session.motionSafety == nil || session.motionSafety?.status == .disconnected
            else {
                throw PresetOperationError("设备、映射或配置已变化，请重新核对槽位。")
            }
        }

        switch request {
        case .software: status = "硬件 → 软件：确认活动预设…"
        case let .hardware(name, _, _): status = "硬件 → 软件：检测到「\(name)」，正在跟随…"
        }
        task = Task { @MainActor in
            defer { withExtendedLifetime(lock) { preset.gate.finish(id); busy = false; task = nil } }
            await previous?.value
            do {
                try check()
                for attempt in 0 ..< 3 {
                    if try await finishSwitch(
                        request,
                        route: route,
                        generation: generation,
                        originalMap: map,
                        useNameHint: attempt == 0,
                        check: check
                    ) {
                        return
                    }
                }
                throw PresetOperationError("实机预设仍在变化，请停止切换后重试。")
            } catch {
                verified.removeAll(); memoryDefinitions.removeAll()
                if source == .hardware { session.selectSource(.mock) }
                show(error)
                presentation.notice = ConsoleNotice(level: .warning, message: "硬件 → 软件：预设同步已暂停。\(error: error)")
            }
        }
    }

    /// Names alone cannot identify same-name slots. A CC actually received in this
    /// snapshot can identify one only when *every* rival definition excludes that CC.
    private func resolveSameName(_ names: BCRPresetNames, observedDevice: UInt8?, originalMap: HardwareMap,
                                 check: @MainActor () throws -> Void) async throws
        -> (slot: Int, device: UInt8, working: Data?, snapshot: [MIDIVoiceMessage]?)
    {
        let candidates = names.candidates
        guard (2 ... 4).contains(candidates.count) else { throw PresetOperationError("预设编号无法唯一确认，请核对实机。") }
        var definitions: [Int: StoredDefinition] = [:]
        var expectedDevice = observedDevice
        for slot in candidates {
            if let cached = memoryDefinitions[slot], cached.generation == session.connectionGeneration,
               cached.edits == preset.gate.editingRevision, cached.name == names.temporaryName,
               expectedDevice == nil || expectedDevice == cached.device
            {
                definitions[slot] = cached
                expectedDevice = cached.device
                continue
            }
            status = "硬件 → 软件：同名预设，正在读取 P\(slot) 的定义…"
            let stored = try await withDisplayTransfer { try await midi.readMemoryPreset(slot) }
            try check()
            let device = try BCRPresetAlignment.deviceIdentifier(of: stored)
            guard (expectedDevice == nil || device == expectedDevice),
                  try BCRDisplayProfile.read(fromPresetDump: stored).name == names.temporaryName
            else { throw PresetOperationError("设备、映射或配置已变化，请重新核对槽位。") }
            expectedDevice = device
            recordMemory(stored, slot: slot, device: device)
            definitions[slot] = memoryDefinitions[slot]
        }
        guard let device = expectedDevice else { throw PresetOperationError("设备连接已改变，请重新选择。") }
        let learned = candidates.filter { slots[$0]?.map == originalMap }
        if learned.count == 1, let slot = learned.first, let value = slots[slot], let stored = definitions[slot],
           try value.matches(BCRMemoryPreset(dump: stored.dump), includingDefaults: true)
        {
            let others = candidates.filter { $0 != slot }
            let inventories = others.compactMap { definitions[$0]?.possibleCCs }
            if inventories.count == others.count {
                let otherAddresses = inventories.reduce(into: Set<MIDIControlID>()) { $0.formUnion($1) }
                let expected = Set(value.map.entries.filter { $0.control.isContinuous }.map(\.midi))
                let distinct = Set(value.map.entries.filter {
                    $0.midi.kind == .controlChange && ($0.control.isContinuous || $0.pressMode == .momentary)
                }.map(\.midi)).subtracting(otherAddresses)
                if !distinct.isEmpty {
                    status = "硬件 → 软件：通过旋钮快照核对同名槽位…"
                    // A missing identity is never proof of another slot.
                    do {
                        let snapshot = try await withDisplayTransfer { try await midi.readSnapshot(
                            expected: expected,
                            observing: distinct
                        ) }
                        try check()
                        if !distinct
                            .isDisjoint(with: snapshot.map(\.controlID)) { return (slot, device, nil, snapshot) }
                    } catch is HardwareSnapshotError { try check() }
                }
            }
        }
        status = "硬件 → 软件：预设同名，正在比对活动定义…"
        let dump = try await withDisplayTransfer { try await midi.readCurrentPreset() }
        try check()
        guard try BCRPresetAlignment.deviceIdentifier(of: dump) == device,
              let slot = try BCRPresetNames.resolve(temporary: dump, candidates: definitions.mapValues(\.dump))
        else {
            throw PresetOperationError("预设编号无法唯一确认，请核对实机。")
        }
        return (slot, device, dump, nil)
    }

    /// Returns false when a physical arrow was pressed again during readback.
    private func finishSwitch(_ request: SwitchRequest, route: MIDIConnectionSnapshot, generation: UInt64,
                              originalMap: HardwareMap, useNameHint: Bool,
                              check: @MainActor () throws -> Void) async throws -> Bool
    {
        let target: Int
        var current: Data?
        var observedDevice: UInt8?
        var observedCandidates: [Int]?
        var compoundSnapshot: [MIDIVoiceMessage]?
        switch request {
        case let .software(slot): target = slot
        case let .hardware(name, device, memory):
            observedDevice = device
            let hint = memory.map { BCRPresetNames(temporary: name, memory: $0) }
            let names: BCRPresetNames
            if useNameHint, let hint, hint.memory.count == 32, hint.presetNumber != nil { names = hint }
            else { names = try await withDisplayTransfer { try await midi.readPresetNames() } }
            try check()
            guard let active = names.temporaryName, slots.values.contains(where: { $0.name == active }) else {
                throw PresetOperationError("当前实机预设尚未学习，请在预设管理中核对。")
            }
            observedCandidates = names.candidates
            if let slot = names.presetNumber { target = slot }
            else {
                let match = try await resolveSameName(
                    names,
                    observedDevice: device,
                    originalMap: originalMap,
                    check: check
                )
                target = match.slot; current = match.working
                observedDevice = match.device; compoundSnapshot = match.snapshot
            }
        }

        guard let value = slots[target] else { throw PresetOperationError("请选择已学习的预设。") }
        let cache = verified[target]
        let warm = cache.map { $0.generation == generation && $0.edits == preset.gate.editingRevision &&
            (observedDevice == nil || observedDevice == $0.device) && originalMap == value.map &&
            value.matches($0.value, includingDefaults: true)
        } == true
        let device: UInt8
        if compoundSnapshot != nil, let observedDevice { device = observedDevice }
        else if warm, let cache { device = cache.device }
        else if case .hardware = request {
            if current == nil {
                status = "硬件 → 软件：首次核对 P\(target) 的活动定义…"
                current = try await withDisplayTransfer { try await midi.readCurrentPreset() }
                try check()
            }
            guard let current else { throw PresetOperationError("活动预设与目标槽位不一致。") }
            device = try BCRPresetAlignment.deviceIdentifier(of: current)
            guard observedDevice == nil || observedDevice == device else {
                throw PresetOperationError("设备连接已改变，请重新选择。")
            }
        } else {
            status = "硬件 → 软件：读取 P\(target) 的存储定义…"
            let stored = try await withDisplayTransfer { try await midi.readMemoryPreset(target) }
            try check()
            device = try BCRPresetAlignment.deviceIdentifier(of: stored)
            recordMemory(stored, slot: target, device: device)
            guard observedDevice == nil || observedDevice == device,
                  try value.matches(BCRMemoryPreset(dump: stored), includingDefaults: true)
            else { throw PresetOperationError("实机存储内容与已学习档案不同。") }
        }
        if case .software = request {
            status = "软件 → 硬件：切换到 P\(target)（仅选槽）…"
            try await withDisplayTransfer(.write) {
                try await midi.sendPresetFrames(BCRMemoryPreset.recall(target, device: device)) { _ in }
            }
            try check()
        }
        if let current {
            guard try BCRPresetAlignment.deviceIdentifier(of: current) == device,
                  try value.matches(BCRMemoryPreset(dump: current), includingDefaults: false)
            else {
                throw PresetOperationError("活动预设与目标槽位不一致。")
            }
        }
        status = "硬件 → 软件：读取 P\(target) 的旋钮值…"
        let expected = Set(value.map.entries.filter { $0.control.isContinuous }.map(\.midi))
        let snapshot: [MIDIVoiceMessage]
        if let compoundSnapshot { snapshot = compoundSnapshot }
        else { snapshot = try await withDisplayTransfer { try await midi.readSnapshot(expected: expected) } }
        try check()
        status = "硬件 → 软件：确认活动预设…"
        let names = try await withDisplayTransfer { try await midi.readPresetNames() }
        try check()
        guard (observedCandidates == nil || names.candidates == observedCandidates),
              names.memory.count == 32, (names.temporaryName ?? "") == value.name,
              names.memory[target - 1].trimmingCharacters(in: .whitespaces) == value.name
        else {
            if case .hardware = request { return false }
            throw PresetOperationError("活动预设与目标槽位不一致。")
        }
        try session.adoptHardwareSnapshot(
            snapshot,
            installing: value.map,
            refreshButtonLEDs: false,
            observeControlsOnly: target == 1
        )
        if let current {
            let unique = (observedCandidates?.count ?? 0) > 1
            try preset.didActivateSlot(target, dump: current, names: names, route: route, uniquenessProven: unique)
        } else {
            let definition = Data(value.definitionFrames(device: device).joined())
            try preset.didSwitchUsingVerifiedSlot(target, definition: definition, names: names, route: route)
        }
        noteVerification(target, value: value, device: device)
        presentation.notice = ConsoleNotice(level: .info, message: "硬件 → 软件：已跟随 P\(target) 并读入旋钮值。")
        if case .software = request { isPresented = false }
        return true
    }
}
