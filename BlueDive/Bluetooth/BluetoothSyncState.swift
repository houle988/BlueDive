import SwiftData
import DiveComputerKit

// MARK: - Sync State

/// Possible Bluetooth sync states
enum BluetoothSyncState: Equatable {
    case idle
    case scanning
    case connecting(deviceName: String)
    case downloading(current: Int, total: Int)
    case importing(count: Int)
    case completed(imported: Int, merged: Int, skipped: Int)
    /// A backup dive computer: nothing was downloaded; `clock` says whether its clock was set.
    case backupComputer(name: String, clock: BackupClockResult)
    case error(message: String)
    
    var isActive: Bool {
        switch self {
        case .idle, .completed, .backupComputer, .error:
            return false
        default:
            return true
        }
    }
}

/// What a session with a backup dive computer did with its clock.
enum BackupClockResult: Equatable {
    case synced
    /// The computer cannot set its clock over Bluetooth.
    case unsupported
    case failed
    /// Sync device clock is off: nothing was done.
    case notRequested

    init(_ result: ClockSyncResult?) {
        switch result {
        case .synced: self = .synced
        case .unsupported: self = .unsupported
        case .failed: self = .failed
        case nil: self = .notRequested
        }
    }
}

// MARK: - Weather Fetch After Import

/// Dives awaiting the weather question after a download, by persistent ID (not @Model
/// references, which must not be held in @State).
struct PendingWeatherFetch: Equatable {
    var ids: [PersistentIdentifier]
}

// MARK: - Synced Dives

/// A dive the last import added or updated, listed on the completed screen. By persistent ID,
/// like PendingWeatherFetch: @Model references must not be held in @State.
struct SyncedDive: Equatable, Identifiable {
    let id: PersistentIdentifier
    let isNew: Bool
}

// MARK: - Synced Dive Computer

/// The dive computer of the last import, for the Dive Computer card on the completed screen:
/// for a computer that is not in Equipment, it saves this download's new dives for a diver and
/// adds the computer to Equipment for that diver, so its next downloads are saved for them too.
/// Captured when the import ends, since the selected device is cleared then.
struct SyncedComputer: Equatable {
    /// The catalog name of its model, else the known device's own name, else the raw advertised
    /// name (never its display name, which resolves models sharing a model number to the first;
    /// see `syncedComputerIdentity`). Shown through `syncedComputerDisplayName`.
    let name: String
    /// Its catalog model as its known device records it (auto-detected or chosen in Search
    /// Devices), for Equipment's manufacturer and model; nil when unknown.
    let catalogModel: ComputerModel?
    /// The serial as DiveComputerKit reports it (a real one, never a placeholder).
    let storedSerial: String
    let family: DeviceFamily?
    /// The diver the import saved the dives for ("" without one).
    let diverName: String
    /// The dives the import added (not the ones downloaded again), by persistent ID.
    let newDiveIDs: [PersistentIdentifier]
    /// The dive created from the download's first dive, when it was new: the only one whose
    /// surface interval depends on the diver (`BluetoothBatchSequencing.assign`).
    let firstNewDiveOfDownload: PersistentIdentifier?
}

/// What the Dive Computer card did, shown in its place once done.
struct ComputerCardResult: Equatable {
    /// The diver the computer was added for.
    let diverName: String
    /// How many of the download's new dives were saved for that diver.
    let savedDiveCount: Int
    /// Whether the card added the computer to Equipment (false: it was added elsewhere since the
    /// import, and the card only saved the new dives for its diver).
    var addedToEquipment = true
}
