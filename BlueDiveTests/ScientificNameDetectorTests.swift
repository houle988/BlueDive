import Testing
@testable import BlueDive

/// The common name read with a scientific name in a photo's IPTC text: a keyword is a label
/// (its whole text is the name), a title or caption a sentence (trimmed to the name).
@MainActor
struct ScientificNameDetectorTests {

    private func names(keywords: [String]? = nil, caption: String? = nil, title: String? = nil) -> [String] {
        ScientificNameDetector.detect(keywords: keywords, caption: caption, title: title)
            .map { "\($0.scientificName) | \($0.commonNameHint ?? "-")" }
    }

    // MARK: Keywords

    @Test func keywordGivesItsWholeCommonName() {
        // A reported case: the review showed "New species: Caraïbes".
        #expect(names(keywords: ["Langouste des Caraïbes (Panulirus argus)"])
                == ["Panulirus argus | Langouste des Caraïbes"])
        #expect(names(keywords: ["Langouste blanche des Caraïbes (Panulirus argus)"])
                == ["Panulirus argus | Langouste blanche des Caraïbes"])
        #expect(names(keywords: ["  Langouste   des Caraïbes ,  (Panulirus argus)"])
                == ["Panulirus argus | Langouste des Caraïbes"])
        #expect(names(keywords: ["Langouste des Caraïbes - (Panulirus argus)"])
                == ["Panulirus argus | Langouste des Caraïbes"])
    }

    @Test func keywordPunctuationIsTrimmedAtTheEnds() {
        #expect(names(keywords: ["Barracuda. (Sphyraena barracuda)"]) == ["Sphyraena barracuda | Barracuda"])
        #expect(names(keywords: ["“Langouste des Caraïbes” (Panulirus argus)"])
                == ["Panulirus argus | Langouste des Caraïbes"])
        #expect(names(keywords: ["«Langouste des Caraïbes» (Panulirus argus)"])
                == ["Panulirus argus | Langouste des Caraïbes"])
        #expect(names(keywords: ["Homard d’Amérique (Homarus americanus)"])
                == ["Homarus americanus | Homard d’Amérique"])
    }

    @Test func severalSpeciesInKeywords() {
        #expect(names(keywords: ["Mérou (Epinephelus marginatus)", "Langouste des Caraïbes (Panulirus argus)"])
                == ["Epinephelus marginatus | Mérou", "Panulirus argus | Langouste des Caraïbes"])
        #expect(names(keywords: ["Langouste des Caraïbes (Panulirus argus), Sar (Diplodus sargus)"])
                == ["Panulirus argus | Langouste des Caraïbes", "Diplodus sargus | Sar"])
        #expect(names(keywords: ["Mérou (Epinephelus marginatus); Panulirus argus (Langouste des Caraïbes)"])
                == ["Epinephelus marginatus | Mérou", "Panulirus argus | Langouste des Caraïbes"])
    }

    @Test func scientificNameFirstIsUnchanged() {
        #expect(names(keywords: ["Panulirus argus (Langouste des Caraïbes)"])
                == ["Panulirus argus | Langouste des Caraïbes"])
    }

    // MARK: Titles and captions

    @Test func captionIsStillTrimmedToTheName() {
        #expect(names(caption: "Diver with Giant Moray (Gymnothorax javanicus)")
                == ["Gymnothorax javanicus | Giant Moray"])
        #expect(names(caption: "A green sea turtle (Chelonia mydas) near the reef")
                == ["Chelonia mydas | green sea turtle"])
    }

    @Test func keywordNameReplacesTheTitleOneInPlace() {
        let text = "Langouste des Caraïbes (Panulirus argus)"
        #expect(names(keywords: ["Mérou (Epinephelus marginatus)", text], title: text)
                == ["Panulirus argus | Langouste des Caraïbes", "Epinephelus marginatus | Mérou"])
    }

    @Test func keywordNameReplacesTheCaptionOneInEitherOrder() {
        let caption = "A great barracuda (Sphyraena barracuda)"
        #expect(names(keywords: ["Sphyraena barracuda (Barracuda)"], caption: caption)
                == ["Sphyraena barracuda | Barracuda"])
        #expect(names(keywords: ["Barracuda (Sphyraena barracuda)"], caption: caption)
                == ["Sphyraena barracuda | Barracuda"])
        // A keyword with the scientific name only keeps the caption's common name.
        #expect(names(keywords: ["Sphyraena barracuda"], caption: caption)
                == ["Sphyraena barracuda | great barracuda"])
    }
}
