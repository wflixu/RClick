import Combine
import OSLog
import Sparkle

/// 持有 Sparkle 标准控制器，进度、错误和安装界面由 Sparkle 提供。
@MainActor
final class UpdateController: ObservableObject {
    @Published private(set) var canCheckForUpdates = false

    private let updaterController: SPUStandardUpdaterController
    private var didStart = false

    @AppLog(category: "UpdateController")
    private var logger

    init() {
        updaterController = SPUStandardUpdaterController(
            startingUpdater: false,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
        updaterController.updater.publisher(for: \.canCheckForUpdates)
            .receive(on: DispatchQueue.main)
            .assign(to: &$canCheckForUpdates)
    }

    /// 幂等。初始化失败时保留错误日志，不把失败记成已经启动。
    func start() {
        guard RClickIdentity.current.usesReleaseIdentity, !didStart else { return }
        do {
            try updaterController.updater.start()
            didStart = true
        } catch {
            logger.error("Sparkle updater failed to start: \(error.localizedDescription, privacy: .public)")
        }
    }

    func checkForUpdates() {
        updaterController.checkForUpdates(nil)
    }
}
