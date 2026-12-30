import Foundation
import Kastan

/// The language is scoped to the current tool call. Argument names, enum values and IDs
/// stay verbatim so clients can use the correction in a follow-up call.
extension TransitLanguage {
    func toolError(_ error: Error) -> String {
        if self == .english { return "Error: \(error.localizedDescription)" }
        let message: String
        switch error {
        case let error as MCPToolError: message = error.czechDescription
        case let error as IDOSError: message = error.czechDescription
        case let error as TransitDataSourceError: message = error.czechDescription
        case let error as URLError: message = Self.networkMessage(error.code)
        default: message = error.localizedDescription
        }
        return "Chyba: " + message
    }

    fileprivate static func networkMessage(_ code: URLError.Code?) -> String {
        switch code {
        case .timedOut: "Vypršel časový limit požadavku."
        case .networkConnectionLost: "Síťové připojení bylo přerušeno."
        case .cannotConnectToHost, .cannotFindHost: "Nelze se připojit k serveru IDOS."
        default: "Síťový požadavek selhal. Zkontrolujte připojení k internetu."
        }
    }
}

private extension MCPToolError {
    var czechDescription: String {
        switch self {
        case .unknownTool(let name):
            return "Neznámý nástroj „\(name)“."
        case .unknownArguments(let names):
            let label = names.count == 1 ? "Neznámý argument" : "Neznámé argumenty"
            return "\(label): \(names.joined(separator: ", "))."
        case .missingArgument(let name):
            return "Chybí povinný argument „\(name)“."
        case .emptyString(let name):
            return "Argument „\(name)“ nesmí být prázdný."
        case .invalidType(let name, let expected):
            let type = switch expected {
            case .string: "textový řetězec"
            case .boolean: "logická hodnota"
            case .integer: "celé číslo"
            case .strings: "pole textových řetězců"
            case .filter: "objekt filtru"
            case .modes: "neprázdné pole druhů dopravy"
            case .names: "neprázdné pole textových řetězců"
            }
            return "Argument „\(name)“ musí být \(type)."
        case .invalidValue(let name, let value, let allowed):
            return "Neplatná hodnota „\(value)“ pro argument „\(name)“. Použijte \(allowed.joined(separator: " nebo "))."
        case .ambiguousTimetable(let value, let matches):
            let choices = matches.map { "\($0.slug) (\(TransitLanguage.czech.timetable($0).displayName))" }
            return "Nejednoznačný jízdní řád „\(value)“. Vyberte jednu z možností: \(choices.joined(separator: ", "))."
        case .unsupportedConnectionOption(let name, let timetable):
            return "Jízdní řád \(TransitLanguage.czech.timetable(timetable).displayName) (\(timetable.identifier)) nepodporuje argument „\(name)“."
        case .outOfRange(let name, let range):
            return "Argument „\(name)“ musí být v rozsahu od \(range.lowerBound) do \(range.upperBound)."
        case .minimum(let name, let value):
            return "Argument „\(name)“ musí být alespoň \(value)."
        case .cannotEncodeResult:
            return "Výsledek se nepodařilo převést do formátu JSON."
        }
    }
}

private extension IDOSError {
    var czechDescription: String {
        let cs = TransitLanguage.czech
        switch self {
        case .invalidResponse: return "IDOS vrátil neočekávanou odpověď."
        case .invalidURL: return "Nepodařilo se sestavit adresu URL pro IDOS."
        case .invalidJSONP: return "IDOS vrátil neočekávaný formát JSONP."
        case .invalidTimetable(let value):
            return "Neplatný jízdní řád „\(value)“. Použijte zkratku nebo identifikátor bez lomítek."
        case .invalidStationTimetableMunicipality(let value, let timetable):
            let name = cs.timetable(timetable).displayName
            let choices = TransitStationTimetableMunicipality.available(for: timetable).map(\.name)
            if choices.isEmpty { return "Jízdní řád \(name) nenabízí výběr obce." }
            return "Neplatná obec „\(value)“. Pro jízdní řád \(name) lze vybrat: \(choices.joined(separator: ", "))."
        case .networkUnavailable(let detail):
            let codes: [URLError.Code] = [.timedOut, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost]
            if detail == "The request timed out." { return TransitLanguage.networkMessage(.timedOut) }
            return TransitLanguage.networkMessage(codes.first { URLError($0).localizedDescription == detail })
        case .dateLimitsUnavailable: return "IDOS neposkytl informace o dnech provozu tohoto spoje."
        case .stationTimetableUnavailable:
            return "IDOS nemohl vytvořit zastávkový jízdní řád pro tuto linku, směr a datum."
        case .invalidServiceIdentifier(let id):
            return "Neplatné ID spoje „\(id)“. Zkopírujte celé ID z výsledků vyhledávání spojení nebo odjezdů."
        case .serviceDetailUnavailable: return "Z IDOSu se nepodařilo načíst detail spoje."
        case .calendarUnavailable: return "IDOS neposkytl data pro export do kalendáře."
        case .pdfUnavailable: return "IDOS neposkytl data pro export do PDF."
        case .emailUnavailable, .emailSendingFailed: return "Spojení se nepodařilo odeslat e-mailem."
        }
    }
}

private extension TransitDataSourceError {
    var czechDescription: String {
        let cs = TransitLanguage.czech
        return switch self {
        case .unsupported(_, let source):
            "\(source.displayName) tuto operaci nepodporuje."
        case .unsupportedConnectionOption(let option, let timetable):
            "Jízdní řád \(cs.timetable(timetable).displayName) nepodporuje argument „\(option.mcpArgumentName)“."
        case .unsupportedConnectionTransportMode(let mode, let timetable):
            "Jízdní řád \(cs.timetable(timetable).displayName) nenabízí druh dopravy „\(mode.rawValue)“."
        case .invalidTimetable(let value, _): "Neplatný jízdní řád „\(value)“."
        case .invalidStationTimetableMunicipality(let value, _): "Neplatná obec „\(value)“."
        case .invalidDataSourceValue(let source): "Neplatný identifikátor pro \(source.displayName)."
        case .valueBelongsToDifferentSource(let expected, let actual), .pageBelongsToDifferentSource(let expected, let actual):
            "Data patří zdroji \(actual.rawValue). Vybraný zdroj je \(expected.rawValue)."
        case .valueBelongsToDifferentTimetable(let expected, let actual, _):
            "Data patří jízdnímu řádu \(actual). Vybraný jízdní řád je \(expected)."
        }
    }
}
