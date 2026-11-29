# BCR Agent Console 文档目录

首次运行从[快速开始](../README.zh-CN.md#快速开始)进入。连接实物后，先确认输入／输出端点和实机预设，再核对已学习的 MIDI 映射。[实机连接步骤](../README.zh-CN.md#连接实体-bcr2000)

## 控制台、预设与实机

| 我要做什么 | 从这里开始 |
| --- | --- |
| 查面板接线、工作模式和预设复制步骤 | [BCF2000 / BCR2000 英文用户手册](hardware/manual/BCF2000_BCR2000_M_EN.md) · [复制与存储预设](hardware/manual/BCF2000_BCR2000_M_EN.md#422-copy--store-presets) |
| 辨认单点、双点、条形或居中灯环 | [旋钮灯环模式与上下排限制](hardware/led-ring-modes.md) |
| 学习控件、配置反馈、切换软件页 | [控制映射与反馈](console/control-mapping-and-feedback.md) · [预设开发与离线检查](hardware/preset-development.md) |
| 排查 MIDI 输入正常但灯不动 | [MIDI 诊断](hardware/midi-diagnostics.md) · [macOS USB 与 DriverKit](hardware/macos-driverkit-usb.md) · [远程 Mac 测试准备](hardware/remote-mac-testing.md) |
| 复核真机连接和控件 | [实机验收范围](hardware/hardware-validation.md) · [连接实测清单](../TODO.md#连接复验步骤) |
| 接入 Codex、查看输入记录 | [Codex 后端](console/codex-backend.md) · [录制文件格式](console/midi-capture-format.md) |

## Provider、接口与模拟

| 任务 | 文档 |
| --- | --- |
| 接入本机 Provider | [快速开始](provider/quick-start.md) · [API 1.0](provider/api-v1.md) · [协议 Schema](../Schemas/Provider/1.0/provider.schema.json) · [工具兼容性](provider/tool-compatibility.md) · [工具清单 JSON](provider/tool-compatibility.json) |
| 调用 MCP、配置权限 | [通用 MCP](interfaces/mcp-server.md) · [共享远程工具](interfaces/shared-mcp-tools.md) · [操作与显示客户端](provider/operator-and-display-clients.md) |
| 启动模拟链路与虚拟控制台 | [启动步骤](provider/simulation-chain-startup.md) · [Surface 模拟](provider/surface-simulation.md) · [GUI 虚拟控制台](provider/gui-virtual-surface.md) · [进程内虚拟排练](provider/process-owned-midi-rehearsal.md) |
| 连接参数输出 | [OSC](interfaces/osc-output.md) · [WebSocket 与 ROS 2](interfaces/websocket-and-rosbridge-output.md) · [控制器写入边界](architecture/controller-write-boundaries.md) |
| 准备 Provider 现场验收 | [硬件候选档案](provider/hardware-candidate-profiles.md) · [角色就绪检查](provider/hardware-role-readiness.md) · [四角色在场步骤](provider/four-role-hardware-checklist.md) · [Pipe 接线交接](provider/pipe-integration-guide.md) |
| 评估状态面板显示速率 | [软件显示预算](provider/status-panel-display-budget.md) · [测量数据 JSON](provider/status-panel-budget-evidence.json) · [实机测量步骤](provider/status-panel-hardware-checklist.md) |

## 架构、测试与交付

| 任务 | 文档 |
| --- | --- |
| 理解模块归属 | [Provider 服务边界](provider/api-v1.md#服务边界) · [共享插件](architecture/shared-plugins.md) · [ControlSurfaceKit](architecture/control-surface-kit.md) · [GUI 状态与设备事务](architecture/console-state-ownership.md) |
| 运行回归和界面验收 | [开发规范与测试命令](../CONTRIBUTING.md) · [CI 作业](testing/ci-coverage.md) · [Linux 可移植测试](testing/linux-portable-targets.md) · [控制器场景回归](testing/controller-regression.md) · [原生 UI 验收](testing/console-ui-acceptance.md) · [无障碍标识](console/accessibility-identifiers.md) |
| 构建、签名与发布 | [打包指南](release/macos-packaging.md) · [Tag 发布](release/tagged-releases.md) · [DriverKit 分发申请模板](release/driverkit-entitlement-request.md) |
| 查找计划与待办 | [路线图](../ROADMAP.md) · [项目待办与实机验收](../TODO.md) · [阶段计划](../PLAN.md) |

## 维护约定

自有文档按主题归入 `console/`、`hardware/`、`interfaces/`、`provider/`、`architecture/`、`testing/` 或 `release/`，文件名使用小写英文单词和连字符。架构约束随负责该主题的指南维护。控制台截图放在 `assets/screenshots/`；厂商手册及配图在 `hardware/manual/` 保留原名。

同一主题维护一个主入口，其他页面链接到对应章节。协议页描述合同，操作页写可执行步骤，实机结论注明设备、预设和验证范围。Provider 文档在仓库中使用上述命名，交付包继续提供既有的文件名。例如，`provider/quick-start.md` 在包内是 `README.md`。可从[打包脚本](../configs/package_provider.py)核对两套路径。

已结束的交接与历史报告通过 Git 查找。例如，在仓库根目录用 `git log --all -- docs/OFFLINE_ACCEPTANCE.md` 查修订，或用 `git show b403624:docs/OFFLINE_ACCEPTANCE.md` 阅读整理前的版本。
