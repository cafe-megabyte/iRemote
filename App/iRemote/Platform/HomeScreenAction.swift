// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit

/// The app icon's own menu item: opening the app without the connection it otherwise begins with.
@MainActor
enum HomeScreenAction {
    private static let openWithoutConnecting = "de.cafe-megabyte.iRemote.open-without-connecting"
    /// The app was opened from the item, and has not asked about it yet.
    private static var declinesConnection = false

    /// Shows the item only while there is a connection to leave out.
    static func update(connectsAtLaunch: Bool) {
        UIApplication.shared.shortcutItems = connectsAtLaunch ? [
            UIApplicationShortcutItem(
                type: openWithoutConnecting, localizedTitle: String(localized: "Open Without Connecting"), localizedSubtitle: nil,
                icon: UIApplicationShortcutIcon(systemImageName: "square.grid.2x2")
            ),
        ] : []
    }

    /// Whether the app was opened from the item. The answer holds for that one opening.
    static func takeDeclinedConnection() -> Bool {
        defer { declinesConnection = false }
        return declinesConnection
    }

    fileprivate static func opened(with item: UIApplicationShortcutItem?) {
        if item?.type == openWithoutConnecting { declinesConnection = true }
    }
}

/// Sees which of the icon's menu items launched the app, which SwiftUI does not tell.
final class AppDelegate: NSObject, UIApplicationDelegate {
    private var hasConnectedScene = false

    func application(
        _ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        if !hasConnectedScene {
            hasConnectedScene = true
            HomeScreenAction.opened(with: options.shortcutItem)
        }
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        if session.role == .windowApplication { configuration.delegateClass = SceneDelegate.self }
        return configuration
    }
}

/// Sees which of the icon's menu items brought the running app back.
final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(
        _ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void
    ) {
        HomeScreenAction.opened(with: shortcutItem)
        completionHandler(true)
    }
}
