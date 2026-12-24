import Foundation
import DiveComputerKit

/// How a dive computer's serial number is shown.
///
/// DiveComputerKit reports every computer's serial as the 8-digit hexadecimal form (`%08x`) of
/// the 32-bit number libdivecomputer reads, and that form is what BlueDive stores
/// (`Dive.computerSerialNumber`, the known devices, `DeviceFingerprint`): duplicate checks,
/// fingerprints and exports compare it, so it never changes. Some computers show that number in
/// decimal instead, so the stored serial is converted for display only, for the families
/// checked against a real computer:
///
/// - Pelagic (`oceanicAtom2`, `pelagicI330R`): decimal on 6 digits, as the computer shows it
///   (checked on an Aqualung i300C: a serial shown as `012345` is stored as `00003039`).
/// - Scubapro / Uwatec (`uwatecSmart`): decimal (checked on a Scubapro G2, whose serial MacDive
///   also shows in decimal: `075BCD15` is shown as `123456789`).
/// - Halcyon (`halcyonSymbios`): decimal (a tester's Symbios serial, typed in decimal in
///   Equipment as the Halcyon app shows it, matched its downloaded dives).
/// - Suunto EON Steel family (`suuntoEonSteel`): decimal (a tester's EON Steel Black, whose
///   label MacDive shows in decimal). libdivecomputer reads the number from the computer's own
///   serial text (`array_convert_str2num`), so it is the label itself while the label fits 32 bits
///   (up to 4294967295).
/// - Shearwater shows the hexadecimal form itself (Perdix 2 and Perdix 3 checked).
///
/// Any other family and a computer whose family is unknown show the stored serial, as before.
/// A dive's serial is converted only when the dive was downloaded over Bluetooth: a file import
/// (MacDive, Subsurface, UDDF) or a manual dive keeps the serial as its file or the diver wrote it,
/// which may be an 8-digit decimal that would read as hexadecimal (MacDive writes a G2's serial
/// in decimal, e.g. `12345678`). A family is added here only once a computer has confirmed it.
enum DiveComputerSerial {

    /// The serial as the computer shows it: the decimal form for the families above, else the
    /// stored serial trimmed and in capitals. Plain digits, never locale grouping: a serial is an
    /// identifier. A converted `stored` must be a serial DiveComputerKit reported (a Bluetooth
    /// dive's or a known device's); with `family: nil`, any serial is only trimmed and uppercased.
    nonisolated static func displayText(_ stored: String, family: DeviceFamily?) -> String {
        let serial = stored.trimmingCharacters(in: .whitespacesAndNewlines)
        // Zero is the placeholder of a computer that reports no serial, never a real one.
        if let family, let value = libraryValue(serial), value != 0 {
            switch family {
            case .oceanicAtom2, .pelagicI330R:
                // libdivecomputer reads these serials from 3 BCD bytes: 6 decimal digits at most.
                if value <= 999_999 { return zeroPadded(value, digits: 6) }
            case .uwatecSmart, .halcyonSymbios, .suuntoEonSteel:
                return String(value)
            default:
                break
            }
        }
        return serial.uppercased()
    }

    /// The family of the catalog model with this name (ignoring case and surrounding spaces), or
    /// nil. A Bluetooth dive stores the catalog name of its computer, which the dive editor does
    /// not let the diver change; a name the catalog does not list shows the stored serial.
    nonisolated static func catalogFamily(computerName: String) -> DeviceFamily? {
        let name = computerName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !name.isEmpty else { return nil }
        return DeviceCatalog.supportedModels.first {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == name
        }?.family
    }

    /// The 32-bit number of a serial in DiveComputerKit's form (exactly 8 hexadecimal digits).
    nonisolated private static func libraryValue(_ serial: String) -> UInt32? {
        guard serial.count == 8, serial.allSatisfy(\.isHexDigit) else { return nil }
        return UInt32(serial, radix: 16)
    }

    nonisolated private static func zeroPadded(_ value: UInt32, digits: Int) -> String {
        let text = String(value)
        return String(repeating: "0", count: max(0, digits - text.count)) + text
    }
}

extension Dive {
    /// The dive computer's serial as the computer shows it (`DiveComputerSerial`), or nil when
    /// the dive has none. Only a Bluetooth download's serial is converted; any other dive's is
    /// shown as stored, trimmed and in capitals, as before.
    func displayComputerSerial() -> String? {
        guard let serial = computerSerialNumber,
              !serial.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let family = sourceImport == "Bluetooth" ? DiveComputerSerial.catalogFamily(computerName: computerName) : nil
        return DiveComputerSerial.displayText(serial, family: family)
    }
}
