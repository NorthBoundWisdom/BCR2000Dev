import AppKit
import BCRFoundation
import BCRSurfaceDomain
import SwiftUI
import UniformTypeIdentifiers

struct PresetBankSheet: View {
    @ObservedObject var model: ConsoleViewModel
    private var bank: ConsolePresetBank { model.presetBank }
    @State private var selected = 1
    @State private var copySource = 1
    @State private var pending: WriteRequest?

    private struct WriteRequest {
        let target: Int
        let source: String
        let generation: UInt64
        let action: ConsolePresetBank.Action
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(L10n.text("预设管理")).font(.title2.bold())
                Spacer()
                Button(L10n.text("关闭")) { bank.close() }.disabled(bank.busy)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("preset.bank.close")
            }
            Text(L10n.text("P1 是只读基准。空槽位表示软件尚未学习，实机可能已有预设。"))
                .foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 6) {
                ForEach(1 ... 32, id: \.self) { slot in
                    Button {
                        selected = slot
                    } label: {
                        HStack {
                            Text("P\(slot)").monospacedDigit().bold()
                            if slot == 1 { Image(systemName: "lock.fill").font(.caption) }
                            Spacer(minLength: 2)
                            Text(bank.slots[slot].map { $0.name.isEmpty ? L10n.text("未命名") : $0.name } ?? L10n
                                .text("未学习")).font(.caption).lineLimit(1)
                        }
                        .padding(6)
                        .frame(maxWidth: .infinity)
                        .background(selected == slot ? Color.accentColor.opacity(0.28) : Color.secondary.opacity(0.10),
                                    in: RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("preset.bank.slot.\(slot)")
                    .accessibilityAddTraits(selected == slot ? .isSelected : [])
                }
            }
            .disabled(bank.busy || pending != nil)
            Divider()
            if let request = pending {
                VStack(alignment: .leading, spacing: 8) {
                    Label(L10n.text("覆盖实机预设？"), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                    Text(L10n.text("将用 \(request.source) 替换实机 P\(request.target) 的永久内容并切换到该槽。当前临时修改会丢失。"))
                    HStack {
                        Button(L10n.text("取消")) { pending = nil }
                            .accessibilityIdentifier("preset.bank.cancel")
                        Button(L10n.text("覆盖并进入"), role: .destructive) {
                            pending = nil
                            guard bank.session.connectionGeneration == request.generation else {
                                bank.show(PresetOperationError("设备连接已改变，请重新选择。")); return
                            }
                            bank.perform(request.action)
                        }.accessibilityIdentifier("preset.bank.confirm")
                    }
                }
            } else if bank.slots[selected] != nil {
                HStack {
                    Button(L10n.text("进入 P\(selected)")) { bank.enter(selected) }
                        .buttonStyle(.borderedProminent).disabled(!bank.available || bank.busy)
                        .accessibilityIdentifier("preset.bank.enter")
                    if selected != 1 {
                        Button(L10n.text("重新读取实机定义")) { bank.perform(.learn(selected)) }
                            .disabled(!bank.available || bank.busy)
                            .accessibilityIdentifier("preset.bank.refresh")
                        Button(L10n.text("导入预设文件…")) { importFile() }
                            .disabled(!bank.available || bank.busy)
                            .accessibilityIdentifier("preset.bank.replaceFromFile")
                    }
                    Button(L10n.text("导出预设文件…")) { exportFile(selected) }.disabled(bank.busy)
                        .accessibilityIdentifier("preset.bank.export")
                }
            } else {
                HStack {
                    Button(L10n.text("读取并学习 P\(selected)")) { bank.perform(.learn(selected)) }
                        .accessibilityIdentifier("preset.bank.learn")
                    Button(L10n.text("导出实机预设…")) { exportFile(selected) }
                        .accessibilityIdentifier("preset.bank.exportDevice")
                    if selected != 1 {
                        if !bank.slots.isEmpty {
                            Picker(L10n.text("复制来源"), selection: $copySource) {
                                ForEach(bank.slots.keys.sorted(), id: \.self) { n in
                                    Text("P\(n)  \(bank.slots[n]?.name ?? "")").tag(n)
                                }
                            }.frame(maxWidth: 200).accessibilityIdentifier("preset.bank.source")
                            Button(L10n.text("复制到 P\(selected)…")) {
                                propose(.copy(source: copySource, target: selected), source: "P\(copySource)")
                            }
                            .disabled(bank.slots[copySource] == nil)
                            .accessibilityIdentifier("preset.bank.copy")
                        }
                        Button(L10n.text("导入预设文件…")) { importFile() }.accessibilityIdentifier("preset.bank.import")
                    }
                }
                .disabled(!bank.available || bank.busy)
            }
            if let status = bank.status {
                Text(L10n.text(status)).font(.callout).textSelection(.enabled)
            } else if !bank.available {
                Text(L10n.text("设备操作需要连接 BCR2000，并结束学习、输出或其他预设操作。")).foregroundStyle(.secondary)
            }
        }
        .padding(20).frame(width: 720)
        .interactiveDismissDisabled(bank.busy)
        .onAppear {
            selected = bank.presentation.display.preset ?? 1
            copySource = bank.slots.keys.min() ?? 1
        }
        .onChange(of: bank.busy) { _, busy in if busy { pending = nil } }
        .onChange(of: model.display.preset) { _, number in if let number { selected = number } }
        .onChange(of: bank.slots.keys.sorted()) { _, keys in
            if !keys.contains(copySource) { copySource = keys.first ?? 1 }
        }
    }

    private func propose(_ action: ConsolePresetBank.Action, source: String) {
        pending = WriteRequest(target: selected, source: source, generation: bank.session.connectionGeneration,
                               action: action)
    }

    private func exportFile(_ slot: Int) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "syx") ?? .data]
        panel.nameFieldStringValue = "BCR2000-P\(slot).syx"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if bank.slots[slot] == nil {
            bank.perform(.exportDevice(slot, url))
        } else {
            do { try bank.export(slot, to: url) } catch { bank.show(error) }
        }
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "syx") ?? .data]
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { propose(.load(try bank.readImport(url), target: selected), source: url.lastPathComponent) }
        catch { bank.show(error) }
    }
}
