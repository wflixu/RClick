import Foundation

/// The host and its Finder extension derive one identity from their build settings.
nonisolated struct RClickIdentity {
    private static let releaseBundleIdentifier = "cn.wflixu.RClick"
    private static let releaseAppGroupIdentifier = "group.cn.wflixu.RClick"
    private static let finderExtensionSuffix = ".FinderSyncExt"

    static let current = Self(
        bundleIdentifier: Bundle.main.bundleIdentifier,
        appGroupIdentifier: Bundle.main.object(forInfoDictionaryKey: "RClickAppGroupIdentifier") as? String
    )

    let appBundleIdentifier: String
    let appGroupIdentifier: String

    init(bundleIdentifier: String?, appGroupIdentifier: String?) {
        let bundleIdentifier = bundleIdentifier ?? Self.releaseBundleIdentifier
        appBundleIdentifier = bundleIdentifier.hasSuffix(Self.finderExtensionSuffix)
            ? String(bundleIdentifier.dropLast(Self.finderExtensionSuffix.count))
            : bundleIdentifier
        self.appGroupIdentifier = appGroupIdentifier ?? Self.releaseAppGroupIdentifier
    }

    var usesReleaseIdentity: Bool {
        appBundleIdentifier == Self.releaseBundleIdentifier
            && appGroupIdentifier == Self.releaseAppGroupIdentifier
    }

    var notificationPrefix: String {
        usesReleaseIdentity ? "RClick" : "\(appBundleIdentifier):\(appGroupIdentifier)"
    }
}
