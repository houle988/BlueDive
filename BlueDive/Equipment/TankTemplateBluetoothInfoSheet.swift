import SwiftUI

// MARK: - Gas Mix & Bluetooth Import: Information

/// The "i" sheet of a tank template's Match on Bluetooth import switch (`TankTemplateGasCard`)
/// and of the editors' toolbar: what the template's gas mix is for (it never replaces a tank's
/// mix by itself) and how the Bluetooth import fills a new dive's tanks from the templates
/// (`TankTemplateMatch`, `DiveImportMapper.fillTanksFromTemplates`). Laid out like the
/// Bluetooth screen's Sync Options.
struct TankTemplateBluetoothInfoSheet: View {
    @Environment(\.dismiss) private var dismiss
    /// Settings → Dive Profile, opened by the tolerances link (`DiveProfileSettingsSheet`):
    /// Settings itself cannot be presented over the editor's sheets.
    @State private var showDiveProfileSettings = false

    /// The scheme of the tolerances link (handled here, never opened by the system).
    private static let settingsLinkScheme = "bluedive-settings"

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 16) {
                        Label("What It Does", systemImage: "dot.radiowaves.left.and.right")
                            .font(.headline)
                            .foregroundStyle(.blue)
                        Text("When a new dive is downloaded from your dive computer over Bluetooth, each of its tanks whose gas mix matches this template gets the size, working pressure, material and format it is missing.")
                        Text("The sync results show how many tanks were filled.")
                            .foregroundStyle(.secondary)
                            .font(.callout)
                    }

                    Divider()

                    // What a template's gas mix is for, and that it never replaces a tank's mix
                    // by itself (Bluetooth import: never; Apply Tank Templates: only with Use,
                    // and a template the sheet suggests starts on Keep, `suggestionGasOff`).
                    VStack(alignment: .leading, spacing: 16) {
                        Label("The Template's Gas Mix", systemImage: "bubbles.and.sparkles")
                            .font(.headline)
                            .foregroundStyle(.purple)
                        Text("With Include gas mix on, the template's mix is used to recognize a tank. It never changes a tank's mix on its own.")
                        Text("**Bluetooth import:** a new dive's tanks always keep the gas mix your dive computer reported. The template only fills the size, working pressure, material and format the tank is missing.")
                        Text("**Edit Gas:** a tank keeps its own mix unless you choose Use for it in Apply Tank Templates, or turn on Also copy gas mix under Copy from Tank Template. A template Apply Tank Templates suggests starts on Keep; a template you pick starts as set by Use the template's gas mix in Settings → Dive Profile.")
                        Text("If you dive the same cylinder with different gases, create one template per gas, for example an aluminium 80 with EAN32 and another with EAN50. Each new dive's tanks then get the template of the gas they were filled with.")
                        Text("A tank you add with Add Tanks starts with the template's mix. A template without a gas mix never matches.")
                            .foregroundStyle(.secondary)
                            .font(.callout)
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 16) {
                        Label("How a Template Matches", systemImage: "bubbles.and.sparkles")
                            .font(.headline)
                            .foregroundStyle(.purple)

                        // The link opens Settings → Dive Profile above this sheet.
                        Text("The template's gas mix must be within the tolerances set in [Settings → Dive Profile](bluedive-settings:dive-profile) of the tank's mix.")
                            .environment(\.openURL, OpenURLAction { url in
                                guard url.scheme == Self.settingsLinkScheme else { return .systemAction }
                                showDiveProfileSettings = true
                                return .handled
                            })
                        Text("The template must not contradict a size, working pressure, material or format your dive computer reported.")
                        Text("Its format must suit the kind of dive your dive computer reports: on a rebreather dive, a template set to Single tank, Twinset, Sidemount, Pony or Stage is not used; on an open-circuit dive, one set to Bailout, Diluent (CCR), O₂ (CCR) or Rebreather (other) is not used. Oxygen and diluent cylinders your dive computer marks keep their format.")
                        Text("When your dive computer marks the oxygen or diluent cylinders, its other gases are bailouts: they take only a template set to Bailout, a template without a format, or one set to Drysuit or Other, so a bailout you breathed is never counted as a diluent or oxygen cylinder.")
                        Text("It must be the only template that matches the tank. When several templates match, nothing is filled: give a size or a material to templates with the same mix to tell them apart.")
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 16) {
                        Label("What Is Kept", systemImage: "checkmark.shield")
                            .font(.headline)
                            .foregroundStyle(.green)
                        Text("The gas mix and every value your dive computer reported are kept. Only empty values are filled; nothing is replaced.")
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 16) {
                        Label("Divers", systemImage: "person.2")
                            .font(.headline)
                            .foregroundStyle(.orange)
                        Text("A template with a diver is used only for that diver's dives: the diver of the dive computer in Equipment. A template without a diver is used for every diver.")
                        Text("Dives from a dive computer that has no diver in Equipment use only the templates for every diver.")
                            .foregroundStyle(.secondary)
                            .font(.callout)
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 16) {
                        Label("When It Applies", systemImage: "arrow.down.circle")
                            .font(.headline)
                            .foregroundStyle(.cyan)
                        Text("Only to new dives. Dives downloaded again (Download All Dives) are not changed.")
                        Text("For dives already in your logbook, use Edit Gas → Apply Tank Templates.")
                            .foregroundStyle(.secondary)
                            .font(.callout)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(24)
            }
            // Both topics of the sheet: the template's gas mix and Match on Bluetooth import.
            .navigationTitle("Gas Mix & Bluetooth Import")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    closeToolbarButton { dismiss() }
                }
            }
            .sheet(isPresented: $showDiveProfileSettings) {
                DiveProfileSettingsSheet()
                    .standardSheetPresentation()
            }
        }
    }
}

extension TankTemplateBluetoothInfoSheet {
    /// The editors' toolbar "i" (top right on iOS, the sheet's bottom bar on macOS), as the
    /// Bluetooth screen's; the Gas Mix card also has one next to the switch.
    static func toolbarButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "info")
                .sheetToolbarIconOnMac()
        }
        .sheetToolbarControlOnMac()
        .accessibilityLabel(Text("Information"))
    }
}

#Preview {
    TankTemplateBluetoothInfoSheet()
}
