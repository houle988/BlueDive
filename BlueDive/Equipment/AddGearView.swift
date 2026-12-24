import SwiftUI
import SwiftData

struct AddGearView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(DiveStore.self) private var store
    
    // MARK: - Form State
    
    @State private var name = ""
    @State private var selectedCategory: GearCategory = .suit
    @State private var weightContribution: Double = 0.0
    @State private var weightContributionText: String = "0"
    @State private var weightContributionUnit: String = UserPreferences.shared.weightUnit.symbol
    @State private var datePurchased = Date()
    
    // New fields
    @State private var manufacturerText = ""
    @State private var modelText = ""
    @State private var serialNumber = ""
    @State private var purchasePrice = ""
    @State private var currency = "CAD"
    @State private var purchasedFrom = ""
    @State private var nextServiceDue: Date = Calendar.current.date(byAdding: .year, value: 1, to: Date()) ?? Date()
    @State private var showNextServiceDue = false
    @State private var gearNotes = ""

    @State private var diverName: String

    /// `prefilledDiverName` starts the Diver field (the diver filter's diver); the user can
    /// change or clear it. Set once here, not in `.onAppear`, which can run again while the
    /// sheet is open and would refill a cleared field.
    init(prefilledDiverName: String = "") {
        _diverName = State(initialValue: prefilledDiverName)
    }

    // Validation state
    @State private var showValidationError = false
    @State private var validationMessage = ""

    @Query(sort: \Gear.name) private var allGearItems: [Gear]

    // Available currencies
    private let currencies = ["CAD", "USD", "EUR", "GBP", "CHF", "AUD", "JPY", "Other"]

    // MARK: - Computed Properties

    // DiveStore's complete diver list (dives, gear, certifications, insurance).
    private var diverNameSuggestions: [String] { store.cachedUniqueDivers }

    @State private var manufacturerSuggestions: [String] = []

    private var modelSuggestions: [String] {
        var seen = Set<String>()
        return allGearItems.compactMap(\.model)
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
            .sorted()
    }

    private var purchasedFromSuggestions: [String] {
        var seen = Set<String>()
        return allGearItems.compactMap(\.purchasedFrom)
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
            .sorted()
    }

    private var isFormValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        name.count >= 2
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
                    categorySelectionSection
                    basicInfoSection
                    detailsSection
                    
                    purchaseSection
                    serviceSection
                    notesSection
                    
                    if !isFormValid && !name.isEmpty {
                        validationSection
                    }
                }
                .padding()
                .suggestionKeyboardSpace()
            }
            .keepsSuggestionsAboveKeyboard(inScrollView: true)
            // Same background as the detail screens and the tabs.
            .background(AppBackground().ignoresSafeArea())
            .toolbar { toolbarContent }
            .alert("Error", isPresented: $showValidationError) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(LocalizedStringKey(validationMessage))
            }
        }
        .onAppear { selectedCategory = GearCategory.sorted(for: locale).first ?? selectedCategory }
        .task { manufacturerSuggestions = GearIconView.manufacturerSuggestions(from: allGearItems) }
        .onChange(of: allGearItems) { manufacturerSuggestions = GearIconView.manufacturerSuggestions(from: allGearItems) }
    }

    // MARK: - View Components
    
    private var headerSection: some View {
        VStack(spacing: 12) {
            GearIconView(manufacturer: manufacturerText.isEmpty ? nil : manufacturerText, category: selectedCategory, size: 80)

            Text("Add new equipment")
                .font(.title2)
                .fontWeight(.semibold)
            
            Text("Fill in the information to add this equipment to your inventory")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
        }
        .padding(.vertical, 20)
    }
    
    private var categorySelectionSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeaderView(title: "Category", icon: "list.bullet")
            
            Menu {
                ForEach(GearCategory.sorted(for: locale)) { category in
                    Button {
                        withAnimation(.easeInOut(duration: 0.3)) {
                            selectedCategory = category
                        }
                    } label: {
                        Label(category.localizedName, systemImage: category.icon)
                    }
                }
            } label: {
                HStack {
                    Image(systemName: selectedCategory.icon)
                        .foregroundStyle(categoryColor(for: selectedCategory))
                        .font(.title3)
                    
                    Text(selectedCategory.localizedName)
                        .fontWeight(.medium)
                    
                    Spacer()
                    
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding()
                .background(Color.platformSecondaryBackground)
                .cornerRadius(12)
            }
            .buttonStyle(.plain)
        }
        .cardStyle()
    }
    
    private func categoryColor(for category: GearCategory) -> Color {
        category.swiftUIColor
    }
    
    private var basicInfoSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionHeaderView(title: "Main Information", icon: "info.circle")
            
            VStack(spacing: 12) {
                // Name
                VStack(alignment: .leading, spacing: 6) {
                    Text("Equipment name")
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .foregroundStyle(.secondary)
                    
                    HStack {
                        Image(systemName: selectedCategory.icon)
                            .foregroundStyle(categoryColor(for: selectedCategory))
                            .font(.title3)
                            .frame(width: 30)
                        
                        TextField("Ex: My 5mm wetsuit", text: $name)
                            .platformTextInputAutocapitalization(.words)
                            .autocorrectionDisabled()
                            .textFieldStyle(.plain)
                        
                        if !name.isEmpty {
                            Button {
                                withAnimation {
                                    name = ""
                                }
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
                
                if !name.isEmpty {
                    HStack {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Text("Overview: \(trimmedName)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 4)
                    .transition(.scale.combined(with: .opacity))
                }

                GearAutocompleteField(
                    label: "Diver Name",
                    icon: "person.fill",
                    placeholder: "Diver Name (optional)",
                    text: $diverName,
                    suggestions: diverNameSuggestions
                )
            }
        }
        .cardStyle()
    }

    private var detailsSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionHeaderView(title: "Technical Details", icon: "doc.text")
            
            VStack(spacing: 12) {
                GearAutocompleteField(label: "Manufacturer", icon: "building.2", placeholder: "Ex: Shearwater", text: $manufacturerText, suggestions: manufacturerSuggestions, suggestionIcon: "building.2", useManufacturerIcon: true)

                GearAutocompleteField(label: "Model", icon: "tag", placeholder: "Ex: Perdix 2", text: $modelText, suggestions: modelSuggestions, suggestionIcon: "tag")

                FormFieldView(label: "Serial number", icon: "number", placeholder: "Ex: SN123456", text: $serialNumber)
                    .platformKeyboardType(.asciiCapable)
            }
        }
        .cardStyle()
    }
    
    private var purchaseSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionHeaderView(title: "Purchase Information", icon: "cart")
            
            VStack(spacing: 12) {
                // Purchase date
                VStack(alignment: .leading, spacing: 8) {
                    Label("Purchase date", systemImage: "calendar")
                        .font(.subheadline)
                        .fontWeight(.medium)
                    
                    DatePicker(
                        "",
                        selection: $datePurchased,
                        in: ...Date(),
                        displayedComponents: .date
                    )
                    .adaptiveDatePickerStyle()
                    .labelsHidden()
                    .padding()
                    .background(Color.platformSecondaryBackground)
                    .cornerRadius(10)
                }
                
                // Price and currency
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Price", systemImage: "dollarsign.circle")
                            .font(.subheadline)
                            .fontWeight(.medium)
                        
                        HStack {
                            TextField(0.0.editableString(decimals: 2), text: $purchasePrice)
                                .platformKeyboardType(.decimalPad)
                                .textFieldStyle(.plain)
                            if !purchasePrice.isEmpty {
                                Button {
                                    purchasePrice = ""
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
                    .frame(maxWidth: .infinity, alignment: .leading)
                    
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Currency")
                            .font(.subheadline)
                            .fontWeight(.medium)
                        
                        Menu {
                            ForEach(currencies, id: \.self) { curr in
                                Button(curr) {
                                    currency = curr
                                }
                            }
                        } label: {
                            HStack {
                                Text(LocalizedStringKey(currency))
                                Spacer()
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding()
                            .background(Color.platformSecondaryBackground)
                            .cornerRadius(10)
                            .frame(width: 100)
                        }
                        .buttonStyle(.plain)
                    }
                }
                
                // Store
                GearAutocompleteField(
                    label: "Purchased from",
                    icon: "storefront",
                    placeholder: "Store name",
                    text: $purchasedFrom,
                    suggestions: purchasedFromSuggestions,
                    suggestionIcon: "storefront.fill"
                )
            }
        }
        .cardStyle()
    }
    
    private var serviceSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionHeaderView(title: "Maintenance", icon: "wrench.and.screwdriver")
            
            VStack(spacing: 12) {
                // Toggle for next service
                Toggle(isOn: $showNextServiceDue) {
                    HStack {
                        Image(systemName: "calendar.badge.clock")
                            .foregroundStyle(.orange)
                        Text("Set a maintenance reminder")
                            .fontWeight(.medium)
                    }
                }
                .fullWidthSwitch(iOS: .switch)
                .padding()
                .background(Color.platformSecondaryBackground)
                .cornerRadius(10)
                
                if showNextServiceDue {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Planned date", systemImage: "calendar")
                            .font(.subheadline)
                            .fontWeight(.medium)
                        
                        DatePicker(
                            "",
                            selection: $nextServiceDue,
                            displayedComponents: .date
                        )
                        .adaptiveDatePickerStyle()
                        .labelsHidden()
                        .padding()
                        .background(Color.platformSecondaryBackground)
                        .cornerRadius(10)
                    }
                    .transition(.scale.combined(with: .opacity))
                }
                
            }
        }
        .cardStyle()
    }
    
    private var notesSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionHeaderView(title: "Notes & Weight", icon: "note.text")
            
            VStack(spacing: 12) {
                // Weight
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label("Associated weight", systemImage: "scalemass")
                            .font(.subheadline)
                            .fontWeight(.medium)
                        Spacer()
                        Group {
                            if weightContribution == 0 {
                                Text("None")
                            } else {
                                Text(verbatim: weightContribution.localizedString(decimals: 2) + " \(weightContributionUnit)")
                            }
                        }
                        .font(.title3)
                        .fontWeight(.bold)
                        .foregroundStyle(weightContribution > 0 ? .cyan : .secondary)
                    }
                    
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Weight")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            
                            TextField(0.0.editableString(decimals: 1), text: $weightContributionText)
                                .platformKeyboardType(.decimalPad)
                                .textFieldStyle(.plain)
                                .padding()
                                .background(Color.platformSecondaryBackground)
                                .cornerRadius(10)
                                .onChange(of: weightContributionText) {
                                    weightContribution = parseFlexibleDouble(weightContributionText) ?? 0.0
                                }
                        }
                        .frame(maxWidth: .infinity)
                        
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Unit")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            
                            Menu {
                                Button("kg") { weightContributionUnit = "kg" }
                                Button("lb") { weightContributionUnit = "lb" }
                            } label: {
                                HStack {
                                    Text(weightContributionUnit)
                                        .font(.body)
                                        .fontWeight(.medium)
                                    Spacer()
                                    Image(systemName: "chevron.up.chevron.down")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity)
                                .padding()
                                .background(Color.platformSecondaryBackground)
                                .cornerRadius(10)
                            }
                            .buttonStyle(.plain)
                        }
                        .frame(width: 80)
                    }
                    
                    if weightContribution > 0 {
                        Button {
                            withAnimation {
                                weightContribution = 0.0
                            }
                        } label: {
                            Label("Remove weight", systemImage: "xmark.circle")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding()
                .background(Color.platformSecondaryBackground)
                .cornerRadius(10)
                
                // Notes
                VStack(alignment: .leading, spacing: 8) {
                    Label("Personal notes", systemImage: "note.text")
                        .font(.subheadline)
                        .fontWeight(.medium)
                    
                    TextField("Add your notes about this equipment", text: $gearNotes, axis: .vertical)
                        .lineLimit(4...8)
                        .textFieldStyle(.plain)
                        .autocorrectionDisabled()
                        .padding()
                        .background(Color.platformSecondaryBackground)
                        .cornerRadius(10)
                }
            }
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
                    .font(.subheadline)
                    .fontWeight(.semibold)
                Text("The name must contain at least 2 characters")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            
            Spacer()
        }
        .padding()
        .background(Color.orange.opacity(0.1))
        .cornerRadius(12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.orange.opacity(0.3), lineWidth: 1)
        )
        .padding(.horizontal)
    }
    
    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button {
                dismiss()
            } label: {
                Text("Cancel")
            }
        }

        ToolbarItem(placement: .confirmationAction) {
            Button("Add") {
                saveGear()
            }
            .disabled(!isFormValid)
        }
    }
    
    // MARK: - Actions
    
    private func saveGear() {
        guard isFormValid else {
            validationMessage = "Please fill in all required fields correctly."
            showValidationError = true
            return
        }
        
        let priceValue = parseFlexibleDouble(purchasePrice)
        
        let newGear = Gear(
            name: trimmedName,
            category: selectedCategory.rawValue,
            manufacturer: manufacturerText.trimmingCharacters(in: .whitespaces).isEmpty ? nil : manufacturerText.trimmingCharacters(in: .whitespaces),
            model: modelText.trimmingCharacters(in: .whitespaces).isEmpty ? nil : modelText.trimmingCharacters(in: .whitespaces),
            serialNumber: serialNumber.trimmingCharacters(in: .whitespaces).isEmpty ? nil : serialNumber.trimmingCharacters(in: .whitespaces),
            datePurchased: datePurchased,
            purchasePrice: priceValue,
            currency: priceValue != nil ? currency : nil,
            purchasedFrom: purchasedFrom.trimmingCharacters(in: .whitespaces).isEmpty ? nil : purchasedFrom.trimmingCharacters(in: .whitespaces),
            weightContribution: weightContribution,
            weightContributionUnit: weightContributionUnit,
            diverName: diverName.trimmingCharacters(in: .whitespaces),
            nextServiceDue: showNextServiceDue ? nextServiceDue : nil,
            gearNotes: gearNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : gearNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        
        withAnimation {
            modelContext.insert(newGear)
            try? modelContext.save()
        }
        
        // Programmer une notification si une date d'entretien a été définie
        if showNextServiceDue && newGear.nextServiceDue != nil {
            newGear.scheduleMaintenanceReminder()
        }
        
        dismiss()
    }
}

// MARK: - Category Button

struct CategoryButton: View {
    let category: GearCategory
    let isSelected: Bool
    let action: () -> Void
    
    private var backgroundColor: Color {
        category.swiftUIColor.opacity(isSelected ? 0.25 : 0.08)
    }

    private var borderColor: Color {
        isSelected ? category.swiftUIColor : .clear
    }
    
    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: category.icon)
                    .font(.title2)
                    .foregroundStyle(isSelected ? borderColor : .secondary)
                
                Text(category.localizedName)
                    .font(.caption)
                    .fontWeight(isSelected ? .semibold : .regular)
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .padding(.horizontal, 8)
            .background(backgroundColor)
            .cornerRadius(12)
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(borderColor, lineWidth: isSelected ? 2 : 0)
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Preview

#Preview {
    AddGearView()
        .modelContainer(for: Gear.self, inMemory: true)
}

// MARK: - Helper Views

struct SectionHeaderView: View {
    let title: LocalizedStringKey
    let icon: String
    
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(.cyan)
            
            Text(title)
                .font(.headline)
                .fontWeight(.semibold)
        }
        .padding(.horizontal, 4)
    }
}

struct FormFieldView: View {
    let label: LocalizedStringKey
    let icon: String
    let placeholder: LocalizedStringKey
    @Binding var text: String
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(label, systemImage: icon)
                .font(.subheadline)
                .fontWeight(.medium)
            
            HStack {
                TextField(placeholder, text: $text)
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
                if !text.isEmpty {
                    Button {
                        text = ""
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
    }
}

// MARK: - Gear Autocomplete Field

struct GearAutocompleteField: View {
    let label: LocalizedStringKey
    let icon: String
    let placeholder: LocalizedStringKey
    @Binding var text: String
    let suggestions: [String]
    var suggestionIcon: String = "magnifyingglass"
    var useManufacturerIcon: Bool = false

    @State private var showSuggestions = false
    @FocusState private var isFocused: Bool
    /// Identifies this field for `keepsSuggestionsAboveKeyboard`.
    @State private var scrollID = UUID()

    private var filtered: [String] {
        guard !text.isEmpty else { return [] }
        let normalizedText = GearIconView.normalizedLookupKey(text)
        return Array(suggestions
            .filter {
                $0.localizedCaseInsensitiveContains(normalizedText) &&
                $0.caseInsensitiveCompare(normalizedText) != .orderedSame
            }
            .prefix(4))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(label, systemImage: icon)
                .font(.subheadline)
                .fontWeight(.medium)

            HStack {
                TextField(placeholder, text: $text)
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
                    .focused($isFocused)
                    .onChange(of: isFocused) {
                        if isFocused {
                            showSuggestions = true
                        } else {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                showSuggestions = false
                            }
                        }
                    }
                if !text.isEmpty {
                    Button {
                        text = ""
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

            if showSuggestions && !filtered.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(filtered, id: \.self) { suggestion in
                        Button {
                            text = suggestion
                            showSuggestions = false
                            isFocused = false
                        } label: {
                            HStack(spacing: 10) {
                                if useManufacturerIcon {
                                    GearIconView(manufacturer: suggestion, category: nil, size: 28, noMatchFallbackIcon: "building.2")
                                } else {
                                    Image(systemName: suggestionIcon)
                                        .foregroundStyle(.secondary)
                                        .font(.caption)
                                }
                                Text(suggestion)
                                    .foregroundStyle(.primary)
                                Spacer()
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            // The whole suggestion responds, not only its text (a plain Button
                            // only responds where something is drawn).
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if suggestion != filtered.last {
                            Divider()
                        }
                    }
                }
                .background(Color.platformSecondaryBackground)
                .cornerRadius(10)
            }
        }
        .revealsSuggestionsAboveKeyboard(id: scrollID, isFocused: isFocused,
                                         showsSuggestions: showSuggestions && !filtered.isEmpty, text: text)
    }
}

// MARK: - View Extension for Card Style

extension View {
    func cardStyle() -> some View {
        self
            .padding()
            .background(Color.platformTertiaryBackground)
            .cornerRadius(16)
            .shadow(color: Color.black.opacity(0.05), radius: 8, x: 0, y: 2)
    }
}
