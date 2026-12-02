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
    private static let iconSpacing: CGFloat = 4
    private static let backgroundLeadingExtension: CGFloat = 4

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
    let siblingsByParent: [UUID?: [Section.Row]]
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
        let roots = siblingsByParent[nil, default: []]
        ForEach(roots.map { IdentifiedRow(row: $0, kind: kind) }) { entry in
            let row = entry.row
            switch row.item {
            case .plugin:
                pluginEntry(entry)
            case .folder(let folder):
                let isSelected = folder.isCollapsed && selectedPluginID.map {
                    plugins[$0] != nil && folder.pluginIDs.contains($0)
                } == true
                DisclosureGroup(isExpanded: expansion(for: folder)) {
                    folderPlugins(folder.id)
                } label: {
                    folderLabel(folder, isSelected: isSelected)
                        .modifier(FolderHighlight(
                            isSelected: isSelected, scale: scale, leadingExtension: Self.backgroundLeadingExtension
                        ))
                        .overlay { dropRegions(for: row, center: .into(parentID: folder.id)) }
                        .tag(entry.id)
                        .listRowSeparator(.hidden)
                        .itemProvider { actions.dragProvider(row) }
                }
                .listRowSeparator(.hidden)
            }
        }
        .onMove { sources, destination in
            reorder(sources, to: destination, in: roots)
        }
    }

    private func folderPlugins(_ folderID: UUID) -> some View {
        let children = siblingsByParent[folderID, default: []]
        return ForEach(children.map { IdentifiedRow(row: $0, kind: kind) }) { entry in
            pluginEntry(entry)
        }
        .onMove { sources, destination in
            reorder(sources, to: destination, in: children)
        }
    }

    @ViewBuilder
    private func pluginEntry(_ entry: IdentifiedRow) -> some View {
        let row = entry.row
        if case .plugin(let id) = row.item, let plugin = plugins[id] {
            pluginRow(plugin, isDimmed: row.isDimmed)
                .id(PluginAnchor(kind: kind, id: id))
                .overlay { dropRegions(for: row) }
                .tag(entry.id)
                .itemProvider { actions.dragProvider(row) }
        }
    }

    private func reorder(_ sources: IndexSet, to destination: Int, in siblings: [Section.Row]) {
        guard let insertion = Section.insertion(from: sources, to: destination, in: siblings) else { return }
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
    }

    private func expansion(for folder: Section.Folder) -> Binding<Bool> {
        Binding(
            get: { !folder.isCollapsed },
            set: { actions.expandFolder(folder.id, $0) }
        )
    }

    private func pluginRow(_ plugin: NectoInstalledPlugin, isDimmed: Bool) -> some View {
        let isSelected = selectedPluginID == plugin.id
        return SidebarItem(
            title: plugin.manifest.name,
            systemImage: plugin.manifest.icon.systemName,
            trailing: isDimmed ? NectoL10n.text("off") : plugin.manifest.version,
            isSelected: isSelected,
            scale: scale,
            isDimmed: isDimmed,
            leadingInset: 0,
            iconSpacing: Self.iconSpacing,
            backgroundLeadingExtension: Self.backgroundLeadingExtension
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

    private func folderLabel(_ folder: Section.Folder, isSelected: Bool) -> some View {
        let label = HStack(spacing: Self.iconSpacing) {
            Image(systemName: "folder")
                .frame(width: SidebarItem.iconWidth)
                .accessibilityHidden(true)
            Text(folder.name)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        return label
            .font(.necto(.label, scale: scale))
            .foregroundStyle(isSelected ? NectoTheme.text : NectoTheme.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("sidebar.plugin.folder.\(kind.rawValue).\(folder.id.uuidString)")
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .contextMenu {
                Button(NectoL10n.text("Rename Folder")) { actions.renameFolder(folder) }
                Button(NectoL10n.text("Delete Folder"), role: .destructive) { actions.deleteFolder(folder.id) }
            }
    }
}

private struct FolderHighlight: ViewModifier {
    let isSelected: Bool
    let scale: CGFloat
    let leadingExtension: CGFloat
    @State private var isHovering = false

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: NectoTheme.radiusControl)
                    .fill(isSelected ? NectoTheme.selected : isHovering ? NectoTheme.hover : .clear)
                    .frame(height: NectoTheme.rowHeight * scale)
                    .padding(.leading, -leadingExtension)
                    .padding(.trailing, 8)
                    .allowsHitTesting(false)
            }
            .onHover { isHovering = $0 }
    }
}
