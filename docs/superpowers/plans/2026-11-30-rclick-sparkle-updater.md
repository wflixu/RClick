# RClick Sparkle 更新器重构执行计划

> 本文是自包含的设计与执行计划，当前阶段只编写计划。
> 将来入仓路径：`docs/superpowers/plans/2026-11-30-rclick-sparkle-updater.md`。
> 执行时使用 Superpowers 的执行计划流程，按复选框推进；任务中的接口与结果要求构成本次实现依据。

**目标**：让 Sparkle 完整负责检查、下载、验证、安装和重启。RClick 保留关于页入口，以及 Finder 操作只由一个主应用实例执行的业务规则。

**架构**：由现有 `RClick` target 链接并嵌入 Sparkle。主应用先取得实例执行权，再初始化业务、发布宿主身份并启动更新器；Finder 扩展根据宿主身份发送点击和处理回复。

**技术栈**：现有 Swift 6、SwiftUI、AppKit 系统集成、App Sandbox、App Group、Finder Sync、DistributedNotificationCenter；Sparkle **2.10.1**，通过 Xcode Swift Package Manager 接入；现有 GitHub Actions、Developer ID 签名与 Apple 公证流程。

**代码起点**：PR183 当前已审阅的 head 为 `e5962de75c24b81713bbfac1dcb6f90fd5d2c910`，分支为 `Consciencieux/RClick:fix/issue-178-update-check`。从其执行时最新 head 新建 `refactor/sparkle-updater`，原分支和 PR183 保持不动，最终向 `wflixu/RClick:dev` 提交新 PR。

## 现状与范围

PR183 已修复公开 GitHub Releases 查询、失败原因展示、重试与手工下载入口、App Store 路由。它仍调用自写 ZIP 下载、解包、目录授权、替换和重启代码。当前单实例实现按版本、启动时间、PID 选优并每两秒检查一次；主应用之间尚无排他锁，扩展消息也未绑定主实例身份。

当前工程只有 `RClick`、`RClickTests`、`FinderSyncExt` 三个 target，配置仅有 `Debug`、`Release`；源码采用同步目录分组。主包 ID 为 `cn.wflixu.RClick`，扩展 ID 为 `cn.wflixu.RClick.FinderSyncExt`，App Group 为 `group.cn.wflixu.RClick`。现有 GitHub 发布为 ARM64、macOS 15.6+，两个应用组件均开启 sandbox 和 hardened runtime。

本轮完成单一稳定更新通道与全量更新。保留既有 ZIP、SHA-256 和 DMG 发行资产；不增加服务端、增量更新、旧协议适配层或自写安装后备路径。Finder Sync 的正常多进程运行继续保留，排他约束作用于执行文件操作的 RClick 主应用。

## 技术选型

选择 Sparkle 2.10.1 承担原生 macOS 更新流程，GitHub Releases 托管安装包与 appcast。沿用现有 Swift/SwiftUI 架构、标准控制器和发布流程。

## 设计决定

### 分支和 PR 的关系

执行时直接获取上游 PR ref，不依赖本地已有的 remote 命名：

```bash
git fetch https://github.com/wflixu/RClick.git refs/pull/183/head
PR183_START="$(git rev-parse FETCH_HEAD)"
git worktree add -b refactor/sparkle-updater ../RClick-sparkle FETCH_HEAD
```

把实际 `PR183_START` 完整 SHA 记录在本计划的执行记录中，它是后续整理提交的边界。若 PR183 仍未合并，新 PR 指向 `wflixu:dev`，正文说明依赖 #183，当前比较会包含它的提交。#183 合并后获取最新 dev，只移植重构提交：

```bash
git fetch https://github.com/wflixu/RClick.git refs/heads/dev
git rebase --onto FETCH_HEAD "$PR183_START" refactor/sparkle-updater
```

上述命令中的 `PR183_START` 必须使用建分支时记录的值；这也适用于 #183 被 squash merge 的情况。若新分支已推送，整理后仅对新分支使用 `--force-with-lease`。不创建 fork 内的临时 PR。

### 发行目标

沿用 `RClick` target、scheme 和现有的 `Debug`、`Release` 配置。主程序链接并嵌入 Sparkle，继续依赖并嵌入 `FinderSyncExt`。主应用和扩展沿用各自的 bundle ID 和共享 App Group。Info.plist、entitlements 按同步组规则排除在普通资源之外。

### 更新入口和关于页

关于页使用以下更新入口：

```swift
@MainActor
final class UpdateController: ObservableObject {
    @Published private(set) var canCheckForUpdates: Bool
    init()
    func start()
    func checkForUpdates()
}
```

GitHub 实现长期持有 `SPUStandardUpdaterController(startingUpdater: false, ...)`，由 Sparkle 的 `canCheckForUpdates` 驱动按钮；`start()` 幂等，主实例 active 后才调用。错误、进度、发行说明、下载与安装界面使用 Sparkle 标准 UI。

`AppDelegate` 拥有唯一的 `UpdateController` 和实例协调对象；`RClickApp` 向视图注入 delegate 持有的同一实例。新增 `AboutProjectModel`，负责 GitHub 星数和项目链接。保留现有 24 小时缓存及键 `githubStarCount`、`githubStarCountFetchedAt`。关于页的手工下载入口打开 `https://github.com/wflixu/RClick/releases`。

保留 PR183 的失败提示、重新检查和手工获取发行包。随旧更新器移除 release JSON 查询器、错误详情缓存和更新 sheet。

### 主实例与启动顺序

沿 `RClick/Shared/SingleInstanceGuard.swift` 演化为 `@MainActor` 可观察对象，公开状态为 `checking`、`waitingForExit`、`acquired`、`active`、`alreadyRunning`、`yielding`、`failed`。保留版本 → 启动时间 → PID 的选优顺序，当前进程的版本、启动时间、PID 和 bundle URL 在启动时固定。

约定接口：

```swift
func acquire() async throws -> Bool
func activate() throws -> Bool
func acceptsRequests(for instanceID: UUID) -> Bool
func beginTermination()
```

在 App Group 根目录打开 `main-instance.lock`，使用 `O_CREAT | O_RDWR | O_CLOEXEC`、权限 `0600`，通过 `flock(LOCK_EX | LOCK_NB)` 取得排他锁。文件描述符由协调对象持有至进程真实退出；`applicationWillTerminate` 不解锁或关闭，不删除或原子替换锁文件。

`acquire()` 同时处理选优、取锁和既有同 bundle ID 主进程退出。等待期间每轮重新选优；自己落败时退出，即使已经拿锁也不继续等待对方，避免双方互等。取得锁后，仍等待无锁旧版本真正退出。沿用轮询推动支持让位的旧实例退出；持续占用时显示具体副本路径，请用户退出该副本，不在超时后接管。当前进程的信息始终使用启动快照，不重新读取已经被替换的 bundle 来判断自身版本。

启动顺序为：取得 `acquired` → 初始化共享存储和业务 → 注册消息处理器 → `activate()` 再次确认资格并写身份 → 发布首次 running/config → 启动 Sparkle。跨 `await` 重新检查协调状态。等待、失败和已有实例状态仅显示只读状态与退出操作，不提前构造 `AppState.shared`、共享数据库、设置编辑界面或运行默认数据写入。

`beginTermination()` 立即进入 yielding、停止接受业务，但继续持锁。统一停止发送/重试任务和消息 handler，只有曾 active 的实例发一次带自身身份的 quit。菜单退出与应用退出共用此路径；不再保留菜单自行广播 quit 后等待一秒的逻辑。

初始化失败的状态提供明确退出动作，锁描述符随进程结束释放。保留现有 XCTest 宿主识别用途：测试宿主不参加真实主实例竞争，也不启动 Sparkle 后台检查；不为此加入通用依赖注入或新的测试导出口。

### 宿主身份与 Finder 消息

新增 `Shared/HostIdentity.swift`，由主应用与扩展共同编译：

```swift
struct HostIdentity: Codable, Equatable {
    let instanceID: UUID
    let processID: Int32
    let launchDate: Date
    let bundleURL: URL
}
enum HostIdentityStore {
    static func read() throws -> HostIdentity?
    static func write(_ identity: HostIdentity) throws
}
```

复用 `SharedAppGroup.identifier`，在 `main-instance.json` 原子写入身份。仅拿锁且初始化完成的宿主写入；退出时保留记录作为最近宿主路径。在线状态继续使用 heartbeat/`PeerActivity`，JSON 文件不承担活锁。

直接扩展现有 `Shared/Messager.swift`：所有主应用到扩展的消息携带 `instanceID`；click 携带 `targetInstanceID`，复用 `ExtensionToMainMessage.id` 作为 `requestID`；ack 携带该 `requestID`。便捷接口统一为：

```swift
sendRunningNotification(from: UUID, directories: [String])
sendMenuConfig(_: MenuConfigPayload, from: UUID)
sendQuitNotification(from: UUID)
sendActionAck(requestID: UUID, from: UUID)
sendClickEvent(_: ClickEventPayload, requestID: UUID, targetInstanceID: UUID)
removeExtensionHandlers()
```

主应用在 ack 和执行前检查 active 与目标身份；排队后才触发的 handler 再次检查。扩展仅接受与最新 `HostIdentityStore` 记录一致的 running/menuconfig；quit 只影响当前宿主；ack 只取消同一请求的等待。`pendingAckWorkItem` 改为 `[UUID: DispatchWorkItem]`，不自动重发 click。

离线启动依次选择：身份的 PID、启动时间、bundle URL 均吻合的运行宿主；有效的最近宿主路径；首次使用或记录路径失效时，从当前 appex 上溯得到、并校验 bundle ID 的宿主。全部失效时提示用户打开 RClick。保留静默启动参数、`HintClickLaunch`，加入 `isLaunchingHost` 防止重复点击。不要按 bundle ID 查询任意注册副本。

### 更新分发和签名

固定 feed 为 `https://github.com/wflixu/RClick/releases/latest/download/appcast.xml`。单个正式 release 的 appcast 含一个默认通道 item；不放 beta channel。新包继续沿用 `RClick-v${VERSION}.app.zip`，让旧客户端或手工安装进入首个 Sparkle 版本；新应用中不保留旧更新器。

GitHub Info.plist 使用实际 `SUPublicEDKey`，并设置 `SUFeedURL`、`SUEnableInstallerLauncherService=true`、`SUVerifyUpdateBeforeExtraction=true`、`SURequireSignedFeed=true`。现有主应用已有 `network.client`，不启用 Downloader service；framework 内容保持完整。

GitHub 主应用 entitlements 增加 `com.apple.security.temporary-exception.mach-lookup.global-name`，值为 `cn.wflixu.RClick-spks`、`cn.wflixu.RClick-spki`。CI 直接复制该文件给 codesign，因此写真实名称，不写待 Xcode 展开的变量。业务 bookmark、读写授权、App Group 和网络权限保留。

保留现有无签名 xcodebuild、provisioning profiles、手工签名和公证流程。用明确的组件签名替换递归查找可执行文件的泛签步骤，顺序如下：

1. `Sparkle.framework/Versions/B/XPCServices/Installer.xpc`
2. `Sparkle.framework/Versions/B/XPCServices/Downloader.xpc`，额外保留其 entitlements
3. `Sparkle.framework/Versions/B/Autoupdate`
4. `Sparkle.framework/Versions/B/Updater.app`
5. `Sparkle.framework`
6. `FinderSyncExt.appex`
7. `RClick.app`

嵌套组件使用 `codesign --force --options runtime --timestamp --sign "$CERT_IDENTITY"`；Downloader 额外使用 `--preserve-metadata=entitlements`。扩展和主包继续应用现有 profiles 与各自 entitlements。签名不用 `--deep`，验证可使用 deep verify。

主 app 公证并 staple 后制作已签名、公证的 DMG；由最终主 app 制作 ZIP 和 `.sha256`；最后用锁定版本的 `generate_appcast` 生成签名 feed。生成签名后不再改包。

## 文件职责图

| 文件 | 操作与职责 |
|---|---|
| `RClick.xcodeproj/project.pbxproj` | 给现有主应用 target 关联 Sparkle product |
| `RClick.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved` | 锁定 Sparkle 2.10.1 |
| `RClick/Updates/SparkleUpdateController.swift` | 新增 GitHub 专用 `UpdateController` |
| `RClick/Settings/AboutProjectModel.swift` | 新增关于页星数、缓存、项目和反馈入口 |
| `RClick/Settings/InstanceStatusView.swift` | 新增只读启动等待/失败状态，不访问业务单例 |
| `RClick/Info.plist`、`RClick/RClick.entitlements`、`RClick/RClickDebug.entitlements` | GitHub updater 配置及 sandbox 支持 |
| `RClick/RClickApp.swift` | delegate 持有服务，串联取锁、业务初始化、激活和终止，向 UI 注入同一对象 |
| `RClick/MenuBarView.swift` | 菜单退出走统一终止入口 |
| `RClick/Settings/AboutSettingsTabView.swift`、`RClick/Settings/SettingsWindow.swift` | 新入口与状态视图，删除旧更新 sheet |
| `RClick/Shared/SingleInstanceGuard.swift` | 进程锁、选优、等待与 active 状态 |
| `Shared/HostIdentity.swift` | 新增宿主身份结构与原子记录 |
| `Shared/Messager.swift`、`FinderSyncExt/FinderSyncExt.swift` | 定向主实例消息、关联 ack、宿主路径选择 |
| `RClick/Localizable.xcstrings`、`FinderSyncExt/Localizable.xcstrings` | 新状态与必要提示；移除旧更新器专用文案 |
| `.github/workflows/pr-build.yml`、`.github/workflows/release.yml` | 核查应用产物、签名、生成 appcast 和发布资产 |
| `RClickTests/UpdateInstallationTests.swift` → `RClickTests/SingleInstanceGuardTests.swift` | 重命名，保留并调整实际存在的版本比较与实例选优检查，去掉旧安装器名称和说明 |
| `RClickTests/HostIdentityTests.swift`、`RClickTests/HostMessageRoutingTests.swift` | 新身份记录、消息路由与独立 ack 的针对性检查 |
| `CONTRIBUTING.md`、`CLAUDE.md`、`specs/app-update-installation.md` | 更新渠道命令、Sparkle 标准 UI 约定与升级说明 |
| `RClick/Shared/Updater.swift`、`RClick/Shared/UpdaterView.swift`、`RClickTests/UpdateCheckTests.swift` | 完成调用迁移后删除 |

`Version.swift` 仍用于实例选优，保留该职责。`AppState`、`ModelContainer`、`RCRuntime` 的模型与业务实现保持现有行为，调整它们在启动路径中的首次访问时机。

## 任务 1 建立分支并接入 Sparkle 依赖

**文件**：Xcode 工程、Package.resolved、更新控制器、Info.plist 和 entitlements。

**消费接口**：现有 `RClick`/`FinderSyncExt` target、同步目录分组及 App Group 身份。**产出接口**：`RClick` scheme 构建包含 Sparkle 和 Finder 扩展的主应用。

- [ ] 获取最新 PR183 head，记录实际起点 SHA，并按前述命令建立新 worktree 和分支。
- [ ] 在工程加入 Sparkle 2.10.1 和锁定文件，只给 `RClick` 关联 `Sparkle` package product。
- [ ] 持有未启动的 Sparkle 标准控制器并观察按钮状态，在 `start()` 失败时记录初始化错误。
- [ ] 构建并检查主应用产物：

```bash
xcodebuild build -project RClick.xcodeproj -scheme RClick -configuration Debug \
  -destination 'generic/platform=macOS' -derivedDataPath build/github \
  ARCHS=arm64 CODE_SIGNING_ALLOWED=NO
```

**结果核查**：主应用包含完整 Sparkle framework，并链接 Sparkle 动态库。真实运行验证使用开发签名或正式签名构建。

## 任务 2 接入关于页并移除旧更新链路

**文件**：`RClickApp.swift`、`AboutSettingsTabView.swift`、`SettingsWindow.swift`、`AboutProjectModel.swift`、更新控制器、旧 updater 文件与 app 本地化。

**消费接口**：任务 1 的 `UpdateController`。**产出接口**：关于页通过唯一 controller 检查更新；`AboutProjectModel` 提供完整项目入口，旧 checker/installer 无调用者并被删除。

- [ ] 由 `AppDelegate` 创建并持有唯一 `UpdateController`，将它注入设置视图；暂不在构造阶段启动 updater，启动点由任务 3 完成。
- [ ] 从旧 `UpdateManager` 移出星数查询、24 小时缓存和仓库链接，保留缓存键、失败静默回退及现有格式化显示。
- [ ] 关于页保留版本、构建号、项目、Issues、推广应用与手工下载入口；更新按钮直接调用 `checkForUpdates()`，用 `canCheckForUpdates` 控制可用性。
- [ ] 删除 `SettingsWindow` 对 `showUpdateSheet`/`UpdateView` 的依赖；使用 Sparkle 标准 UI，不重建旧更新状态机或错误详情缓存。
- [ ] 删除旧 release 数据模型、查询、版本忽略偏好、ZIP 下载/解压、Applications 面板授权、替换/清理副本和手写重启；删除对应文件和查询 mock 测试。
- [ ] 按实际剩余调用整理两套目录中的文案，保留通用入口与业务功能文案。更新项目规则，明确 RClick 自建 UI 使用 SwiftUI，更新流程采用 Sparkle 标准 UI。

**结果核查**：关于页的检查更新动作连接 Sparkle，星数缓存、项目和反馈链接、手工下载入口仍可用。任务 3 接通启动时机后，在任务 5 验证更新检查和失败后的重试。

## 任务 3 让一个主实例负责 Finder 操作

**文件**：`SingleInstanceGuard.swift`、`HostIdentity.swift`、`Messager.swift`、`RClickApp.swift`、`MenuBarView.swift`、`SettingsWindow.swift`、`InstanceStatusView.swift`、`FinderSyncExt.swift`、重命名后的 `RClickTests/SingleInstanceGuardTests.swift`、两个新增针对性测试文件。

**消费接口**：任务 2 的唯一 controller、现有业务初始化与 DNC handlers。**产出接口**：本文定义的协调对象、宿主身份、消息发送接口；`AppDelegate.startPrimaryServices()`、`stopPrimaryServices()` 统一生命周期。

- [ ] 在现有 guard 中实现固定启动信息、状态发布、App Group 锁及 `acquire/activate/acceptsRequests/beginTermination`；等待每轮重新选优，落败者退出释放进程持有的锁。保留 XCTest 宿主跳过竞争和 updater 后台启动的行为。
- [ ] 将 `RClickTests/UpdateInstallationTests.swift` 重命名为 `RClickTests/SingleInstanceGuardTests.swift`，保留其 `VersionTests` 与实例选优检查，并按新 guard 的接口调整；文件名和说明均对应实际检查的业务规则。
- [ ] 实现 `HostIdentityStore` 的原子 JSON 读写。测试明确覆盖完整字段往返、记录缺失、损坏记录报告错误；JSON 写入不触碰锁文件。
- [ ] 将 `AppDelegate.init()` 中的数据库 bootstrap、`RClickApp` 中立即求值的 `AppState.shared` 和 `.modelContainer` 移到取得 `acquired` 后。等待视图只读协调状态和阻塞副本路径，不构造设置内容；初始化失败显示原因并提供退出动作。
- [ ] 整理 `startPrimaryServices()`：bootstrap、默认数据、runtime、handlers 都在取锁后执行；跨 await 检查资格；`activate()` 成功后才首次发 running/config 并调用 `updateController.start()`。
- [ ] 整理 `stopPrimaryServices()`：先进入 yielding，取消已保存的发送/重试 Task，移除扩展业务 handlers；曾 active 的实例发一次带 ID quit。菜单退出与系统退出均复用，不提前释放锁。
- [ ] 在现有消息类型和回调里加入主实例 ID、click 目标及关联 request ID；`removeExtensionHandlers()` 在现有锁保护下清空主应用业务 handlers。queued handler 在发送 ack、派发动作前重新验证资格。
- [ ] 扩展用最新宿主记录过滤 running/menuconfig、当前宿主过滤 quit，并按 request ID 管理多个 ack 计时器。测试覆盖旧身份消息乱序、错误目标 click、不同请求 ack 互不取消。
- [ ] 按设计节修改宿主启动路径；为连续离线提示点击加入 `isLaunchingHost`，保留 `activates=false`、`RC_QUIET_LAUNCH=1` 和 `HintClickLaunch`。
- [ ] 使用两个真实临时 `.app` 副本验证接管和锁竞争：任何时刻一次 Finder click 只执行一次；等待方不写数据库或启动 Sparkle。使活动测试进程崩溃，确认内核释放锁、等待方可继续。
- [ ] 再运行一个不含新锁的已发行副本，确认新进程等待其真正退出；对持续运行的旧副本显示路径，不自动超时接管。

**结果核查**：主实例资格、实际文件操作和消息身份一致；旧 quit/config/running 不覆盖新宿主状态；快速连续点击各自完成 ack；最近有效宿主路径优先于旧 appex 所在路径。Finder Sync 正常多进程仍能工作。

## 任务 4 在现有发布流程生成完整 Sparkle 发行包

**文件**：GitHub Info.plist/entitlements、`.github/workflows/release.yml`、发行说明和维护文档。

**消费接口**：任务 1 的 GitHub target、Sparkle 2.10.1 工具、现有 `APP_PATH`、`CERT_IDENTITY`、`APP_PROFILE_PATH`、`EXTENSION_PROFILE_PATH`、`ZIP_NAME`、`DMG_NAME`。**产出接口**：同一 release 的 ZIP、SHA-256、DMG、签名 `appcast.xml`，以及维护者可执行的正式发布步骤。

- [ ] 发行者用官方 `generate_keys --account cn.wflixu.RClick` 一次生成密钥；用 `-p` 读取公钥写入 GitHub Info.plist，用 `-x private-key.txt` 导出原始 base64 私钥文本后保存到 Actions secret `SPARKLE_PRIVATE_KEY`。不再编码一遍、不提交私钥、不把它放进命令行参数。
- [ ] 完成设计节列出的五个 Sparkle Info 键，加入真实 Mach lookup 名称。缺正式 key 时仍完成编译与独立测试 key 验证；正式发布步骤明确检查并报告缺少 key。
- [ ] 沿用现有 tag 取 `VERSION`；`BUILD_NUMBER` 改为 `date -u +%Y%m%d%H%M%S`，同一次构建传给主包与扩展。保留 ARM64、macOS 15.6、既有 bundle ID 和发布资产名称。
- [ ] 把签名步骤改为设计节的明确组件顺序，保留 Downloader entitlements；继续嵌入原 profiles 并签 Finder 扩展、主包。验证嵌套签名及 App Group 身份。
- [ ] 保持主 app notarize/staple、DMG 构建签名公证、最终 ZIP 和 `.sha256` 的顺序。最终包进入 appcast 输入目录后不再修改。
- [ ] 为工具和输入定义新变量：`SPARKLE_BIN` 指向此次 Xcode 解析得到的、锁定 2.10.1 artifact 内 `bin` 目录；`UPDATES_DIR="$RUNNER_TEMP/rclick-updates"`；`RELEASE_NOTES_PATH="$UPDATES_DIR/RClick-v${VERSION}.app.md"`。确认工具可执行且来自该锁定 artifact，不另下载另一版本。
- [ ] 前移发行说明生成，使用 `gh api repos/wflixu/RClick/releases/generate-notes` 的 `body` 原文写入 `RELEASE_NOTES_PATH`。`UPDATES_DIR` 只放最终 `RClick-v${VERSION}.app.zip` 与同 basename 去 `.zip` 的说明文件。
- [ ] 使用如下已核实的 2.10.1 CLI 生成单 item、零 delta、含嵌入式发行说明和签名的 appcast；版本、架构、最低系统和签名均由官方工具从包中读取：

```bash
printf '%s\n' "$SPARKLE_PRIVATE_KEY" | "$SPARKLE_BIN/generate_appcast" \
  --ed-key-file - \
  --download-url-prefix "https://github.com/wflixu/RClick/releases/download/${GITHUB_REF_NAME}/" \
  --maximum-deltas 0 \
  --embed-release-notes \
  --link "https://github.com/wflixu/RClick/releases/tag/${GITHUB_REF_NAME}" \
  -o "$UPDATES_DIR/appcast.xml" "$UPDATES_DIR"
```

- [ ] 修改现有 `Create Release` 步骤：先建立或更新 draft，上传既有 ZIP/`.sha256`/DMG 和新增 appcast；release body 使用同一 `RELEASE_NOTES_PATH`，移除重复自动说明开关。四个资产都上传成功后才公开为 prerelease，`make_latest=false`。
- [ ] 删除失败时自动删 tag 的步骤；失败保留 tag 和 draft，供同一发布重试。普通 tag 构建不改变稳定 feed。
- [ ] 维护文档写明：正式发布前确认所选 bundle build 大于当前 stable；随后执行 `gh release edit "$TAG" --repo wflixu/RClick --prerelease=false --latest`。`TAG` 是本次已验收 release 的实际 tag；feed 从生成时就是默认通道，无需另一个 workflow、PAT 或重新签名。

**结果核查**：draft 未完成时稳定用户继续获得上一版 feed；公开 prerelease 不成为 latest；正式发布后固定 URL 返回本次完整 appcast，并指向同 release 的最终 ZIP。发行说明一致，两个 bundle 的版本与构建号一致，包签名、公证和 feed 签名都能通过 Sparkle 验证。

## 任务 5 完成真实升级和发布验证

**文件**：`.github/workflows/pr-build.yml`、现有与新增针对性测试、`CONTRIBUTING.md`、`CLAUDE.md`、`specs/app-update-installation.md`、本计划执行记录。

**消费接口**：任务 1–4 的实际构建与发布产物。**产出接口**：可从旧版本进入、随后通过 Sparkle 更新的 GitHub 版，以及可重复的构建和发布说明。

- [ ] PR CI 保留现有测试，检查主应用的 Sparkle framework、安装服务和 sandbox 配置。
- [ ] 用独立测试 key、两个连续 build 和临时 feed 走真实 Sparkle 流程：发现、发行说明、下载、签名验证、安装、退出与重启；检查损坏包和不可达 feed 的实际错误反馈，不修改正式 feed。
- [ ] 从 `/Applications` 中正在运行的旧副本更新，确认目标路径正确、新主进程在旧主进程退出后取得锁、Finder 操作只执行一次；再覆盖用户自选目录与改名副本。
- [ ] 从 DMG 或受 translocation 影响的位置检查更新，确认标准更新器引导用户先完成正常安装；RClick 不另建复制到 `/Applications` 的路径。
- [ ] 验证首个 Sparkle 版本仍能由现有 ZIP 下载流程或手工安装获得；后续构建只走 Sparkle。升级时保持 Finder 扩展实际运行，检查新协议连接和宿主路径。
- [ ] 若系统尚未重载新 appex，使用现有设置页的 Finder 扩展管理入口引导重新启用；保留用户现有目录权限，不适配旧 click 协议，不终止 Finder。核查目标入口仍为 `x-apple.systempreferences:com.apple.LoginItems-Settings.extension`。
- [ ] 跑完任务 3 的真实双副本、旧版退出等待、崩溃释放和独立 ack 场景；运行新增身份/路由测试及既有受影响测试。核查两套本地化在实际 UI 中显示正确。
- [ ] 更新构建与发布说明，涵盖 feed、签名密钥、首次进入 Sparkle 的方式和稳定发布步骤。
- [ ] 对照文件图确认旧更新文件和无调用文案已经移除，项目入口与 Finder 文件操作保持完整；在新 PR 描述中说明 #183 依赖和当前累计 diff，完成后按前述边界整理分支。

**完成条件**：主应用可构建并完成签名全量更新，新旧进程交接期间 Finder 点击只执行一次，首次升级与运行中的扩展经过验证。正式发布所需公钥与 secret 由维护者配置。

## 执行记录

- PR183 起点：`e5962de75c24b81713bbfac1dcb6f90fd5d2c910`。执行时重新获取的 head 与审阅提交相同。工作目录是 `/Users/zhouyi/Documents/Development/RClick-sparkle`，分支 `refactor/sparkle-updater`。原 PR 分支没有改动。
- Xcode 27.2（27B52）。Sparkle 锁定为 2.10.1，revision `ab7d71291238df6e0492143b120c9b696a35f603`。
- Debug、arm64、`CODE_SIGNING_ALLOWED=NO` 下，`RClick` 构建成功。`RClick.debug.dylib` 链接 `@rpath/Sparkle.framework/Versions/B/Sparkle`（2.10.1），包内有 framework、Installer.xpc、Downloader.xpc、Autoupdate 和 Updater.app。Debug 的主可执行文件加载该 dylib。
- `xcodebuild test -only-testing:RClickTests` 通过。其中包含身份往返、损坏记录、锁文件不被身份写入改动、旧身份消息、错误目标点击、独立 ack、选优、等待旧副本、以及另一个进程被 SIGKILL 后锁被释放。
- 没有做两个已签名正式包之间的真实 Sparkle 升级，也没有把两份已安装的 `.app` 同时交给正在运行的 Finder 扩展。损坏包和不可达 feed 的界面反馈因此还没有在运行中的应用里看过。
- 正式 Ed25519 密钥没有生成，也没有写入钥匙串。`RClick/Info.plist` 的 `SUPublicEDKey` 仍是 `REPLACE_WITH_ED25519_PUBLIC_KEY`。发布流程发现这个占位值或缺少 `SPARKLE_PRIVATE_KEY` 时会停止。这是正式发布前唯一还没完成的发行环境配置。

## 依据

- [PR183 正文和 diff](https://github.com/wflixu/RClick/pull/183)；[固定 head 的旧更新器](https://github.com/Consciencieux/RClick/blob/e5962de75c24b81713bbfac1dcb6f90fd5d2c910/RClick/Shared/Updater.swift)、[工程配置](https://github.com/Consciencieux/RClick/blob/e5962de75c24b81713bbfac1dcb6f90fd5d2c910/RClick.xcodeproj/project.pbxproj)、[现有发布流程](https://github.com/Consciencieux/RClick/blob/e5962de75c24b81713bbfac1dcb6f90fd5d2c910/.github/workflows/release.yml)。
- [Apple package 与 target 关联](https://developer.apple.com/documentation/xcode/adding-package-dependencies-to-your-app.md)。
- [Sparkle programmatic setup](https://sparkle-project.org/documentation/programmatic-setup/)、[sandboxing](https://sparkle-project.org/documentation/sandboxing/)；[2.10.1 generate_appcast 参数](https://github.com/sparkle-project/Sparkle/blob/2.10.1/generate_appcast/main.swift)、[包元数据读取](https://github.com/sparkle-project/Sparkle/blob/2.10.1/generate_appcast/ArchiveItem.swift)、[generate_keys](https://github.com/sparkle-project/Sparkle/blob/2.10.1/generate_keys/main.swift)。
- [GitHub latest/download 链接](https://docs.github.com/en/repositories/releasing-projects-on-github/linking-to-releases)；[Apple CFBundleVersion](https://developer.apple.com/documentation/bundleresources/information-property-list/cfbundleversion.md)。
- [Apple App Groups](https://developer.apple.com/documentation/xcode/configuring-app-groups)、[flock(2)](https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/flock.2.html)、[DistributedNotificationCenter](https://developer.apple.com/documentation/foundation/distributednotificationcenter)、[Finder Sync](https://developer.apple.com/library/archive/documentation/General/Conceptual/ExtensibilityPG/Finder.html)。

锁文件、宿主身份文件、新消息字段与双 host target 是本计划选定的设计；上述旧源码用于说明改动位置和既有行为。
