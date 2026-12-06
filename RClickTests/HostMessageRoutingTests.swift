import Foundation
import Testing

@testable import RClick

struct HostMessageRoutingTests {
    private let current = UUID(uuidString: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa")!
    private let previous = UUID(uuidString: "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb")!

    @Test func staleHostMessagesDoNotReplaceTheCurrentHost() {
        #expect(HostMessageRouting.acceptsHostDirectedMessage(
            messageInstanceID: current,
            recordedInstanceID: current
        ))
        #expect(!HostMessageRouting.acceptsHostDirectedMessage(
            messageInstanceID: previous,
            recordedInstanceID: current
        ))
        #expect(!HostMessageRouting.acceptsHostDirectedMessage(
            messageInstanceID: current,
            recordedInstanceID: nil
        ))
    }

    @Test func acknowledgementMatchesTheOriginalHostAfterHandoff() {
        var waits = PendingAckWaits()
        let first = UUID()
        let second = UUID()
        let firstTimeout = DispatchWorkItem {}
        let secondTimeout = DispatchWorkItem {}
        waits.start(first, targetInstanceID: previous, timeout: firstTimeout)
        waits.start(second, targetInstanceID: current, timeout: secondTimeout)

        waits.acknowledge(first, from: current)
        #expect(!firstTimeout.isCancelled)
        waits.acknowledge(first, from: previous)
        #expect(firstTimeout.isCancelled)
        #expect(!secondTimeout.isCancelled)

        let firstExpired = waits.expire(first)
        let secondExpired = waits.expire(second)
        #expect(!firstExpired)
        #expect(secondExpired)
    }

    @Test func launchPrefersTheRecordedRunningHost() {
        let recordedURL = URL(fileURLWithPath: "/Users/example/Applications/RClick.app")
        let recorded = HostIdentity(
            instanceID: current,
            processID: 42,
            launchDate: Date(timeIntervalSince1970: 50),
            bundleURL: recordedURL
        )
        let appex = URL(fileURLWithPath: "/Applications/RClick.app/Contents/PlugIns/FinderSyncExt.appex")
        let chosen = HostLaunchSelection.launchURL(
            recorded: recorded,
            runningProcesses: [
                .init(processID: 42, launchDate: Date(timeIntervalSince1970: 50.2), bundleURL: recordedURL)
            ],
            appexBundleURL: appex,
            bundleIdentifierAt: { _ in "cn.wflixu.Other" }
        )
        #expect(chosen?.path == recordedURL.path)
    }

    @Test func launchFallsBackToTheAppexHostWhenTheRecordIsGone() {
        let appex = URL(fileURLWithPath: "/Applications/RClick.app/Contents/PlugIns/FinderSyncExt.appex")
        let chosen = HostLaunchSelection.launchURL(
            recorded: nil,
            runningProcesses: [
                .init(
                    processID: 9,
                    launchDate: Date(),
                    bundleURL: URL(fileURLWithPath: "/tmp/Old RClick.app")
                )
            ],
            appexBundleURL: appex,
            bundleIdentifierAt: { url in
                url.path == "/Applications/RClick.app" ? HostLaunchSelection.hostBundleID : "cn.wflixu.Other"
            }
        )
        #expect(chosen?.path == "/Applications/RClick.app")
    }

    @Test func launchReturnsNilWhenNeitherRecordNorAppexHostIsValid() {
        let chosen = HostLaunchSelection.launchURL(
            recorded: HostIdentity(
                instanceID: current,
                processID: 1,
                launchDate: Date(),
                bundleURL: URL(fileURLWithPath: "/tmp/Missing RClick.app")
            ),
            runningProcesses: [],
            appexBundleURL: URL(fileURLWithPath: "/tmp/NotAnApp/Contents/PlugIns/FinderSyncExt.appex"),
            bundleIdentifierAt: { _ in nil }
        )
        #expect(chosen == nil)
    }
}
