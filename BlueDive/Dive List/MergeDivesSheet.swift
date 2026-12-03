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

    private var filteredDives: [Dive] {
        if searchText.isEmpty { return dives }
        let query = searchText.lowercased()
        return dives.filter {
            $0.siteName.lowercased().contains(query) ||
            $0.location.lowercased().contains(query) ||
            ($0.diveNumber.map { "\($0)".contains(query) } ?? false)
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
            earlier.timestamp.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale).inTimeZone(earlier.importTimeZone)),
            later.siteName,
            later.timestamp.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale).inTimeZone(later.importTimeZone))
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
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle")
                    .font(.title3)
                    .foregroundStyle(.cyan)
                    .accessibilityHidden(true)
                Text("Selection")
                    .font(.headline)
                    .fontWeight(.semibold)
            }
            .padding(.horizontal, 4)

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
        .padding()
        .background(Color.platformTertiaryBackground)
        .cornerRadius(16)
        .shadow(color: Color.black.opacity(0.05), radius: 8, x: 0, y: 2)
    }

    // MARK: - Dive List Section

    private var mergeDiveListSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "list.bullet")
                    .font(.title3)
                    .foregroundStyle(.cyan)
                    .accessibilityHidden(true)
                Text("Dives")
                    .font(.headline)
                    .fontWeight(.semibold)
                Spacer()
                Text(verbatim: filteredDives.count == 0
                    ? NSLocalizedString("0 dives", bundle: .forAppLanguage(), comment: "Zero dive count.")
                    : filteredDives.count == 1
                    ? NSLocalizedString("1 dive", bundle: .forAppLanguage(), comment: "Single dive count")
                    : String(format: NSLocalizedString("%lld dives", bundle: .forAppLanguage(), comment: "Multiple dives count"), filteredDives.count))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)

            mergeSearchField

            mergeDiveRows
        }
        .padding()
        .background(Color.platformTertiaryBackground)
        .cornerRadius(16)
        .shadow(color: Color.black.opacity(0.05), radius: 8, x: 0, y: 2)
    }

    // MARK: - Search Field

    @ViewBuilder
    private var mergeSearchField: some View {
        if dives.count > 5 {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("Search dives…", text: $searchText)
                    .textFieldStyle(.plain)
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.platformSecondaryBackground)
            )
        }
    }

    // MARK: - Dive Rows

    @ViewBuilder
    private var mergeDiveRows: some View {
        if filteredDives.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 36))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
                Text("No matching dives")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 30)
        } else {
            LazyVStack(spacing: 6) {
                ForEach(filteredDives) { dive in
                    mergeDiveRow(dive: dive)
                }
            }
        }
    }

    private func mergeDiveRow(dive: Dive) -> some View {
        let isSelectedA = selectedDiveA?.id == dive.id
        let isSelectedB = selectedDiveB?.id == dive.id
        let isSelected = isSelectedA || isSelectedB

        let resolved = CountryLookup.resolve(dive.siteCountry)

        return HStack(spacing: 12) {
            // Country flag / selection indicator
            ZStack {
                Circle()
                    .fill(isSelected ? Color.cyan.opacity(0.15) : resolved.color.opacity(0.15))
                    .frame(width: 44, height: 44)
                if isSelectedA {
                    Text("1")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundStyle(.cyan)
                } else if isSelectedB {
                    Text("2")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundStyle(.cyan)
                } else {
                    Text(resolved.flag)
                        .font(.system(size: 24))
                }
            }

            // Dive info
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if let num = dive.diveNumber {
                        Text(verbatim: "#\(num)")
                            .font(.system(.caption, design: .monospaced))
                            .fontWeight(.bold)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.cyan.opacity(0.2))
                            .foregroundStyle(Color.readableCyan)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .layoutPriority(1)
                    }

                    Text(dive.siteName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isSelected ? .cyan : .primary)
                        .lineLimit(1)
                }

                HStack(spacing: 5) {
                    if !dive.location.isEmpty && dive.location != "Inconnu" && dive.location != NSLocalizedString("Unknown", bundle: Bundle.forAppLanguage(), comment: "") {
                        if let country = dive.siteCountry, !country.isEmpty {
                            Text("\(dive.location), \(country)")
                                .lineLimit(1)
                        } else {
                            Text(dive.location)
                                .lineLimit(1)
                        }
                    } else if let country = dive.siteCountry, !country.isEmpty {
                        Text(country)
                            .lineLimit(1)
                    }
                    Text("•")
                    Text(verbatim: dive.timestamp.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale).inTimeZone(dive.importTimeZone)))
                    Text("•")
                    // Same "0h 42m" format as the dive list rows.
                    Text(verbatim: dive.shortFormattedDuration)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }

            Spacer()

            // Selection checkmark
            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.cyan)
                    .transition(.scale.combined(with: .opacity))
                    .accessibilityHidden(true)
            }
        }
        .padding(12)
        .background(
            isSelected
                ? Color.cyan.opacity(0.15)
                : Color.platformSecondaryBackground
        )
        .cornerRadius(12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(isSelected ? Color.cyan : Color.clear, lineWidth: 2)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.easeInOut(duration: 0.2)) {
                toggleSelection(dive)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        // onTapGesture isn't reliably fired by VoiceOver's activate
        // gesture; this makes double-tap toggle the selection.
        .accessibilityAction {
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

                Text(verbatim: dive.timestamp.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale).inTimeZone(dive.importTimeZone)))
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
