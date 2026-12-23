import SwiftUI
import ImageIO
import Charts
import SwiftData
import PhotosUI
import UniformTypeIdentifiers

// MARK: - Overview Tab (chart + twin tank checkbox + stats + info), Equipment, Marine Life, Photos and Notes Tabs

extension DiveDetailView {

    private var minAbbreviation: String {
        NSLocalizedString("min", bundle: Bundle.forAppLanguage(), comment: "Abbreviation for minutes on chart time axis")
    }

    var menuTabContent: some View {
        VStack(spacing: 20) {
            depthProfileSection
            statsGrid
            diveInfoSection
            // A banner pointing to a tab hidden in Settings → Dive Profile → Dive Detail Tabs is
            // not shown.
            if !isEquipmentMovedBannerDismissed && prefs.isDiveTabShown(.equipment) {
                equipmentMovedBanner
                    .transition(.opacity)
            }
            if !isNotesMovedBannerDismissed && prefs.isDiveTabShown(.notes) {
                notesMovedBanner
                    .transition(.opacity)
            }
        }
        .task(id: dive.id) {
            profileSamplesLoaded = true
        }
    }

    // MARK: - View Components

    var defaultDepthChart: some View {
        Chart {
            ForEach(Array(defaultProfilePoints.enumerated()), id: \.offset) { _, point in
                AreaMark(
                    x: .value("Time", point.time),
                    y: .value("Depth", point.depth)
                )
                .foregroundStyle(
                    LinearGradient(
                        colors: [Color.cyan.opacity(0.3), Color.cyan.opacity(0.1)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

                LineMark(
                    x: .value("Time", point.time),
                    y: .value("Depth", point.depth)
                )
                .foregroundStyle(Color.cyan)
                .lineStyle(StrokeStyle(lineWidth: 2.5))
            }
        }
        .chartYScale(domain: .automatic(includesZero: true, reversed: true))
        .chartXScale(domain: 0...Double(dive.duration))
        .chartXAxis {
            AxisMarks(values: .automatic) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(.white.opacity(0.2))
                AxisValueLabel {
                    if let time = value.as(Double.self) {
                        Text(verbatim: Double(time).localizedString(decimals: 0) + " " + minAbbreviation)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(.white.opacity(0.2))
                AxisValueLabel {
                    if let depth = value.as(Double.self) {
                        Text(verbatim: Double(depth).localizedString(decimals: 0) + " " + prefs.depthUnit.symbol)
                            .font(.caption2)
                            .foregroundStyle(.cyan)
                    }
                }
            }
        }
        .frame(height: 250)
    }

    var depthProfileSection: some View {
        // The dive's number, site and date are in the header strip under the tab bar.
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(dive.shortFormattedDuration)
                            .font(.system(.caption2, design: .monospaced))
                            .fontWeight(.semibold)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.2))
                            .foregroundStyle(Color.readableGreen)
                            .clipShape(RoundedRectangle(cornerRadius: 4))

                        if !dive.surfaceInterval.isEmpty && dive.surfaceInterval != "0h 00m" {
                            Text(dive.displaySurfaceInterval)
                                .font(.system(.caption2, design: .monospaced))
                                .fontWeight(.semibold)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.orange.opacity(0.2))
                                .foregroundStyle(Color.readableOrange)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                        }
                    }
                    locationText
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                RatingStarsView(rating: dive.rating)
            }

            // Nouveau graphique unifié interactif (guarded until after first render to avoid blocking open)
            if profileSamplesLoaded && !dive.profileSamples.isEmpty {
                UnifiedDiveChartOptimized(dive: dive, chartHeightRule: detailChartHeightRule)
            }
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 20).fill(.ultraThinMaterial))
        .padding(.horizontal)
    }

    /// Why the Overview's RMV (or SAC) tile shows no value, when it cannot: a short reason for
    /// the value line ("— (CCR)") and the full sentence. Counts only the tanks RMV/SAC uses (not
    /// drysuit or CCR diluent/O₂). Asked only when the tile has no value; nil leaves a plain "—".
    private func rmvTileReason(isSAC: Bool) -> (short: String, full: String)? {
        let bundle = Bundle.forAppLanguage()
        if rmvExcludesEveryTank {
            let full = NSLocalizedString("Drysuit and CCR tanks are not included in RMV/SAC", bundle: bundle, value: "Drysuit and CCR tanks are not included in RMV/SAC", comment: "")
            // A rebreather's O₂ or diluent names the dive as CCR; else only drysuit bottles.
            let short = dive.tanks.contains { $0.isRebreatherSupply }
                ? NSLocalizedString("— (CCR)", bundle: bundle, value: "— (CCR)", comment: "Overview RMV/SAC tile value: no RMV/SAC because the dive's tanks are a rebreather's oxygen and diluent")
                : NSLocalizedString("— (drysuit)", bundle: bundle, value: "— (drysuit)", comment: "Overview RMV/SAC tile value: no RMV/SAC because the dive's only tank with data is a drysuit inflation bottle")
            return (short, full)
        }
        if dive.profileSamples.count < 2 && dive.tanks.filter({ !$0.isExcludedFromRMV }).count > 1 {
            let full = NSLocalizedString("Multi-tank RMV/SAC requires dive computer data", bundle: bundle, comment: "")
            let short = NSLocalizedString("— (computer data)", bundle: bundle, value: "— (computer data)", comment: "Overview RMV/SAC tile value: no RMV/SAC because a dive with several tanks needs the dive computer's profile")
            return (short, full)
        }
        if isSAC ? dive.combinedSACNeedsUsageTime : dive.combinedRMVNeedsUsageTime {
            let full = isSAC
                ? NSLocalizedString("Usage time required for multi-tank SAC", bundle: bundle, comment: "Shown when multiple tanks are present but usage time is missing, making combined SAC impossible to compute")
                : NSLocalizedString("Usage time required for multi-tank RMV", bundle: bundle, comment: "Shown when multiple non-sidemount tanks are present but usage time is missing, making combined RMV impossible to compute")
            let short = NSLocalizedString("— (usage time)", bundle: bundle, value: "— (usage time)", comment: "Overview RMV/SAC tile value: no RMV/SAC because the tanks' usage times are missing")
            return (short, full)
        }
        return nil
    }

    /// True when the dive has a drysuit or CCR diluent/O₂ tank and no other tank with the
    /// volume and pressures RMV/SAC need, so the RMV and SAC cards show "—" for that reason.
    private var rmvExcludesEveryTank: Bool {
        let tanks = dive.tanks
        return tanks.contains { $0.isExcludedFromRMV } && !tanks.contains {
            !$0.isExcludedFromRMV && ($0.volume ?? 0) > 0 && $0.startPressure != nil && $0.endPressure != nil
        }
    }

    // Vérifie si on a des données supplémentaires à afficher
    var hasAdditionalData: Bool {
        dive.profileSamples.contains { $0.temperature != nil || $0.tankPressure != nil || $0.ndl != nil }
    }

    // Légende du graphique
    var chartLegend: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Legend")
                .font(.caption)
                .fontWeight(.semibold)
                .foregroundStyle(.secondary)

            // Ascent rate indicators
            HStack(spacing: 16) {
                HStack(spacing: 4) {
                    Circle()
                        .fill(Color.cyan)
                        .frame(width: 8, height: 8)
                    Text("Depth")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.orange.opacity(0.4))
                        .frame(width: 16, height: 8)
                    Text("Fast Ascent (10-18 m/min)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.red.opacity(0.5))
                        .frame(width: 16, height: 8)
                    Text("Dangerous Ascent (≥18 m/min)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.top, 8)
    }

    var depthChart: some View {
        VStack(spacing: 0) {
            // Graphique de profondeur principal
            Chart {
                depthChartContent
            }
            .chartYScale(domain: .automatic(includesZero: true, reversed: true))
            .chartXScale(domain: 0...Double(dive.duration))
            .chartXAxis {
                AxisMarks(values: .automatic) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        .foregroundStyle(.white.opacity(0.2))
                    AxisValueLabel {
                        if let time = value.as(Double.self) {
                            Text(verbatim: Double(time).localizedString(decimals: 0) + " " + minAbbreviation)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        .foregroundStyle(.white.opacity(0.2))
                    AxisValueLabel {
                        if let depth = value.as(Double.self) {
                            Text(verbatim: Double(depth).localizedString(decimals: 0) + " " + prefs.depthUnit.symbol)
                                .font(.caption2)
                                .foregroundStyle(.cyan)
                        }
                    }
                }
            }
            .frame(height: 250)

            // Graphiques secondaires (Température, Pression, NDL)
            if hasAdditionalData {
                secondaryChartsView
            }
        }
    }

    // Vue pour les graphiques secondaires
    var secondaryChartsView: some View {
        VStack(spacing: 8) {
            Divider()
                .background(.primary.opacity(0.2))
                .padding(.vertical, 4)

            HStack(spacing: 12) {
                // Température
                if dive.profileSamples.contains(where: { $0.temperature != nil }) {
                    let tempPrefs = UserPreferences.shared.temperatureUnit
                    miniChartView(
                        title: "Temp",
                        values: dive.profileSamples.compactMap { $0.temperature.map { tempPrefs.convert($0, from: dive.storedTemperatureUnit) } },
                        color: .green,
                        unit: tempPrefs.symbol
                    )
                }

                // Pression
                if dive.profileSamples.contains(where: { $0.tankPressure != nil }) {
                    miniChartView(
                        title: "Press",
                        values: dive.profileSamples.compactMap { $0.tankPressure.map { dive.displayProfilePressure($0) } },
                        color: .red,
                        unit: prefs.pressureUnit.symbol
                    )
                }

                // NDL
                if dive.profileSamples.contains(where: { $0.ndl != nil && ($0.ndl ?? 0) < ndlSentinel }) {
                    miniChartView(
                        title: "NDL",
                        values: dive.profileSamples.compactMap { $0.ndl }.filter { $0 < ndlSentinel },
                        color: .yellow,
                        unit: minAbbreviation
                    )
                }
            }
            .frame(height: 60)
        }
    }

    // Mini graphique pour les données secondaires
    func miniChartView(title: String, values: [Double], color: Color, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Circle()
                    .fill(color)
                    .frame(width: 6, height: 6)
                Text(title)
                    .font(.caption2)
                    .fontWeight(.semibold)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 4) {
                if let min = values.min(), let max = values.max() {
                    Text(verbatim: "\(min.localizedString(decimals: 0))-\(max.localizedString(decimals: 0))")
                        .font(.caption)
                        .fontWeight(.bold)
                        .foregroundStyle(color)
                    Text(unit)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            // Mini sparkline
            GeometryReader { geometry in
                Path { path in
                    guard !values.isEmpty else { return }
                    let maxValue = values.max() ?? 1
                    let minValue = values.min() ?? 0
                    let range = maxValue - minValue

                    guard range > 0 else { return }

                    let step = geometry.size.width / CGFloat(values.count - 1)

                    for (index, value) in values.enumerated() {
                        let x = CGFloat(index) * step
                        let normalizedValue = (value - minValue) / range
                        let y = geometry.size.height * (1 - normalizedValue)

                        if index == 0 {
                            path.move(to: CGPoint(x: x, y: y))
                        } else {
                            path.addLine(to: CGPoint(x: x, y: y))
                        }
                    }
                }
                .stroke(color, lineWidth: 1.5)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(color.opacity(0.1))
        )
    }

    @ChartContentBuilder
    var depthChartContent: some ChartContent {
        if !dive.profileSamples.isEmpty {
            // AFFICHAGE DU PROFIL RÉEL (UDDF)

            // Indicateurs de vitesse de remontée (en arrière-plan)
            ascentRateIndicators

            // Main depth profile (in foreground)
            ForEach(dive.profileSamples) { sample in
                AreaMark(
                    x: .value("Time", sample.time),
                    y: .value("Depth", sample.depth)
                )
                .foregroundStyle(
                    LinearGradient(
                        colors: [Color.cyan.opacity(0.4), Color.cyan.opacity(0.1)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

                LineMark(
                    x: .value("Time", sample.time),
                    y: .value("Depth", sample.depth)
                )
                .foregroundStyle(Color.cyan)
                .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            }

        } else {
            // DEFAULT CURVE IF NO IMPORT
            ForEach(Array(defaultProfilePoints.enumerated()), id: \.offset) { _, point in
                AreaMark(
                    x: .value("Time", point.time),
                    y: .value("Depth", point.depth)
                )
                .foregroundStyle(
                    LinearGradient(
                        colors: [Color.cyan.opacity(0.3), Color.cyan.opacity(0.1)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

                LineMark(
                    x: .value("Time", point.time),
                    y: .value("Depth", point.depth)
                )
                .foregroundStyle(Color.cyan)
                .lineStyle(StrokeStyle(lineWidth: 2.5))
            }
        }
    }

    // Indicateurs de vitesse de remontée
    @ChartContentBuilder
    var ascentRateIndicators: some ChartContent {
        let samples = dive.profileSamples

        if samples.count >= 2 {
            ForEach(Array(samples.indices.dropFirst()), id: \.self) { i in
                let previous = samples[i - 1]
                let current = samples[i]

                // Calculer la vitesse de remontée (m/min)
                let timeDiff = current.time - previous.time
                let depthDiff = previous.depth - current.depth // Positif si on remonte

                if timeDiff > 0 {
                    let ascentRate = depthDiff / timeDiff // m/min

                    // Seulement si on remonte (ascentRate > 0)
                    if ascentRate > 9 {
                        let color: Color = ascentRate >= 18 ? .red : .orange
                        let opacityValue = ascentRate >= 18 ? 0.5 : 0.3

                        // Afficher une zone colorée pour cette portion
                        RectangleMark(
                            xStart: .value("Start", previous.time),
                            xEnd: .value("End", current.time),
                            yStart: .value("Top", 0),
                            yEnd: .value("Bottom", dive.displayMaxDepth)
                        )
                        .foregroundStyle(color.opacity(opacityValue))
                    }
                }
            }
        }
    }

    var defaultProfilePoints: [(time: Double, depth: Double)] {
        [
            (0, 0),
            (5, dive.displayMaxDepth * 0.7),
            (15, dive.displayMaxDepth),
            (30, dive.displayMaxDepth * 0.9),
            (40, 3),
            (45, 0)
        ]
    }

    /// The dive's photos in grid order: images still in the legacy `photosData` array first
    /// (they were added before), then `DivePhoto` records by capture time (or time added).
    var photoEntries: [DivePhotoEntry] {
        // Legacy ids follow the image content, not its position: after a deletion the next
        // photo moves into the same index and must not reuse the deleted one's id (the
        // preview reloads, and shares, only when the id changes). Identical images get
        // their occurrence number.
        var occurrences: [Int: Int] = [:]
        let legacy = (dive.photosData ?? []).enumerated().map { index, data in
            let key = data.photoTaskID
            let occurrence = occurrences[key, default: 0]
            occurrences[key] = occurrence + 1
            return DivePhotoEntry(id: "legacy-\(key)-\(occurrence)", source: .legacy(index))
        }
        let records = (dive.photos ?? []).sorted {
            ($0.captureDate ?? $0.createdAt, $0.createdAt) < ($1.captureDate ?? $1.createdAt, $1.createdAt)
        }
        return legacy + records.map { DivePhotoEntry(id: $0.id.uuidString, source: .photo($0)) }
    }

    /// Bytes shown in the photo grid: the thumbnail for a photo record (nil while it has not
    /// arrived from iCloud), the full image for a legacy photo (which has no thumbnail).
    func tileData(for entry: DivePhotoEntry) -> Data? {
        switch entry.source {
        case .photo(let photo):
            return photo.thumbnailBytes
        case .legacy(let index):
            guard let photos = dive.photosData, photos.indices.contains(index) else { return nil }
            return photos[index]
        }
    }

    /// Identity of a tile's image: the entry, whether its thumbnail has arrived (read from the
    /// link only), so a thumbnail synced after its photo is decoded when it lands, and the
    /// file's hash, so a photo replaced by a newer version (a re-import) is decoded again.
    func tileKey(for entry: DivePhotoEntry) -> String {
        switch entry.source {
        case .photo(let photo): return "\(entry.id)|\(photo.thumbnail != nil)|\(photo.contentHash?.hashValue ?? 0)"
        case .legacy: return entry.id
        }
    }

    /// Full image bytes for the preview (the thumbnail while an iCloud photo is still downloading).
    func fullImageData(for entry: DivePhotoEntry) -> Data {
        switch entry.source {
        case .photo(let photo):
            return photo.previewBytes ?? Data()
        case .legacy(let index):
            guard let photos = dive.photosData, photos.indices.contains(index) else { return Data() }
            return photos[index]
        }
    }

    var hasLegacyPhotos: Bool { !(dive.photosData?.isEmpty ?? true) }

    /// Photo grid columns: at least 2 (an iPhone), and more as the view widens (iPad, Mac),
    /// keeping tiles about 200 pt wide. Derived from the view width the dive screen already tracks
    /// (less the card's 16 pt padding inside and out), so the count is right on the first
    /// layout and in the swipe preview too. The count changes only at a threshold, although
    /// the card is redrawn as the width changes (e.g. during a macOS window resize).
    var photoGridColumns: [GridItem] {
        let gridWidth = max(0, viewWidth - 64)
        let count = max(2, Int((gridWidth + 12) / 212))
        return Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: count)
    }

    /// The species tagged on a photo, shown under its tile; nil for none (or a legacy photo,
    /// which cannot be tagged).
    func speciesCaption(for entry: DivePhotoEntry) -> String? {
        guard case .photo(let photo) = entry.source else { return nil }
        let names = (photo.species ?? []).map(\.displayName).sorted()
        return names.isEmpty ? nil : names.joined(separator: ", ")
    }

    /// Why a photo has no marker on the dive profile; nil when it has one.
    func profileNote(for entry: DivePhotoEntry) -> String? {
        switch entry.source {
        case .legacy:
            return NSLocalizedString("Stored in the previous format: convert the dive's photos to place it on the profile.", bundle: .forAppLanguage(), value: "Stored in the previous format: convert the dive's photos to place it on the profile.", comment: "Photo viewer note for a legacy photo, which has no capture time or profile position")
        case .photo(let photo):
            guard photo.profileOffset(in: dive) == nil else { return nil }
            guard let captured = photo.captureDate else {
                return NSLocalizedString("No capture time in the file: not shown on the profile.", bundle: .forAppLanguage(), value: "No capture time in the file: not shown on the profile.", comment: "Photo viewer note: the image file has no EXIF capture time")
            }
            // The camera's clock time, read with the photo's recorded offset when it has one.
            let date = captured.addingTimeInterval(photo.clockAdjustmentSeconds)
                .formatted(.dateTime.day().month().year().hour().minute().second().locale(locale)
                    .inTimeZone(WallClock.zone(offsetSeconds: photo.importUTCOffsetSeconds) ?? .autoupdatingCurrent))
            return String(format: NSLocalizedString("Taken on %@, outside this dive: not shown on the profile.", bundle: .forAppLanguage(), value: "Taken on %@, outside this dive: not shown on the profile.", comment: "Photo viewer note: the photo's capture time (date and time) is outside the dive"), date)
        }
    }

    /// An import or conversion is writing to this dive: started here, or on another screen
    /// (Settings → Convert, the batch import, another window).
    var isImportingPhotosForThisDive: Bool {
        importingPhotosDiveID == dive.persistentModelID || PhotoImporter.isBusy(dive.persistentModelID)
    }

    /// Legacy photos cannot be removed while a run (here or on another screen, e.g. Settings →
    /// Convert) writes to the dive: a conversion has already read them and would bring a
    /// removed one back as a record.
    var legacyPhotosLocked: Bool {
        importingPhotosDiveID != nil || PhotoImporter.isBusy(dive.persistentModelID)
    }

    var photosSection: some View {
        let entries = photoEntries
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Photos", systemImage: "photo")
                    .font(.headline)
                    .foregroundStyle(.pink)
                Spacer()
                if isImportingPhotosForThisDive {
                    if photoImportWaiting {
                        Text("Waiting for another photo task to finish…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(Text("Importing Photos"))
                }
                if !entries.isEmpty {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isEditingPhotos.toggle()
                        }
                    } label: {
                        // Header HStack spacing is 8 pt, so this grows only 4 pt (half the
                        // gap) toward the adjacent Add menu and 12 pt leading into the empty
                        // Spacer. Vertically: 16 pt of card padding above, 12 pt to the photo
                        // grid below. 40 × 44 pt.
                        TapTargetInset(top: 12, leading: 12, bottom: 12, trailing: 4) {
                            Image(systemName: "minus.circle")
                                .font(.title3)
                                .foregroundStyle(.pink)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Edit Photos"))
                }
                Menu {
                    Button {
                        showPhotosPicker = true
                    } label: {
                        Label("Apple Photos", systemImage: "photo.on.rectangle")
                    }
                    Button {
                        showFileImporter = true
                    } label: {
                        Label("Import from Files", systemImage: "folder")
                    }
                } label: {
                    // Mirror of the Edit toggle: 4 pt toward it (half the 8 pt gap),
                    // 12 pt trailing into the card's 16 pt padding. 40 × 44 pt.
                    TapTargetInset(top: 12, leading: 4, bottom: 12, trailing: 12) {
                        Image(systemName: "plus.circle")
                            .font(.title3)
                            .foregroundStyle(.pink)
                    }
                }
                .buttonStyle(.plain)
                .disabled(importingPhotosDiveID != nil || isImportingPhotosForThisDive)
                .accessibilityLabel(Text("Add Photo"))
            }

            if entries.isEmpty {
                Text("No photo.")
                    .font(.caption)
                    .foregroundStyle(.gray)
            } else {
                // A grid, not a row: a dive can hold many photos. Lazy, so only the visible
                // rows decode their thumbnails.
                LazyVGrid(columns: photoGridColumns, alignment: .leading, spacing: 12) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        // A photo whose thumbnail has not arrived from iCloud yet shows a
                        // placeholder tile (never its original, CLAUDE.md).
                        PhotoGridTile(
                            imageKey: tileKey(for: entry),
                            load: { tileData(for: entry) },
                            caption: speciesCaption(for: entry),
                            position: index + 1,
                            total: entries.count,
                            isEditing: isEditingPhotos,
                            canRemove: !(entry.isLegacy && legacyPhotosLocked),
                            onOpen: { selectedPhotoForPreview = IdentifiablePhotoData(index: index) },
                            onToggleEditing: {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    isEditingPhotos.toggle()
                                }
                            },
                            onRemove: {
                                photoIDToDelete = entry.id
                                showDeletePhotoAlert = true
                            }
                        )
                    }
                }
                // Room for the remove badges, which stick out above the first row.
                .padding(.top, 6)
            }
            if hasLegacyPhotos {
                legacyPhotosNotice
            }
            Text("BlueDive is not a photo album — keep photos to the most relevant shots. Large collections may slow down iCloud sync.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding()
        .detailCardBackground()
        .padding(.horizontal)
        #if os(iOS)
        .onTapGesture {
            if isEditingPhotos {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isEditingPhotos = false
                }
            }
        }
        #endif
        .alert("Remove Photo", isPresented: $showDeletePhotoAlert, presenting: photoIDToDelete) { photoID in
            Button("Remove", role: .destructive) {
                withAnimation {
                    deletePhoto(id: photoID)
                }
                if photoEntries.isEmpty {
                    isEditingPhotos = false
                }
            }
            Button("Cancel", role: .cancel) { photoIDToDelete = nil }
        } message: { _ in
            Text("Remove this photo from the dive?")
        }
        .sheet(item: $selectedPhotoForPreview) { item in
            let entries = photoEntries
            PhotoPreviewSheet(
                photoIDs: entries.map(\.id),
                photoData: { index in entries.indices.contains(index) ? fullImageData(for: entries[index]) : Data() },
                initialIndex: item.index,
                photoNote: { index in entries.indices.contains(index) ? profileNote(for: entries[index]) : nil },
                photoRecord: { index in
                    guard entries.indices.contains(index), case .photo(let photo) = entries[index].source else { return nil }
                    return photo
                },
                canDelete: { index in
                    entries.indices.contains(index) && !(entries[index].isLegacy && legacyPhotosLocked)
                },
                hasOriginal: { index in
                    guard entries.indices.contains(index), case .photo(let photo) = entries[index].source else { return true }
                    return photo.original != nil
                },
                onDelete: { photoID in
                    deletePhoto(id: photoID)
                    if photoEntries.isEmpty {
                        isEditingPhotos = false
                    }
                }
            )
            .standardSheetPresentation()
        }
        // No selection limit; `.current` keeps the original file (no HEIC → JPEG transcoding).
        .photosPicker(isPresented: $showPhotosPicker, selection: $selectedPhotos, matching: .images, preferredItemEncoding: .current)
        .onChange(of: selectedPhotos) {
            Task {
                await loadPhotos()
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.image],
            allowsMultipleSelection: true
        ) { result in
            Task {
                await importPhotosFromFiles(result: result)
            }
        }
        .alert("Convert Photos", isPresented: $showConvertLegacyPhotosAlert) {
            Button("Convert") {
                Task { await convertLegacyPhotos() }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Each photo is stored as its own record, with a thumbnail and the capture time read from the image. The images themselves are not changed. Photos taken during the dive appear on the dive profile.")
        }
    }

    /// The photo import's results and questions. Attached to the always-shown tab bar rather
    /// than the Photos card, so an import that finishes (or asks) while another tab is open
    /// still presents them.
    func photoImportDialogs(_ content: some View) -> some View {
        content
            .alert("Photo Import Failed", isPresented: $showFileImportError) {
                Button("OK", role: .cancel) { }
            } message: {
                Text("The selected photos could not be imported.")
            }
            .alert("Photos Imported", isPresented: Binding(
                get: { photoImportResult != nil },
                set: { if !$0 { photoImportResult = nil } }
            ), presenting: photoImportResult) { _ in
                Button("OK", role: .cancel) { }
            } message: { result in
                Text(verbatim: ([
                    String(format: NSLocalizedString("Imported: %@", bundle: .forAppLanguage(), value: "Imported: %@", comment: "Photo import summary line: photos added"), Double(result.imported).localizedString(decimals: 0))
                ] + (result.updated > 0 ? [
                    String(format: NSLocalizedString("Updated: %@", bundle: .forAppLanguage(), value: "Updated: %@", comment: "Photo import summary line: stored photos replaced by a newer version of the same shot, or given a new camera clock correction"), Double(result.updated).localizedString(decimals: 0))
                ] : []) + (result.moved > 0 ? [
                    String(format: NSLocalizedString("Moved from another dive: %@", bundle: .forAppLanguage(), value: "Moved from another dive: %@", comment: "Photo import summary line: stored photos moved to this dive by an Update"), Double(result.moved).localizedString(decimals: 0))
                ] : []) + [
                    String(format: NSLocalizedString("Already in BlueDive: %@", bundle: .forAppLanguage(), value: "Already in BlueDive: %@", comment: "Photo import summary line: files skipped because the same photo is already in BlueDive"), Double(result.duplicates).localizedString(decimals: 0))
                ] + (result.olderSkipped > 0 ? [
                    String(format: NSLocalizedString("Older versions: %@", bundle: .forAppLanguage(), value: "Older versions: %@", comment: "Photo import summary line (short, to fit a macOS alert): files skipped because BlueDive already has a newer version of the same shot"), Double(result.olderSkipped).localizedString(decimals: 0))
                ] : []) + (result.skippedByUser > 0 ? [
                    String(format: NSLocalizedString("Skipped: %@", bundle: .forAppLanguage(), value: "Skipped: %@", comment: "Photo import summary line: files the user chose to skip"), Double(result.skippedByUser).localizedString(decimals: 0))
                ] : []) + [
                    String(format: NSLocalizedString("Could not be read: %@", bundle: .forAppLanguage(), value: "Could not be read: %@", comment: "Photo import summary line: files that are not readable images"), Double(result.unreadable).localizedString(decimals: 0))
                ] + (result.failedToSave > 0 ? [
                    String(format: NSLocalizedString("Could not be saved: %@", bundle: .forAppLanguage(), value: "Could not be saved: %@", comment: "Photo import summary line: photos lost because saving to the database failed"), Double(result.failedToSave).localizedString(decimals: 0))
                ] : []) + (result.legacyNotTrimmed ? [
                    NSLocalizedString("The converted photos could not be removed from the previous format. Convert again to finish.", bundle: .forAppLanguage(), value: "The converted photos could not be removed from the previous format. Convert again to finish.", comment: "Photo conversion summary line: the records were saved but the old copies are still there")
                ] : [])).joined(separator: "\n"))
            }
            .sheet(isPresented: Binding(
                get: { !reimportQuestions.isEmpty },
                set: { shown in
                    // Closed without an answer (not by its buttons): every file is left out, so
                    // the import finishes and the dive is not left busy.
                    if !shown, reimportFirstPass != nil {
                        startAnsweringReimportQuestions(reimportQuestions.map { ($0, .skip) })
                    }
                    if !shown { reimportQuestions = [] }
                }
            ), onDismiss: {
                // The summary or species review, once the sheet has fully closed: presenting one
                // while it is still closing can be dropped.
                photoImportSession.decisionSheetOpen = false
                if let pending = photoImportSession.pendingSummary {
                    photoImportSession.pendingSummary = nil
                    finishPhotoImport(pending.result, diveID: pending.diveID)
                }
            }) {
                PhotoReimportSheet(questions: reimportQuestions) { answers in
                    startAnsweringReimportQuestions(answers)
                }
                .standardSheetPresentation()
            }
            .sheet(isPresented: Binding(
                get: { !speciesProposals.isEmpty },
                set: { if !$0 { speciesProposals = [] } }
            ), onDismiss: {
                // The import's problems, once the species review is closed.
                if let pending = pendingPhotoImportResult {
                    pendingPhotoImportResult = nil
                    photoImportResult = pending
                }
            }) {
                SpeciesPhotoReviewSheet(proposals: speciesProposals, afterImport: true)
                    .standardSheetPresentation()
            }
    }

    /// Shown while the dive still has photos in the legacy storage format.
    private var legacyPhotosNotice: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("Some photos use the previous storage format. Convert them to show their capture time and place them on the dive profile.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button("Convert") {
                showConvertLegacyPhotosAlert = true
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.pink)
            .borderlessButton()
            .disabled(importingPhotosDiveID != nil || isImportingPhotosForThisDive)
        }
    }

    @MainActor
    func loadPhotos() async {
        guard !selectedPhotos.isEmpty else { return }
        let items = selectedPhotos
        selectedPhotos.removeAll()
        await runPhotoImport(items.map { .pickerItem($0) })
    }

    @MainActor
    func importPhotosFromFiles(result: Result<[URL], Error>) async {
        guard case .success(let urls) = result else {
            showFileImportError = true
            return
        }
        await runPhotoImport(urls.map { .file($0) })
    }

    /// Imports into the dive shown when the import started, even if the user moves to
    /// another dive meanwhile. Files that may already be in BlueDive are asked about first.
    @MainActor
    func runPhotoImport(_ sources: [PhotoImporter.Source]) async {
        guard !sources.isEmpty, importingPhotosDiveID == nil else { return }
        let diveID = dive.persistentModelID
        let container = modelContext.container
        // Taken now, while the view is on screen: the import may end after it is gone.
        let session = photoImportSession
        importingPhotosDiveID = diveID
        let result = await PhotoImporter.importPhotos(sources, toDiveWith: diveID, container: container,
                                                      onWaiting: { photoImportWaiting = $0 })
        commitPhotoChange(diveID: diveID)
        guard result.questions.isEmpty else {
            guard session.isShown else {
                // The dive screen was left during the import: nobody can answer, so the files
                // get their default answer (Keep both, or Skip for a copy of a file already in
                // BlueDive): nothing replaced, moved or lost.
                _ = await PhotoImporter.answer(result.questions.map { ($0, $0.defaultChoice) }, container: container)
                commitPhotoChange(diveID: diveID)
                importingPhotosDiveID = nil
                return
            }
            // Kept busy until the questions are answered (Keep both and Update still import).
            session.decisionSheetOpen = true
            reimportFirstPass = result
            reimportDiveID = diveID
            reimportQuestions = result.questions
            return
        }
        importingPhotosDiveID = nil
        finishPhotoImport(result, diveID: diveID)
    }

    /// Takes the pending questions' state at once (so a second call, e.g. the sheet's
    /// dismissal after its button, does nothing), then carries out the answers and reports the
    /// whole import.
    @MainActor
    func startAnsweringReimportQuestions(_ answers: [(question: PhotoImporter.ReimportQuestion, choice: PhotoImporter.ReimportChoice)]) {
        guard let firstPass = reimportFirstPass, let diveID = reimportDiveID else { return }
        reimportFirstPass = nil
        reimportDiveID = nil
        let session = photoImportSession
        Task {
            let result = await PhotoImporter.answer(answers, container: modelContext.container,
                                                    onWaiting: { photoImportWaiting = $0 })
            importingPhotosDiveID = nil
            var summary = firstPass
            summary.add(result)
            commitPhotoChange(diveID: diveID)
            // The dives photos were moved from (Update on another dive's photo).
            for movedFrom in Set(result.movedFromDiveIDs) { commitPhotoChange(diveID: movedFrom) }
            if session.decisionSheetOpen {
                // Shown by the sheet's onDismiss.
                session.pendingSummary = (summary, diveID)
            } else {
                finishPhotoImport(summary, diveID: diveID)
            }
        }
    }

    /// Offers the species named in the imported and updated photos, and reports problems.
    @MainActor
    func finishPhotoImport(_ result: PhotoImporter.Result, diveID: PersistentIdentifier) {
        // Species named in the photos' captions or keywords: offered for confirmation.
        let catalogue = (try? modelContext.fetch(FetchDescriptor<Species>())) ?? []
        let proposals = SpeciesPhotoMatcher.proposals(
            for: SpeciesPhotoMatcher.photos(withIDs: result.importedPhotoIDs + result.updatedPhotoIDs, in: modelContext),
            catalogue: catalogue)
        // Reported only while the same dive is shown.
        guard dive.persistentModelID == diveID else { return }
        let handled = result.imported + result.duplicates + result.updated + result.moved + result.olderSkipped + result.skippedByUser
        let hasProblems = result.duplicates > 0 || result.unreadable > 0 || result.failedToSave > 0
            || result.updated > 0 || result.moved > 0 || result.olderSkipped > 0 || result.skippedByUser > 0
        if handled == 0 {
            showFileImportError = true
        } else if !proposals.isEmpty {
            speciesProposals = proposals
            if hasProblems { pendingPhotoImportResult = result }
        } else if hasProblems {
            photoImportResult = result
        }
    }

    @MainActor
    func convertLegacyPhotos() async {
        guard importingPhotosDiveID == nil else { return }
        let diveID = dive.persistentModelID
        importingPhotosDiveID = diveID
        let result = await PhotoImporter.convertLegacyPhotos(ofDiveWith: diveID, container: modelContext.container)
        importingPhotosDiveID = nil
        commitPhotoChange(diveID: diveID)
        if let result, result.unreadable > 0 || result.failedToSave > 0 || result.legacyNotTrimmed,
           dive.persistentModelID == diveID {
            photoImportResult = result
        }
    }

    /// Refreshes the dive list's photo badge for the dive the import wrote to, unless that
    /// dive was deleted while the import ran.
    @MainActor
    private func commitPhotoChange(diveID: PersistentIdentifier) {
        if let target = PhotoImporter.fetchDive(diveID, in: modelContext) {
            store.commit(target, affects: .rowBadges)
        }
    }

    @MainActor
    func deletePhoto(id: String) {
        guard let entry = photoEntries.first(where: { $0.id == id }) else { return }
        switch entry.source {
        case .photo(let photo):
            modelContext.delete(photo)
        case .legacy(let legacyIndex):
            // A conversion running in the background has already read the legacy array and
            // would bring the deleted photo back as a record.
            guard !legacyPhotosLocked, dive.photosData?.indices.contains(legacyIndex) == true else { return }
            dive.photosData?.remove(at: legacyIndex)
        }
        try? modelContext.save()
        store.commit(dive, affects: .rowBadges)
    }

    @MainActor
    func removeFishFromDive(_ fish: MarineSight) {
        modelContext.delete(fish)
        try? modelContext.save()
        store.commit(dive, affects: .rowBadges)
        // Exit edit mode if no marine life left
        if (dive.seenFish ?? []).isEmpty {
            isEditingMarineLife = false
        }
    }

    /// The Equipment tab: one card in the dive page's style (as Site Details, Conditions and
    /// Gas), not a copy of the main Equipment list — the gear used on this dive, by collapsible
    /// category in category order, as compact rows (one column on iPhone, more as the window
    /// widens), and the weight of that gear. View only: gear is added and removed in the Edit
    /// Equipment sheet (the Edit button); a row opens the gear's service sheet.
    var equipmentSection: some View {
        let gear = dive.usedGear ?? []
        return VStack(alignment: .leading, spacing: 12) {
            Label("Equipment Used", systemImage: "wrench.and.screwdriver")
                .font(.headline)
                .foregroundStyle(DiveTab.equipment.color)

            if gear.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)

                    Text("No Equipment Recorded")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            } else {
                if let weight = gearWeightText(gear) {
                    HStack {
                        Label("Gear Weight", systemImage: "scalemass")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(verbatim: weight)
                            .fontWeight(.semibold)
                    }
                    .font(.subheadline)
                    .accessibilityElement(children: .combine)
                }

                ForEach(gearCategorySections(gear, locale: locale), id: \.key) { section in
                    gearCategory(key: section.key, items: section.items)
                }
            }
        }
        .padding()
        .detailCardBackground()
        .padding(.horizontal)
    }

    /// One category of the Equipment card: its subheading, with a chevron that collapses it,
    /// above its rows.
    private func gearCategory(key: String, items: [Gear]) -> some View {
        let isExpanded = !collapsedGearSections.contains(key)
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    if isExpanded {
                        collapsedGearSections.insert(key)
                    } else {
                        collapsedGearSections.remove(key)
                    }
                }
            } label: {
                HStack {
                    GearCategorySectionTitle(key: key, showsIcon: true)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .accessibilityHidden(true)
                }
                // The whole subheading toggles, not only its text.
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)
            .accessibilityValue(isExpanded ? Text("Expanded") : Text("Collapsed"))

            if isExpanded {
                LazyVGrid(columns: gearRowColumns, alignment: .leading, spacing: 8) {
                    // By record, not by `Gear.id`: two gear items can share an id.
                    ForEach(items, id: \.persistentModelID) { item in
                        Button {
                            selectedGearForDetail = item
                        } label: {
                            DiveGearRow(gear: item)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .transition(.opacity)
            }
        }
    }

    /// Columns of the Equipment card's rows: at least 350 pt each, so one on iPhone and more as
    /// the window widens, with no maximum (as `photoGridColumns`), from the width the dive
    /// screen tracks (less the card's 16 pt padding inside and out).
    private var gearRowColumns: [GridItem] {
        let gridWidth = max(0, viewWidth - 64)
        let count = max(1, Int((gridWidth + 8) / 358))
        return Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: count)
    }

    /// The summed weight of the gear on the dive, each item converted from its own stored unit to
    /// the display unit (a sum of stored values, nothing estimated); nil when none has a weight.
    private func gearWeightText(_ gear: [Gear]) -> String? {
        let unit = prefs.weightUnit
        let weighted = gear.filter { $0.weightContribution > 0 }
        guard !weighted.isEmpty else { return nil }
        let total = weighted.reduce(0.0) { sum, item in
            sum + unit.convert(item.weightContribution,
                               from: WeightUnit.from(importFormat: item.weightContributionUnit ?? unit.symbol))
        }
        return unit.formatted(total, from: unit)
    }

    var marineSightingsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Marine Life Seen", systemImage: "fish")
                    .font(.headline)
                    .foregroundStyle(.orange)
                Spacer()
                if !(dive.seenFish ?? []).isEmpty {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isEditingMarineLife.toggle()
                        }
                    } label: {
                        // Header HStack spacing is 8 pt: 4 pt (half the gap) toward the Add
                        // button, 12 pt leading into the empty Spacer. 40 × 44 pt.
                        TapTargetInset(top: 12, leading: 12, bottom: 12, trailing: 4) {
                            Image(systemName: "minus.circle")
                                .font(.title3)
                                .foregroundStyle(.orange)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Edit Marine Life"))
                }
                Button(action: { showAddFish = true }) {
                    // Mirror of the Edit toggle: 4 pt toward it, 12 pt trailing into the
                    // card's 16 pt padding. 40 × 44 pt.
                    TapTargetInset(top: 12, leading: 4, bottom: 12, trailing: 12) {
                        Image(systemName: "plus.circle")
                            .font(.title3)
                            .foregroundStyle(.orange)
                    }
                }
                .accessibilityLabel(Text("Add Marine Life"))
                .borderlessButton()
            }

            if (dive.seenFish ?? []).isEmpty {
                Text("No marine life saved.")
                    .font(.caption)
                    .foregroundStyle(.gray)
            } else {
                fishGrid
            }
        }
        .padding()
        .detailCardBackground()
        .padding(.horizontal)
        #if os(iOS)
        .onTapGesture {
            if isEditingMarineLife {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isEditingMarineLife = false
                }
            }
        }
        #endif
        .alert("Remove Marine Life", isPresented: $showDeleteFishAlert, presenting: fishToDelete) { fish in
            Button("Remove", role: .destructive) {
                removeFishFromDive(fish)
            }
            Button("Cancel", role: .cancel) { }
        } message: { fish in
            Text("Remove \(fish.displayName) from this dive?")
        }
    }

    var fishGrid: some View {
        // A grid of photo-style tiles, with the Photos tab's columns: a dive can list many
        // critters. Lazy, so only the visible tiles load their species image.
        LazyVGrid(columns: photoGridColumns, alignment: .leading, spacing: 12) {
            ForEach(dive.seenFish ?? []) { fish in
                let species = openableSpecies(of: fish)
                SightingGridTile(
                    fish: fish,
                    species: species,
                    isEditing: isEditingMarineLife,
                    onOpen: {
                        // A linked sighting opens its species page (nothing in edit mode, where
                        // only its remove badge acts; its quantity has its own menu). Only a
                        // sighting not in the catalogue opens the sighting editor. Not in the
                        // swipe preview.
                        guard !isSlidePreview else { return }
                        if let species {
                            if !isEditingMarineLife { shownSpecies = species }
                        } else {
                            fishToEdit = fish
                        }
                    },
                    onToggleEditing: {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isEditingMarineLife.toggle()
                        }
                    },
                    onRemove: {
                        fishToDelete = fish
                        showDeleteFishAlert = true
                    },
                    onSetQuantity: { setQuantity($0, of: fish) }
                )
            }
        }
        // Room for the remove badges, which stick out above the first row.
        .padding(.top, 6)
    }

    /// Changes a sighting's quantity from its tile (`MarineSight.setQuantity`: an exact count
    /// stays when its range is chosen again).
    func setQuantity(_ quantity: SightingQuantity, of fish: MarineSight) {
        guard !isSlidePreview, fish.setQuantity(quantity) else { return }
        try? modelContext.save()
        store.commit(dive, affects: .rowBadges)
    }

    /// The catalogue species a sighting opens, unless it is not linked or its species was
    /// deleted on another device and not merged yet (its attributes cannot be read).
    func openableSpecies(of fish: MarineSight) -> Species? {
        guard let species = fish.species, !species.isDeleted, species.modelContext != nil else { return nil }
        return species
    }

    /// Dive numbers for the pages pushed from a species page (as Marine Life builds them).
    /// Read only while a species page is shown.
    var speciesPageNumberMap: [PersistentIdentifier: Int] {
        let total = store.dives.count
        return Dictionary(store.dives.enumerated().map { ($0.element.persistentModelID, total - $0.offset) },
                          uniquingKeysWith: { first, _ in first })
    }

    // MARK: - All-Tanks Summary Helpers

    /// Gas mix summary for all tanks, e.g. "Air / Nitrox 32%"
    var allTanksGasMixSummary: String {
        guard !dive.tanks.isEmpty else { return NSLocalizedString("Air", bundle: .forAppLanguage(), comment: "Air gas type label") }
        let tanks = overviewTanks
        guard !tanks.isEmpty else { return "—" }
        let labels = tanks.map { $0.gasDisplayName() }
        return labels.joined(separator: " / ")
    }

    /// The tanks the Overview's gas and pressure tiles list, in the same order so the three
    /// tiles line up: every tank but a drysuit inflation bottle, whose gas is not breathed.
    private var overviewTanks: [TankData] {
        dive.tanks.filter { !$0.isDrysuit }
    }

    /// Start pressure summary for all tanks, e.g. "200 bar / 180 bar"
    func allTanksStartPressureSummary(symbol: String) -> String {
        let tanks = overviewTanks
        guard !tanks.isEmpty else { return "—" }
        let values = tanks.map { tank -> String in
            guard let sp = tank.startPressure else { return "—" }
            return dive.displayPressure(sp).localizedString(decimals: 0) + " \(symbol)"
        }
        return values.joined(separator: " / ")
    }

    /// End pressure summary for all tanks, e.g. "50 bar / 80 bar"
    func allTanksEndPressureSummary(symbol: String) -> String {
        let tanks = overviewTanks
        guard !tanks.isEmpty else { return "—" }
        let values = tanks.map { tank -> String in
            guard let ep = tank.endPressure else { return "—" }
            return dive.displayPressure(ep).localizedString(decimals: 0) + " \(symbol)"
        }
        return values.joined(separator: " / ")
    }

    var statsGrid: some View {
        let depthMax     = dive.displayMaxDepth
        let depthAvg     = dive.displayAverageDepth
        let depthSymbol  = prefs.depthUnit.symbol
        let pressSymbol  = prefs.pressureUnit.symbol
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 160, maximum: 260))], spacing: 10) {
            DetailCard(
                title: "COMPUTER",
                value: dive.computerName.isEmpty ? "—" : dive.computerName,
                icon: "cpu",
                color: .blue
            )

            DetailCard(
                title: "SERIAL",
                value: dive.displayComputerSerial() ?? "—",
                icon: "barcode",
                color: .cyan
            )

            DetailCard(
                title: "MAX",
                value: depthMax,
                specifier: "%.1f",
                unit: depthSymbol,
                icon: "arrow.down.circle",
                color: .blue
            )

            DetailCard(
                title: "AVERAGE",
                value: depthAvg,
                specifier: "%.1f",
                unit: depthSymbol,
                icon: "waveform.path.ecg",
                color: .cyan
            )

            // The dive time (computer or file): with its seconds when known, else the minutes
            // shown in the dive list. Never the profile's length (Profile Time, below).
            DetailCard(
                title: "DURATION",
                value: dive.formattedDuration,
                icon: "clock",
                color: .green
            )

            // Length of the recorded profile, which can run past the dive time when the
            // computer keeps logging at the surface.
            if dive.hasProfileTime {
                DetailCard(
                    title: "PROFILE TIME",
                    value: dive.formattedProfileTime,
                    icon: "clock.arrow.circlepath",
                    color: .green
                )
            }

            // Heart rate the dive computer reported (a heart rate belt): the average of its
            // readings, then the lowest and highest, on one line so the card keeps the grid's
            // height. Only for dives that have one.
            if let heartRate = Dive.heartRateSummary(of: dive.profileSamples) {
                DetailCard(
                    title: "HEART RATE",
                    value: String(format: NSLocalizedString("%@ bpm (%@–%@)", bundle: Bundle.forAppLanguage(), value: "%@ bpm (%@–%@)", comment: "Overview stats tile and PDF Dive Information value: the average heart rate the dive computer reported, in beats per minute, then the lowest and highest readings in parentheses, e.g. '108 bpm (90–127)'"),
                                  heartRate.average.localizedString(decimals: 0),
                                  heartRate.minimum.localizedString(decimals: 0),
                                  heartRate.maximum.localizedString(decimals: 0)),
                    icon: "heart.fill",
                    color: .pink
                )
            }

            DetailCard(
                title: "REPETITIVE",
                localizedValue: dive.isRepetitiveDive ? "Yes" : "No",
                icon: "arrow.triangle.2.circlepath",
                color: dive.isRepetitiveDive ? .orange : .gray
            )

            // When RMV/SAC cannot be shown, a short reason on the value line keeps the tile at
            // the grid's height; the full sentence is its VoiceOver hint and Mac tooltip.
            let rmvValue = dive.formattedCombinedRMV
            let rmvReason = rmvValue == "—" ? rmvTileReason(isSAC: false) : nil
            DetailCard(
                title: "RMV",
                value: rmvReason?.short ?? rmvValue,
                hint: rmvReason?.full,
                icon: "lungs",
                color: .pink
            )

            let sacValue = dive.formattedCombinedSAC
            let sacReason = sacValue == "—" ? rmvTileReason(isSAC: true) : nil
            DetailCard(
                title: "SAC",
                value: sacReason?.short ?? sacValue,
                hint: sacReason?.full,
                icon: "gauge.with.dots.needle.bottom.50percent",
                color: .mint
            )

            DetailCard(
                title: "MIN TEMP",
                value: dive.minTemperature.map { UserPreferences.shared.temperatureUnit.formatted($0, from: dive.storedTemperatureUnit) } ?? "—",
                icon: "thermometer.low",
                color: .orange
            )

            DetailCard(
                title: "GAS MIX",
                value: allTanksGasMixSummary,
                icon: "bubbles.and.sparkles",
                color: .purple
            )

            DetailCard(
                title: "START PRESS.",
                value: allTanksStartPressureSummary(symbol: pressSymbol),
                icon: "gauge.with.needle",
                color: .red
            )

            DetailCard(
                title: "END PRESS.",
                value: allTanksEndPressureSummary(symbol: pressSymbol),
                icon: "gauge.with.dots.needle.bottom.50percent",
                color: .red
            )

            DetailCard(
                title: "WEIGHT",
                value: dive.weights.map { UserPreferences.shared.weightUnit.formatted($0, from: dive.storedWeightUnit) } ?? "—",
                icon: "scalemass",
                color: .gray
            )
        }
        .padding(.horizontal)
    }

    // MARK: - Dive Info Section (Diver, Buddies, Type)

    var diveInfoSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Dive Information")
                .font(.headline)
                .foregroundStyle(.primary)

            if usesTwoColumnCards {
                // A wide window (`usesTwoColumnCards`) fits two columns of five rows. A Grid keeps
                // each pair of rows aligned, while each column draws its own dividers and a
                // vertical line separates the two columns.
                Grid(alignment: .leading, horizontalSpacing: 48, verticalSpacing: 16) {
                    GridRow {
                        diveInfoNumberRow.detailGridCell(column: 0, row: 0)
                        diveInfoGuideRow.detailGridCell(column: 1, row: 0)
                    }
                    GridRow {
                        detailColumnDivider
                        detailColumnDivider
                    }
                    GridRow {
                        diveInfoDiverRow.detailGridCell(column: 0, row: 1)
                        diveInfoCaptainRow.detailGridCell(column: 1, row: 1)
                    }
                    GridRow {
                        detailColumnDivider
                        detailColumnDivider
                    }
                    GridRow {
                        diveInfoBuddiesRow.detailGridCell(column: 0, row: 2)
                        diveInfoBoatRow.detailGridCell(column: 1, row: 2)
                    }
                    GridRow {
                        detailColumnDivider
                        detailColumnDivider
                    }
                    GridRow {
                        diveInfoTypeRow.detailGridCell(column: 0, row: 3)
                        diveInfoTagsRow.detailGridCell(column: 1, row: 3)
                    }
                    GridRow {
                        detailColumnDivider
                        detailColumnDivider
                    }
                    GridRow {
                        diveInfoCenterRow.detailGridCell(column: 0, row: 4)
                        diveInfoEntryTypeRow.detailGridCell(column: 1, row: 4)
                    }
                }
                .overlay {
                    Rectangle()
                        .fill(Color.primary.opacity(0.2))
                        .frame(width: 1)
                }
                .accessibilityElement(children: .contain)
            } else {
                diveInfoNumberRow

                Divider()
                    .background(.primary.opacity(0.2))

                diveInfoDiverRow

                Divider()
                    .background(.primary.opacity(0.2))

                diveInfoBuddiesRow

                Divider()
                    .background(.primary.opacity(0.2))

                diveInfoTypeRow

                Divider()
                    .background(.primary.opacity(0.2))

                diveInfoCenterRow

                Divider()
                    .background(.primary.opacity(0.2))

                diveInfoGuideRow

                Divider()
                    .background(.primary.opacity(0.2))

                diveInfoCaptainRow

                Divider()
                    .background(.primary.opacity(0.2))

                diveInfoBoatRow

                Divider()
                    .background(.primary.opacity(0.2))

                diveInfoTagsRow

                Divider()
                    .background(.primary.opacity(0.2))

                diveInfoEntryTypeRow
            }
        }
        .padding()
        .detailCardBackground()
        .padding(.horizontal)
    }

    // Dive Number
    private var diveInfoNumberRow: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color.orange.opacity(0.15))
                    .frame(width: 40, height: 40)
                Image(systemName: "number")
                    .foregroundStyle(.orange)
                    .font(.system(size: 18))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Dive #")
                    .font(.caption)
                    .foregroundStyle(.gray)
                Text(verbatim: Double(dive.diveNumber ?? diveNumber).localizedString(decimals: 0))
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(.primary)
            }

            Spacer()
        }
    }

    // Diver Name
    private var diveInfoDiverRow: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color.cyan.opacity(0.15))
                    .frame(width: 40, height: 40)
                Image(systemName: "person")
                    .foregroundStyle(.cyan)
                    .font(.system(size: 18))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Diver")
                    .font(.caption)
                    .foregroundStyle(.gray)
                Text(dive.diverName.isEmpty ? "—" : dive.diverName)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(dive.diverName.isEmpty ? Color.secondary : Color.primary)
            }

            Spacer()
        }
    }

    // Buddies
    private var diveInfoBuddiesRow: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color.green.opacity(0.15))
                    .frame(width: 40, height: 40)
                Image(systemName: "person.2")
                    .foregroundStyle(.green)
                    .font(.system(size: 16))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Buddies")
                    .font(.caption)
                    .foregroundStyle(.gray)

                Text(dive.buddies.isEmpty ? "—" : dive.buddies)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(dive.buddies.isEmpty ? Color.secondary : Color.primary)
            }

            Spacer()
        }
    }

    // Dive Type with multiple types support
    private var diveInfoTypeRow: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color.purple.opacity(0.15))
                    .frame(width: 40, height: 40)
                Image(systemName: diveTypeIcon(for: dive.primaryDiveType ?? ""))
                    .foregroundStyle(.purple)
                    .font(.system(size: 18))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Dive Type")
                    .font(.caption)
                    .foregroundStyle(.gray)

                Text(dive.diveTypes ?? "—")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(.primary)
            }

            Spacer()
        }
    }

    // Dive Operator
    private var diveInfoCenterRow: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color.blue.opacity(0.15))
                    .frame(width: 40, height: 40)
                Image(systemName: "building.2")
                    .foregroundStyle(.blue)
                    .font(.system(size: 16))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Dive Center")
                    .font(.caption)
                    .foregroundStyle(.gray)
                Text(dive.diveOperator?.isEmpty == false ? dive.diveOperator! : "—")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(dive.diveOperator?.isEmpty == false ? .primary : .secondary)
            }

            Spacer()
        }
    }

    // Dive Master
    private var diveInfoGuideRow: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color.teal.opacity(0.15))
                    .frame(width: 40, height: 40)
                Image(systemName: "person.badge.shield.checkmark")
                    .foregroundStyle(.teal)
                    .font(.system(size: 16))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Guide/Instructor")
                    .font(.caption)
                    .foregroundStyle(.gray)
                Text(dive.diveMaster?.isEmpty == false ? dive.diveMaster! : "—")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(dive.diveMaster?.isEmpty == false ? .primary : .secondary)
            }

            Spacer()
        }
    }

    // Skipper
    private var diveInfoCaptainRow: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color.indigo.opacity(0.15))
                    .frame(width: 40, height: 40)
                Image(systemName: "person.fill.turn.right")
                    .foregroundStyle(.indigo)
                    .font(.system(size: 16))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Captain")
                    .font(.caption)
                    .foregroundStyle(.gray)
                Text(dive.skipper?.isEmpty == false ? dive.skipper! : "—")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(dive.skipper?.isEmpty == false ? .primary : .secondary)
            }

            Spacer()
        }
    }

    // Boat
    private var diveInfoBoatRow: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color.mint.opacity(0.15))
                    .frame(width: 40, height: 40)
                Image(systemName: "ferry")
                    .foregroundStyle(.mint)
                    .font(.system(size: 16))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Boat")
                    .font(.caption)
                    .foregroundStyle(.gray)
                Text(dive.boat?.isEmpty == false ? dive.boat! : "—")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(dive.boat?.isEmpty == false ? .primary : .secondary)
            }

            Spacer()
        }
    }

    // Tags
    private var diveInfoTagsRow: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color.pink.opacity(0.15))
                    .frame(width: 40, height: 40)
                Image(systemName: "tag")
                    .foregroundStyle(.pink)
                    .font(.system(size: 16))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Tags")
                    .font(.caption)
                    .foregroundStyle(.gray)
                Text(dive.tags?.isEmpty == false ? dive.tags! : "—")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(dive.tags?.isEmpty == false ? .primary : .secondary)
            }

            Spacer()
        }
    }

    // Entry Type
    private var diveInfoEntryTypeRow: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color.yellow.opacity(0.15))
                    .frame(width: 40, height: 40)
                Image(systemName: "arrow.down.to.line.circle")
                    .foregroundStyle(.yellow)
                    .font(.system(size: 16))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Entry Type")
                    .font(.caption)
                    .foregroundStyle(.gray)
                Text(dive.entryType?.isEmpty == false ? dive.entryType! : "—")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(dive.entryType?.isEmpty == false ? .primary : .secondary)
            }

            Spacer()
        }
    }

    /// Horizontal divider for one column of the two-column detail-card layouts
    /// (`usesTwoColumnCards`). Wrapped in a VStack so the Divider is horizontal inside the
    /// Grid cell.
    var detailColumnDivider: some View {
        VStack {
            Divider()
                .background(.primary.opacity(0.2))
        }
    }

    // Helper pour obtenir l'icône selon le type de plongée
    func diveTypeIcon(for type: String) -> String {
        switch type.lowercased() {
        case let t where t.contains("récif") || t.contains("reef"):
            return "leaf"
        case let t where t.contains("épave") || t.contains("wreck"):
            return "shippingbox"
        case let t where t.contains("dérive") || t.contains("drift"):
            return "wind"
        case let t where t.contains("mur") || t.contains("wall"):
            return "square.stack.3d.up"
        case let t where t.contains("nuit") || t.contains("night"):
            return "moon.stars"
        case let t where t.contains("caverne") || t.contains("cave") || t.contains("grotte"):
            return "mountain.2"
        case let t where t.contains("photo"):
            return "camera"
        case let t where t.contains("profond") || t.contains("deep"):
            return "arrow.down.circle"
        case let t where t.contains("formation") || t.contains("training"):
            return "graduationcap"
        default:
            return "figure.open.water.swim"
        }
    }

    /// Where the Equipment card used to be: tells that equipment now has its own tab, until dismissed.
    var equipmentMovedBanner: some View {
        movedToTabBanner(
            tab: .equipment,
            title: "Equipment Has Moved",
            message: "Equipment now has its own tab.",
            hint: Text("Opens the Equipment tab.", comment: "VoiceOver hint of the Overview banner saying equipment moved to its own tab"),
            dismissLabel: Text("Dismiss Equipment Notice", comment: "Accessibility label of the X button that permanently hides the Overview banner saying equipment moved to its own tab"),
            isDismissed: $isEquipmentMovedBannerDismissed
        )
    }

    /// Where the Notes card used to be: tells that notes now have their own tab, until dismissed.
    var notesMovedBanner: some View {
        movedToTabBanner(
            tab: .notes,
            title: "Notes Have Moved",
            message: "Notes now have their own tab.",
            hint: Text("Opens the Notes tab.", comment: "VoiceOver hint of the Overview banner saying notes moved to their own tab"),
            dismissLabel: Text("Dismiss Notes Notice", comment: "Accessibility label of the X button that permanently hides the Overview banner saying notes moved to their own tab"),
            isDismissed: $isNotesMovedBannerDismissed
        )
    }

    /// Where the Decompression & Algorithm and Oxygen Exposure cards used to be on the Gas tab:
    /// tells that they now have their own tab, until dismissed.
    var decoOxygenMovedBanner: some View {
        movedToTabBanner(
            tab: .decoOxygen,
            title: "Deco & O₂ Have Moved",
            message: "Decompression, CNS and OTU now have their own tab.",
            hint: Text("Opens the Deco & O₂ tab.", comment: "VoiceOver hint of the Gas tab banner saying decompression and oxygen exposure moved to their own tab"),
            dismissLabel: Text("Dismiss Deco & O₂ Notice", comment: "Accessibility label of the X button that permanently hides the Gas tab banner saying decompression and oxygen exposure moved to their own tab"),
            isDismissed: $isDecoOxygenMovedBannerDismissed
        )
    }

    /// A banner in the tab's colour telling that a card moved from this tab to `tab` (the Overview's
    /// Equipment and Notes, the Gas tab's deco and oxygen cards).
    /// Tapping it opens that tab at its top; its X hides it for good (`isDismissed` is stored).
    private func movedToTabBanner(tab: DiveTab, title: LocalizedStringKey, message: LocalizedStringKey,
                                  hint: Text, dismissLabel: Text, isDismissed: Binding<Bool>) -> some View {
        DismissibleBanner(color: tab.color, dismissLabel: dismissLabel, isDismissed: isDismissed) {
            // The whole banner except its X opens the tab.
            Button {
                scrollsToTopOnTabChange = true
                withAnimation(.easeInOut(duration: 0.2)) {
                    selectedTab = tab
                }
            } label: {
                HStack {
                    Image(systemName: tab.icon)
                        .foregroundStyle(tab.color)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.subheadline)
                            .fontWeight(.bold)
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(hint)
        }
        .padding(.horizontal)
    }

    /// The Notes tab: the dive's notes in full, as plain text or Markdown, selectable for copying.
    var notesTabContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Notes", systemImage: "note.text")
                .font(.headline)
                .foregroundStyle(DiveTab.notes.color)
            if prefs.formatNotesAsMarkdown && !dive.notes.isEmpty {
                MarkdownText(dive.notes)
            } else {
                Text(dive.notes.isEmpty ? "—" : dive.notes)
                    .font(.body)
                    .foregroundStyle(dive.notes.isEmpty ? Color.secondary : Color.primary)
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .detailCardBackground()
        .padding(.horizontal)
    }
}

extension View {
    /// One cell of a two-column detail-card `Grid` (`usesTwoColumnCards`): equal-width
    /// column, and a VoiceOver sort priority that reads the whole left column (`column` 0)
    /// before the right one (`column` 1), top to bottom — the same order as the single column.
    /// The Grid must be marked `.accessibilityElement(children: .contain)`.
    func detailGridCell(column: Int, row: Int) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .accessibilitySortPriority(Double(1000 * (2 - column) - row))
    }
}

/// One photo in a dive's photo grid: a 4:3 tile, the species tagged on it underneath, and the
/// remove badge while editing. Its own struct so the grid's generated type stays shallow
/// (see `TapTargetInset`).
struct PhotoGridTile: View {
    let imageKey: String
    let load: () -> Data?
    let caption: String?
    let position: Int
    let total: Int
    let isEditing: Bool
    let canRemove: Bool
    let onOpen: () -> Void
    let onToggleEditing: () -> Void
    let onRemove: () -> Void

    var body: some View {
        VStack(spacing: 4) {
            Color.clear
                .aspectRatio(4 / 3, contentMode: .fit)
                .overlay { PhotoThumbnailTile(imageKey: imageKey, load: load) }
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
                .onTapGesture {
                    if !isEditing { onOpen() }
                }
                .onLongPressGesture {
                    onToggleEditing()
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: String(format: NSLocalizedString("Photo %@ of %@", bundle: .forAppLanguage(), value: "Photo %@ of %@", comment: "Announces the current photo's position while paging through photos (locale-formatted numbers)"), Double(position).localizedString(decimals: 0), Double(total).localizedString(decimals: 0))))
                .accessibilityValue(Text(verbatim: caption ?? ""))
                // Opens the viewer, except in edit mode (where only the remove badge acts).
                .accessibilityAddTraits(isEditing ? [] : .isButton)
                .accessibilityAction {
                    if !isEditing { onOpen() }
                }
                .overlay(alignment: .topTrailing) {
                    if isEditing, canRemove {
                        Button(action: onRemove) {
                            // Badge sits at the tile's top-trailing corner, 6 pt outside it.
                            // Grows 6 pt further trailing (half of the 12 pt gap to the next
                            // tile) and inward over the tile, whose own tap is disabled while
                            // editing. Not upward: the grid only has 6 pt above its first row,
                            // under the section header's buttons. 40 × 34 pt.
                            TapTargetInset(top: 0, leading: 16, bottom: 16, trailing: 6) {
                                Image(systemName: "minus.circle.fill")
                                    .font(.system(size: 18))
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, .red)
                            }
                        }
                        #if os(macOS)
                        .buttonStyle(.plain)
                        #endif
                        .accessibilityLabel(Text(verbatim: String(format: NSLocalizedString("Remove Photo %@", bundle: .forAppLanguage(), value: "Remove Photo %@", comment: "Accessibility label for a button that removes one photo, naming its position in the dive's photos (locale-formatted number)"), Double(position).localizedString(decimals: 0))))
                        .offset(x: 6, y: -6)
                        .transition(.scale.combined(with: .opacity))
                    }
                }
            if let caption {
                Text(verbatim: caption)
                    .font(.caption)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// A photo thumbnail tile: the image, decoded once per image off the main thread (not in the
/// photos section's body, which re-renders on every edit-mode toggle or import progress), or a
/// placeholder while there is none (a thumbnail not arrived from iCloud yet). A large image (a
/// legacy photo has no thumbnail) is scaled down to the tile's size, not decoded in full.
struct PhotoThumbnailTile: View {
    let imageKey: String
    let load: () -> Data?
    @State private var image: PlatformImage?

    var body: some View {
        ZStack {
            if let image {
                Image(platformImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Color.secondary.opacity(0.15)
                Image(systemName: "photo")
                    .font(.title2)
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: imageKey) {
            guard let data = load() else { image = nil; return }
            // Nil: the tile scrolled away while waiting for its turn (nothing decoded).
            guard let decoded = await PhotoMetadataReader.onImageQueueUnlessCancelled({ () -> PlatformImage? in
                guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let thumbnail = PhotoMetadataReader.thumbnailJPEG(of: source, maxPixelSize: 450, quality: 0.85)
                else { return PlatformImage(data: data) }
                return PlatformImage(data: thumbnail)
            }), !Task.isCancelled else { return }
            image = decoded
        }
    }
}
