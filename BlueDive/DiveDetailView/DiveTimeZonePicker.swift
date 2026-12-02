import SwiftUI

/// "Where was this dive imported?", pushed from the overview editor for an older dive with no
/// recorded import zone (`Dive.importUTCOffsetSeconds`; a new dive records it and the editor
/// shows it read-only). The answer is the zone the dive computer's clock time was read in, so
/// choosing it changes how the stored start reads back (the editor shows it live), never the
/// stored start itself. Choices: the dive site's zone (Apple Maps, looked up when the page
/// opens, for a dive with coordinates), this device's zone (the time shown now, kept), or any
/// system zone.
struct DiveTimeZonePicker: View {
    /// The dive's start (the editor's working value): offsets are shown at this moment.
    let diveStart: Date
    let siteCoordinate: (latitude: Double, longitude: Double)?
    /// The zone currently chosen, to show its checkmark.
    let selectedIdentifier: String?
    let onSelect: (TimeZone) -> Void

    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""
    @State private var siteLookup: SiteLookup = .loading
    /// Every system zone with its name and detail text, built once when the page opens, so
    /// typing in the search does not format 400-odd names on every keystroke.
    @State private var allZones: [ZoneEntry] = []

    private struct ZoneEntry: Identifiable {
        let zone: TimeZone
        let name: String
        let detail: String
        /// Name and city, for the search.
        let searchText: String
        var id: String { zone.identifier }
    }

    private enum SiteLookup {
        case loading
        case found(TimeZone)
        case unavailable
    }

    var body: some View {
        groupedList {
            if searchText.isEmpty {
                Section {
                    if siteCoordinate != nil {
                        siteRow
                    }
                    // An older dive is read in the device's zone: choosing it keeps what is shown.
                    zoneRow(.current, title: Text("Keep the Time Shown", comment: "Import Time Zone choice for an older dive: keep reading its time in this device's time zone, so the time shown does not change"),
                            checked: selectedIdentifier == TimeZone.current.identifier && selectedIdentifier != siteZoneID)
                } header: {
                    Text("Where was this dive imported?")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("BlueDive records this for new dives when it is known. For an older dive, choose where you downloaded or imported it, so its time shows as the dive computer recorded it.")
                        if siteCoordinate != nil {
                            Text("Finding the dive site's time zone sends the dive's coordinates to Apple Maps.")
                        }
                        // The batch tool for every older dive (Review Older Dive Times): in the primary
                        // colour, with the orange of the dive list's missing-zone mark, so it stands out
                        // from the grey footer above.
                        Label {
                            // `Color.primary`, not `.primary`: in a footer, `.primary` is the footer's own
                            // (secondary) level. Full height: a footer otherwise cuts the text short.
                            Text("To record the time zone of all your older dives at once, use Settings → Data Management → Review Older Dive Times.")
                                .foregroundStyle(Color.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: "clock.arrow.circlepath")
                                .foregroundStyle(.orange)
                        }
                        .padding(.top, 4)
                    }
                }
            }
            Section {
                ForEach(filteredZones) { entry in
                    // The chosen zone is ticked once: on its suggestion row when it is one (and the
                    // suggestions are shown), else here.
                    zoneRow(entry.zone, title: nil, name: entry.name, detail: entry.detail,
                            checked: entry.id == selectedIdentifier && (!searchText.isEmpty || !isSuggestion(entry.id)))
                }
            } header: {
                Text("Somewhere Else")
            }
        }
        .searchable(text: $searchText, prompt: Text("Search Time Zones", comment: "Search field prompt on the Import Time Zone page, listing every time zone"))
        .navigationTitle(Text("Import Time Zone", comment: "Dive editor row and page title: the time zone the dive's time was read in when it was downloaded or imported"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if allZones.isEmpty {
                allZones = Self.zones(at: diveStart).map { zone in
                    let name = name(of: zone)
                    let city = zone.identifier.replacingOccurrences(of: "_", with: " ")
                    return ZoneEntry(zone: zone, name: name, detail: Self.detail(of: zone, at: diveStart),
                                     searchText: name + " " + city)
                }
            }
        }
        .task {
            guard let siteCoordinate else { return }
            if let zone = await SiteTimeZoneLookup.timeZone(latitude: siteCoordinate.latitude,
                                                           longitude: siteCoordinate.longitude) {
                siteLookup = .found(zone)
            } else {
                siteLookup = .unavailable
            }
        }
    }

    @ViewBuilder
    private var siteRow: some View {
        switch siteLookup {
        case .found(let zone):
            zoneRow(zone, title: Text("At the Dive Site"), checked: zone.identifier == selectedIdentifier)
        case .loading:
            statusRow(Text("Looking up…"))
        case .unavailable:
            statusRow(Text("Not available offline or at these coordinates"))
        }
    }

    private func statusRow(_ status: Text) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("At the Dive Site")
            status
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }

    /// The dive site's zone, once the lookup found it.
    private var siteZoneID: String? {
        if case .found(let zone) = siteLookup { return zone.identifier }
        return nil
    }

    /// Whether `identifier` is shown as a suggestion (At the Dive Site or Keep the Time Shown).
    private func isSuggestion(_ identifier: String) -> Bool {
        identifier == siteZoneID || identifier == TimeZone.current.identifier
    }

    private func zoneRow(_ zone: TimeZone, title: Text?, name listName: String? = nil, detail listDetail: String? = nil,
                         checked isSelected: Bool) -> some View {
        return Button {
            onSelect(zone)
            dismiss()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    if let title {
                        title
                        Text(verbatim: description(of: zone))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(verbatim: listName ?? name(of: zone))
                        Text(verbatim: listDetail ?? Self.detail(of: zone, at: diveStart))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .foregroundStyle(.primary)
        .listRowButton()
    }

    // MARK: Text

    /// The zone's name in the app language ("Atlantic Time"), else its identifier.
    private func name(of zone: TimeZone) -> String {
        zone.localizedName(for: .generic, locale: locale) ?? zone.identifier
    }

    /// "Atlantic Time · UTC−04:00 · America/Kralendijk", for a suggestion row.
    private func description(of zone: TimeZone) -> String {
        name(of: zone) + " · " + Self.detail(of: zone, at: diveStart)
    }

    /// "UTC−04:00 · America/Kralendijk": the offset at the dive's start and the identifier.
    static func detail(of zone: TimeZone, at date: Date) -> String {
        utcOffsetText(zone.secondsFromGMT(for: date)) + " · " + zone.identifier.replacingOccurrences(of: "_", with: " ")
    }

    /// "UTC−04:00", "UTC+05:30", "UTC+00:00" — a fixed notation, not a locale number.
    static func utcOffsetText(_ seconds: Int) -> String {
        let magnitude = abs(seconds)
        return String(format: "UTC%@%02d:%02d", seconds < 0 ? "−" : "+", magnitude / 3600, magnitude % 3600 / 60)
    }

    // MARK: Zones

    private var filteredZones: [ZoneEntry] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return allZones }
        return allZones.filter { $0.searchText.localizedStandardContains(query) }
    }

    /// Every system zone, west to east by its offset at `date`, then by identifier.
    static func zones(at date: Date) -> [TimeZone] {
        TimeZone.knownTimeZoneIdentifiers
            .compactMap(TimeZone.init(identifier:))
            .sorted {
                let a = $0.secondsFromGMT(for: date), b = $1.secondsFromGMT(for: date)
                return a != b ? a < b : $0.identifier < $1.identifier
            }
    }
}
