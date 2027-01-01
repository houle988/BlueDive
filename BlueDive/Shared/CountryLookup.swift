import SwiftUI

/// Centralised country-name-to-flag and accent-colour lookup.
/// Supports English, French Canadian, German, Dutch, Norwegian Bokmål, Spanish, and Italian country names with accent-insensitive matching.
enum CountryLookup {

    // MARK: - Public API

    /// Resolves a country name to its emoji flag and accent colour.
    /// Returns a white flag with grey colour when the country is unknown.
    static func resolve(_ country: String?) -> (flag: String, color: Color) {
        guard let code = code(for: country), let flag = emojiFlag(for: code) else {
            return ("🏳️", .gray)
        }
        let color = accentColor[code] ?? .cyan
        return (flag, color)
    }

    /// The country's emoji flag, or nil when the name matches no known country (for text that
    /// shows the flag only beside a recognised country, without `resolve`'s white flag).
    static func flag(for country: String?) -> String? {
        code(for: country).flatMap { emojiFlag(for: $0) }
    }

    // MARK: - Private helpers

    /// The ISO code of a country name, ignoring surrounding spaces, case and accents.
    private static func code(for country: String?) -> String? {
        guard let trimmed = country?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return normalizedNameToCode[normalizedKey(trimmed)]
    }

    /// Strips diacritics and lowercases a string for accent-insensitive lookups.
    private static func normalizedKey(_ string: String) -> String {
        // iOS smart punctuation types a typographic apostrophe ("Costa d’Avorio"); the keys use "'".
        string.lowercased()
            .folding(options: .diacriticInsensitive, locale: Locale(identifier: "en"))
            .replacingOccurrences(of: "\u{2019}", with: "'")
    }

    /// Builds the regional-indicator emoji flag from an ISO 3166-1 alpha-2 code.
    private static func emojiFlag(for code: String) -> String? {
        let base: UInt32 = 127397 // Regional Indicator Symbol base
        let flag = code.uppercased().unicodeScalars.compactMap { UnicodeScalar(base + $0.value) }.map { String($0) }.joined()
        return flag.isEmpty ? nil : flag
    }

    /// Country name lookup with keys normalized (diacritics stripped) for accent-insensitive matching.
    private static let normalizedNameToCode: [String: String] = {
        Dictionary(nameToCode.map { (normalizedKey($0.key), $0.value) }, uniquingKeysWith: { first, _ in first })
    }()

    // MARK: - Country name → ISO code

    // swiftlint:disable:next line_length
    private static let nameToCode: [String: String] = [
        // A
        "afghanistan": "af", "albania": "al", "algeria": "dz", "andorra": "ad", "angola": "ao",
        "antigua and barbuda": "ag", "argentina": "ar", "armenia": "am", "australia": "au", "austria": "at",
        "azerbaijan": "az",
        // B
        "bahamas": "bs", "bahrain": "bh", "bangladesh": "bd", "barbados": "bb", "belarus": "by",
        "belgium": "be", "belize": "bz", "benin": "bj", "bhutan": "bt", "bolivia": "bo",
        "bosnia and herzegovina": "ba", "botswana": "bw", "brazil": "br", "brunei": "bn", "bulgaria": "bg",
        "burkina faso": "bf", "burundi": "bi",
        // C
        "cabo verde": "cv", "cape verde": "cv", "cambodia": "kh", "cameroon": "cm", "canada": "ca",
        "central african republic": "cf", "chad": "td", "chile": "cl", "china": "cn", "colombia": "co",
        "comoros": "km", "congo": "cg", "costa rica": "cr", "croatia": "hr", "cuba": "cu",
        "cyprus": "cy", "czech republic": "cz", "czechia": "cz",
        // D
        "denmark": "dk", "djibouti": "dj", "dominica": "dm", "dominican republic": "do",
        // E
        "east timor": "tl", "timor-leste": "tl", "ecuador": "ec", "egypt": "eg", "el salvador": "sv",
        "equatorial guinea": "gq", "eritrea": "er", "estonia": "ee", "eswatini": "sz", "ethiopia": "et",
        // F
        "fiji": "fj", "finland": "fi", "france": "fr",
        // G
        "gabon": "ga", "gambia": "gm", "georgia": "ge", "germany": "de", "ghana": "gh",
        "greece": "gr", "grenada": "gd", "guatemala": "gt", "guinea": "gn", "guinea-bissau": "gw",
        "guyana": "gy",
        // H
        "haiti": "ht", "honduras": "hn", "hungary": "hu",
        // I
        "iceland": "is", "india": "in", "indonesia": "id", "iran": "ir", "iraq": "iq",
        "ireland": "ie", "israel": "il", "italy": "it", "ivory coast": "ci", "côte d'ivoire": "ci",
        // J
        "jamaica": "jm", "japan": "jp", "jordan": "jo",
        // K
        "kazakhstan": "kz", "kenya": "ke", "kiribati": "ki", "korea, north": "kp", "north korea": "kp",
        "korea, south": "kr", "south korea": "kr", "kuwait": "kw", "kyrgyzstan": "kg",
        // L
        "laos": "la", "latvia": "lv", "lebanon": "lb", "lesotho": "ls", "liberia": "lr",
        "libya": "ly", "liechtenstein": "li", "lithuania": "lt", "luxembourg": "lu",
        // M
        "madagascar": "mg", "malawi": "mw", "malaysia": "my", "maldives": "mv", "mali": "ml",
        "malta": "mt", "marshall islands": "mh", "mauritania": "mr", "mauritius": "mu", "mexico": "mx",
        "micronesia": "fm", "moldova": "md", "monaco": "mc", "mongolia": "mn", "montenegro": "me",
        "morocco": "ma", "mozambique": "mz", "myanmar": "mm",
        // N
        "namibia": "na", "nauru": "nr", "nepal": "np", "netherlands": "nl", "new zealand": "nz",
        "nicaragua": "ni", "niger": "ne", "nigeria": "ng", "north macedonia": "mk", "norway": "no",
        // O
        "oman": "om",
        // P
        "pakistan": "pk", "palau": "pw", "palestine": "ps", "panama": "pa", "papua new guinea": "pg",
        "paraguay": "py", "peru": "pe", "philippines": "ph", "poland": "pl", "portugal": "pt",
        // Q
        "qatar": "qa",
        // R
        "romania": "ro", "russia": "ru", "rwanda": "rw",
        // S
        "saint kitts and nevis": "kn", "saint lucia": "lc", "saint vincent and the grenadines": "vc",
        "samoa": "ws", "san marino": "sm", "sao tome and principe": "st", "saudi arabia": "sa",
        "senegal": "sn", "serbia": "rs", "seychelles": "sc", "sierra leone": "sl", "singapore": "sg",
        "slovakia": "sk", "slovenia": "si", "solomon islands": "sb", "somalia": "so", "south africa": "za",
        "south sudan": "ss", "spain": "es", "sri lanka": "lk", "sudan": "sd", "suriname": "sr",
        "sweden": "se", "switzerland": "ch", "syria": "sy",
        // T
        "taiwan": "tw", "tajikistan": "tj", "tanzania": "tz", "thailand": "th", "togo": "tg",
        "tonga": "to", "trinidad and tobago": "tt", "tunisia": "tn", "turkey": "tr", "türkiye": "tr",
        "turkmenistan": "tm", "tuvalu": "tv",
        // U
        "uganda": "ug", "ukraine": "ua", "united arab emirates": "ae", "uae": "ae",
        "united kingdom": "gb", "uk": "gb", "england": "gb", "scotland": "gb", "wales": "gb",
        "united states": "us", "usa": "us", "united states of america": "us",
        "uruguay": "uy", "uzbekistan": "uz",
        // V
        "vanuatu": "vu", "vatican city": "va", "venezuela": "ve", "vietnam": "vn", "viet nam": "vn",
        // Y
        "yemen": "ye",
        // Z
        "zambia": "zm", "zimbabwe": "zw",
        // Territories & dependencies commonly visited for diving
        "aruba": "aw", "bermuda": "bm", "bonaire": "bq", "cayman islands": "ky",
        "curaçao": "cw", "curacao": "cw", "french polynesia": "pf", "guadeloupe": "gp",
        "guam": "gu", "martinique": "mq", "new caledonia": "nc", "puerto rico": "pr",
        "réunion": "re", "reunion": "re", "turks and caicos islands": "tc", "turks and caicos": "tc",
        "u.s. virgin islands": "vi", "us virgin islands": "vi", "british virgin islands": "vg",
        "american samoa": "as", "cook islands": "ck", "faroe islands": "fo",
        "french guiana": "gf", "gibraltar": "gi", "greenland": "gl", "hong kong": "hk",
        "macau": "mo", "macao": "mo", "mayotte": "yt", "montserrat": "ms",
        "niue": "nu", "norfolk island": "nf", "northern mariana islands": "mp",
        "pitcairn islands": "pn", "saint helena": "sh", "saint pierre and miquelon": "pm",
        "sint maarten": "sx", "tokelau": "tk", "wallis and futuna": "wf",
        "western sahara": "eh", "åland islands": "ax", "aland islands": "ax",
        // Netherlands Antilles dissolved in 2010; Bonaire became a Dutch special municipality (BQ)
        "dutch antilles": "bq", "netherlands antilles": "bq",
        // French Canadian (fr-CA) country names
        // A
        "albanie": "al", "algérie": "dz", "allemagne": "de", "andorre": "ad",
        "antigua-et-barbuda": "ag", "arabie saoudite": "sa", "argentine": "ar", "arménie": "am",
        "australie": "au", "autriche": "at", "azerbaïdjan": "az", "afrique du sud": "za",
        "antilles néerlandaises": "bq",
        // B
        "bahreïn": "bh", "belgique": "be", "bélize": "bz", "bénin": "bj", "bhoutan": "bt",
        "biélorussie": "by", "birmanie": "mm", "bolivie": "bo",
        "bosnie-herzégovine": "ba", "brésil": "br", "brunéi": "bn", "bulgarie": "bg",
        "bermudes": "bm",
        // C
        "cambodge": "kh", "cameroun": "cm", "cap-vert": "cv",
        "centrafrique": "cf", "république centrafricaine": "cf", "chine": "cn", "chypre": "cy",
        "colombie": "co", "comores": "km", "corée du nord": "kp", "corée du sud": "kr",
        "croatie": "hr", "tchéquie": "cz", "république tchèque": "cz",
        // D
        "danemark": "dk",
        "république dominicaine": "do", "dominique": "dm",
        // E
        "écosse": "gb", "égypte": "eg", "émirats arabes unis": "ae", "eau": "ae",
        "équateur": "ec", "érythrée": "er", "espagne": "es", "estonie": "ee",
        "états-unis": "us", "états-unis d'amérique": "us", "éthiopie": "et",
        // F
        "fidji": "fj", "finlande": "fi",
        // G
        "gambie": "gm", "géorgie": "ge", "grenade": "gd", "grèce": "gr",
        "guinée": "gn", "guinée-bissau": "gw", "guinée équatoriale": "gq",
        "guyane": "gy", "guyane française": "gf",
        // H
        "haïti": "ht", "hongrie": "hu",
        // I
        "île maurice": "mu", "îles cook": "ck", "îles marshall": "mh", "îles salomon": "sb",
        "îles féroé": "fo", "îles caïmans": "ky", "îles vierges américaines": "vi",
        "îles vierges britanniques": "vg", "îles mariannes du nord": "mp",
        "îles pitcairn": "pn", "îles turques-et-caïques": "tc",
        "inde": "in", "indonésie": "id", "irak": "iq", "irlande": "ie",
        "islande": "is", "israël": "il", "italie": "it",
        // J
        "jamaïque": "jm", "japon": "jp", "jordanie": "jo",
        // K
        "kirghizistan": "kg",
        // L
        "lettonie": "lv", "liban": "lb", "libye": "ly", "lituanie": "lt",
        // M
        "macédoine du nord": "mk", "malaisie": "my", "mauritanie": "mr", "mexique": "mx",
        "micronésie": "fm", "moldavie": "md", "mongolie": "mn", "monténégro": "me",
        "maroc": "ma",
        // N
        "namibie": "na", "népal": "np", "norvège": "no",
        "nouvelle-calédonie": "nc", "nouvelle-zélande": "nz",
        // O
        // P
        "palaos": "pw", "papouasie-nouvelle-guinée": "pg",
        "pays-bas": "nl", "pérou": "pe", "pologne": "pl",
        "polynésie française": "pf", "porto rico": "pr",
        // Q
        // R
        "la réunion": "re", "roumanie": "ro", "royaume-uni": "gb", "russie": "ru",
        // S
        "sahara occidental": "eh", "saint-kitts-et-nevis": "kn", "sainte-lucie": "lc",
        "saint-vincent-et-les-grenadines": "vc",
        "saint-marin": "sm", "são tomé-et-príncipe": "st", "sénégal": "sn",
        "serbie": "rs", "singapour": "sg", "slovaquie": "sk", "slovénie": "si",
        "somalie": "so", "soudan": "sd", "soudan du sud": "ss",
        "suède": "se", "suisse": "ch", "syrie": "sy",
        "saint-pierre-et-miquelon": "pm", "sainte-hélène": "sh",
        // T
        "tadjikistan": "tj", "tanzanie": "tz", "taïwan": "tw", "tchad": "td",
        "thaïlande": "th", "timor oriental": "tl", "trinité-et-tobago": "tt",
        "tunisie": "tn", "turkménistan": "tm", "turquie": "tr",
        // U
        "ouganda": "ug", "ouzbékistan": "uz",
        // V
        "cité du vatican": "va",
        "viêt nam": "vn", "viêtnam": "vn",
        // W
        "wallis-et-futuna": "wf",
        // Y
        "yémen": "ye",
        // Z
        "zambie": "zm",
        // German (de) country names
        // A
        "ägypten": "eg", "äquatorialguinea": "gq", "äthiopien": "et",
        "albanien": "al", "algerien": "dz", "antigua und barbuda": "ag",
        "argentinien": "ar", "armenien": "am", "aserbaidschan": "az",
        "australien": "au", "österreich": "at",
        // B
        "bangladesch": "bd", "belgien": "be", "bolivien": "bo",
        "bosnien und herzegowina": "ba", "brasilien": "br", "bulgarien": "bg",
        "weißrussland": "by", "weissrussland": "by",
        // D
        "deutschland": "de", "dominikanische republik": "do", "dschibuti": "dj",
        // E
        "elfenbeinküste": "ci", "estland": "ee",
        // F
        "fidschi": "fj", "finnland": "fi", "frankreich": "fr",
        // G
        "gabun": "ga", "georgien": "ge", "griechenland": "gr", "großbritannien": "gb", "grossbritannien": "gb",
        // I
        "indien": "in", "indonesien": "id", "irland": "ie", "island": "is", "italien": "it",
        // J
        "jamaika": "jm", "jemen": "ye", "jordanien": "jo",
        // K
        "kaimaninseln": "ky", "kambodscha": "kh", "kamerun": "cm", "kanada": "ca",
        "kap verde": "cv", "kasachstan": "kz", "katar": "qa", "kenia": "ke",
        "kirgisistan": "kg", "kolumbien": "co", "komoren": "km", "kongo": "cg",
        "kroatien": "hr", "kuba": "cu",
        // L
        "lettland": "lv", "libanon": "lb", "libyen": "ly", "litauen": "lt", "luxemburg": "lu",
        // M
        "madagaskar": "mg", "malediven": "mv", "marokko": "ma", "marshallinseln": "mh",
        "mauretanien": "mr", "mexiko": "mx", "mikronesien": "fm",
        "moldau": "md", "moldawien": "md", "mongolei": "mn", "mosambik": "mz",
        // N
        "neukaledonien": "nc", "neuseeland": "nz",
        "niederländische antillen": "bq",
        "niederlande": "nl", "nordkorea": "kp", "nordmazedonien": "mk",
        "nördliche marianen": "mp", "norfolkinsel": "nf", "norwegen": "no",
        // O
        "osttimor": "tl",
        // P
        "palästina": "ps", "papua-neuguinea": "pg", "philippinen": "ph",
        "pitcairninseln": "pn", "polen": "pl",
        // R
        "ruanda": "rw", "rumänien": "ro", "russland": "ru",
        // S
        "salomonen": "sb", "sambia": "zm", "são tomé und príncipe": "st",
        "saudi-arabien": "sa", "schweden": "se", "schweiz": "ch",
        "serbien": "rs", "seychellen": "sc", "simbabwe": "zw", "singapur": "sg",
        "slowakei": "sk", "slowenien": "si", "spanien": "es",
        "südafrika": "za", "südkorea": "kr", "südsudan": "ss", "syrien": "sy",
        // T
        "tadschikistan": "tj", "tansania": "tz", "tschad": "td",
        "tschechien": "cz", "tschechische republik": "cz",
        "trinidad und tobago": "tt", "tunesien": "tn", "türkei": "tr",
        // U
        "ungarn": "hu", "usbekistan": "uz",
        // V
        "vatikanstadt": "va", "vereinigte arabische emirate": "ae", "vae": "ae",
        "vereinigte staaten": "us", "vereinigte staaten von amerika": "us",
        "vereinigtes königreich": "gb",
        // W
        "wallis und futuna": "wf", "westsahara": "eh",
        // Z
        "zentralafrikanische republik": "cf", "zypern": "cy",
        // German territory names
        "amerikanisch-samoa": "as", "amerikanische jungferninseln": "vi",
        "britische jungferninseln": "vg", "cookinseln": "ck", "färöer": "fo",
        "französisch-guayana": "gf", "französisch-polynesien": "pf",
        "grönland": "gl", "hongkong": "hk",
        "saint-pierre und miquelon": "pm", "st. helena": "sh",
        "turks- und caicosinseln": "tc", "ålandinseln": "ax",
        // Dutch (nl) country names
        // A
        "albanië": "al", "algerije": "dz", "antigua en barbuda": "ag",
        "argentinië": "ar", "armenië": "am", "australië": "au",
        "azerbeidzjan": "az", "amerikaans-samoa": "as", "amerikaanse maagdeneilanden": "vi",
        // B
        "bahama's": "bs", "bahrein": "bh", "belgië": "be",
        "bosnië en herzegovina": "ba", "brazilië": "br", "bulgarije": "bg",
        "britse maagdeneilanden": "vg",
        // C
        "cambodja": "kh", "centraal-afrikaanse republiek": "cf", "chili": "cl",
        "comoren": "km", "cookeilanden": "ck",
        // D
        "democratische republiek congo": "cd", "denemarken": "dk", "dominicaanse republiek": "do",
        "duitsland": "de",
        // E
        "egypte": "eg", "equatoriaal-guinea": "gq", "ethiopië": "et",
        // F
        "filipijnen": "ph", "frankrijk": "fr", "faeröer": "fo",
        "frans-guyana": "gf", "frans-polynesië": "pf",
        // G
        "georgië": "ge", "griekenland": "gr", "groot-brittannië": "gb",
        "guinee": "gn", "guinee-bissau": "gw", "groenland": "gl",
        // H
        "hongarije": "hu",
        // I
        "ierland": "ie", "ijsland": "is", "indonesië": "id",
        "italië": "it", "ivoorkust": "ci",
        // J
        "jordanië": "jo",
        // K
        "kaapverdië": "cv", "kaaimaneilanden": "ky", "kameroen": "cm",
        "kazachstan": "kz", "kirgizië": "kg", "koeweit": "kw",
        "kroatië": "hr",
        // L
        "letland": "lv", "libië": "ly", "litouwen": "lt",
        // M
        "macedonië": "mk", "maldiven": "mv", "maleisië": "my",
        "marshalleilanden": "mh", "mauritanië": "mr", "moldavië": "md",
        "mongolië": "mn",
        // N
        "namibië": "na", "nederland": "nl", "nieuw-zeeland": "nz",
        "noord-korea": "kp", "noord-macedonië": "mk", "noorwegen": "no",
        "nieuw-caledonië": "nc",
        // O
        "oeganda": "ug", "oekraïne": "ua", "oezbekistan": "uz",
        "oostenrijk": "at", "oost-timor": "tl",
        // P
        "papoea-nieuw-guinea": "pg", "palestina": "ps",
        // R
        "roemenië": "ro", "rusland": "ru",
        // S
        "saint kitts en nevis": "kn", "saint vincent en de grenadines": "vc", "salomonseilanden": "sb",
        "saudi-arabië": "sa", "servië": "rs", "slovenië": "si",
        "slowakije": "sk", "soedan": "sd", "somalië": "so",
        "spanje": "es", "syrië": "sy", "sint-maarten": "sx",
        // T
        "tadzjikistan": "tj", "trinidad en tobago": "tt", "tsjaad": "td",
        "tsjechië": "cz", "tunesië": "tn", "turkije": "tr",
        "turks- en caicoseilanden": "tc",
        // V
        "vaticaanstad": "va", "verenigd koninkrijk": "gb", "verenigde arabische emiraten": "ae",
        "verenigde staten": "us", "verenigde staten van amerika": "us",
        // W
        "westelijke sahara": "eh", "wit-rusland": "by",
        // Z
        "zuid-afrika": "za", "zuid-korea": "kr", "zuid-soedan": "ss",
        "zweden": "se", "zwitserland": "ch",
        // Norwegian Bokmål (nb) country names
        // A
        "amerikansk samoa": "as", "amerikas forente stater": "us", "antigua og barbuda": "ag",
        "aserbajdsjan": "az",
        // B
        "belgia": "be", "bosnia-hercegovina": "ba", "bosnia og hercegovina": "ba",
        "brasil": "br",
        // C
        "caymanøyene": "ky", "cookøyene": "ck",
        // D
        "danmark": "dk", "de amerikanske jomfruøyene": "vi", "de britiske jomfruøyene": "vg",
        "de forente arabiske emirater": "ae", "den demokratiske republikken kongo": "cd", "den dominikanske republikk": "do",
        "den sentralafrikanske republikk": "cf",
        // E
        "ekvatorial-guinea": "gq", "elfenbenskysten": "ci", "etiopia": "et",
        // F
        "filippinene": "ph", "forente arabiske emirater": "ae", "frankrike": "fr",
        "fransk guyana": "gf", "fransk polynesia": "pf", "færøyene": "fo",
        // G
        "grønland": "gl",
        // H
        "hellas": "gr", "hviterussland": "by",
        // I
        "italia": "it",
        // K
        "kambodsja": "kh", "kapp verde": "cv", "kasakhstan": "kz",
        "kina": "cn", "komorene": "km", "kroatia": "hr",
        "kypros": "cy",
        // M
        "maldivene": "mv", "marshalløyene": "mh", "mikronesia": "fm",
        "mikronesiaføderasjonen": "fm",
        // N
        "nord-korea": "kp", "nord-makedonia": "mk", "norge": "no",
        "ny-caledonia": "nc",
        // P
        "papua ny-guinea": "pg",
        // S
        "saint kitts og nevis": "kn", "saint vincent og grenadinene": "vc", "salomonøyene": "sb",
        "saudi-arabia": "sa", "seychellene": "sc", "spania": "es",
        "storbritannia": "gb", "surinam": "sr", "sveits": "ch",
        "sverige": "se", "sør-afrika": "za", "sør-korea": "kr",
        "sør-sudan": "ss",
        // T
        "tadsjikistan": "tj", "trinidad og tobago": "tt", "tsjad": "td",
        "tsjekkia": "cz", "turks- og caicosøyene": "tc", "tyrkia": "tr",
        "tyskland": "de",
        // U
        "ukraina": "ua",
        // V
        "vatikanstaten": "va", "vest-sahara": "eh",
        // Ø
        "øst-timor": "tl", "østerrike": "at",
        // Spanish (es) country names
        // A
        "afganistán": "af", "alemania": "de", "antigua y barbuda": "ag",
        "arabia saudí": "sa", "arabia saudita": "sa", "argelia": "dz",
        "azerbaiyán": "az",
        // B
        "bangladés": "bd", "baréin": "bh", "bélgica": "be",
        "belice": "bz", "bermudas": "bm", "bielorrusia": "by",
        "birmania": "mm", "bosnia y herzegovina": "ba", "botsuana": "bw",
        "bután": "bt",
        // C
        "camboya": "kh", "camerún": "cm", "catar": "qa",
        "chequia": "cz", "chipre": "cy", "ciudad del vaticano": "va",
        "comoras": "km", "corea del norte": "kp", "corea del sur": "kr",
        "costa de marfil": "ci", "croacia": "hr", "curazao": "cw",
        // D
        "dinamarca": "dk",
        // E
        "ee. uu.": "us", "eeuu": "us", "egipto": "eg",
        "emiratos árabes unidos": "ae", "eslovaquia": "sk", "eslovenia": "si",
        "españa": "es", "estados unidos": "us", "estados unidos de américa": "us",
        // F
        "filipinas": "ph", "finlandia": "fi", "fiyi": "fj",
        "francia": "fr",
        // G
        "gran bretaña": "gb", "granada": "gd", "grecia": "gr",
        "groenlandia": "gl", "guadalupe": "gp", "guayana francesa": "gf",
        "guinea ecuatorial": "gq", "guinea-bisáu": "gw",
        // H
        "holanda": "nl", "hungría": "hu",
        // I
        "irlanda": "ie", "islandia": "is", "islas caimán": "ky",
        "islas cook": "ck", "islas feroe": "fo", "islas marshall": "mh",
        "islas salomón": "sb", "islas turcas y caicos": "tc", "islas vírgenes británicas": "vg",
        "islas vírgenes de los estados unidos": "vi", "islas vírgenes estadounidenses": "vi",
        // J
        "jordania": "jo",
        // K
        "kazajistán": "kz", "kirguistán": "kg",
        // L
        "letonia": "lv", "líbano": "lb", "libia": "ly",
        "lituania": "lt", "luxemburgo": "lu",
        // M
        "macedonia del norte": "mk", "malasia": "my", "malaui": "mw",
        "maldivas": "mv", "marruecos": "ma", "martinica": "mq",
        "mauricio": "mu", "moldavia": "md",
        // N
        "noruega": "no", "nueva caledonia": "nc", "nueva zelanda": "nz",
        // P
        "países bajos": "nl", "papúa nueva guinea": "pg", "polinesia francesa": "pf",
        "polonia": "pl",
        // R
        "reino unido": "gb", "república centroafricana": "cf", "república checa": "cz",
        "república democrática del congo": "cd", "república dominicana": "do", "rumania": "ro",
        "rusia": "ru",
        // S
        "samoa americana": "as", "san cristóbal y nieves": "kn", "san vicente y las granadinas": "vc",
        "santa lucía": "lc", "sierra leona": "sl", "siria": "sy",
        "sudáfrica": "za", "sudán del sur": "ss", "suecia": "se",
        "suiza": "ch",
        // T
        "tailandia": "th", "tayikistán": "tj", "trinidad y tobago": "tt",
        "túnez": "tn", "turquía": "tr",
        // U
        "ucrania": "ua",
        // Y
        "yibuti": "dj",
        // Z
        "zimbabue": "zw",
        // Italian (it) country names
        // A
        "anguilla": "ai", "antartide": "aq", "antigua e barbuda": "ag",
        "antille olandesi": "bq", "azerbaigian": "az",
        // B
        "belgio": "be", "bielorussia": "by", "bosnia ed erzegovina": "ba",
        "bosnia-erzegovina": "ba", "brasile": "br",
        "bermude": "bm",
        // C
        "cambogia": "kh", "capo verde": "cv", "cechia": "cz",
        "ciad": "td", "cile": "cl", "cina": "cn",
        "cipro": "cy", "città del vaticano": "va", "comore": "km",
        "corea del nord": "kp", "corea del sud": "kr", "costa d'avorio": "ci",
        "croazia": "hr",
        // D
        "danimarca": "dk",
        // E
        "egitto": "eg", "emirati arabi uniti": "ae",
        // F
        "figi": "fj", "filippine": "ph",
        // G
        "galles": "gb", "germania": "de", "giamaica": "jm",
        "giappone": "jp", "gibilterra": "gi", "gibuti": "dj",
        "giordania": "jo", "gran bretagna": "gb", "guadalupa": "gp",
        "guernsey": "gg", "guinea equatoriale": "gq", "guyana francese": "gf",
        "guiana francese": "gf",
        // I
        "inghilterra": "gb", "islanda": "is", "isola di man": "im",
        "isola norfolk": "nf", "isole åland": "ax", "isole canarie": "ic",
        "isole cayman": "ky", "isole cocos (keeling)": "cc", "isole cook": "ck",
        "isole falkland": "fk", "isole feroe": "fo", "isole fær øer": "fo",
        "isole marianne settentrionali": "mp", "isole marshall": "mh", "isole pitcairn": "pn",
        "isole salomone": "sb", "isole turche e caiche": "tc", "isole turks e caicos": "tc",
        "isole vergini americane": "vi", "isole vergini britanniche": "vg", "isole vergini statunitensi": "vi",
        "isole vergini usa": "vi", "israele": "il",
        "isola di maurizio": "mu", "isola di natale": "cx", "isole bermuda": "bm",
        "isole comore": "km", "isole del capo verde": "cv", "isole figi": "fj",
        "isole maldive": "mv", "isole seicelle": "sc",
        // J
        "jersey": "je",
        // K
        "kazakistan": "kz", "kosovo": "xk",
        // L
        "la riunione": "re", "lettonia": "lv", "lussemburgo": "lu",
        // M
        "macedonia": "mk", "macedonia del nord": "mk", "malesia": "my", "maldive": "mv",
        "marocco": "ma", "messico": "mx", "mozambico": "mz",
        "maurizio": "mu",
        // N
        "norvegia": "no", "nuova caledonia": "nc", "nuova zelanda": "nz",
        // O
        "olanda": "nl",
        // P
        "paesi bassi": "nl", "papua nuova guinea": "pg", "polinesia francese": "pf",
        "portogallo": "pt", "portorico": "pr",
        // R
        "regno unito": "gb", "repubblica ceca": "cz", "repubblica centrafricana": "cf",
        "repubblica del congo": "cg", "repubblica democratica del congo": "cd", "repubblica dominicana": "do",
        "riunione": "re",
        "repubblica del sudafrica": "za",
        // S
        "sahara occidentale": "eh", "saint kitts e nevis": "kn", "saint martin": "mf",
        "saint vincent e grenadine": "vc", "saint-barthélemy": "bl", "saint-pierre e miquelon": "pm",
        "samoa americane": "as", "san kitts e nevis": "kn", "san vincenzo e grenadine": "vc",
        "sant'elena": "sh", "são tomé e príncipe": "st", "sark": "cq",
        "scozia": "gb", "slovacchia": "sk", "spagna": "es",
        "seicelle": "sc",
        "stati federati di micronesia": "fm", "stati uniti": "us", "stati uniti d'america": "us", "sud sudan": "ss",
        "sudan del sud": "ss", "svalbard e jan mayen": "sj", "svezia": "se",
        "svizzera": "ch", "swaziland": "sz",
        // T
        "tagikistan": "tj", "territori palestinesi": "ps", "thailandia": "th",
        "timor est": "tl", "timor leste": "tl", "trinidad e tobago": "tt",
        "tristan da cunha": "ta", "turchia": "tr",
        // U
        "ucraina": "ua", "ungheria": "hu",
        // V
        "vaticano": "va",
        // W
        "wallis e futuna": "wf",
        // Canary Islands (ic) in the other app languages, as the Italian "isole canarie"
        "canary islands": "ic", "îles canaries": "ic", "kanarische inseln": "ic",
        "canarische eilanden": "ic", "kanariøyene": "ic", "islas canarias": "ic",
    ]

    // MARK: - ISO code → accent colour

    /// Accent colour for the background circle behind the country flag.
    private static let accentColor: [String: Color] = [
        // A
        "af": .green, "al": .red, "dz": .green, "ad": .red, "ao": .red,
        "ag": .red, "ar": .cyan, "am": .orange, "au": .blue, "at": .red,
        "as": .blue, "az": .cyan, "aw": .cyan,
        // B
        "bs": .cyan, "bh": .red, "bd": .green, "bb": .blue, "by": .red,
        "be": .yellow, "bz": .blue, "bj": .green, "bt": .orange, "bo": .green,
        "ba": .blue, "bw": .cyan, "br": .green, "bn": .yellow, "bg": .green,
        "bf": .green, "bi": .red, "bm": .red, "bq": .blue,
        // C
        "cv": .blue, "kh": .red, "cm": .green, "ca": .red, "cf": .blue,
        "td": .blue, "cl": .red, "cn": .red, "co": .yellow, "km": .green,
        "cg": .green, "cr": .red, "hr": .red, "cu": .blue, "cy": .orange,
        "cz": .blue, "cw": .blue, "ck": .blue,
        // D
        "dk": .red, "dj": .cyan, "dm": .green, "do": .red,
        // E
        "tl": .red, "ec": .yellow, "eg": .red, "sv": .blue, "gq": .green,
        "er": .blue, "ee": .blue, "sz": .blue, "et": .green,
        // F
        "fj": .cyan, "fi": .blue, "fr": .blue, "fo": .blue,
        // G
        "ga": .green, "gm": .red, "ge": .red, "de": .orange, "gh": .green,
        "gr": .blue, "gd": .red, "gt": .cyan, "gn": .green, "gw": .red,
        "gy": .green, "gi": .red, "gl": .red, "gp": .blue, "gu": .blue,
        // H
        "ht": .blue, "hn": .blue, "hu": .red, "hk": .red,
        // I
        "is": .blue, "in": .orange, "id": .red, "ir": .green, "iq": .red,
        "ie": .green, "il": .blue, "it": .green, "ci": .orange,
        // J
        "jm": .green, "jp": .red, "jo": .red,
        // K
        "kz": .cyan, "ke": .red, "ki": .red, "kp": .red, "kr": .blue,
        "kw": .green, "kg": .red, "ky": .blue,
        // L
        "la": .red, "lv": .red, "lb": .red, "ls": .blue, "lr": .red,
        "ly": .green, "li": .blue, "lt": .yellow, "lu": .cyan,
        // M
        "mg": .red, "mw": .red, "my": .blue, "mv": .red, "ml": .green,
        "mt": .red, "mh": .blue, "mr": .green, "mu": .red, "mx": .green,
        "fm": .blue, "md": .blue, "mc": .red, "mn": .red, "me": .red,
        "ma": .red, "mz": .green, "mm": .yellow, "mq": .blue, "ms": .blue,
        "mo": .green, "yt": .blue, "mp": .blue,
        // N
        "na": .blue, "nr": .blue, "np": .red, "nl": .orange, "nz": .blue,
        "ni": .blue, "ne": .orange, "ng": .green, "mk": .red, "no": .red,
        "nc": .blue, "nu": .yellow, "nf": .green,
        // O
        "om": .red,
        // P
        "pk": .green, "pw": .cyan, "ps": .green, "pa": .red, "pg": .red,
        "py": .red, "pe": .red, "ph": .blue, "pl": .red, "pt": .green,
        "pr": .blue, "pn": .blue, "pm": .blue,
        // Q
        "qa": .purple,
        // R
        "ro": .blue, "ru": .blue, "rw": .blue, "re": .blue, "rs": .red,
        // S
        "kn": .green, "lc": .cyan, "vc": .blue, "ws": .red, "sm": .cyan,
        "st": .green, "sa": .green, "sn": .green, "sr": .green, "sc": .blue,
        "sl": .green, "sg": .red, "sk": .blue, "si": .blue, "sb": .blue,
        "so": .cyan, "za": .green, "ss": .green, "es": .red, "lk": .yellow,
        "sd": .green, "se": .blue, "ch": .red, "sy": .red, "sh": .blue,
        "sx": .red,
        // T
        "tw": .red, "tj": .red, "tz": .green, "th": .blue, "tg": .green,
        "to": .red, "tt": .red, "tn": .red, "tr": .red, "tm": .green,
        "tv": .cyan, "tc": .blue, "tk": .blue,
        // U
        "ug": .yellow, "ua": .blue, "ae": .green, "gb": .blue, "us": .blue,
        "uy": .blue, "uz": .cyan,
        // V
        "vu": .red, "va": .yellow, "ve": .yellow, "vn": .red, "vi": .blue, "vg": .blue,
        // W
        "wf": .red, "eh": .green,
        // Y
        "ye": .red,
        // Z
        "zm": .green, "zw": .green,
        // Åland
        "ax": .blue,
    ]
}
