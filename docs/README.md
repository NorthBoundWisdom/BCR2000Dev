# BCR Agent Console 文档目录

首次运行从[快速开始](../README.zh-CN.md#快速开始)进入。连接实物后，先确认输入／输出端点和实机预设，再核对已学习的 MIDI 映射。[实机连接步骤](../README.zh-CN.md#连接实体-bcr2000)

## 控制台、预设与实机

| 我要做什么 | 从这里开始 |
| --- | --- |
| 辨认单点、双点、条形或居中灯环 | [旋钮灯环模式与上下排限制](hardware/LED_RING_MODES.md) |
| 学习控件、配置反馈、切换软件页 | [控制映射与反馈](CONTROL_MAP.md) · [预设开发与离线检查](hardware/BCR_PRESET_DEVELOPMENT.md) |
| 排查 MIDI 输入正常但灯不动 | [MIDI 诊断](hardware/MIDI_DIAGNOSTICS.md) · [macOS USB 与 DriverKit](DRIVERKIT_USB_PROOF.md) · [远程 Mac 测试准备](MAC_REMOTE_TEST_PLAN.md) |
| 复核真机连接和控件 | [实机验收范围](HARDWARE_VALIDATION.md) · [连接实测清单](../HARDWARE_CONNECT_TEST.md) |
| 接入 Codex、查看输入记录 | [Codex 后端](CODEX.md) · [录制文件格式](CAPTURE_FORMAT.md) |

## Provider、接口与模拟

| 任务 | 文档 |
| --- | --- |
| 接入本机 Provider | [快速开始](PROVIDER_QUICKSTART.md) · [API 1.0](PROVIDER_API.md) · [协议 Schema](../Schemas/Provider/1.0/provider.schema.json) · [工具兼容性](PROVIDER_TOOL_COMPATIBILITY.md) |
| 调用 MCP、配置权限 | [通用 MCP](MCP.md) · [共享远程工具](SHARED_REMOTE_TOOLS.md) · [操作与显示客户端](SURFACE_CLIENTS.md) |
| 启动模拟链路与虚拟控制台 | [启动步骤](SURFACE_CHAIN_STARTUP.md) · [Surface 模拟](SURFACE_SIMULATION.md) · [GUI 虚拟控制台](GUI_VIRTUAL_SURFACE.md) · [进程内虚拟排练](OWNED_VIRTUAL_REHEARSAL.md) |
| 连接参数输出 | [OSC](OSC.md) · [WebSocket 与 ROS 2](NETWORK_OUTPUT.md) · [控制器写入边界](controller-write-boundaries.md) |
| 准备 Provider 现场验收 | [硬件候选档案](HARDWARE_CANDIDATES.md) · [角色就绪检查](HARDWARE_ROLE_READINESS.md) · [四角色在场步骤](F_CANDIDATE_ATTENDED.md) · [Pipe 接线交接](F_PIPE_HANDOFF.md) |
| 评估状态面板显示速率 | [软件显示预算](STATUS_PANEL_BUDGET.md) · [实机测量步骤](H_STATUS_PANEL_ATTENDED.md) |

## 架构、测试与交付

| 任务 | 文档 |
| --- | --- |
| 理解模块归属 | [原生 Swift 选型](adr/001-native-swift-mvp.md) · [领域边界](adr/0001-provider-domain-boundaries.md) · [共享插件](SHARED_PLUGINS.md) · [ControlSurfaceKit](CONTROL_SURFACE_KIT.md) · [GUI 状态与设备事务](testing/console-ownership.md) |
| 运行回归和界面验收 | [开发规范与测试命令](../CONTRIBUTING.md) · [CI 作业](testing/ci-layers.md) · [Linux 可移植测试](testing/linux-targets.md) · [控制器场景回归](testing/controller-regression.md) · [原生 UI 验收](UI_ACCEPTANCE.md) · [无障碍标识](UI_IDENTIFIERS.md) |
| 构建、签名与发布 | [打包指南](PACKAGING.md) · [Tag 发布](TAG_RELEASE_SETUP.md) · [DriverKit 分发申请模板](DRIVERKIT_DISTRIBUTION_REQUEST.md) |
| 查找计划与待办 | [路线图](../ROADMAP.md) · [项目待办](../TODO.md) · [领域接口待办](../TODO_DOMAIN_INTERFACES.md) · [阶段计划](../PLAN.md) |

## 维护约定

同一主题维护一个主入口，其他页面链接到对应章节。协议页描述合同，操作页写可执行步骤，实机结论注明设备、预设和验证范围。交付脚本引用的文档名和生成表随包使用，调整路径时一并验证打包入口。

已结束的交接与历史报告通过 Git 查找。例如，在仓库根目录用 `git log --all -- docs/OFFLINE_ACCEPTANCE.md` 查修订，或用 `git show b403624:docs/OFFLINE_ACCEPTANCE.md` 阅读整理前的版本。
