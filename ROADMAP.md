# BCR Console 路线图

本页维护 R1–R8 的目标与验收标准。现场复验和待决事项见 [TODO](TODO.md)，下一步执行顺序见[工作计划](PLAN.md)。

## 目标与优先级

| 阶段 | 优先级 | 目标 |
|---|---|---|
| R1 实机闭环验证 | P0 | 新模型在真实 BCR2000 上可学习、可回写、行为写入文档 |
| R2 同步可靠性 | P0 | 高频操作、断线重连、长时间运行下软件与硬件不分叉 |
| R8 MCP 控制接口 | 软件已完成 | App 开放本机 MCP 端口，外部 Agent 可直接读取和修改参数 |
| R3 精度与编码器模式 | 软件已完成，待实机 | 机械臂关节可精调：相对模式、14-bit、加速度 |
| R4 功能系统 | 软件已完成 | 每个控件可配置更丰富的功能：步进、页面/层、宏、配置导入导出 |
| R5 外部系统适配 | 软件已完成，待实机 | 参数双向连接机械臂或仿真（OSC / WebSocket / ROS 2），带安全门 |
| R6 Agent / Codex | 软件已完成 | 已有显式Codex适配，默认Mock；后续为实机审批/LED验收 |
| R7 发布 | P2 | 公证发布、macOS 14 真机安装验收 |

R1、R2 是真机推广的验收门槛；非硬件实现与离线回归可以先完成。
R8 已作为每轮验收的自动化入口。R3、R4、R5 的实现共用 R2 会话/效果管线，真机结论仍按 R1 分开记录。
R5 的安全门同时约束硬件、滑块和 MCP 三种来源的写入。

非硬件功能与本轮审查修复已完成，详见 docs/console/codex-backend.md、docs/interfaces/mcp-server.md 与 docs/interfaces/websocket-and-rosbridge-output.md。
当前执行顺序：R1 实机验证（HW0–HW6）→ 按实测修正 Mock/引擎 → 校准实体反馈速率与策略 →
真实执行端独立停机评审。正式分发按当前决定暂停，恢复后再做发布验收。

---

## R1 实机闭环验证（P0）

Relative／NRPN 和非当前组灯环的验收样本见 [BCR2000 预设开发与兼容性](docs/hardware/preset-development.md)。

1. 在实体模式下逐区学习全部 108 个控件，记录当前 Preset 的实际消息（CC / Note、通道）。
2. 测量并记录 BCR2000 在 U-1 下的行为：
   - 收到反馈后是否回显（决定 `echoWindow` 是否保留 180 ms）；
   - 按键在 toggle / momentary 设置下的发送值与本地 LED 行为；
   - 编码器在非当前组时收到反馈，切回该组后是否显示新值；
   - LED 环显示模式（fill / pan 等）对 7-bit 值的呈现；
   - Relative 1/2 的方向、中性码、消息幅度/加速度、回显与绝对 LED 反馈；
   - NRPN CC99/98/6/38 的实际顺序、选择器保留、14-bit 回写及非当前组状态。
3. 发现与 `MockBCR2000` 不一致的行为时，**先改 Mock 并加测试**，再改引擎。
4. 结论写入 `docs/console/control-mapping-and-feedback.md`。
5. 验证 CoreMIDI 回调到达顺序：启动、USB 断开/重连时连接快照与输入批次的先后，
   确认主线程接收顺序、快照回写及旧输入处理；记录 `OSStatus -304` 是否复现（条件见 TODO）。

验收：真机上 P1-1…P1-8 与参数滑块双向同步无跳变；B 行 Agent LED 随状态变化；
断开 USB 再插回后，GUI 再次确认同步方向，按所选方向恢复。

## R2 同步可靠性（P0）

1. [x] **可测试的会话层（WP1，含审查修正）**：`SurfaceDevice` 统一设备边界，
   `SurfaceSession` 承担效果管线、路由、连接回写、学习与日志；CoreMIDI / Mock 适配器接入，
   假设备整合测试覆盖，无需真机。
2. **反馈调度**：同一控件在一帧内只发最后一个值（合并），全局限速；拖动滑块时不刷屏。
3. **UI 刷新合并**：MIDI 输入批量进入引擎，`@Published` 每帧最多发布一次。
4. **重连策略**：清除断线期间的旧输入与待发反馈；GUI 按用户确认的同步方向恢复。
5. 30 分钟 soak：随机输入 + 随机软件修改，最终 Mock 值与引擎值一致。

验收：soak 测试无分叉；连续拖动 10 秒 CPU 占用稳定；所有丢弃的反馈在 UI 可见。

## R8 MCP 控制接口（P1）

目标：后续 Agent 不通过界面，直接用 MCP 工具操控软件，实现参数读写；效果与人在面板上操作一致。

1. [x] **嵌入式服务**：App 内置 MCP 服务（Streamable HTTP，`POST /mcp`），只绑定 `127.0.0.1`。
   默认关闭，在 UI 中开启；端口固定可配置，被占用时明确报错。
2. [x] **统一写入路径**：MCP 写入与滑块写入一样经过 `SurfaceSession`，同步回写 Mock / 实体 LED。
   监视器中标注来源 `AGENT`；R5 的安全门对 MCP 写入同样生效。
3. [x] **安全**：
   - Bearer token 存放在 Keychain；校验 `Origin`；
   - 权限分级（只读 / 参数写入 / 配置写入）；
   - 参数级 `agentWritable` 开关（`arm.enabled` 等安全相关参数默认不可写）；
   - 写入限速；每次调用有记录，可一键停止服务。
4. [x] **首批工具**：`get_status`、`list_parameters`、`get_parameter`、`set_parameter`、
   `set_parameters`（原子批量）、`nudge_parameter`、`reset_group`、`list_controls`；
   配置写入权限下另有 `assign_control`、`create_parameter`、`update_parameter`。
   协议与 schema 记录在 `docs/interfaces/mcp-server.md`。
5. [x] **验收工具**：`tools/mcp_smoke.py` 对运行中的 App 做端到端冒烟，之后每轮验收都要执行。
6. [x] **扩展入口**：BCR 参数变化 SSE（快照 + 16 ms 合并的版本化变更）、Agent/设备控制工具及 stdio 桥接。
   新增控制权限默认关闭。SSE 是已公布能力的 BCR 扩展，不冒充标准 resources 订阅或请求级 SSE；
   后两者若有通用客户端需求，再独立规划协议扩展。

已实现并提交未绑定控件学习/停止、配置写权限关闭与程序化凭据管道启动，见 [MCP 文档](docs/interfaces/mcp-server.md)。

验收：使用通用 MCP 客户端或 Python 标准库脚本，写入 arm.j1=90 后滑块和 P1-1 LED 同步；
面板操作可由 get_parameter 读回；保护参数、鉴权、Origin 和停止服务均按规则拒绝。
2026-07-28 主协议与 2025-11-25 标准旧版模式均已在本机 App 验证，详见 docs/interfaces/mcp-server.md。

## R3 精度与编码器模式（P1）

1. [x] WP7：ControlAssignment 支持 absolute、relative1、relative2（Mock；待 R1）。
   相对模式下参数分辨率不受 7-bit 限制，按“每格步长 + 加速度”累加。
2. [x] WP7：14-bit NRPN 显式学习、跨回调组包与完整反馈（Mock；待 R1）：360° 范围可达约 0.02° 分辨率。
3. [x] WP5：每个参数可设置正数步长吸附，输入与软件修改一致，LED 投影往返稳定。
4. [x] Mock 支持全部模式，覆盖全部 16384 个 NRPN 位置、交错/不完整消息、迁移与原生 UI。

验收：相对模式下 J1 可以 0.5° 精调，LED 环仍反映绝对位置。

## R4 功能系统（P1）

1. [x] 功能类型均有聚焦测试：WP5 步进/指定/循环，以及整套分配页面切换与有界宏：
   - 参数步进（按一下 ±步长）、设为指定值、在多个预设值之间循环；
   - 页面：互斥整套分配（不是叠加层），值共享，切换后整体回写 LED；当前页是会话状态，不写盘、不导出；
   - 宏：一次按下顺序执行最多 64 个参数操作，不执行脚本或递归宏。
2. [x] WP4：配置导入 / 导出与整体校验（JSON，不含实体映射与私密信息），失败保留原文件与当前状态。
   命名配置库也已完成，损坏数据与写入失败有保护。
3. [x] 检查器批量分配：整行顺序绑定参数组，差异预览后确认，过期预览拒绝。

验收：不改代码即可在 UI 中搭出“第二页控制 J1–J6 速度上限”的布局。

## R5 外部系统适配（P1）

1. [x] WP6：定义 `ParameterSink` / `ParameterSource` 适配器边界：参数变化推送给外部系统，外部系统
   的实际状态（如关节实际角度）回到引擎并驱动 LED 环——这才是真正的“硬件 ↔ 机械臂”双向。
2. [x] OSC（UDP）、WebSocket JSON、ROS 2 rosbridge 共用安全门；ROS 2 使用 rosbridge，不是原生 DDS。
   真正的 URLSession/本机 RFC6455 模拟端覆盖心跳、状态、停止、错误和队列溢出，见 docs/interfaces/websocket-and-rosbridge-output.md。
3. [x] WP6 安全约束（机械臂场景必须满足；对硬件、滑块、MCP 三种写入来源一视同仁）：
   - “使能”为关时不向执行端输出任何运动指令；
   - 软限位、单步最大变化量、速度上限在软件侧执行，不依赖执行端；
   - 适配器断线或心跳超时立即停止输出并在 UI 明确告警；
   - 支持“按住才动”（dead-man）按键作为可选使能方式。
4. [x] 标准库 tools/arm_sim.py 仿真端与原生断线/重启验收；协议见 docs/interfaces/osc-output.md。

验收：仿真接收端看到的关节值与 UI 一致；断开连接 ≤ 500 ms 内 UI 告警并停止输出。

## R6 Agent / Codex（P2）

[x] `codex app-server` 已接入 App，默认 Mock、明确连接 Codex；配置非敏感设置可持久化，任务不保存。
集成/异常/审批/Stop All/独立槽位中断/重连回归以及 30 分钟离线 JSONL soak 已完成，见 docs/console/codex-backend.md。
实体 Agent 按键在等待真实审批时只通知到 Agent 页查看；界面审批需具体详情已呈现。
Agent 继续作为 `agentPrimaryAction` 控件功能，所有状态 LED 走同一反馈管线。

## R7 发布（P2）

远端 CI 发布、Developer ID 公证、macOS 14 真机安装验收，流程见 `docs/release/macos-packaging.md`。

## 开放问题

- BCR2000 的组切换按钮是否能通过 SysEx 获知当前组？（影响实体模式的面板自动跟随）
- 是否用 BCL / SysEx 直接给 BCR 写入预设，以替代逐个学习？需评估对用户现有预设的风险。
- 机械臂目标平台（真实型号 / ROS 版本）确定后再细化 R5 的消息格式。
- R8：参数SSE与stdio桥接已经实现；标准resources订阅/请求级SSE仅在通用客户端有明确需求时另行评估。

R7 发布补充：tag 正式签署/公证与 DriverKit 配套工具管线已准备；
Apple 正式授权、CI 凭证与未注册机器的完整安装验收仍是前置条件。
见 [发布准备](docs/release/tagged-releases.md)。

当前发布选择：自用阶段不申请正式 DriverKit 授权；普通/tag CI 固定无需凭证的 ad-hoc 主程序构建。
包含 USB 修复的完整版仍需 Apple 签署，作为以后显式启用的工作，见 README。

Codex 进程管理已补基础生命週期回归：未启动及启动失败后的读取返回 EOF，失败后可重试；
标准输入输出、重复启动拒绝、停止释放等待读取与重新启动均有测试。App 默认 Mock，可明确连接 Codex；完整非硬件验收见对应开发文档。

2026-11-11 非硬件开发补充：Codex 子进程保留原始 JSONL，日志单独脱敏；跨读取 UTF-8、
队列溢出、退出/退避/强制停止和真实子进程 RPC 异常路径有回归。重复审批不能延长过期窗口，
中断后迟到的完成事件不覆盖状态。设置页增加命名配置库；MCP 增加本机 stdio 桥接。
Codex UI、参数 SSE、页面/宏、WebSocket 与 ROS 2 rosbridge 已完成非硬件实现与回归；验收记录见相关文档。

## 2026-11-12：公开软件 Surface 模拟

新增可选 `surface_control_*` 1.0 合同、稳定 Mock profile、CAS 输入与独立显示反馈。
显式 `--simulation-profile` 提供普通演练参数；输入/反馈/reset 权限默认关闭，不能绕过参数保护或注入 hardware。
通用 Python SDK 与可选 Pipe taskless 平台闭环示例随自包含交付件提供；既有 Provider1.0 与实体资格状态保持。
接入与边界见 [Surface 模拟合同](docs/provider/surface-simulation.md)。
