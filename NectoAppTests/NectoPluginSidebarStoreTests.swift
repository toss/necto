//
//  Copyright (c) 2026 Viva Republica, Inc.
//

import Foundation
import NectoCLIService
import NectoMacService
import NectoModel
import Testing

@Suite("Plugin sidebar storage")
@MainActor
struct NectoPluginSidebarStoreTests {
    private typealias Store = NectoPluginSidebarStore
    private typealias Section = NectoPluginSidebarSection

    @MainActor
    private struct Fixture {
        let suiteName = "necto-sidebar-test-\(UUID())"
        let defaults: UserDefaults

        init() throws {
            defaults = try #require(UserDefaults(suiteName: suiteName))
        }

        var store: Store { Store(defaults: defaults) }

        func remove() { defaults.removePersistentDomain(forName: suiteName) }
    }

    @Test("Desktop and Device layouts reload independently with the same IDs, child order and collapse state")
    func roundTrip() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let archive = Section.Folder(name: "Archive", pluginIDs: ["unavailable-child"], isCollapsed: true)
        let tools = Section.Folder(name: "Tools", pluginIDs: ["shared", "logs"])
        let desktop = try Section(items: [.plugin("desktop"), .folder(tools), .folder(archive), .plugin("unavailable-root")])
        let device = try Section(items: [.folder(.init(name: "Device Tools", pluginIDs: ["shared"], isCollapsed: true))])
        try fixture.store.save(desktop, for: .desktop)
        try fixture.store.save(device, for: .device)

        let reopened = Store(defaults: try #require(UserDefaults(suiteName: fixture.suiteName)))
        #expect(try reopened.load(.desktop) == desktop)
        #expect(try reopened.load(.device) == device)
    }

    @Test("CLI lists the full saved layout and the known unplaced plugins without writing")
    func sidebarListKeepsSavedLayout() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let tools = Section.Folder(name: "Tools", pluginIDs: ["disabled", "offline"], isCollapsed: true)
        let device = try Section(items: [.folder(tools), .plugin("saved")])
        let desktop = try Section(items: [.plugin("desktop-only")])
        try fixture.store.save(device, for: .device)
        try fixture.store.save(desktop, for: .desktop)
        _ = NectoPluginLibrary.setEnabled("disabled", false, in: fixture.defaults)
        let disabledIDs = NectoPluginLibrary.setEnabled("unplaced-disabled", false, in: fixture.defaults)
        let state = NectoPluginSidebarState(store: fixture.store)
        let before = fixture.defaults.persistentDomain(forName: fixture.suiteName) as NSDictionary?
        let catalog = [
            plugin(id: "a-zulu", name: "Zulu"), plugin(id: "disabled", name: "Disabled"),
            plugin(id: "b-alpha", name: "Alpha"), plugin(id: "b-alpha", name: "Alpha"),
            plugin(id: "unplaced-disabled", name: "A disabled plugin"),
        ]

        let result = state.listForCLI(.device, catalog: catalog, disabledIDs: disabledIDs)
        #expect(result["section"] == "device")
        let roots = try #require(result["items"]?.arrayValue)
        #expect(roots.map { $0["id"]?.stringValue } == [
            tools.id.uuidString, "saved", "b-alpha", "a-zulu", "unplaced-disabled",
        ])
        let folder = roots[0]
        #expect(folder["kind"] == "folder")
        #expect(folder["isCollapsed"] == true)
        let children = try #require(folder["children"]?.arrayValue)
        #expect(children[0] == [
            "kind": "plugin", "id": "disabled", "name": "Disabled", "description": "Example plugin",
            "version": "1.0.0", "available": true, "enabled": false,
        ])
        #expect(children[1] == ["kind": "plugin", "id": "offline", "available": false, "enabled": true])
        let other = state.listForCLI(.desktop, catalog: [], disabledIDs: disabledIDs)
        #expect(other["items"]?.arrayValue?.map { $0["id"]?.stringValue } == ["desktop-only"])
        #expect(fixture.defaults.persistentDomain(forName: fixture.suiteName) as NSDictionary? == before)
        #expect(state[.device] == device)
    }

    @Test("Device sidebar rows and CLI share unplaced ordering and keep saved placements")
    func deviceSidebarDefaultOrder() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let folder = Section.Folder(
            name: "Tools", pluginIDs: ["folder-zulu", "offline-child", "folder-alpha"], isCollapsed: true
        )
        let saved = try Section(items: [
            .folder(folder), .plugin("saved-disabled"), .plugin("offline-root"), .plugin("saved-active"),
        ])
        try fixture.store.save(saved, for: .device)
        let state = NectoPluginSidebarState(store: fixture.store)
        let disabled: Set<String> = ["saved-disabled", "folder-zulu", "a-disabled", "b-disabled", "y-disabled"]
        let catalog = [
            plugin(id: "z-active", name: "Logs"), plugin(id: "y-disabled", name: "Audit"),
            plugin(id: "saved-active", name: "Alpha"), plugin(id: "a-disabled", name: "Zulu"),
            plugin(id: "folder-alpha", name: "Alpha"), plugin(id: "a-active", name: "Logs"),
            plugin(id: "b-disabled", name: "Audit"), plugin(id: "first-active", name: "Console"),
            plugin(id: "folder-zulu", name: "Zulu"), plugin(id: "saved-disabled", name: "Zulu"),
        ]

        func visibleRows() -> [Section.Row] {
            let section = state[.device]
            let activeIDs = NectoPluginLibrary.sorted(catalog.filter { !disabled.contains($0.id) }, by: section.pluginIDs).map(\.id)
            let disabledIDs = NectoPluginLibrary.sorted(catalog.filter { disabled.contains($0.id) }, by: section.pluginIDs).map(\.id)
            return section.visibleRows(activePluginIDs: activeIDs, disabledPluginIDs: disabledIDs)
        }

        let savedRows: [Section.Item.ID] = [.folder(folder.id), .plugin("saved-disabled"), .plugin("saved-active")]
        let savedRoots = [folder.id.uuidString, "saved-disabled", "offline-root", "saved-active"]
        let unplaced = ["first-active", "a-active", "z-active", "b-disabled", "y-disabled", "a-disabled"]
        let rows = visibleRows()
        #expect(rows.map(\.id) == savedRows + unplaced.map(Section.Item.ID.plugin))
        #expect(rows.filter(\.isDimmed).map(\.id) == [
            .plugin("saved-disabled"), .plugin("b-disabled"), .plugin("y-disabled"), .plugin("a-disabled"),
        ])
        let listed = try #require(state.listForCLI(.device, catalog: catalog, disabledIDs: disabled)["items"]?.arrayValue)
        #expect(listed.map { $0["id"]?.stringValue } == savedRoots + unplaced)
        let listedFolder = listed.first { $0["id"]?.stringValue == folder.id.uuidString }
        #expect(listedFolder?["children"]?.arrayValue?.map { $0["id"]?.stringValue } == folder.pluginIDs)
        #expect(listed.contains { $0["id"] == "offline-root" && $0["available"] == false })
        #expect(state[.device] == saved)

        let moved = try state.moveForCLI(
            .init(item: .plugin("first-active"), after: .plugin("z-active")),
            in: .device, catalog: catalog, disabledIDs: disabled
        )
        #expect(moved.changed)
        let reordered = ["a-active", "z-active", "first-active", "b-disabled", "y-disabled", "a-disabled"]
        #expect(try fixture.store.load(.device).items == saved.items + reordered.map(Section.Item.plugin))
        #expect(visibleRows().map(\.id) == savedRows + reordered.map(Section.Item.ID.plugin))
    }

    @Test("Desktop sidebar rows hide disabled plugins while CLI sorts the full catalog", arguments: [false, true])
    func desktopSidebarDefaultOrder(unreadableLayout: Bool) throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        if unreadableLayout {
            fixture.defaults.set(Data("invalid JSON".utf8), forKey: Store.Kind.desktop.sectionKey)
            fixture.defaults.set(["z-visible", "a-visible"], forKey: Store.Kind.desktop.legacyOrderKey)
        }
        let disabled = NectoPluginLibrary.setEnabled("m-disabled", false, in: fixture.defaults)
        let state = NectoPluginSidebarState(store: fixture.store)
        let catalog = [
            plugin(id: "z-visible", name: "Logs"), plugin(id: "m-disabled", name: "Logs"),
            plugin(id: "a-visible", name: "Logs"),
        ]
        let section = state[.desktop]
        let activeIDs = NectoPluginLibrary.sorted(catalog.filter { !disabled.contains($0.id) }, by: section.pluginIDs).map(\.id)
        #expect(section.visibleRows(activePluginIDs: activeIDs, disabledPluginIDs: []).map(\.id) == [
            .plugin("a-visible"), .plugin("z-visible"),
        ])
        let listed = try #require(state.listForCLI(.desktop, catalog: catalog, disabledIDs: disabled)["items"]?.arrayValue)
        #expect(listed.map { $0["id"]?.stringValue } == ["a-visible", "m-disabled", "z-visible"])
        #expect(listed.contains { $0["id"] == "m-disabled" && $0["enabled"] == false })
        #expect(try fixture.store.load(.desktop).items.isEmpty)
    }

    @Test("CLI folder edits preserve other folders and move a deleted folder's plugins ahead of the root plugins")
    func sidebarFolderEdits() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let sibling = Section.Folder(name: "Archive", isCollapsed: true)
        let removed = Section.Folder(name: "Old", pluginIDs: ["offline", "saved-child"], isCollapsed: true)
        let desktop = try Section(items: [.plugin("desktop-only")])
        try fixture.store.save(try Section(items: [
            .folder(sibling), .folder(removed), .plugin("front"), .plugin("tail"),
        ]), for: .device)
        try fixture.store.save(desktop, for: .desktop)
        _ = NectoPluginLibrary.setEnabled("offline", false, in: fixture.defaults)
        let state = NectoPluginSidebarState(store: fixture.store)

        let created = try state.editFolderForCLI(.create(name: " Archive "), in: .device)
        let id = try #require(created["folderID"]?.stringValue.flatMap(UUID.init(uuidString:)))
        #expect(created["section"] == "device")
        #expect(created["name"] == "Archive 2")
        #expect(created["changed"] == true)
        #expect(state[.device].folder(withID: sibling.id)?.isCollapsed == true)
        #expect(state[.device].folder(withID: removed.id)?.isCollapsed == true)
        #expect(state[.device].folder(withID: id)?.isCollapsed == false)

        let longName = String(repeating: "테스트 Café 👨‍👩‍👧‍👦 ", count: 10) + "Archive"
        let renamed = try state.editFolderForCLI(.rename(id: id, name: " \n\(longName)\t "), in: .device)
        #expect(renamed["folderID"] == .string(id.uuidString))
        #expect(renamed["name"] == .string(longName))
        #expect(renamed["changed"] == true)
        let key = Store.Kind.device.sectionKey
        let saved = fixture.defaults.data(forKey: key)
        let unchanged = try state.editFolderForCLI(.rename(id: id, name: longName), in: .device)
        #expect(unchanged["changed"] == false)
        #expect(fixture.defaults.data(forKey: key) == saved)

        let deleted = try state.editFolderForCLI(.delete(id: removed.id), in: .device)
        #expect(deleted["folderID"] == .string(removed.id.uuidString))
        #expect(deleted["deleted"] == true)
        #expect(state[.device].items == [
            .folder(sibling), .folder(.init(id: id, name: longName)),
            .plugin("offline"), .plugin("saved-child"), .plugin("front"), .plugin("tail"),
        ])
        #expect(NectoPluginSidebarState(store: fixture.store)[.device] == state[.device])
        #expect(try fixture.store.load(.desktop) == desktop)
        #expect(!NectoPluginLibrary.isEnabled("offline", in: fixture.defaults))
    }

    @Test("Invalid CLI folder edits keep the persisted and published section")
    func invalidSidebarFolderEdits() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let folder = Section.Folder(name: "Tools")
        let sibling = Section.Folder(name: "Sibling")
        let section = try Section(items: [.folder(folder), .folder(sibling)])
        try fixture.store.save(section, for: .desktop)
        let state = NectoPluginSidebarState(store: fixture.store)
        let key = Store.Kind.desktop.sectionKey
        let saved = fixture.defaults.data(forKey: key)
        let unknown = UUID()
        let invalidName = "A folder name cannot contain line breaks, tabs or control characters."
        let cases: [(NectoSidebarRequest.FolderEdit, String)] = [
            (.create(name: " \n"), "A folder name cannot be empty."),
            (.create(name: "Tools\nArchive"), invalidName),
            (.rename(id: folder.id, name: "Tools\tArchive"), invalidName),
            (.rename(id: sibling.id, name: "Tools"), "A folder already has that name in this section."),
            (.delete(id: unknown), "The folder does not exist in this section."),
        ]
        for (command, message) in cases {
            #expect(throws: NectoBridgeError(code: .invalidInput, message: message)) {
                try state.editFolderForCLI(command, in: .desktop)
            }
            #expect(state[.desktop] == section)
            #expect(fixture.defaults.data(forKey: key) == saved)
        }
    }

    @Test("CLI moves plugins between collapsed folders and reorders folders at the root")
    func sidebarMovesSavedLayout() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        var source = Section.Folder(name: "Tools", pluginIDs: ["offline-child", "disabled"], isCollapsed: true)
        var destination = Section.Folder(name: "Destination", pluginIDs: [
            "hidden-before", "anchor", "hidden-after",
        ], isCollapsed: true)
        try fixture.store.save(try Section(items: [.folder(source), .folder(destination), .plugin("hidden-root")]), for: .device)
        let disabledIDs = NectoPluginLibrary.setEnabled("disabled", false, in: fixture.defaults)
        let state = NectoPluginSidebarState(store: fixture.store)

        let rootMove = try state.moveForCLI(
            .init(item: .folder(source.id), after: .folder(destination.id)), in: .device, catalog: [], disabledIDs: disabledIDs
        )
        #expect(rootMove.changed)
        #expect(rootMove.parentID == nil)
        #expect(rootMove.name == "Tools")
        #expect(state[.device].items == [.folder(destination), .folder(source), .plugin("hidden-root")])

        let beside = try state.moveForCLI(
            .init(item: .plugin("disabled"), after: .plugin("anchor")), in: .device, catalog: [], disabledIDs: disabledIDs
        )
        #expect(beside.changed)
        #expect(beside.parentID == destination.id)
        source.pluginIDs = ["offline-child"]
        destination.pluginIDs = ["hidden-before", "anchor", "disabled", "hidden-after"]
        #expect(state[.device].items == [.folder(destination), .folder(source), .plugin("hidden-root")])

        let goFirst = try NectoSidebarRequest.Move(item: .plugin("disabled"), parentID: destination.id)
        #expect(try state.moveForCLI(goFirst, in: .device, catalog: [], disabledIDs: disabledIDs).changed)
        let key = Store.Kind.device.sectionKey
        let saved = fixture.defaults.data(forKey: key)
        #expect(try !state.moveForCLI(goFirst, in: .device, catalog: [], disabledIDs: disabledIDs).changed)
        #expect(fixture.defaults.data(forKey: key) == saved)
        destination.pluginIDs = ["disabled", "hidden-before", "anchor", "hidden-after"]
        #expect(try fixture.store.load(.device).items == [.folder(destination), .folder(source), .plugin("hidden-root")])
        #expect(!NectoPluginLibrary.isEnabled("disabled", in: fixture.defaults))
    }

    @Test("CLI moves known unplaced plugins using the listed root order and skips unchanged moves")
    func sidebarMovesUnplacedRoots() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        var folder = Section.Folder(name: "Tools", pluginIDs: ["offline-child"], isCollapsed: true)
        let desktop = try Section(items: [.folder(folder), .plugin("saved"), .plugin("offline-root")])
        let device = try Section(items: [.plugin("saved"), .plugin("device-only")])
        try fixture.store.save(desktop, for: .desktop)
        try fixture.store.save(device, for: .device)
        let state = NectoPluginSidebarState(store: fixture.store)
        let catalog = [plugin(id: "a-zulu", name: "Zulu"), plugin(id: "b-alpha", name: "Alpha"),
                       plugin(id: "c-bravo", name: "Bravo"), plugin(id: "saved", name: "Saved")]

        #expect(try state.moveForCLI(
            .init(item: .plugin("c-bravo"), parentID: folder.id), in: .desktop, catalog: catalog, disabledIDs: []
        ).changed)
        folder.pluginIDs.insert("c-bravo", at: 0)
        #expect(state[.desktop].items == [.folder(folder), .plugin("saved"), .plugin("offline-root")])

        let key = Store.Kind.desktop.sectionKey
        let saved = fixture.defaults.data(forKey: key)
        #expect(try !state.moveForCLI(.init(item: .plugin("a-zulu")), in: .desktop, catalog: catalog, disabledIDs: []).changed)
        #expect(try !state.moveForCLI(
            .init(item: .plugin("a-zulu"), after: .plugin("a-zulu")), in: .desktop, catalog: catalog, disabledIDs: []
        ).changed)
        #expect(fixture.defaults.data(forKey: key) == saved)
        #expect(!state[.desktop].pluginIDs.contains("a-zulu"))
        #expect(!state[.desktop].pluginIDs.contains("b-alpha"))

        let beside = try state.moveForCLI(
            .init(item: .plugin("a-zulu"), before: .plugin("b-alpha")), in: .desktop, catalog: catalog, disabledIDs: []
        )
        #expect(beside.changed)
        #expect(beside.parentID == nil)
        let append = try NectoSidebarRequest.Move(item: .plugin("saved"))
        #expect(try state.moveForCLI(append, in: .desktop, catalog: catalog, disabledIDs: []).changed)
        #expect(try !state.moveForCLI(append, in: .desktop, catalog: catalog, disabledIDs: []).changed)
        #expect(try fixture.store.load(.desktop).items == [
            .folder(folder), .plugin("offline-root"), .plugin("a-zulu"), .plugin("b-alpha"), .plugin("saved"),
        ])
        #expect(NectoPluginLibrary.sorted(catalog, by: state[.desktop].pluginIDs).map(\.id) == [
            "c-bravo", "a-zulu", "b-alpha", "saved",
        ])
        #expect(try fixture.store.load(.device) == device)
    }

    @Test("Invalid CLI moves never write and preserve saved layout and section ownership")
    func invalidSidebarMoves() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = Section.Folder(name: "Source", pluginIDs: ["offline"], isCollapsed: true)
        let destination = Section.Folder(name: "Destination", pluginIDs: ["anchor"], isCollapsed: true)
        let section = try Section(items: [.folder(source), .folder(destination)])
        try fixture.store.save(section, for: .device)
        try fixture.store.save(try Section(items: [.plugin("other-section")]), for: .desktop)
        let state = NectoPluginSidebarState(store: fixture.store)
        let key = Store.Kind.device.sectionKey
        let saved = fixture.defaults.data(forKey: key)
        let invalidFolder = "Folders can only be placed at the section root."
        let cases: [(NectoSidebarRequest.Move, String)] = try [
            (.init(item: .plugin("other-section")), "Item 'plugin:other-section' does not exist in this section."),
            (.init(item: .folder(source.id), parentID: source.id), invalidFolder),
            (.init(item: .folder(source.id), after: .plugin("anchor")), invalidFolder),
            (.init(item: .folder(source.id), parentID: destination.id), invalidFolder),
            (.init(item: .folder(source.id), parentID: UUID()), "The parent folder does not exist in this section."),
            (.init(item: .plugin("offline"), before: .plugin("missing")), "Anchor 'plugin:missing' does not exist in this section."),
            (.init(item: .plugin("offline"), parentID: destination.id, before: .plugin("offline")),
             "The anchor is not a child of the specified parent folder."),
        ]
        for (command, message) in cases {
            #expect(throws: NectoBridgeError(code: .invalidInput, message: message)) {
                try state.moveForCLI(command, in: .device, catalog: [plugin(id: "known", name: "Known")], disabledIDs: [])
            }
            #expect(state[.device] == section)
            #expect(fixture.defaults.data(forKey: key) == saved)
        }
    }

    @Test("CLI moves keep folders above root plugins and refuse crossings without writing")
    func sidebarMovesKeepFoldersFirst() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let first = Section.Folder(name: "First"), second = Section.Folder(name: "Second")
        let section = try Section(items: [.folder(first), .folder(second), .plugin("p"), .plugin("q")])
        try fixture.store.save(section, for: .device)
        let state = NectoPluginSidebarState(store: fixture.store)
        let key = Store.Kind.device.sectionKey
        let saved = fixture.defaults.data(forKey: key)
        let crossing = "Folders stay above the plugins at the section root."

        for command in try [
            NectoSidebarRequest.Move(item: .plugin("p"), before: .folder(second.id)),
            NectoSidebarRequest.Move(item: .folder(first.id), after: .plugin("p")),
        ] {
            #expect(throws: NectoBridgeError(code: .invalidInput, message: crossing)) {
                try state.moveForCLI(command, in: .device, catalog: [], disabledIDs: [])
            }
            #expect(state[.device] == section)
            #expect(fixture.defaults.data(forKey: key) == saved)
        }

        #expect(try state.moveForCLI(.init(item: .plugin("q"), after: .folder(second.id)), in: .device, catalog: [], disabledIDs: []).changed)
        #expect(try state.moveForCLI(.init(item: .folder(first.id)), in: .device, catalog: [], disabledIDs: []).changed)
        #expect(try fixture.store.load(.device).items == [.folder(second), .folder(first), .plugin("q"), .plugin("p")])
    }

    @Test("Legacy orders migrate once per section with their first occurrence of each ID")
    func migrateOnce() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        fixture.defaults.set(["desktop", "shared", "desktop", "unavailable"], forKey: "pluginOrder")
        fixture.defaults.set(["shared", "device", "shared"], forKey: "devicePluginOrder")

        #expect(try fixture.store.load(.desktop).items == [.plugin("desktop"), .plugin("shared"), .plugin("unavailable")])
        #expect(try fixture.store.load(.device).items == [.plugin("shared"), .plugin("device")])
        fixture.defaults.set(["stale-desktop"], forKey: "pluginOrder")
        fixture.defaults.set(["stale-device"], forKey: "devicePluginOrder")

        #expect(try fixture.store.load(.desktop).pluginIDs == ["desktop", "shared", "unavailable"])
        #expect(try fixture.store.load(.device).pluginIDs == ["shared", "device"])
    }

    @Test("Missing defaults produce a saved empty section that takes precedence over legacy IDs")
    func emptySections() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        #expect(try fixture.store.load(.desktop).items.isEmpty)
        fixture.defaults.set(["stale-desktop"], forKey: "pluginOrder")
        #expect(try fixture.store.load(.desktop).items.isEmpty)
        #expect(try fixture.store.load(.device).items.isEmpty)
    }

    @Test("Reordering new root plugins preserves other unplaced and unavailable siblings", arguments: [
        NectoPluginSidebarStore.Kind.desktop, .device,
    ])
    func reorderFlatSection(_ kind: NectoPluginSidebarStore.Kind) throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let legacy = ["a", "unavailable-1", "b", "unavailable-2"]
        fixture.defaults.set(legacy, forKey: kind.legacyOrderKey)

        let state = NectoPluginSidebarState(store: fixture.store)
        let active = ["a", "b", "new-a", "new-b", "new-c"]
        #expect(state.reorder(
            location(.plugin("new-c"), in: kind), relativeTo: location(.plugin("new-b"), in: kind),
            position: .before, activePluginIDs: active, disabledPluginIDs: []
        ))
        let expected = ["a", "unavailable-1", "b", "unavailable-2", "new-a", "new-c", "new-b"]
        #expect(state[kind].pluginIDs == expected)
        #expect(try fixture.store.load(kind).pluginIDs == expected)
        #expect(fixture.defaults.stringArray(forKey: kind.legacyOrderKey) == legacy)
    }

    @Test("A root reorder preserves folder membership and unavailable plugins")
    func keepFolderOrder() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let folder = Section.Folder(name: "Archive", pluginIDs: ["unavailable", "child"])
        let section = try Section(items: [.folder(folder), .plugin("top"), .plugin("tail")])
        try fixture.store.save(section, for: .desktop)

        let available = [
            plugin(id: "new-zulu", name: "Zulu"), plugin(id: "tail", name: "A"),
            plugin(id: "child", name: "B"), plugin(id: "new-alpha", name: "Alpha"), plugin(id: "top", name: "C"),
        ]
        let order = try fixture.store.load(.desktop).pluginIDs
        #expect(NectoPluginLibrary.sorted(available, by: order).map(\.id) == [
            "child", "top", "tail", "new-alpha", "new-zulu",
        ])
        let state = NectoPluginSidebarState(store: fixture.store)
        #expect(state.reorder(
            location(.plugin("tail"), in: .desktop), relativeTo: location(.plugin("top"), in: .desktop),
            position: .before, activePluginIDs: available.map(\.id), disabledPluginIDs: []
        ))
        let expected: [Section.Item] = [
            .folder(folder), .plugin("tail"), .plugin("top"), .plugin("new-zulu"), .plugin("new-alpha"),
        ]
        #expect(state[.desktop].items == expected)
        #expect(try fixture.store.load(.desktop).items == expected)
    }

    @Test("Unreadable Device layouts reset on load without restoring legacy order or changing other preferences")
    func recoverInvalidSavedSection() throws {
        struct UnvalidatedSection: Encodable {
            let items: [NectoPluginSidebarSection.Item]
        }
        let invalidTree = try JSONEncoder().encode(UnvalidatedSection(items: [
            .plugin("duplicate"), .folder(.init(name: "Tools", pluginIDs: ["duplicate"])),
        ]))
        let desktop = try Section(items: [.folder(.init(name: "Desktop tools", pluginIDs: ["desktop-plugin"]))])
        let catalog = [
            plugin(id: "z-active", name: "Logs"), plugin(id: "z-disabled", name: "Archive"),
            plugin(id: "a-disabled", name: "Utilities"), plugin(id: "a-active", name: "Logs"),
        ]
        let key = Store.Kind.device.sectionKey
        let legacyKey = Store.Kind.device.legacyOrderKey

        for payload in [Data("invalid JSON".utf8), invalidTree, "wrong type"] as [Any] {
            let fixture = try Fixture()
            defer { fixture.remove() }
            fixture.defaults.set(["z-active", "a-disabled", "legacy-only"], forKey: legacyKey)
            try fixture.store.save(desktop, for: .desktop)
            let desktopKey = Store.Kind.desktop.sectionKey
            let desktopBytes = fixture.defaults.data(forKey: desktopKey)
            _ = NectoPluginLibrary.setEnabled("z-disabled", false, in: fixture.defaults)
            let disabled = NectoPluginLibrary.setEnabled("a-disabled", false, in: fixture.defaults)
            fixture.defaults.set(payload, forKey: key)

            let state = NectoPluginSidebarState(store: fixture.store)
            #expect(state[.device].items.isEmpty)
            let roots = try #require(state.listForCLI(.device, catalog: catalog, disabledIDs: disabled)["items"]?.arrayValue)
            #expect(roots.map { $0["id"]?.stringValue } == ["a-active", "z-active", "z-disabled", "a-disabled"])
            #expect(roots.map { $0["enabled"] } == [true, true, false, false])
            #expect(roots.allSatisfy { $0["kind"] == "plugin" && $0["available"] == true })
            let bytes = try #require(fixture.defaults.data(forKey: key))
            #expect(try JSONDecoder().decode(Section.self, from: bytes).items.isEmpty)

            let reopened = Store(defaults: try #require(UserDefaults(suiteName: fixture.suiteName)))
            #expect(try reopened.load(.device).items.isEmpty)
            #expect(reopened.defaults.data(forKey: key) == bytes)
            #expect(reopened.defaults.data(forKey: desktopKey) == desktopBytes)
            #expect(reopened.defaults.stringArray(forKey: legacyKey) == ["z-active", "a-disabled", "legacy-only"])
            #expect(reopened.defaults.stringArray(forKey: "disabledPluginIDs") == ["a-disabled", "z-disabled"])
        }
    }

    @Test("A folder edit publishes the saved section and leaves it unchanged on failure")
    func publishAfterSaving() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let state = NectoPluginSidebarState(store: fixture.store)
        let id = try state.edit(.device) { try $0.createFolder(named: "Tools") }
        try state.edit(.device) { try $0.toggleFolder(id) }
        let original = state[.device]
        #expect(original.items == [.folder(.init(id: id, name: "Tools", isCollapsed: true))])
        #expect(try fixture.store.load(.device) == original)
        #expect(state[.desktop].items.isEmpty)

        #expect(throws: Section.ValidationError.duplicateFolderName) {
            try state.edit(.device) { try $0.createFolder(named: " Tools ") }
        }
        #expect(state[.device] == original)
        #expect(try fixture.store.load(.device) == original)
    }

    @Test("Creating and moving after an unreadable saved layout uses the recovered section")
    func editAfterRecovery() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let previous = Section.Folder(name: "Tools", pluginIDs: ["sample"])
        try fixture.store.save(try Section(items: [.folder(previous)]), for: .device)
        fixture.defaults.set(Data("malformed".utf8), forKey: Store.Kind.device.sectionKey)
        let state = NectoPluginSidebarState(store: fixture.store)

        let created = try state.editFolderForCLI(.create(name: "Tools"), in: .device)
        let id = try #require(created["folderID"]?.stringValue.flatMap(UUID.init(uuidString:)))
        #expect(created["name"] == "Tools")
        #expect(id != previous.id)
        #expect(state[.device].items == [.folder(.init(id: id, name: "Tools"))])
        let moved = try state.moveForCLI(
            .init(item: .plugin("sample"), parentID: id), in: .device,
            catalog: [plugin(id: "sample", name: "Sample")], disabledIDs: []
        )
        #expect(moved.changed)
        let reopened = NectoPluginSidebarState(store: fixture.store)
        #expect(reopened[.device].items == [.folder(.init(id: id, name: "Tools", pluginIDs: ["sample"]))])
    }

    @Test("Disabled rows can move and serve as anchors at the root and inside a folder")
    func reorderDisabledPlugins() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let folder = Section.Folder(name: "Tools", pluginIDs: ["a", "hidden", "disabled"])
        let section = try Section(items: [.plugin("root-disabled"), .folder(folder), .plugin("tail")])
        try fixture.store.save(section, for: .device)
        let state = NectoPluginSidebarState(store: fixture.store)
        let rootDisabled = location(.plugin("root-disabled"))
        let tail = location(.plugin("tail"))
        let active = ["a", "tail"]
        let disabled = ["disabled", "root-disabled"]

        #expect(state.reorder(rootDisabled, relativeTo: tail, position: .after, activePluginIDs: active, disabledPluginIDs: disabled))
        #expect(state.reorder(tail, relativeTo: rootDisabled, position: .after, activePluginIDs: active, disabledPluginIDs: disabled))
        #expect(state.reorder(
            location(.plugin("disabled"), parentID: folder.id), relativeTo: location(.plugin("a"), parentID: folder.id),
            position: .before, activePluginIDs: active, disabledPluginIDs: disabled
        ))
        var expectedFolder = folder
        expectedFolder.pluginIDs = ["disabled", "a", "hidden"]
        #expect(try fixture.store.load(.device).items == [.folder(expectedFolder), .plugin("root-disabled"), .plugin("tail")])
    }

    @Test("An unplaced disabled Device plugin enters at the front of a folder and can return beside a disabled root anchor")
    func moveDisabledDevicePlugin() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let folder = Section.Folder(name: "Tools", pluginIDs: ["unavailable", "child"], isCollapsed: true)
        let device = try Section(items: [.folder(folder), .plugin("active")])
        let desktop = try Section(items: [.plugin("m-disabled")])
        try fixture.store.save(device, for: .device)
        try fixture.store.save(desktop, for: .desktop)
        let state = NectoPluginSidebarState(store: fixture.store)
        let active = ["active", "child"]
        let disabled = ["a-disabled", "m-disabled", "z-disabled"]
        let plugin = Section.Item.ID.plugin("m-disabled")

        #expect(state.move(
            location(plugin), to: .into(parentID: folder.id), in: .device,
            activePluginIDs: active, disabledPluginIDs: disabled
        ))
        var updatedFolder = folder
        updatedFolder.isCollapsed = false
        updatedFolder.pluginIDs = ["m-disabled", "unavailable", "child"]
        #expect(state[.device].items == [.folder(updatedFolder), .plugin("active")])
        #expect(try fixture.store.load(.device) == state[.device])
        #expect(state[.desktop] == desktop)

        #expect(state.move(
            location(plugin, parentID: folder.id),
            to: .beside(.plugin("a-disabled"), position: .after, parentID: nil), in: .device,
            activePluginIDs: active, disabledPluginIDs: disabled
        ))
        let rows = state[.device].visibleRows(activePluginIDs: active, disabledPluginIDs: disabled)
        #expect(rows.map(\.id) == [
            .folder(folder.id), .plugin("child"), .plugin("active"), .plugin("a-disabled"), plugin, .plugin("z-disabled"),
        ])
        #expect(rows.filter { $0.id == plugin }.allSatisfy { $0.parentID == nil && $0.isDimmed })
        #expect(try fixture.store.load(.device) == state[.device])
    }

    @Test("A folder of unavailable plugins can reorder at the root but cannot drop into another folder")
    func moveUnavailableFolder() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let folder = Section.Folder(name: "Tools", pluginIDs: ["unavailable"], isCollapsed: true)
        let destination = Section.Folder(name: "Destination")
        let saved = try Section(items: [.folder(folder), .folder(destination), .plugin("sibling")])
        try fixture.store.save(saved, for: .device)
        let state = NectoPluginSidebarState(store: fixture.store)
        let active = ["sibling"]
        #expect(state[.device].visibleRows(activePluginIDs: active, disabledPluginIDs: []).first?.id == .folder(folder.id))

        let source = location(.folder(folder.id))
        #expect(!state.move(source, to: .into(parentID: destination.id), in: .device,
                            activePluginIDs: active, disabledPluginIDs: []))
        #expect(try fixture.store.load(.device) == saved)

        #expect(state.reorder(
            source, relativeTo: location(.folder(destination.id)), position: .after,
            activePluginIDs: active, disabledPluginIDs: []
        ))
        let rows = state[.device].visibleRows(activePluginIDs: active, disabledPluginIDs: [])
        #expect(rows.map(\.id) == [.folder(destination.id), .folder(folder.id), .plugin("sibling")])
        #expect(rows.allSatisfy { !$0.isDimmed })
        #expect(try fixture.store.load(.device).items == [.folder(destination), .folder(folder), .plugin("sibling")])
    }

    @Test("Invalid parent changes leave shared state and stored data unchanged")
    func refuseInvalidParentChanges() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let hidden = Section.Folder(name: "Hidden", pluginIDs: ["unavailable"])
        let closed = Section.Folder(name: "Closed", pluginIDs: ["closed-child"], isCollapsed: true)
        let original = try Section(items: [.folder(hidden), .folder(closed), .plugin("active")])
        try fixture.store.save(original, for: .device)
        let state = NectoPluginSidebarState(store: fixture.store)
        let active = ["active", "closed-child"]
        let key = Store.Kind.device.sectionKey
        let bytes = fixture.defaults.data(forKey: key)

        #expect(!state.move(
            location(.plugin("unavailable"), parentID: hidden.id), to: .into(parentID: closed.id), in: .device,
            activePluginIDs: active, disabledPluginIDs: []
        ))
        #expect(!state.move(
            location(.plugin("active"), in: .desktop), to: .into(parentID: closed.id), in: .device,
            activePluginIDs: active, disabledPluginIDs: []
        ))
        #expect(!state.move(
            location(.plugin("active")), to: .beside(.plugin("closed-child"), position: .before, parentID: closed.id), in: .device,
            activePluginIDs: active, disabledPluginIDs: []
        ))
        #expect(fixture.defaults.data(forKey: key) == bytes)
        #expect(state[.device] == original)

        let rootSource = location(.plugin("active"))
        try #require(state.move(
            rootSource, to: .into(parentID: closed.id), in: .device,
            activePluginIDs: active, disabledPluginIDs: []
        ))
        let newer = state[.device]
        let newerBytes = fixture.defaults.data(forKey: key)
        #expect(!state.move(
            rootSource, to: .into(parentID: hidden.id), in: .device,
            activePluginIDs: active, disabledPluginIDs: []
        ))
        #expect(try fixture.store.load(.device) == newer)
        #expect(fixture.defaults.data(forKey: key) == newerBytes)
        #expect(state[.device] == newer)
    }

    @Test("A drop whose source or destination is hidden or in another section leaves storage unchanged")
    func refuseUnavailableAndCrossSectionDrops() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let folder = Section.Folder(name: "Tools", pluginIDs: ["nested"])
        let section = try Section(items: [.plugin("a"), .plugin("b"), .folder(folder)])
        try fixture.store.save(section, for: .device)
        try fixture.store.save(section, for: .desktop)
        let state = NectoPluginSidebarState(store: fixture.store)
        let original = try #require(fixture.defaults.data(forKey: Store.Kind.device.sectionKey))
        let a = location(.plugin("a"))
        let b = location(.plugin("b"))
        let absent = location(.plugin("absent"))

        #expect(!state.reorder(a, relativeTo: b, position: .after, activePluginIDs: ["b"], disabledPluginIDs: []))
        #expect(!state.reorder(b, relativeTo: absent, position: .after, activePluginIDs: ["b"], disabledPluginIDs: []))
        #expect(!state.reorder(
            b, relativeTo: location(.plugin("a"), in: .desktop), position: .before,
            activePluginIDs: ["a", "b"], disabledPluginIDs: []
        ))
        #expect(state[.device] == section)
        #expect(state[.desktop] == section)
        #expect(fixture.defaults.data(forKey: Store.Kind.device.sectionKey) == original)
    }

    @Test("A drop rechecks the saved parent and cancels when the source has moved")
    func refuseStaleParentDrop() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let left = Section.Folder(name: "Left", pluginIDs: ["a", "b"])
        let right = Section.Folder(name: "Right")
        let before = try Section(items: [.folder(left), .folder(right)])
        try fixture.store.save(before, for: .device)
        let state = NectoPluginSidebarState(store: fixture.store)

        var newLeft = left
        newLeft.pluginIDs = ["b"]
        var newRight = right
        newRight.pluginIDs = ["a"]
        let latest = try Section(items: [.folder(newLeft), .folder(newRight)])
        try fixture.store.save(latest, for: .device)
        let original = try #require(fixture.defaults.data(forKey: Store.Kind.device.sectionKey))

        #expect(!state.reorder(
            location(.plugin("a"), parentID: left.id), relativeTo: location(.plugin("b"), parentID: left.id),
            position: .after, activePluginIDs: ["a", "b"], disabledPluginIDs: []
        ))
        #expect(state[.device] == latest)
        #expect(fixture.defaults.data(forKey: Store.Kind.device.sectionKey) == original)
    }

    @Test("A reorder that finds an unreadable layout publishes the reset even if its folder is gone")
    func reorderAfterRecovery() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let folder = Section.Folder(name: "Tools", pluginIDs: ["a", "b"])
        try fixture.store.save(try Section(items: [.folder(folder)]), for: .device)
        let state = NectoPluginSidebarState(store: fixture.store)
        fixture.defaults.set(Data("invalid".utf8), forKey: Store.Kind.device.sectionKey)

        #expect(!state.reorder(
            location(.plugin("b"), parentID: folder.id), relativeTo: location(.plugin("a"), parentID: folder.id),
            position: .before, activePluginIDs: ["a", "b"], disabledPluginIDs: []
        ))
        #expect(state[.device].items.isEmpty)
        #expect(try fixture.store.load(.device).items.isEmpty)
        #expect(state.reorder(
            location(.plugin("b")), relativeTo: location(.plugin("a")),
            position: .before, activePluginIDs: ["a", "b"], disabledPluginIDs: []
        ))
        #expect(try fixture.store.load(.device).items == [.plugin("b"), .plugin("a")])
    }

    @Test("Root creation and deletion preserve other folders' saved collapse state")
    func persistCollapseState() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let closed = Section.Folder(name: "Tools", pluginIDs: ["offline"], isCollapsed: true)
        let other = Section.Folder(name: "Logs", pluginIDs: ["visible"])
        let section = try Section(items: [.folder(closed), .folder(other)])
        try fixture.store.save(section, for: .desktop)
        let state = NectoPluginSidebarState(store: fixture.store)
        #expect(state[.desktop] == section)

        let id = try state.edit(.desktop) { try $0.createFolder(defaultName: "New Folder") }
        let created = Section.Folder(id: id, name: "New Folder")
        #expect(state[.desktop].items == [.folder(closed), .folder(other), .folder(created)])
        try state.edit(.desktop) { try $0.toggleFolder(other.id) }
        let reloaded = NectoPluginSidebarState(store: fixture.store)
        #expect(reloaded[.desktop].visibleRows(activePluginIDs: ["visible"], disabledPluginIDs: []).map(\.id) == [
            .folder(closed.id), .folder(other.id), .folder(id),
        ])
        try reloaded.edit(.desktop) { try $0.deleteFolder(closed.id) }
        #expect(reloaded[.desktop].folder(withID: other.id)?.isCollapsed == true)
        #expect(reloaded[.desktop].folder(withID: id)?.isCollapsed == false)
        #expect(try fixture.store.load(.desktop) == reloaded[.desktop])
    }

    @Test("The store writes explicit root and folder keys and reads the same shape")
    func explicitSavedShape() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let folder = Section.Folder(name: "Archive", pluginIDs: ["sample"], isCollapsed: true)
        let expected = try Section(items: [.folder(folder), .plugin("root")])
        let key = Store.Kind.desktop.sectionKey
        let json = """
        {"items":[{"folder":{
            "id":"\(folder.id.uuidString)","name":"Archive","pluginIDs":["sample"],"isCollapsed":true
        }},{"pluginID":"root"}]}
        """
        fixture.defaults.set(Data(json.utf8), forKey: key)
        #expect(try fixture.store.load(.desktop) == expected)
        try fixture.store.save(expected, for: .desktop)
        let saved = try #require(fixture.defaults.data(forKey: key))
        let savedLayout = try JSONSerialization.jsonObject(with: saved) as? NSDictionary
        let explicitLayout = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? NSDictionary
        #expect(savedLayout == explicitLayout)
    }

    @Test("An old development layout or nested value resets to the default section")
    func rejectNestedLayouts() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        fixture.defaults.set(["legacy"], forKey: "pluginOrder")
        let key = Store.Kind.desktop.sectionKey
        let id = UUID().uuidString
        let oldDevelopmentJSON = """
        {"items":[{"folder":{"_0":{"id":"\(id)","name":"Archive","children":[{"plugin":{"_0":"sample"}}]}}}]}
        """
        let nestedFolderJSON = """
        {"items":[{"folder":{"id":"\(id)","name":"Archive","pluginIDs":[{"folder":{}}],"isCollapsed":false}}]}
        """
        for json in [oldDevelopmentJSON, nestedFolderJSON] {
            fixture.defaults.set(Data(json.utf8), forKey: key)
            #expect(try fixture.store.load(.desktop).items.isEmpty)
        }
    }

    @Test("A saved folder name with an internal line break resets the section")
    func rejectInvalidSavedFolderName() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let invalid: [Section.Item] = [.folder(.init(name: "Tools\nArchive", pluginIDs: ["sample"]))]
        let saved = try JSONEncoder().encode(["items": invalid])
        let key = Store.Kind.desktop.sectionKey
        fixture.defaults.set(saved, forKey: key)

        #expect(try fixture.store.load(.desktop) == Section())
        #expect(fixture.defaults.data(forKey: key) != saved)
    }

    @Test("Disabling a Desktop plugin keeps its former folder and re-enabling it lists it at the root")
    func detachDisabledDesktopPlugin() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let inspector = plugin(id: "inspector", name: "Inspector")
        let folder = Section.Folder(name: "Utilities", pluginIDs: [inspector.id], isCollapsed: true)
        let sibling = Section.Folder(name: "Archive", isCollapsed: true)
        let original = try Section(items: [.folder(folder), .folder(sibling), .plugin("before"), .plugin("after")])
        try fixture.store.save(original, for: .desktop)
        let state = NectoPluginSidebarState(store: fixture.store)

        #expect(try state.setEnabled(inspector, enabled: false) == [inspector.id])
        #expect(fixture.defaults.stringArray(forKey: "disabledPluginIDs") == [inspector.id])
        var empty = folder
        empty.pluginIDs = []
        let detached: [Section.Item] = [
            .folder(empty), .folder(sibling), .plugin("before"), .plugin("after"), .plugin(inspector.id),
        ]
        #expect(state[.desktop].items == detached)
        #expect(try fixture.store.load(.desktop).items == detached)
        let whileDisabled = state[.desktop].visibleRows(activePluginIDs: ["before", "after"], disabledPluginIDs: [])
        #expect(whileDisabled.map(\.id) == [.folder(folder.id), .folder(sibling.id), .plugin("before"), .plugin("after")])
        #expect(whileDisabled.allSatisfy { !$0.isDimmed })

        let enabled = try state.setEnabled(inspector, enabled: true)
        #expect(enabled.isEmpty)
        #expect(state[.desktop].items == detached)
        let catalog = [inspector, plugin(id: "after", name: "After"), plugin(id: "before", name: "Before")]
        let sorted = NectoPluginLibrary.sorted(catalog, by: state[.desktop].pluginIDs).map(\.id)
        #expect(sorted == ["before", "after", inspector.id])
        let afterEnable = state[.desktop].visibleRows(activePluginIDs: sorted, disabledPluginIDs: [])
        #expect(afterEnable.last?.id == .plugin(inspector.id))
        #expect(afterEnable.last?.parentID == nil)
    }

    @Test("Disabling a desktop plugin already at the root preserves its stored placement")
    func keepDesktopRootPlacement() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let root = plugin(id: "root", name: "Root")
        let state = NectoPluginSidebarState(store: fixture.store)
        let latest = try Section(items: [.plugin(root.id), .plugin("tail")])
        try fixture.store.save(latest, for: .desktop)
        let key = Store.Kind.desktop.sectionKey
        let original = try #require(fixture.defaults.data(forKey: key))

        #expect(try state.setEnabled(root, enabled: false) == [root.id])
        #expect(try state.setEnabled(root, enabled: true).isEmpty)
        #expect(fixture.defaults.data(forKey: key) == original)
        #expect(state[.desktop] == latest)
    }

    @Test("Device disablement moves once within the current folder and enabling keeps a manual reorder")
    func retainDeviceMembership() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let device = plugin(id: "stream", name: "Stream", source: .device(appName: "Example", appBundleID: "com.example.app"))
        let deviceFolder = Section.Folder(name: "Capture", pluginIDs: [device.id, "child", "hidden"])
        let desktopFolder = Section.Folder(name: "Tools", pluginIDs: [device.id])
        let deviceSection = try Section(items: [.folder(deviceFolder), .plugin("tail")])
        let desktopSection = try Section(items: [.folder(desktopFolder)])
        try fixture.store.save(deviceSection, for: .device)
        try fixture.store.save(desktopSection, for: .desktop)
        let state = NectoPluginSidebarState(store: fixture.store)

        #expect(try state.setEnabled(device, enabled: false, availableDevicePluginIDs: [device.id, "child", "tail", "unplaced"]) == [device.id])
        #expect(state[.device].folder(withID: deviceFolder.id)?.pluginIDs == [
            "child", "hidden", device.id,
        ])
        #expect(!state[.device].pluginIDs.contains("unplaced"))
        let disabled = state[.device].visibleRows(activePluginIDs: ["child", "tail"], disabledPluginIDs: [device.id])
        #expect(disabled.map(\.id) == [.folder(deviceFolder.id), .plugin("child"), .plugin(device.id), .plugin("tail")])
        #expect(disabled.filter(\.isDimmed).map(\.id) == [.plugin(device.id)])

        #expect(state.reorder(
            location(.plugin(device.id), parentID: deviceFolder.id),
            relativeTo: location(.plugin("child"), parentID: deviceFolder.id),
            position: .before, activePluginIDs: ["child", "tail"], disabledPluginIDs: [device.id]
        ))
        let reopened = NectoPluginSidebarState(store: fixture.store)
        #expect(try reopened.setEnabled(device, enabled: false) == [device.id])
        #expect(reopened[.device] == deviceSection)
        #expect(try reopened.setEnabled(device, enabled: true).isEmpty)
        #expect(reopened[.device] == deviceSection)
        #expect(try fixture.store.load(.device) == deviceSection)
        #expect(try fixture.store.load(.desktop) == desktopSection)
    }

    @Test("Disabling an unplaced Device root moves it after saved hidden items and the other visible roots")
    func disableUnplacedDeviceRoot() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let device = plugin(id: "b", name: "B", source: .device(appName: "Example", appBundleID: "com.example.app"))
        let saved = try Section(items: [.plugin("a"), .plugin("hidden")])
        try fixture.store.save(saved, for: .device)
        _ = NectoPluginLibrary.setEnabled("off", false, in: fixture.defaults)
        let state = NectoPluginSidebarState(store: fixture.store)

        #expect(try state.setEnabled(device, enabled: false, availableDevicePluginIDs: ["a", "b", "c", "off"]) == ["off", "b"])
        #expect(try fixture.store.load(.device).pluginIDs == ["a", "hidden", "c", "off", "b"])
        let rows = state[.device].visibleRows(activePluginIDs: ["a", "c"], disabledPluginIDs: ["off", "b"])
        #expect(rows.map(\.id) == [.plugin("a"), .plugin("c"), .plugin("off"), .plugin("b")])
        #expect(try state.setEnabled(device, enabled: true) == ["off"])
        #expect(try fixture.store.load(.device).pluginIDs == ["a", "hidden", "c", "off", "b"])
    }

    @Test("Disabling a plugin recovers its unreadable saved section and keeps other enablement", arguments: Store.Kind.allCases)
    func disableAfterRecovery(_ kind: NectoPluginSidebarStore.Kind) throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source: NectoInstalledPlugin.Source = kind == .desktop
            ? .installed : .device(appName: "Example", appBundleID: "com.example.app")
        let inspector = plugin(id: "inspector", name: "Inspector", source: source)
        let saved = try Section(items: [.folder(.init(name: "Tools", pluginIDs: [inspector.id]))])
        let otherKind: Store.Kind = kind == .desktop ? .device : .desktop
        try fixture.store.save(saved, for: kind)
        try fixture.store.save(saved, for: otherKind)
        _ = NectoPluginLibrary.setEnabled("already-disabled", false, in: fixture.defaults)
        let state = NectoPluginSidebarState(store: fixture.store)
        fixture.defaults.set(Data("invalid".utf8), forKey: kind.sectionKey)

        #expect(try state.setEnabled(inspector, enabled: false) == ["already-disabled", inspector.id])
        #expect(fixture.defaults.stringArray(forKey: "disabledPluginIDs") == ["already-disabled", inspector.id])
        let recoveredItems: [Section.Item] = kind == .desktop ? [] : [.plugin(inspector.id)]
        #expect(state[kind].items == recoveredItems)
        let reopened = NectoPluginSidebarState(store: fixture.store)
        #expect(reopened[kind].items == recoveredItems)
        #expect(reopened[otherKind] == saved)
    }

    private func location(
        _ id: Section.Item.ID,
        in kind: Store.Kind = .device,
        parentID: UUID? = nil
    ) -> NectoPluginSidebarState.ItemLocation {
        .init(kind: kind, id: id, parentID: parentID)
    }

    private func plugin(id: String, name: String, source: NectoInstalledPlugin.Source = .installed) -> NectoInstalledPlugin {
        let manifest = NectoPluginManifest(
            id: id, name: name, description: "Example plugin", version: "1.0.0", author: "Necto tests",
            icon: .init(systemName: "circle"), assets: [], allowedOrigins: [], operations: []
        )
        let archive = NectoPanelArchive(files: [])
        return NectoInstalledPlugin(
            manifest: manifest, rootURL: FileManager.default.temporaryDirectory,
            source: source, archive: archive, contentIdentity: archive.contentHash
        )
    }
}
