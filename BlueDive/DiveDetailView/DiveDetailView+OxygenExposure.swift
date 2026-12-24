import SwiftUI
import SwiftData

// MARK: - Oxygen Exposure card (Deco & O₂ tab)

extension DiveDetailView {

    /// CNS and pulmonary O₂ toxicity (OTU) with the NOAA limits (`OxygenExposure.swift`): one gauge
    /// each, measured against the limit that applies to the dive, the parts they add up from in a
    /// line below, and how they are calculated in a collapsed section. On a wide window the two
    /// gauges sit side by side; otherwise they are stacked.
    var oxygenExposureCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Image(systemName: "lungs")
                    .font(.title3)
                    .foregroundStyle(.cyan)
                Text("Oxygen Exposure")
                    .font(.title3)
                    .fontWeight(.bold)
                    .foregroundStyle(.primary)
                Spacer()
            }

            if isSlidePreview {
                // The swipe preview between dives calculates nothing (no profile decoded, no
                // earlier dive read): the values appear once the dive is shown.
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
            } else if let multi = exposureCache.value(for: dive.id) {
                let exposure = exposureMemo.value(for: dive)
                if usesTwoColumnCards {
                    HStack(alignment: .top, spacing: 48) {
                        cnsGauge(exposure: exposure, multi: multi)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        otuGauge(exposure: exposure, multi: multi)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .overlay {
                        Rectangle()
                            .fill(Color.primary.opacity(0.2))
                            .frame(width: 1)
                    }
                } else {
                    cnsGauge(exposure: exposure, multi: multi)

                    Divider()
                        .background(.primary.opacity(0.2))

                    otuGauge(exposure: exposure, multi: multi)
                }

                Divider()
                    .background(.primary.opacity(0.2))

                // A full-row button rather than a DisclosureGroup, whose label alone takes the
                // click on macOS (as in EditKnownDeviceSheet's Advanced row).
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { showsExposureNotes.toggle() }
                } label: {
                    HStack {
                        // An explicit colour: a plain `.secondary` would be a lighter level of the
                        // button's tint (pale cyan in light mode).
                        Text("How These Are Calculated")
                            .font(.caption)
                            .foregroundStyle(Color.secondary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.secondary)
                            .rotationEffect(.degrees(showsExposureNotes ? 90 : 0))
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .borderlessButton()
                .accessibilityValue(showsExposureNotes ? Text("Expanded") : Text("Collapsed"))

                if showsExposureNotes {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(exposureNotes(exposure: exposure, multi: multi).enumerated()), id: \.offset) { _, note in
                            Text(verbatim: note)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .transition(.opacity)
                }
            } else {
                // The earlier dives are being read.
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding()
        .detailCardBackground()
        .padding(.horizontal)
        .background {
            if !isSlidePreview {
                OxygenExposureFeeder(dive: dive, cache: exposureCache, memo: exposureMemo)
            }
        }
    }

    /// CNS at the end of the dive, then the 24-hour CNS in its own smaller row.
    private func cnsGauge(exposure: OxygenExposure, multi: MultiDayOxygenExposure) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            cnsDiveGauge(exposure: exposure, multi: multi)
            cns24HourRow(multi.cns24Hours)
        }
    }

    /// The 24-hour CNS against NOAA's 24-hour limits: the value that keeps rising over a day of
    /// diving (the end-of-dive value falls between dives), with the CNS bands. Always shown, "—"
    /// when a dive in the 24 hours cannot be calculated.
    private func cns24HourRow(_ cns: Double?) -> some View {
        secondaryExposureRow(label: Text("24 h, NOAA daily limit"),
                             value: percentText(cns),
                             fraction: cns.map { $0 / 100 },
                             color: cns.map { cnsColor(for: $0) } ?? .secondary,
                             status: cns.map { cnsStatus(for: $0) })
    }

    /// Today's OTU against the daily figure: REPEX's average for the days in a row (a pace, not a
    /// limit: yellow above it), or NOAA's single-day limit on one day of diving; red above 850.
    /// Always shown, "—" when a dive of the day cannot be calculated.
    private func otuTodayRow(_ multi: MultiDayOxygenExposure) -> some View {
        let bundle = Bundle.forAppLanguage()
        let label: String = multi.isSingleDay
            ? NSLocalizedString("Today, NOAA single-day limit", bundle: bundle, value: "Today, NOAA single-day limit", comment: "Label of the OTU row for one day of diving")
            : String(format: NSLocalizedString("Today, average for %@ days in a row", bundle: bundle, value: "Today, average for %@ days in a row", comment: "Label of the OTU row on several days of diving in a row, e.g. Today, average for 4 days in a row"),
                     seriesDaysText(multi))
        let status = multi.otuDayStatus
        return secondaryExposureRow(label: Text(verbatim: label),
                                    value: multi.otuDay.map { $0.localizedString(decimals: 0) } ?? "—",
                                    valueSuffix: multi.otuDay == nil ? nil : otuLimitSuffix(multi.dailyAverage),
                                    fraction: multi.otuDay.map { $0 / multi.dailyAverage },
                                    color: status.map { otuDayColor(for: $0) } ?? .secondary,
                                    status: status.map { otuDayStatusText(for: $0, isSingleDay: multi.isSingleDay) })
    }

    /// "/ 2 100 OTU": the limit after an OTU value, shown smaller than the value.
    private func otuLimitSuffix(_ limit: Double) -> String {
        String(format: NSLocalizedString("/ %@ OTU", bundle: Bundle.forAppLanguage(), value: "/ %@ OTU", comment: "The NOAA limit after an OTU value, e.g. / 2,100 OTU"),
               limit.localizedString(decimals: 0))
    }

    /// A smaller row under a gauge: a label, the value in its status colour with a status word
    /// (so a warning does not rely on colour alone) and a thin bar. On one line when it fits, else
    /// the label above the value and its status (narrow screens, large text sizes): the value and
    /// its status always stay together. Indented to the gauge's text (icon 40 pt + spacing 12 pt)
    /// and read by VoiceOver as one element.
    private func secondaryExposureRow(label: Text, value: String, valueSuffix: String? = nil,
                                      fraction: Double?, color: Color,
                                      status: LocalizedStringKey?) -> some View {
        let styledLabel = label
            .font(.caption)
            .foregroundStyle(.gray)
        let reading = secondaryRowValue(value, suffix: valueSuffix, color: color, status: status)
        return VStack(alignment: .leading, spacing: 4) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    styledLabel
                    Spacer(minLength: 8)
                    reading
                }
                VStack(alignment: .leading, spacing: 2) {
                    styledLabel
                    reading
                }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.primary.opacity(0.1))
                    RoundedRectangle(cornerRadius: 2)
                        .fill(color)
                        .frame(width: geo.size.width * min(max(fraction ?? 0, 0), 1))
                }
            }
            .frame(height: 4)
        }
        .padding(.leading, 52)
        .accessibilityElement(children: .combine)
    }

    /// The value of a smaller row (with its limit, smaller) and its status capsule, on one line.
    private func secondaryRowValue(_ value: String, suffix: String?, color: Color,
                                   status: LocalizedStringKey?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(verbatim: value)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(color)
                if let suffix {
                    Text(verbatim: suffix)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if let status {
                Text(status)
                    .font(.caption2)
                    .fontWeight(.semibold)
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(color.opacity(0.3)))
            }
        }
        .fixedSize()
    }

    /// CNS at the end of the dive (what was left at its start plus the dive's own), as dive
    /// computers show it, with the bar in its two parts; the dive computer's value when that cannot
    /// be calculated. The line below names the parts in the bar's colours.
    @ViewBuilder
    private func cnsDiveGauge(exposure: OxygenExposure, multi: MultiDayOxygenExposure) -> some View {
        let bundle = Bundle.forAppLanguage()
        // The parts as shown (one decimal), "At start" taken as the shown total minus this dive's
        // shown value, so the parts named under the gauge add up to the total above it. A merged
        // dive whose surface intervals faded the CNS carried into it shows that CNS as it was at
        // its start, and the bar what was left of it at the end.
        let thisDive = exposure.cnsSingleExposure.map(CNSBands.shown)
        let atStart: Double? = {
            guard exposure.cnsSurfaceFade == 1, let end = multi.cnsAtEnd, let thisDive else {
                return multi.cnsAtStart.map(CNSBands.shown)
            }
            return max(0, CNSBands.shown(end) - thisDive)
        }()
        let parts: [LegendPart] = [
            LegendPart(text: String(format: NSLocalizedString("At start %@", bundle: bundle, value: "At start %@", comment: "CNS left from earlier dives, under the CNS gauge"), percentText(atStart)),
                       color: Self.exposureBeforeColor),
            LegendPart(text: String(format: NSLocalizedString("This dive %@", bundle: bundle, value: "This dive %@", comment: "This dive's own CNS or OTU, under its gauge"), percentText(thisDive)),
                       color: Self.exposureThisDiveColor),
        ]
        if let cns = multi.cnsAtEnd {
            toxicityGauge(icon: "exclamationmark.triangle", title: Text("CNS O₂ Toxicity"),
                          value: cns.localizedString(decimals: 1) + "%",
                          fraction: cns / 100.0, color: cnsColor(for: cns), status: cnsStatus(for: cns),
                          segments: [
                              GaugeSegment(fraction: (multi.cnsCarriedAtEnd ?? 0) / 100, color: Self.exposureBeforeColor),
                              GaugeSegment(fraction: (exposure.cnsSingleExposure ?? 0) / 100, color: Self.exposureThisDiveColor),
                          ],
                          legend: legendText(parts))
        } else if let cns = dive.cnsPercentage {
            toxicityGauge(icon: "exclamationmark.triangle", title: Text("CNS O₂ Toxicity"),
                          value: cns.localizedString(decimals: 1) + "%",
                          fraction: cns / 100.0, color: cnsColor(for: cns), status: cnsStatus(for: cns),
                          legend: legendText(parts),
                          footnote: NSLocalizedString("Reported by the dive computer.", bundle: bundle, value: "Reported by the dive computer.", comment: "Under the CNS value when it comes from the dive computer"))
        } else {
            unavailableExposureRow(icon: "exclamationmark.triangle", label: "CNS O₂ Toxicity", legend: legendText(parts))
        }
    }

    /// The OTU against the limit that applies, then today's OTU in its own smaller row.
    private func otuGauge(exposure: OxygenExposure, multi: MultiDayOxygenExposure) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            otuLimitGauge(exposure: exposure, multi: multi)
            otuTodayRow(multi)
        }
    }

    /// OTU against the one NOAA limit that applies: the day's total against the single-day limit
    /// for one day of diving, else the total of the days in a row against the REPEX total. The bar
    /// shows its parts: the earlier days of the series, the earlier dives of the day, this dive.
    @ViewBuilder
    private func otuLimitGauge(exposure: OxygenExposure, multi: MultiDayOxygenExposure) -> some View {
        let bundle = Bundle.forAppLanguage()
        let title: String = multi.isSingleDay
            ? NSLocalizedString("OTU, Today", bundle: bundle, value: "OTU, Today", comment: "Title of the OTU gauge for one day of diving")
            : String(format: NSLocalizedString("OTU, Day %@ in a Row", bundle: bundle, value: "OTU, Day %@ in a Row", comment: "Title of the OTU gauge for several days of diving in a row, e.g. Day 3 in a Row"),
                     seriesDaysText(multi))
        // The parts, each nil when its total is unknown. From the values as shown (whole OTU), so
        // the parts named under the gauge add up to the total above it.
        let thisDive = exposure.otu?.rounded(.toNearestOrEven)
        let day = multi.otuDay?.rounded(.toNearestOrEven)
        let earlierToday = day.flatMap { day in thisDive.map { max(0, day - $0) } }
        let earlierDays = multi.isSingleDay ? 0 : multi.otuSeries.flatMap { series in day.map { max(0, series.rounded(.toNearestOrEven) - $0) } }
        let parts = otuLegendParts(isSingleDay: multi.isSingleDay, earlierDays: earlierDays,
                                   earlierToday: earlierToday, thisDive: thisDive)
        if let otu = multi.otuAgainstLimit, let otuStatus = multi.otuStatus {
            let limit = multi.otuLimit
            toxicityGauge(icon: "lungs", title: Text(verbatim: title),
                          value: otu.localizedString(decimals: 0),
                          valueSuffix: otuLimitSuffix(limit),
                          fraction: otu / limit,
                          color: otuColor(for: otuStatus),
                          status: otuStatusText(for: otuStatus),
                          segments: [
                              GaugeSegment(fraction: (earlierDays ?? 0) / limit, color: Self.exposureBeforeColor),
                              GaugeSegment(fraction: (earlierToday ?? 0) / limit, color: Self.exposureEarlierTodayColor),
                              GaugeSegment(fraction: (thisDive ?? 0) / limit, color: Self.exposureThisDiveColor),
                          ],
                          legend: legendText(parts),
                          footnote: otuFootnote(multi: multi))
        } else {
            unavailableExposureRow(icon: "lungs", label: "OTU", legend: legendText(parts))
        }
    }

    /// The OTU parts named under the gauge: the earlier days (several days in a row only), the
    /// earlier dives of the day (only when there are some) and this dive.
    private func otuLegendParts(isSingleDay: Bool, earlierDays: Double?, earlierToday: Double?,
                                thisDive: Double?) -> [LegendPart] {
        let bundle = Bundle.forAppLanguage()
        var parts: [LegendPart] = []
        if !isSingleDay {
            parts.append(LegendPart(text: String(format: NSLocalizedString("Earlier days %@", bundle: bundle, value: "Earlier days %@", comment: "OTU of the earlier days of the series, under the OTU gauge"), numberText(earlierDays)),
                                    color: Self.exposureBeforeColor))
        }
        // Only when the day has earlier dives (unknown: no part to name).
        if let earlierToday, earlierToday != 0 {
            parts.append(LegendPart(text: String(format: NSLocalizedString("Earlier today %@", bundle: bundle, value: "Earlier today %@", comment: "OTU of the earlier dives of the day, under the OTU gauge"), numberText(earlierToday)),
                                    color: Self.exposureEarlierTodayColor))
        }
        parts.append(LegendPart(text: String(format: NSLocalizedString("This dive %@", bundle: bundle, value: "This dive %@", comment: "This dive's own CNS or OTU, under its gauge"), numberText(thisDive)),
                                color: Self.exposureThisDiveColor))
        return parts
    }

    /// One part named under a gauge: its text and the colour of its part of the bar (none for a
    /// value that is not in the bar).
    private struct LegendPart {
        let text: String
        let color: Color?
    }

    /// The parts on one line, each after a dot in its bar colour, separated by "·". VoiceOver reads
    /// the texts without the dots.
    private func legendText(_ parts: [LegendPart]) -> Text {
        var text = Text(verbatim: "")
        for (index, part) in parts.enumerated() {
            if index > 0 {
                text = text + Text(verbatim: "  ·  ").foregroundStyle(.secondary)
            }
            if let color = part.color {
                text = text + Text(verbatim: "● ").foregroundStyle(color)
            }
            text = text + Text(verbatim: part.text).foregroundStyle(.secondary)
        }
        return text.accessibilityLabel(Text(verbatim: parts.map(\.text).joined(separator: ", ")))
    }

    /// The collapsed section's lines: the methods, the dive computer's own CNS, what is missing,
    /// and the 2025 consensus.
    private func exposureNotes(exposure: OxygenExposure, multi: MultiDayOxygenExposure) -> [String] {
        let bundle = Bundle.forAppLanguage()
        var notes: [String] = [
            String(format: NSLocalizedString("CNS: NOAA 1991 single-exposure limits (extended to %@ bar, Baker), from the profile's ppO₂.", bundle: bundle, value: "CNS: NOAA 1991 single-exposure limits (extended to %@ bar, Baker), from the profile's ppO₂.", comment: "How the CNS is calculated (Deco & O₂ tab), e.g. extended to 0.5 bar"),
                   oxygenExposureThreshold.localizedString(decimals: 1, minDecimals: 1)),
            String(format: NSLocalizedString("At start: what is left of the dives of the previous %@ hours, halved every %@ minutes at the surface, as dive computers count it (not a NOAA limit).", bundle: bundle, value: "At start: what is left of the dives of the previous %@ hours, halved every %@ minutes at the surface, as dive computers count it (not a NOAA limit).", comment: "How the CNS left from earlier dives is calculated (Deco & O₂ tab)"),
                   (MultiDayOxygenExposure.cnsCarryOverWindow / 3600).localizedString(decimals: 0),
                   MultiDayOxygenExposure.cnsSurfaceHalfTimeMinutes.localizedString(decimals: 0)),
            NSLocalizedString("24 h: NOAA's 24-hour limits, for the dives that ended in the 24 hours before this dive ended.", bundle: bundle, value: "24 h: NOAA's 24-hour limits, for the dives that ended in the 24 hours before this dive ended.", comment: "How the 24-hour CNS is calculated (Deco & O₂ tab)"),
        ]
        if exposure.minutesAboveTable > 0 || multi.exceedsTable {
            notes.append(aboveTableNote)
        }
        if let reported = dive.cnsPercentage {
            notes.append(String(format: NSLocalizedString("The dive computer reported %@ (it may include CNS from earlier dives).", bundle: bundle, value: "The dive computer reported %@ (it may include CNS from earlier dives).", comment: "The CNS the dive computer reported, in the Deco & O₂ tab's notes"),
                                reported.localizedString(decimals: 1) + "%"))
        }
        notes.append(String(format: NSLocalizedString("OTU: NOAA REPEX limits, %@ OTU for one day of diving; for several days in a row, the total allowed for the series, whose daily figure is an average a day may exceed when the other days are lower. The series counts the calendar days in a row with a dive (BlueDive's rule: REPEX does not say when a series ends).", bundle: bundle, value: "OTU: NOAA REPEX limits, %@ OTU for one day of diving; for several days in a row, the total allowed for the series, whose daily figure is an average a day may exceed when the other days are lower. The series counts the calendar days in a row with a dive (BlueDive's rule: REPEX does not say when a series ends).", comment: "How the OTU limit is chosen (Deco & O₂ tab)"),
                            REPEX.singleDayLimit.localizedString(decimals: 0)))
        notes.append(String(format: NSLocalizedString("CNS colours: green below %@, yellow to %@, orange to %@, red from %@ (BlueDive's bands; NOAA's limit is %@).", bundle: bundle, value: "CNS colours: green below %@, yellow to %@, orange to %@, red from %@ (BlueDive's bands; NOAA's limit is %@).", comment: "The CNS colour bands, in the Deco & O₂ tab's notes, e.g. green below 50 %"),
                            percentText(CNSBands.moderate, decimals: 0), percentText(CNSBands.high, decimals: 0),
                            percentText(CNSBands.critical, decimals: 0), percentText(CNSBands.critical, decimals: 0),
                            percentText(CNSBands.critical, decimals: 0)))
        notes.append(NSLocalizedString("Tomorrow: \"on average\" is REPEX's daily average for one more day in a row, the pace to keep on a trip that continues; \"up to\" is the most the series total allows, at most the single-day limit.", bundle: bundle, value: "Tomorrow: \"on average\" is REPEX's daily average for one more day in a row, the pace to keep on a trip that continues; \"up to\" is the most the series total allows, at most the single-day limit.", comment: "Explains the two OTU values for tomorrow (Deco & O₂ tab notes)"))
        if multi.cnsAtEnd == nil || multi.cns24Hours == nil || multi.otuAgainstLimit == nil || exposure.otu == nil {
            notes.append(NSLocalizedString("A dive in this period has no ppO₂ data.", bundle: bundle, value: "A dive in this period has no ppO₂ data.", comment: "Why a multi-day oxygen exposure value cannot be shown"))
        }
        notes.append(guideline2025Note)
        return notes
    }

    /// How CNS is counted above NOAA's table (Shearwater's rule, `NOAAOxygenLimits`).
    private var aboveTableNote: String {
        let table = NOAAOxygenLimits.maximumPPO2.localizedString(decimals: 1, minDecimals: 1)
        let threshold = NOAAOxygenLimits.shearwaterThreshold.localizedString(decimals: 2, minDecimals: 2)
        // The CNS rate above the threshold, with the percent sign placed as the region writes it.
        let rate = 0.01.formatted(.percent.precision(.fractionLength(0)))
        return String(format: NSLocalizedString("Above %@ bar (beyond NOAA's table): NOAA's limits are extended up to %@ bar, then %@ every 4 s (Shearwater's method; for the 24-hour value, BlueDive's choice).", bundle: Bundle.forAppLanguage(), value: "Above %@ bar (beyond NOAA's table): NOAA's limits are extended up to %@ bar, then %@ every 4 s (Shearwater's method; for the 24-hour value, BlueDive's choice).", comment: "Note when a dive went above the NOAA oxygen table, e.g. Above 1.6 bar … up to 1.65 bar, then 1% every 4 s"),
                      table, threshold, rate)
    }

    /// The 2025 consensus guideline for a ppO₂ of 1.3 atm (Hoyt et al., Diving and Hyperbaric
    /// Medicine 55:262), which the app does not apply: it gives no limit table and depends on
    /// working and resting phases a dive log does not record.
    private var guideline2025Note: String {
        let hours = 4.0.localizedString(decimals: 0)
        return String(format: NSLocalizedString("CNS limits: NOAA 1991. A 2025 consensus (Diving and Hyperbaric Medicine 55:262) allows %@ h of working dive and %@ h of resting decompression at a ppO₂ of %@ atm; it is not applied here.", bundle: Bundle.forAppLanguage(), value: "CNS limits: NOAA 1991. A 2025 consensus (Diving and Hyperbaric Medicine 55:262) allows %@ h of working dive and %@ h of resting decompression at a ppO₂ of %@ atm; it is not applied here.", comment: "Note at the bottom of the Oxygen Exposure card"),
                      hours, hours, 1.3.localizedString(decimals: 1, minDecimals: 1))
    }

    private func percentText(_ value: Double?, decimals: Int = 1) -> String {
        value.map { $0.localizedString(decimals: decimals) + "%" } ?? "—"
    }

    private func numberText(_ value: Double?) -> String {
        value.map { $0.localizedString(decimals: 0) } ?? "—"
    }

    /// The days in a row, "30+" when the series is longer than the counted maximum.
    private func seriesDaysText(_ multi: MultiDayOxygenExposure) -> String {
        let days = Double(multi.seriesDays).localizedString(decimals: 0)
        return multi.seriesIsCapped ? days + "+" : days
    }

    private func unavailableExposureRow(icon: String, label: LocalizedStringKey, legend: Text) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ConditionRow(icon: icon, color: .yellow, label: label, value: "—")
            legend
                .font(.caption2)
        }
    }

    /// The line under the OTU gauge's parts: for a dive tomorrow, REPEX's average for one more day
    /// in a row (the pace the today row compares against) and the most the series total allows
    /// (at most the single-day limit). When what is left is below the average, only that.
    private func otuFootnote(multi: MultiDayOxygenExposure) -> String? {
        guard let upTo = multi.otuAllowanceTomorrow else { return nil }
        let bundle = Bundle.forAppLanguage()
        if upTo < multi.otuAverageTomorrow {
            return String(format: NSLocalizedString("If you dive tomorrow: up to %@ OTU", bundle: bundle, value: "If you dive tomorrow: up to %@ OTU", comment: "Under the OTU gauge: the most OTU a dive tomorrow could add under NOAA's REPEX limits"),
                          upTo.localizedString(decimals: 0))
        }
        return String(format: NSLocalizedString("If you dive tomorrow: %@ OTU on average · up to %@ OTU", bundle: bundle, value: "If you dive tomorrow: %@ OTU on average · up to %@ OTU", comment: "Under the OTU gauge: REPEX's average for one more day in a row, and the most the series total allows tomorrow, e.g. 460 OTU on average · up to 850 OTU"),
                      multi.otuAverageTomorrow.localizedString(decimals: 0), upTo.localizedString(decimals: 0))
    }

    /// OTU has no graded scale like the CNS clock: within the limit that applies, or over it.
    func otuColor(for status: MultiDayOxygenExposure.OTUStatus) -> Color {
        switch status {
        case .withinLimit: return .green
        case .overLimit: return .red
        }
    }

    func otuStatusText(for status: MultiDayOxygenExposure.OTUStatus) -> LocalizedStringKey {
        switch status {
        case .withinLimit: return "Within limit"
        case .overLimit: return "Over limit"
        }
    }

    /// Today against the daily figure: within it (green), above REPEX's average (yellow, a pace),
    /// over the single-day limit (red).
    func otuDayColor(for status: MultiDayOxygenExposure.OTUDayStatus) -> Color {
        switch status {
        case .withinAverage: return .green
        case .aboveAverage: return .yellow
        case .overSingleDayLimit: return .red
        }
    }

    /// On one day of diving the daily figure is the single-day limit, so the words are those of
    /// a limit; on several days in a row, those of the average.
    func otuDayStatusText(for status: MultiDayOxygenExposure.OTUDayStatus, isSingleDay: Bool) -> LocalizedStringKey {
        switch status {
        case .withinAverage:
            if isSingleDay { return "Within limit" }
            return "Within average"
        case .aboveAverage: return "Above daily average"
        case .overSingleDayLimit: return "Over limit"
        }
    }
}

// MARK: - This dive's exposure (memo)

/// This dive's oxygen exposure, recalculated only when one of its inputs changes rather than on
/// every redraw of the card. A reference type kept in `@State`, so storing a new value does not
/// invalidate the view.
final class OxygenExposureMemo {
    private var inputs: OxygenExposureInputs?
    private var cached: OxygenExposure?

    func value(for dive: Dive) -> OxygenExposure {
        let current = OxygenExposureInputs(dive: dive)
        if let cached, current == inputs { return cached }
        let exposure = oxygenExposure(for: dive)
        cached = exposure
        inputs = current
        return exposure
    }
}

// MARK: - Multi-day exposure (feeder)

/// The multi-day exposure of the dive shown, written by `OxygenExposureFeeder` and read by the card.
@Observable
final class OxygenExposureCache {
    var diveID: UUID?
    var multiDay: MultiDayOxygenExposure?

    /// The values when they were built for `id`, else nil (another dive is shown, or reading).
    func value(for id: UUID) -> MultiDayOxygenExposure? {
        diveID == id ? multiDay : nil
    }
}

/// Calculates the multi-day exposure of the dive shown from the same diver's earlier dives
/// (`oxygenExposureCandidateIDs`), read off the main thread (`OxygenExposureReader`), and
/// recalculates it only when what it reads changes. A separate background view, as
/// `GFTissueFeeder`, so redraws of the card never re-evaluate the triggers below.
private struct OxygenExposureFeeder: View {
    let dive: Dive
    let cache: OxygenExposureCache
    /// The card's memo of this dive's exposure, so the dive is not calculated a second time.
    let memo: OxygenExposureMemo

    /// Optional so previews run without a store; the app always provides one.
    @Environment(DiveStore.self) private var store: DiveStore?
    @Environment(\.modelContext) private var modelContext

    /// The earlier dives that may count, and the dive they were looked up for: no calculation runs
    /// until they belong to the dive shown.
    @State private var candidateIDs: [UUID] = []
    @State private var candidatesDiveID: UUID?
    /// Bumped when the store's dive summaries change, so the candidates are looked up again.
    @State private var summariesVersion = 0

    private struct CandidateKey: Equatable {
        let diveID: UUID
        let start: Date
        /// The clock offset decides the dive's calendar day, so which days' dives count.
        let importUTCOffsetSeconds: Int?
        let diver: String
        let summariesVersion: Int
    }

    /// What the calculation reads: this dive (`OxygenExposureInputs`) and the candidates
    /// (`buhlmannPriorFingerprint`: start, dive time, gases, altitude, surface pressure, water
    /// type, depth unit and maximum depth, so an edit to an unrelated dive recalculates nothing).
    /// The candidates' profiles are not in the key, so none is loaded in `body`: they are read from
    /// the store each time the dive is shown, and a profile edited elsewhere while it is shown (an
    /// iCloud change, another window) counts when the dive is shown again.
    private struct ExposureKey: Equatable {
        let inputs: OxygenExposureInputs
        let candidatesReady: Bool
        let priorsFingerprint: Int
    }

    private var exposureKey: ExposureKey {
        let ready = candidatesDiveID == dive.id
        let fingerprint = ready ? store.map { buhlmannPriorFingerprint(candidateIDs, in: $0) } ?? 0 : 0
        return ExposureKey(inputs: OxygenExposureInputs(dive: dive), candidatesReady: ready,
                           priorsFingerprint: fingerprint)
    }

    var body: some View {
        Color.clear
            .task(id: CandidateKey(diveID: dive.id, start: dive.timestamp,
                                   importUTCOffsetSeconds: dive.importUTCOffsetSeconds, diver: dive.diverName,
                                   summariesVersion: summariesVersion)) {
                let ids = store.map { oxygenExposureCandidateIDs(for: dive, in: $0) } ?? []
                if ids != candidateIDs { candidateIDs = ids }
                candidatesDiveID = dive.id
            }
            .task(id: exposureKey) {
                await rebuild()
            }
            .onChange(of: store?.cachedSummaries) { _, _ in
                summariesVersion &+= 1
            }
    }

    /// Builds the multi-day values once the candidates belong to the dive. The dive shown is
    /// calculated here, on the main actor, before any await; the earlier dives are read off it,
    /// and that work stops when this task is cancelled (the dive or its data changed meanwhile).
    private func rebuild() async {
        let diveID = dive.id
        guard candidatesDiveID == diveID else { return }
        let current = memo.value(for: dive)
        guard let earlier = await earlierExposures(), !Task.isCancelled else { return }
        cache.multiDay = MultiDayOxygenExposure(current: current, earlier: earlier, calendar: .current)
        cache.diveID = diveID
    }

    /// The candidates' exposure, or nil when cancelled. The saved ones are read off the main thread
    /// (`OxygenExposureReader`); a dive with unsaved changes, or one the reader could not read, is
    /// calculated here so its current values count.
    private func earlierExposures() async -> [OxygenExposure]? {
        guard let store else { return [] }
        let candidates = candidateIDs.compactMap { store.liveDive(id: $0) }
        guard !candidates.isEmpty else { return [] }
        // Their identifiers, so no attribute of a candidate is read after the await (iCloud can
        // delete one meanwhile; `liveDive(id:)` then re-checks each by identifier).
        let ids = candidates.map(\.id)
        let unsaved = Set((modelContext.insertedModelsArray + modelContext.changedModelsArray)
            .compactMap { ($0 as? Dive)?.persistentModelID })
        let toRead = candidates.map(\.persistentModelID).filter { !unsaved.contains($0) }
        let container = modelContext.container
        let reader = Task.detached(priority: .userInitiated) {
            OxygenExposureReader.read(container: container, ids: toRead)
        }
        let read = await withTaskCancellationHandler {
            await reader.value
        } onCancel: {
            reader.cancel()
        }
        guard let read, !Task.isCancelled else { return nil }
        var exposures: [OxygenExposure] = []
        for id in ids {
            // Re-checked after the await: iCloud can delete a dive meanwhile.
            guard let dive = store.liveDive(id: id) else { continue }
            exposures.append(read[dive.persistentModelID] ?? oxygenExposure(for: dive))
        }
        return exposures
    }
}
