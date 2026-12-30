import Foundation
import Kastan

/// IDOS may return the same wording in both languages. Translate only known passenger text,
/// leaving request values, exact selections, service IDs and machine-readable categories intact.
extension TransitLanguage {
    func timetable(_ source: TransitTimetable) -> TransitTimetable {
        guard self == .czech else { return source }
        var result = source
        let prefix = "Urban Public Transport "
        if let name = IDOSTimetableSearch.czechNames[source.slug] {
            result.displayName = name
        } else if source.displayName.hasPrefix(prefix) {
            result.displayName = "MHD " + source.displayName.dropFirst(prefix.count)
        }
        return result
    }

    private static let countries: [String: String] = {
        var codes = ["Great Britain": "GB", "Czech Republic": "CZ", "Česká republika": "CZ"]
        for locale in [Locale(identifier: "en"), Locale(identifier: "cs")] {
            for code in Locale.Region.isoRegions {
                if let name = locale.localizedString(forRegionCode: code.identifier) {
                    codes[name] = code.identifier
                }
            }
        }
        return codes
    }()

    private func placeLabel(_ value: String) -> String {
        if let code = Self.countries[value] {
            return Locale(identifier: rawValue).localizedString(forRegionCode: code) ?? value
        }
        let district = self == .czech ? "district " : "okres "
        if value.lowercased().hasPrefix(district) {
            return (self == .czech ? "okres " : "district ") + value.dropFirst(district.count)
        }
        let qualifier = value.range(of: " (")?.lowerBound ?? value.endIndex
        let name = String(value[..<qualifier])
        let labels = [
            ("address", "adresa"), ("municipality", "obec"), ("borough", "část obce"),
            ("station", "stanice"), ("stop", "zastávka"), ("access for disabled", "bezbariérový vstup"),
            ("trains", "vlaky"), ("buses", "autobusy"), ("urban public transport", "MHD"),
        ]
        let label = switch (self, name.lowercased()) {
        case (.czech, "pt"): "MHD"
        case (.czech, "city"): "obec"
        case (.english, "městská část"): "borough"
        default: translate(name, using: labels)
        }
        return label + value[qualifier...]
    }

    func suggestion(_ source: TransitSuggestion) -> TransitSuggestion {
        var result = source
        // A line's terminal pair is a route name, even if a terminal resembles a place type.
        if source.from == nil && source.to == nil {
            result.description = source.description?.components(separatedBy: ", ").map(placeLabel).joined(separator: ", ")
        }
        result.region = source.region.map(placeLabel)
        return result
    }

    /// Only expand a transport prefix on a numbered line. Preserve carrier and train names.
    func lineName(_ name: String) -> String {
        guard let match = name.wholeMatch(of: #/(\p{L}+)(\s+[A-Za-z]*\d+[A-Za-z]*)/#) else { return name }
        let prefix = translate(String(match.1), using: [
            ("Bus", "Autobus"), ("Tram", "Tramvaj"), ("Trolleybus", "Trolejbus"), ("Ferry", "Přívoz"),
        ])
        return prefix + match.2
    }

    func connection(_ source: TransitConnection) -> TransitConnection {
        var result = source
        if self == .english {
            result.duration = source.duration.replacingOccurrences(
                of: #"(?<=\d)\s*hod(?:ina|iny|in)?\b\.?"#, with: " h", options: .regularExpression
            )
        }
        for i in result.legs.indices {
            result.legs[i].name = lineName(source.legs[i].name)
            result.legs[i].delay = source.legs[i].delay.map(delay)
            result.legs[i].serviceInformation = source.legs[i].serviceInformation.map(information)
        }
        return result
    }

    func departure(_ source: TransitDeparture) -> TransitDeparture {
        var result = source
        result.lineName = lineName(source.lineName)
        result.delay = source.delay.map(delay)
        result.serviceInformation = source.serviceInformation.map(information)
        return result
    }

    func serviceDetail(_ source: TransitServiceDetail) -> TransitServiceDetail {
        var result = source
        result.timetable = timetable(source.timetable)
        result.name = lineName(source.name)
        result.date = source.date.map(scheduleLabel)
        result.serviceInformation = source.serviceInformation.map(information)
        for i in result.stops.indices {
            result.stops[i].notes = source.stops[i].notes.map(notice)
        }
        return result
    }

    func stationTimetable(_ source: TransitStationTimetable) -> TransitStationTimetable {
        var result = source
        result.timetable = timetable(source.timetable)
        result.lineName = lineName(source.lineName)
        result.notes = source.notes.map(notice)
        result.explanations = source.explanations.map(notice)
        for i in result.stops.indices {
            result.stops[i].notes = source.stops[i].notes.map(notice)
        }
        for i in result.schedules.indices {
            result.schedules[i].label = scheduleLabel(source.schedules[i].label)
        }
        return result
    }

    private func scheduleLabel(_ value: String) -> String {
        let labels = [
            ("Monday", "pondělí"), ("Tuesday", "úterý"), ("Wednesday", "středa"),
            ("Thursday", "čtvrtek"), ("Friday", "pátek"), ("Saturday", "sobota"), ("Sunday", "neděle"),
            ("Working days", "Pracovní dny"), ("Saturdays", "Soboty"), ("Sundays and holidays", "Neděle a svátky"),
        ]
        if let match = value.wholeMatch(of: #/(\d{1,2}\.\d{1,2}\.\d{4}\s+)(\p{L}+)/#) {
            return match.1 + translate(String(match.2), using: labels)
        }
        return translate(value, using: labels)
    }

    func delay(_ value: String) -> String {
        let status = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = status.lowercased()
        if normalized == "nepředpokládá se zpoždění" {
            return self == .czech ? "Zpoždění se neočekává" : "Delay is not expected"
        }
        if let match = normalized.wholeMatch(of: #/(arrival|departure) has been delayed by (\d+) (?:minutes?|min)/#), self == .czech {
            let event = match.1 == "arrival" ? "Příjezd" : "Odjezd"
            return "\(event) byl zpožděn o \(match.2) min"
        }
        if let match = normalized.wholeMatch(of: #/(příjezd|odjezd) byl zpožděn o (\d+) min(?:ut[ay]?)?/#), self == .english {
            let event = match.1 == "příjezd" ? "Arrival" : "Departure"
            return "\(event) has been delayed by \(match.2) min"
        }
        if normalized.wholeMatch(of: #/current\s+delay\s+of\s+[+−-]?\d+\s+(?:minutes?|min)/#) != nil
            || normalized.wholeMatch(of: #/currently\s+\d+\s+(?:minutes?|min)\s+early/#) != nil
            || normalized.wholeMatch(of: #/aktuální\s+(?:zpoždění|náskok)\s+[+−-]?\d+\s+min(?:ut[ay]?)?/#) != nil {
            let early = normalized.contains("-") || normalized.contains("−")
                || normalized.hasSuffix("early") || normalized.contains("náskok")
            let minutes = normalized.filter(\.isNumber)
            if self == .czech {
                return early ? "Aktuální náskok \(minutes) min" : "Aktuální zpoždění \(minutes) min"
            }
            return early ? "Currently \(minutes) min early" : "Current delay of \(minutes) min"
        }
        return translate(status, using: [
            ("Arrival was on time", "Příjezd byl včas"),
            ("Departure was on time", "Odjezd byl včas"),
            ("Currently no delay", "Aktuálně bez zpoždění"),
            ("Delay is not expected", "Zpoždění se neočekává"),
            ("Departure tends to be on time", "Odjezd bývá včas"),
            ("Arrival tends to be on time", "Příjezd bývá včas"),
            ("Departure tends to be delayed", "Odjezd bývá zpožděn"),
            ("Arrival tends to be delayed", "Příjezd bývá zpožděn"),
        ])
    }

    private func information(_ source: TransitServiceInformation) -> TransitServiceInformation {
        TransitServiceInformation(text: notice(source.text), category: source.category)
    }

    /// Keep a legend marker and a restricted route section attached to their original notice.
    func notice(_ value: String) -> String {
        if let separator = value.range(of: ": "), separator.lowerBound == value.index(after: value.startIndex) {
            return value[..<separator.upperBound] + noticeBody(String(value[separator.upperBound...]))
        }
        return noticeBody(value)
    }

    private func noticeBody(_ value: String) -> String {
        if let range = value.range(of: #" \([^()]*→[^()]*\)$"#, options: .regularExpression) {
            return noticeBody(String(value[..<range.lowerBound])) + value[range.lowerBound...]
        }
        let cs = self == .czech
        let terminal = cs ? "runs only to stop " : "jede jen do zastávky "
        if value.hasPrefix(terminal) {
            return (cs ? "jede jen do zastávky " : "runs only to stop ") + value.dropFirst(terminal.count)
        }
        let validity = cs ? "valid from " : "platí od "
        if value.hasPrefix(validity) {
            let dates = value.dropFirst(validity.count).components(separatedBy: cs ? " to " : " do ")
            if dates.count <= 2, dates.allSatisfy({ $0.wholeMatch(of: #/\d{1,2}\.\d{1,2}\.\d{4}/#) != nil }) {
                return (cs ? "platí od " : "valid from ") + dates.joined(separator: cs ? " do " : " to ")
            }
        }
        let line = cs ? "line " : "linka "
        if value.hasPrefix(line), value.dropFirst(line.count).wholeMatch(of: #/[A-Za-z]*[0-9]+[A-Za-z]*/#) != nil {
            return (cs ? "linka " : "line ") + value.dropFirst(line.count)
        }
        let border = cs ? "border crossing point " : "pohraniční přechodový bod "
        if value.hasPrefix(border) {
            return (cs ? "pohraniční přechodový bod " : "border crossing point ") + value.dropFirst(border.count)
        }
        let tickets = cs ? "also accepts tickets for " : "platí také jízdní doklady "
        if value.hasPrefix(tickets) {
            let names = value.dropFirst(tickets.count).replacingOccurrences(of: cs ? " and " : " a ", with: cs ? " a " : " and ")
            return (cs ? "platí také jízdní doklady " : "also accepts tickets for ") + names
        }
        return translate(value, using: Self.notices)
    }

    /// Exact matches avoid losing exceptions or translating parts of names and free-form announcements.
    private func translate(_ value: String, using labels: [(String, String)]) -> String {
        for (en, cs) in labels {
            let source = self == .czech ? en : cs
            if value.caseInsensitiveCompare(source) == .orderedSame {
                return self == .czech ? cs : en
            }
        }
        return value
    }

    private static let notices: [(String, String)] = [
        ("this connection has low-floor service", "spoj je obsluhován nízkopodlažním vozidlem"),
        ("this stop is barrier-free", "zastávka je bezbariérově přístupná"),
        ("the transit line is running along the route in accordance with the replacement timetable",
         "spoj jede po lince s výlukovým jízdním řádem"),
        ("stops on signal only", "vlak zastavuje jen na znamení nebo požádání"),
        ("train does not wait for connections", "vlak nečeká na přípoje"),
        ("Position of the line will be updated by clicking on it.", "Kliknutím aktualizujete polohu spoje."),
        ("Wireless internet connection", "bezdrátové připojení k internetu"),
        ("Wheelchair accessible carriage", "vůz vhodný pro přepravu cestujících na vozíku"),
        ("Operating dates", "Dny provozu"),
        ("compulsory reservation", "povinná rezervace míst"),
        ("bistro car", "bistrovůz"),
        ("restaurant car", "restaurační vůz"),
        ("sleeping car", "lůžkový vůz"),
        ("couchette coach", "lehátkový vůz"),
        ("through coach", "vlak veze přímý vůz"),
        ("on-board portal", "palubní portál"),
        ("silence compartment", "tichý oddíl"),
        ("Children's theater", "dětské kino"),
        ("bicycles as registered luggage not allowed", "přeprava jízdních kol jako spoluzavazadel je vyloučena"),
        ("train consists of 2nd class coaches only", "vlak veze pouze vozy 2. vozové třídy"),
        ("train also consists of 1st class coaches", "ve vlaku řazeny k sezení i vozy 1. vozové třídy"),
        ("carriage with a wireless internet connection", "ve vlaku řazen vůz s bezdrátovým připojením k internetu"),
        ("coach with PC interface 230 V", "ve vlaku řazen vůz s přípojkou 230 V"),
        ("carriage of registered luggage (until full capacity)", "přeprava spoluzavazadel (do vyčerpání kapacity)"),
        ("reservations possible in indicated coaches", "do označených vozů možno zakoupit místenku"),
        ("mobile snack-bar", "občerstvení (roznášková služba nebo samoobslužný automat)"),
        ("coach or compartments reserved for passengers with children up to the age of 10 years", "vůz nebo oddíly vyhrazené pro cestující s dětmi do 10 let"),
        ("train does not wait for connections along the whole route", "vlak nečeká na přípoje"),
        ("carriage suitable for transport of passengers using wheelchairs", "vůz vhodný pro přepravu cestujících na vozíku"),
        ("carriage of registered luggage with compulsory reservation of bicycles space and passengers, in some trains of bicycles space only",
         "přeprava spoluzavazadel s povinnou rezervací místa pro jízdní kolo a cestujícího, v některých vlacích pouze pro jízdní kolo"),
        ("wheelchair accessible stop", "bezbariérová zastávka"),
        ("wheelchair-accessible carriage, advance booking required",
         "vůz vhodný pro přepravu cestujících na vozíku; je nutné objednání přepravy"),
        ("low-floor wheelchair-accessible carriage or carriage with a lift, advance booking recommended",
         "nízkopodlažní vůz vhodný pro přepravu cestujících na vozíku, nebo vůz se zvedací plošinou; doporučeno objednání přepravy"),
        ("compartment for women travelling alone", "dámský oddíl (oddíl pro samostatně cestující ženy)"),
        ("oversized luggage accepted, reservations available for bicycle and passenger (bicycle only on some trains)",
         "přeprava spoluzavazadel s možností rezervace místa pro jízdní kolo a cestujícího, v některých vlacích pouze pro jízdní kolo"),
        ("train operated at the carrier’s commercial risk or under a tender contract",
         "vlak je provozován na komerční riziko dopravce nebo na základě nabídkového řízení"),
        ("this stop is partially barrier-free", "zastávka je částečně bezbariérově přístupná"),
        ("all connections have low-floor service", "všechny spoje zajišťuje nízkopodlažní vozidlo"),
        ("runs on X", "jede v X"),
        ("wheelchair accessible station", "bezbariérová stanice"),
        ("wheelchair accessible service", "bezbariérový spoj"),
        ("low-floor service", "spoj je obsluhován nízkopodlažním vozidlem"),
        ("railway station", "železniční stanice"),
        ("Board using the front door", "nástup předními dveřmi"),
        ("Alternate bus service", "Náhradní autobusová doprava"),
        ("Traffic restrictions", "Omezení provozu"),
        ("request stop", "na znamení"),
        ("request stop", "zastávka na znamení"),
        ("stops on signal", "na znamení"),
        ("coach suitable for carriage of people on wheelchairs", "vůz vhodný pro přepravu cestujících na vozíku"),
        ("transfer to the train", "přestup na vlak"),
        ("transfer to the underground", "přestup na Metro"),
        ("transfer to the undeground", "přestup na Metro"),
        ("transfer to train", "přestup na vlak"),
    ]
}
