import SwiftData
import SwiftUI

// MARK: - Sighting Deletion Alerts

/// A species the user asked to delete, with what deleting its sightings would remove, counted
/// when the user asked (`SpeciesCatalog.deletionSummary`). The deletion itself reads the
/// sightings again, so it removes those that exist when the user confirms.
struct SpeciesDeletionRequest: Identifiable {
    let id = UUID()
    let species: Species
    let summary: SpeciesCatalog.SightingDeletion

    /// The request for `species`, its sightings counted now on every diver's dives (those on
    /// other divers' dives too while a diver filter is on).
    @MainActor
    init(species: Species, diverName: String, in context: ModelContext) {
        self.species = species
        summary = SpeciesCatalog.deletionSummary(named: species.commonName,
                                                 of: SpeciesCatalog.sightings(of: species, in: context),
                                                 diverName: diverName.isEmpty ? nil : diverName)
    }
}

extension SpeciesCatalog.SightingDeletion {
    /// The counts line of a confirmation ("Sightings: 12. Dives: 9."), locale-formatted.
    var countsText: String {
        String(format: NSLocalizedString("Sightings: %@. Dives: %@.", bundle: .forAppLanguage(), value: "Sightings: %@. Dives: %@.", comment: "Delete sightings confirmation: number of sightings and of dives they are on (locale-formatted numbers)"),
               Double(sightings).localizedString(decimals: 0), Double(dives).localizedString(decimals: 0))
    }
}

extension View {
    /// The Delete Species confirmation, shared by the Marine Life list and the species page.
    /// A species with sightings offers to delete it alone (its sightings stay on their dives
    /// under their names) or with its sightings, on every diver's dives; `perform` receives
    /// the species and whether its sightings go too.
    func deleteSpeciesAlert(request: Binding<SpeciesDeletionRequest?>,
                            perform: @escaping (Species, _ withSightings: Bool) -> Void) -> some View {
        alert("Delete Species", isPresented: Binding(
            get: { request.wrappedValue != nil },
            set: { if !$0 { request.wrappedValue = nil } }
        ), presenting: request.wrappedValue) { request in
            if request.summary.sightings > 0 {
                Button("Delete Species and Sightings", role: .destructive) {
                    perform(request.species, true)
                }
                Button("Delete Species Only") {
                    perform(request.species, false)
                }
            } else {
                Button("Delete", role: .destructive) {
                    perform(request.species, false)
                }
            }
            Button("Cancel", role: .cancel) { }
        } message: { request in
            if request.summary.sightings > 0 {
                Text(verbatim: speciesWithSightingsMessage(request.summary))
            } else {
                Text("The species is removed from the catalogue. Its sightings stay on their dives with the names they were recorded with, and its photos stay on their dives.")
            }
        }
    }

    /// The Delete Sightings confirmation for a name not in the catalogue: its sightings on the
    /// dives the page lists (`diverScope`, the diver filter's diver when asked, or every diver)
    /// are removed.
    func deleteSightingsAlert(request: Binding<SpeciesCatalog.SightingDeletion?>,
                              perform: @escaping (SpeciesCatalog.SightingDeletion) -> Void) -> some View {
        alert("Delete Sightings", isPresented: Binding(
            get: { request.wrappedValue != nil },
            set: { if !$0 { request.wrappedValue = nil } }
        ), presenting: request.wrappedValue) { request in
            Button("Delete", role: .destructive) {
                perform(request)
            }
            Button("Cancel", role: .cancel) { }
        } message: { request in
            Text(verbatim: unlinkedSightingsMessage(request))
        }
    }

    private func speciesWithSightingsMessage(_ summary: SpeciesCatalog.SightingDeletion) -> String {
        var lines = [
            NSLocalizedString("The species is removed from the catalogue. Delete Species and Sightings also removes its sightings from their dives, which cannot be undone; Delete Species Only keeps them on their dives with the names they were recorded with. Its photos stay on their dives.", bundle: .forAppLanguage(), value: "The species is removed from the catalogue. Delete Species and Sightings also removes its sightings from their dives, which cannot be undone; Delete Species Only keeps them on their dives with the names they were recorded with. Its photos stay on their dives.", comment: "Delete Species confirmation when the species has sightings"),
            summary.countsText
        ]
        if summary.otherDiversSightings > 0 {
            lines.append(String(format: NSLocalizedString("Including %@ on other divers' dives.", bundle: .forAppLanguage(), value: "Including %@ on other divers' dives.", comment: "Delete Species confirmation with a diver filter on: sightings on other divers' dives that are deleted too (locale-formatted number)"),
                                Double(summary.otherDiversSightings).localizedString(decimals: 0)))
        }
        return lines.joined(separator: "\n\n")
    }

    private func unlinkedSightingsMessage(_ summary: SpeciesCatalog.SightingDeletion) -> String {
        var lines = [
            NSLocalizedString("The sightings recorded under this name are removed from their dives. This cannot be undone.", bundle: .forAppLanguage(), value: "The sightings recorded under this name are removed from their dives. This cannot be undone.", comment: "Delete Sightings confirmation for a name not in the species catalogue"),
            summary.countsText
        ]
        if summary.diverScope != nil {
            lines.append(NSLocalizedString("Other divers' sightings recorded under this name are kept.", bundle: .forAppLanguage(), value: "Other divers' sightings recorded under this name are kept.", comment: "Delete Sightings confirmation with a diver filter on"))
        }
        return lines.joined(separator: "\n\n")
    }
}
