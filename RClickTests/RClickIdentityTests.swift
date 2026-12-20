import Testing

@testable import RClick

struct RClickIdentityTests {
    @Test func releaseUsesTheExistingFinderNotificationPrefix() {
        let app = RClickIdentity(bundleIdentifier: "cn.wflixu.RClick", appGroupIdentifier: "group.cn.wflixu.RClick")
        let finder = RClickIdentity(bundleIdentifier: "cn.wflixu.RClick.FinderSyncExt", appGroupIdentifier: "group.cn.wflixu.RClick")

        #expect(app.appBundleIdentifier == "cn.wflixu.RClick")
        #expect(finder.appBundleIdentifier == app.appBundleIdentifier)
        #expect(app.notificationPrefix == "RClick")
        #expect(finder.notificationPrefix == app.notificationPrefix)
        #expect(app.usesReleaseIdentity)
    }

    @Test func debugAppAndExtensionUseAnIsolatedNotificationPrefix() {
        let app = RClickIdentity(bundleIdentifier: "org.example.RClickDev", appGroupIdentifier: "group.org.example.RClickDev")
        let finder = RClickIdentity(bundleIdentifier: "org.example.RClickDev.FinderSyncExt", appGroupIdentifier: "group.org.example.RClickDev")
        let other = RClickIdentity(bundleIdentifier: "org.example.RClickDev", appGroupIdentifier: "group.org.example.Other")

        #expect(finder.appBundleIdentifier == app.appBundleIdentifier)
        #expect(finder.appGroupIdentifier == app.appGroupIdentifier)
        #expect(finder.notificationPrefix == app.notificationPrefix)
        #expect(app.notificationPrefix != "RClick")
        #expect(app.notificationPrefix != other.notificationPrefix)
        #expect(!app.usesReleaseIdentity)
    }
}
