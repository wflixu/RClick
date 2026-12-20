# RClick CI/CD 与自动更新改进方案

## 背景

RClick 决定放弃 App Store 发布，转为纯开源项目。需要两个关键基础设施：
1. **GitHub CI/CD**：PR 时自动构建测试，推送 tag 时自动签名、公证、发布
2. **自动更新改进**：现有更新器功能基础，参考 capcap 项目的成熟实现进行增强

### 参考项目
- **iMonet** (`/Users/lixu/code/iMonet`)：完整的签名+公证+DMG 发布流程（已禁用自动触发，仅 workflow_dispatch）
- **capcap** (`/Users/lixu/repos/capcap-main`)：成熟的自定义更新器（状态机、SHA-256 校验、ditto 解压、分离交换脚本）

---

## 现行 CI/CD

### PR 构建与测试

[PR 工作流](../.github/workflows/pr-build.yml)在面向 `main` 或 `dev` 的 PR 上运行。用 `RClick` scheme 无签名构建 Debug 版，运行 `RClickTests`，并检查 Sparkle 框架、安装服务和 feed 配置。

### GitHub 发布

[发布工作流](../.github/workflows/release.yml)由 `v*` tag 触发。从 tag 取版本号，用 UTC 时间生成构建号。PR 和发布构建均面向 Apple Silicon，最低版本为 macOS 15.6。

工作流构建、签名并公证应用和 DMG，将 DMG、应用 ZIP、ZIP 的 SHA-256 校验文件和签名的 `appcast.xml` 上传到草稿。资产齐全后公开为预发布版。未发布的草稿可以重试，发布步骤遇到已公开的 Release 时会停止。

### 签名与公证配置

| GitHub Actions secret | 用途 |
|---|---|
| `MACOS_CERT_P12`、`MACOS_CERT_PASSWORD` | Developer ID Application 证书的 Base64 导出及其密码 |
| `MACOS_APP_PROVISIONING_PROFILE`、`MACOS_EXTENSION_PROVISIONING_PROFILE` | 主应用与 Finder 扩展各自的 profile，使用 Base64 导出 |
| `APPLE_TEAM_ID` | Apple Developer Team ID |
| `NOTARY_KEY_ID`、`NOTARY_ISSUER_ID`、`NOTARY_PRIVATE_KEY` | Apple 公证 API 的 Key ID、Issuer ID 和 `.p8` 私钥内容 |
| `SPARKLE_PRIVATE_KEY` | 与 `RClick/Info.plist` 中 `SUPublicEDKey` 配对的签名私钥 |

主应用和 Finder 扩展的 profile 都须授权 `group.cn.wflixu.RClick`。

Sparkle 签名顺序、稳定更新源和首次升级验收见[应用更新与主实例交接](app-update-installation.md)。
