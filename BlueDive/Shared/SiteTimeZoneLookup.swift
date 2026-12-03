import CoreLocation
import MapKit

/// The time zone at a dive's coordinates, from Apple's reverse geocoding, for the "At the Dive
/// Site" choice of the Import Time Zone picker ("Where was this dive imported?"). Asked only when that picker opens, once; the diver
/// confirms it before anything is stored, so it is a suggestion, never an estimate written to
/// the dive. Nil offline, at sea (often no place there) or when the lookup fails; `lookUp`
/// tells a failed lookup from a place without a zone (Review Older Dive Times retries the first).
enum SiteTimeZoneLookup {

    /// What the lookup learned about a place.
    enum Outcome: Equatable {
        case zone(TimeZone)
        /// Apple found no place, or a place without a time zone (often at sea).
        case noZone
        /// The lookup did not complete (offline, too many requests): worth asking again later.
        case failed
    }

    static func timeZone(latitude: Double, longitude: Double) async -> TimeZone? {
        if case .zone(let zone) = await lookUp(latitude: latitude, longitude: longitude) { return zone }
        return nil
    }

    static func lookUp(latitude: Double, longitude: Double) async -> Outcome {
        let location = CLLocation(latitude: latitude, longitude: longitude)
        if #available(iOS 26.0, macOS 26.0, *) {
            guard let request = MKReverseGeocodingRequest(location: location) else { return .noZone }
            let answer: (items: [MKMapItem]?, error: Error?) = await withCheckedContinuation { continuation in
                // The closure keeps the request alive until MapKit answers.
                request.getMapItems { [request] items, error in
                    _ = request
                    continuation.resume(returning: (items, error))
                }
            }
            if let error = answer.error {
                return (error as? MKError)?.code == .placemarkNotFound ? .noZone : .failed
            }
            return answer.items?.first?.timeZone.map { .zone($0) } ?? .noZone
        }
        do {
            let placemarks = try await CLGeocoder().reverseGeocodeLocation(location)
            return placemarks.first?.timeZone.map { .zone($0) } ?? .noZone
        } catch {
            return (error as? CLError)?.code == .geocodeFoundNoResult ? .noZone : .failed
        }
    }
}
