import SwiftUI
import SwiftData

// MARK: - Applying a Template to a Tank Draft

extension TankDraft {
    /// A new tank filled from a template (Apply Tank Templates → Add Tanks): its details and,
    /// when it has one, its gas mix (a new tank has no gas reported by a dive computer to keep).
    init(template: TankTemplate, volumeUnit: VolumeUnit, pressureUnit: PressureUnit) {
        self.init(tank: nil)
        apply(template: template, volumeUnit: volumeUnit, pressureUnit: pressureUnit,
              copyGas: true)
        // Nothing is on screen for a new tank yet: its fields are built from these texts, so no
        // onChange runs for them and no text needs skipping.
        programmaticCylinderSizeText = nil
        programmaticWorkingPressureText = nil
    }

    /// The template's working pressure when it is a real pressure: finite and above 0. A file
    /// import can store 0, NaN or infinity, which would give the tank an infinite or NaN size.
    static func usableWorkingPressure(of template: TankTemplate) -> Double? {
        guard let wp = template.workingPressure, wp.isFinite, wp > 0 else { return nil }
        return wp
    }

    /// The template's volume in `unit`: as stored when the units match; else converted through
    /// the template's working pressure (L ↔ ft³), nil when it has no usable one. Nil for a
    /// size that is not finite or not above 0 (Add Tank Template and the Gear XML import accept
    /// 0), so a template never gives a tank an empty or negative size.
    static func templateVolume(_ template: TankTemplate, in unit: VolumeUnit) -> Double? {
        guard let volume = template.volume, volume.isFinite, volume > 0 else { return nil }
        if template.storedVolumeUnit == unit { return volume }
        guard usableWorkingPressure(of: template) != nil,
              let converted = template.convertedVolume(to: unit), converted.isFinite else { return nil }
        return converted
    }

    /// Whether the template has a size this dive cannot take: in another unit, without a
    /// working pressure to convert it (the sheet says so; the tank keeps its own size).
    /// Whether the template's working pressure is not copied into this tank: in cubic feet a
    /// tank's size is its gas at its working pressure, so a new working pressure under the
    /// tank's own size would change its water volume (and RMV/SAC). It is copied only with the
    /// template's size, or into a tank without a size (owner decision 2026-12-17).
    func holdsBackWorkingPressure(of template: TankTemplate, volumeUnit: VolumeUnit) -> Bool {
        volumeUnit == .cubicFeet
            && workingCylinderSize != nil
            && Self.usableWorkingPressure(of: template) != nil
            && Self.templateVolume(template, in: volumeUnit) == nil
    }

    static func hasSizeNotCopied(_ template: TankTemplate, volumeUnit: VolumeUnit) -> Bool {
        guard let volume = template.volume, volume.isFinite, volume > 0 else { return false }
        return templateVolume(template, in: volumeUnit) == nil
    }

    /// Copies a template into the draft, converted to the dive's units. Never changes the
    /// start/end pressures or usage times (dive-specific).
    /// - `copyGas`: also copies the template's mix, when it has one Edit Gas can show (whole
    ///   percentages, written like a mix chosen in the picker).
    /// The template's size, working pressure, material and format replace the tank's, also
    /// values a dive computer reported (owner decision); a value the template does not have
    /// never clears the tank's, and a value the tank already has (`sameText`, `sameValue`: as
    /// the suggestions compare them) is left as stored, so a template that only looks the same
    /// never rewrites it.
    mutating func apply(template: TankTemplate, volumeUnit: VolumeUnit, pressureUnit: PressureUnit,
                        copyGas: Bool) {
        if copyGas, let mix = template.gasMixPercentages {
            o2Text = GasBlendInput.percentText(mix.o2)
            heText = GasBlendInput.percentText(mix.he)
            // Also set directly: the fields' onChange runs only while their rows are drawn
            // (not for a tank not shown, nor for rows an iOS Form has scrolled off screen).
            workingO2 = mix.o2
            workingHe = mix.he
        }

        let templateSize = Self.templateVolume(template, in: volumeUnit)
        if let wp = Self.usableWorkingPressure(of: template),
           !holdsBackWorkingPressure(of: template, volumeUnit: volumeUnit) {
            // bar ↔ psi ↔ Pa is linear: always convertible.
            let converted = pressureUnit.convert(wp, from: template.storedPressureUnit)
            if !Self.sameValue(workingWorkingPressure, converted) {
                workingWorkingPressure = converted
                Self.setProgrammaticText(Self.formatDouble(converted), into: &workingPressureText,
                                         marker: &programmaticWorkingPressureText)
            }
        }

        if let volume = templateSize, !Self.sameValue(workingCylinderSize, volume) {
            workingCylinderSize = volume
            Self.setProgrammaticText(Self.formatDouble(volume), into: &cylinderSizeText,
                                     marker: &programmaticCylinderSizeText)
        }

        if let material = template.material, !Self.isBlank(material),
           !Self.sameText(workingCylinderMaterial, material) {
            workingCylinderMaterial = material
        }
        if let format = template.format, !Self.isBlank(format),
           !Self.sameText(workingCylinderType, format) {
            workingCylinderType = format
        }
    }

    private static func isBlank(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Material or format text equal ignoring case and surrounding spaces.
    static func sameText(_ tankValue: String, _ templateValue: String) -> Bool {
        tankValue.trimmingCharacters(in: .whitespaces)
            .caseInsensitiveCompare(templateValue.trimmingCharacters(in: .whitespaces)) == .orderedSame
    }

    /// Equal as Edit Gas's fields show them (`formatDouble`), so a difference hidden past
    /// its decimals does not count.
    static func sameValue(_ tankValue: Double?, _ templateValue: Double) -> Bool {
        guard let tankValue else { return false }
        return formatDouble(tankValue) == formatDouble(templateValue)
    }

    /// Writes text computed from an exact value and marks it, so the field's onChange (when the
    /// tank is shown) does not re-parse it and round the value to its text. Unchanged text
    /// fires no onChange: no marker then.
    static func setProgrammaticText(_ text: String, into field: inout String, marker: inout String?) {
        guard field != text else { return }
        marker = text
        field = text
    }

    /// The blank tank Edit Gas opens a dive without tanks on (Air, nothing entered).
    var isUntouchedNewTank: Bool { isNew && !hasChanges }

    /// Whether the tank's Keep/Use choice starts on Use: the preference (Settings → Dive Profile),
    /// except for a blank new tank (Add Tank in Edit Gas), whose Air is a placeholder nobody
    /// chose, so it takes its template's mix like a tank added by the sheet.
    func templateGasStartsOnUse(preference: Bool) -> Bool {
        isUntouchedNewTank || preference
    }

    /// The one template whose mix is within the suggestion tolerances (percentage points,
    /// Settings → Dive Profile; 0 is an exact match) of the tank's mix (as shown in Edit Gas), and
    /// that contradicts none of the tank's other values: size and working pressure (in the
    /// dive's units, compared as Edit Gas shows them), material and format. An empty value, on
    /// either side, contradicts nothing, so a suggestion only fills what the tank lacks (e.g. a
    /// dive computer's tank, reported with its size but never its material or format); a tank
    /// changes otherwise only on the user's explicit choice (owner decision 2026-12-17).
    /// Nil when no template or several match, or for a blank new tank (its Air is a default,
    /// not a gas anyone entered).
    static func suggestedTemplate(for draft: TankDraft, among templates: [TankTemplate],
                                  volumeUnit: VolumeUnit, pressureUnit: PressureUnit,
                                  oxygenTolerance: Int, heliumTolerance: Int) -> TankTemplate? {
        guard !draft.isUntouchedNewTank else { return nil }
        func compatible(_ tankValue: String, _ templateValue: String?) -> Bool {
            guard let templateValue, !isBlank(templateValue), !isBlank(tankValue) else { return true }
            return sameText(tankValue, templateValue)
        }
        /// Nil on either side contradicts nothing.
        func compatible(_ tankValue: Double?, _ templateValue: Double?) -> Bool {
            guard let tankValue, let templateValue else { return true }
            return sameValue(tankValue, templateValue)
        }
        let matches = templates.filter { template in
            guard let mix = template.gasMixPercentages,
                  abs(mix.o2 - draft.workingO2) <= oxygenTolerance,
                  abs(mix.he - draft.workingHe) <= heliumTolerance else { return false }
            let templatePressure = usableWorkingPressure(of: template).map {
                pressureUnit.convert($0, from: template.storedPressureUnit)
            }
            return compatible(draft.workingCylinderType, template.format)
                && compatible(draft.workingCylinderMaterial, template.material)
                && compatible(draft.workingCylinderSize, templateVolume(template, in: volumeUnit))
                && compatible(draft.workingWorkingPressure, templatePressure)
        }
        return matches.count == 1 ? matches[0] : nil
    }

    /// Applies Apply Tank Templates to Edit Gas's tanks: each chosen template fills its tank (its
    /// gas mix too for the tanks in `gasCopiedTankIDs`), then one new tank per entry of
    /// `additions`, in order, after the others. Adding tanks replaces the blank tank a dive without tanks opens on, while it is
    /// the only one, untouched and given no template. Returns the tanks and the first new one.
    static func applyingTemplates(to drafts: [TankDraft],
                                  assignments: [UUID: TankTemplate],
                                  additions: [TankTemplate],
                                  gasCopiedTankIDs: Set<UUID>,
                                  volumeUnit: VolumeUnit,
                                  pressureUnit: PressureUnit) -> (drafts: [TankDraft], firstAddedID: UUID?) {
        var result = drafts
        for index in result.indices {
            if let template = assignments[result[index].id] {
                result[index].apply(template: template, volumeUnit: volumeUnit, pressureUnit: pressureUnit,
                                    copyGas: gasCopiedTankIDs.contains(result[index].id))
            }
        }
        guard !additions.isEmpty else { return (result, nil) }
        if result.count == 1, result[0].isUntouchedNewTank, assignments[result[0].id] == nil {
            result.removeAll()
        }
        let added = additions.map { TankDraft(template: $0, volumeUnit: volumeUnit, pressureUnit: pressureUnit) }
        result.append(contentsOf: added)
        return (result, added.first?.id)
    }
}

// MARK: - Apply Tank Templates Sheet

/// Edit Gas → Apply Tank Templates: a template for each of the dive's tanks (e.g. the tanks a
/// dive computer reported, without their size), and new tanks from templates, in one step.
/// Nothing is stored here: the tanks change in Edit Gas, which saves or cancels them.
struct ApplyTankTemplatesSheet: View {
    /// Edit Gas's tanks when the sheet opened.
    let drafts: [TankDraft]
    /// The dive's units: to tell when a template's size cannot be copied, and to compare a
    /// template's size and working pressure with a tank's for the suggestions.
    let volumeUnit: VolumeUnit
    let pressureUnit: PressureUnit
    /// The templates chosen per tank (by tank id), the new tanks' templates, in order, and the
    /// tanks whose template also copies its gas mix.
    let onApply: (_ assignments: [UUID: TankTemplate], _ additions: [TankTemplate], _ gasCopiedTankIDs: Set<UUID>) -> Void

    @Environment(\.dismiss) private var dismiss
    @Query(sort: \TankTemplate.name) private var templates: [TankTemplate]

    /// Template picked for each tank, by tank id: kept while the tank's switch is off, so
    /// turning it on again brings the same template back.
    @State private var chosen: [UUID: PersistentIdentifier] = [:]
    /// Tanks whose switch is on: only these get their template.
    @State private var enabled: Set<UUID> = []
    /// Number of new tanks per template.
    @State private var counts: [PersistentIdentifier: Int] = [:]
    @State private var didSuggest = false
    /// A tank's own Keep/Use choice, once made; the others start from `copiesGas`.
    @State private var gasOverrides: [UUID: Bool] = [:]
    /// How a tank's Keep/Use choice starts (Settings → Dive Profile → Use the template's gas
    /// mix), read once when the sheet opens.
    @State private var startsOnUse = UserPreferences.shared.useTemplateGasMix
    /// Tanks whose gas switch the suggestion turned off (its template's mix differs from the
    /// tank's): a pre-chosen template never changes a mix unasked. Picking a template in the
    /// tank's menu lets the tank start from `copiesGas` again.
    @State private var suggestionGasOff: Set<UUID> = []
    /// Mac, and iPad at regular width: a tank's name, menu and switch on one line.
    private var wideWindow = WideWindowLayout()

    /// Templates still in the store (one may be deleted on another device while this is open).
    private var liveTemplates: [TankTemplate] {
        templates.filter { !$0.isDeleted && $0.modelContext != nil }
    }

    /// The dive's tanks, unless the only one is the blank tank of a dive without tanks (adding
    /// tanks replaces it).
    private var listedTanks: [(index: Int, draft: TankDraft)] {
        if drafts.count == 1, drafts[0].isUntouchedNewTank { return [] }
        return drafts.enumerated().map { (index: $0.offset, draft: $0.element) }
    }

    private func template(with id: PersistentIdentifier?) -> TankTemplate? {
        guard let id else { return nil }
        return liveTemplates.first { $0.persistentModelID == id }
    }

    /// The template a tank gets: its pick, while its switch is on.
    private func activeTemplate(for draft: TankDraft) -> TankTemplate? {
        enabled.contains(draft.id) ? template(with: chosen[draft.id]) : nil
    }

    private var assignments: [UUID: TankTemplate] {
        var result: [UUID: TankTemplate] = [:]
        for (_, draft) in listedTanks {
            if let template = activeTemplate(for: draft) { result[draft.id] = template }
        }
        return result
    }

    /// Whether the tank's template also copies its gas mix: the tank's own Keep/Use choice,
    /// else how the choice starts (`templateGasStartsOnUse`).
    private func copiesGas(_ draft: TankDraft) -> Bool {
        gasOverrides[draft.id] ?? draft.templateGasStartsOnUse(preference: startsOnUse)
    }

    private var gasCopiedTankIDs: Set<UUID> {
        Set(listedTanks.map(\.draft).filter(copiesGas).map(\.id))
    }

    private var additions: [TankTemplate] {
        liveTemplates.flatMap { template in
            Array(repeating: template, count: counts[template.persistentModelID] ?? 0)
        }
    }

    private var canApply: Bool {
        !assignments.isEmpty || !additions.isEmpty
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground().ignoresSafeArea()

                Form {
                    if !listedTanks.isEmpty {
                        existingTanksSection
                    }
                    addTanksSection
                }
                .groupedFormStyleOnMac()
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Apply Tank Templates")
#if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
#endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        onApply(assignments, additions, gasCopiedTankIDs)
                        dismiss()
                    }
                    .bold()
                    .disabled(!canApply)
                }
            }
            .onAppear(perform: suggestTemplates)
        }
    }

    /// Pre-selects, once, the template matching each tank's mix (`suggestedTemplate`).
    private func suggestTemplates() {
        guard !didSuggest else { return }
        didSuggest = true
        let prefs = UserPreferences.shared
        for (_, draft) in listedTanks {
            if let template = TankDraft.suggestedTemplate(
                for: draft, among: liveTemplates,
                volumeUnit: volumeUnit, pressureUnit: pressureUnit,
                oxygenTolerance: prefs.templateSuggestionOxygenTolerance,
                heliumTolerance: prefs.templateSuggestionHeliumTolerance) {
                chosen[draft.id] = template.persistentModelID
                enabled.insert(draft.id)
                if let mix = template.gasMixPercentages,
                   mix.o2 != draft.workingO2 || mix.he != draft.workingHe {
                    gasOverrides[draft.id] = false
                    suggestionGasOff.insert(draft.id)
                }
            }
        }
    }

    // MARK: Existing Tanks

    private var existingTanksSection: some View {
        Section {
            ForEach(listedTanks, id: \.draft.id) { item in
                tankRow(index: item.index, draft: item.draft)
            }
        } header: {
            Text("Existing Tanks")
        } footer: {
            Text("A template replaces a tank's size, working pressure, material and format, also values from the dive computer. Templates that match a tank's gas mix and do not contradict its other values are already chosen.")
                .font(.caption2)
        }
    }

    /// One tank: its name and its switch (apply a template or not), the template menu while
    /// the switch is on, then, when the template's mix differs from the tank's, the choice
    /// between the two. In a wide window (Mac, iPad) the name, menu and switch share one line
    /// when they fit; otherwise
    /// (iPhone, a narrow window) the menu has a line of its own, the same layout whatever the
    /// length of the names (a Form row would move only a long value under the label).
    private func tankRow(index: Int, draft: TankDraft) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if wideWindow.isActive {
                ViewThatFits(in: .horizontal) {
                    tankLine(for: draft, index: index)
                    stackedTankLines(for: draft, index: index)
                }
            } else {
                stackedTankLines(for: draft, index: index)
            }
            if let mix = differingMix(for: draft) {
                gasChoice(for: draft, mix: mix)
            } else if let active = activeTemplate(for: draft), Self.hasMixNotCopied(active) {
                mixNotCopiedNote
            }
            if let active = activeTemplate(for: draft),
               TankDraft.hasSizeNotCopied(active, volumeUnit: volumeUnit) {
                sizeNotCopiedNote
            }
            if let active = activeTemplate(for: draft),
               draft.holdsBackWorkingPressure(of: active, volumeUnit: volumeUnit) {
                Text("This template's working pressure is not copied without its size: in cubic feet, a tank's size depends on its working pressure.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    /// The tank's name with its switch, the template menu under it while the switch is on.
    private func stackedTankLines(for draft: TankDraft, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                // VoiceOver reads the name in the switch's label ("Apply a template to …").
                Text(verbatim: draft.menuLabel(index: index))
                    .accessibilityHidden(true)
                Spacer(minLength: 8)
                templateSwitch(for: draft, index: index)
            }
            if enabled.contains(draft.id) {
                templateMenu(for: draft, index: index)
            }
        }
    }

    /// The tank's name, its template menu (while the switch is on) and its switch on one line
    /// (wide windows).
    private func tankLine(for draft: TankDraft, index: Int) -> some View {
        HStack(spacing: 12) {
            Text(verbatim: draft.menuLabel(index: index))
                .lineLimit(1)
                .fixedSize()
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            if enabled.contains(draft.id) {
                // Its whole name on the one line (ViewThatFits stacks the row otherwise).
                templateMenu(for: draft, index: index)
                    .fixedSize()
            }
            templateSwitch(for: draft, index: index)
        }
    }

    /// Whether the tank gets a template. Turning it on brings back the tank's pick, else the
    /// first template; turning it off keeps the pick for later.
    private func templateSwitch(for draft: TankDraft, index: Int) -> some View {
        let label = draft.menuLabel(index: index)
        return Toggle(isOn: Binding(
            get: { enabled.contains(draft.id) },
            set: { isOn in
                if isOn {
                    if template(with: chosen[draft.id]) == nil {
                        chosen[draft.id] = liveTemplates.first?.persistentModelID
                        // Another template than the one suggested: the tank starts from the
                        // setting again, as after a pick in its menu.
                        suggestionGasOff.remove(draft.id)
                        gasOverrides[draft.id] = nil
                    }
                    enabled.insert(draft.id)
                } else {
                    enabled.remove(draft.id)
                }
            })) {
            Text(verbatim: label)
        }
        // The tank's name is drawn beside it, with the menu in between on wide windows.
        .labelHiddenSwitch()
        .accessibilityLabel(Text(verbatim: String(format: NSLocalizedString(
            "Apply a template to %@", bundle: Bundle.forAppLanguage(), value: "Apply a template to %@",
            comment: "Apply Tank Templates: VoiceOver label of a tank's switch; %@ is the tank, e.g. Tank 1 — Trimix 18/45"),
            label)))
    }

    /// The chosen template's mix when it differs from the tank's and Edit Gas can copy it: the
    /// only case with a gas choice to make.
    private func differingMix(for draft: TankDraft) -> StandardGasMix? {
        guard let mix = activeTemplate(for: draft)?.gasMixPercentages,
              mix.o2 != draft.workingO2 || mix.he != draft.workingHe else { return nil }
        return mix
    }

    /// Keep the tank's mix or use the template's, both named, so the choice reads the same
    /// whatever the setting: it starts from Settings → Dive Profile (Keep for a template
    /// the sheet chose itself) and is the tank's own once changed.
    private func gasChoice(for draft: TankDraft, mix: StandardGasMix) -> some View {
        Picker(selection: Binding(
            get: { copiesGas(draft) },
            set: {
                gasOverrides[draft.id] = $0
                suggestionGasOff.remove(draft.id)
            })) {
            Text(verbatim: String(format: NSLocalizedString(
                "Keep %@", bundle: Bundle.forAppLanguage(), value: "Keep %@",
                comment: "Apply Tank Templates: keep the tank's own gas mix; %@ is the mix, e.g. Trimix 18/45"),
                draft.mixDisplayName)).tag(false)
            Text(verbatim: String(format: NSLocalizedString(
                "Use %@", bundle: Bundle.forAppLanguage(), value: "Use %@",
                comment: "Apply Tank Templates: use the template's gas mix for the tank; %@ is the mix, e.g. Trimix 18/40"),
                mix.displayName)).tag(true)
        } label: {
            Text("Gas Mix")
        }
        .fullWidthSegmentedPicker()
    }

    /// The tank's template menu. A Menu with its own label rather than a menu Picker, which iOS
    /// draws with a padding of its own that pushes it right of the tank name; the choices inside
    /// stay a Picker, so the current one is checked.
    private func templateMenu(for draft: TankDraft, index: Int) -> some View {
        let selection = Binding(
            get: { chosen[draft.id] },
            set: {
                // Picking the template the tank already has changes nothing.
                guard $0 != chosen[draft.id] else { return }
                chosen[draft.id] = $0
                // The user's own choice: the tank starts from the setting, unless its own
                // Keep/Use choice was made.
                if suggestionGasOff.remove(draft.id) != nil { gasOverrides[draft.id] = nil }
            })
        let chosenName = template(with: chosen[draft.id])?.name
        return Menu {
            Picker(selection: selection) {
                ForEach(liveTemplates) { template in
                    Text(verbatim: template.name).tag(Optional(template.persistentModelID))
                }
            } label: {
                Text(verbatim: draft.menuLabel(index: index))
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 4) {
                // Truncated on its own line under a narrow tank row (iPhone).
                if let chosenName {
                    Text(verbatim: chosenName)
                        .lineLimit(1)
                } else {
                    Text("None")
                        .lineLimit(1)
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(.tint)
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        // The label draws its own indicator (macOS would add a second one).
        .menuIndicator(.hidden)
        .accessibilityLabel(Text(verbatim: draft.menuLabel(index: index)))
        // The label above replaces the visible one: say which template is chosen.
        .accessibilityValue(chosenName.map { Text(verbatim: $0) } ?? Text("None"))
    }

    /// A stored mix whose whole percentages break Edit Gas's limits (e.g. 34 % + 67 % from a
    /// file): kept in the template, but never copied, so the sheet says so.
    private static func hasMixNotCopied(_ template: TankTemplate) -> Bool {
        template.gasMixPercentages == nil
            && TankTemplate.validatedGasMix(o2: template.o2, he: template.he) != nil
    }

    private var sizeNotCopiedNote: some View {
        Text("This template's size is not copied: it has no working pressure to convert it to this dive's units.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private var mixNotCopiedNote: some View {
        Text("This template's gas mix is not copied: its percentages are outside the limits of Edit Gas. Edit the template to correct it.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    // MARK: Add Tanks

    private var addTanksSection: some View {
        Section {
            ForEach(liveTemplates) { template in
                templateStepper(template)
            }
        } header: {
            Text("Add Tanks")
        } footer: {
            Text("New tanks are added after the others, in this order, each with its template's gas mix, or Air when it has none.")
                .font(.caption2)
        }
    }

    /// The number of new tanks for a template. macOS lines a Stepper's arrows up with the first
    /// line of its label, so on the Mac the arrows sit beside the label, centred on the row as
    /// on iOS; the iOS Stepper is unchanged.
    @ViewBuilder
    private func templateStepper(_ template: TankTemplate) -> some View {
        let count = Binding(
            get: { counts[template.persistentModelID] ?? 0 },
            set: { counts[template.persistentModelID] = $0 })
        #if os(macOS)
        HStack {
            templateLabel(template)
            Stepper(value: count, in: 0...9) {
                Text(verbatim: template.name)
            }
            .labelsHidden()
            .accessibilityValue(Text(verbatim: Double(count.wrappedValue).localizedString(decimals: 0)))
        }
        #else
        Stepper(value: count, in: 0...9) {
            templateLabel(template)
        }
        #endif
    }

    private func templateLabel(_ template: TankTemplate) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: template.name)
                Text(verbatim: template.summaryDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let mix = template.gasMixPercentages {
                    Text(verbatim: mix.displayName)
                        .font(.caption)
                        .foregroundStyle(.purple)
                } else if Self.hasMixNotCopied(template) {
                    mixNotCopiedNote
                }
                if TankDraft.hasSizeNotCopied(template, volumeUnit: volumeUnit) {
                    sizeNotCopiedNote
                }
            }
            Spacer()
            Text(verbatim: Double(counts[template.persistentModelID] ?? 0).localizedString(decimals: 0))
                .monospacedDigit()
                .foregroundStyle((counts[template.persistentModelID] ?? 0) > 0 ? .primary : .secondary)
        }
    }
}
