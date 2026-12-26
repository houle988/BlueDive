import CoreGraphics
import Foundation
import ImageIO
import SwiftData
import Testing
import UniformTypeIdentifiers
@testable import BlueDive

/// Settings → Use my photos as species pictures: a dive photo linked to a species without a
/// picture gives it the photo's stored copy (`SpeciesCatalog.fillPictureFromPhotos`), from the
/// photo review (`SpeciesPhotoMatcher.apply`) and the Species on This Photo sheet. A species
/// that already has a picture keeps it. Untagging the photo there removes the picture it gave
/// (`SpeciesCatalog.removePicture(takenFrom:of:useOwnPhotos:)`).
@MainActor
struct SpeciesOwnPhotoTests {
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(for: Schema(BlueDiveApp.appModelTypes),
                           configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }

    /// A small JPEG drawn in code, one colour per photo so the copies differ.
    private func jpeg(gray: CGFloat) throws -> Data {
        let context = try #require(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: gray, green: gray, blue: gray, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        let image = try #require(context.makeImage())
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    /// A photo with a stored copy (`thumbnail`) unless `withCopy` is false.
    private func photo(captured: Date, gray: CGFloat, withCopy: Bool = true, in context: ModelContext) throws -> DivePhoto {
        let photo = DivePhoto()
        context.insert(photo)
        photo.captureDate = captured
        if withCopy { photo.setThumbnail(try jpeg(gray: gray)) }
        return photo
    }

    private func species(_ name: String, in context: ModelContext) -> Species {
        let species = Species(commonName: name)
        context.insert(species)
        return species
    }

    @Test func aSpeciesWithoutPictureTakesTheEarliestPhotosCopyWithoutCredit() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let fish = species("Test Fish", in: context)
        let later = try photo(captured: Date(timeIntervalSince1970: 2_000), gray: 0.2, in: context)
        let earlier = try photo(captured: Date(timeIntervalSince1970: 1_000), gray: 0.8, in: context)

        #expect(SpeciesCatalog.fillPictureFromPhotos(fish, photos: [later, earlier]))
        #expect(fish.image?.imageData == earlier.thumbnailBytes)
        #expect(fish.image?.thumbnailData == nil)
        #expect(fish.featuredImageAttribution == nil)
        // The photo itself is unchanged.
        #expect(earlier.thumbnailBytes == (try jpeg(gray: 0.8)))
    }

    @Test func aSpeciesWithAPictureKeepsIt() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let mine = species("Chosen Picture", in: context)
        mine.setFeaturedImage(try jpeg(gray: 0.5), thumbnail: nil, attribution: nil)
        let credited = species("iNaturalist Picture", in: context)
        credited.setFeaturedImage(try jpeg(gray: 0.6), thumbnail: nil, attribution: "(c) Someone, CC BY")
        let photo = try photo(captured: .now, gray: 0.1, in: context)

        #expect(!SpeciesCatalog.fillPictureFromPhotos(mine, photos: [photo]))
        #expect(!SpeciesCatalog.fillPictureFromPhotos(credited, photos: [photo]))
        #expect(mine.image?.imageData == (try jpeg(gray: 0.5)))
        #expect(credited.image?.imageData == (try jpeg(gray: 0.6)))
        #expect(credited.featuredImageAttribution == "(c) Someone, CC BY")
    }

    /// A photo whose copy has not arrived from iCloud is skipped; its original is never used.
    @Test func aPhotoWithoutStoredCopyGivesNothing() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let fish = species("Test Fish", in: context)
        let photo = try photo(captured: .now, gray: 0.3, withCopy: false, in: context)
        photo.setOriginal(try jpeg(gray: 0.3))

        #expect(!SpeciesCatalog.fillPictureFromPhotos(fish, photos: [photo]))
        #expect(!fish.hasFeaturedImage)
    }

    /// An earlier photo whose copy record arrived from iCloud before its data does not stop a
    /// later photo's copy from being used.
    @Test func aCopyStillDownloadingIsPassedOver() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let fish = species("Test Fish", in: context)
        let downloading = try photo(captured: Date(timeIntervalSince1970: 1_000), gray: 0.1, withCopy: false, in: context)
        let emptyCopy = DivePhotoThumbnail()
        context.insert(emptyCopy)
        downloading.thumbnail = emptyCopy
        let ready = try photo(captured: Date(timeIntervalSince1970: 2_000), gray: 0.9, in: context)

        #expect(SpeciesCatalog.fillPictureFromPhotos(fish, photos: [downloading, ready]))
        #expect(fish.image?.imageData == ready.thumbnailBytes)
    }

    /// The photo review links the photo and, only with the setting on, gives the species its picture.
    @Test(arguments: [false, true])
    func reviewFillsThePictureOnlyWithTheSetting(useOwnPhotos: Bool) throws {
        let container = try makeContainer()
        let context = container.mainContext
        let barracuda = species("Barracuda", in: context)
        barracuda.scientificName = "Sphyraena barracuda"
        let photo = try photo(captured: .now, gray: 0.4, in: context)
        let detection = try #require(ScientificNameDetector.detect(keywords: ["Barracuda (Sphyraena barracuda)"],
                                                                    caption: nil, title: nil, language: .english).first)
        let proposal = SpeciesPhotoProposal(id: "1", photo: photo, detection: detection,
                                            existing: barracuda, newSpeciesName: "")

        _ = SpeciesPhotoMatcher.apply([proposal], recordSightings: false, useOwnPhotos: useOwnPhotos, in: context)

        #expect(photo.species?.contains { $0.persistentModelID == barracuda.persistentModelID } == true)
        #expect(barracuda.hasFeaturedImage == useOwnPhotos)
        if useOwnPhotos { #expect(barracuda.image?.imageData == photo.thumbnailBytes) }
    }

    // MARK: Untagging (Species on This Photo)

    /// Links `photos` to `species` and saves, as the tag sheet and the photo review do.
    private func link(_ photos: [DivePhoto], to species: Species, in context: ModelContext) throws {
        for photo in photos { photo.species = (photo.species ?? []) + [species] }
        try context.save()
    }

    /// Unlinks `photo` from `species` and removes the picture it gave, as the tag sheet's untag does.
    @discardableResult
    private func untag(_ photo: DivePhoto, from species: Species, useOwnPhotos: Bool,
                       in context: ModelContext) throws -> Bool {
        photo.species = (photo.species ?? []).filter { $0.persistentModelID != species.persistentModelID }
        let removed = SpeciesCatalog.removePicture(takenFrom: photo, of: species, useOwnPhotos: useOwnPhotos)
        try context.save()
        return removed
    }

    /// A species tagged by mistake loses the picture the photo gave it; with the setting on it
    /// takes the earliest of its other photos, else it is left without one.
    @Test(arguments: [false, true])
    func untaggingRemovesThePictureThePhotoGave(useOwnPhotos: Bool) throws {
        let container = try makeContainer()
        let context = container.mainContext
        let fish = species("Test Fish", in: context)
        let wrong = try photo(captured: Date(timeIntervalSince1970: 1_000), gray: 0.1, in: context)
        let other = try photo(captured: Date(timeIntervalSince1970: 2_000), gray: 0.7, in: context)
        try link([wrong, other], to: fish, in: context)
        #expect(SpeciesCatalog.fillPictureFromPhotos(fish, photos: [wrong]))

        #expect(try untag(wrong, from: fish, useOwnPhotos: useOwnPhotos, in: context))
        #expect(fish.photos?.contains { $0.persistentModelID == wrong.persistentModelID } != true)
        if useOwnPhotos {
            #expect(fish.image?.imageData == other.thumbnailBytes)
            #expect(fish.featuredImageAttribution == nil)
        } else {
            #expect(!fish.hasFeaturedImage)
        }
    }

    /// Without other photos, the species is left without a picture.
    @Test func untaggingTheOnlyPhotoLeavesNoPicture() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let fish = species("Test Fish", in: context)
        let wrong = try photo(captured: .now, gray: 0.1, in: context)
        try link([wrong], to: fish, in: context)
        #expect(SpeciesCatalog.fillPictureFromPhotos(fish, photos: [wrong]))

        #expect(try untag(wrong, from: fish, useOwnPhotos: true, in: context))
        #expect(!fish.hasFeaturedImage)
    }

    /// iNaturalist's picture (credited), a picture from another photo, and any picture when
    /// the photo's copy has not arrived are kept.
    @Test func untaggingKeepsAnyOtherPicture() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let photo = try photo(captured: .now, gray: 0.1, in: context)
        let copy = try #require(photo.thumbnailBytes)

        let credited = species("iNaturalist Picture", in: context)
        credited.setFeaturedImage(copy, thumbnail: nil, attribution: "(c) Someone, CC BY")
        let fromOther = species("Other Photo Picture", in: context)
        fromOther.setFeaturedImage(try jpeg(gray: 0.9), thumbnail: nil, attribution: nil)
        try link([photo], to: credited, in: context)
        try link([photo], to: fromOther, in: context)

        #expect(try !untag(photo, from: credited, useOwnPhotos: true, in: context))
        #expect(try !untag(photo, from: fromOther, useOwnPhotos: true, in: context))
        #expect(credited.image?.imageData == copy)
        #expect(credited.featuredImageAttribution == "(c) Someone, CC BY")
        #expect(fromOther.image?.imageData == (try jpeg(gray: 0.9)))

        let fish = species("Test Fish", in: context)
        let downloading = try self.photo(captured: .now, gray: 0.4, withCopy: false, in: context)
        fish.setFeaturedImage(try jpeg(gray: 0.4), thumbnail: nil, attribution: nil)
        try link([downloading], to: fish, in: context)
        #expect(try !untag(downloading, from: fish, useOwnPhotos: true, in: context))
        #expect(fish.hasFeaturedImage)
    }
}
