# BlueDive

**A feature-rich dive log for iOS, iPadOS, and macOS.**

[Website](https://www.bluedive.app) · [App Store](https://apps.apple.com/us/app/bluedive/id6760430619) · [Discussions](https://github.com/houle988/BlueDive/discussions) · [Report a Bug](https://github.com/houle988/BlueDive/issues/new/choose)

---

## Overview

BlueDive is a modern, actively maintained dive log app designed as a full-featured alternative to other legacy dive log applications. Built natively with SwiftUI, it syncs seamlessly across all your Apple devices via iCloud and supports direct import from your dive computer over Bluetooth. It runs natively on iPhone, iPad and Mac, sharing one interface that uses the extra width of the Mac window.

## Features

- **Dive log** — Record and browse your full dive history with depth profiles, gas mixes, conditions (including tide), photos, marine life, notes formatted in Markdown, a decompression overlay with deco-stop markers, and an optional raw samples table
- **Deco & O₂** — Decompression data from your dive computer, and CNS and OTU oxygen exposure for every dive, counting the dives before it
- **Dive times & time zones** — Each dive keeps the clock time its dive computer recorded, wherever you view your logbook; Review Older Dive Times gives older dives their time zone
- **Dive computer sync** — Import dives directly from your computer over Bluetooth via libdivecomputer, with backup dive computers (clock set, duplicate dives never downloaded), an import cutoff date, fingerprint export/import, an optional weather lookup after download, and diagnostic logging with saveable trace files
- **Gas & tanks** — Type a mix or pick a standard one, fix tank mix-ups with Tank Tools (move a tank, swap pressure readings), and log bailout, diluent (CCR) and O₂ (CCR) tanks
- **Native Mac app** — The same interface as on iPhone and iPad, with column-aligned lists and headers that stay visible, two-column detail layouts, and menu bar commands
- **Multiple divers** — Keep several divers' logbooks in one database, filter every tab by diver, and move a dive to another diver
- **iCloud sync** — Your logbook stays in sync across iPhone, iPad, and Mac automatically, including live updates of dives edited on another device
- **Import** — MacDive XML, UDDF, Subsurface XML, Garmin FIT, BlueDive XML, and MacDive gear CSV, with optional numbering that continues from your logbook; `Scripts/macdive_to_bluedive.py` migrates a MacDive SQLite database (dives with their MacDive time zones, gear, certifications, and critters), with a step-by-step wizard (see [Migrating from MacDive](https://github.com/houle988/BlueDive/wiki/Migrating-From-MacDive))
- **Export** — UDDF, BlueDive XML, and a printable PDF logbook
- **Dive photos** — Import photos with their EXIF/IPTC metadata, automatic dive matching, camera clock correction, and re-import without duplicates
- **Marine life & species catalogue** — Record sightings from a species catalogue linked to iNaturalist (taxonomy, names, Creative Commons photos), detect species from photo keywords, and export or import the catalogue
- **Online weather** — Fetch weather and wind conditions from Open-Meteo for one dive or for all dives
- **Gear management** — Track your equipment, gear groups, tank templates, service history, and attachments (photos, receipts, warranties, service reports)
- **Dive sequence** — Automatic dive renumbering, surface interval recalculation, and merging of dives
- **Trips, map & statistics** — Group dives by trip (with a minimum number of dives per trip), browse your dive sites on a map, and visualize your diving history with trends by week, month or year, or over any date range from the filters (by day, week, month or year), and a calendar heatmap
- **Certifications & insurance** — Store, import, and export certification records and diving insurance details
- **Reminders** — Notifications for upcoming gear service, certification and insurance expiry, and dive milestones
- **Database backup & restore** — Back up your full logbook as a zip archive and restore it on iPhone, iPad, or Mac
- **Getting Started** — A step-by-step guide through the settings, showing each option's default
- **Units, appearance & language** — Each dive keeps the units it was imported in and is shown in your preferred units; light/dark mode override; in-app language independent of the system
- **Localized** — Available in English (Canada), French (Canada), German, Dutch, Norwegian Bokmål, Spanish (neutral, for Spain and Latin America), and Italian
- **Widget** — Small and medium widgets showing recent dive stats, on the Home Screen and on the Mac desktop

## Requirements

| Platform | Minimum Version     |
| -------- | ------------------- |
| iPhone   | iOS 18.6            |
| iPad     | iPadOS 18.6         |
| Mac      | macOS 15.6 (native) |

## Contributing

BlueDive welcomes contributions from developers and divers alike. See [CONTRIBUTING.md](https://github.com/houle988/BlueDive/blob/main/CONTRIBUTING.md) for how to get involved.

**Ways to contribute:**

- Add or improve dive computer support
- Translate the app into additional languages
- Report bugs or unexpected behaviour
- Suggest or implement new features
- Help with testing on specific devices or dive computers

## Built on

- [libdivecomputer](https://github.com/libdivecomputer/libdivecomputer) — LGPL-2.1-or-later; its source is included in `Packages/DiveComputerKit` (BlueDive's own Bluetooth and dive parsing package) and linked statically
- [Garmin FIT Swift SDK](https://github.com/garmin/fit-swift-sdk) — Garmin FIT file decoding
- [swift-collections](https://github.com/apple/swift-collections) — Data structures for Swift
- [Open-Meteo](https://open-meteo.com) — Weather data
- [iNaturalist](https://www.inaturalist.org) — Species taxonomy and photos

## Support the Project

If BlueDive has been useful for logging your dives, consider buying me a coffee to help support ongoing development.

<a href="https://www.buymeacoffee.com/houle988"><img src="https://cdn.buymeacoffee.com/buttons/v2/default-yellow.png" alt="Buy Me A Coffee" width="150"></a>

## License

Source available under the [BlueDive Source Available License (BDSAL) v1.0](https://github.com/houle988/BlueDive/blob/main/LICENSE). Not a traditional open-source license — see the license file for terms.
