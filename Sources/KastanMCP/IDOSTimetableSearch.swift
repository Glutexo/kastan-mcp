import Foundation
import Kastan

/// Resolve MCP arguments locally, keeping the IDOS defaults and custom slugs for direct requests.
extension IDOSClienting {
    func resolveTimetableArgument(_ value: String?) throws -> TransitTimetable {
        guard let value else { return try resolveTimetable(nil) }
        let matches = matchingTimetables(value)
        if matches.count > 1 {
            throw MCPToolError.ambiguousTimetable(value, matches)
        }
        return try matches.first ?? resolveTimetable(value)
    }

    /// The catalog filter returns every choice for a shared shortcut, never an invented URL slug.
    func matchingTimetables(_ query: String) -> [TransitTimetable] {
        let catalog = timetables
        let ids = IDOSTimetableSearch.shortcutIDs[IDOSTimetableSearch.key(query)] ?? []
        if !ids.isEmpty {
            return catalog.filter { ids.contains($0.slug) }
        }
        // Keep exact IDOS aliases and names ahead of word prefixes, e.g. Trains vs Trains + Buses.
        if let exact = try? resolveTimetable(query), catalog.contains(where: { $0.slug == exact.slug }) {
            return [exact]
        }
        return IDOSTimetableSearch.matchingNames(query, in: catalog)
    }
}

/// Same spellings as Kaštan CLI and the macOS picker. District codes take precedence for KV, KO and ML.
private enum IDOSTimetableSearch {
    private static let byIdentifier = [
        "vlaky": ["v", "t"],
        "autobusy": ["a", "b"],
        "vlakyautobusy": ["va", "av", "tb", "bt"],
        "vlakyautobusymhdvse": ["vše", "all"],
        "pid": ["praha", "pha"],
        "idsjmk": ["jmk", "brno", "bm"],

        // Aš already has the two-letter identifier "as".
        "adamov": ["ad"],
        "benesov": ["bn"],
        "bilina": ["bí"],
        "blansko": ["bk"],
        "bruntal": ["br"],
        "bystrice": ["bnp", "bp"],
        "breclav": ["bv"],
        "ceskalipa": ["čl"],
        "ceskebudejovice": ["čb"],
        "ceskykrumlov": ["čk"],
        "ceskytesin": ["čt"],
        "decin": ["dč"],
        "domazlice": ["do"],
        "duchcov": ["du"],
        "dvurkralove": ["dknl", "dkl"],
        "frydekmistek": ["fm"],
        "havirov": ["ha", "hav"],
        "havlickuvbrod": ["hb"],
        "hodonin": ["ho"],
        "hradeckralove": ["hk"],
        "hranice": ["hr"],
        "cheb": ["ch"],
        "chomutov": ["cv"],
        "chrudim": ["cr"],
        "jablonec": ["jn", "jnn"],
        "jachymov": ["já"],
        "jicin": ["jč"],
        "jihlava": ["ji"],
        "jindrichuvhradec": ["jh"],
        "kadan": ["kad"],
        "karlovyvary": ["kv"],
        "karvina": ["ka", "ki"],
        "kladno": ["kl"],
        "klasterecnadohri": ["klá", "kno"],
        "klatovy": ["kt"],
        "kolin": ["ko"],
        "kostelecnadorlici": ["kos", "kno"],
        "kralupy": ["knv"],
        "krnov": ["kr"],
        "kromeriz": ["km"],
        "kutnahora": ["kh"],
        "kyjov": ["kyj"],
        "liberec": ["lb"],
        "litomerice": ["lt"],
        "litomysl": ["lit"],
        "louny": ["ln"],
        "lovosice": ["lov"],
        "marianskelazne": ["ml"],
        "milevsko": ["mil"],
        "mladaboleslav": ["mb"],
        "most": ["mo", "mal"],
        "nachod": ["ná"],
        "novemestonamorave": ["nmnm", "nmm"],
        "novyjicin": ["nj"],
        "olomouc": ["ol"],
        "opava": ["op"],
        "orlova": ["or"],
        "ostrava": ["ov", "ova"],
        "ostrov": ["os"],
        "pardubice": ["pu", "pce"],
        "pelhrimov": ["pe"],
        "pisek": ["pí"],
        "plzen": ["pm", "plz"],
        "policka": ["pol"],
        "prostejov": ["pv"],
        "prelouc": ["přl"],
        "prerov": ["př"],
        "pribram": ["pb"],
        "rokycany": ["ro"],
        "roudnice": ["rnl", "rl"],
        "rychnov": ["rk", "rnk"],
        "ricany": ["ří"],
        "slany": ["sl"],
        "sokolov": ["so"],
        "strakonice": ["st"],
        "stribro": ["stř"],
        "studenka": ["stu"],
        "spindleruvmlyn": ["šm"],
        "sumperk": ["šu"],
        "tabor": ["tá"],
        "tachov": ["tc"],
        "teplice": ["tp"],
        "trutnov": ["tu"],
        "trebic": ["tř"],
        "trinec": ["tři"],
        "turnov": ["tur"],
        "tynistenadorlici": ["tno", "to"],
        "uherskehradiste": ["uh"],
        "ustinadlabem": ["únl", "úl"],
        "ustinadorlici": ["úno", "úo"],
        "valasskemezirici": ["val", "vm"],
        "varnsdorf": ["var"],
        "velkemezirici": ["vel", "vm"],
        "vimperk": ["vim"],
        "vlasim": ["vla"],
        "vrchlabi": ["vr"],
        "vsetin": ["vs"],
        "vyskov": ["vy"],
        "zabreh": ["záb"],
        "zlin": ["zl", "zao", "zo"],
        "znojmo": ["zn"],
        "zatec": ["žat"],
        "zdarnadsazavou": ["žr", "žns", "žs"],
    ]

    static let shortcutIDs: [String: [String]] = {
        var index: [String: [String]] = [:]
        for (slug, shortcuts) in byIdentifier {
            for shortcut in shortcuts {
                index[key(shortcut), default: []].append(slug)
            }
        }
        return index
    }()

    /// Only these non-city catalog names differ between Czech and English.
    private static let czechNames = [
        "vlakyautobusymhdvse": "Všechny jízdní řády",
        "vlaky": "Vlaky",
        "autobusy": "Autobusy",
        "vlakyautobusy": "Vlaky + autobusy",
        "pid": "Praha + PID",
    ]

    /// Match consecutive word beginnings, optionally omitting connecting words and city labels.
    static func matchingNames(_ query: String, in catalog: [TransitTimetable]) -> [TransitTimetable] {
        func words(_ text: String) -> [Substring] {
            key(text).split { $0.isWhitespace || "+/-.".contains($0) }
        }

        let terms = words(query)
        guard let first = terms.first else { return [] }
        func matches(_ name: String) -> Bool {
            let parts = words(name)
            func startsWithTerms(_ words: [Substring]) -> Bool {
                words.starts(with: terms) { word, term in word.hasPrefix(term) }
            }
            return startsWithTerms(parts) || startsWithTerms(parts.filter { !["nad", "na", "n", "a"].contains($0) })
        }

        let cityPrefix = "Urban Public Transport "
        return catalog.filter { timetable in
            let name = timetable.displayName
            if name.hasPrefix(cityPrefix) {
                let city = String(name.dropFirst(cityPrefix.count))
                if first == "urban" { return matches(name) }
                return matches(first == "mhd" ? "MHD " + city : city)
            }
            return matches(name) || czechNames[timetable.slug].map(matches) == true
        }
    }

    static func key(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "cs_CZ"))
    }
}
