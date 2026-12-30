import Foundation
import Kastan
import MCP
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Starts the requested Kaštan MCP transport while keeping standard output clean for protocol messages.
@main
struct KastanMCPApp {
    static func main() async {
        do {
            let command = try KastanMCPCommandLine.parse(
                arguments: Array(CommandLine.arguments.dropFirst()),
                environment: ProcessInfo.processInfo.environment
            )

            switch command {
            case .help:
                print(KastanMCPCommandLine.help)
            case .version:
                print(KastanMCPServer.version)
            case .run(let configuration):
                switch configuration.transport {
                case .stdio:
                    try await KastanMCPServer.runStdio(dataSource: IDOSDataSource())
                case .http:
                    guard let http = configuration.http else {
                        throw KastanMCPConfigurationError.missingHTTPConfiguration
                    }
                    try await KastanMCPHTTPServer(configuration: http).run()
                }
            }
        } catch {
            FileHandle.standardError.write(Data("kastan-mcp: \(error.localizedDescription)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }
}

/// Configures the product-facing MCP tools and connects them to an MCP transport.
enum KastanMCPServer {
    static let version = "0.13.0"

    static func makeServer(
        dataSource: any IDOSClienting,
        configuration: Server.Configuration = .strict
    ) async -> Server {
        let tools = KastanMCPTools(dataSource: dataSource)
        let server = Server(
            name: "kastan-mcp",
            version: version,
            title: "Kaštan",
            instructions: "Search the Czech IDOS journey planner. All tools are read-only and return both JSON text and structured MCP content. Pass language=cs for Czech or language=en for English on each call.",
            capabilities: .init(tools: .init(listChanged: false)),
            configuration: configuration
        )

        await server.withMethodHandler(ListTools.self) { _ in
            .init(tools: KastanMCPTools.definitions)
        }
        await server.withMethodHandler(CallTool.self) { parameters in
            await tools.call(name: parameters.name, arguments: parameters.arguments ?? [:])
        }

        return server
    }

    static func runStdio(dataSource: any IDOSClienting) async throws {
        let server = await makeServer(dataSource: dataSource)
        let transport = await MCPClientTransport(StdioTransport())
        try await server.start(transport: transport)
        await server.waitUntilCompleted()
    }
}

extension TransitConnectionOption {
    /// Names the matching public `find_connections` argument without exposing provider form fields.
    var mcpArgumentName: String {
        switch self {
        case .onlyDirect:
            "onlyDirect"
        case .via:
            "via"
        case .transportModeFilters:
            "transportModeFilter"
        case .carrierFilter:
            "carrierFilter"
        case .lineFilter:
            "lineFilter"
        case .maximumTransfers:
            "maxTransfers"
        case .minimumTransferTime:
            "minimumTransferTime"
        case .maximumTransferTime:
            "maximumTransferTime"
        case .maximumWalkingTime:
            "maximumWalkingTime"
        case .maximumCityWalkingTime:
            "maximumCityWalkingTime"
        case .walkToNearbyStops:
            "walkToNearbyStops"
        case .sameNameWalkingTransfersOnly:
            "sameNameWalkingTransfersOnly"
        case .wheelchairAccessibleConnectionsOnly:
            "wheelchairAccessibleConnectionsOnly"
        case .lowFloorConnectionsOnly:
            "lowFloorConnectionsOnly"
        case .preferTrainsOverBuses:
            "preferTrainsOverBuses"
        case .trainConnectionsForWheelchairPassengers:
            "trainConnectionsForWheelchairPassengers"
        case .trainConnectionsForPassengersWithChildren:
            "trainConnectionsForPassengersWithChildren"
        case .connectionsForPassengersWithBicycles:
            "connectionsForPassengersWithBicycles"
        case .preferBusyRoutes:
            "preferBusyRoutes"
        case .bedOrCouchettePreference:
            "bedOrCouchettePreference"
        case .trainsWithoutCompulsoryReservationOnly:
            "trainsWithoutCompulsoryReservationOnly"
        }
    }
}

/// Exposes the stable Kaštan library operations as read-only MCP tools.
struct KastanMCPTools: Sendable {
    let dataSource: any IDOSClienting

    private static let connectionOptionArgumentNames = Set(
        TransitConnectionOption.allCases.map(\.mcpArgumentName)
    )

    private static let serviceProperties: [String: Value] = [
        "id": stringSchema("Opaque service ID returned by a connection leg or departure."),
        "timetable": stringSchema("Optional timetable ID, shortcut, name or word prefixes for legacy service IDs without a timetable slug."),
    ]

    static let definitions: [Tool] = [
        Tool(
            name: "suggest_places",
            title: "Suggest IDOS places",
            description: "Suggest IDOS places by prefix. Set stationsOnly to true to search only stations and stops.",
            inputSchema: toolSchema(
                properties: [
                    "prefix": stringSchema("Text prefix to suggest places for."),
                    "stationsOnly": booleanSchema("Search the station and stop catalog directly. Defaults to false."),
                    "timetable": timetableSchema,
                    "limit": integerSchema("Maximum number of suggestions to return. Defaults to 8.", minimum: 1, maximum: 20),
                ],
                required: ["prefix"]
            ),
            annotations: readOnlyAnnotations(title: "Suggest IDOS places"),
            outputSchema: MCPOutputSchemas.suggestedPlaces
        ),
        Tool(
            name: "search_station_timetable_lines",
            title: "Search IDOS Station Timetable lines",
            description: "Suggest MHD or integrated-transport lines and their terminal pairs for IDOS Station Timetables.",
            inputSchema: toolSchema(
                properties: [
                    "prefix": stringSchema("Line number or name prefix to search for."),
                    "timetable": timetableSchema,
                    "municipality": stationTimetableMunicipalitySchema,
                    "limit": integerSchema("Maximum number of line directions to return. Defaults to 8.", minimum: 1, maximum: 20),
                ],
                required: ["prefix"]
            ),
            annotations: readOnlyAnnotations(title: "Search IDOS Station Timetable lines"),
            outputSchema: MCPOutputSchemas.stationTimetableLines
        ),
        Tool(
            name: "search_station_timetable_stops",
            title: "Search IDOS Station Timetable stops",
            description: "Suggest stops served by one MHD or integrated-transport line for IDOS Station Timetables.",
            inputSchema: toolSchema(
                properties: [
                    "prefix": stringSchema("Stop name prefix to search for."),
                    "line": stringSchema("Line name returned by search_station_timetable_lines."),
                    "timetable": timetableSchema,
                    "municipality": stationTimetableMunicipalitySchema,
                    "limit": integerSchema("Maximum number of stops to return. Defaults to 8.", minimum: 1, maximum: 20),
                ],
                required: ["prefix", "line"]
            ),
            annotations: readOnlyAnnotations(title: "Search IDOS Station Timetable stops"),
            outputSchema: MCPOutputSchemas.stationTimetableStops
        ),
        Tool(
            name: "find_connections",
            title: "Find IDOS connections",
            description: "Find public transport connections between two places through the Czech IDOS journey planner.",
            inputSchema: toolSchema(
                properties: [
                    "from": stringSchema("Departure place or station."),
                    "to": stringSchema("Arrival place or station."),
                    "timetable": timetableSchema,
                    "date": searchDateSchema,
                    "time": stringSchema("Search time in the IDOS format H:mm. Omit to let IDOS use the current time."),
                    "isArrival": booleanSchema("When true, the requested time is the arrival time; otherwise it is the departure time."),
                    "onlyDirect": booleanSchema("When true, return direct connections only."),
                    "via": stringArraySchema("Optional ordered places that the connection must travel via."),
                    "transportModeFilter": transportModeFilterSchema,
                    "carrierFilter": nameFilterSchema("Include or exclude the listed carrier names."),
                    "lineFilter": nameFilterSchema("Include or exclude the listed line numbers or names."),
                    "maxTransfers": integerSchema("Maximum permitted number of transfers, including 0.", minimum: 0),
                    "minimumTransferTime": integerSchema("Minimum transfer time in minutes; -1 selects the timetable standard.", minimum: -1),
                    "maximumTransferTime": integerSchema("Maximum transfer time in minutes, including 0.", minimum: 0),
                    "maximumWalkingTime": integerSchema("Maximum walking-transfer duration in minutes, including 0.", minimum: 0),
                    "maximumCityWalkingTime": integerSchema("Maximum walking-transfer duration in minutes where Urban Public Transport is available, including 0.", minimum: 0),
                    "walkToNearbyStops": booleanSchema("Whether the journey may begin or end at a nearby stop reached on foot."),
                    "sameNameWalkingTransfersOnly": booleanSchema("Whether walking transfers are limited to stops with the same name."),
                    "wheelchairAccessibleConnectionsOnly": booleanSchema("Whether results are limited to connections advertised as wheelchair accessible."),
                    "lowFloorConnectionsOnly": booleanSchema("Whether results are limited to connections served by low-floor vehicles."),
                    "preferTrainsOverBuses": booleanSchema("Whether train connections are preferred over bus alternatives."),
                    "trainConnectionsForWheelchairPassengers": booleanSchema("Whether train results are limited to connections suitable for wheelchair passengers."),
                    "trainConnectionsForPassengersWithChildren": booleanSchema("Whether train results are limited to connections suitable for passengers with children."),
                    "connectionsForPassengersWithBicycles": booleanSchema("Whether train and bus results are limited to connections that carry bicycles."),
                    "preferBusyRoutes": booleanSchema("Whether routes served more frequently are preferred."),
                    "bedOrCouchettePreference": stringEnumSchema(
                        "Whether journeys should use, avoid, or place no restriction on bed and couchette accommodation. Available only for compatible train timetables.",
                        values: TransitBedOrCouchettePreference.allCases.map(\.rawValue)
                    ),
                    "trainsWithoutCompulsoryReservationOnly": booleanSchema(
                        "Whether train journeys are restricted to services without compulsory seat reservations."
                    ),
                    "limit": integerSchema("Maximum number of connections to return. Defaults to 5.", minimum: 1, maximum: 20),
                ],
                required: ["from", "to"]
            ),
            annotations: readOnlyAnnotations(title: "Find IDOS connections"),
            outputSchema: MCPOutputSchemas.connections
        ),
        Tool(
            name: "find_departures",
            title: "Find IDOS departures",
            description: "Find departures or arrivals at a station through the Czech IDOS journey planner.",
            inputSchema: toolSchema(
                properties: [
                    "station": stringSchema("Station or stop to search at."),
                    "timetable": timetableSchema,
                    "date": searchDateSchema,
                    "time": stringSchema("Search time in the IDOS format H:mm. Omit to let IDOS use the current time."),
                    "isArrival": booleanSchema("When true, find arrivals instead of departures."),
                    "limit": integerSchema("Maximum number of departures or arrivals to return. Defaults to 8.", minimum: 1, maximum: 20),
                ],
                required: ["station"]
            ),
            annotations: readOnlyAnnotations(title: "Find IDOS departures"),
            outputSchema: MCPOutputSchemas.departures
        ),
        Tool(
            name: "find_station_timetable",
            title: "Find an IDOS Station Timetable",
            description: "Load an MHD or integrated-transport Station Timetable for one line, direction, date, and selected stop.",
            inputSchema: toolSchema(
                properties: [
                    "line": stringSchema("Line name returned by search_station_timetable_lines."),
                    "from": stringSchema("Stop at which the displayed timetable starts."),
                    "to": stringSchema("Direction stop for the selected line."),
                    "timetable": timetableSchema,
                    "municipality": stationTimetableMunicipalitySchema,
                    "date": searchDateSchema,
                    "wholeWeek": booleanSchema("When true, return schedules for the whole week instead of one date."),
                ],
                required: ["line", "from", "to"]
            ),
            annotations: readOnlyAnnotations(title: "Find an IDOS Station Timetable"),
            outputSchema: MCPOutputSchemas.stationTimetable
        ),
        Tool(
            name: "get_service_detail",
            title: "Get an IDOS service detail",
            description: "Load the complete route, stop times, and information for a service ID returned by a connection leg or departure.",
            inputSchema: toolSchema(
                properties: serviceProperties,
                required: ["id"]
            ),
            annotations: readOnlyAnnotations(title: "Get an IDOS service detail"),
            outputSchema: MCPOutputSchemas.serviceDetail
        ),
        Tool(
            name: "get_service_calendar",
            title: "Get an IDOS service operating calendar",
            description: "List published operating days for one service from find_connections or find_departures. Supply date to check one day. Missing information does not mean the service does not run.",
            inputSchema: toolSchema(
                properties: serviceProperties.merging([
                    "date": stringSchema("Operating date in d.M.yyyy or ISO yyyy-MM-dd format. Omit for all published days."),
                ]) { _, new in new },
                required: ["id"]
            ),
            annotations: readOnlyAnnotations(title: "Get an IDOS service operating calendar"),
            outputSchema: MCPOutputSchemas.serviceCalendar
        ),
        Tool(
            name: "list_timetables",
            title: "List IDOS timetables",
            description: "List IDOS timetable slugs and localized names. Filter locally by name, shortcut or word beginnings.",
            inputSchema: toolSchema(properties: [
                "query": stringSchema("Optional timetable ID, Czech or English name, shortcut or word prefixes. Try 'jmk', 'vla aut' or 'ž n s'. Shared shortcuts return all choices."),
            ]),
            annotations: .init(
                title: "List IDOS timetables",
                readOnlyHint: true,
                destructiveHint: false,
                idempotentHint: true,
                openWorldHint: false
            ),
            outputSchema: MCPOutputSchemas.timetables
        ),
    ]

    func call(name: String, arguments: [String: Value]) async -> CallTool.Result {
        var arguments = arguments
        var language = TransitLanguage.english
        do {
            language = try ToolArguments.takeLanguage(from: &arguments)
            let output: any Encodable = switch name {
            case "suggest_places", "search_stations":
                try await suggestPlaces(arguments, language: language, legacyStations: name == "search_stations")
            case "search_station_timetable_lines":
                try await searchStationTimetableLines(arguments, language: language)
            case "search_station_timetable_stops":
                try await searchStationTimetableStops(arguments, language: language)
            case "find_connections":
                try await findConnections(arguments, language: language)
            case "find_departures":
                try await findDepartures(arguments, language: language)
            case "find_station_timetable":
                try await findStationTimetable(arguments, language: language)
            case "get_service_detail":
                try await getService(arguments, language: language, calendar: false)
            case "get_service_calendar":
                try await getService(arguments, language: language, calendar: true)
            case "list_timetables":
                try listTimetables(arguments, language: language)
            default:
                throw MCPToolError.unknownTool(name)
            }

            return try success(output)
        } catch {
            return .init(
                content: [.text(text: language.toolError(error), annotations: nil, _meta: nil)],
                isError: true
            )
        }
    }

    /// The unlisted search_stations alias retains its original arguments and JSON key for existing callers.
    private func suggestPlaces(_ values: [String: Value], language: TransitLanguage, legacyStations: Bool) async throws -> any Encodable {
        var allowed: Set<String> = ["prefix", "timetable", "limit"]
        if !legacyStations { allowed.insert("stationsOnly") }
        let arguments = try ToolArguments(values, allowed: allowed)
        let prefix = try arguments.requiredString("prefix")
        let stationsOnly = try arguments.boolean("stationsOnly", default: legacyStations)
        let timetable = try dataSource.resolveTimetableArgument(arguments.optionalString("timetable"))
        let limit = try arguments.integer("limit", default: 8, range: 1...20)
        let suggestions = if stationsOnly {
            try await dataSource.searchStations(prefix: prefix, limit: limit, timetable: timetable)
        } else {
            try await dataSource.suggest(prefix: prefix, limit: limit, timetable: timetable)
        }
        let places = suggestions.map(language.suggestion)
        let catalog = language.timetable(timetable)
        if legacyStations {
            return StationsOutput(query: prefix, timetable: catalog, stations: places)
        }
        return SuggestedPlacesOutput(query: prefix, timetable: catalog, suggestions: places)
    }

    private func searchStationTimetableLines(
        _ values: [String: Value], language: TransitLanguage
    ) async throws -> StationTimetableLinesOutput {
        let arguments = try ToolArguments(
            values,
            allowed: ["prefix", "timetable", "municipality", "limit"]
        )
        let prefix = try arguments.requiredString("prefix")
        let timetable = try dataSource.resolveTimetableArgument(arguments.optionalString("timetable"))
        let municipality = try dataSource.resolveStationTimetableMunicipality(
            arguments.optionalString("municipality"),
            timetable: timetable
        )
        let limit = try arguments.integer("limit", default: 8, range: 1...20)
        let lines = try await dataSource.searchStationTimetableLines(
            prefix: prefix,
            limit: limit,
            timetable: timetable,
            municipality: municipality
        )
        return StationTimetableLinesOutput(
            query: prefix,
            timetable: language.timetable(timetable),
            municipality: municipality,
            lines: lines.map(language.suggestion)
        )
    }

    private func searchStationTimetableStops(
        _ values: [String: Value], language: TransitLanguage
    ) async throws -> StationTimetableStopsOutput {
        let arguments = try ToolArguments(
            values,
            allowed: ["prefix", "line", "timetable", "municipality", "limit"]
        )
        let prefix = try arguments.requiredString("prefix")
        let line = try arguments.requiredString("line")
        let timetable = try dataSource.resolveTimetableArgument(arguments.optionalString("timetable"))
        let municipality = try dataSource.resolveStationTimetableMunicipality(
            arguments.optionalString("municipality"),
            timetable: timetable
        )
        let limit = try arguments.integer("limit", default: 8, range: 1...20)
        let stops = try await dataSource.searchStationTimetableStops(
            prefix: prefix,
            line: line,
            limit: limit,
            timetable: timetable,
            municipality: municipality
        )
        return StationTimetableStopsOutput(
            query: prefix,
            line: line,
            timetable: language.timetable(timetable),
            municipality: municipality,
            stops: stops.map(language.suggestion)
        )
    }

    private func findConnections(_ values: [String: Value], language: TransitLanguage) async throws -> ConnectionsOutput {
        let arguments = try ToolArguments(
            values,
            allowed: Set(["from", "to", "timetable", "date", "time", "isArrival", "limit"])
                .union(Self.connectionOptionArgumentNames)
        )
        let timetable = try dataSource.resolveTimetableArgument(arguments.optionalString("timetable"))
        try validateConnectionOptions(in: values, timetable: timetable)
        var request = TransitConnectionRequest(
            timetable: timetable,
            from: try arguments.requiredString("from"),
            to: try arguments.requiredString("to"),
            date: try arguments.searchDate(),
            time: try arguments.optionalString("time"),
            isArrival: try arguments.boolean("isArrival", default: false),
            onlyDirect: try arguments.boolean("onlyDirect", default: false),
            via: try arguments.stringArray("via", default: []),
            transportModeFilter: try arguments.transportModeFilter("transportModeFilter"),
            carrierFilter: try arguments.nameFilter("carrierFilter"),
            lineFilter: try arguments.nameFilter("lineFilter"),
            maxTransfers: try arguments.optionalInteger("maxTransfers", minimum: 0),
            minimumTransferTime: try arguments.optionalInteger("minimumTransferTime", minimum: -1),
            maximumTransferTime: try arguments.optionalInteger("maximumTransferTime", minimum: 0),
            maximumWalkingTime: try arguments.optionalInteger("maximumWalkingTime", minimum: 0),
            maximumCityWalkingTime: try arguments.optionalInteger("maximumCityWalkingTime", minimum: 0),
            walkToNearbyStops: try arguments.optionalBoolean("walkToNearbyStops"),
            sameNameWalkingTransfersOnly: try arguments.optionalBoolean("sameNameWalkingTransfersOnly"),
            wheelchairAccessibleConnectionsOnly: try arguments.optionalBoolean(
                "wheelchairAccessibleConnectionsOnly"
            ),
            lowFloorConnectionsOnly: try arguments.optionalBoolean("lowFloorConnectionsOnly"),
            preferTrainsOverBuses: try arguments.optionalBoolean("preferTrainsOverBuses"),
            trainConnectionsForWheelchairPassengers: try arguments.optionalBoolean(
                "trainConnectionsForWheelchairPassengers"
            ),
            trainConnectionsForPassengersWithChildren: try arguments.optionalBoolean(
                "trainConnectionsForPassengersWithChildren"
            ),
            connectionsForPassengersWithBicycles: try arguments.optionalBoolean(
                "connectionsForPassengersWithBicycles"
            ),
            preferBusyRoutes: try arguments.optionalBoolean("preferBusyRoutes"),
            bedOrCouchettePreference: try arguments.bedOrCouchettePreference(
                "bedOrCouchettePreference"
            ),
            trainsWithoutCompulsoryReservationOnly: try arguments.optionalBoolean(
                "trainsWithoutCompulsoryReservationOnly"
            ),
            resultLimit: try arguments.integer("limit", default: 5, range: 1...20)
        )
        let connections = try await dataSource.findConnectionsPage(request: request, language: language).connections
        request.timetable = language.timetable(timetable)
        return ConnectionsOutput(request: request, connections: connections.map(language.connection))
    }

    /// Rejects timetable-specific controls before any IDOS request is sent.
    private func validateConnectionOptions(
        in values: [String: Value],
        timetable: TransitTimetable
    ) throws {
        for option in TransitConnectionOption.allCases {
            let argumentName = option.mcpArgumentName
            guard let value = values[argumentName], !value.isNull else { continue }
            guard dataSource.supportsConnectionOption(option, for: timetable) else {
                throw MCPToolError.unsupportedConnectionOption(name: argumentName, timetable: timetable)
            }
        }
    }

    private func findDepartures(_ values: [String: Value], language: TransitLanguage) async throws -> DeparturesOutput {
        let arguments = try ToolArguments(values, allowed: ["station", "timetable", "date", "time", "isArrival", "limit"])
        let timetable = try dataSource.resolveTimetableArgument(arguments.optionalString("timetable"))
        var request = TransitDeparturesRequest(
            timetable: timetable,
            station: try arguments.requiredString("station"),
            date: try arguments.searchDate(),
            time: try arguments.optionalString("time"),
            isArrival: try arguments.boolean("isArrival", default: false)
        )
        let limit = try arguments.integer("limit", default: 8, range: 1...20)
        let departures = try await dataSource.findDeparturesPage(request: request, language: language).departures
        request.timetable = language.timetable(timetable)
        return DeparturesOutput(request: request, departures: departures.prefix(limit).map(language.departure))
    }

    private func findStationTimetable(_ values: [String: Value], language: TransitLanguage) async throws -> StationTimetableOutput {
        let arguments = try ToolArguments(
            values,
            allowed: ["line", "from", "to", "timetable", "municipality", "date", "wholeWeek"]
        )
        let timetable = try dataSource.resolveTimetableArgument(arguments.optionalString("timetable"))
        var request = TransitStationTimetableRequest(
            timetable: timetable,
            municipality: try dataSource.resolveStationTimetableMunicipality(
                arguments.optionalString("municipality"),
                timetable: timetable
            ),
            line: try arguments.requiredString("line"),
            from: try arguments.requiredString("from"),
            to: try arguments.requiredString("to"),
            date: try arguments.searchDate(),
            wholeWeek: try arguments.boolean("wholeWeek", default: false)
        )
        let stationTimetable = try await dataSource.findStationTimetable(request: request, language: language)
        request.timetable = language.timetable(timetable)
        return StationTimetableOutput(request: request, stationTimetable: language.stationTimetable(stationTimetable))
    }

    /// Both tools resolve the same opaque ID. A date selects a day from the published calendar only.
    private func getService(_ values: [String: Value], language: TransitLanguage, calendar: Bool) async throws -> any Encodable {
        var allowed = Set(Self.serviceProperties.keys)
        if calendar { allowed.insert("date") }
        let arguments = try ToolArguments(values, allowed: allowed)
        let date = try arguments.serviceDate()
        let id = try arguments.requiredString("id")
        let service: TransitServiceDetail
        if let timetableValue = try arguments.optionalString("timetable") {
            service = try await dataSource.serviceDetail(
                id: id,
                timetable: dataSource.resolveTimetableArgument(timetableValue),
                language: language
            )
        } else {
            service = try await dataSource.serviceDetail(id: id, language: language)
        }
        guard calendar else { return ServiceDetailOutput(service: language.serviceDetail(service)) }
        let limits = try await dataSource.serviceDateLimits(for: service, language: language)
        guard !limits.days.isEmpty || date != nil else { throw IDOSError.dateLimitsUnavailable }
        return ServiceCalendarOutput(service: service, limits: limits, date: date, language: language)
    }

    private func listTimetables(_ values: [String: Value], language: TransitLanguage) throws -> TimetablesOutput {
        let arguments = try ToolArguments(values, allowed: ["query"])
        let query = try arguments.optionalString("query")
        let timetables = query.map(dataSource.matchingTimetables) ?? dataSource.timetables
        return TimetablesOutput(timetables: timetables.map(language.timetable))
    }

    private func success(_ output: any Encodable) throws -> CallTool.Result {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(AnyEncodable(output))
        let value = try JSONDecoder().decode(Value.self, from: data)
        guard let json = String(data: data, encoding: .utf8) else {
            throw MCPToolError.cannotEncodeResult
        }
        return .init(
            content: [.text(text: json, annotations: nil, _meta: nil)],
            structuredContent: Optional.some(value),
            isError: false
        )
    }

    /// Language belongs to the tool call, never to a nested filter.
    private static func toolSchema(properties: [String: Value], required: [String] = []) -> Value {
        var fields = properties
        fields["language"] = languageSchema
        return objectSchema(properties: fields, required: required)
    }

    private static func objectSchema(properties: [String: Value], required: [String] = []) -> Value {
        var schema: [String: Value] = [
            "type": "object",
            "properties": .object(properties),
            "additionalProperties": false,
        ]
        if !required.isEmpty {
            schema["required"] = .array(required.map(Value.string))
        }
        return .object(schema)
    }

    private static func stringSchema(_ description: String) -> Value {
        .object(["type": "string", "description": .string(description), "minLength": 1])
    }

    private static func stringEnumSchema(_ description: String, values: [String]) -> Value {
        .object([
            "type": "string",
            "description": .string(description),
            "enum": .array(values.map(Value.string)),
        ])
    }

    private static func integerSchema(_ description: String, minimum: Int, maximum: Int? = nil) -> Value {
        var schema: [String: Value] = [
            "type": "integer",
            "description": .string(description),
            "minimum": .int(minimum),
        ]
        if let maximum {
            schema["maximum"] = .int(maximum)
        }
        return .object(schema)
    }

    private static func booleanSchema(_ description: String) -> Value {
        .object(["type": "boolean", "description": .string(description)])
    }

    private static func stringArraySchema(_ description: String) -> Value {
        .object([
            "type": "array",
            "description": .string(description),
            "items": .object(["type": "string", "minLength": 1]),
        ])
    }

    private static let searchDateSchema = stringSchema(
        "Search date in d.M.yyyy or ISO yyyy-MM-dd format. Omit to let IDOS use the current date."
    )

    private static let timetableSchema = stringSchema(
        "Timetable ID, shortcut, Czech or English name, or ordered word prefixes (e.g. 'va', 'vla aut', 'ž n s'). Custom IDOS slugs are supported. Defaults to vlakyautobusymhdvse (All timetables)."
    )

    private static let stationTimetableMunicipalitySchema = stringSchema(
        "Municipality within a multi-municipality Station Timetable catalog. Uses the IDOS default when omitted."
    )

    private static let languageSchema: Value = .object([
        "type": "string",
        "description": "Language for passenger-facing text and tool errors. Use cs for Czech or en for English (default).",
        "enum": ["en", "cs"],
    ])

    /// Publishes one mutually exclusive operation and every grouped library transport-mode value.
    private static let transportModeFilterSchema: Value = objectSchema(
        properties: [
            "operation": stringEnumSchema(
                "Whether every selected mode is retained or omitted.",
                values: TransitConnectionTransportModeFilterOperation.allCases.map(\.rawValue)
            ),
            "modes": .object([
                "type": "array",
                "description": "Detailed means of transport. IDOS limits the available modes to those in the selected timetable.",
                "items": stringEnumSchema(
                    "One detailed means of transport.",
                    values: TransitConnectionTransportMode.allCases.map(\.rawValue)
                ),
                "minItems": 1,
                "uniqueItems": true,
            ]),
        ],
        required: ["operation", "modes"]
    )

    private static func nameFilterSchema(_ description: String) -> Value {
        var schema = MCPOutputSchemas.nameFilterSchema.objectValue ?? [:]
        schema["description"] = .string(description)
        return .object(schema)
    }

    private static func readOnlyAnnotations(title: String) -> Tool.Annotations {
        .init(
            title: title,
            readOnlyHint: true,
            destructiveHint: false,
            idempotentHint: true,
            openWorldHint: true
        )
    }
}
