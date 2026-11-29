# CI coverage

The regular `checks`, `delivery`, and `gui` jobs run independently on Apple Silicon (`macos-26`). They run native and Python regressions, provider delivery acceptance, and GUI startup and MCP integration, respectively. The regular workflow enforces the 300-second whole-run budget. The release workflow also uses Apple Silicon (`macos-26`) and verifies both slices of the universal packages. [Local commands for the portable targets](linux-portable-targets.md) remain available.

The [push workflow](../../.github/workflows/ci.yml) defines the jobs and their checks. The [release workflow](../../.github/workflows/release.yml) defines package verification.
