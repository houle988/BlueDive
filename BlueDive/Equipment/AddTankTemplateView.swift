import SwiftUI
import SwiftData

struct AddTankTemplateView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(DiveStore.self) private var store

    private let prefs = UserPreferences.shared

    // MARK: - Form State

    @State private var name = ""
    @State private var volumeText = ""
    @State private var workingPressureText = ""
    @State private var material = ""
    @State private var format = ""
    @State private var manufacturerText = ""
    @State private var modelText = ""
    /// Optional gas mix (off by default; Air when first turned on).
    @State private var includesGas = false
    @State private var o2Text = GasBlendInput.percentText(21)
    @State private var heText = GasBlendInput.percentText(0)
    @State private var matchOnBluetoothImport = false
    @State private var diverName: String

    /// `prefilledDiverName` starts the Diver field (the diver filter's diver, or the dive's in
    /// Edit Gas); the user can change or clear it. Set once here, not in `.onAppear`, which can
    /// run again while the sheet is open and would refill a cleared field.
    init(prefilledDiverName: String = "") {
        _diverName = State(initialValue: prefilledDiverName)
    }
    /// Match on Bluetooth import's information, also offered in the toolbar (as in the
    /// Bluetooth screen), besides the "i" next to its switch.
    @State private var showBluetoothMatchInfo = false

    // Validation
    @State private var showValidationError = false
    @State private var validationMessage = ""

    private let materialOptions = ["Steel", "Galvanized Steel", "Aluminium", "Carbon"]
    private let formatOptions   = ["Single tank", "Twinset", "Sidemount", "Pony", "Stage", "Bailout", "Drysuit", "Rebreather", "Diluent", "O2", "Other"]

    // MARK: - Computed Properties

    /// Name and working pressure; the validation box lists what they lack.
    private var basicFieldsValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        name.count >= 2 &&
        parsedWorkingPressure != nil
    }

    /// Save also needs a valid gas mix when one is included (the Gas Mix card says why).
    private var isFormValid: Bool {
        basicFieldsValid &&
        TankTemplateGasCard.issue(includesGas: includesGas, o2Text: o2Text, heText: heText) == nil
    }

    /// Parsed working pressure value, nil if empty or not a valid number.
    private var parsedWorkingPressure: Double? {
        guard let val = parseFlexibleDouble(workingPressureText), val > 0 else { return nil }
        return val
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    headerSection
                    nameSection
                    TankTemplateDiverCard(diverName: $diverName, suggestions: store.cachedUniqueDivers)
                    tankPropertiesSection
                    TankTemplateGasCard(includesGas: $includesGas, o2Text: $o2Text, heText: $heText,
                                        matchOnBluetoothImport: $matchOnBluetoothImport)
                    identificationSection

                    if !basicFieldsValid && (!name.isEmpty || !workingPressureText.isEmpty) {
                        validationSection
                    }
                }
                .padding()
                .suggestionKeyboardSpace()
            }
            .keepsSuggestionsAboveKeyboard(inScrollView: true)
            .background(AppBackground().ignoresSafeArea())
            .navigationTitle("New Template")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.large)
            #endif
            .toolbar { toolbarContent }
            .sheet(isPresented: $showBluetoothMatchInfo) {
                TankTemplateBluetoothInfoSheet()
                    .standardSheetPresentation()
            }
            .alert("Error", isPresented: $showValidationError) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(LocalizedStringKey(validationMessage))
            }
        }
    }

    // MARK: - View Components

    private var headerSection: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color.blue.opacity(0.2))
                    .frame(width: 80, height: 80)

                Image(systemName: "cylinder.fill")
                    .font(.system(size: 36, weight: .medium))
                    .foregroundStyle(.blue)
            }

            Text("Add a new tank template")
                .font(.title2)
                .fontWeight(.semibold)

            Text("Save your tank specs for quick reuse when logging dives")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
        }
        .padding(.vertical, 20)
    }

    private var nameSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeaderView(title: "Template Name", icon: "tag")

            FormFieldView(
                label: "Name",
                icon: "tag.fill",
                placeholder: "e.g. AL80, Steel HP100",
                text: $name
            )
        }
        .cardStyle()
    }

    private var tankPropertiesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeaderView(title: "Tank Properties", icon: "cylinder.fill")

            // Volume
            VStack(alignment: .leading, spacing: 8) {
                Label("Volume (\(prefs.volumeUnit.symbol))", systemImage: "drop.fill")
                    .font(.subheadline)
                    .fontWeight(.medium)

                HStack {
                    TextField(prefs.volumeUnit == .liters ? "e.g. \(12.0.editableString(decimals: 1))" : "e.g. 80", text: $volumeText)
                        .textFieldStyle(.plain)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .keyboardType(.decimalPad)
                        #endif
                    if !volumeText.isEmpty {
                        Button {
                            volumeText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                                .clearButtonTapTarget()
                                .accessibilityLabel(Text("Clear"))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding()
                .background(Color.platformSecondaryBackground)
                .cornerRadius(10)
            }

            // Working Pressure (required)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 4) {
                    Label("Working Pressure (\(prefs.pressureUnit.symbol))", systemImage: "gauge.with.needle.fill")
                        .font(.subheadline)
                        .fontWeight(.medium)
                    Text("*")
                        .font(.subheadline)
                        .foregroundStyle(.red)
                }

                HStack {
                    TextField(prefs.pressureUnit == .bar ? "e.g. 232" : "e.g. 3000", text: $workingPressureText)
                        .textFieldStyle(.plain)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .keyboardType(.decimalPad)
                        #endif
                    if !workingPressureText.isEmpty {
                        Button {
                            workingPressureText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                                .clearButtonTapTarget()
                                .accessibilityLabel(Text("Clear"))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding()
                .background(Color.platformSecondaryBackground)
                .cornerRadius(10)
            }

            // Material
            VStack(alignment: .leading, spacing: 8) {
                Label("Material", systemImage: "shield.fill")
                    .font(.subheadline)
                    .fontWeight(.medium)

                Menu {
                    Button("—") { material = "" }
                    ForEach(materialOptions, id: \.self) { opt in
                        Button { material = opt } label: { Text(verbatim: localizedTankMaterial(opt)) }
                    }
                } label: {
                    HStack {
                        Text(verbatim: material.isEmpty
                            ? NSLocalizedString("Select material...", bundle: Bundle.forAppLanguage(), comment: "Placeholder for tank material picker")
                            : localizedTankMaterial(material))
                            .foregroundStyle(material.isEmpty ? .secondary : .primary)
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding()
                    .background(Color.platformSecondaryBackground)
                    .cornerRadius(10)
                }
                .buttonStyle(.plain)
            }

            // Format
            VStack(alignment: .leading, spacing: 8) {
                Label("Format", systemImage: "rectangle.stack.fill")
                    .font(.subheadline)
                    .fontWeight(.medium)

                Menu {
                    Button("—") { format = "" }
                    ForEach(formatOptions, id: \.self) { opt in
                        Button { format = opt } label: { Text(verbatim: localizedTankFormat(opt)) }
                    }
                } label: {
                    HStack {
                        Text(verbatim: format.isEmpty
                            ? NSLocalizedString("Select format...", bundle: Bundle.forAppLanguage(), comment: "Placeholder for tank format picker")
                            : localizedTankFormat(format))
                            .foregroundStyle(format.isEmpty ? .secondary : .primary)
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding()
                    .background(Color.platformSecondaryBackground)
                    .cornerRadius(10)
                }
                .buttonStyle(.plain)
            }
        }
        .cardStyle()
    }

    private var identificationSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeaderView(title: "Identification", icon: "building.2")

            FormFieldView(
                label: "Manufacturer",
                icon: "building.2.fill",
                placeholder: "e.g. Aqualung, Faber",
                text: $manufacturerText
            )

            FormFieldView(
                label: "Model",
                icon: "tag.fill",
                placeholder: "e.g. Calypso, FX Series",
                text: $modelText
            )
        }
        .cardStyle()
    }

    private var validationSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            if name.trimmingCharacters(in: .whitespacesAndNewlines).count < 2 && !name.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text("Template name must be at least 2 characters")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if !workingPressureText.isEmpty && parsedWorkingPressure == nil {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text("Working pressure must be a valid number")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if workingPressureText.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text("Working pressure is required")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding()
        .background(Color.orange.opacity(0.1))
        .cornerRadius(10)
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Cancel") { dismiss() }
        }
        ToolbarItem(placement: .sheetPrimaryAction) {
            TankTemplateBluetoothInfoSheet.toolbarButton { showBluetoothMatchInfo = true }
        }
        ToolbarItem(placement: .confirmationAction) {
            Button("Save") { saveTemplate() }
                .disabled(!isFormValid)
                #if os(iOS)
                .fontWeight(.semibold)
                #endif
        }
    }

    // MARK: - Save

    private func saveTemplate() {
        guard isFormValid else {
            validationMessage = "Please enter a valid template name (at least 2 characters)."
            showValidationError = true
            return
        }

        let mix = TankTemplateGasCard.savedMix(includesGas: includesGas, o2Text: o2Text, heText: heText)
        let template = TankTemplate(
            name: trimmedName,
            volume: parseFlexibleDouble(volumeText),
            workingPressure: parseFlexibleDouble(workingPressureText),
            volumeUnit: prefs.volumeUnit.rawValue,
            pressureUnit: prefs.pressureUnit.rawValue,
            material: material.isEmpty ? nil : material,
            format: format.isEmpty ? nil : format,
            manufacturer: manufacturerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? nil : manufacturerText.trimmingCharacters(in: .whitespacesAndNewlines),
            model: modelText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? nil : modelText.trimmingCharacters(in: .whitespacesAndNewlines),
            o2: mix?.o2,
            he: mix?.he,
            matchOnBluetoothImport: mix != nil && matchOnBluetoothImport,
            diverName: TankTemplateDiverCard.savedDiverName(diverName)
        )

        withAnimation {
            modelContext.insert(template)
            try? modelContext.save()
        }
        dismiss()
    }
}

// MARK: - Preview

#Preview {
    AddTankTemplateView()
        .modelContainer(for: TankTemplate.self, inMemory: true)
        .environment(DiveStore())
}

// MARK: - Diver Card (shared by Add and Edit Tank Template)

/// The diver a tank template belongs to (`TankTemplate.diverName`), with the diver names of the
/// logbook as suggestions. Empty: the template is for every diver.
struct TankTemplateDiverCard: View {
    @Binding var diverName: String
    let suggestions: [String]

    /// The name to store: trimmed, nil when empty (for every diver).
    static func savedDiverName(_ text: String) -> String? {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeaderView(title: "Diver", icon: "person")

            GearAutocompleteField(
                label: "Diver Name",
                icon: "person.fill",
                placeholder: "Diver Name (optional)",
                text: $diverName,
                suggestions: suggestions
            )

            Text("Leave empty to use this template for every diver. With a diver, Equipment lists it under that diver, and Edit Gas and the Bluetooth import use it only for that diver's dives.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .cardStyle()
    }
}

// MARK: - Gas Mix Card (shared by Add and Edit Tank Template)

/// A tank template's optional gas mix: a switch, then the same mix choices and O₂ / He limits
/// as Edit Gas (`StandardGasMix`, `GasBlendInput`). Dive computers usually report every gas
/// they were set up with, so the mix is optional and Edit Gas → Apply Tank Templates copies it
/// into an existing tank only when the tank is set to Use (its Keep/Use choice).
struct TankTemplateGasCard: View {
    @Binding var includesGas: Bool
    @Binding var o2Text: String
    @Binding var heText: String
    /// True while Edit Tank Template's card is untouched: a stored mix the fields cannot hold
    /// (e.g. 34 % + 67 % from a file) is shown with its limit, plus a note that it is kept
    /// unchanged (Save does not check it) and that Edit Gas does not copy it.
    var keptAsStored: Bool = false
    /// Match on Bluetooth import (`TankTemplate.matchOnBluetoothImport`), offered with a gas mix
    /// only: a template without one never matches, and is saved with it off.
    @Binding var matchOnBluetoothImport: Bool

    /// The last valid mix in the fields, which the steppers count from while a field is empty
    /// or out of range (as Edit Gas's working mix does).
    @State private var lastValidO2 = 21
    @State private var lastValidHe = 0
    /// The "i" sheet explaining Match on Bluetooth import.
    @State private var showBluetoothMatchInfo = false

    /// The first limit the typed mix breaks, nil when it is valid or not included.
    static func issue(includesGas: Bool, o2Text: String, heText: String) -> GasBlendInput.Issue? {
        includesGas ? GasBlendInput.issue(o2Text: o2Text, heText: heText) : nil
    }

    /// The fractions to save: nil when the template has no gas. An unchanged percentage keeps
    /// the stored fraction (`original`), so an imported 0.325 shown as 33 stays 0.325.
    static func savedMix(includesGas: Bool, o2Text: String, heText: String,
                         original: (o2: Double, he: Double)? = nil) -> (o2: Double, he: Double)? {
        guard includesGas, GasBlendInput.issue(o2Text: o2Text, heText: heText) == nil,
              let o2 = GasBlendInput.parsedPercent(o2Text),
              let he = GasBlendInput.parsedPercent(heText) else { return nil }
        guard let original else { return (Double(o2) / 100.0, Double(he) / 100.0) }
        var savedO2 = GasBlendInput.savedFraction(working: o2, original: Int((original.o2 * 100).rounded()), stored: original.o2)
        let savedHe = GasBlendInput.savedFraction(working: he, original: Int((original.he * 100).rounded()), stored: original.he)
        // A kept fraction slightly above its shown percentage (0.354 shown as 35) plus a typed
        // He reaching 100 % would exceed 1: save O₂ as shown rather than lowering the typed He.
        if savedO2 + savedHe > 1 { savedO2 = Double(o2) / 100.0 }
        return (savedO2, min(savedHe, 1.0 - savedO2))
    }

    private var issue: GasBlendInput.Issue? {
        Self.issue(includesGas: includesGas, o2Text: o2Text, heText: heText)
    }

    /// Keeps the fields' mix as the steppers' base once it is valid as a whole.
    private func recordValidMix() {
        guard GasBlendInput.issue(o2Text: o2Text, heText: heText) == nil,
              let o2 = GasBlendInput.parsedPercent(o2Text),
              let he = GasBlendInput.parsedPercent(heText) else { return }
        lastValidO2 = o2
        lastValidHe = he
    }

    private var selectedMix: StandardGasMix? {
        StandardGasMix.selection(o2Text: o2Text, heText: heText)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeaderView(title: "Gas Mix", icon: "bubbles.and.sparkles")

            // No icon: the card's header already shows the gas mix symbol.
            Toggle(isOn: $includesGas) {
                Text("Include gas mix")
                    .font(.subheadline)
                    .fontWeight(.medium)
            }
            .fullWidthSwitch()

            if includesGas {
                // Standard mixes; a typed mix shows its own name. Laid out like the
                // template's Material and Format menus.
                VStack(alignment: .leading, spacing: 8) {
                    Label("Gas Type", systemImage: "bubbles.and.sparkles")
                        .font(.subheadline)
                        .fontWeight(.medium)
                        // The menu below reads "Gas Type" with its value.
                        .accessibilityHidden(true)

                    Menu {
                        ForEach(StandardGasMix.pickerChoices(current: selectedMix), id: \.self) { mix in
                            Button {
                                o2Text = GasBlendInput.percentText(mix.o2)
                                heText = GasBlendInput.percentText(mix.he)
                            } label: {
                                Text(verbatim: mix.displayName)
                            }
                        }
                    } label: {
                        HStack {
                            Text(verbatim: selectedMix?.displayName ?? "—")
                                .foregroundStyle(selectedMix == nil ? .secondary : .primary)
                            Spacer()
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding()
                        .background(Color.platformSecondaryBackground)
                        .cornerRadius(10)
                    }
                    .buttonStyle(.plain)
                    // VoiceOver reads the field's name with the chosen mix.
                    .accessibilityLabel(Text("Gas Type"))
                    .accessibilityValue(Text(verbatim: selectedMix?.displayName ?? "—"))
                }

                gasRow(title: "Oxygen (O₂)", icon: "o.circle",
                       fieldTitle: "O₂", accessibilityLabel: Text("Oxygen percentage"),
                       text: $o2Text, isValid: isO2Valid,
                       stepper: stepperBinding(text: $o2Text, fallback: lastValidO2, range: GasBlendInput.oxygenRange),
                       range: GasBlendInput.stepperRange(value: o2Base, otherValue: heBase,
                                                         minimum: GasBlendInput.oxygenRange.lowerBound))

                gasRow(title: "Helium (He)", icon: "h.circle",
                       fieldTitle: "He", accessibilityLabel: Text("Helium percentage"),
                       text: $heText, isValid: isHeValid,
                       stepper: stepperBinding(text: $heText, fallback: lastValidHe, range: GasBlendInput.heliumRange),
                       range: GasBlendInput.stepperRange(value: heBase, otherValue: o2Base,
                                                         minimum: GasBlendInput.heliumRange.lowerBound))

                switch issue {
                case .oxygenRange:
                    Text("Enter a whole O₂ percentage from \(GasBlendInput.displayPercent(1)) to \(GasBlendInput.displayPercent(100)).")
                        .font(.caption)
                        .foregroundStyle(.orange)
                case .heliumRange:
                    Text("Enter a whole He percentage from \(GasBlendInput.displayPercent(0)) to \(GasBlendInput.displayPercent(99)).")
                        .font(.caption)
                        .foregroundStyle(.orange)
                case .total:
                    Text("O₂ and He together cannot exceed \(GasBlendInput.displayPercent(100)).")
                        .font(.caption)
                        .foregroundStyle(.orange)
                case nil:
                    EmptyView()
                }
                if keptAsStored && issue != nil {
                    Text("This mix is kept unchanged until you edit it, but Edit Gas does not copy it.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                // The title, the "i" (TankTemplateBluetoothInfoSheet) and the switch on one row:
                // the switch draws no title of its own (labelHiddenSwitch).
                HStack(spacing: 8) {
                    Text("Match on Bluetooth import")
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .accessibilityHidden(true)

                    Button {
                        showBluetoothMatchInfo = true
                    } label: {
                        Image(systemName: "info.circle")
                            .foregroundStyle(.tint)
                    }
                    .borderlessButton()
                    .accessibilityLabel(Text("Match on Bluetooth import information"))

                    Spacer(minLength: 8)

                    Toggle(isOn: $matchOnBluetoothImport) {
                        Text("Match on Bluetooth import")
                    }
                    .labelHiddenSwitch()
                }

                Text("Fills the empty tank details of new dives downloaded over Bluetooth.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Text("Optional. Dive computers usually report the gases they were set up with, so Apply Tank Templates copies this mix into an existing tank only when you choose Use for it. A tank added from this template always takes it.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .cardStyle()
        .sheet(isPresented: $showBluetoothMatchInfo) {
            TankTemplateBluetoothInfoSheet()
                .standardSheetPresentation()
        }
        .onAppear { recordValidMix() }
        .onChange(of: o2Text) { recordValidMix() }
        .onChange(of: heText) { recordValidMix() }
    }

    // MARK: Rows

    private var o2Base: Int {
        GasBlendInput.stepperValue(text: o2Text, working: lastValidO2, range: GasBlendInput.oxygenRange)
    }
    private var heBase: Int {
        GasBlendInput.stepperValue(text: heText, working: lastValidHe, range: GasBlendInput.heliumRange)
    }
    private var isO2Valid: Bool {
        (GasBlendInput.parsedPercent(o2Text).map(GasBlendInput.oxygenRange.contains) ?? false) && issue != .total
    }
    private var isHeValid: Bool {
        (GasBlendInput.parsedPercent(heText).map(GasBlendInput.heliumRange.contains) ?? false) && issue != .total
    }

    /// A stepper counting from the typed percentage (else `fallback`) and rewriting the field.
    private func stepperBinding(text: Binding<String>, fallback: Int, range: ClosedRange<Int>) -> Binding<Int> {
        Binding(
            get: { GasBlendInput.stepperValue(text: text.wrappedValue, working: fallback, range: range) },
            set: { text.wrappedValue = GasBlendInput.percentText($0) }
        )
    }

    /// A percentage field laid out like the template's other fields: the label above, the
    /// value in the primary colour (orange while invalid, as in Edit Gas), "%", clear, stepper.
    private func gasRow(title: LocalizedStringKey, icon: String,
                        fieldTitle: LocalizedStringKey, accessibilityLabel: Text,
                        text: Binding<String>, isValid: Bool,
                        stepper: Binding<Int>, range: ClosedRange<Int>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon)
                .font(.subheadline)
                .fontWeight(.medium)

            HStack(spacing: 4) {
                TextField(fieldTitle, text: text)
                    .textFieldStyle(.plain)
                    .platformKeyboardType(.numberPad)
                    .foregroundStyle(isValid ? Color.primary : Color.orange)
                    .accessibilityLabel(accessibilityLabel)
                Text(verbatim: "%")
                    .foregroundStyle(isValid ? Color.secondary : Color.orange)
                    .accessibilityHidden(true)
                // Kept in the layout while empty, so the "%" and stepper do not shift.
                let isEmpty = text.wrappedValue.isEmpty
                Button {
                    text.wrappedValue = ""
                } label: {
                    ClearButtonGlyph()
                }
                .buttonStyle(.plain)
                .opacity(isEmpty ? 0 : 1)
                .disabled(isEmpty)
                .accessibilityHidden(isEmpty)
                Stepper("", value: stepper, in: range)
                    .labelsHidden()
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(Color.platformSecondaryBackground)
            .cornerRadius(10)
        }
    }
}
