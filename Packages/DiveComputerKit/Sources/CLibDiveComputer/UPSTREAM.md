# Vendored libdivecomputer

This target is [libdivecomputer](https://github.com/libdivecomputer/libdivecomputer) (LGPL 2.1, see `COPYING`), compiled directly as a SwiftPM C target and linked statically into BlueDive (`Docs/DECISIONS.md`, Q1). Only `shim/`, `include/dc_shim.h`, `include/CLibDiveComputer.h`, `include/module.modulemap` and this file are BlueDive's; everything else is upstream.

## Current snapshot

| Field | Value |
|---|---|
| Upstream commit | `1146b8d2bc7efdea80d5a640478cb808d5f6f56a` (2026-12-10, "Enable timezone support for the Tern and Perdix 3") |
| Version (`version.h`) | 0.10.0 (upstream `0.10.0-devel`; the suffix is not used, see below) |
| Previous snapshot | `e42de16` (2026-12-10), synced on 2026-12-10; before it `54d077e` (2026-11-26), synced on 2026-11-28, `0194f09` (2026-11-16), synced on 2026-11-20, `14f9293` (2026-11-12), synced on 2026-11-13, and `9e6c3c8` (2026-09-11), taken from libdc-swift `working` @ `fd5b0db` (`Docs/DECISIONS.md`, O5) |
| Synced on | 2026-12-12 |

### Changes since the previous snapshot

Cumulative since the libdc-swift snapshot `9e6c3c8`; `bc5582c`, `8c96596` and `1146b8d` are the changes since `e42de16`.

| Upstream commit | File | Change |
|---|---|---|
| `885c1cf` | `src/mares_iconhd.c` | Detects a NAK packet and reads its error code |
| `b33112b` | `src/mares_iconhd.c` | A dive whose data is unavailable (`0x08000020`) is returned with its header only instead of ending the download |
| `2c40452` | `src/oceanic_atom2_parser.c` | Apeks DSX: corrected helium offset (changes parsed gas mixes of DSX dives) |
| `14f9293` | `src/pelagic_i330r.c` | i330R / DSX: a failed flash read (protocol error or timeout) is retried up to 3 times, with a 1 s sleep and an input purge, which BlueDive implements (`DCIOStream` forwards it to `BLEPeripheralLink.purge`, which discards the queued notifications once the device is quiet; `Docs/DECISIONS.md`, L5) |
| `0194f09` | `src/shearwater_petrel.c` | Shearwater: a deleted dive record in a manifest page no longer drops the last valid records of that page (their dives were never downloaded); deleted records are left out of the progress maximum. No transport change. Dives skipped before this fix are older than the stored fingerprint, so an incremental download does not recover them; a download with the fingerprint ignored does |
| `5e2070e` | `src/divesystem_idive.c` | Adds bootloader signatures (iX5M, iX3M 2, iDive HD, iCastro, …) used only by the firmware update (`divesystem_idive_device_fwupdate`), which BlueDive never calls. No download change |
| `d179568` | `src/oceanic_atom2_parser.c` | Oceanic Geo Air: gas mixes read like the i470TC (offset `0x28`, 3 mixes, step 2) instead of the generic layout (changes parsed gas mixes of Geo Air dives; no fixture has one) |
| `54d077e` | `src/oceanic_atom2_parser.c` | Every Oceanic Atom 2 model without trimix (no helium offset) now reads an O₂ of 20 as 21 (air), not only the i330R. A dive stored before with 20 % gets 21 % on a re-download with the fingerprint ignored (`DiveImportMapper.merge` takes the computer's gases). The i300C goldens hold no 20 % mix, so they are unchanged |
| `91730ec` | `src/divesystem_idive.c` | Removes the duplicate iDive HD bootloader signature `5e2070e` added. Firmware update only, which BlueDive never calls. No download change |
| `c4d95a3` | `src/divesystem_idive_parser.c` | DiveSystem / Ratio models with the iX3M header (model `0x21` and up, the iDive HD models included; firmware 4.0.38 and later): reports `DC_FIELD_AVGDEPTH`, which `DiveParser` takes instead of the profile's average (`AverageDepth`). A re-download replaces the stored average depth (`DiveImportMapper.merge`). No fixture has a DiveSystem dive |
| `f4298ce` | `src/divesystem_idive_parser.c` | iDive HD 2 (models `0x80`–`0x8F`): reports `DC_FIELD_TEMPERATURE_MINIMUM` / `MAXIMUM` from the header, in whole °C, which `DiveParser` takes instead of the samples' minimum and maximum. A re-download replaces the stored values. No fixture has a DiveSystem dive |
| `e42de16` | `src/hdlc.c` | HDLC (Suunto EON Steel / Core, Divesoft Freedom): two flags in a row are taken as the opening flag of the next frame instead of an empty frame, so a read that started inside a frame is back in phase at the next frame. Transport only (the iostream calls are unchanged); goldens parse stored bytes and cannot see it |
| `bc5582c` | `src/suunto_eonsteel_parser.c`, `src/suunto_vyper_parser.c`, `src/suunto_eon_parser.c`, `src/suunto_solution_parser.c`, `include/libdivecomputer/parser.h` | Suunto: deco, safety stop and deep stop reported in `DC_SAMPLE_DECO` instead of the legacy events, now marked deprecated in `parser.h` (the enum values are kept, so `DiveParser`'s event table still compiles). EON Steel family: one deco sample per sample (type from the computer's Deco / Safety Stop / Deep Stop state, highest priority first, the ceiling, NDL, and the computer's TTS; none on the first sample, nor on a sample whose state changed before its NDL or ceiling arrived); no more `SAMPLE_EVENT_SAFETYSTOP`, `SAFETYSTOP_MANDATORY` or `DEEPSTOP`. `SampleAccumulator` turns the safety and deep stop types back into `safetyStop` / `deepStop` events where the state enters or leaves them (at the sample's time, never mandatory; also for the Deep Six Excursion and Oceans S1, which already reported them this way); EON Steel dives lose the NDL while a stop is active and gain the computer's TTS. A deep stop takes priority over a deco stop when both are active (as for the Suunto D9); for the EON Steel family only (`DiveParser.deepStopDepthIsCeiling`), `SampleAccumulator` keeps a deep stop with a ceiling above 0 as a deco stop too (assumed from the safety stops, where the ceiling was 0 without an obligation; not yet confirmed on a deep stop dive); a sync that makes another supported family report `DC_DECO_DEEPSTOP` with a depth must check whether that depth is its ceiling or the stop's own before adding the family there. Known limitation: a negative NDL without the computer's Deco state becomes an NDL of 0 instead of a deco stop, which can change `isDecompressionDive` on a re-download; to be raised upstream (owner decision 2026-12-12; golden deviation in `Docs/GOLDEN_FORMAT.md`). Vyper, EON and Solution are not supported over BLE |
| `8c96596` | `include/libdivecomputer/parser.h`, `src/oceanic_atom2_parser.c`, `src/oceanic_veo250_parser.c`, `src/oceanic_vtpro_parser.c`, `src/uwatec_memomouse_parser.c` | Removes `parser_sample_vendor_t` (`SAMPLE_VENDOR_*`); vendor samples now carry type 0. DiveComputerKit never read the vendor type (`DC_SAMPLE_VENDOR` is ignored). No output change |
| `1146b8d` | `src/shearwater_predator_parser.c`, `src/shearwater_petrel.c` | Shearwater Tern, Tern TX and Perdix 3 (like the Teric): the parser reports the dive's UTC offset and DST (log version 9 and later), which only `DiveParser.clockTime` exposes (`DECISIONS.md` L14; `parse` ignores it); the clock sync writes UTC time, UTC offset and DST 0 (`ID_TIME_UTC`, `ID_TIME_OFFSET`, `ID_TIME_DST`) instead of the local time. Tested for upstream on the owner's Perdix 3 before the commit (2026-12-11: all three writes acknowledged, the computer then showed UTC −5:00, DST off and the correct local time). Each write goes through the same command path, so the backup-computer stop (L11) is unchanged |

No new backends, `DC_FAMILY_*`, descriptor rows, BLE filters, `DC_IOCTL_*`, `dc_sample_type_t` or `dc_field_type_t` members. No change to how a supported family reports its serial (`DC_EVENT_DEVINFO`).

### Verification against upstream (2026-12-12)

`diff -r` of this tree against a clone of upstream at `1146b8d`:

| Path | Result |
|---|---|
| `src/` | **Identical**, except `src/libdivecomputer.rc` (Windows resource, not copied) |
| `include/libdivecomputer/` | **Identical**, except `version.h` (hand-generated, see below) |
| `COPYING`, `README`, `NEWS`, `configure.ac`, `Makefile.am`, `libdivecomputer.pc.in` | Identical |

No local C patches are applied.

## Files not copied / excluded

| File | Reason |
|---|---|
| `src/libdivecomputer.rc` | Windows resource script |
| `.github/`, `.travis.yml`, `.gitignore` | Upstream CI and autotools ignore rules |
| `src/serial_win32.c` | Present, excluded in `Package.swift` (Windows only) |
| `src/Makefile.am`, `src/libdivecomputer.symbols`, `include/libdivecomputer/Makefile.am`, `include/libdivecomputer/version.h.in`, root `Makefile.am`, `configure.ac`, `NEWS`, `README`, `COPYING`, `libdivecomputer.pc.in` | Present, excluded in `Package.swift` (autotools / documentation) |

**Upstream paths intentionally not vendored** (a `diff -r` of the whole tree lists them as "Only in" the clone): `examples/`, `doc/`, `contrib/`, `m4/`, `include/Makefile.am`, and the VCS and CI metadata (`.git/`, `.github/`, `.travis.yml`, `.gitignore`).

**BlueDive-only files in the vendored tree** (listed as "Only in" this folder): `shim/` (`dc_shim.c`), `include/dc_shim.h`, `include/CLibDiveComputer.h`, `include/module.modulemap` and this file (`UPSTREAM.md`).

`hw_frog.c/.h` no longer exist upstream (merged into `hw_ostc3.c`).

## version.h

Autotools is not run, so `include/libdivecomputer/version.h` is derived by hand from `version.h.in` using `m4_define([dc_version_major|minor|micro], …)` in upstream's `configure.ac`. `DC_VERSION` omits `dc_version_suffix` (e.g. `devel`). Regenerate it at every sync.

## Build settings (`Package.swift`)

Defines: `ENABLE_LOGGING`, `HAVE_PTHREAD_H`, `HAVE_CLOCK_GETTIME`, `HAVE_LOCALTIME_R`, `HAVE_GMTIME_R`, `HAVE_TIMEGM`, `HAVE_STRUCT_TM_TM_GMTOFF`, `HAVE_STRERROR_R`; `HAVE_IOKIT_SERIAL_IOSS_H` on macOS only. Never define `HAVE_VERSION_SUFFIX` or `ENABLE_PTY`. Warnings silenced for this target only: `-Wno-shorten-64-to-32`, `-Wno-macro-redefined` (upstream's `DEBUG` log macro). Links `libm`.

## Sync procedure

This is the **single authoritative checklist** (`Docs/ARCHITECTURE.md` §10 points here). The sync is manual: there is no script. An update is its own commit (`chore: sync libdivecomputer to <short sha>`), made only when the owner asks.

1. **Clone upstream** at the chosen commit, outside the repository: `git clone https://github.com/libdivecomputer/libdivecomputer /tmp/ldc && git -C /tmp/ldc checkout <sha>`.
2. **Copy, never patch.** Replace the upstream files of this folder with upstream's: `src/` (whole folder, so removed upstream files disappear), `include/libdivecomputer/` (whole folder, but put the hand-generated `version.h` back, step 3), and the root files `COPYING`, `NEWS`, `README`, `configure.ac`, `Makefile.am`, `libdivecomputer.pc.in`. **Keep BlueDive's files**: `shim/`, `include/dc_shim.h`, `include/CLibDiveComputer.h`, `include/module.modulemap` and this file — do not `rsync --delete` the `include/` folder itself, which would remove them. Do not copy `src/libdivecomputer.rc` or the hidden files (`.github/`, `.travis.yml`, `.gitignore`). No local C patches (`Docs/DECISIONS.md`, Q1/O5): a fix BlueDive needs goes upstream or into Swift.
3. **Regenerate `version.h`** from `include/libdivecomputer/version.h.in` with the numbers of `configure.ac`'s `m4_define([dc_version_major], …)`, `dc_version_minor`, `dc_version_micro` (not `AC_INIT`, which only receives the `dc_version` macro). `DC_VERSION` omits `dc_version_suffix`. Update `LibraryBuildTests.versionMatchesVendoredSnapshot` if the number changes.
4. **Check the tree**: run `diff -r` only on the vendored paths of the verification table: `src/`, `include/libdivecomputer/` and the root files `COPYING`, `README`, `NEWS`, `configure.ac`, `Makefile.am`, `libdivecomputer.pc.in` (e.g. `diff -r /tmp/ldc/src src`, `diff -r /tmp/ldc/include/libdivecomputer include/libdivecomputer`, then `diff` per root file). The expected output is only the `version.h` difference and `src/libdivecomputer.rc` ("Only in" the clone), the entries of "Files not copied"; anything else is a copy mistake. A diff of the whole tree also lists the paths under "Upstream paths intentionally not vendored" and "BlueDive-only files", which is expected. If a new upstream file is Windows-only or autotools-only, add it to `exclude:` in `Package.swift`.
5. **Review the C diff and add the catalog rows** (`git diff --stat` and the diff itself): new backends (new `.c` files are compiled automatically, `sources: ["src", "shim"]`), `DC_FAMILY_*`, descriptor rows and BLE filters in `descriptor.c`, `DC_IOCTL_*` in `ble.h` / `ioctl.h`, new `dc_sample_type_t` / `dc_field_type_t` / event members (parser work in `SampleAccumulator` / `FieldReader`), changed iostream calls (`purge`, `poll`, `sleep`, timeouts) and retry logic, which the BLE layer must honour (see `Docs/DECISIONS.md` L5 for how `14f9293`'s purge was handled). Record each relevant commit in "Changes since the previous snapshot". `CatalogConsistencyTests.everyBLEDescriptorIsInCatalog` (the tripwire this step refers to) fails on a new BLE descriptor of a supported family and names it. Add each one by following `Docs/ADDING_A_DIVE_COMPUTER.md` (case B, then case A; case C for a new `DC_FAMILY_*`): catalog row, name resolution, service UUID, icon. The catalog name is persisted (`"<vendor> <product>"`, trimmed) and never renamed afterwards. `legacyModelsAreKept` and `legacyServiceUUIDsAreKept` accept additions but fail if an old-library model is removed, renamed or reordered, or an old service UUID removed; do not edit `Tests/DiveComputerKitTests/Fixtures/legacy-catalog.json`: it is the old library's record. **Serial numbers**: check every change to how a supported family fills `devinfo.serial` (`DC_EVENT_DEVINFO`). BlueDive stores it as `%08x` in `Dive.computerSerialNumber`, `DeviceFingerprint` and the known devices, so a change in value breaks duplicate checks, fingerprints and known-device matching for existing dives: record it and plan the transition before syncing. A change in how it is built (e.g. BCD read as binary, text digits instead of bytes) also breaks the decimal display of `DiveComputerSerial.displayText` (Pelagic's 6-digit limit, the Scubapro, Halcyon and Suunto families): update it and `DiveComputerSerialTests`.
6. **Build** the package and the app for an iOS destination and **My Mac**, and run `swift test` in `Packages/DiveComputerKit` (`Docs/TESTING.md`).
7. **Golden parity**: run `GoldenParityTests` once per fixture set (`DCK_GOLDEN_DIR`, `Docs/TESTING.md`). The goldens **cannot be re-blessed with DiveComputerKit**: they were produced by the external golden harness running the **old** LibDCSwift (`Docs/GOLDEN_FORMAT.md`), and regenerating them with the new code would make the test compare the code with itself. When an upstream parser change alters output (e.g. `2c40452`, DSX helium), explain each difference from the upstream commit and record it as an owner-approved deviation in `GOLDEN_FORMAT.md` ("Accepted deviations", implemented in the golden comparison), or confirm that no fixture exercises it — never overwrite the golden files.
8. **Mapper tests**: run `BlueDiveTests/DiveImportMapperFixtureTests` and `DiveImportMapperTests` (`BLUEDIVE_PARITY_DIR`, `Docs/TESTING.md`), as CLAUDE.md requires for any change reaching the mapping.
9. **Update this file**: upstream commit, date, version, previous snapshot, the changes table and the verification table.
10. **Backup computers** (`Docs/DECISIONS.md` L11): run the `SessionTests` backup tests, and check in the diff that every timesync-capable BLE backend still emits `DC_EVENT_DEVINFO` before its first logbook command and calls `device_is_cancelled` before each command it sends (Cressi Goa and Pelagic i330R never do: `DeviceSession.familiesWithoutCancelCheck`; update it if that changes). A backend that stops doing so makes a backup session fall back to its first dive (warning "a dive reached the session before the stop"); record it in L11.
11. **Device smoke test** on at least one owner's unit (Shearwater and the i300C when a shared file such as `iostream.c` or `packet.c`, or their backends, changed), with BLE Diagnostic Logging on; keep the trace outside the repository (`~/BlueDive-Fixtures/traces`).
