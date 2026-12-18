import SwiftUI
import SwiftData

// MARK: - Edit Tank Template View

struct EditTankTemplateView: View {
    @Bindable var template: TankTemplate
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(DiveStore.self) private var store

    // MARK: - Form State

    @State private var name: String
    @State private var volumeText: String
    @State private var workingPressureText: String
    /// Stored values behind the rounded pre-fill text (1-decimal volume, whole-number pressure),
    /// so an untouched field saves the stored value unchanged (see PrefilledDouble).
    @State private var prefilledVolume: PrefilledDouble
    @State private var prefilledWorkingPressure: PrefilledDouble
    @State private var material: String
    @State private var format: String
    @State private var manufacturerText: String
    @State private var modelText: String
    /// Optional gas mix, and the stored one kept for an untouched percentage.
    @State private var includesGas: Bool
    @State private var o2Text: String
    @State private var heText: String
    @State private var originalMix: (o2: Double, he: Double)?
    /// The gas card as the sheet opened, so a Save that leaves it untouched writes nothing to
    /// the stored gas fields (never altering a mix the card could not show).
    @State private var openedIncludesGas: Bool
    @State private var openedO2Text: String
    @State private var openedHeText: String
    @State private var matchOnBluetoothImport: Bool
    @State private var diverName: String
    /// Match on Bluetooth import's information, also offered in the toolbar (as in the
    /// Bluetooth screen), besides the "i" next to its switch.
    @State private var showBluetoothMatchInfo = false

    // Validation
    @State private var showValidationError = false
    @State private var validationMessage = ""

    private let materialOptions = ["Steel", "Galvanized Steel", "Aluminium", "Carbon"]
    private let formatOptions   = ["Single tank", "Twinset", "Sidemount", "Pony", "Stage", "Bailout", "Drysuit", "Rebreather", "Diluent", "O2", "Other"]

    // MARK: - Init

    init(template: TankTemplate) {
        self.template = template

        _name = State(initialValue: template.name)
        let volume = PrefilledDouble.decimals(template.volume, 1)
        let workingPressure = PrefilledDouble.decimals(template.workingPressure, 0)
        _prefilledVolume = State(initialValue: volume)
        _prefilledWorkingPressure = State(initialValue: workingPressure)
        _volumeText = State(initialValue: volume.text)
        _workingPressureText = State(initialValue: workingPressure.text)
        _material = State(initialValue: template.material ?? "")
        _format = State(initialValue: template.format ?? "")
        _manufacturerText = State(initialValue: template.manufacturer ?? "")
        _modelText = State(initialValue: template.model ?? "")
        // The stored mix's whole percentages, also when they break the limits (e.g. 34 % + 67 %
        // from a file): shown as they are, flagged by the card, kept unless the card is changed.
        let mix = TankTemplate.validatedGasMix(o2: template.o2, he: template.he)
        let o2Shown = GasBlendInput.percentText(mix.map { Int(($0.o2 * 100).rounded()) } ?? 21)
        let heShown = GasBlendInput.percentText(mix.map { Int(($0.he * 100).rounded()) } ?? 0)
        _includesGas = State(initialValue: mix != nil)
        _o2Text = State(initialValue: o2Shown)
        _heText = State(initialValue: heShown)
        _originalMix = State(initialValue: mix)
        _openedIncludesGas = State(initialValue: mix != nil)
        _openedO2Text = State(initialValue: o2Shown)
        _openedHeText = State(initialValue: heShown)
        _matchOnBluetoothImport = State(initialValue: template.matchOnBluetoothImport)
        _diverName = State(initialValue: template.diverName ?? "")
    }

    // MARK: - Computed Properties

    /// Name and working pressure; the validation box lists what they lack.
    private var basicFieldsValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        name.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 &&
        parsedWorkingPressure != nil
    }

    /// Whether the user changed the gas card since the sheet opened. An untouched card is
    /// neither checked nor saved, so the stored mix is never altered by an unrelated edit.
    private var gasCardChanged: Bool {
        includesGas != openedIncludesGas
            || (includesGas && (o2Text != openedO2Text || heText != openedHeText))
    }

    /// Save also needs a valid gas mix when the card was changed (the Gas Mix card says why).
    private var isFormValid: Bool {
        basicFieldsValid &&
        (!gasCardChanged
            || TankTemplateGasCard.issue(includesGas: includesGas, o2Text: o2Text, heText: heText) == nil)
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
        iOSLayout
    }

    // MARK: - Platform Layouts


    private var iOSLayout: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 20) {
                        headerSection
                        nameSection
                        TankTemplateDiverCard(diverName: $diverName, suggestions: store.cachedUniqueDivers)
                        tankPropertiesSection
                        identificationSection
                        TankTemplateGasCard(includesGas: $includesGas, o2Text: $o2Text, heText: $heText,
                                            keptAsStored: !gasCardChanged,
                                            matchOnBluetoothImport: $matchOnBluetoothImport)

                        if !basicFieldsValid && (!name.isEmpty || !workingPressureText.isEmpty) {
                            validationSection
                        }
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 16)
                    .suggestionKeyboardSpace()
                }
                .keepsSuggestionsAboveKeyboard(inScrollView: true)

                // Bottom bar
                HStack {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(.primary)
                        .borderlessButton()
                    Spacer()
                    Button {
                        saveChanges()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill")
                            Text("Save")
                        }
                        .fontWeight(.semibold)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                        .background(
                            Capsule()
                                .fill(isFormValid ? .cyan : .cyan.opacity(0.3))
                        )
                        .foregroundStyle(isFormValid ? .black : .secondary)
                    }
                    .buttonStyle(.plain)
                    .disabled(!isFormValid)
                }
                .padding()
                .background(Color.platformSecondaryBackground)
            }
            .background(AppBackground().ignoresSafeArea())
            .navigationTitle("Edit Tank Template")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .sheetPrimaryAction) {
                    TankTemplateBluetoothInfoSheet.toolbarButton { showBluetoothMatchInfo = true }
                }
            }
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
        VStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(Color.blue.opacity(0.12))
                    .frame(width: 64, height: 64)
                Image(systemName: "cylinder.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(.blue)
            }
            Text("Edit Tank Template")
                .font(.title3)
                .fontWeight(.bold)
                .foregroundStyle(.primary)
            Text("Update template information")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 20)
        .padding(.bottom, 4)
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
                Label("Volume (\(template.storedVolumeUnit.symbol))", systemImage: "drop.fill")
                    .font(.subheadline)
                    .fontWeight(.medium)

                HStack {
                    TextField(template.storedVolumeUnit == .liters ? "e.g. \(12.0.editableString(decimals: 1))" : "e.g. 80", text: $volumeText)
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
                    Label("Working Pressure (\(template.storedPressureUnit.symbol))", systemImage: "gauge.with.needle.fill")
                        .font(.subheadline)
                        .fontWeight(.medium)
                    Text("*")
                        .font(.subheadline)
                        .foregroundStyle(.red)
                }

                HStack {
                    TextField(template.storedPressureUnit == .bar ? "e.g. 232" : "e.g. 3000", text: $workingPressureText)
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

            Text("Units (\(template.storedVolumeUnit.symbol), \(template.storedPressureUnit.symbol)) match the format stored in the database and cannot be changed.")
                .font(.caption2)
                .foregroundStyle(.secondary)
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
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title3)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 4) {
                Text("Validation required")
                    .fontWeight(.semibold)
                    .foregroundStyle(.primary)
                if name.trimmingCharacters(in: .whitespacesAndNewlines).count < 2 {
                    Text("The name must contain at least 2 characters")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if parsedWorkingPressure == nil {
                    Text("Working pressure is required")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
        .padding()
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color.orange.opacity(0.1))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.orange.opacity(0.3), lineWidth: 1)
        )
    }

    // MARK: - Save

    private func saveChanges() {
        guard isFormValid else {
            validationMessage = "Please enter a valid template name (at least 2 characters)."
            showValidationError = true
            return
        }

        template.name = trimmedName
        // Untouched fields keep the stored value at full precision.
        template.volume = prefilledVolume.resolve(volumeText)
        template.workingPressure = prefilledWorkingPressure.resolve(workingPressureText)
        template.material = material.isEmpty ? nil : material
        template.format = format.isEmpty ? nil : format
        template.manufacturer = manufacturerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? nil : manufacturerText.trimmingCharacters(in: .whitespacesAndNewlines)
        template.model = modelText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? nil : modelText.trimmingCharacters(in: .whitespacesAndNewlines)
        // The stored mix is written only when the gas card was changed.
        if gasCardChanged {
            let mix = TankTemplateGasCard.savedMix(includesGas: includesGas, o2Text: o2Text, heText: heText,
                                                   original: originalMix)
            template.setGasMix(o2: mix?.o2, he: mix?.he)
        }
        // Without a gas mix the template never matches, so the switch is saved off. Written
        // only when changed, as the diver (compared trimmed, so stored spaces are not rewritten).
        let match = includesGas && matchOnBluetoothImport
        if template.matchOnBluetoothImport != match { template.matchOnBluetoothImport = match }
        let diver = TankTemplateDiverCard.savedDiverName(diverName)
        if template.trimmedDiverName != diver { template.diverName = diver }

        try? modelContext.save()
        dismiss()
    }
}

// MARK: - Preview

#Preview {
    let config = ModelConfiguration(isStoredInMemoryOnly: true)
    let container = try! ModelContainer(for: TankTemplate.self, configurations: config)
    let sample = TankTemplate(
        name: "AL80",
        volume: 11.1,
        workingPressure: 207,
        material: "Aluminium",
        format: "Single tank",
        manufacturer: "Catalina",
        model: "S80"
    )
    container.mainContext.insert(sample)
    return EditTankTemplateView(template: sample)
        .modelContainer(container)
        .environment(DiveStore())
}
