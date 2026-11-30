import Foundation

/// Flow control of a Telit (Stollmann) Terminal I/O serial bridge, the Bluetooth module of
/// Heinrichs Weikamp computers on service FEFB (DECISIONS L13).
///
/// The module sends a data notification only while it holds a credit from the app: each
/// notification uses one, and the app grants more by writing their number (one byte) to the
/// UART Credits RX characteristic. Until the first grant the bridge carries nothing. The
/// module's own credits (indicated on UART Credits TX) are not counted: commands are a few
/// bytes, sent rarely.
///
/// A plain value type so it can be tested without CoreBluetooth; `BLEPeripheralLink` keeps
/// one per connection and sends the grants it returns.
struct TerminalIOCredits: Equatable {
    /// Credits held by the module after a grant. A grant is one byte, so at most 255.
    static let maximum = 254
    /// A grant is sent once the module holds this many credits or fewer, so it never runs out
    /// while the grant is on its way.
    static let refillThreshold = 32

    /// Credits the module is believed to hold.
    private(set) var remaining = 0
    /// A grant was sent and its write is not confirmed yet; no other grant is sent meanwhile.
    private(set) var grantInFlight = false
    private var lastGrant = 0

    /// The first grant, sent once notifications are enabled: the module's full allowance.
    mutating func initialGrant() -> UInt8 {
        grant(Self.maximum)
    }

    /// One data notification arrived (one credit used). Returns the grant to send now, if any.
    mutating func notificationReceived() -> UInt8? {
        remaining = max(0, remaining - 1)
        guard !grantInFlight, remaining <= Self.refillThreshold else { return nil }
        return grant(Self.maximum - remaining)
    }

    /// The grant's write was confirmed or refused. A refused grant was not received, so its
    /// credits are taken back and the next notification asks again.
    mutating func grantCompleted(succeeded: Bool) {
        grantInFlight = false
        if !succeeded { remaining = max(0, remaining - lastGrant) }
    }

    private mutating func grant(_ count: Int) -> UInt8 {
        lastGrant = count
        remaining += count
        grantInFlight = true
        return UInt8(count)
    }
}
