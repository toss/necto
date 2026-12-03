//
//  Copyright (c) 2026 Viva Republica, Inc.
//

import Foundation
import Testing

extension NectoPluginSidebarSection {
    func visibleSiblings(activePluginIDs: [String], disabledPluginIDs: [String]) -> [UUID?: [Row]] {
        Dictionary(grouping: visibleRows(activePluginIDs: activePluginIDs, disabledPluginIDs: disabledPluginIDs), by: \.parentID)
    }
}

@Suite("Plugin sidebar expanded folders")
struct NectoPluginSidebarDisclosureTests {
    typealias Section = NectoPluginSidebarSection

    @Test("Expanded folders keep visible children and disabled rows under their saved parents")
    func visibleSiblings() throws {
        let closed = Section.Folder(name: "Closed", pluginIDs: ["closed"], isCollapsed: true)
        let unavailable = Section.Folder(name: "Unavailable", pluginIDs: ["missing"])
        let tools = Section.Folder(name: "Tools", pluginIDs: [
            "hidden", "off", "visible",
        ])
        let section = try Section(items: [.folder(closed), .folder(unavailable), .folder(tools), .plugin("root-off")])
        let siblings = section.visibleSiblings(
            activePluginIDs: ["closed", "visible"], disabledPluginIDs: ["off", "root-off"]
        )

        #expect(siblings[nil]?.map(\.id) == [.folder(closed.id), .folder(unavailable.id), .folder(tools.id), .plugin("root-off")])
        #expect(siblings[nil]?.last?.isDimmed == true)
        #expect(siblings[closed.id] == nil)
        let children = try #require(siblings[tools.id])
        #expect(children.map(\.id) == [.plugin("off"), .plugin("visible")])
        #expect(children.filter(\.isDimmed).map(\.id) == [.plugin("off")])
        #expect(section.folder(withID: unavailable.id) == unavailable)
    }

    @Test("A folder reorder past an expanded folder anchors to that folder rather than its last child")
    func insertAfterExpandedSibling() throws {
        let folder = Section.Folder(name: "Tools", pluginIDs: ["child"])
        let other = Section.Folder(name: "Other")
        var section = try Section(items: [.folder(folder), .folder(other), .plugin("hidden"), .plugin("end")])
        let rows = section.visibleRows(activePluginIDs: ["child", "end"], disabledPluginIDs: [])
        #expect(rows.map(\.id) == [.folder(folder.id), .plugin("child"), .folder(other.id), .plugin("end")])

        let insertion = try #require(Section.insertion(from: [0], to: 3, in: rows))
        #expect(insertion.anchor.id == .folder(other.id))
        #expect(try section.reorder(
            insertion.source.id,
            relativeTo: insertion.anchor.id,
            position: insertion.position,
            in: insertion.source.parentID
        ))
        #expect(section.items == [.folder(other), .folder(folder), .plugin("hidden"), .plugin("end")])
    }

    @Test("A folder reorder keeps to the gaps beside its own plugins and preserves hidden child order")
    func insertAmongFolderPlugins() throws {
        let folder = Section.Folder(name: "Tools", pluginIDs: ["a", "hidden", "b"])
        var section = try Section(items: [.folder(folder), .plugin("other"), .plugin("end")])
        let rows = section.visibleRows(activePluginIDs: ["other", "a", "b", "end"], disabledPluginIDs: [])
        #expect(rows.map(\.id) == [.folder(folder.id), .plugin("a"), .plugin("b"), .plugin("other"), .plugin("end")])

        // Outside the folder, or beside the row's own place.
        for destination in [0, 1, 2, 4, 5, 6] {
            #expect(Section.insertion(from: [1], to: destination, in: rows) == nil)
        }
        let upward = try #require(Section.insertion(from: [2], to: 1, in: rows))
        #expect(upward.anchor.id == .plugin("a") && upward.position == .before)
        let insertion = try #require(Section.insertion(from: [1], to: 3, in: rows))
        #expect(try section.reorder(
            insertion.source.id,
            relativeTo: insertion.anchor.id,
            position: insertion.position,
            in: insertion.source.parentID
        ))
        #expect(section.pluginIDs == ["hidden", "b", "a", "other", "end"])
    }

    @Test("Root rows use the gaps around an expanded folder's plugins, not the ones between them")
    func insertAroundExpandedPlugins() throws {
        let first = Section.Folder(name: "First", pluginIDs: ["x", "y"])
        let second = Section.Folder(name: "Second", pluginIDs: ["z"])
        let section = try Section(items: [.folder(first), .folder(second), .plugin("a"), .plugin("b")])
        let rows = section.visibleRows(activePluginIDs: ["a", "x", "y", "b", "z"], disabledPluginIDs: [])
        #expect(rows.map(\.id) == [
            .folder(first.id), .plugin("x"), .plugin("y"), .folder(second.id), .plugin("z"), .plugin("a"), .plugin("b"),
        ])

        func order(_ source: Int, _ destination: Int) throws -> [Section.Item.ID]? {
            guard let move = Section.insertion(from: [source], to: destination, in: rows) else { return nil }
            var moved = section
            guard try moved.reorder(
                move.source.id, relativeTo: move.anchor.id, position: move.position, in: move.source.parentID
            ) else { return nil }
            return moved.items.map(\.id)
        }
        let a = Section.Item.ID.plugin("a"), b = Section.Item.ID.plugin("b")
        let one = Section.Item.ID.folder(first.id), two = Section.Item.ID.folder(second.id)

        // Below the second folder's header and below its last plugin both follow that folder.
        #expect(try order(0, 4) == [two, one, a, b])
        #expect(try order(0, 5) == [two, one, a, b])
        #expect(try order(3, 0) == [two, one, a, b])
        // Between a folder's own plugins, or past them onto its own place.
        #expect(try order(0, 2) == nil)
        #expect(try order(0, 3) == nil)
        #expect(try order(6, 5) == [one, two, b, a])
        #expect(try order(5, 7) == [one, two, b, a])
        #expect(try order(1, 3) != nil)
        // Another folder's plugins are not siblings either.
        #expect(try order(1, 5) == nil)
    }

    @Test("Native moves never put a root plugin above a folder or a folder below a root plugin")
    func keepFoldersAbovePlugins() throws {
        let first = Section.Folder(name: "First", pluginIDs: ["x"])
        let second = Section.Folder(name: "Second")
        let section = try Section(items: [.folder(first), .folder(second), .plugin("a"), .plugin("b")])
        let rows = section.visibleRows(activePluginIDs: ["x", "a", "b"], disabledPluginIDs: [])
        #expect(rows.map(\.id) == [.folder(first.id), .plugin("x"), .folder(second.id), .plugin("a"), .plugin("b")])

        for destination in [0, 1, 2, 3] {
            #expect(Section.insertion(from: [4], to: destination, in: rows)?.anchor.id != .folder(second.id))
            #expect(Section.insertion(from: [3], to: destination, in: rows) == nil)
        }
        #expect(Section.insertion(from: [4], to: 3, in: rows)?.anchor.id == .plugin("a"))
        for destination in [4, 5] {
            #expect(Section.insertion(from: [0], to: destination, in: rows) == nil)
            #expect(Section.insertion(from: [2], to: destination, in: rows) == nil)
        }
        #expect(Section.insertion(from: [0], to: 3, in: rows)?.anchor.id == .folder(second.id))
        #expect(Section.insertion(from: [2], to: 0, in: rows)?.anchor.id == .folder(first.id))
    }
}
