//
//  Copyright (c) 2026 Viva Republica, Inc.
//

import Foundation
import OSLog

@MainActor
struct NectoPluginSidebarStore {
    enum Kind: String, CaseIterable, Sendable {
        case desktop
        case device

        var sectionKey: String {
            switch self {
            case .desktop: "desktopPluginSidebarSection"
            case .device: "devicePluginSidebarSection"
            }
        }

        var legacyOrderKey: String {
            switch self {
            case .desktop: "pluginOrder"
            case .device: "devicePluginOrder"
            }
        }
    }

    private static let logger = Logger(subsystem: "Necto", category: "PluginSidebar")
    let defaults: UserDefaults

    func load(_ kind: Kind) throws -> NectoPluginSidebarSection {
        if let value = defaults.object(forKey: kind.sectionKey) {
            if let data = value as? Data,
               let section = try? JSONDecoder().decode(NectoPluginSidebarSection.self, from: data) {
                return section
            }

            // An existing section has already taken precedence over the legacy order.
            Self.logger.warning("Resetting the unreadable \(kind.rawValue, privacy: .public) plugin sidebar layout.")
            let reset = NectoPluginSidebarSection()
            try save(reset, for: kind)
            return reset
        }

        let legacyOrder = defaults.stringArray(forKey: kind.legacyOrderKey) ?? []
        let ids = Self.uniqueIDs(legacyOrder)
        let migrated = try NectoPluginSidebarSection(items: ids.map { .plugin($0) })
        try save(migrated, for: kind)
        return migrated
    }

    func save(_ section: NectoPluginSidebarSection, for kind: Kind) throws {
        let data = try JSONEncoder().encode(section)
        defaults.set(data, forKey: kind.sectionKey)
    }

    private static func uniqueIDs(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }
}
