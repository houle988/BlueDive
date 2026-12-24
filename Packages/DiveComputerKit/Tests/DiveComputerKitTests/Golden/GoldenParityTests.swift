import Foundation
import Testing
import CLibDiveComputer
@testable import DiveComputerKit

/// Private golden files produced by the old LibDCSwift (Docs/GOLDEN_FORMAT.md).
/// Set `DCK_GOLDEN_DIR` (e.g. `~/BlueDive-Fixtures/golden`) to run the parity tests;
/// they are skipped when it is unset.
enum GoldenFixtures {
    static var directory: URL? {
        guard let path = ProcessInfo.processInfo.environment["DCK_GOLDEN_DIR"], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
    }

    static var files: [URL] {
        guard let directory,
              let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return [] }
        return names.filter { $0.hasSuffix(".json") && $0 != "manifest.json" }.sorted()
            .map { directory.appendingPathComponent($0) }
    }

    /// Pins the time zone the goldens were produced in (the parser reads local time).
    static func pinTimeZone() throws {
        guard let directory else { return }
        let manifest = try JSONSerialization.jsonObject(
            with: Data(contentsOf: directory.appendingPathComponent("manifest.json"))) as? [String: Any]
        guard let identifier = manifest?["timeZone"] as? String, let zone = TimeZone(identifier: identifier) else {
            throw GoldenError.badManifest
        }
        setenv("TZ", identifier, 1)
        tzset()
        NSTimeZone.default = zone
    }

    enum GoldenError: Error { case badManifest, badFile(String) }
}

@Suite(.enabled(if: GoldenFixtures.directory != nil, "Set DCK_GOLDEN_DIR to run golden parity tests"))
struct GoldenParityTests {

    init() throws { try GoldenFixtures.pinTimeZone() }

    /// Byte-for-byte parity of the parser output with the old library, zero tolerance.
    @Test(arguments: GoldenFixtures.files)
    func matchesGolden(_ file: URL) throws {
        let golden = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
        guard let golden, let input = golden["input"] as? [String: Any],
              let familyRaw = input["family"] as? String, let family = DeviceFamily(rawValue: familyRaw),
              let modelID = (input["modelID"] as? NSNumber)?.uint32Value,
              let rawBase64 = input["rawData"] as? String, let raw = Data(base64Encoded: rawBase64)
        else { throw GoldenFixtures.GoldenError.badFile(file.lastPathComponent) }

        let produced: GValue
        let expectedKey: String
        do {
            produced = GoldenEncoding.encode(try DiveParser.parse(family: family, modelID: modelID, data: raw, diveNumber: 1))
            expectedKey = "output"
        } catch {
            produced = GoldenEncoding.encodeError(error)
            expectedKey = "error"
        }
        var expected = golden[expectedKey] ?? NSNull()
        var actual = try JSONSerialization.jsonObject(with: Data(produced.render().utf8), options: .fragmentsAllowed)
        if expectedKey == "output" {
            actual = GoldenDiff.applyAcceptedDeviations(expected: expected, actual: actual)
            if family == .suuntoEonSteel {
                (expected, actual) = GoldenDiff.eonSteelDecoSample(expected: expected, actual: actual)
            }
        }
        if let difference = GoldenDiff.first(expected, actual, path: expectedKey) {
            Issue.record("\(file.lastPathComponent) (\(input["computerName"] ?? "")): \(difference)")
        }
    }
}

/// First difference between two JSON values, as "path: expected … got …".
enum GoldenDiff {

    /// Accepted differences from the old library (Docs/GOLDEN_FORMAT.md, "Accepted
    /// deviations"; the EON Steel deco sample is `eonSteelDecoSample`): `gasMixCount` /
    /// `tankCount` are nil when the computer does not report them, where the old library stored
    /// 0. Neither value is read by the app.
    static func applyAcceptedDeviations(expected: Any, actual: Any) -> Any {
        guard let expected = expected as? [String: Any], var actual = actual as? [String: Any] else { return actual }
        for key in ["gasMixCount", "tankCount"] {
            if (expected[key] as? NSNumber)?.intValue == 0, actual[key] is NSNull {
                actual[key] = expected[key]
            }
        }
        return actual
    }

    /// Suunto EON Steel family, libdivecomputer `bc5582c` (owner decision 2026-12-12,
    /// Docs/GOLDEN_FORMAT.md, "Accepted deviations"): safety and deep stops are reported in the
    /// deco sample instead of events. `SampleAccumulator` turns them back into events, but at the
    /// sample where the state changed (the old events had their own times, up to a sample
    /// interval earlier), without the mandatory flag, and without a stop that ended within one
    /// sample interval, so stop events (and the golden's event-only points carrying them) are left
    /// out of the comparison on both sides, provided the produced profile has no more of them than
    /// the golden (`SampleAccumulatorTests.stopDecoTypesBecomeEvents` covers them). The NDL is not
    /// reported while a stop is active: a golden NDL is accepted as missing only on a produced
    /// sample inside a produced stop. The computer's TTS is reported on every sample (a golden TTS
    /// of 0 is accepted as the produced value). Every other field is still compared.
    static func eonSteelDecoSample(expected: Any, actual: Any) -> (expected: Any, actual: Any) {
        guard var expected = expected as? [String: Any], let goldenProfile = expected["profile"] as? [[String: Any]],
              var actual = actual as? [String: Any], let producedProfile = actual["profile"] as? [[String: Any]]
        else { return (expected, actual) }
        let stopEvents: Set<String> = ["safetyStop", "safetyStopMandatory", "deepStop"]
        func stopCount(_ profile: [[String: Any]]) -> Int {
            profile.reduce(0) { $0 + ($1["events"] as? [String] ?? []).filter(stopEvents.contains).count }
        }
        // More produced stop events than the golden's is a regression: leave them in, so it shows.
        guard stopCount(producedProfile) <= stopCount(goldenProfile) else { return (expected, actual) }

        // Whether each produced point is inside a stop: each stop event enters or leaves its stop.
        var inSafetyStop = false, inDeepStop = false
        let producedInStop: [Bool] = producedProfile.map { point in
            let events = point["events"] as? [String] ?? []
            if events.contains("safetyStop") { inSafetyStop.toggle() }
            if events.contains("deepStop") { inDeepStop.toggle() }
            return inSafetyStop || inDeepStop
        }
        func withoutStops(_ profile: [[String: Any]]) -> [(point: [String: Any], index: Int)] {
            var kept: [(point: [String: Any], index: Int)] = []
            for (index, var point) in profile.enumerated() {
                let events = point["events"] as? [String] ?? []
                let remaining = events.filter { !stopEvents.contains($0) }
                let isEventOnlyPoint = index + 1 < profile.count
                    && (profile[index + 1]["time"] as? String) == (point["time"] as? String)
                if remaining.isEmpty, events.count != remaining.count, isEventOnlyPoint { continue }
                point["events"] = remaining
                kept.append((point, index))
            }
            return kept
        }
        var golden = withoutStops(goldenProfile).map(\.point)
        let produced = withoutStops(producedProfile)
        if golden.count == produced.count {
            for index in golden.indices {
                let point = produced[index].point
                if (golden[index]["tts"] as? NSNumber)?.intValue == 0, point["tts"] is NSNumber {
                    golden[index]["tts"] = point["tts"]
                }
                if golden[index]["ndl"] is NSNumber, point["ndl"] is NSNull, producedInStop[produced[index].index] {
                    golden[index]["ndl"] = NSNull()
                }
            }
        }
        expected["profile"] = golden
        actual["profile"] = produced.map(\.point)
        return (expected, actual)
    }

    static func first(_ expected: Any, _ actual: Any, path: String) -> String? {
        switch (expected, actual) {
        case let (e as [String: Any], a as [String: Any]):
            for key in Set(e.keys).union(a.keys).sorted() {
                guard let ev = e[key] else { return "\(path).\(key): unexpected key" }
                guard let av = a[key] else { return "\(path).\(key): missing" }
                if let d = first(ev, av, path: "\(path).\(key)") { return d }
            }
            return nil
        case let (e as [Any], a as [Any]):
            if e.count != a.count { return "\(path): expected \(e.count) elements, got \(a.count)" }
            for (index, pair) in zip(e, a).enumerated() {
                if let d = first(pair.0, pair.1, path: "\(path)[\(index)]") { return d }
            }
            return nil
        default:
            let e = expected as AnyObject, a = actual as AnyObject
            return e.isEqual(a) ? nil : "\(path): expected \(expected), got \(actual)"
        }
    }
}

/// `DiveParser.clockTime` reads the same start as `parse`, for every golden dive.
@Suite(.enabled(if: GoldenFixtures.directory != nil, "Set DCK_GOLDEN_DIR to run golden parity tests"))
struct GoldenClockTimeTests {

    init() throws { try GoldenFixtures.pinTimeZone() }

    @Test(arguments: GoldenFixtures.files)
    func clockTimeMatchesParse(_ file: URL) throws {
        let golden = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
        guard let input = golden?["input"] as? [String: Any],
              let familyRaw = input["family"] as? String, let family = DeviceFamily(rawValue: familyRaw),
              let modelID = (input["modelID"] as? NSNumber)?.uint32Value,
              let rawBase64 = input["rawData"] as? String, let raw = Data(base64Encoded: rawBase64)
        else { throw GoldenFixtures.GoldenError.badFile(file.lastPathComponent) }
        guard let parsed = try? DiveParser.parse(family: family, modelID: modelID, data: raw, diveNumber: 1) else { return }
        // A bare EON Steel file (no download prefix; e.g. goldens made from MacDive's data) has no
        // clock time: `parse` reads the file's bytes as a date, `clockTime` refuses it.
        if DiveParser.clockMissingFromData(family: family, data: raw) {
            #expect(throws: ParseError.self) { try DiveParser.clockTime(family: family, modelID: modelID, data: raw) }
            return
        }
        let clock = try DiveParser.clockTime(family: family, modelID: modelID, data: raw)
        #expect(DiveParser.localDate(Self.datetime(clock)) == parsed.datetime, "\(file.lastPathComponent)")
    }

    private static func datetime(_ clock: DiveClockTime) -> dc_datetime_t {
        dc_datetime_t(year: Int32(clock.year), month: Int32(clock.month), day: Int32(clock.day),
                      hour: Int32(clock.hour), minute: Int32(clock.minute), second: Int32(clock.second),
                      timezone: clock.reportedUTCOffsetSeconds.map { Int32($0) } ?? DiveClockTime.noTimeZone)
    }
}
