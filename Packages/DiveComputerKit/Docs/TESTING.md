# DiveComputerKit — tests, BLE logs, device matrix

As of 2026-11-19. Linked from `START_HERE.md`.

## Running the tests

All suites use Swift Testing. Those that need private data are **skipped** (not failed) when their environment variable is unset or empty; the data lives in `~/BlueDive-Fixtures` (`START_HERE.md`), never in the repository.

**Package unit tests** (no private data, seconds):

```
cd Packages/DiveComputerKit && swift test
```

**Golden parser parity**, one run per fixture set (each set has its own `manifest.json`, whose `timeZone` the suite pins with `TZ` and `NSTimeZone.default` before parsing):

```
cd Packages/DiveComputerKit
for d in ~/BlueDive-Fixtures/golden*; do echo "== $d"; DCK_GOLDEN_DIR="$d" swift test --filter GoldenParityTests; done
```

Expected folder layout (`Golden/GoldenParityTests.swift`): `manifest.json` plus one `*.json` per dive (`<serial>_<sha16>.json`), each with `input` (`family`, `modelID`, base64 `rawData`, …) and either `output` or `error`; schema and canonical rendering in `GOLDEN_FORMAT.md`. Every file is a separate test case, compared byte for byte after the accepted deviations. Expected on 2026-11-19, in the order the loop prints the sets (shell glob order of the folder names; labels from `GOLDEN_FORMAT.md`, "Parity results"): main 87, CCR 1, i300C 78, Perdix 3 second set 30, Peregrine (export) 16, Peregrine (Bluetooth) 52, Petrel 1, MacDive logbook 801 cases, all passing.

**Mapper fixture and mapper unit tests** (app target, macOS destination):

```
TEST_RUNNER_BLUEDIVE_PARITY_DIR=~/BlueDive-Fixtures/mapper-parity \
xcodebuild test -project BlueDive.xcodeproj -scheme BlueDive -destination 'platform=macOS' \
  -only-testing:BlueDiveTests/DiveImportMapperTests \
  -only-testing:BlueDiveTests/DiveImportMapperFixtureTests
```

The commands use Xcode's `BlueDive` scheme: no shared scheme is committed, so Xcode creates it automatically when the project is first opened.

xcodebuild passes `TEST_RUNNER_<NAME>` to the test process as `<NAME>`; in Xcode, set `BLUEDIVE_PARITY_DIR` in the scheme's Test environment instead. Expected layout (`BlueDiveTests/DiveImportMapperFixtureTests.swift`): one subfolder per computer holding `export.bluedive` (BlueDive XML with the dives' raw dive bytes and fingerprints; made by the former LibDCSwift version, now used only as real dives) and `fingerprints.bluedive` (Fingerprint XML; its first `<device>` gives `familyID`, `modelID`, `serial`). Subfolders without `export.bluedive` are ignored. The comparison with the former version's exports (`newDivesMatchTheFormerVersion`) was removed on 2026-12-05 once every user had moved to DiveComputerKit (owner decision); the suite now checks that a re-download merged into the dive it created changes nothing, tank IDs included, on each computer's real dives. It runs serialized; the Shearwater CCR folder (`Petrel 3 CCR`) also checks the dive's tanks against its export, made after the CCR gas fix (DECISIONS.md L10). The same folder's parent also locates the private Scubapro G2 heart rate fixture (`ProfileHeartRateTests`, `exports/g2-heartrate-2026-12-05.xml`). Also useful after a mapper change: `-only-testing:BlueDiveTests/ProfileTimeTests -only-testing:BlueDiveTests/DiveDurationTests -only-testing:BlueDiveTests/ProfileHeartRateTests` (no private data needed except the G2 fixture test).

App tests that read a real file from the tester's home (`testerHome`: `SIMULATOR_HOST_HOME`, else `NSHomeDirectory()`) need the real home passed on **My Mac**: the macOS test host runs in the app's sandbox, whose home is its container, so `DatabaseRestoreTests/cleanStoreFromARealBackup` (`~/BlueDive-Fixtures/restore/BlueDive Backup`) and `PhotoReimportImportTests/manualTestSetGivesTheExpectedResults` (`~/BlueDive-Fixtures/photo-reimport`, see its `README.txt`) are otherwise silently skipped. Add `TEST_RUNNER_SIMULATOR_HOST_HOME=$HOME` to the xcodebuild command (in Xcode, set `SIMULATOR_HOST_HOME` in the scheme's Test environment), e.g.:

```
TEST_RUNNER_SIMULATOR_HOST_HOME=$HOME xcodebuild test -project BlueDive.xcodeproj -scheme BlueDive -destination 'platform=macOS' \
  -only-testing:BlueDiveTests/DatabaseRestoreTests -only-testing:BlueDiveTests/PhotoReimportImportTests
```

The other photo tests, which read `~/Downloads/DiveBlueImages`, find their files without it, as the container links its `Downloads` folder to the real one, but passing it does no harm.

Build both an iOS destination and **My Mac** for any change (CLAUDE.md). If xcodebuild seems to run an old build (a changed test does not behave as edited), `touch` the edited file or clean the build folder and run again.

## Test inventory

Package (`Packages/DiveComputerKit/Tests/DiveComputerKitTests/`):

| Suite (file) | Covers |
|---|---|
| `LibraryBuildTests` (`LibraryBuildTests.swift`) | The vendored C library builds and links: `dc_version` is 0.10.0, the shim's `DC_IOCTL_BLE_*` values, BLE descriptors exist, `dc_custom_open` links |
| `CatalogConsistencyTests` (`CatalogTests.swift`) | `legacyFamiliesAreKept`: the old library's 16 families are a prefix of `DeviceFamily.allCases` (unchanged, in order, new ones appended), raw values and `dcFamily` values unique; `legacyModelsAreKept`: every old-catalog model (minus the non-BLE models, Q4) still listed with the same name, family and model number, in the same relative order, each (family, model) still resolving to the same first name, new models allowed; unique names; every model has a BLE descriptor; every BLE descriptor is in the catalog (upstream-sync tripwire); `legacyServiceUUIDsAreKept`: the old 14 service UUIDs kept (case-insensitive), new ones allowed, all lowercased, no duplicate (`ADDING_A_DIVE_COMPUTER.md`) |
| `LegacyCatalogCheckTests` (`CatalogTests.swift`) | The prefix, subsequence and superset checks behind those tests, on made-up catalogs: additions (models anywhere, families appended) pass; a removed, renamed, changed or moved model, a new sibling listed before a shared model number, a removed UUID, and a removed, renamed, reordered, inserted or duplicated family fail |
| `NameResolutionTests` (`CatalogTests.swift`) | `resolve` and `displayName` give the old library's result for every name in `Fixtures/ble-name-samples.json` (recorded in `legacy-catalog.json`; L1), except the Halcyon Symbios names in `correctedResolutions`, which resolve to their own model (L19); `halcyonModelFromName` tests that rule. Names of devices known not to be dive computers (L22) are never resolved and keep their own name (`sonosSpeakerNamesAreNotResolved`), while Oceans names close to them still resolve (`oceansNamesNotShapedLikeSonosStillResolve`) |
| `ServiceCatalogTests` (`CatalogTests.swift`) | Short-form service UUIDs ("FEFB", "FCEF") match; GATT 0x1801 loses to a dive-computer service; the Microchip and Deep Six services are known (L21) |
| `SampleAccumulatorTests` (`ParserTests.swift`) | The profile state machine with scripted sample streams: intervals, events, pressures, `reportedRBT` vs `rbt`, `reportedHeartbeat` vs the carried `heartbeat`, Uwatec default RBT, voted/sensor PPO₂, gas-change synthesis, setpoints (per-sample and change-only), locations, deco and CNS, safety and deep stop events from the deco state, a deep stop with a ceiling as a deco stop (EON Steel family only) |
| `FieldRuleTests` (`ParserTests.swift`) | Average-depth trapezoid, Shearwater PNF detection, setpoint families, deco-model descriptions, event mapping, garbage data fails |
| `PacketQueueTests` (`TransportSessionTests.swift`) | Notification boundaries, partial reads, purge of the partial rest |
| `CharacteristicSelectionTests` (`TransportSessionTests.swift`) | Vendor service over Nordic UART and over Microchip's Transparent UART (L21), ignored firmware/unknown services, two-pass write/notify selection, Halcyon Symbios direction tables, Telit Terminal I/O layout (credit characteristics never used for data; no handshake on the u-blox OSTC), u-blox credits never used for data, Microchip Transparent UART directions and its non-data characteristics (control point, Air Patch, connection parameters), Deep Six single characteristic, the Pelagic layout, Microchip and Deep Six services preferred (L21) |
| `TerminalIOCreditsTests` (`TransportSessionTests.swift`) | Telit credit grants: the initial 254, top-up at 32 or fewer, one grant at a time, a refused grant asked again |
| `ScanListingLogTests` | The `[BLE SCAN] Listed:` and `also advertises:` lines (`ScanListingLog`, `DECISIONS.md` L20), which line a packet gets (`ScanLogTracker`: the whole line once per device, then only added services, again after a reset), the manufacturer company identifier, and `BLENameResolver.matchedRule`: the step named for sample names; for every sample name (`legacy-catalog.json`'s resolutions, recorded from `ble-name-samples.json`), a rule exactly when the name resolves, naming the step `resolve` used and giving its model |
| `DiscoveryTableTests` | The scan list's rule (`DiscoveryTable`, advertised and already-connected peripherals, `DECISIONS.md` L9): a name is required, the filter is asked only for a new identifier, a refresh is not published, sorted by name, cleared |
| `IOStreamTests` (`TransportSessionTests.swift`) | The `@convention(c)` callbacks through real `dc_iostream_*` calls over `FakeLink`: read/write status mapping, timeout and purge forwarding, `GET_NAME`, `CHARACTERISTIC_READ`, the Pelagic PIN / access-code ioctls with a fake provider |
| `DownloadDecisionTests` (`TransportSessionTests.swift`) | The outcome table (SUCCESS and PROTOCOL rows, failures), the clock-sync rule, timezone in seconds, the backup outcome and serial matching, the clock result carried in outcomes |
| `SessionTests` (`TransportSessionTests.swift`) | Whole `DeviceSession`s over `FakeLink` with real backends: connection failure closes the link, unsupported name, silent device times out, the Oceanic retry purges before resending (L5), cancel during a download; backup computers (L11, scripted Shearwater replies): stop after the serial and set the clock, nothing written with clock sync off, another serial downloaded as usual, no libdivecomputer error logged, no fingerprint applied, cancel during a backup session. Serialized (`@Suite(.serialized)`): some tests observe the shared `DiveComputerLog` |
| `GoldenParityTests` (`Golden/`) | Parser output byte-identical to the old library (private, `DCK_GOLDEN_DIR`); `GoldenEncoding.swift` / `Canonical.swift` are the canonical encoder, `GoldenDiff.applyAcceptedDeviations` the accepted deviations |

App (`BlueDiveTests/`):

| Suite | Covers |
|---|---|
| `DiveImportMapperFixtureTests` | Every fixture dive's raw bytes → `DiveParser` → `DiveImportMapper.makeDive`; merging the same download back changes nothing, tank IDs included (private, `BLUEDIVE_PARITY_DIR`). The former comparison with the LibDCSwift version's exports was removed on 2026-12-05 |
| `DiveImportMapperTests` | What the fixtures do not reach: computer-name fallbacks, serial and weight unit from the context, "Filter unused tanks" on/off and per family, merge keeps user fields and tank IDs (every tank path, count changes), gas references when a mix could not be read (L4) |
| `KnownDeviceStoreTests` | The known-device list (`DeviceStorage`, `com.libdc.storedDevices`) keeps entries it cannot decode (a newer build's family): read skips them in order, `storeDevice` / `updateDeviceSerial` / `removeDevice` keep them, a write for the same `uuid` replaces one, `removeDevice` of its `uuid` removes it; a fully readable list is written with the same encoder as before, so it is the same JSON value as the former format (key order may vary between writes, as it always did); an unknown entry is written after the readable ones, wherever it was read; malformed elements (not an object with a string `uuid`) are dropped on the next write; a corrupt blob reads as nil (own `UserDefaults` suite, made-up devices) |
| `ProfileTimeTests` | TTS/RBT storage rules, the Bluetooth mapping (seconds → minutes, RBT only where reported), re-download, BlueDive XML / Subsurface / UDDF |
| `DiveDurationTests` | Duration rules, including `DiveImportMapper.applyDuration` (computer time vs last sample) |

Not implemented: trace replay (`DCK_TRACE_DIR`) and an authentication replay for the i330R/DSX (`DECISIONS.md` Q3, O2).

## Reading a BLE diagnostic log

**Producing one.** Settings → Bluetooth Import → **BLE Diagnostic Logging** (`BluetoothSettingsView`, `BLEDiagnosticSession`). It turns itself off 24 hours after it is enabled (`BLEDiagnosticSession.autoOffInterval`). Each Bluetooth session while it is on (a search, then a connection and its download; a direct connection to a known device) writes `Documents/BlueDive_BLE_yyyy-MM-dd_HHmmss.log` (`BLEDiagnosticSession.start()` prunes the older files to the five newest just before creating the new one, so up to six exist: five previous logs plus the current one). The user shares the newest with **Save Diagnostic Log** (Settings → Bluetooth Import, or the scanner's error screen) and any other kept one from **Earlier Diagnostic Logs** below it (Settings only; on iOS the Documents folder is not shown in Files). Logs contain serial numbers, device names and complete dive data: they are private, kept in `~/BlueDive-Fixtures/traces` at most, and never committed or quoted in the repository.

**Line format.** A header (`BlueDive BLE Diagnostic Log`, `Started: …`), then:

- log lines: `[<Unix time, 3 decimals>] [<level>] [<category>] <message>` — level `🔍 DEBUG`, `ℹ️ INFO`, `⚠️ WARN`, `❌ ERROR`; category = the Swift file that logged (`BLEPeripheralLink`, `BLECentral`, `DeviceSession`, `DCIOStream`, `DCIOControl`, the app's `BluetoothScannerView+BLE` …) or `libdivecomputer`;
- packets: `[<time>] [INBOUND]` or `[OUTBOUND]` `<characteristic UUID> (<n> bytes)` followed by a hex dump (16 bytes per line).

**Message prefixes** (in the message, after the category): `[BLE SCAN]` (a device the scan lists: `Listed:` with what it advertised and the name rule that listed it, `… also advertises:` for services a later packet adds, `DECISIONS.md` L20; `Already connected to the system:` for one listed without advertising, `DECISIONS.md` L9, with its rule), `[BLE CONNECT]` (retrieve, open, connect, chosen service, notifications, ready, close), `[BLE DISCOVER]` (services, then each characteristic with its properties), `[BLE READ]` (read timeouts, late values, purge, `Slow reply: <s> s (<n> bytes)` for data that took 3 s or more, `DECISIONS.md` L17), `[BLE WRITE]` (not ready, not confirmed, errors), `[BLE NOTIFY]`, `[BLE IOCTL]` (PIN, access code, characteristic read, unsupported request), `[BLE TIMEOUT]` (libdivecomputer changing the read timeout), `[DISCONNECT]`; from the app `[Serial check]`, `[DeviceStorage]`, `[Reassociation]`, `[Known device]` (connecting to a stored device by its identifier, or finding it under a new one); from libdivecomputer `[libdc ERROR|WARNING|INFO|DEBUG|TRACE] <file>:<line> (<function>): <message>`. The session's own lines have no bracket prefix ("dc_device_open attempt N failed", "Fingerprint <hex> for <serial>: DC_STATUS_SUCCESS", "No fingerprint for …", "Dive skipped", "Download ended with …", "Clock synchronized", "Session ended: …"). Only lines logged through `DiveComputerLog` reach the file: what the app logs with its own `Self.logger` (`os.Logger`, e.g. the `[BLE] …` lines in `BluetoothScannerView+BLE.swift`) goes to the system log only and never appears in the diagnostic file.

**Reading a scan (`DECISIONS.md` L20).** To find out what a device listed as a dive computer really is: turn on BLE Diagnostic Logging, open Search Devices near it, wait about 30 s, Cancel, then save the log straight away (a later search or connection writes a newer file; the scan's file then stays under **Earlier Diagnostic Logs**). Each listed device has one `[BLE SCAN] Listed: <name> <uuid>` line per scan (also a device still listed from before logging began): its GAP name (the name the system cached; the list shows it before the advertised one), advertised name, RSSI, connectable, advertised services (`(dive computer service)` marks one in `BLEServiceCatalog`), manufacturer data (Bluetooth SIG company identifier and length only, e.g. `company 0x004C` Apple, `0x0006` Microsoft), and `rule <step> → <catalog model>` (`BLENameResolver.matchedRule`; `none for this name` when only the app's filter listed it, e.g. a stored identifier, or when the device was listed under another name). A device the scan does not list is never logged; a nearby device wrongly listed is, with its names (that is the point). A false match typically shows a short name rule (`pattern 'S1' (prefix)`, `prefix table 'Smart'`), no dive computer service and a consumer company identifier.

**A healthy session**, in order: `Session for <name> <uuid>: model …` → `[BLE CONNECT] Opening …` / `… found in this scan` or `retrieved from the system` → `Connect requested` → `Connected` → `[BLE DISCOVER] Services: …` and the characteristics → `[BLE CONNECT] Service <uuid>, write <uuid>, notify <uuid>` (the chosen service and characteristics) → `[BLE CONNECT] Notifications enabled after …` → `Ready` → libdivecomputer's open (`[libdc INFO] … Purge: direction=3`, the first `[OUTBOUND]` / `[INBOUND]` packets) → `Fingerprint <hex> for <serial>: DC_STATUS_SUCCESS` or `No fingerprint for …` (DEVINFO) → the download (packets, progress) → `Download ended with DC_STATUS_SUCCESS after N dives …` → the close (the protocol's exit command, the `closeFlush`) → `[BLE CONNECT] Closing …` → `[DISCONNECT] …`.

**Known benign noise:** `Purge: direction=3` (libdivecomputer logs every purge; 13 families purge at every open attempt); OSTC (`hw_ostc3.c`) `Unexpected empty header found.` once per empty logbook slot; `[BLE TIMEOUT]` changes; on the i300C, a first read that waits the 5 s first-read floor.

**Purge revert rule (`DECISIONS.md` L5).** A `[BLE READ] Purge: N unread bytes discarded after …` line followed by a read timeout, near a failure that did not happen in a 2.2 build made before `d09f8a3` (2026-11-14, the purge change; the device answered late and ignored the resend), points at `d09f8a3`: revert that commit alone (with a device test), not the libdivecomputer sync. The first 2.2 beta builds (165) predate the purge change, so a regression seen in every 2.2 build points to the engine cutover (`786a2ce`), not to the purge.

## Simulating a download timeout (Debug builds)

A download that ends in a timeout after some dives keeps those dives without moving the watermark (`DECISIONS.md` L17). A real computer rarely does that on demand (walking away or switching it off ends with a lost connection instead), so Debug builds have a switch: in Xcode, Edit Scheme → Run → Arguments, add `-simulateDownloadTimeoutAfterDives N` (N ≥ 1) and tick it. With any computer, the session then stops after N delivered dives and reports a timeout (`SessionRequest.simulatedTimeoutAfterDives`, compiled only with `DEBUG`; the app reads the argument in `BluetoothScannerView+BLE`, `applyingDebugLaunchArguments`). The log shows `DEBUG: -simulateDownloadTimeoutAfterDives N is on`, then `DEBUG: simulated timeout after N dive(s)` and `Download ended with DC_STATUS_TIMEOUT after N dives`.

**Test:** Download All with a date limit covering at least N + 1 dives: the import alert says "Sync was incomplete" and N dives are imported. Then untick the argument (it applies to every download of that launch) and run a normal download: the dives that did not arrive come in (with no earlier watermark for that computer, the rest of its history too) and the imported ones are skipped as duplicates, which shows the watermark did not move. The clock is not set after a timeout; this is visible only with Sync device clock on. Expected too: no `DeviceFingerprint` record is written (the log says "partial download, watermark kept"), so "Last synced" does not move, and a computer whose first download ends partial is not listed in Known Devices until a download completes (`DECISIONS.md` L17).

## Device test matrix

"Device" = a real download with the current DiveComputerKit; "golden" = the parser only, against files the old library produced (no transport). Beta results are from build 2.2 (165 and later).

| Model | Family | How verified | Date | Result | Notes |
|---|---|---|---|---|---|
| Shearwater Perdix 2 | shearwaterPetrel | Owner's unit, device; golden | 2026-11-06 cutover; 2026-11-13/14; 2026-11-20 | OK | Downloads after the purge change, protocol V1; nothing dropped by purges. libdivecomputer `0194f09` (2026-11-20): incremental sync identical to the 2.2 build (same command sequence, no new dives); Download All Dives read 3 manifest pages and 105 dives, all merged, no deleted record in the manifest (the fixed case is not exercised by this unit). 2026-11-22, macOS, held by LightBlue (`DECISIONS.md` L9): listed through `[BLE SCAN]` (not listed before the change), opened and downloading over the shared link until cancelled; the cancel's exit command also disconnected LightBlue |
| Shearwater Perdix 3 | shearwaterPetrel | Owner's unit, device; golden | 2026-11-06; 2026-11-13/14 | OK | Downloads after the purge change, protocol V2; cancel tested at cutover |
| Shearwater Peregrine | shearwaterPetrel | Owner's unit, device at cutover; golden (two sets from that unit: one from an export, one downloaded over Bluetooth) | 2026-11-06 | OK | |
| Aqualung i300C | oceanicAtom2 | Owner's test unit, device; golden | 2026-11-06; 2026-11-13/14; 2026-11-22 | OK | Open, first-read floor and retry purges; cancel mid-answer led to the close quiet wait. 2026-11-22, macOS, bonded at the OS level (`DECISIONS.md` L9): while held by LightBlue, listed through `[BLE SCAN]` (GAP name resolves to the i300C) and downloading until cancelled; once LightBlue disconnected, found again through its advertisement and downloading until cancelled; a complete download while LightBlue held it (idle): 7 dives imported, no read or write error, watermark saved. 2026-11-22, iPadOS, connected by the system through its pairing (no app): listed through `[BLE SCAN]`, opened and downloading until cancelled |
| Aqualung i300C (×2, one set to imperial units) | oceanicAtom2 | A beta tester, device | 2026-11-11 | OK | Pairing with access code, cutoff, new dives only, Download All merge |
| Mares Puck Pro via Bluelink Pro | maresIconHD | A beta tester, device | 2026-11-11 | OK | Before the purge change; a Mares trace with it is still wanted (retry-purge family) |
| Shearwater Petrel 3 (CCR) | shearwaterPetrel | A beta tester, device; golden (1 CCR dive) | 2026-11-11 | OK | |
| Shearwater Petrel 2 | shearwaterPetrel | Golden only (1 CCR deco dive) | 2026-11-03 | Pass | |
| Heinrichs Weikamp OSTC Plus ("OSTC+ BLE") | hwOstc3 | A beta tester, device | 2.1: failed; 2.2: OK; trace 2026-11-18 | OK on 2.2 | 2.1 (old library) failed with an IO error at open. The trace shows the u-blox service `2456E1B9-…D701` with one characteristic `…D703` for both write and notify, firmware 3.38, the open-time purge OK. OSTCs on the Telit/Stollmann service (`FEFB`) are untested: they now get the Terminal I/O credit handshake (`DECISIONS.md` L13), which this u-blox unit does not use |
| Halcyon Symbios Handset | halcyonSymbios | A beta tester, device | 2.2: failed; 2.3: OK, 2026-11-30; 2026-12-04 (11 s and 12 s settle wait); 2026-12-27 to 31 (no wait, the maintainer's driver patches) | OK on 2.3 | 2.2 timed out on the first command with 0 dives (BLE trace): the reply was read from the wrong characteristic. Works with the …0101 write / …0201 read fix (`DECISIONS.md` L12). Every download that ran past about 10 s after connecting then stalled; with the settle wait before the first command (`DECISIONS.md` L17) Download All ran 12.2–23.2 s after connecting with no stall. Since 2026-12-31, no wait and a local driver patch: 7 downloads with the final patch set, 4 stalls at about 10 s, each recovered in about 2 s (`UPSTREAM.md` "Local patch"); after a libdivecomputer sync, re-test a Symbios download. Symbios HUD not covered |
| Suunto EON Steel | suuntoEonSteel | Golden only (a beta tester's MacDive logbook) | 2026-11-03 | Pass | No device test (EON Core, D5 not covered at all) |
| Scubapro G2 | uwatecSmart | Golden only (1 dive) | 2026-11-03 | Pass | No device test |

**No device test and no golden:** Oceanic big-page models (i770R, A300CS, ProPlus X, F11, ProPlus 3 — the purge quiet wait on a real late reply is untested), Aqualung i330R / Apeks DSX (pelagicI330R: PIN / access-code flow tested only with a fake provider), the other Mares models, Cressi (cressiGoa), Divesoft, Ratio (diveSystem), Symbios HUD, Seac, Deep Six, Deepblu, Oceans S1, McLean. These rely on libdivecomputer itself.

**Open asks:** a BLE trace from a Mares user (retry-purge family), from a big-page Oceanic user, and from an i330R / DSX user (`DECISIONS.md` O2, L5); a BLE diagnostic log (its `[BLE DISCOVER]` lines) from a Ratio, McLean or Deep Six family user, to confirm the services and directions added from the libdivecomputer wiki without a device (L21), and from a Seac user, whose only characteristic the wiki lists without notify or indicate.
