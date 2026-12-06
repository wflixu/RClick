import AppKit
import SwiftUI

/// 主实例尚未开始服务时的只读状态。不读取配置，也不打开设置编辑界面。
struct InstanceStatusView: View {
    @ObservedObject var coordinator: SingleInstanceGuard

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.title2)
            Text(detail)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let path = blockingPath {
                Text(path)
                    .font(.body.monospaced())
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(AppLocalization.localized("Quit")) {
                NSApp.terminate(nil)
            }
            .keyboardShortcut("q", modifiers: [.command])
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var blockingPath: String? {
        if case .waitingForExit(let path) = coordinator.phase, !path.isEmpty {
            return path
        }
        return nil
    }

    private var title: String {
        switch coordinator.phase {
        case .failed:
            AppLocalization.localized("RClick could not start.")
        case .waitingForExit:
            AppLocalization.localized("Another copy of RClick is still running.")
        case .alreadyRunning:
            AppLocalization.localized("Another copy of RClick should keep running.")
        case .checking, .acquired, .active, .yielding:
            AppLocalization.localized("Checking which RClick should keep running…")
        }
    }

    private var detail: String {
        switch coordinator.phase {
        case .failed(let message):
            message
        case .waitingForExit:
            AppLocalization.localized("Quit that copy to continue. This copy will not take over while it is running.")
        case .alreadyRunning:
            AppLocalization.localized("This copy is leaving so the other one can keep handling Finder actions.")
        case .checking, .acquired, .active, .yielding:
            AppLocalization.localized("RClick is getting ready.")
        }
    }
}
