import Testing
@testable import BlueDive

/// The common name read with a scientific name in a photo's IPTC text: a keyword is a label
/// (its whole text is the name), a title or caption a sentence (trimmed to the name).
@MainActor
struct ScientificNameDetectorTests {

    /// The detections, read with the app in `language` (English by default, whatever the
    /// device's or the app's language).
    private func names(keywords: [String]? = nil, caption: String? = nil, title: String? = nil,
                       language: AppLanguage = .english) -> [String] {
        ScientificNameDetector.detect(keywords: keywords, caption: caption, title: title, language: language)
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

    @Test func dutchArticlesCountOnlyInDutch() {
        for language in [AppLanguage.english, .frenchCanada, .spanish] {
            #expect(names(caption: "Étoile de mer (Asterias rubens)", language: language)
                    == ["Asterias rubens | Étoile de mer"])
            #expect(names(caption: "Une étoile de mer (Asterias rubens) sur le sable", language: language)
                    == ["Asterias rubens | étoile de mer"])
            #expect(names(caption: "Photo de Mérou (Epinephelus marginatus)", language: language)
                    == ["Epinephelus marginatus | Mérou"])
        }
        #expect(names(caption: "De gewone zeester (Asterias rubens)", language: .dutch)
                == ["Asterias rubens | gewone zeester"])
        #expect(names(caption: "Een gewone zeester (Asterias rubens)", language: .dutch)
                == ["Asterias rubens | gewone zeester"])
    }

    @Test func italianArticlesCountOnlyInItalian() {
        #expect(names(caption: "Il pesce pappagallo (Sparisoma cretense)", language: .italian)
                == ["Sparisoma cretense | pesce pappagallo"])
        #expect(names(caption: "Gli squali martello (Sphyrna lewini) in branco", language: .italian)
                == ["Sphyrna lewini | squali martello"])
        // In another language "Il" is not an article: the name starts at the capitalised word.
        #expect(names(caption: "Il pesce pappagallo (Sparisoma cretense)", language: .english)
                == ["Sparisoma cretense | Il pesce pappagallo"])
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
