import SwiftUI
import SwiftData

// MARK: - Merge Order

/// Resolves which of two dives is the earlier one (kept as the merge base) and which is the
/// later one (samples appended, then deleted).
///
/// Shared by `ContentView.mergeDives` and the merge confirmation message so the dialog always
/// names the dive that will actually be deleted. Keep this as the single source of truth — when
/// the two disagreed, the confirmation could name one dive and the merge delete the other.
enum DiveMergeOrder {
    static func resolve(_ diveA: Dive, _ diveB: Dive) -> (earlier: Dive, later: Dive) {
        // Primary signal: timestamp. Tiebreaker: tank start pressure (more gas = start of dive),
        // so that dives with identical timestamps (e.g. date-only precision) are ordered correctly.
        if diveA.timestamp != diveB.timestamp {
            return diveA.timestamp < diveB.timestamp ? (diveA, diveB) : (diveB, diveA)
        }
        let aStart = diveA.tanks.first?.startPressure ?? 0
        let bStart = diveB.tanks.first?.startPressure ?? 0
        return aStart >= bStart ? (diveA, diveB) : (diveB, diveA)
    }
}

// MARK: - Merge Dives Sheet

struct MergeDivesSheet: View {
    let dives: [Dive]
    let onMerge: (Dive, Dive) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var selectedDiveA: Dive?
    @State private var selectedDiveB: Dive?
    @State private var showConfirmation = false
    @State private var searchText = ""
    @State private var searchCache = DivePickerSearchCache<Dive>()

    /// `initialDive` is chosen as the first dive when the sheet opens (the dive list's
    /// Options → Merge with…).
    init(dives: [Dive], initialDive: Dive? = nil, onMerge: @escaping (Dive, Dive) -> Void) {
        self.dives = dives
        self.onMerge = onMerge
        _selectedDiveA = State(initialValue: initialDive)
    }

    private var filteredDives: [Dive] {
        searchCache.shown(dives, query: searchText.trimmingCharacters(in: .whitespaces)) { search, dive in
            DivePicker.matches(search, siteName: dive.siteName, location: dive.location,
                               country: dive.siteCountry, diveNumber: dive.diveNumber)
        }
    }

    /// Whether a photo import or conversion is writing to one of the selected dives. Merging
    /// then would move only the photos saved so far and delete the later dive under the
    /// running import (observable: the Merge button re-enables when the import ends).
    private var selectionIsImportingPhotos: Bool {
        [selectedDiveA, selectedDiveB].contains { dive in
            dive.map { PhotoImporter.isBusy($0.persistentModelID) } ?? false
        }
    }

    /// Quick summary for the confirmation dialog
    private var mergeSummary: String {
        guard let a = selectedDiveA, let b = selectedDiveB else { return "" }
        // Must match mergeDives exactly, or the dialog names the wrong dive as deleted.
        let (earlier, later) = DiveMergeOrder.resolve(a, b)
        let format = NSLocalizedString(
            "Keep \"%@\" (%@) and append samples from \"%@\" (%@). The second dive will be deleted.",
            bundle: .forAppLanguage(),
            comment: "Merge confirmation message showing which dive is kept and which is deleted"
        )
        let summary = String(
            format: format,
            earlier.siteName,
            DiveSummary.startText(earlier.timestamp, in: earlier.importTimeZone, locale: locale),
            later.siteName,
            DiveSummary.startText(later.timestamp, in: later.importTimeZone, locale: locale)
        )
        // Disclose that combined stats span the surface interval: the merged profile keeps
        // the surface interval between the two dives, so duration, average depth and SAC are
        // computed over the whole excursion rather than each dive's submerged time.
        let note = NSLocalizedString(
            "Note: the merged dive's duration, average depth, and SAC include the surface interval between the two dives.",
            bundle: .forAppLanguage(),
            value: "Note: the merged dive's duration, average depth, and SAC include the surface interval between the two dives.",
            comment: "Disclosure in the merge confirmation that combined stats span the surface interval"
        )
        return summary + "\n\n" + note
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    mergeHeaderSection
                    mergeSelectionSection
                    mergeDiveListSection
                }
                .padding()
            }
            .background(AppBackground().ignoresSafeArea())
            .navigationTitle("Merge Dives")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.large)
            #endif
            .toolbar { mergeToolbarContent }
        }

        .alert("Merge dives?", isPresented: $showConfirmation) {
            Button("Cancel", role: .cancel) { }
            Button("Merge", role: .destructive) {
                if let a = selectedDiveA, let b = selectedDiveB, !selectionIsImportingPhotos {
                    onMerge(a, b)
                    dismiss()
                }
            }
        } message: {
            Text(mergeSummary)
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var mergeToolbarContent: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Cancel") {
                dismiss()
            }
        }
        ToolbarItem(placement: .confirmationAction) {
            Button("Merge") {
                showConfirmation = true
            }
            .disabled(selectedDiveA == nil || selectedDiveB == nil || selectionIsImportingPhotos)
        }
    }

    // MARK: - Header

    private var mergeHeaderSection: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color.cyan.opacity(0.2))
                    .frame(width: 70, height: 70)
                Image(systemName: "arrow.triangle.merge")
                    .font(.system(size: 32))
                    .foregroundStyle(.cyan)
                    .accessibilityHidden(true)
            }

            Text("Merge Dives")
                .font(.title2)
                .fontWeight(.bold)

            Text("Select exactly two dives to combine. The earlier dive is kept and samples from the later dive are appended.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.vertical)
    }

    // MARK: - Selection Section

    private var mergeSelectionSection: some View {
        DivePickerCard(title: "Selection", systemImage: "checkmark.circle") {
            HStack(spacing: 12) {
                mergeSlotCard(number: "1", dive: selectedDiveA, placeholder: "First dive")
                mergeSlotCard(number: "2", dive: selectedDiveB, placeholder: "Second dive")
            }

            if selectionIsImportingPhotos {
                Label("Photos are being added to one of these dives. Merge them once the import has finished.",
                      systemImage: "photo.badge.arrow.down")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    // MARK: - Dive List Section

    private var mergeDiveListSection: some View {
        // Searched once per redraw, for the count and the rows.
        let shown = filteredDives
        return DivePickerCard(title: "Dives", systemImage: "list.bullet",
                              caption: DivePicker.diveCountText(shown.count)) {
            // Also while text is typed, so a search can still be cleared if the list shrinks.
            if dives.count > 5 || !searchText.isEmpty {
                DivePickerSearchField(text: $searchText)
            }

            if shown.isEmpty {
                DivePickerNoMatches()
            } else {
                LazyVStack(spacing: 6) {
                    ForEach(shown) { dive in
                        mergeDiveRow(dive: dive)
                    }
                }
            }
        }
    }

    // MARK: - Dive Rows

    private func mergeDiveRow(dive: Dive) -> some View {
        let isSelectedA = selectedDiveA?.id == dive.id
        let isSelectedB = selectedDiveB?.id == dive.id
        return DivePickerRow(
            country: dive.siteCountry,
            diveNumber: dive.diveNumber,
            siteName: dive.siteName,
            place: DivePicker.place(location: dive.location, country: dive.siteCountry),
            start: DiveSummary.startText(dive.timestamp, in: dive.importTimeZone, locale: locale),
            // Same "0h 42m" format as the dive list rows.
            duration: dive.shortFormattedDuration,
            marker: isSelectedA ? .number(1) : isSelectedB ? .number(2) : .flag,
            isSelected: isSelectedA || isSelectedB
        ) {
            withAnimation(.easeInOut(duration: 0.2)) {
                toggleSelection(dive)
            }
        }
    }

    // MARK: - Merge Slot Card

    private func mergeSlotCard(number: String, dive: Dive?, placeholder: LocalizedStringKey) -> some View {
        VStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(dive != nil ? Color.cyan.opacity(0.15) : Color.secondary.opacity(0.1))
                    .frame(width: 36, height: 36)
                if dive != nil {
                    Text(number)
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(.cyan)
                } else {
                    Text(number)
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }

            if let dive = dive {
                Text(dive.siteName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(verbatim: DiveSummary.startText(dive.timestamp, in: dive.importTimeZone, locale: locale))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                Text(placeholder)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .padding(.horizontal, 8)
        .background(
            dive != nil
                ? Color.cyan.opacity(0.15)
                : Color.platformSecondaryBackground
        )
        .cornerRadius(14)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(dive != nil ? Color.cyan : Color.clear, lineWidth: 2)
        )
    }

    private func toggleSelection(_ dive: Dive) {
        if selectedDiveA?.id == dive.id {
            selectedDiveA = nil
        } else if selectedDiveB?.id == dive.id {
            selectedDiveB = nil
        } else if selectedDiveA == nil {
            selectedDiveA = dive
        } else if selectedDiveB == nil {
            selectedDiveB = dive
        } else {
            // Both slots full — replace the second selection
            selectedDiveB = dive
        }
    }
}
