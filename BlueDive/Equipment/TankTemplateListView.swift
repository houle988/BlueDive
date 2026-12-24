import SwiftUI
import SwiftData

// MARK: - Tank Template List View

struct TankTemplateListView: View {
    @Query(sort: \TankTemplate.name) private var templates: [TankTemplate]
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    /// The main window's diver filter: with a diver, the list shows that diver's templates and
    /// the templates for every diver.
    @AppStorage(DiverFilter.storageKey) private var selectedDiver: String = ""

    @State private var showAddTemplate = false
    @State private var selectedTemplate: TankTemplate?
    @State private var showDeleteConfirmation = false
    /// The templates a delete asks about, kept as objects: the shown list can change (the diver
    /// filter, iCloud) while the confirmation is open.
    @State private var templateToDelete: [TankTemplate]?

    private var shownTemplates: [TankTemplate] {
        selectedDiver.isEmpty ? templates : templates.filter { $0.applies(toDiver: selectedDiver) }
    }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground().ignoresSafeArea()

                if shownTemplates.isEmpty && !templates.isEmpty {
                    // Every template belongs to another diver: say why the list is empty.
                    NoEntriesForDiverView(
                        title: Text("No Tank Templates for \(selectedDiver)"),
                        description: Text("This list shows the templates for \(selectedDiver) and for every diver. Choose All Divers in the diver filter to see the others.")
                    )
                } else if shownTemplates.isEmpty {
                    ContentUnavailableView(
                        "No Tank Templates",
                        systemImage: "cylinder",
                        description: Text("Create templates for your frequently used tanks to quickly fill in tank details when logging dives.")
                    )
                    #if os(macOS)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    #endif
                } else {
                    templateList
                }
            }
            .navigationTitle("Tank Templates")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.large)
            #endif
            .toolbar { toolbarContent }
            .alert("Delete tank template?", isPresented: $showDeleteConfirmation) {
                Button("Cancel", role: .cancel) { templateToDelete = nil }
                Button("Delete", role: .destructive) {
                    if let toDelete = templateToDelete { confirmDeleteTemplates(toDelete) }
                    templateToDelete = nil
                }
            } message: {
                Text("This action is irreversible. The tank template will be permanently deleted.")
            }
            .sheet(isPresented: $showAddTemplate) {
                AddTankTemplateView(prefilledDiverName: selectedDiver)
                    .standardSheetPresentation()
            }
            .sheet(item: $selectedTemplate) { template in
                EditTankTemplateView(template: template)
                    .standardSheetPresentation()
            }
        }
    }

    // MARK: - Template List

    private var templateList: some View {
        List {
            if !selectedDiver.isEmpty {
                // The list follows the main window's diver filter: say so, as templates of other
                // divers are not shown.
                Text("Templates for \(selectedDiver) and for every diver.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .listRowBackground(Color.clear)
            }
            ForEach(shownTemplates) { template in
                Button {
                    selectedTemplate = template
                } label: {
                    TankTemplateRow(template: template)
                }
                .buttonStyle(.plain)
                #if os(macOS)
                // macOS does not synthesize swipe-to-delete from .onDelete (iOS does): add it
                // explicitly, routed through the same handler (and confirmation) as .onDelete.
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button(role: .destructive) {
                        if let index = shownTemplates.firstIndex(of: template) {
                            deleteTemplates(at: IndexSet(integer: index))
                        }
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .tint(.red)
                }
                #endif
            }
            .onDelete(perform: deleteTemplates)
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            closeToolbarButton { dismiss() }
        }
        ToolbarItem(placement: .sheetPrimaryAction) {
            Button {
                showAddTemplate = true
            } label: {
                Image(systemName: "plus")
                    .foregroundStyle(.cyan)
            }
            .accessibilityLabel(Text("Add Tank Template"))
        }
    }

    // MARK: - Delete

    private func deleteTemplates(at offsets: IndexSet) {
        templateToDelete = offsets.map { shownTemplates[$0] }
        showDeleteConfirmation = true
    }

    private func confirmDeleteTemplates(_ toDelete: [TankTemplate]) {
        withAnimation {
            for template in toDelete where !template.isDeleted && template.modelContext != nil {
                modelContext.delete(template)
            }
            try? modelContext.save()
        }
    }
}

// MARK: - Tank Template Row

struct TankTemplateRow: View {
    let template: TankTemplate

    var body: some View {
        HStack(spacing: 14) {
            // Icon
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.blue.opacity(0.12))
                    .frame(width: 44, height: 44)

                Image(systemName: "cylinder")
                    .font(.title3)
                    .foregroundStyle(.blue)
            }

            // Details
            VStack(alignment: .leading, spacing: 4) {
                Text(template.name)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(verbatim: template.summaryDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                mixAndBrandLine

                diverAndBluetoothLine
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.quaternary)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    /// The last line: the template's diver (when it has one), then the Bluetooth tag (when set
    /// to match). A long name is truncated, never the tag.
    @ViewBuilder
    private var diverAndBluetoothLine: some View {
        let diver = template.trimmedDiverName
        if diver != nil || template.matchOnBluetoothImport {
            HStack(spacing: 8) {
                if let diver {
                    HStack(spacing: 4) {
                        Image(systemName: "person.fill")
                        Text(verbatim: diver)
                            .lineLimit(1)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityElement(children: .combine)
                }
                if template.matchOnBluetoothImport {
                    bluetoothTag
                }
            }
        }
    }

    /// Match on Bluetooth import, as a tag on the last line, under the mix it matches by.
    /// "Bluetooth" is the same in every language.
    private var bluetoothTag: some View {
        HStack(spacing: 3) {
            Image(systemName: "dot.radiowaves.left.and.right")
            Text(verbatim: "Bluetooth")
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.blue)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Capsule().fill(Color.blue.opacity(0.15)))
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Match on Bluetooth import"))
    }

    /// The gas mix and the brand / model on one line ("Air · Catalina / S6"), each shown alone
    /// when the other is missing. The mix comes first and is never cut off (a long brand / model
    /// is truncated instead); it is on its own, not in the summary line, which can be cut off.
    /// A stored mix whose percentages break Edit Gas's limits (from a file) is shown in orange,
    /// so the template Edit Gas cannot copy from is easy to find.
    @ViewBuilder
    private var mixAndBrandLine: some View {
        let mix = TankTemplate.validatedGasMix(o2: template.o2, he: template.he)
        let mfrModel = template.manufacturerAndModel
        if mix != nil || mfrModel != nil {
            let copyable = template.gasMixPercentages != nil
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                if let mix {
                    Text(verbatim: TankData.gasDisplayName(o2Percentage: Int((mix.o2 * 100).rounded()),
                                                           hePercentage: Int((mix.he * 100).rounded())))
                        .foregroundStyle(copyable ? Color.secondary : Color.orange)
                        .fixedSize()
                }
                if let mfrModel {
                    Text(verbatim: mix == nil ? mfrModel : " · " + mfrModel)
                        .foregroundStyle(.tertiary)
                }
            }
            .font(.caption)
            .lineLimit(1)
            .accessibilityElement(children: .combine)
            // The colour alone does not reach VoiceOver: say it in the value.
            .accessibilityValue(mix != nil && !copyable ? Text("Outside the limits of Edit Gas") : Text(verbatim: ""))
        }
    }
}

// MARK: - Preview

#Preview {
    TankTemplateListView()
        .modelContainer(for: TankTemplate.self, inMemory: true)
}
