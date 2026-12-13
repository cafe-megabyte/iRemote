// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopSimulated
import Synchronization
import Testing
@testable import iRemoteKit

/// A clock whose date the test sets.
private final class SettableClock: AppClock {
    private let date = Mutex(Date(timeIntervalSince1970: 1_795_254_060))

    var now: Date { date.withLock { $0 } }
    var uptime: Double { ProcessInfo.processInfo.systemUptime }
    func sleep(for duration: Duration) async throws { try await Task.sleep(for: duration) }

    func advance(days: Double) {
        date.withLock { $0 += days * 86_400 }
    }
}

@MainActor
@Suite struct SupportPromptsTests {
    private let clock = SettableClock()
    private let defaults: UserDefaults

    init() {
        let suite = "iRemoteKitTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
    }

    private func makePrompts() -> SupportPrompts {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return SupportPrompts(defaults: defaults, clock: clock, calendar: calendar)
    }

    /// One session a day would reach the day thresholds as well; these stay on one day.
    private func endSessions(_ count: Int, in prompts: SupportPrompts) {
        for _ in 0..<count {
            prompts.sessionConnected()
            prompts.sessionEnded()
        }
    }

    /// A day of use each, without a session ending: the app was closed with the session open.
    private func useOn(days: Int, in prompts: SupportPrompts) {
        for _ in 0..<days {
            clock.advance(days: 1)
            prompts.sessionConnected()
        }
    }

    @Test func theReviewIsDueAfterFiveSessions() {
        let prompts = makePrompts()
        endSessions(4, in: prompts)
        #expect(!prompts.isReviewDue)
        endSessions(1, in: prompts)
        #expect(prompts.isReviewDue)
    }

    @Test func daysOfUseCountLikeSessions() {
        let prompts = makePrompts()
        useOn(days: 4, in: prompts)
        #expect(!prompts.isReviewDue)
        useOn(days: 1, in: prompts)
        #expect(prompts.isReviewDue)
    }

    @Test func aDayCountsOnceHoweverManySessionsStartOnIt() {
        let prompts = makePrompts()
        for _ in 0..<20 { prompts.sessionConnected() }
        clock.advance(days: 0.25)
        prompts.sessionConnected()
        #expect(defaults.integer(forKey: "support.days") == 1)
        #expect(!prompts.isReviewDue)
    }

    @Test func aDayWithoutASessionIsNotADayOfUse() {
        let prompts = makePrompts()
        prompts.sessionConnected()
        clock.advance(days: 30)
        #expect(defaults.integer(forKey: "support.days") == 1)
        prompts.sessionConnected()
        #expect(defaults.integer(forKey: "support.days") == 2)
    }

    @Test func theReviewIsAskedForOnce() {
        let prompts = makePrompts()
        endSessions(5, in: prompts)
        prompts.reviewRequested()
        #expect(!prompts.isReviewDue)
        endSessions(20, in: prompts)
        useOn(days: 20, in: prompts)
        #expect(!prompts.isReviewDue)
    }

    @Test func countsAndAnswersOutliveTheProcess() {
        endSessions(5, in: makePrompts())
        let relaunched = makePrompts()
        #expect(relaunched.isReviewDue)
        relaunched.reviewRequested()
        #expect(!makePrompts().isReviewDue)
    }

    @Test func aDisabledModelNeverAsks() {
        let prompts = SupportPrompts(defaults: defaults, clock: clock, isEnabled: false)
        endSessions(20, in: prompts)
        #expect(!prompts.isReviewDue)
        #expect(makePrompts().isReviewDue, "the sessions are counted all the same")
    }

    /// Live UI tests run in an app that remembers its earlier runs; a prompt would cover the library.
    @Test func aDiagnosticsRunIsNotAskedForAnything() {
        #expect(LaunchOptions(arguments: ["-iRemoteUITestMode"]).allowsSupportPrompts)
        #expect(!LaunchOptions(arguments: ["-iRemoteDiagnostics"]).allowsSupportPrompts)
    }

    /// What `-iRemoteSessionCount` does on a device that has counted and been answered before.
    @Test func aSeededCountForgetsWhatWasCountedAndAnswered() {
        let prompts = makePrompts()
        useOn(days: 12, in: prompts)
        endSessions(12, in: prompts)
        prompts.reviewRequested()
        prompts.setSessionCount(0)
        #expect(!prompts.isReviewDue)
        endSessions(5, in: prompts)
        #expect(prompts.isReviewDue, "the review can be asked for again")
    }

    @Test func aSeededCountHasHadItsReview() {
        let prompts = makePrompts()
        prompts.setSessionCount(9)
        #expect(!prompts.isReviewDue)
        endSessions(1, in: prompts)
        #expect(!prompts.isReviewDue)
    }
}

// MARK: - What the session store reports

@MainActor
@Suite struct SessionUseTests {
    private func makeStore(_ fixture: Fixture, prompts: SupportPrompts) -> SessionStore {
        let ladder = fixture.ladder
        return SessionStore(support: prompts) {
            var dependencies = SessionModel.Dependencies(
                ladder: ladder, secrets: fixture.secrets, pasteboard: fixture.pasteboard, clock: SystemClock(),
                repository: fixture.repository, defaults: fixture.defaults
            )
            dependencies.mutesAudio = true
            dependencies.reconnection = fixture.reconnection
            return dependencies
        }
    }

    private func counts(_ fixture: Fixture) -> (sessions: Int, days: Int) {
        (fixture.defaults.integer(forKey: "support.sessions"), fixture.defaults.integer(forKey: "support.days"))
    }

    @Test func aSessionCountsWhenItClosesAndItsDayWhenItConnects() async throws {
        let fixture = try Fixture()
        let store = makeStore(fixture, prompts: SupportPrompts(defaults: fixture.defaults, clock: SystemClock()))
        let session = store.open(fixture.computer)
        try await waitUntil { session.phase == .connected }
        #expect(counts(fixture) == (0, 1))
        session.disconnect()
        try await waitUntil { store.sessions.isEmpty }
        #expect(counts(fixture) == (1, 1))
    }

    @Test func aSessionThatReconnectsCountsOnce() async throws {
        var dropping = fastScenario()
        dropping.disconnect = (.milliseconds(60), .connectionLost(detail: ""))
        let fixture = try Fixture([dropping, fastScenario()])
        let store = makeStore(fixture, prompts: SupportPrompts(defaults: fixture.defaults, clock: SystemClock()))
        let session = store.open(fixture.computer)
        try await waitUntil { fixture.backend.attempts == 2 && session.phase == .connected }
        // Away and back, as when the app is sent to the background during a session.
        store.applicationWillResignActive()
        store.applicationDidEnterBackground()
        store.applicationWillEnterForeground()
        store.applicationDidBecomeActive()
        session.disconnect()
        try await waitUntil { store.sessions.isEmpty }
        #expect(counts(fixture) == (1, 1))
    }

    @Test func anAttemptThatNeverConnectsIsNotASession() async throws {
        var refusing = fastScenario()
        refusing.failure = (.negotiating, .permissionDenied(detail: ""))
        let fixture = try Fixture([refusing])
        let store = makeStore(fixture, prompts: SupportPrompts(defaults: fixture.defaults, clock: SystemClock()))
        let session = store.open(fixture.computer)
        try await waitUntil { if case .failed = session.phase { true } else { false } }
        session.disconnect()
        try await waitUntil { store.sessions.isEmpty }
        #expect(counts(fixture) == (0, 0))
    }
}
