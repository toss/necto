//
//  Copyright (c) 2026 Viva Republica, Inc.
//

import Foundation

/// Tells one Necto installation from another, for plugins that count their use.
///
/// A random value made on first use and kept with the other preferences, so it lasts
/// as long as they do and can be thrown away with them. Never derived from hardware:
/// every plugin and every connected app is told it.
enum NectoInstallationID {
    static let key = "installationID"

    static func current(in defaults: UserDefaults = .standard) -> String {
        if let stored = defaults.string(forKey: key), UUID(uuidString: stored) != nil {
            return stored
        }
        let made = UUID().uuidString.lowercased()
        defaults.set(made, forKey: key)
        return made
    }
}
