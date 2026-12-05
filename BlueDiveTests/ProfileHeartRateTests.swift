import Foundation
import DiveComputerKit
import Testing
@testable import BlueDive

/// Heart rate on the dive profile: the storage rule, the Bluetooth mapping, the file formats,
/// the chart line and tooltip, and the summary and CSV.
@MainActor
struct ProfileHeartRateTests {

    // MARK: Storage rules

    @Test func heartRateOfZeroOrAboveTheLimitIsNotAReading() {
        // Uwatec and Sporasub computers record 0 when no belt is paired.
        #expect(DiveProfilePoint(time: 1, depth: 10, heartRate: 0).heartRate == nil)
        #expect(DiveProfilePoint(time: 1, depth: 10, heartRate: -5).heartRate == nil)
        #expect(DiveProfilePoint(time: 1, depth: 10, heartRate: 251).heartRate == nil)
        #expect(DiveProfilePoint(time: 1, depth: 10, heartRate: .nan).heartRate == nil)
        #expect(DiveProfilePoint(time: 1, depth: 10, heartRate: 92).heartRate == 92)
        #expect(DiveProfilePoint(time: 1, depth: 10, heartRate: 250).heartRate == 250)
    }

    @Test func profilesStoredBeforeHeartRateDecodeWithout() throws {
        let old = #"[{"id":"7C1B6E2A-4D0E-4A8B-9D3A-1F2E3D4C5B6A","time":1,"depth":10,"events":[]}]"#
        let points = try JSONDecoder().decode([DiveProfilePoint].self, from: Data(old.utf8))
        #expect(points.first?.heartRate == nil)
    }

    @Test func heartRateSurvivesEncoding() throws {
        let point = DiveProfilePoint(time: 1, depth: 10, heartRate: 104)
        let decoded = try JSONDecoder().decode(DiveProfilePoint.self, from: JSONEncoder().encode(point))
        #expect(decoded.heartRate == 104)
    }

    @Test func aProfileWithoutOneStoresNoKey() throws {
        let json = try #require(String(data: JSONEncoder().encode(DiveProfilePoint(time: 1, depth: 10)), encoding: .utf8))
        #expect(!json.contains("heartRate"))
    }

    /// Profiles stored by a development build that kept a bearing still decode (unknown key).
    @Test func aStoredBearingKeyIsIgnored() throws {
        let stored = #"[{"id":"7C1B6E2A-4D0E-4A8B-9D3A-1F2E3D4C5B6A","time":1,"depth":10,"events":[],"heartRate":95,"bearing":215}]"#
        let points = try JSONDecoder().decode([DiveProfilePoint].self, from: Data(stored.utf8))
        #expect(points.first?.heartRate == 95)
    }

    // MARK: Bluetooth

    private func context(_ family: DeviceFamily = .uwatecSmart) -> DiveImportContext {
        DiveImportContext(deviceFamily: family, catalogComputerName: nil, connectedDeviceName: nil,
                          computerSerial: "00001234", filterUnusedTanks: false, importWeightUnit: "kg")
    }

    private func dive(_ profile: [ProfileSample]) -> DiveData {
        var data = DiveData(number: 1, datetime: Date(timeIntervalSince1970: 1_800_000_000),
                            maxDepth: 30, avgDepth: 15, divetime: 1800, temperature: 12)
        data.profile = profile
        return data
    }

    @Test func bluetoothKeepsOnlyTheReportedValues() {
        let data = dive([
            ProfileSample(time: 0, depth: 0, heartbeat: 0, reportedHeartbeat: 0),
            ProfileSample(time: 4, depth: 5, heartbeat: 98, reportedHeartbeat: 98),
            // Carried value only: nothing was reported in this interval.
            ProfileSample(time: 8, depth: 6, heartbeat: 98),
            ProfileSample(time: 12, depth: 6, heartbeat: 101, reportedHeartbeat: 101),
            ProfileSample(time: 16, depth: 6, heartbeat: 101),
        ])
        let points = DiveImportMapper.makeDive(from: data, diveNumber: 1, previousDiveEndTime: nil, diverName: "",
                                               context: context()).profileSamples
        #expect(points.map(\.heartRate) == [nil, 98, nil, 101, nil])
    }

    @Test func anEventPointAtTheSameTimeKeepsTheIntervalsHeartRate() {
        // A bookmark: the event point, then the interval's flush holding the heart rate.
        let data = dive([
            ProfileSample(time: 0, depth: 0),
            ProfileSample(time: 60, depth: 20, events: [.bookmark]),
            ProfileSample(time: 60, depth: 20, heartbeat: 110, reportedHeartbeat: 110),
        ])
        let points = DiveImportMapper.makeDive(from: data, diveNumber: 1, previousDiveEndTime: nil, diverName: "",
                                               context: context(.shearwaterPetrel)).profileSamples
        #expect(points.count == 2)
        #expect(points[1].heartRate == 110)
        #expect(points[1].events.contains(.bookmark))
    }

    @Test func aReDownloadFillsHeartRate() {
        let data = dive([ProfileSample(time: 0, depth: 0),
                         ProfileSample(time: 60, depth: 20, heartbeat: 95, reportedHeartbeat: 95)])
        let stored = DiveImportMapper.makeDive(from: dive([ProfileSample(time: 0, depth: 0),
                                                           ProfileSample(time: 60, depth: 20)]),
                                               diveNumber: 1, previousDiveEndTime: nil, diverName: "",
                                               context: context())
        #expect(stored.profileSamples.allSatisfy { $0.heartRate == nil })
        DiveImportMapper.merge(data, into: stored, context: context())
        #expect(stored.profileSamples.last?.heartRate == 95)
    }

    // MARK: BlueDive XML

    @Test func blueDiveXMLRoundTripKeepsHeartRate() throws {
        let dive = Dive(profileSamples: [DiveProfilePoint(time: 0, depth: 0),
                                         DiveProfilePoint(time: 1, depth: 12, heartRate: 104)])
        let xml = BlueDiveXMLExporter.generateXML(for: dive)
        #expect(xml.contains(#"heartRate="104.0""#))
        let parsed = try #require(BlueDiveXMLParser().parse(data: Data(xml.utf8))?.first)
        #expect(parsed.samples.map(\.heartRate) == [nil, 104])
        let imported = ContentView.makeDive(from: parsed)
        #expect(imported.profileSamples.map(\.heartRate) == [nil, 104])
    }

    @Test func blueDiveXMLWithoutTheAttributesGivesNil() throws {
        let xml = BlueDiveXMLExporter.generateXML(for: Dive(profileSamples: [DiveProfilePoint(time: 1, depth: 12)]))
        #expect(!xml.contains(" heartRate="))
        let parsed = try #require(BlueDiveXMLParser().parse(data: Data(xml.utf8))?.first)
        #expect(parsed.samples.allSatisfy { $0.heartRate == nil })
    }

    // MARK: UDDF

    @Test func uddfRoundTripKeepsHeartRate() throws {
        let dive = Dive(profileSamples: [DiveProfilePoint(time: 0, depth: 0),
                                         DiveProfilePoint(time: 1, depth: 12, heartRate: 104),
                                         DiveProfilePoint(time: 2, depth: 12, heartRate: 0)])
        let uddf = BlueDiveUDDFExporter.generateUDDF(for: dive)
        #expect(uddf.contains("<heartrate>104</heartrate>"))
        // A heart rate of 0 is not stored, so not written.
        #expect(!uddf.contains("<heartrate>0</heartrate>") && !uddf.contains("<heading>"))
        let parsed = try #require(UDDFXMLParser().parse(data: Data(uddf.utf8))?.first)
        #expect(parsed.samples.map(\.heartRate) == [nil, 104, nil])
        // Through to the dive the import stores.
        let imported = ContentView.makeDive(from: parsed)
        #expect(imported.profileSamples.map(\.heartRate) == [nil, 104, nil])
    }

    // MARK: Subsurface

    @Test func subsurfaceHeartRateIsForwardFilled() throws {
        // Subsurface writes heartbeat only when it changes (and never 0); it keeps the heart
        // rate from sample to sample, so an absent one is unchanged. Its bearing is not read.
        let xml = Data("""
        <divelog program='subsurface' version='3'><dives>\
        <dive number='1' date='2026-10-01' time='08:36:18' duration='3:00 min'>\
        <divecomputer model='Test'>\
        <sample time='0:00 min' depth='0.0 m' />\
        <sample time='1:00 min' depth='20.0 m' heartbeat='92' bearing='180' />\
        <sample time='2:00 min' depth='21.0 m' />\
        <sample time='3:00 min' depth='5.0 m' heartbeat='88' />\
        </divecomputer></dive></dives></divelog>
        """.utf8)
        let parsed = try #require(SubsurfaceXMLParser().parse(data: xml)?.first)
        #expect(parsed.samples.map(\.heartRate) == [nil, 92, 92, 88])
    }

    // MARK: Summary and Statistics CSV

    @Test func summaryIsTheMeanOfTheReadingsWithTheirRange() throws {
        let samples = [DiveProfilePoint(time: 0, depth: 0), DiveProfilePoint(time: 1, depth: 10, heartRate: 90),
                       DiveProfilePoint(time: 2, depth: 10, heartRate: 101), DiveProfilePoint(time: 3, depth: 5, heartRate: 110)]
        #expect(Dive.heartRateSummary(of: samples) == HeartRateSummary(minimum: 90, average: 301.0 / 3, maximum: 110))
        #expect(Dive.heartRateTrace(of: samples).range == 90...110)
        #expect(Dive.heartRateSummary(of: [DiveProfilePoint(time: 0, depth: 0)]) == nil)
    }

    @Test func aConstantHeartRateHasARangeOfItsOwnValue() {
        let samples = (0..<5).map { DiveProfilePoint(time: Double($0), depth: 10, heartRate: 190) }
        #expect(Dive.heartRateTrace(of: samples).range == 190...190)
    }

    /// Readings close together stay joined, even with samples without one between them; a gap
    /// of more than a minute (or 3 sample intervals) between readings ends a run.
    @Test func heartRateRunsBreakOnlyAtLongGaps() {
        // Samples every 4 s; a heart rate every other sample, then a 2-minute dropout.
        let step = 4.0 / 60
        var samples: [DiveProfilePoint] = []
        for i in 0..<10 { samples.append(DiveProfilePoint(time: Double(i) * step, depth: 10, heartRate: i % 2 == 0 ? 90 : nil)) }
        for i in 10..<40 { samples.append(DiveProfilePoint(time: Double(i) * step, depth: 10)) }
        for i in 40..<43 { samples.append(DiveProfilePoint(time: Double(i) * step, depth: 10, heartRate: 100)) }
        let runs = Dive.heartRateTrace(of: samples).runs.map { $0.map(\.value) }
        #expect(runs == [[90, 90, 90, 90, 90], [100, 100, 100]])
        #expect(Dive.heartRateTrace(of: [DiveProfilePoint(time: 0, depth: 0)]).runs.isEmpty)
    }

    /// The tooltip shows what the line shows: the latest reading inside a run (also on samples
    /// without one), nothing in a gap or outside the readings.
    @Test func heartRateAtACursorFollowsTheLine() {
        let step = 4.0 / 60
        let rates: [Double?] = [nil, 90, nil, 94]
        var samples = rates.enumerated().map { DiveProfilePoint(time: Double($0.offset) * step, depth: 10, heartRate: $0.element) }
        samples.append(DiveProfilePoint(time: 5, depth: 10, heartRate: 100))   // after a gap of about 4.8 min
        samples.append(DiveProfilePoint(time: 5 + step, depth: 10, heartRate: 102))
        let trace = Dive.heartRateTrace(of: samples)
        #expect(trace.value(at: 0) == nil)                 // before the first reading
        #expect(trace.value(at: 1 * step) == 90)
        #expect(trace.value(at: 2 * step) == 90)           // sample without one, inside the run
        #expect(trace.value(at: 3 * step) == 94)
        #expect(trace.value(at: 2) == nil)                 // in the gap
        #expect(trace.value(at: 5 + step / 2) == 100)
        #expect(trace.value(at: 6) == nil)                 // after the last reading
    }

    /// A lone reading (drawn as a dot) shows in the tooltip within half a sample interval of it.
    @Test func aLoneReadingShowsNearItsDot() {
        let samples = (0...20).map { DiveProfilePoint(time: Double($0) / 6, depth: 10, heartRate: $0 == 10 ? 99 : nil) }
        let trace = Dive.heartRateTrace(of: samples)
        #expect(trace.runs.count == 1 && trace.runs[0].count == 1)
        #expect(trace.value(at: 10.0 / 6) == 99)
        #expect(trace.value(at: 10.0 / 6 + 0.05) == 99)   // 3 s away, inside half the 10 s interval
        #expect(trace.value(at: 11.0 / 6) == nil)          // the next sample
    }

    /// Two merged dives: no line across the surface interval between them.
    @Test func heartRateRunsDoNotCrossAMergedSurfaceInterval() {
        let first = (0...10).map { DiveProfilePoint(time: Double($0), depth: 10, heartRate: 95) }
        let second = (0...10).map { DiveProfilePoint(time: 96 + Double($0), depth: 10, heartRate: 98) }
        #expect(Dive.heartRateTrace(of: first + second).runs.count == 2)
    }

    /// A computer logging every minute keeps its readings joined (3 intervals).
    @Test func slowSamplingKeepsItsReadingsJoined() {
        let samples = (0...10).map { DiveProfilePoint(time: Double($0), depth: 10, heartRate: $0 == 5 ? nil : 90) }
        #expect(Dive.heartRateTrace(of: samples).runs.count == 1)
    }

    @Test func statisticsCSVWritesTheHeartRateColumnsLast() throws {
        let labels = StatisticsCSVExport.Labels(headers: [], yes: "Yes", no: "No", rmvDecimals: 2)
        var withRate = StatisticsCSVRow.read(from: Dive(duration: 45), pressureUnit: .bar)
        withRate.heartRate = HeartRateSummary(minimum: 90, average: 107.6, maximum: 127)
        let without = StatisticsCSVRow.read(from: Dive(duration: 45), pressureUnit: .bar)
        let text = try #require(String(data: StatisticsCSVExport.build(rows: [withRate, without], labels: labels), encoding: .utf8))
        let lines = text.components(separatedBy: "\r\n").dropFirst().filter { !$0.isEmpty }
        #expect(lines.first?.hasSuffix(",108,90,127") == true)
        #expect(lines.last?.hasSuffix(",,,") == true)
        // Same number of cells with and without a heart rate.
        #expect(Set(lines.map { $0.components(separatedBy: ",").count }).count == 1)
    }

    // MARK: A tester's dive (private, outside the repository)

    /// A Scubapro G2 dive recorded with a heart rate belt, exported by BlueDive 2.3 with its raw
    /// dive computer bytes. Skipped when the file is absent. Checks aggregates only. Found next
    /// to the mapper fixtures (`DiveImportMapperFixtureTests`) when `BLUEDIVE_PARITY_DIR` is set
    /// (the macOS test host is sandboxed, so its home is not the tester's), else in the tester's
    /// home.
    nonisolated static let g2Export: URL = {
        let fixtures = ProcessInfo.processInfo.environment["BLUEDIVE_PARITY_DIR"].flatMap { $0.isEmpty ? nil : $0 }
            .map { URL(fileURLWithPath: $0).deletingLastPathComponent() }
            ?? PhotoReimportImportTests.testerHome.appendingPathComponent("BlueDive-Fixtures")
        return fixtures.appendingPathComponent("exports/g2-heartrate-2026-12-05.xml")
    }()

    @Test(.enabled(if: FileManager.default.fileExists(atPath: g2Export.path)))
    func scubaproG2HeartRateBelt() throws {
        let parsed = try #require(BlueDiveXMLParser().parse(data: Data(contentsOf: Self.g2Export))?.first)
        let raw = try #require(parsed.rawDiveComputerData)
        let data = try DiveParser.parse(family: .uwatecSmart, modelID: 0x32, data: raw, diveNumber: 1)
        let points = DiveImportMapper.makeDive(from: data, diveNumber: 1, previousDiveEndTime: nil, diverName: "",
                                               context: context()).profileSamples
        let rates = points.compactMap(\.heartRate)
        #expect(points.count > 700)
        #expect(rates.count == points.count)
        #expect(rates.allSatisfy { (40...200).contains($0) })
    }

    /// The tester's G2 dive, downloaded (raw bytes → mapper), exported and imported again as
    /// BlueDive XML and as UDDF: every heart rate reading comes back unchanged, at its time.
    @Test(.enabled(if: FileManager.default.fileExists(atPath: g2Export.path)))
    func scubaproG2HeartRateSurvivesExportAndImport() throws {
        let parsed = try #require(BlueDiveXMLParser().parse(data: Data(contentsOf: Self.g2Export))?.first)
        let raw = try #require(parsed.rawDiveComputerData)
        let data = try DiveParser.parse(family: .uwatecSmart, modelID: 0x32, data: raw, diveNumber: 1)
        let downloaded = DiveImportMapper.makeDive(from: data, diveNumber: 1, previousDiveEndTime: nil, diverName: "",
                                                   context: context())
        let expected = downloaded.profileSamples.compactMap { sample in sample.heartRate.map { (sample.time, $0) } }
        #expect(expected.count > 700)

        func readings(_ dive: Dive) -> [(Double, Double)] {
            dive.profileSamples.compactMap { sample in sample.heartRate.map { (sample.time, $0) } }
        }
        func sameReadings(_ a: [(Double, Double)], _ b: [(Double, Double)]) -> Bool {
            a.count == b.count && zip(a, b).allSatisfy { abs($0.0 - $1.0) < 1e-9 && $0.1 == $1.1 }
        }

        // BlueDive XML: lossless.
        let xml = BlueDiveXMLExporter.generateXML(for: downloaded)
        let fromXML = try #require(BlueDiveXMLParser().parse(data: Data(xml.utf8))?.first)
        #expect(sameReadings(readings(ContentView.makeDive(from: fromXML)), expected))

        // UDDF: times in seconds, heart rate in bpm.
        let uddf = BlueDiveUDDFExporter.generateUDDF(for: downloaded)
        let fromUDDF = try #require(UDDFXMLParser().parse(data: Data(uddf.utf8))?.first)
        #expect(sameReadings(readings(ContentView.makeDive(from: fromUDDF)), expected))

        // The summary the Overview tile, the PDF and the CSV show is the same after both.
        let summary = Dive.heartRateSummary(of: downloaded.profileSamples)
        #expect(summary != nil)
        #expect(Dive.heartRateSummary(of: ContentView.makeDive(from: fromXML).profileSamples) == summary)
        #expect(Dive.heartRateSummary(of: ContentView.makeDive(from: fromUDDF).profileSamples) == summary)
    }
}
