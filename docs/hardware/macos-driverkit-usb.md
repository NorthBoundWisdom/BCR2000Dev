# macOS 上的 BCR2000 USB 输出与 DriverKit 复核

部分 Mac 可以接收 BCR2000 输入，但设备对身份查询、快照和灯环写入没有反应。已测设备的 USB OUT 端点报告最大包长 4 字节，系统拒绝该管道。实验性 DriverKit 扩展在主机端覆盖描述并重新枚举后，OUT 包长为 8 字节，恢复了身份回复、快照和灯环回写。这个结论针对已测设备与系统组合。扩展单独开发签署，常规应用包不含该扩展。[实验实现、安装与回退](../../experiments/DriverKitProbe/README.md) · [正式分发申请](../release/driverkit-entitlement-request.md)

## 开发签署与复核

1. 收集当前机器和设备的只读 USB 描述。用 `python3 tools/driverkit_probe.py preflight` 检查开发签署身份、profile 授权与本机 Provisioning UDID。
2. 按实验项目说明为该设备构建 override 变体。检查宿主和 dext 各自的 profile 到期日、bundle identity、设备覆盖、USB 授权及代码签章。
3. 通过系统扩展的正常流程安装和授权。保持 SIP 和启动安全策略，检查重新枚举后的 override 标记、OUT 包长和 MIDI 端点。
4. 选择实际控制面端点，优先 Port 1。只有一个无编号的 `BCR2000` 端点时可使用自动选择。先只读查询身份与完整快照，核对输入丢弃计数。
5. 有人在场并确认写入后，用一个已学绝对 CC 旋钮核对 0、32、64、96、127 五个值。每个值都比较快照和实物灯环，结束后还原初值并回读。拔插后重新核对端点和标记。

需要回退时，通过实验宿主的“移除测试扩展”或 `--deactivate` 停用，再重新枚举设备。更换 Mac、升级系统或续签后应在当前系统复核。[远程 Mac 测试准备](remote-mac-testing.md) · [MIDI 诊断](midi-diagnostics.md)
