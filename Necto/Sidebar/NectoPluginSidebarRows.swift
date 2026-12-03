//
//  Copyright (c) 2026 Viva Republica, Inc.
//

import SwiftUI

enum NectoPluginSidebarRowID: Hashable {
    case plugin(String)
    case folder(NectoPluginSidebarStore.Kind, UUID)
}

struct NectoPluginSidebarRows: View {
    typealias Section = NectoPluginSidebarSection
    /// The gap `SidebarItem` leaves outside its background.
    private static let rowInset: CGFloat = 8

    struct PluginAnchor: Hashable {
        let kind: NectoPluginSidebarStore.Kind
        let id: String
    }

    struct Actions {
        let expandFolder: (UUID, Bool) -> Void
        let renameFolder: (Section.Folder) -> Void
        let deleteFolder: (UUID) -> Void
        let setEnabled: (NectoInstalledPlugin, Bool) -> Void
        let reorder: (Section.Item.ID, Section.Item.ID, Section.InsertionPosition, UUID?) -> Void
        let dragProvider: (Section.Row) -> NSItemProvider?
        let dropFeedback: NectoPluginSidebarDropTarget.Feedback
        let acceptsDrop: () -> Bool
        let allowsDrop: (Section.MoveDestination) -> Bool
        let receiveDrop: (Section.MoveDestination, [NSItemProvider]) -> Bool
    }

    let kind: NectoPluginSidebarStore.Kind
    let rows: [Section.Row]
    let plugins: [String: NectoInstalledPlugin]
    let scale: CGFloat
    let selectedPluginID: String?
    let actions: Actions

    private struct IdentifiedRow: Identifiable {
        let row: Section.Row
        let kind: NectoPluginSidebarStore.Kind

        var id: NectoPluginSidebarRowID {
            switch row.id {
            case .plugin(let id): .plugin(id)
            case .folder(let id): .folder(kind, id)
            }
        }
    }

    var body: some View {
        // A folder and its plugins are separate elements: List rejects drops below an
        // element that draws several rows, so nothing could land after an expanded folder.
        ForEach(rows.map { IdentifiedRow(row: $0, kind: kind) }) { entry in
            let row = entry.row
            switch row.item {
            case .plugin:
                pluginEntry(entry)
            case .folder(let folder):
                let isSelected = folder.isCollapsed && selectedPluginID.map {
                    plugins[$0] != nil && folder.pluginIDs.contains($0)
                } == true
                // Not a DisclosureGroup: AppKit then reserves a chevron column in front of
                // every row in the list, including the ones that cannot expand.
                folderRow(folder, isSelected: isSelected)
                    .overlay { dropRegions(for: row, center: .into(parentID: folder.id)) }
                    .tag(entry.id)
                    .itemProvider { actions.dragProvider(row) }
            }
        }
        .onMove(perform: reorder)
    }

    @ViewBuilder
    private func pluginEntry(_ entry: IdentifiedRow) -> some View {
        let row = entry.row
        if case .plugin(let id) = row.item, let plugin = plugins[id] {
            pluginRow(plugin, isDimmed: row.isDimmed)
                .id(PluginAnchor(kind: kind, id: id))
                .overlay { dropRegions(for: row) }
                .padding(.leading, row.parentID == nil ? 0 : NectoTheme.sidebarIndentation)
                .tag(entry.id)
                .itemProvider { actions.dragProvider(row) }
        }
    }

    private func reorder(_ sources: IndexSet, to destination: Int) {
        guard let insertion = Section.insertion(from: sources, to: destination, in: rows) else { return }
        actions.reorder(insertion.source.id, insertion.anchor.id, insertion.position, insertion.source.parentID)
    }

    private func dropRegions(for row: Section.Row, center: Section.MoveDestination? = nil) -> some View {
        NectoPluginSidebarDropTarget(
            kind: kind, rowID: row.id, parentID: row.parentID,
            before: row.dropDestination(.before), center: center, after: row.dropDestination(.after),
            afterRowID: row.lastVisibleChildID ?? row.id,
            afterLeadingExtension: row.lastVisibleChildID == nil ? 0 : NectoTheme.sidebarIndentation,
            feedback: actions.dropFeedback, acceptsDrop: actions.acceptsDrop,
            allowsDrop: actions.allowsDrop, receive: actions.receiveDrop
        )
        .frame(minHeight: NectoTheme.rowHeight * scale)
        .padding(.leading, Self.rowInset)
    }

    private func pluginRow(_ plugin: NectoInstalledPlugin, isDimmed: Bool) -> some View {
        let isSelected = selectedPluginID == plugin.id
        return SidebarItem(
            title: plugin.manifest.name,
            systemImage: plugin.manifest.icon.systemName,
            trailing: isDimmed ? NectoL10n.text("off") : plugin.manifest.version,
            isSelected: isSelected,
            scale: scale,
            isDimmed: isDimmed
        )
        .contextMenu {
            if kind == .device {
                Button(NectoL10n.text(isDimmed ? "Enable" : "Disable")) {
                    actions.setEnabled(plugin, isDimmed)
                }
            }
        }
        .plainRow(isSelected: isSelected)
    }

    private func folderRow(_ folder: Section.Folder, isSelected: Bool) -> some View {
        SidebarItem(
            title: folder.name,
            systemImage: folder.isCollapsed ? "chevron.right" : "chevron.down",
            trailing: "",
            isSelected: isSelected,
            scale: scale,
            isExpanded: !folder.isCollapsed
        )
        .accessibilityIdentifier("sidebar.plugin.folder.\(kind.rawValue).\(folder.id.uuidString)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction { actions.expandFolder(folder.id, folder.isCollapsed) }
        .contextMenu {
            Button(NectoL10n.text("Rename Folder")) { actions.renameFolder(folder) }
            Button(NectoL10n.text("Delete Folder"), role: .destructive) { actions.deleteFolder(folder.id) }
        }
        .plainRow(isSelected: isSelected)
    }
}
