# Linux 与 macOS 可移植测试

SwiftPM 在 Linux 上编译 Foundation 领域逻辑、Mock、Provider 路由和离线预设工具等目标。SwiftUI、CoreMIDI 和原生网络宿主需要 macOS。macOS 上设置 `BCR_PORTABLE_BUILD=1` 可以单独验证可移植依赖图。目标列表由[清单](../../Package.swift)和[依赖检查](../../configs/check_portable_targets.py)维护。

## 本地验证

```bash
python3 configs/surface_plugins_dependency.py ensure
python3 configs/control_surface_kit_dependency.py ensure
python3 configs/check_portable_targets.py
BCR_PORTABLE_BUILD=1 python3 configs/check_domain_boundaries.py
BCR_PORTABLE_BUILD=1 swift test --build-path build/swiftpm-portable list > build/portable-inventory.txt
BCR_PORTABLE_BUILD=1 swift test --build-path build/swiftpm-portable --skip-build > build/portable-tests.log 2>&1
python3 configs/verify_portable_tests.py --inventory build/portable-inventory.txt --log build/portable-tests.log
```

在 Linux 上可省略 `BCR_PORTABLE_BUILD`。实际 CI 平台见 [CI 配置](ci-coverage.md)。
