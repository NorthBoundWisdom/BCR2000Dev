# BCR2000 预设开发与兼容性

每个旋钮可以单独设置灯环。顶部编码器组与下方三排支持的图案不同，选型和零值行为见[旋钮灯环模式](led-ring-modes.md)。

## P1 的仓库基准

这台 BCR2000 的只读 P1 为 `Reason Redrum 1`。仓库保留两份可逐行比较的文件：

| 文件 | 用途 |
| --- | --- |
| [hardware-map.json](../../presets/p1-golden/hardware-map.json) | v7 学习映射。56 个旋钮位置和 52 个按键各对应一个 MIDI 地址；旋钮记录灯环模式，按键记录按压方式和仅显示标记。通道按 0–15 编号。 |
| [preset.bcl](../../presets/p1-golden/preset.bcl) | 从已登记的 P1 存储槽档案解出的 BCL 文本，保留预设名、四个编码器组、控件定义和默认值。BCL 通道按 1–16 编号。可用下文的 `--inspect-preset` 命令检查。 |

P1 的 52 个按键均为仅显示，其中 34 个为按下／松开（`momentary`），18 个为计数脉冲（`pulse`）。这份基准取自预设管理器的 P1 档案；运行时的 `hardware-map.json` 会随活动槽或临时对齐而变化。换机时可用这两份文件对照实机读回结果，应用仍从所连接的设备登记槽位。预设管理器的导入／导出文件格式为单预设 `.syx`。

## 预设管理

面板标题的“预设管理”列出 P1–P32。未学习表示软件没有该槽位的档案；硬件里的同号槽可能已有内容。P1 是只读基准。首次选择 P1，点击“读取并学习 P1”，软件会从实机的 **1 号存储槽**读取控件定义，无需手工切到 P1。

进入已确认的实体 P1 后，面板只显示物理控件编号、已学习的 MIDI 地址和原始输入值。旋钮、按钮与检查器都使用信号观察模式；P1 输入不触发 Agent、宏、复位或工作参数更新。回到 P2 等工作槽，原功能名称与分配恢复显示。

1. 选择目标空槽（例如 P2），在“复制来源”选 P1，点击“复制到 P2…”。
2. 确认页会显示来源和目标。取消可返回选择页；“覆盖并进入”才会切换并写入实机。未保存的临时修改会丢失，覆盖没有强制备份步骤。要留存原 P2，可先在未学习的 P2 上点“导出实机预设…”并选择路径。
3. 软件先调出目标槽，核对当前工作副本，再传输定义、写入目标存储槽、读回、重新调出并核对活动预设和旋钮快照。全部成功后关闭选择页，面板进入对应实体预设。复制沿用控件地址和灯环模式；目标名称以槽号开头（如 `P02`），便于区分。P2–P32 的参数与功能分配来自当前工作配置。
4. 已学习的槽可直接“进入”或导出档案。工作槽的硬件定义被外部修改后，可用“重新读取实机定义”更新软件档案。档案保存在应用支持目录的 `preset-slots/`，重启后可用。已确认写入但快照失败时，软件保持 Mock；再次选择该槽并点击“进入”可重试。

“导入预设文件…”读取所选路径的单预设 SysEx（`.syx`），经同一覆盖确认写入选中的 P2–P32，也可将已导出的文件导回已学习的工作槽。学习和激活支持四组 BCR2000 预设及地址唯一、范围 0–127 的普通绝对 CC 旋钮；支持的 CC/Note 按键按实际定义识别，新增按钮默认仅显示。带自定义发送、整库、多段或内含设备管理命令的文件会被拒绝。只读导出未学习的实机槽可保留原始定义。离线时可导出已有软件档案。

### 日常切换与同步方向

在实体模式按设备 PRESET 方向键即可切换。控制台空闲时约每秒查询一次临时预设名；发现变化后只读确认槽号和旋钮值，期间暂停旧映射。软件面板的 PRESET ◀ / ▶ 可直接调出相邻的已学习槽位。软件主动选槽只发送 recall；传输临时定义和写入永久槽属于管理器的覆盖操作。

进度提示标明“软件 → 硬件”或“硬件 → 软件”，并区分选槽、传输定义、存储与读回。同一连接内，已核验且与当前映射一致的槽位可复用定义；重连、编辑或映射改变后重新核验。若外部编辑了设备存储槽，请在管理器显式重新读取工作槽定义。多个存储槽同名时，先核对各候选的实机存储定义。如果旋钮快照中实际出现了其他同名槽都不能发出的 CC，即可识别对应槽位并直接采用同一快照。首次读取候选、候选有自定义输出或未观察到可区分的 CC 时，可能仍需比对整份定义；名称不变的静默切换不能单靠轮询区分。

## 检查第三方预设

```sh
swift run --build-path build/swiftpm BCRProfileTool --inspect-preset /path/to/preset.bcl
swift run --build-path build/swiftpm BCRProfileTool --inspect-preset /path/to/preset.syx
```

工具也接受文本 `.bcr` 和 `.txt`。它读取本地文件，将 BCR2000 `$rev R1` 预设清单输出为 JSON。报告包含每个预设的编码器组数、CC／Note／NRPN 地址、已识别模式和数据位宽、`.minmax`、自定义发送所在行，以及同一预设内的重复地址。命令列表单独标出 `$store`、`$recall` 和 `$global`。行号从 1 开始，文本按文件行号，SysEx 按传输行号。预设名、自定义输出载荷和源文件内容不进入报告。

整库 SysEx 回读的 14 位传输索引在 16,383 之后回到 0。预检用 `sysExIndexWrapLines` 标出回绕的文件行，报告中的其他行号继续递增。固件将收到的索引 0 当作新传输的开始，因此设备回读的回绕文件应保留为离线档案。 [B-Control MIDI Implementation §7.2](https://mountainutilities.eu/system/files/download/BC-MIDI-Implementation-1.2.9.pdf)

`$store` 会覆盖指定的设备存储槽。重复的 `.easypar` 地址也可能是预设作者有意设置的同步关系。工具仅提供离线清单，设备映射仍须通过 Quick Learn 或当前临时预设与设备快照核对。批量旋钮学习目前以四组、56 个身份唯一的普通绝对 CC 为边界。 [B-Control MIDI Implementation §§14.9、19](https://mountainutilities.eu/system/files/download/BC-MIDI-Implementation-1.2.9.pdf)

遇到设备拒绝或超时，预设对齐和恢复会显示传输行号、BCL 命令及此前已确认的行数。设备拒绝还显示原始错误码和已知含义。设备 ACK 是该行的传输证据，整次操作以完整回读为准。 [BCR2000_Master](https://github.com/christofmuc/BCR2000_Master) · [B-Control MIDI Implementation §21](https://mountainutilities.eu/system/files/download/BC-MIDI-Implementation-1.2.9.pdf)

## 旋钮回写时序诊断

将设备的只读全局设置回读（Request Global Setup，`0x41`）保存为本地 BCL 或 SysEx 后，用同一个 `--inspect-preset` 命令检查。报告的 `globalTimingSettings` 逐行列出 `.deadtime` 和 `.txinterval` 的毫秒声明值，并标示数值是否有效。缺少声明的设置在报告中留空。实际配置以设备回读为准。 [B-Control MIDI Implementation §§6.1、12.6–12.7](https://mountainutilities.eu/system/files/download/BC-MIDI-Implementation-1.2.9.pdf)

现场核对同一个已学旋钮的输入时间、App 发送结果和灯环变化。记录转动后立即反馈、停止后超过 `Dead Time` 再反馈的差别。设备端 `Dead Time` 可令旋钮暂时忽略收到的消息，主机发送成功仍须用灯环或快照确认。按键不受这个设备设置影响。 `Transmission Interval` 限制旋钮输入的发送频率，App 的回显过滤处理主机收到的消息。 [darktable 实机说明](https://docs.darktable.org/usermanual/development/en/special-topics/midi-device-support/#behringer-bcr2000--bcf2000) · [B-Control MIDI Implementation §§12.6–12.7](https://mountainutilities.eu/system/files/download/BC-MIDI-Implementation-1.2.9.pdf)

## 编码器验收样本

| 样本 | 核对项目 |
| --- | --- |
| 普通绝对 CC | 下限、中点、上限、快照值及实体灯环 |
| Relative 1／2 | 顺逆方向、慢转步长、快转的多步增量、端点持续转动和绝对 LED 回写 |
| 七位 NRPN `absolute` | CC 99/98 选参数、CC 6 传值。现有 14 位解码路径要求 CC 38 |
| 十四位 NRPN `absolute/14` | CC 99/98/6/38、跨回调分段、交错消息、端值回写 |
| 四个实体编码器组 | 在非当前组回写已学旋钮，切回后分别核对快照及灯环 |

测试使用人工编写的最小规则。JX10 模板提供七位 NRPN 的实例。Matrix-1000 的生成器把参数表、物理布局和序列化分开，并对两种格式做逐字节回归。它的自定义 `.tx`、有符号参数及永久槽位适合检查预检报告。 [JX10 配置](https://github.com/withakay/JX10_BCR2000#setup) · [Matrix-1000 生成器](https://github.com/christofmuc/bcr2000_for_oberheim_matrix1000/blob/master/docs/generator.md) · [B-Control MIDI Implementation §§16.3–16.4](https://mountainutilities.eu/system/files/download/BC-MIDI-Implementation-1.2.9.pdf)

## 软件页、设备状态和固件资料

- Ableton 的八轨窗口可用现有 **页面与宏**实现同类布局。每页让相同的八个已学旋钮控制不同参数，并指定可返回基础页的导航键。切页时核对原页参数值、当前页的 LED 反馈和同一份 Quick Learn 映射。实体顶部编码器组是设备状态，现有 Port 1 实测见[启动数值回读与分组协议核对](hardware-validation.md#编码器组与预设)。 [.egroups 协议 §13.4](https://mountainutilities.eu/system/files/download/BC-MIDI-Implementation-1.2.9.pdf) · [BCR2000plus](https://github.com/widdly/BCR2000plus)
- 对接有订阅期限的 OSC 设备时，在设备适配层续订状态通知，连接建立或状态失效后重新请求全量状态。用进程 epoch、序号和 I/O 接收单调时间核对新鲜度。本地 OSC 回环测试覆盖对端重启、旧 epoch 迟到、重复及倒序状态包，以及从新实际值重新使能。XR18 使用 `/xremote` 续订，是设备自己的协议。 [桥接实现](https://github.com/ClaudioGranatiero/OSC2MidiBridge/blob/master/Osc2MidiBridge.py#L562) · [本地 OSC 协议](../interfaces/osc-output.md)
- 替代固件开发套件记录了启动流程、面板 I/O 及通过 DIN MIDI 使用救援模式的路径。排查 macOS USB 输出时，有同一原厂固件在主机端描述修复前后的测量可比对。 [TheKikGen/BCR2000-dev](https://github.com/TheKikGen/BCR2000-dev) · [原始开发套件](https://willem.engen.nl/projects/bc2000-dev/) · [本地 DriverKit 实测](macos-driverkit-usb.md)
