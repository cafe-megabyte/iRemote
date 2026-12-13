// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

public import Foundation
import Observation

/// Decides when to ask for an App Store review, from how much the app has been used.
///
/// Use is counted in sessions and in days, and the review is due when either reaches its threshold. A
/// session counts when it closes after having been connected, however often it reconnected in
/// between; a day counts when a session connects on it.
@MainActor
@Observable
public final class SupportPrompts {
    /// How many sessions, or days of use, the prompt waits for.
    public struct Thresholds: Sendable, Hashable {
        public var review = 5

        public init() {}
    }

    /// The review has not been asked for yet and enough use has been counted. Asked for once only:
    /// see ``reviewRequested()``.
    public private(set) var isReviewDue = false

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let clock: any AppClock
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private let thresholds: Thresholds
    @ObservationIgnored private let isEnabled: Bool

    private static let sessionsKey = "support.sessions"
    private static let daysKey = "support.days"
    private static let lastDayKey = "support.lastDay"
    private static let reviewRequestedKey = "support.reviewRequested"

    /// - Parameter isEnabled: `false` keeps both prompts away, whatever has been counted.
    public init(
        defaults: UserDefaults, clock: any AppClock, calendar: Calendar = .current, thresholds: Thresholds = Thresholds(), isEnabled: Bool = true
    ) {
        self.isEnabled = isEnabled
        self.defaults = defaults
        self.clock = clock
        self.calendar = calendar
        self.thresholds = thresholds
        refresh()
    }

    // MARK: Counting

    /// A session connected for the first time: today is a day of use.
    public func sessionConnected() {
        let parts = calendar.dateComponents([.year, .month, .day], from: clock.now)
        let today = (parts.year ?? 0) * 10_000 + (parts.month ?? 0) * 100 + (parts.day ?? 0)
        guard today != defaults.integer(forKey: Self.lastDayKey) else { return }
        defaults.set(today, forKey: Self.lastDayKey)
        defaults.set(defaults.integer(forKey: Self.daysKey) + 1, forKey: Self.daysKey)
        refresh()
    }

    /// A session that had connected closed.
    public func sessionEnded() {
        defaults.set(defaults.integer(forKey: Self.sessionsKey) + 1, forKey: Self.sessionsKey)
        refresh()
    }

    // MARK: Answers

    /// The system was asked to show its review prompt. It is never asked again, whether or not it
    /// showed one: the system decides that and does not say.
    public func reviewRequested() {
        defaults.set(true, forKey: Self.reviewRequestedKey)
        refresh()
    }

    /// Starts again as after `sessions` sessions on one day: the review has been asked for only if
    /// they were enough for it. For tests.
    public func setSessionCount(_ sessions: Int) {
        defaults.set(sessions, forKey: Self.sessionsKey)
        defaults.set(0, forKey: Self.daysKey)
        defaults.removeObject(forKey: Self.lastDayKey)
        defaults.set(sessions >= thresholds.review, forKey: Self.reviewRequestedKey)
        refresh()
    }

    private func refresh() {
        guard isEnabled else { return }
        let sessions = defaults.integer(forKey: Self.sessionsKey)
        let days = defaults.integer(forKey: Self.daysKey)
        let review = max(sessions, days) >= thresholds.review && !defaults.bool(forKey: Self.reviewRequestedKey)
        // Assigned only on a change, so that the views watching it are not woken by every session.
        if review != isReviewDue { isReviewDue = review }
    }
}
