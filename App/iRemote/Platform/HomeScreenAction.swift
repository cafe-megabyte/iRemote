// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit

/// The app icon's own menu item: opening the app without the connection it otherwise begins with.
@MainActor
enum HomeScreenAction {
    private static let openWithoutConnecting = "de.cafe-megabyte.iRemote.open-without-connecting"
    /// The app was launched from the item.
    private(set) static var declinesConnection = false

    /// Shows the item only while there is a connection to leave out.
    static func update(connectsAtLaunch: Bool) {
        UIApplication.shared.shortcutItems = connectsAtLaunch ? [
            UIApplicationShortcutItem(
                type: openWithoutConnecting, localizedTitle: String(localized: "Open Without Connecting"), localizedSubtitle: nil,
                icon: UIApplicationShortcutIcon(systemImageName: "square.grid.2x2")
            ),
        ] : []
    }

    fileprivate static func launched(with item: UIApplicationShortcutItem?) {
        if item?.type == openWithoutConnecting { declinesConnection = true }
    }
}

/// Sees which of the icon's menu items launched the app, which SwiftUI does not tell. In an app that
/// is already running the item only brings it to the front, which the system does.
final class AppDelegate: NSObject, UIApplicationDelegate {
    private var hasConnectedScene = false

    func application(
        _ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        if !hasConnectedScene {
            hasConnectedScene = true
            HomeScreenAction.launched(with: options.shortcutItem)
        }
        return UISceneConfiguration(name: nil, sessionRole: session.role)
    }
}
