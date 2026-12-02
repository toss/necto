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

    @Test("A root reorder after an expanded folder anchors to the folder rather than its last child")
    func insertAfterExpandedSibling() throws {
        let folder = Section.Folder(name: "Tools", pluginIDs: ["child"])
        var section = try Section(items: [.plugin("move"), .folder(folder), .plugin("hidden"), .plugin("end")])
        let rows = section.visibleRows(activePluginIDs: ["move", "child", "end"], disabledPluginIDs: [])

        let insertion = try #require(Section.insertion(from: [0], to: 3, in: rows))
        #expect(insertion.anchor.id == .folder(folder.id))
        #expect(try section.reorder(
            insertion.source.id,
            relativeTo: insertion.anchor.id,
            position: insertion.position,
            in: insertion.source.parentID
        ))
        #expect(section.items == [.folder(folder), .plugin("move"), .plugin("hidden"), .plugin("end")])
    }

    @Test("A folder reorder keeps to the gaps beside its own plugins and preserves hidden child order")
    func insertAmongFolderPlugins() throws {
        let folder = Section.Folder(name: "Tools", pluginIDs: ["a", "hidden", "b"])
        var section = try Section(items: [.plugin("other"), .folder(folder), .plugin("end")])
        let rows = section.visibleRows(activePluginIDs: ["other", "a", "b", "end"], disabledPluginIDs: [])
        #expect(rows.map(\.id) == [.plugin("other"), .folder(folder.id), .plugin("a"), .plugin("b"), .plugin("end")])

        // Outside the folder, or beside the row's own place.
        for destination in [0, 1, 2, 3, 5, 6] {
            #expect(Section.insertion(from: [2], to: destination, in: rows) == nil)
        }
        let upward = try #require(Section.insertion(from: [3], to: 2, in: rows))
        #expect(upward.anchor.id == .plugin("a") && upward.position == .before)
        let insertion = try #require(Section.insertion(from: [2], to: 4, in: rows))
        #expect(try section.reorder(
            insertion.source.id,
            relativeTo: insertion.anchor.id,
            position: insertion.position,
            in: insertion.source.parentID
        ))
        #expect(section.pluginIDs == ["other", "hidden", "b", "a", "end"])
    }

    @Test("Root rows use the gaps around an expanded folder's plugins, not the ones between them")
    func insertAroundExpandedPlugins() throws {
        let first = Section.Folder(name: "First", pluginIDs: ["x", "y"])
        let second = Section.Folder(name: "Second", pluginIDs: ["z"])
        let section = try Section(items: [.plugin("a"), .folder(first), .plugin("b"), .folder(second)])
        let rows = section.visibleRows(activePluginIDs: ["a", "x", "y", "b", "z"], disabledPluginIDs: [])
        #expect(rows.map(\.id) == [
            .plugin("a"), .folder(first.id), .plugin("x"), .plugin("y"), .plugin("b"), .folder(second.id), .plugin("z"),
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

        #expect(try order(0, 2) == [one, a, b, two])
        #expect(try order(0, 3) == nil)
        #expect(try order(0, 4) == [one, a, b, two])
        #expect(try order(0, 7) == [one, b, two, a])
        #expect(try order(4, 4) == nil)
        #expect(try order(4, 3) == nil)
        #expect(try order(4, 1) == [a, b, one, two])
        #expect(try order(5, 2) == [a, one, two, b])
        #expect(try order(5, 4) == [a, one, two, b])
        // A folder's own plugins are not a place it can move to.
        for destination in [1, 2, 3, 4] {
            #expect(try order(1, destination) == nil)
        }
        #expect(try order(1, 5) == [a, b, one, two])
        // Another folder's plugins are not siblings either.
        #expect(try order(2, 7) == nil)
    }
}
