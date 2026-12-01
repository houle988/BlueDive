import CoreLocation
import MapKit

/// The time zone at a dive's coordinates, from Apple's reverse geocoding, for the "At the Dive
/// Site" choice of the Import Time Zone picker ("Where was this dive imported?"). Asked only when that picker opens, once; the diver
/// confirms it before anything is stored, so it is a suggestion, never an estimate written to
/// the dive. Nil offline, at sea (often no place there) or when the lookup fails.
enum SiteTimeZoneLookup {

    static func timeZone(latitude: Double, longitude: Double) async -> TimeZone? {
        let location = CLLocation(latitude: latitude, longitude: longitude)
        if #available(iOS 26.0, macOS 26.0, *) {
            guard let request = MKReverseGeocodingRequest(location: location) else { return nil }
            let items: [MKMapItem]? = await withCheckedContinuation { continuation in
                // The closure keeps the request alive until MapKit answers.
                request.getMapItems { [request] items, _ in
                    _ = request
                    continuation.resume(returning: items)
                }
            }
            return items?.first?.timeZone
        }
        let placemarks = try? await CLGeocoder().reverseGeocodeLocation(location)
        return placemarks?.first?.timeZone
    }
}
