import SwiftUI
import SwiftData

// MARK: - Tank Template List View

struct TankTemplateListView: View {
    @Query(sort: \TankTemplate.name) private var templates: [TankTemplate]
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var showAddTemplate = false
    @State private var selectedTemplate: TankTemplate?
    @State private var showDeleteConfirmation = false
    @State private var templateToDelete: IndexSet?

    // MARK: - Body

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground().ignoresSafeArea()

                if templates.isEmpty {
                    ContentUnavailableView(
                        "No Tank Templates",
                        systemImage: "cylinder",
                        description: Text("Create templates for your frequently used tanks to quickly fill in tank details when logging dives.")
                    )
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
                    if let offsets = templateToDelete { confirmDeleteTemplates(offsets: offsets) }
                    templateToDelete = nil
                }
            } message: {
                Text("This action is irreversible. The tank template will be permanently deleted.")
            }
            .sheet(isPresented: $showAddTemplate) {
                AddTankTemplateView()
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
            ForEach(templates) { template in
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
                        if let index = templates.firstIndex(of: template) {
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
        templateToDelete = offsets
        showDeleteConfirmation = true
    }

    private func confirmDeleteTemplates(offsets: IndexSet) {
        withAnimation {
            for index in offsets {
                modelContext.delete(templates[index])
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
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.quaternary)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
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
