//
//  Copyright (c) 2026 Viva Republica, Inc.
//

import Foundation
import Testing

@Suite("Plugin sidebar section")
struct NectoPluginSidebarSectionTests {
    typealias Section = NectoPluginSidebarSection
    typealias Folder = Section.Folder
    typealias Item = Section.Item

    @Test("Keyboard order includes available children of closed folders and off device rows")
    func keyboardPluginOrder() throws {
        let tools = Folder(name: "Tools", pluginIDs: ["child", "unavailable", "child-off"], isCollapsed: true)
        var section = try Section(items: [.plugin("before"), .folder(tools), .folder(Folder(name: "Empty")), .plugin("after")])
        let active = ["unplaced", "after", "child", "before"]
        let disabled = ["unplaced-off", "child-off"]
        let expected = ["before", "child", "child-off", "after", "unplaced", "unplaced-off"]

        #expect(section.availablePluginIDsInOrder(activePluginIDs: active, disabledPluginIDs: disabled) == expected)
        try section.toggleFolder(tools.id)
        #expect(section.availablePluginIDsInOrder(activePluginIDs: active, disabledPluginIDs: disabled) == expected)
        #expect(section.availablePluginIDsInOrder(activePluginIDs: [], disabledPluginIDs: []).isEmpty)
    }

    @Test("Moving either visible row around a hidden sibling keeps the hidden sibling's position relative to the untouched row")
    func insertAroundHiddenSibling() throws {
        let saved = try Section(items: [.plugin("a"), .plugin("c"), .plugin("b")])
        let rows = saved.visibleRows(activePluginIDs: ["a", "b"], disabledPluginIDs: [])
        var bBeforeA = saved
        let upward = try #require(Section.insertion(from: [1], to: 0, in: rows))
        #expect(try bBeforeA.reorder(
            upward.source.id, relativeTo: upward.anchor.id, position: upward.position, in: upward.source.parentID
        ))
        #expect(bBeforeA.pluginIDs == ["b", "a", "c"])

        var aAfterB = saved
        let downward = try #require(Section.insertion(from: [0], to: rows.count, in: rows))
        #expect(try aAfterB.reorder(
            downward.source.id, relativeTo: downward.anchor.id, position: downward.position, in: downward.source.parentID
        ))
        #expect(aAfterB.pluginIDs == ["c", "b", "a"])
    }

    @Test("Native indices count an expanded folder's plugins as rows of their own")
    func insertAfterExpandedFolder() throws {
        let folder = Folder(name: "Tools", pluginIDs: ["tool", "child"])
        let unavailable = Folder(name: "Unavailable", pluginIDs: ["missing"])
        var section = try Section(items: [.plugin("a"), .folder(folder), .plugin("disabled"), .folder(unavailable)])
        let rows = section.visibleRows(activePluginIDs: ["a", "child", "tool"], disabledPluginIDs: ["disabled"])
        #expect(rows.map(\.id) == [
            .plugin("a"), .folder(folder.id), .plugin("tool"), .plugin("child"), .plugin("disabled"), .folder(unavailable.id),
        ])

        #expect(Section.insertion(from: [1], to: 2, in: rows) == nil)
        #expect(Section.insertion(from: [0], to: 5, in: rows)?.anchor.id == .plugin("disabled"))
        #expect(Section.insertion(from: [0], to: 6, in: rows)?.anchor.id == .folder(unavailable.id))
        #expect(Section.insertion(from: [5], to: 0, in: rows)?.source.id == .folder(unavailable.id))
        #expect(Section.insertion(from: [0, 1], to: 2, in: rows) == nil)
        #expect(Section.insertion(from: [6], to: 0, in: rows) == nil)
        #expect(Section.insertion(from: [0], to: 7, in: rows) == nil)

        let move = try #require(Section.insertion(from: [0], to: 4, in: rows))
        #expect(try section.reorder(
            move.source.id, relativeTo: move.anchor.id, position: move.position, in: move.source.parentID
        ))
        #expect(section.items == [.folder(folder), .plugin("a"), .plugin("disabled"), .folder(unavailable)])
    }

    @Test("A gap above a root sibling inserts an extracted item before that sibling")
    func insertAcrossFolderBoundary() throws {
        let tools = Folder(name: "Tools", pluginIDs: ["tool-a", "tool-b"])
        let saved = try Section(items: [.folder(tools), .plugin("hidden"), .plugin("end")])
        let active = ["tool-a", "tool-b", "end"]
        let siblings = saved.visibleSiblings(activePluginIDs: active, disabledPluginIDs: [])

        let rootGap = try #require(siblings[nil, default: []].first { $0.id == .plugin("end") }).dropDestination(.before)
        let moved = saved.candidateForMove(
            .init(kind: .device, id: .plugin("tool-a"), parentID: tools.id),
            to: rootGap, in: .device, activePluginIDs: active, disabledPluginIDs: []
        )
        var remaining = tools
        remaining.pluginIDs = ["tool-b"]
        #expect(moved?.items == [.folder(remaining), .plugin("hidden"), .plugin("tool-a"), .plugin("end")])
    }

    @Test("The lower edge of an expanded root folder extracts its child after its last visible child")
    func extractToEndAfterOnlyFolder() throws {
        let folder = Folder(name: "Tools", pluginIDs: ["a", "unavailable-child"])
        let saved = try Section(items: [.folder(folder), .plugin("hidden")])
        let siblings = saved.visibleSiblings(activePluginIDs: ["a"], disabledPluginIDs: [])

        let lastChild = try #require(siblings[folder.id, default: []].first { $0.id == .plugin("a") }).dropDestination(.after)
        #expect(lastChild.parentID == folder.id)
        #expect(saved.candidateForMove(
            .init(kind: .device, id: .plugin("a"), parentID: folder.id),
            to: lastChild, in: .device, activePluginIDs: ["a"], disabledPluginIDs: []
        ) == nil)
        let folderRow = try #require(siblings[nil]?.first)
        #expect(folderRow.lastVisibleChildID == .plugin("a"))
        let rootGap = folderRow.dropDestination(.after)
        let moved = saved.candidateForMove(
            .init(kind: .device, id: .plugin("a"), parentID: folder.id),
            to: rootGap, in: .device, activePluginIDs: ["a"], disabledPluginIDs: []
        )
        var remaining = folder
        remaining.pluginIDs = ["unavailable-child"]
        #expect(moved?.items == [.folder(remaining), .plugin("a"), .plugin("hidden")])
    }

    @Test("An extracted disabled child follows the chosen root edge")
    func extractDisabledChildBesideRootFolder() throws {
        let folder = Folder(name: "Tools", pluginIDs: ["off", "missing"])
        let other = Folder(name: "Unavailable", pluginIDs: ["other-missing"])
        let saved = try Section(items: [.folder(folder), .plugin("hidden"), .folder(other)])
        let rows = saved.visibleRows(activePluginIDs: [], disabledPluginIDs: ["off"])
        let siblings = saved.visibleSiblings(activePluginIDs: [], disabledPluginIDs: ["off"])
        #expect(rows.map(\.id) == [.folder(folder.id), .plugin("off"), .folder(other.id)])
        #expect(rows.filter(\.isDimmed).map(\.id) == [.plugin("off")])

        let rootGap = try #require(siblings[nil, default: []].first { $0.id == .folder(other.id) }).dropDestination(.before)
        let moved = saved.candidateForMove(
            .init(kind: .device, id: .plugin("off"), parentID: folder.id),
            to: rootGap, in: .device, activePluginIDs: [], disabledPluginIDs: ["off"]
        )
        var remaining = folder
        remaining.pluginIDs = ["missing"]
        #expect(moved?.items == [.folder(remaining), .plugin("hidden"), .plugin("off"), .folder(other)])
        #expect(moved?.visibleRows(activePluginIDs: [], disabledPluginIDs: ["off"]).map(\.id) == [
            .folder(folder.id), .plugin("off"), .folder(other.id),
        ])
    }

    @Test("A child row edge inserts before that child and preserves hidden sibling order")
    func insertBeforeVisibleChild() throws {
        let tools = Folder(name: "Tools", pluginIDs: ["a", "hidden", "b", "c"])
        let saved = try Section(items: [.plugin("root"), .folder(tools)])
        let active = ["root", "a", "b", "c"]
        let siblings = saved.visibleSiblings(activePluginIDs: active, disabledPluginIDs: [])
        let destination = try #require(siblings[tools.id, default: []].first { $0.id == .plugin("b") }).dropDestination(.before)
        let moved = saved.candidateForMove(
            .init(kind: .device, id: .plugin("root"), parentID: nil),
            to: destination, in: .device, activePluginIDs: active, disabledPluginIDs: []
        )

        var updated = tools
        updated.pluginIDs = ["a", "hidden", "root", "b", "c"]
        #expect(moved?.items == [.folder(updated)])
    }

    @Test("A plugin can move between folders after a visible child while preserving hidden IDs")
    func insertAcrossFoldersAfterChild() throws {
        let source = Folder(name: "Source", pluginIDs: ["hidden-source", "move"])
        let destination = Folder(name: "Destination", pluginIDs: ["hidden-start", "anchor", "hidden-end"])
        let section = try Section(items: [.folder(source), .plugin("root"), .folder(destination)])
        let active = ["move", "anchor", "root"]
        let children = try #require(section.visibleSiblings(activePluginIDs: active, disabledPluginIDs: [])[destination.id])
        let anchor = try #require(children.first)

        let moved = try #require(section.candidateForMove(
            .init(kind: .device, id: .plugin("move"), parentID: source.id),
            to: anchor.dropDestination(.after), in: .device, activePluginIDs: active, disabledPluginIDs: []
        ))
        #expect(moved.folder(withID: source.id)?.pluginIDs == ["hidden-source"])
        #expect(moved.folder(withID: destination.id)?.pluginIDs == ["hidden-start", "anchor", "move", "hidden-end"])
    }

    @Test("Reordering a folder at the root keeps its contents and collapse state")
    func reorderRootFolder() throws {
        let source = Folder(name: "Tools", pluginIDs: ["unavailable", "tool"], isCollapsed: true)
        let sibling = Folder(name: "Other", pluginIDs: ["other-missing"])
        var section = try Section(items: [.plugin("root"), .folder(source), .plugin("hidden"), .folder(sibling)])
        #expect(try section.reorder(.folder(source.id), relativeTo: .folder(sibling.id), position: .after, in: nil))
        #expect(section.items == [.plugin("root"), .plugin("hidden"), .folder(sibling), .folder(source)])

        let original = section
        #expect(try !section.reorder(.folder(source.id), relativeTo: .folder(sibling.id), position: .after, in: nil))
        #expect(try !section.reorder(.folder(source.id), relativeTo: .folder(source.id), position: .before, in: nil))
        #expect(section == original)
    }

    @Test("Revealing a plugin opens its folder and preserves other folders and saved placement")
    func revealPluginParent() throws {
        let unrelated = Folder(name: "Unrelated", pluginIDs: ["other"], isCollapsed: true)
        var tools = Folder(name: "Tools", pluginIDs: ["hidden", "chosen"], isCollapsed: true)
        let section = try Section(items: [.plugin("root"), .folder(tools), .folder(unrelated)])

        let revealed = try #require(section.revealingPlugin("chosen"))

        tools.isCollapsed = false
        #expect(revealed.items == [.plugin("root"), .folder(tools), .folder(unrelated)])
        #expect(revealed.revealingPlugin("chosen") == nil)
        #expect(section.revealingPlugin("root") == nil)
        #expect(section.revealingPlugin("unplaced") == nil)
    }

    @Test("Moving a plugin to a root anchor retains other hidden and unplaced root siblings")
    func moveBesideUnplacedRootAnchor() throws {
        let folder = Folder(name: "Tools", pluginIDs: ["nested", "unavailable-child"])
        var section = try Section(items: [.plugin("a"), .folder(folder), .plugin("unavailable-root")])
        var appended = section

        #expect(try section.move(
            .plugin("nested"), from: folder.id, to: .beside(.plugin("new-b"), position: .before, parentID: nil),
            unplacedRootPluginIDs: ["a", "new-a", "new-b", "nested", "unavailable-child"]
        ))

        var updatedFolder = folder
        updatedFolder.pluginIDs = ["unavailable-child"]
        #expect(section.items == [
            .plugin("a"), .folder(updatedFolder), .plugin("unavailable-root"), .plugin("new-a"),
            .plugin("nested"), .plugin("new-b"),
        ])

        #expect(try appended.move(
            .plugin("nested"), from: folder.id, to: .into(parentID: nil), unplacedRootPluginIDs: ["a", "new-a", "new-b"]
        ))
        #expect(appended.items == [
            .plugin("a"), .folder(updatedFolder), .plugin("unavailable-root"), .plugin("new-a"),
            .plugin("new-b"), .plugin("nested"),
        ])
    }

    @Test("Folders cannot move into folders or beside a folder's plugin")
    func rejectInvalidFolderMoves() throws {
        let source = Folder(name: "Tools", pluginIDs: ["tool"])
        let destination = Folder(name: "Archive", pluginIDs: ["hidden"], isCollapsed: true)
        var section = try Section(items: [.folder(source), .folder(destination), .plugin("root")])
        let original = section

        for move: Section.MoveDestination in [
            .into(parentID: source.id), .into(parentID: destination.id),
            .beside(.plugin("hidden"), position: .before, parentID: destination.id),
        ] {
            #expect(throws: Section.ValidationError.folderMustStayAtRoot) {
                try section.move(.folder(source.id), from: nil, to: move)
            }
            #expect(section == original)
        }
        #expect(try !section.move(.plugin("root"), from: nil, to: .into(parentID: UUID())))
        #expect(try !section.move(.plugin("root"), from: nil, to: .into(parentID: nil)))
        #expect(section == original)
    }

    @Test("Default folder names use the first free suffix in the section")
    func createDefaultFolders() throws {
        var section = Section()
        let first = try section.createFolder(defaultName: " \tNew Folder\n")
        let second = try section.createFolder(defaultName: "New Folder")
        let third = try section.createFolder(defaultName: "New Folder")
        try section.deleteFolder(second)
        let revivedSecond = try section.createFolder(defaultName: "New Folder")
        let fourth = try section.createFolder(defaultName: "New Folder")
        #expect(section.items == [
            .folder(.init(id: first, name: "New Folder")),
            .folder(.init(id: third, name: "New Folder 3")),
            .folder(.init(id: revivedSecond, name: "New Folder 2")),
            .folder(.init(id: fourth, name: "New Folder 4")),
        ])
    }

    @Test("Folders keep sections visible and unavailable plugins stay hidden")
    func visibleRows() throws {
        let flat = try Section(items: [.plugin("unavailable")])
        #expect(flat.isVisible(hasAvailablePlugins: false) == false)
        #expect(flat.isVisible(hasAvailablePlugins: true))

        let empty = Folder(name: "Empty")
        let tools = Folder(name: "Tools", pluginIDs: [
            "nested", "nested-disabled", "unavailable",
        ])
        var section = try Section(items: [.plugin("root-disabled"), .folder(tools), .folder(empty)])
        #expect(section.isVisible(hasAvailablePlugins: false))
        #expect(section.visibleRows(activePluginIDs: [], disabledPluginIDs: []).map(\.id) == [
            .folder(tools.id), .folder(empty.id),
        ])

        let active = ["nested", "unplaced"]
        let disabled = ["root-disabled", "nested-disabled"]
        #expect(section.visibleRows(activePluginIDs: active, disabledPluginIDs: disabled).map(\.id) == [
            .plugin("root-disabled"), .folder(tools.id), .plugin("nested"), .plugin("nested-disabled"),
            .folder(empty.id), .plugin("unplaced"),
        ])
        try section.toggleFolder(tools.id)
        #expect(section.visibleRows(activePluginIDs: active, disabledPluginIDs: disabled).map(\.id) == [
            .plugin("root-disabled"), .folder(tools.id), .folder(empty.id), .plugin("unplaced"),
        ])
    }

    @Test("Folders stay in saved positions when the connected app changes")
    func folderAvailability() throws {
        let appBTools = Folder(name: "App B Tools", pluginIDs: ["app-b", "disabled"])
        let unavailable = Folder(name: "Unavailable", pluginIDs: ["hidden"])
        let empty = Folder(name: "Empty")
        let appATools = Folder(name: "App A Tools", pluginIDs: ["app-a"], isCollapsed: true)
        var section = try Section(items: [.folder(appBTools), .folder(unavailable), .folder(empty), .folder(appATools), .plugin("tail")])
        let saved = section

        let appA = section.visibleRows(activePluginIDs: ["app-a", "tail"], disabledPluginIDs: ["disabled"])
        #expect(appA.map(\.id) == [
            .folder(appBTools.id), .plugin("disabled"), .folder(unavailable.id),
            .folder(empty.id), .folder(appATools.id), .plugin("tail"),
        ])
        #expect(appA.filter(\.isDimmed).map(\.id) == [.plugin("disabled")])

        let appB = section.visibleRows(activePluginIDs: ["app-b", "tail"], disabledPluginIDs: ["disabled"])
        #expect(appB.map(\.id) == [
            .folder(appBTools.id), .plugin("app-b"), .plugin("disabled"),
            .folder(unavailable.id), .folder(empty.id), .folder(appATools.id), .plugin("tail"),
        ])
        #expect(appB.filter(\.isDimmed).map(\.id) == [.plugin("disabled")])
        #expect(section == saved)

        try section.toggleFolder(appBTools.id)
        let collapsed = section.visibleRows(activePluginIDs: ["app-a", "tail"], disabledPluginIDs: ["disabled"])
        #expect(collapsed.map(\.id) == [
            .folder(appBTools.id), .folder(unavailable.id), .folder(empty.id), .folder(appATools.id), .plugin("tail"),
        ])
        #expect(collapsed.allSatisfy { !$0.isDimmed })
    }

    @Test("Previously disabled roots keep their saved positions and unplaced rows follow them")
    func savedRootOrder() throws {
        let unavailable = Folder(name: "Unavailable", pluginIDs: ["hidden"])
        let disabled = Folder(name: "Disabled", pluginIDs: ["nested-disabled"])
        let empty = Folder(name: "Empty")
        let section = try Section(items: [
            .folder(unavailable), .plugin("root-disabled-z"), .folder(empty), .plugin("root-active"),
            .folder(disabled), .plugin("root-disabled-a"), .plugin("unavailable-disabled"),
        ])
        let rows = section.visibleRows(
            activePluginIDs: ["unplaced-active", "root-active"],
            disabledPluginIDs: ["root-disabled-a", "unplaced-disabled", "root-disabled-z", "nested-disabled"]
        )
        #expect(rows.map(\.id) == [
            .folder(unavailable.id), .plugin("root-disabled-z"), .folder(empty.id),
            .plugin("root-active"), .folder(disabled.id), .plugin("nested-disabled"), .plugin("root-disabled-a"),
            .plugin("unplaced-active"), .plugin("unplaced-disabled"),
        ])
        #expect(rows.filter(\.isDimmed).map(\.id) == [
            .plugin("root-disabled-z"), .plugin("nested-disabled"), .plugin("root-disabled-a"), .plugin("unplaced-disabled"),
        ])
        #expect(rows.last?.parentID == nil)
    }

    @Test("Creating a folder appends it at the root and trims its name")
    func createFolders() throws {
        let existing = Folder(name: "Existing", pluginIDs: ["b"])
        var section = try Section(items: [.plugin("a"), .folder(existing)])
        let id = try section.createFolder(named: " Tools \n")
        #expect(section.items == [.plugin("a"), .folder(existing), .folder(.init(id: id, name: "Tools"))])
    }

    @Test("Blank names are rejected without changing the section", arguments: ["", " \n\t"])
    func rejectBlankNames(_ name: String) throws {
        let folder = Folder(name: "Tools")
        var section = try Section(items: [.folder(folder)])
        let original = section
        #expect(throws: Section.ValidationError.emptyFolderName) {
            try section.createFolder(named: name)
        }
        #expect(section == original)
        #expect(throws: Section.ValidationError.emptyFolderName) {
            try section.renameFolder(folder.id, to: name)
        }
        #expect(section == original)
    }

    @Test("Folder names reject internal line breaks, tabs and control characters after trimming", arguments: [
        "Tools\nArchive", "Tools\tArchive", "Tools\u{0000}Archive", "Tools\u{007F}Archive", "Tools\u{0085}Archive",
        "Tools\u{2028}Archive", "Tools\u{2029}Archive",
    ])
    func rejectInvalidNames(_ name: String) throws {
        let folder = Folder(name: "Tools")
        var section = try Section(items: [.folder(folder)])
        let original = section
        #expect(throws: Section.ValidationError.invalidFolderNameCharacters) {
            try section.createFolder(named: " \n\(name)\t ")
        }
        #expect(throws: Section.ValidationError.invalidFolderNameCharacters) {
            try section.renameFolder(folder.id, to: name)
        }
        #expect(section == original)
    }

    @Test("Folder names must be unique in a section after trimming")
    func validateFolderNames() throws {
        let logs = Folder(name: " Logs \n")
        let traces = Folder(name: "Traces")
        var section = try Section(items: [.folder(logs), .folder(traces)])
        let original = section
        #expect(section.items == [.folder(.init(id: logs.id, name: "Logs")), .folder(traces)])
        #expect(throws: Section.ValidationError.duplicateFolderName) {
            try section.createFolder(named: " Logs ")
        }
        #expect(throws: Section.ValidationError.duplicateFolderName) {
            try section.renameFolder(traces.id, to: "Logs")
        }
        #expect(section == original)
        #expect(throws: Section.ValidationError.duplicateFolderName) {
            try Section(items: [.folder(logs), .folder(.init(name: "Logs"))])
        }
        #expect(throws: Section.ValidationError.emptyFolderName) {
            try Section(items: [.folder(.init(name: " \n"))])
        }
    }

    @Test("Renaming a folder keeps its ID, plugin order, position and collapse state")
    func renameFolder() throws {
        var folder = Folder(name: "Tools", pluginIDs: ["hidden", "a"], isCollapsed: true)
        var section = try Section(items: [.plugin("first"), .folder(folder), .plugin("last")])
        try section.renameFolder(folder.id, to: " Tools ")
        #expect(section.items == [.plugin("first"), .folder(folder), .plugin("last")])
        try section.renameFolder(folder.id, to: " Network ")
        folder.name = "Network"
        #expect(section.items == [.plugin("first"), .folder(folder), .plugin("last")])
    }

    @Test("Deleting a folder promotes its plugins in order, including unavailable IDs")
    func deleteFolder() throws {
        let kept = Folder(name: "Logs", pluginIDs: ["b"], isCollapsed: true)
        let removed = Folder(name: "Tools", pluginIDs: ["unavailable", "c"], isCollapsed: true)
        var section = try Section(items: [.plugin("a"), .folder(removed), .folder(kept), .plugin("d")])
        try section.deleteFolder(removed.id)
        #expect(section.items == [.plugin("a"), .plugin("unavailable"), .plugin("c"), .folder(kept), .plugin("d")])
    }

    @Test("Deleting an empty folder removes only that folder")
    func deleteEmptyFolder() throws {
        let empty = Folder(name: "Archive")
        let tools = Folder(name: "Tools", pluginIDs: ["a", "b"])
        var section = try Section(items: [.folder(tools), .folder(empty), .plugin("tail")])
        try section.deleteFolder(empty.id)
        #expect(section.items == [.folder(tools), .plugin("tail")])
    }

    @Test("A missing folder leaves the section unchanged")
    func rejectUnknownFolder() throws {
        let root = Folder(name: "Tools")
        var section = try Section(items: [.folder(root)])
        let original = section
        let missing = UUID()
        #expect(throws: Section.ValidationError.folderNotFound) { try section.renameFolder(missing, to: "Debug") }
        #expect(throws: Section.ValidationError.folderNotFound) { try section.deleteFolder(missing) }
        #expect(throws: Section.ValidationError.folderNotFound) { try section.toggleFolder(missing) }
        #expect(section == original)
    }

    @Test("A plugin ID can occupy only one location", arguments: [
        [Item.plugin("a"), .plugin("a")],
        [.plugin("a"), .folder(.init(name: "Tools", pluginIDs: ["a"]))],
        [.folder(.init(name: "Tools", pluginIDs: ["a", "a"]))],
        [.folder(.init(name: "Tools", pluginIDs: ["a"])), .folder(.init(name: "Logs", pluginIDs: ["a"]))],
    ])
    func rejectDuplicatePluginIDs(_ items: [Item]) {
        #expect(throws: Section.ValidationError.duplicatePluginID) { try Section(items: items) }
    }

    @Test("Folder IDs must be unique within a section")
    func rejectDuplicateFolderIDs() {
        let folder = Folder(name: "Logs")
        #expect(throws: Section.ValidationError.duplicateFolderID) {
            try Section(items: [.folder(folder), .folder(.init(id: folder.id, name: "More Logs"))])
        }
    }

}
