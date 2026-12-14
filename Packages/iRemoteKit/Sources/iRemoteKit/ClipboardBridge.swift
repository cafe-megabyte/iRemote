// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Observation
import RemoteDesktopCore

/// How the clipboards of this device and the remote computer are kept in step. App-wide, chosen in
/// Settings, read when a session opens.
public enum ClipboardMode: String, Sendable, Hashable, Codable, CaseIterable {
    /// The default. What the remote computer copies arrives here by itself; what this device copies
    /// goes over when the user pastes it (the paste control, or ⌘V on a hardware keyboard). iOS hands
    /// the clipboard over for those without asking.
    case explicit
    /// As `explicit`, and in addition whatever this device copies is sent as soon as iRemote sees it.
    /// Reading the clipboard without a paste gesture makes iOS ask "Allow Paste?" each time the
    /// contents came from another app. Contents marked as concealed (passwords) are never sent this
    /// way, nor are those that Universal Clipboard brought here.
    case automatic
    /// Nothing is shared in either direction.
    case off

    public var title: String {
        switch self {
        case .explicit: String(localized: "When You Paste", bundle: #bundle)
        case .automatic: String(localized: "Automatically", bundle: #bundle)
        case .off: String(localized: "Off", bundle: #bundle)
        }
    }
}

/// Type identifiers iRemote looks for on the local pasteboard.
public enum PasteboardType {
    /// Set by password managers on what they copy: the item must not be synced or shown.
    public static let concealed = "org.nspasteboard.ConcealedType"
    /// Set by the system on what Universal Clipboard brought here from another device.
    public static let universalClipboard = "com.apple.is-remote-clipboard"
}

/// The clipboard side of one session: carries remote copies to this device, notices when this
/// device's clipboard changes, and — in ``ClipboardMode/automatic`` — sends those changes.
///
/// Echoes are suppressed in both directions: what iRemote itself wrote to the local pasteboard never
/// counts as a local change (so it is neither flagged nor sent back), and a remote offer that only
/// repeats what was just sent from here is not written again. A Mac also announces its clipboard
/// again, unchanged, after clicks and copy shortcuts; such a repeat never replaces what this device
/// holds, which may have been copied since. What the remote clipboard held when the session opened
/// counts as known, so its first announcement is a repeat too.
///
/// On a session that is not encrypted, ``ClipboardMode/automatic`` acts as
/// ``ClipboardMode/explicit``: what is copied here (passwords included) crosses the network only
/// when the user pastes it.
@MainActor
@Observable
public final class ClipboardBridge {
    public let mode: ClipboardMode
    /// This device's clipboard has changed since iRemote last sent it or wrote to it. Drives the dot on
    /// the paste control.
    public private(set) var hasUnsentChange = false
    /// The session can take this device's clipboard right now.
    public private(set) var isAvailable = false
    /// What this device copies is sent without a paste: ``ClipboardMode/automatic`` on an
    /// encrypted session.
    public private(set) var sendsAutomatically = false
    /// How many times this device's clipboard has been sent, for accessibility and tests.
    @ObservationIgnored public private(set) var sendCount = 0

    @ObservationIgnored private let pasteboard: any LocalPasteboard
    @ObservationIgnored private let clock: any AppClock
    @ObservationIgnored private let pollInterval: Duration
    @ObservationIgnored private var sync: (any ClipboardSync)?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    /// The local change count that needs no attention: the one iRemote wrote or sent last. A write
    /// raises the count by one before it returns, and it does not move afterwards (measured on an
    /// iPhone Duo with iOS 27.1 and in the simulator), so the count read right after
    /// iRemote's own write is the whole of it: any later change is the user's.
    @ObservationIgnored private var acknowledgedChangeCount: Int?
    /// True while iRemote is writing remote contents locally; the change that causes is not the user's.
    @ObservationIgnored private var isWriting = false
    /// Counts iRemote's writes. A look at the change count that one of them overtook answers
    /// with the count from before it, which is no change of the user's.
    @ObservationIgnored private var writes = 0
    /// A private pasteboard type, new for each write, that iRemote's last write carries. The
    /// change count an app sees can move after its own write with nothing new on the clipboard:
    /// it catches up late with writes made in other processes before (seen in the iOS 27.0
    /// simulator, after the test runner's writes). While the stamp is there, the contents are
    /// still iRemote's.
    @ObservationIgnored private var ownStamp: String?
    @ObservationIgnored private var lastSent: [ClipboardItem]?
    /// What the remote clipboard is known to hold, as the remote computer delivered it; kept
    /// across reconnects, which deliver the remote clipboard again.
    @ObservationIgnored private var lastRemote: [ClipboardItem]?
    /// What the local clipboard held at a change count, as iRemote last wrote it there.
    @ObservationIgnored private var lastWritten: (items: [ClipboardItem], changeCount: Int)?
    @ObservationIgnored private var isActive = true
    /// Counts connections so that work started for an old one is dropped.
    @ObservationIgnored private var generation = 0

    init(mode: ClipboardMode, pasteboard: any LocalPasteboard, clock: any AppClock, pollInterval: Duration) {
        self.mode = mode
        self.pasteboard = pasteboard
        self.clock = clock
        self.pollInterval = pollInterval
        guard mode != .off else { return }
        // What is on the clipboard when the session opens is not news. Read now, well before the
        // connection is up, so a copy made just after connecting still counts as a change.
        Task { [weak self, pasteboard] in
            let count = await pasteboard.changeCount
            guard let self, self.acknowledgedChangeCount == nil else { return }
            self.acknowledgedChangeCount = count
        }
    }

    /// A session connected, with clipboard sharing or without. `isEncrypted`: nothing on the way
    /// can read what is sent (the protocol encrypts, or a tunnel does).
    func connected(_ sync: (any ClipboardSync)?, isEncrypted: Bool) {
        disconnected()
        guard mode != .off, let sync else { return }
        self.sync = sync
        isAvailable = true
        sendsAutomatically = mode == .automatic && isEncrypted
        let token = generation
        tasks.append(Task { [weak self] in
            let offers = sync.remoteOffers()
            await self?.learnRemoteContents(from: sync, token: token)
            for await offer in offers {
                guard let self, self.generation == token else { return }
                await self.receive(offer, token: token)
            }
        })
        tasks.append(Task { [weak self, clock, pollInterval] in
            // Other apps change the clipboard without telling anyone; the change count is cheap to
            // read and never makes iOS ask for permission.
            while !Task.isCancelled {
                try? await clock.sleep(for: pollInterval)
                guard let self, self.generation == token, !Task.isCancelled else { return }
                await self.checkLocalPasteboard()
            }
        })
    }

    func disconnected() {
        generation += 1
        for task in tasks { task.cancel() }
        tasks.removeAll()
        sync = nil
        isAvailable = false
        sendsAutomatically = false
        hasUnsentChange = false
        isWriting = false
    }

    /// Whether the app is in the foreground. Nothing is read from the clipboard in the background.
    func setActive(_ active: Bool) {
        isActive = active
        if active { Task { await checkLocalPasteboard() } }
    }

    /// Notes what the remote clipboard holds as the session opens, without writing it here: only
    /// then can an announcement of the same contents be told from a copy.
    private func learnRemoteContents(from sync: any ClipboardSync, token: Int) async {
        guard lastRemote == nil, lastSent == nil, let items = try? await sync.remoteContents(),
              generation == token, lastRemote == nil, lastSent == nil else { return }
        lastRemote = items
    }

    private func receive(_ offer: RemoteClipboardOffer, token: Int) async {
        let knownBefore = lastRemote, sendsBefore = sendCount
        guard let items = try? await offer.load(), !items.isEmpty, generation == token else { return }
        // Asked for before something was sent from here, and since replaced by it.
        if sendCount != sendsBefore, items == knownBefore { return }
        // A repeat of the remote clipboard is not news: what this device holds is either the same
        // or was copied here, and must stay.
        let isRepeat = items == lastRemote
        lastRemote = items
        if isRepeat, await !pasteboard.isEmpty { return }
        let converted = await Task.detached(priority: .userInitiated) { ClipboardConversion.incoming(items) }.value
        guard generation == token, !converted.isEmpty else { return }
        // A server that announces our own write as a change of its clipboard would otherwise bounce
        // it straight back.
        if let lastSent, Self.isEcho(converted, of: lastSent) { return }
        if let lastWritten, lastWritten.items == converted, await pasteboard.changeCount == lastWritten.changeCount { return }
        isWriting = true
        writes += 1
        let stamp = "de.cafe-megabyte.iRemote.write.\(UUID().uuidString)"
        var stamped = converted
        stamped[0].representations[stamp] = Data([1])
        // Kept off Universal Clipboard: it came from another computer, not from this person's devices.
        let count = await pasteboard.write(stamped, localOnly: true)
        isWriting = false
        ownStamp = stamp
        guard generation == token else { return }
        acknowledgedChangeCount = count
        lastWritten = (converted, count)
        lastSent = nil
        hasUnsentChange = false
    }

    /// Whether `received` is what was sent from here. A Mac adds types of its own to what it was
    /// given (a text comes back in UTF-16 and as traditional Mac text too), so only the types that
    /// were sent are compared.
    private static func isEcho(_ received: [ClipboardItem], of sent: [ClipboardItem]) -> Bool {
        received.count == sent.count && zip(received, sent).allSatisfy { received, sent in
            sent.representations.allSatisfy { received.representations[$0.key] == $0.value }
        }
    }

    /// Looks at the local change count; flags a change, and in automatic mode sends it.
    public func checkLocalPasteboard() async {
        guard let sync, isActive, !isWriting else { return }
        let token = generation, writesBefore = writes
        let count = await pasteboard.changeCount
        guard generation == token, !isWriting, writes == writesBefore, let acknowledged = acknowledgedChangeCount, count != acknowledged else { return }
        if let ownStamp, await pasteboard.contains(ownStamp) {
            if generation == token, !isWriting, writes == writesBefore { acknowledgedChangeCount = count }
            return
        }
        guard generation == token, !isWriting, writes == writesBefore else { return }
        guard sendsAutomatically else {
            hasUnsentChange = true
            return
        }
        // Whatever happens next, this change has had its turn: a refused paste prompt must not come
        // back every second.
        acknowledgedChangeCount = count
        // Universal Clipboard brings back whatever a Mac on the same Apple Account was just sent:
        // sending that again would never end.
        let isConcealed = await pasteboard.isConcealed
        let cameFromAnotherDevice = await pasteboard.contains(PasteboardType.universalClipboard)
        if isConcealed || cameFromAnotherDevice {
            // Never sent by itself; the user can still paste it on purpose.
            hasUnsentChange = true
            return
        }
        let items = await pasteboard.read()
        guard generation == token, !items.isEmpty else { return }
        do {
            try await sync.sendToRemote(items)
            sendCount += 1
            guard generation == token else { return }
            noteSent(items)
            hasUnsentChange = false
        } catch {
            hasUnsentChange = true
        }
    }

    /// Puts items on the remote clipboard because the user pasted them. They are what the local
    /// clipboard holds now, so the dot goes out.
    func sendPasted(_ items: [ClipboardItem]) async throws {
        guard let sync else { throw CancellationError() }
        let token = generation
        let count = await pasteboard.changeCount
        try await sync.sendToRemote(items)
        sendCount += 1
        guard generation == token else { return }
        noteSent(items)
        acknowledgedChangeCount = count
        hasUnsentChange = false
    }

    /// The remote clipboard now holds `items`: whatever it delivers next, even what it held
    /// before, is a change there.
    private func noteSent(_ items: [ClipboardItem]) {
        lastSent = items
        lastRemote = nil
    }

    /// Sends whatever the local clipboard holds. Reading it this way may make iOS ask first.
    func sendCurrentContents() async {
        guard sync != nil else { return }
        let items = await pasteboard.read()
        guard !items.isEmpty else { return }
        try? await sendPasted(items)
    }
}
