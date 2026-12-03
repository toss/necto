//
//  Copyright (c) 2026 Viva Republica, Inc.
//

import Foundation

/// The arrangement of one sidebar section, independent of which plugins are available.
struct NectoPluginSidebarSection: Equatable, Sendable {
    enum Item: Codable, Equatable, Identifiable, Sendable {
        enum ID: Hashable, Sendable {
            case plugin(String)
            case folder(UUID)
        }

        case plugin(String)
        case folder(Folder)

        var id: ID {
            switch self {
            case .plugin(let id): .plugin(id)
            case .folder(let folder): .folder(folder.id)
            }
        }

        var isFolder: Bool {
            if case .folder = self { return true }
            return false
        }

        private enum CodingKeys: String, CodingKey {
            case pluginID
            case folder
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            if container.contains(.pluginID), !container.contains(.folder) {
                self = .plugin(try container.decode(String.self, forKey: .pluginID))
            } else if container.contains(.folder), !container.contains(.pluginID) {
                self = .folder(try container.decode(Folder.self, forKey: .folder))
            } else {
                throw DecodingError.dataCorrupted(.init(
                    codingPath: decoder.codingPath, debugDescription: "A sidebar item must have one plugin ID or folder."
                ))
            }
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case .plugin(let id): try container.encode(id, forKey: .pluginID)
            case .folder(let folder): try container.encode(folder, forKey: .folder)
            }
        }
    }

    enum InsertionPosition: Sendable {
        case before
        case after
    }

    enum MoveDestination: Sendable {
        case into(parentID: UUID?)
        case beside(Item.ID, position: InsertionPosition, parentID: UUID?)

        var parentID: UUID? {
            switch self {
            case .into(let parentID), .beside(_, _, let parentID): parentID
            }
        }

        func insertionIndex(in ids: [Item.ID]) -> Int? {
            switch self {
            case .into(let parentID):
                return parentID == nil ? ids.endIndex : ids.startIndex
            case .beside(let anchor, let position, _):
                guard let index = ids.firstIndex(of: anchor) else { return nil }
                return position == .before ? index : index + 1
            }
        }
    }

    struct Folder: Codable, Equatable, Sendable {
        let id: UUID
        var name: String
        var pluginIDs: [String]
        var isCollapsed: Bool

        init(id: UUID = UUID(), name: String, pluginIDs: [String] = [], isCollapsed: Bool = false) {
            self.id = id
            self.name = name
            self.pluginIDs = pluginIDs
            self.isCollapsed = isCollapsed
        }
    }

    enum ValidationError: Error, Equatable, CustomStringConvertible {
        case emptyFolderName
        case invalidFolderNameCharacters
        case duplicateFolderName
        case duplicateFolderID
        case duplicatePluginID
        case folderMustStayAtRoot
        case foldersMustStayAbovePlugins
        case parentFolderNotFound
        case folderNotFound

        var description: String {
            switch self {
            case .emptyFolderName: "A folder name cannot be empty."
            case .invalidFolderNameCharacters: "A folder name cannot contain line breaks, tabs or control characters."
            case .duplicateFolderName: "A folder already has that name in this section."
            case .duplicateFolderID: "A folder ID appears more than once in this section."
            case .duplicatePluginID: "A plugin ID appears more than once in this section."
            case .folderMustStayAtRoot: "Folders can only be placed at the section root."
            case .foldersMustStayAbovePlugins: "Folders stay above the plugins at the section root."
            case .parentFolderNotFound: "The parent folder does not exist in this section."
            case .folderNotFound: "The folder does not exist in this section."
            }
        }
    }

    /// Folders always come before the root plugins. The device layout is shared by apps
    /// that carry different plugins, and a folder placed between plugins would appear at a
    /// different height in each of them.
    private(set) var items: [Item]

    init() {
        items = []
    }

    init(items: [Item]) throws {
        var folderIDs = Set<UUID>()
        var folderNames = Set<String>()
        var pluginIDs = Set<String>()
        self.items = Self.foldersFirst(try items.map { item in
            switch item {
            case .plugin(let id):
                guard pluginIDs.insert(id).inserted else { throw ValidationError.duplicatePluginID }
                return item
            case .folder(var folder):
                guard folderIDs.insert(folder.id).inserted else { throw ValidationError.duplicateFolderID }
                folder.name = folder.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !folder.name.isEmpty else { throw ValidationError.emptyFolderName }
                guard !folder.name.unicodeScalars.contains(where: {
                    $0.properties.generalCategory == .control || CharacterSet.newlines.contains($0)
                }) else { throw ValidationError.invalidFolderNameCharacters }
                guard folderNames.insert(folder.name).inserted else { throw ValidationError.duplicateFolderName }
                for id in folder.pluginIDs {
                    guard pluginIDs.insert(id).inserted else { throw ValidationError.duplicatePluginID }
                }
                return .folder(folder)
            }
        })
    }

    /// Keeps each kind's own order, so a saved layout that mixed them reads the same way.
    private static func foldersFirst(_ items: [Item]) -> [Item] {
        items.filter(\.isFolder) + items.filter { !$0.isFolder }
    }

    private var folderCount: Int {
        items.prefix(while: \.isFolder).count
    }

    var hasFolders: Bool {
        items.contains { item in
            if case .folder = item { return true }
            return false
        }
    }

    var pluginIDs: [String] {
        items.flatMap { item in
            switch item {
            case .plugin(let id): [id]
            case .folder(let folder): folder.pluginIDs
            }
        }
    }

    func availablePluginIDsInOrder(activePluginIDs: [String], disabledPluginIDs: [String]) -> [String] {
        let availableIDs = activePluginIDs + disabledPluginIDs
        var remaining = Set(availableIDs)
        // Saved placements come first, including children of collapsed folders.
        return (pluginIDs + availableIDs).filter { remaining.remove($0) != nil }
    }

    func folder(withID id: UUID) -> Folder? {
        folderPlacement(id)?.folder
    }

    func location(of id: Item.ID) -> (item: Item, parentID: UUID?)? {
        if let item = items.first(where: { $0.id == id }) { return (item, nil) }
        if case .plugin(let pluginID) = id, let parent = parentFolder(containing: pluginID) {
            return (.plugin(pluginID), parent.id)
        }
        return nil
    }

    private func folderPlacement(_ id: UUID) -> (index: Int, folder: Folder)? {
        guard let index = items.firstIndex(where: { $0.id == .folder(id) }),
              case .folder(let folder) = items[index] else { return nil }
        return (index, folder)
    }

    private func parentFolder(containing pluginID: String) -> Folder? {
        for item in items {
            if case .folder(let folder) = item, folder.pluginIDs.contains(pluginID) {
                return folder
            }
        }
        return nil
    }

    func isVisible(hasAvailablePlugins: Bool) -> Bool {
        hasAvailablePlugins || hasFolders
    }

    @discardableResult
    mutating func createFolder(named name: String) throws -> UUID {
        let folder = Folder(name: name)
        self = try Self(items: items + [.folder(folder)])
        return folder.id
    }

    @discardableResult
    mutating func createFolder(defaultName: String) throws -> UUID {
        let names = Set(items.compactMap { item -> String? in
            guard case .folder(let folder) = item else { return nil }
            return folder.name
        })
        let baseName = defaultName.trimmingCharacters(in: .whitespacesAndNewlines)
        var name = baseName
        var suffix = 2
        while names.contains(name) {
            name = "\(baseName) \(suffix)"
            suffix += 1
        }
        return try createFolder(named: name)
    }

    mutating func renameFolder(_ id: UUID, to name: String) throws {
        guard let (index, original) = folderPlacement(id) else { throw ValidationError.folderNotFound }
        var folder = original
        folder.name = name
        var updatedItems = items
        updatedItems[index] = .folder(folder)
        self = try Self(items: updatedItems)
    }

    /// The folder's plugins become the first root plugins, the nearest place below the folders.
    mutating func deleteFolder(_ id: UUID) throws {
        guard let (index, folder) = folderPlacement(id) else { throw ValidationError.folderNotFound }
        items.remove(at: index)
        items.insert(contentsOf: folder.pluginIDs.map(Item.plugin), at: folderCount)
    }

    mutating func toggleFolder(_ id: UUID) throws {
        guard let (index, original) = folderPlacement(id) else { throw ValidationError.folderNotFound }
        var folder = original
        folder.isCollapsed.toggle()
        items[index] = .folder(folder)
    }

    func revealingPlugin(_ id: String) -> Self? {
        guard let folder = parentFolder(containing: id), folder.isCollapsed else { return nil }
        var revealed = self
        try? revealed.toggleFolder(folder.id)
        return revealed
    }

    mutating func movePluginToRoot(_ id: String) throws -> Bool {
        guard let folder = parentFolder(containing: id) else { return false }
        return try move(.plugin(id), from: folder.id, to: .into(parentID: nil))
    }

    mutating func movePluginToEnd(_ id: String, unplacedRootPluginIDs: [String]) throws -> Bool {
        if let parent = parentFolder(containing: id) {
            return try move(.plugin(id), from: parent.id, to: .beside(
                .plugin(parent.pluginIDs.last ?? id), position: .after, parentID: parent.id
            ))
        }

        // Preserve the visible fallback order before moving a root plugin past it.
        var updated = self
        updated.appendUnplacedRootPlugins(unplacedRootPluginIDs)
        updated.items.removeAll { $0.id == .plugin(id) }
        updated.items.append(.plugin(id))
        guard updated != self else { return false }
        self = updated
        return true
    }

    mutating func reorder(
        _ source: Item.ID,
        relativeTo anchor: Item.ID,
        position: InsertionPosition,
        in parentID: UUID?,
        unplacedRootPluginIDs: [String] = []
    ) throws -> Bool {
        try move(
            source, from: parentID, to: .beside(anchor, position: position, parentID: parentID),
            unplacedRootPluginIDs: unplacedRootPluginIDs
        )
    }

    mutating func move(
        _ source: Item.ID,
        from sourceParentID: UUID?,
        to destination: MoveDestination,
        unplacedRootPluginIDs: [String] = [],
        revealParent: Bool = true
    ) throws -> Bool {
        if case .folder = source, destination.parentID != nil { throw ValidationError.folderMustStayAtRoot }
        if case .beside(let anchor, _, _) = destination, source == anchor { return false }

        var updated = self
        if destination.parentID == nil {
            updated.appendUnplacedRootPlugins(unplacedRootPluginIDs)
        } else if sourceParentID == nil, case .plugin(let id) = source, unplacedRootPluginIDs.contains(id) {
            updated.appendUnplacedRootPlugins([id])
        }
        // Do not save implicit root positions when a move leaves the order unchanged.
        let original = updated

        let moved: Item
        if let sourceParentID {
            guard case .plugin(let id) = source,
                  let (folderIndex, originalFolder) = updated.folderPlacement(sourceParentID),
                  let pluginIndex = originalFolder.pluginIDs.firstIndex(of: id) else { return false }
            var folder = originalFolder
            folder.pluginIDs.remove(at: pluginIndex)
            updated.items[folderIndex] = .folder(folder)
            moved = .plugin(id)
        } else {
            guard let index = updated.items.firstIndex(where: { $0.id == source }) else { return false }
            moved = updated.items.remove(at: index)
        }

        if let parentID = destination.parentID {
            guard case .plugin(let id) = moved,
                  let (folderIndex, originalFolder) = updated.folderPlacement(parentID),
                  let index = destination.insertionIndex(in: originalFolder.pluginIDs.map(Item.ID.plugin))
            else { return false }
            var folder = originalFolder
            folder.pluginIDs.insert(id, at: index)
            if case .into = destination, revealParent { folder.isCollapsed = false }
            updated.items[folderIndex] = .folder(folder)
        } else {
            guard var index = destination.insertionIndex(in: updated.items.map(\.id)) else { return false }
            let folders = updated.folderCount
            // Without an anchor a folder goes after the other folders, not after the plugins.
            if case .into = destination, moved.isFolder { index = folders }
            guard moved.isFolder ? index <= folders : index >= folders else {
                throw ValidationError.foldersMustStayAbovePlugins
            }
            updated.items.insert(moved, at: index)
        }

        guard updated != original else { return false }
        self = updated
        return true
    }

    private mutating func appendUnplacedRootPlugins(_ unplaced: [String]) {
        guard !unplaced.isEmpty else { return }
        var placed = Set(pluginIDs)
        for id in unplaced where placed.insert(id).inserted {
            items.append(.plugin(id))
        }
    }
}

extension NectoPluginSidebarSection: Codable {
    private enum CodingKeys: String, CodingKey {
        case items
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(items: container.decode([Item].self, forKey: .items))
    }
}
