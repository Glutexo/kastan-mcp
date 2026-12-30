import Foundation
import Kastan
@testable import KastanMCP
import MCP
import Testing

@Test func stdioAcceptsCodexExperimentalCapabilities() async throws {
    let server = await KastanMCPServer.makeServer(dataSource: MockIDOSClient())
    let (client, transport) = await InMemoryTransport.createConnectedPair()
    try await server.start(transport: MCPClientTransport(transport))
    try await client.connect()
    var responses = await client.receive().makeAsyncIterator()

    try await client.send(Data("""
        {"jsonrpc":"2.0","id":1,"method":"initialize","params":{
          "protocolVersion":"2025-06-18",
          "clientInfo":{"name":"codex","version":"1"},
          "capabilities":{"experimental":{"io.modelcontextprotocol/ui":{}},
                          "elicitation":{"form":{},"url":{}}}
        }}
        """.utf8))
    let initializeResponse = try #require(await responses.next())
    let initialized = try JSONDecoder().decode(Response<Initialize>.self, from: initializeResponse)
    #expect(try initialized.result.get().protocolVersion == "2025-06-18")

    try await client.send(Data(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#.utf8))
    try await client.send(Data(#"{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}"#.utf8))
    let toolsResponse = try #require(await responses.next())
    let tools = try JSONDecoder().decode(Response<ListTools>.self, from: toolsResponse)
    #expect(try tools.result.get().tools.contains { $0.name == "list_timetables" })
    await server.stop()
}

@Test func serverAdvertisesReadOnlyKastanTools() async throws {
    let server = await KastanMCPServer.makeServer(dataSource: MockIDOSClient())
    let (clientTransport, serverTransport) = await InMemoryTransport.createConnectedPair()
    let client = Client(name: "kastan-mcp-tests", version: "1.0.0", configuration: .strict)

    try await server.start(transport: serverTransport)
    try await client.connect(transport: clientTransport)

    let (tools, _) = try await client.listTools()
    let names = tools.map(\.name)
    #expect(names == [
        "suggest_places",
        "search_station_timetable_lines",
        "search_station_timetable_stops",
        "find_connections",
        "find_departures",
        "find_station_timetable",
        "get_service_detail",
        "get_service_calendar",
        "list_timetables",
    ])
    #expect(tools.allSatisfy { $0.annotations.readOnlyHint == true })
    #expect(tools.allSatisfy { $0.outputSchema?.objectValue?["type"] == "object" })
    #expect(tools.allSatisfy {
        let properties = $0.inputSchema.objectValue?["properties"]?.objectValue
        return properties?["dataSource"] == nil && properties?["source"] == nil
    })
    for tool in tools {
        let properties = try #require(tool.inputSchema.objectValue?["properties"]?.objectValue)
        #expect(properties["language"]?.objectValue?["enum"] == ["en", "cs"])
        #expect(tool.inputSchema.objectValue?["required"]?.arrayValue?.contains("language") != true)
    }
    let suggest = try #require(tools.first { $0.name == "suggest_places" })
    #expect(suggest.inputSchema.objectValue?["required"] == ["prefix"])
    let properties = try #require(suggest.inputSchema.objectValue?["properties"]?.objectValue)
    #expect(properties["stationsOnly"]?.objectValue?["type"] == "boolean")
    #expect(suggest.outputSchema?.objectValue?["required"] == ["query", "timetable", "suggestions"])
    #expect(tools.first { $0.name == "find_connections" }?.inputSchema.objectValue?["required"] == ["from", "to"])
    #expect(tools.first { $0.name == "find_connections" }?.outputSchema?.objectValue?["required"] == ["request", "connections"])
    let connectionProperties = try #require(
        tools.first { $0.name == "find_connections" }?
            .inputSchema.objectValue?["properties"]?.objectValue
    )
    #expect(Set(connectionProperties.keys) == Set([
        "from", "to", "timetable", "date", "time", "isArrival", "limit", "language",
    ] + TransitConnectionOption.allCases.map(\.mcpArgumentName)))
    #expect(TransitConnectionOption.allCases.map(\.mcpArgumentName).count == 21)
    #expect(connectionProperties["minimumTransferTime"]?.objectValue?["minimum"] == -1)
    let transportModeFilter = try #require(
        connectionProperties["transportModeFilter"]?.objectValue
    )
    #expect(transportModeFilter["required"] == ["operation", "modes"])
    #expect(
        transportModeFilter["properties"]?.objectValue?["operation"]?.objectValue?["enum"]
            == ["only", "exclude"]
    )
    #expect(
        transportModeFilter["properties"]?.objectValue?["modes"]?.objectValue?["items"]?
            .objectValue?["enum"]
            == .array(TransitConnectionTransportMode.allCases.map { Value.string($0.rawValue) })
    )
    #expect(
        connectionProperties["bedOrCouchettePreference"]?.objectValue?["enum"]
            == ["noLimitation", "use", "doNotUse"]
    )
    #expect(
        tools.first { $0.name == "find_station_timetable" }?
            .inputSchema.objectValue?["required"] == ["line", "from", "to"]
    )
    #expect(
        tools.first { $0.name == "search_station_timetable_lines" }?
            .inputSchema.objectValue?["properties"]?.objectValue?["municipality"]?
            .objectValue?["type"] == "string"
    )
    #expect(
        tools.first { $0.name == "find_station_timetable" }?
            .outputSchema?.objectValue?["required"] == ["request", "stationTimetable"]
    )
    #expect(
        tools.first { $0.name == "find_station_timetable" }?
            .outputSchema?.objectValue?["properties"]?.objectValue?["stationTimetable"]?
            .objectValue?["properties"]?.objectValue?["explanations"]?.objectValue?["type"] == "array"
    )
    #expect(
        tools.first { $0.name == "get_service_detail" }?
            .inputSchema.objectValue?["properties"]?.objectValue?["language"]?.objectValue?["enum"] == ["en", "cs"]
    )

    let calendar = try #require(tools.first { $0.name == "get_service_calendar" })
    #expect(calendar.inputSchema.objectValue?["required"] == ["id"])
    let fields = try #require(calendar.inputSchema.objectValue?["properties"]?.objectValue)
    #expect(Set(fields.keys) == ["id", "timetable", "language", "date"])
    #expect(fields["date"]?.objectValue?["description"]?.stringValue?.contains("yyyy-MM-dd") == true)

    let list = try #require(tools.first { $0.name == "list_timetables" })
    #expect(list.inputSchema.objectValue?["properties"]?.objectValue?["query"]?.objectValue?["type"] == "string")
    #expect(list.inputSchema.objectValue?["required"] == nil)

    let result: (content: [Tool.Content], isError: Bool?) = try await client.callTool(name: "list_timetables")
    #expect(result.isError == false)
    #expect(text(from: result.content)?.contains("\"slug\" : \"vlakyautobusymhdvse\"") == true)
    #expect(text(from: result.content)?.contains("\"slug\" : \"idsok\"") == true)
    #expect(text(from: result.content)?.contains("\"slug\" : \"iredo\"") == true)
    #expect(text(from: result.content)?.contains("\"slug\" : \"ideska\"") == true)
    #expect(text(from: result.content)?.contains("\"slug\" : \"ceskykrumlov\"") == true)
    #expect(text(from: result.content)?.contains("\"slug\" : \"varnsdorf\"") == true)
    #expect(text(from: result.content)?.contains("\"slug\" : \"praha\"") == false)

    await client.disconnect()
    await server.stop()
}

@Test(arguments: [
    "v": "vlaky", "T": "vlaky", "a": "autobusy", "b": "autobusy",
    "va": "vlakyautobusy", "av": "vlakyautobusy", "tb": "vlakyautobusy", "bt": "vlakyautobusy",
    "VŠE": "vlakyautobusymhdvse", "all": "vlakyautobusymhdvse", "vlakyautobusymhd": "vlakyautobusymhdvse",
    "jmk": "idsjmk", "bm": "idsjmk", "id jm": "idsjmk", "pha": "pid", "ODIS": "odis",
    "KV": "karlovyvary", "ko": "kolin", "ml": "marianskelazne", "vla": "vlasim",
    "žr": "zdarnadsazavou", "zr": "zdarnadsazavou", "únl": "ustinadlabem", "ul": "ustinadlabem",
    " ž n s ": "zdarnadsazavou", "Z N S": "zdarnadsazavou", "ž sá": "zdarnadsazavou",
    "MHD žď n sá": "zdarnadsazavou", "Žďár nad Sázavou": "zdarnadsazavou",
    "vla aut": "vlakyautobusy", "TRA  bu": "vlakyautobusy", "Vlaky + autobusy": "vlakyautobusy",
    "Vsechny jizdni rady": "vlakyautobusymhdvse", "frý mís": "frydekmistek", "zl otr": "zlin",
])
func timetableFilterAndToolArgumentsAgree(query: String, slug: String) async throws {
    let mock = MockIDOSClient()
    let tools = KastanMCPTools(dataSource: mock)
    let list = await tools.call(name: "list_timetables", arguments: ["query": .string(query)])
    let rows = try #require(list.structuredContent?.objectValue?["timetables"]?.arrayValue)
    #expect(rows.map { $0.objectValue?["slug"]?.stringValue } == [slug])
    let json = try #require(text(from: list.content))
    #expect(try JSONDecoder().decode(Value.self, from: Data(json.utf8)) == list.structuredContent)

    let suggestions = await tools.call(
        name: "suggest_places", arguments: ["prefix": "Nádraží", "timetable": .string(query)]
    )
    #expect(suggestions.isError == false)
    #expect(await mock.lastSuggestionQuery?.timetableSlug == slug)
}

@Test(arguments: [
    "vm": ["valasskemezirici", "velkemezirici"],
    "v mez": ["valasskemezirici", "velkemezirici"],
    "kno": ["klasterecnadohri", "kostelecnadorlici"],
])
func ambiguousTimetablesOfferChoicesBeforeCallingIDOS(query: String, slugs: [String]) async throws {
    let mock = MockIDOSClient()
    let tools = KastanMCPTools(dataSource: mock)
    let list = await tools.call(name: "list_timetables", arguments: ["query": .string(query)])
    let rows = try #require(list.structuredContent?.objectValue?["timetables"]?.arrayValue)
    #expect(rows.compactMap { $0.objectValue?["slug"]?.stringValue } == slugs)

    let result = await tools.call(
        name: "find_connections", arguments: ["from": "A", "to": "B", "timetable": .string(query)]
    )
    #expect(result.isError == true)
    let message = try #require(text(from: result.content))
    for slug in slugs { #expect(message.contains(slug)) }
    #expect(await mock.lastConnectionRequest == nil)
}

@Test func timetableFilterOnlyListsCatalogEntriesAndPreservesCustomRequests() async throws {
    let mock = MockIDOSClient()
    let tools = KastanMCPTools(dataSource: mock)
    for query in ["aut vla", "custom-id"] {
        let list = await tools.call(name: "list_timetables", arguments: ["query": .string(query)])
        #expect(list.structuredContent?.objectValue?["timetables"] == .array([]))
    }
    for query in [Value.string("  "), .int(1)] {
        let result = await tools.call(name: "list_timetables", arguments: ["query": query])
        #expect(result.isError == true)
    }
    let custom = await tools.call(
        name: "find_departures", arguments: ["station": "Praha", "timetable": "custom-id"]
    )
    #expect(custom.isError == false)
    #expect(await mock.lastDeparturesRequest?.timetable.slug == "custom-id")
    let detail = await tools.call(
        name: "get_service_detail", arguments: ["id": "legacy", "timetable": "v"]
    )
    #expect(detail.isError == false)
    #expect(await mock.lastServiceTimetable == "vlaky")
}

@Test func connectionToolPassesValidatedRequestToKastan() async throws {
    let mock = MockIDOSClient()
    let tools = KastanMCPTools(dataSource: mock)
    let result = await tools.call(
        name: "find_connections",
        arguments: [
            "from": " Praha ",
            "to": "Brno",
            "timetable": "trains",
            "date": "18.6.2026",
            "time": "12:00",
            "isArrival": true,
            "onlyDirect": true,
            "via": ["Pardubice", "Olomouc"],
            "transportModeFilter": .object([
                "operation": "only",
                "modes": ["regionalTrain", "longDistanceBus", "cityRailReplacement"],
            ]),
            "carrierFilter": .object([
                "operation": "exclude",
                "names": ["RegioJet", "LEO Express"],
            ]),
            "lineFilter": .object([
                "operation": "only",
                "names": ["R19", "Ex3"],
            ]),
            "maxTransfers": 1,
            "minimumTransferTime": -1,
            "maximumTransferTime": 360,
            "maximumWalkingTime": 45,
            "maximumCityWalkingTime": 20,
            "walkToNearbyStops": true,
            "sameNameWalkingTransfersOnly": false,
            "wheelchairAccessibleConnectionsOnly": true,
            "lowFloorConnectionsOnly": false,
            "preferTrainsOverBuses": true,
            "trainConnectionsForWheelchairPassengers": false,
            "trainConnectionsForPassengersWithChildren": true,
            "connectionsForPassengersWithBicycles": false,
            "preferBusyRoutes": true,
            "bedOrCouchettePreference": "use",
            "trainsWithoutCompulsoryReservationOnly": true,
            "limit": 7,
        ]
    )

    #expect(result.isError == false)
    #expect(result.structuredContent?.objectValue?["connections"]?.arrayValue?.count == 1)
    let serviceInformation = result.structuredContent?
        .objectValue?["connections"]?.arrayValue?.first?
        .objectValue?["legs"]?.arrayValue?.first?
        .objectValue?["serviceInformation"]?.arrayValue?.first?.objectValue
    #expect(serviceInformation?["category"]?.stringValue == "wiFi")
    #expect(serviceInformation?["text"]?.stringValue == "Wireless internet connection")
    #expect(text(from: result.content)?.contains("\"departureStation\" : \"Praha hl.n.\"") == true)

    let request = await mock.lastConnectionRequest
    #expect(request?.from == "Praha")
    #expect(request?.to == "Brno")
    #expect(request?.timetable.slug == "vlaky")
    #expect(request?.date == "18.6.2026")
    #expect(request?.time == "12:00")
    #expect(request?.isArrival == true)
    #expect(request?.onlyDirect == true)
    #expect(request?.via == ["Pardubice", "Olomouc"])
    #expect(request?.transportModeFilter == .init(
        operation: .only,
        modes: [.regionalTrain, .longDistanceBus, .cityRailReplacement]
    ))
    #expect(request?.carrierFilter == .init(operation: .exclude, names: ["RegioJet", "LEO Express"]))
    #expect(request?.lineFilter == .init(operation: .only, names: ["R19", "Ex3"]))
    #expect(request?.maxTransfers == 1)
    #expect(request?.minimumTransferTime == -1)
    #expect(request?.maximumTransferTime == 360)
    #expect(request?.maximumWalkingTime == 45)
    #expect(request?.maximumCityWalkingTime == 20)
    #expect(request?.walkToNearbyStops == true)
    #expect(request?.sameNameWalkingTransfersOnly == false)
    #expect(request?.wheelchairAccessibleConnectionsOnly == true)
    #expect(request?.lowFloorConnectionsOnly == false)
    #expect(request?.preferTrainsOverBuses == true)
    #expect(request?.trainConnectionsForWheelchairPassengers == false)
    #expect(request?.trainConnectionsForPassengersWithChildren == true)
    #expect(request?.connectionsForPassengersWithBicycles == false)
    #expect(request?.preferBusyRoutes == true)
    #expect(request?.bedOrCouchettePreference == .use)
    #expect(request?.trainsWithoutCompulsoryReservationOnly == true)
    #expect(request?.resultLimit == 7)
    let requestOutput = result.structuredContent?.objectValue?["request"]?.objectValue
    #expect(requestOutput?["trainsWithoutCompulsoryReservationOnly"] == true)
    #expect(requestOutput?["carrierFilter"]?.objectValue?["operation"] == "exclude")
    #expect(requestOutput?["lineFilter"]?.objectValue?["names"] == ["R19", "Ex3"])
    #expect(
        result.structuredContent?.objectValue?["request"]?
            .objectValue?["bedOrCouchettePreference"] == "use"
    )
    #expect(
        result.structuredContent?.objectValue?["request"]?
            .objectValue?["transportModeFilter"]?.objectValue?["modes"] == [
                "regionalTrain", "longDistanceBus", "cityRailReplacement",
            ]
    )
    let outputSchema = try #require(
        KastanMCPTools.definitions.first { $0.name == "find_connections" }?.outputSchema
    )
    #expect(
        schemaValidationErrors(
            for: try #require(result.structuredContent),
            schema: outputSchema
        ).isEmpty
    )
}

@Test func connectionToolRejectsTimetableSpecificOptionBeforeCallingIDOS() async {
    let mock = MockIDOSClient()
    let tools = KastanMCPTools(dataSource: mock)
    let result = await tools.call(
        name: "find_connections",
        arguments: [
            "from": "Praha",
            "to": "Brno",
            "timetable": "autobusy",
            "bedOrCouchettePreference": "use",
        ]
    )

    #expect(result.isError == true)
    #expect(
        text(from: result.content)
            == "Error: Argument 'bedOrCouchettePreference' is not supported for timetable Buses (autobusy)."
    )
    #expect(await mock.lastConnectionRequest == nil)
}

/// Keeps the public IDOS MCP schema stable when library models retain internal timetable routing metadata.
@Test(arguments: ["en", "cs"])
func nonDefaultTimetableOutputsOmitInternalRoutingMetadataAndMatchTheirSchemas(language: String) async throws {
    let tools = KastanMCPTools(dataSource: MockIDOSClient())
    let calls: [(name: String, arguments: [String: Value])] = [
        ("suggest_places", ["prefix": "Svinov", "timetable": "odis"]),
        ("suggest_places", ["prefix": "Praha", "timetable": "odis", "stationsOnly": true]),
        (
            "search_station_timetable_lines",
            ["prefix": "301", "timetable": "odis", "municipality": "FM"]
        ),
        (
            "search_station_timetable_stops",
            ["prefix": "Stra", "line": "Bus 154", "timetable": "odis", "municipality": "FM"]
        ),
        ("find_connections", ["from": "Praha", "to": "Brno", "timetable": "odis"]),
        ("find_departures", ["station": "Ostrava-Svinov", "timetable": "odis"]),
        ("find_station_timetable", ["line": "Bus 154", "from": "Strašnická", "to": "Sídliště Libuš", "timetable": "pid"]),
        ("get_service_detail", ["id": "vlaky:service"]),
        ("get_service_calendar", ["id": "vlaky:service"]),
        ("list_timetables", ["query": "v"]),
    ]

    for call in calls {
        var arguments = call.arguments
        arguments["language"] = .string(language)
        let result = await tools.call(name: call.name, arguments: arguments)
        let structuredContent = try #require(result.structuredContent)
        let json = try #require(text(from: result.content))
        #expect(try JSONDecoder().decode(Value.self, from: Data(json.utf8)) == structuredContent)
        let schema = try #require(
            KastanMCPTools.definitions.first { $0.name == call.name }?.outputSchema
        )

        #expect(result.isError == false)
        #expect(!containsInternalRoutingMetadata(structuredContent))
        #expect(text(from: result.content)?.contains("\"timetableIdentifier\"") == false)
        #expect(text(from: result.content)?.contains("\"dataSourceID\"") == false)
        #expect(schemaValidationErrors(for: structuredContent, schema: schema).isEmpty)
    }
}

@Test func placeSuggestionsSearchAllPlacesByDefaultAndWhenExplicitlyRequested() async {
    let mock = MockIDOSClient()
    let tools = KastanMCPTools(dataSource: mock)

    let defaultResult = await tools.call(name: "suggest_places", arguments: ["prefix": "Svinov"])
    #expect(defaultResult.structuredContent?.objectValue?["suggestions"]?.arrayValue?.count == 1)
    #expect(await mock.lastSuggestionQuery == QueryCall(prefix: "Svinov", limit: 8, timetableSlug: "vlakyautobusymhdvse"))

    let explicit = await tools.call(
        name: "suggest_places",
        arguments: ["prefix": "Ostrava", "timetable": "odis", "limit": 3, "stationsOnly": false]
    )
    #expect(explicit.structuredContent?.objectValue?["suggestions"]?.arrayValue?.count == 1)
    #expect(await mock.lastSuggestionQuery == QueryCall(prefix: "Ostrava", limit: 3, timetableSlug: "odis"))
    #expect(await mock.lastStationQuery == nil)
}

@Test func stationsOnlySearchesStationsUsingTheSameSuggestionSchema() async throws {
    let mock = MockIDOSClient()
    let tools = KastanMCPTools(dataSource: mock)
    let result = await tools.call(
        name: "suggest_places",
        arguments: ["prefix": "Praha", "stationsOnly": true, "timetable": "pid", "limit": 4]
    )

    #expect(await mock.lastStationQuery == QueryCall(prefix: "Praha", limit: 4, timetableSlug: "pid"))
    #expect(await mock.lastSuggestionQuery == nil)
    let output = try #require(result.structuredContent?.objectValue)
    #expect(output["suggestions"]?.arrayValue?.first?.objectValue?["text"] == "Praha hl.n.")
    #expect(output["stations"] == nil)
    let json = try #require(text(from: result.content))
    #expect(try JSONDecoder().decode(Value.self, from: Data(json.utf8)) == result.structuredContent)
}

@Test func stationAliasRemainsCallableThroughMCPWithItsOriginalResponse() async throws {
    let mock = MockIDOSClient()
    let server = await KastanMCPServer.makeServer(dataSource: mock)
    let (clientTransport, serverTransport) = await InMemoryTransport.createConnectedPair()
    let client = Client(name: "kastan-mcp-tests", version: "1.0.0", configuration: .strict)
    try await server.start(transport: serverTransport)
    try await client.connect(transport: clientTransport)

    let result: (content: [Tool.Content], isError: Bool?) = try await client.callTool(
        name: "search_stations", arguments: ["prefix": "Praha"]
    )
    await client.disconnect()
    await server.stop()

    #expect(result.isError == false)
    #expect(await mock.lastStationQuery == QueryCall(prefix: "Praha", limit: 8, timetableSlug: "vlakyautobusymhdvse"))
    let json = try #require(text(from: result.content))
    let output = try JSONDecoder().decode(Value.self, from: Data(json.utf8))
    #expect(output.objectValue?["stations"]?.arrayValue?.first?.objectValue?["text"] == "Praha hl.n.")
    #expect(output.objectValue?["suggestions"] == nil)
}

@Test func invalidStationOptionsAreRejectedBeforeLookup() async {
    let mock = MockIDOSClient()
    let tools = KastanMCPTools(dataSource: mock)
    let invalid = await tools.call(name: "suggest_places", arguments: ["prefix": "Praha", "stationsOnly": "true"])
    let legacy = await tools.call(name: "search_stations", arguments: ["prefix": "Praha", "stationsOnly": false])

    #expect(invalid.isError == true)
    #expect(text(from: invalid.content) == "Error: Argument 'stationsOnly' must be a boolean.")
    #expect(legacy.isError == true)
    #expect(text(from: legacy.content) == "Error: Unknown argument: stationsOnly.")
    #expect(await mock.lastStationQuery == nil)
    #expect(await mock.lastSuggestionQuery == nil)
}

@Test func stationTimetableSuggestionToolsKeepLineDirectionContext() async {
    let mock = MockIDOSClient()
    let tools = KastanMCPTools(dataSource: mock)
    let lines = await tools.call(
        name: "search_station_timetable_lines",
        arguments: [
            "prefix": "301", "timetable": "odis", "municipality": "Frýdek-Místek",
            "limit": 3,
        ]
    )
    let stops = await tools.call(
        name: "search_station_timetable_stops",
        arguments: [
            "prefix": "Ře", "line": "Bus 154", "timetable": "odis",
            "municipality": "FM",
        ]
    )

    let line = lines.structuredContent?.objectValue?["lines"]?.arrayValue?.first?.objectValue
    #expect(line?["text"]?.stringValue == "Bus 154")
    #expect(line?["from"]?.stringValue == "Strašnická")
    #expect(line?["to"]?.stringValue == "Sídliště Libuš")
    #expect(lines.structuredContent?.objectValue?["municipality"]?.objectValue?["name"] == "Frýdek-Místek")
    #expect(stops.structuredContent?.objectValue?["stops"]?.arrayValue?.first?.objectValue?["text"] == "Strašnická")
    #expect(await mock.lastStationTimetableLineQuery == QueryCall(prefix: "301", limit: 3, timetableSlug: "odis"))
    #expect(await mock.lastStationTimetableLineMunicipality?.timetableName == "FM")
    #expect(await mock.lastStationTimetableStopQuery == StationTimetableStopQuery(
        prefix: "Ře",
        line: "Bus 154",
        limit: 8,
        timetableSlug: "odis"
    ))
    #expect(await mock.lastStationTimetableStopMunicipality?.timetableIndex == 3)
}

@Test func stationTimetableSuggestionToolsUseIREDODefaultMunicipality() async {
    let mock = MockIDOSClient()
    let tools = KastanMCPTools(dataSource: mock)
    let lines = await tools.call(
        name: "search_station_timetable_lines",
        arguments: ["prefix": "481", "timetable": "iredo"]
    )

    #expect(
        lines.structuredContent?.objectValue?["municipality"]?.objectValue?["name"]
            == "Dvůr Králové nad Labem"
    )
    #expect(await mock.lastStationTimetableLineQuery == QueryCall(
        prefix: "481",
        limit: 8,
        timetableSlug: "iredo"
    ))
    #expect(await mock.lastStationTimetableLineMunicipality?.timetableIndex == 2)
    #expect(await mock.lastStationTimetableLineMunicipality?.timetableName == "DvurKral")
}

@Test func stationTimetableSuggestionToolsUseIDOLDefaultMunicipality() async {
    let mock = MockIDOSClient()
    let tools = KastanMCPTools(dataSource: mock)
    let lines = await tools.call(
        name: "search_station_timetable_lines",
        arguments: ["prefix": "202", "timetable": "idol"]
    )

    #expect(
        lines.structuredContent?.objectValue?["municipality"]?.objectValue?["name"]
            == "Česká Lípa"
    )
    #expect(await mock.lastStationTimetableLineQuery == QueryCall(
        prefix: "202",
        limit: 8,
        timetableSlug: "idol"
    ))
    #expect(await mock.lastStationTimetableLineMunicipality?.timetableIndex == 2)
    #expect(await mock.lastStationTimetableLineMunicipality?.timetableName == "CeskaLipa")
}

@Test func departureToolLimitsReturnedRowsWithoutChangingIDOSRequest() async {
    let mock = MockIDOSClient()
    let tools = KastanMCPTools(dataSource: mock)
    let result = await tools.call(
        name: "find_departures",
        arguments: [
            "station": "Ostrava-Svinov",
            "time": "16:00",
            "isArrival": true,
            "limit": 1,
        ]
    )

    #expect(result.isError == false)
    #expect(result.structuredContent?.objectValue?["departures"]?.arrayValue?.count == 1)
    let serviceInformation = result.structuredContent?
        .objectValue?["departures"]?.arrayValue?.first?
        .objectValue?["serviceInformation"]?.arrayValue?.first?.objectValue
    #expect(serviceInformation?["category"]?.stringValue == "wheelchair")
    let request = await mock.lastDeparturesRequest
    #expect(request?.station == "Ostrava-Svinov")
    #expect(request?.time == "16:00")
    #expect(request?.isArrival == true)
}

@Test func stationTimetableToolPassesCompleteRequestAndLanguageToKastan() async {
    let mock = MockIDOSClient()
    let tools = KastanMCPTools(dataSource: mock)
    let result = await tools.call(
        name: "find_station_timetable",
        arguments: [
            "line": " Bus 154 ",
            "from": " Strašnická ",
            "to": "Sídliště Libuš",
            "timetable": "odis",
            "municipality": "Frýdek-Místek",
            "date": "17.7.2026",
            "wholeWeek": true,
            "language": "cs",
        ]
    )

    #expect(result.isError == false)
    let timetable = result.structuredContent?.objectValue?["stationTimetable"]?.objectValue
    #expect(timetable?["lineName"] == "Autobus 154")
    #expect(result.structuredContent?.objectValue?["request"]?.objectValue?["line"] == "Bus 154")
    #expect(timetable?["stops"]?.arrayValue?.count == 2)
    #expect(timetable?["stops"]?.arrayValue?.first?.objectValue?["platform"] == "1")
    #expect(timetable?["schedules"]?.arrayValue?.first?.objectValue?["hours"]?.arrayValue?.count == 1)
    #expect(timetable?["explanations"]?.arrayValue?.first == "A: jede jen do zastávky Háje")
    #expect(timetable?["notes"]?.arrayValue?.first == "platí od 1.7.2026")
    #expect(timetable?["schedules"]?.arrayValue?.first?.objectValue?["label"] == "17.7.2026 pátek")
    #expect(timetable?["municipality"]?.objectValue?["timetableName"] == "FM")
    let request = await mock.lastStationTimetableRequest
    #expect(request?.line == "Bus 154")
    #expect(request?.from == "Strašnická")
    #expect(request?.to == "Sídliště Libuš")
    #expect(request?.timetable.slug == "odis")
    #expect(request?.municipality?.name == "Frýdek-Místek")
    #expect(request?.date == "17.7.2026")
    #expect(request?.wholeWeek == true)
    #expect(await mock.lastStationTimetableLanguage == .czech)
}

@Test func serviceDetailToolLoadsCompleteRouteByOpaqueID() async throws {
    let mock = MockIDOSClient()
    let tools = KastanMCPTools(dataSource: mock)
    let result = await tools.call(
        name: "get_service_detail",
        arguments: [
            "id": "vlaky:0-74552-18.06.2026 12:04:00",
        ]
    )

    #expect(result.isError == false)
    let service = try #require(result.structuredContent?.objectValue?["service"]?.objectValue)
    #expect(service["stops"]?.arrayValue?.count == 2)
    #expect(service["timetable"]?.objectValue?["slug"]?.stringValue == "vlaky")
    #expect(service["information"]?.arrayValue?.first == "Operating dates")
    #expect(service["serviceInformation"] == nil)
    let schema = try #require(
        KastanMCPTools.definitions.first { $0.name == "get_service_detail" }?.outputSchema
    )
    #expect(schemaValidationErrors(for: try #require(result.structuredContent), schema: schema).isEmpty)
    #expect(text(from: result.content)?.contains("\"name\" : \"RJ 1051 RegioJet\"") == true)
    #expect(await mock.lastServiceID == "vlaky:0-74552-18.06.2026 12:04:00")
    #expect(await mock.lastServiceTimetable == IDOSTimetable.defaultTimetable.slug)
    #expect(await mock.lastServiceLanguage == .english)
}

@Test func serviceDetailToolPassesSelectedLanguageAndLegacyTimetable() async {
    let mock = MockIDOSClient()
    let tools = KastanMCPTools(dataSource: mock)
    let result = await tools.call(
        name: "get_service_detail",
        arguments: [
            "id": "0-74552-18.06.2026 12:04:00",
            "timetable": "odis",
            "language": "cs",
        ]
    )

    #expect(result.isError == false)
    let service = result.structuredContent?.objectValue?["service"]?.objectValue
    #expect(service?["timetable"]?.objectValue?["displayName"] == "Vlaky")
    #expect(service?["information"]?.arrayValue?.first == "Dny provozu")
    #expect(await mock.lastServiceID == "0-74552-18.06.2026 12:04:00")
    #expect(await mock.lastServiceTimetable == "odis")
    #expect(await mock.lastServiceLanguage == .czech)
}

@Test func serviceCalendarReturnsPublishedCivilDaysAndMatchingJSON() async throws {
    let mock = MockIDOSClient()
    let tools = KastanMCPTools(dataSource: mock)
    let id = "vlaky:0-74552-18.06.2026 12:04:00"
    let result = await tools.call(name: "get_service_calendar", arguments: ["id": .string(id)])
    #expect(result.isError == false)
    let output = try #require(result.structuredContent)
    let schema = try #require(KastanMCPTools.definitions.first { $0.name == "get_service_calendar" }?.outputSchema)
    #expect(schemaValidationErrors(for: output, schema: schema).isEmpty)
    let json = try #require(text(from: result.content))
    #expect(try JSONDecoder().decode(Value.self, from: Data(json.utf8)) == output)
    #expect(output.objectValue?["serviceID"] == .string(id))
    #expect(output.objectValue?["name"] == "RJ 1051 RegioJet")
    #expect(output.objectValue?["timetable"]?.objectValue?["slug"] == "vlaky")
    #expect(output.objectValue?["days"] == [
        ["date": "2026-06-29", "status": "runs"],
        ["date": "2026-06-30", "status": "doesNotRun"],
        ["date": "2026-07-01", "status": "informationUnavailable"],
    ])
    #expect(await mock.lastCalendarServiceID == id)
    #expect(await mock.lastCalendarLanguage == .english)
}

@Test(arguments: [
    ("29.6.2026", "2026-06-29", "runs"), ("2026-06-30", "2026-06-30", "doesNotRun"),
    ("1.7.2026", "2026-07-01", "informationUnavailable"), ("2028-02-29", "2028-02-29", "informationUnavailable"),
])
func serviceCalendarChecksOneDate(input: String, iso: String, status: String) async {
    let mock = MockIDOSClient()
    let result = await KastanMCPTools(dataSource: mock).call(name: "get_service_calendar", arguments: [
        "id": "0-74552-18.06.2026 12:04:00", "date": .string(input), "timetable": "v", "language": "cs",
    ])
    #expect(result.isError == false)
    #expect(result.structuredContent?.objectValue?["days"] == [["date": .string(iso), "status": .string(status)]])
    #expect(await mock.lastServiceTimetable == "vlaky")
    #expect(await mock.lastServiceLanguage == .czech)
    #expect(result.structuredContent?.objectValue?["timetable"]?.objectValue?["displayName"] == "Vlaky")
    #expect(await mock.lastCalendarLanguage == .czech)
}

@Test func serviceCalendarRejectsInvalidInputBeforeLoadingTheService() async {
    let mock = MockIDOSClient()
    let tools = KastanMCPTools(dataSource: mock)
    let invalid: [[String: Value]] = [
        [:], ["id": ""], ["id": "service", "language": "de"], ["id": "service", "extra": true],
        ["id": "service", "date": 5], ["id": "service", "date": "29.2.2026"],
        ["id": "service", "date": "2026-04-31"], ["id": "service", "date": "2026-01-01T00:00:00Z"],
    ]
    for args in invalid {
        let result = await tools.call(name: "get_service_calendar", arguments: args)
        #expect(result.isError == true)
    }
    let detail = await tools.call(name: "get_service_detail", arguments: ["id": "service", "date": "2026-01-01"])
    #expect(detail.isError == true)
    #expect(await mock.lastServiceID == nil)
}

@Test func serviceCalendarReportsMissingCalendarAsToolError() async {
    let tools = KastanMCPTools(dataSource: MockIDOSClient())
    let result = await tools.call(name: "get_service_calendar", arguments: ["id": "no-calendar"])
    #expect(result.isError == true)
    #expect(result.structuredContent == nil)
    #expect(text(from: result.content)?.contains("operating-day data") == true)
}

@Test func isoSearchDatesAreSentToIDOSInLocalNotation() async {
    let mock = MockIDOSClient()
    let tools = KastanMCPTools(dataSource: mock)
    let queries: [(String, [String: Value])] = [
        ("find_connections", ["from": "Praha", "to": "Brno"]),
        ("find_departures", ["station": "Praha"]),
        ("find_station_timetable", ["line": "154", "from": "Strašnická", "to": "Sídliště Libuš", "timetable": "pid"]),
    ]
    for (name, var args) in queries {
        args["date"] = "2026-06-18"
        let result = await tools.call(name: name, arguments: args)
        #expect(result.isError == false)
        #expect(result.structuredContent?.objectValue?["request"]?.objectValue?["date"] == "18.6.2026")
    }
    #expect(await mock.lastConnectionRequest?.date == "18.6.2026")
    #expect(await mock.lastDeparturesRequest?.date == "18.6.2026")
    #expect(await mock.lastStationTimetableRequest?.date == "18.6.2026")
}

@Test func searchLanguageAppliesToBothOutputsAndDoesNotLeakAcrossCalls() async throws {
    let mock = MockIDOSClient()
    let tools = KastanMCPTools(dataSource: mock)
    let board = await tools.call(name: "find_departures", arguments: [
        "station": "Ostrava-Svinov", "timetable": "v", "language": "cs", "limit": 1,
    ])
    let output = try #require(board.structuredContent)
    let json = try #require(text(from: board.content))
    #expect(try JSONDecoder().decode(Value.self, from: Data(json.utf8)) == output)
    let departure = try #require(output.objectValue?["departures"]?.arrayValue?.first?.objectValue)
    #expect(departure["delay"] == "Zpoždění se neočekává")
    #expect(departure["id"] == "departure-1")
    let info = try #require(departure["serviceInformation"]?.arrayValue?.first?.objectValue)
    #expect(info["category"] == "wheelchair")
    #expect(info["text"] == "vůz vhodný pro přepravu cestujících na vozíku")
    #expect(output.objectValue?["request"]?.objectValue?["timetable"]?.objectValue?["displayName"] == "Vlaky")
    #expect(await mock.lastDeparturesRequest?.timetable.displayName == "Trains")
    #expect(await mock.lastBoardLanguage == .czech)

    let english = await tools.call(name: "find_connections", arguments: ["from": "Praha", "to": "Brno"])
    let route = try #require(english.structuredContent?.objectValue?["connections"]?.arrayValue?.first?.objectValue)
    #expect(route["duration"] == "2 h 35 min")
    #expect(route["legs"]?.arrayValue?.first?.objectValue?["delay"] == "Current delay of 3 min")
    #expect(await mock.lastConnectionLanguage == .english)
    let czech = await tools.call(name: "find_connections", arguments: ["from": "Praha", "to": "Brno", "language": "cs"])
    let connection = try #require(czech.structuredContent?.objectValue?["connections"]?.arrayValue?.first?.objectValue)
    let leg = try #require(connection["legs"]?.arrayValue?.first?.objectValue)
    #expect(leg["serviceInformation"]?.arrayValue?.first?.objectValue?["text"] == "bezdrátové připojení k internetu")
    #expect(await mock.lastConnectionLanguage == .czech)
}

@Test func localizedLabelsKeepSelectionAndTimetableIdentifiers() async throws {
    let tools = KastanMCPTools(dataSource: MockIDOSClient())
    let list = await tools.call(name: "list_timetables", arguments: ["query": "v", "language": "cs"])
    #expect(list.structuredContent?.objectValue?["timetables"] == [["slug": "vlaky", "displayName": "Vlaky"]])
    let stations = await tools.call(name: "search_stations", arguments: ["prefix": "Praha", "language": "cs"])
    #expect(stations.structuredContent?.objectValue?["timetable"]?.objectValue?["displayName"] == "Všechny jízdní řády")
    let original = TransitSuggestion(selectedText: "Wien; Austria", text: "Wien", description: "municipality, Austria, trains, buses")
    let place = TransitLanguage.czech.suggestion(original)
    #expect(place.description == "obec, Rakousko, vlaky, autobusy")
    #expect(place.selectedText == original.selectedText)
    #expect(TransitLanguage.english.suggestion(place).description == original.description)
}

@Test func localizedNoticesRespectQualificationsAndUnknownText() {
    let cs = TransitLanguage.czech
    let en = TransitLanguage.english
    #expect(cs.lineName("Tram 26") == "Tramvaj 26")
    #expect(en.lineName("Autobus 188") == "Bus 188")
    #expect(cs.lineName("S5 (Sp 2049 Lysohor)") == "S5 (Sp 2049 Lysohor)")
    #expect(cs.delay("Arrival has been delayed by 28 minutes") == "Příjezd byl zpožděn o 28 min")
    #expect(en.delay("Odjezd byl zpožděn o 2 min") == "Departure has been delayed by 2 min")
    #expect(cs.delay("Currently 2 minutes early") == "Aktuální náskok 2 min")
    #expect(cs.delay("Current delay of −2 min") == "Aktuální náskok 2 min")
    #expect(en.delay("Nepředpokládá se zpoždění") == "Delay is not expected")
    #expect(cs.delay("Departure tends to be on time") == "Odjezd bývá včas")
    #expect(en.notice("linka S1") == "line S1")
    #expect(en.notice("platí také jízdní doklady ODIS a IDS JMK (A→B)") == "also accepts tickets for ODIS and IDS JMK (A→B)")
    #expect(en.notice("přestup na Metro") == "transfer to the underground")
    #expect(cs.notice("A: request stop") == "A: na znamení")
    #expect(en.notice("ve vlaku řazen vůz s přípojkou 230 V (Bohumín→Praha hl.n.)") == "coach with PC interface 230 V (Bohumín→Praha hl.n.)")
    let custom = "Informace dopravce: linka S1, další omezení"
    #expect(en.notice(custom) == custom)
}

@Test func languageAndToolErrorsAreValidatedBeforeCallingIDOS() async {
    let mock = MockIDOSClient()
    let tools = KastanMCPTools(dataSource: mock)
    let missing = await tools.call(name: "find_departures", arguments: ["language": "cs"])
    #expect(text(from: missing.content) == "Chyba: Chybí povinný argument „station“.")
    let invalid = await tools.call(name: "find_departures", arguments: ["language": "xx", "station": "Praha"])
    #expect(invalid.isError == true)
    #expect(await mock.lastDeparturesRequest == nil)
    let unsupported = await tools.call(name: "find_connections", arguments: [
        "language": "cs", "from": "Praha", "to": "Brno", "timetable": "autobusy", "bedOrCouchettePreference": "use",
    ])
    #expect(text(from: unsupported.content)?.contains("Autobusy (autobusy)") == true)
    #expect(await mock.lastConnectionRequest == nil)
    #expect(TransitLanguage.czech.toolError(IDOSError.dateLimitsUnavailable) == "Chyba: IDOS neposkytl informace o dnech provozu tohoto spoje.")
}

@Test func invalidToolArgumentsReturnMCPToolErrorsWithoutCallingIDOS() async {
    let mock = MockIDOSClient()
    let tools = KastanMCPTools(dataSource: mock)

    let missing = await tools.call(name: "find_connections", arguments: ["from": "Praha"])
    let wrongType = await tools.call(name: "find_departures", arguments: ["station": "Praha", "limit": "many"])
    let invalidLanguage = await tools.call(
        name: "get_service_detail",
        arguments: ["id": "vlaky:service", "language": "de"]
    )
    let unknown = await tools.call(name: "list_timetables", arguments: ["extra": true])
    let invalidMunicipality = await tools.call(
        name: "find_station_timetable",
        arguments: [
            "line": "Bus 154", "from": "Strašnická", "to": "Sídliště Libuš",
            "timetable": "pid", "municipality": "Ostrava",
        ]
    )
    let invalidBoolean = await tools.call(
        name: "find_connections",
        arguments: ["from": "Praha", "to": "Brno", "preferBusyRoutes": "yes"]
    )
    let invalidMinimumTransferTime = await tools.call(
        name: "find_connections",
        arguments: ["from": "Praha", "to": "Brno", "minimumTransferTime": -2]
    )
    let invalidBedOrCouchette = await tools.call(
        name: "find_connections",
        arguments: ["from": "Praha", "to": "Brno", "bedOrCouchettePreference": "sometimes"]
    )
    let invalidTransportMode = await tools.call(
        name: "find_connections",
        arguments: [
            "from": "Praha", "to": "Brno",
            "transportModeFilter": .object([
                "operation": "only",
                "modes": ["hovercraft"],
            ]),
        ]
    )
    let incompleteTransportModeFilter = await tools.call(
        name: "find_connections",
        arguments: [
            "from": "Praha", "to": "Brno",
            "transportModeFilter": .object([
                "operation": "exclude",
            ]),
        ]
    )

    #expect(missing.isError == true)
    #expect(text(from: missing.content) == "Error: Missing required argument 'to'.")
    #expect(wrongType.isError == true)
    #expect(text(from: wrongType.content) == "Error: Argument 'limit' must be an integer.")
    #expect(invalidLanguage.isError == true)
    #expect(text(from: invalidLanguage.content) == "Error: Invalid value 'de' for argument 'language'. Use en or cs.")
    #expect(unknown.isError == true)
    #expect(text(from: unknown.content) == "Error: Unknown argument: extra.")
    #expect(invalidMunicipality.isError == true)
    #expect(
        text(from: invalidMunicipality.content) ==
            "Error: Timetable Prague + PID does not offer a municipality choice."
    )
    #expect(invalidBoolean.isError == true)
    #expect(
        text(from: invalidBoolean.content)
            == "Error: Argument 'preferBusyRoutes' must be a boolean."
    )
    #expect(invalidMinimumTransferTime.isError == true)
    #expect(
        text(from: invalidMinimumTransferTime.content)
            == "Error: Argument 'minimumTransferTime' must be at least -1."
    )
    #expect(invalidBedOrCouchette.isError == true)
    #expect(
        text(from: invalidBedOrCouchette.content)
            == "Error: Invalid value 'sometimes' for argument 'bedOrCouchettePreference'. Use noLimitation or use or doNotUse."
    )
    #expect(invalidTransportMode.isError == true)
    #expect(
        text(from: invalidTransportMode.content)?.contains(
            "Invalid value 'hovercraft' for argument 'transportModeFilter.modes[0]'."
        ) == true
    )
    #expect(incompleteTransportModeFilter.isError == true)
    #expect(
        text(from: incompleteTransportModeFilter.content)
            == "Error: Missing required argument 'transportModeFilter.modes'."
    )
    #expect(await mock.lastConnectionRequest == nil)
    #expect(await mock.lastDeparturesRequest == nil)
}

private func text(from content: [Tool.Content]) -> String? {
    guard case .text(let text, _, _)? = content.first else {
        return nil
    }
    return text
}

/// Detects implementation-only identity keys at any depth of a public MCP result.
private func containsInternalRoutingMetadata(_ value: Value) -> Bool {
    switch value {
    case .array(let values):
        return values.contains(where: containsInternalRoutingMetadata)
    case .object(let object):
        let internalKeys: Set<String> = ["dataSourceID", "timetableIdentifier", "identifier"]
        return !internalKeys.isDisjoint(with: object.keys) ||
            object.values.contains(where: containsInternalRoutingMetadata)
    default:
        return false
    }
}

/// Validates the JSON Schema subset used by every MCP output, including closed nested objects.
private func schemaValidationErrors(
    for value: Value,
    schema: Value,
    path: String = "$"
) -> [String] {
    guard let definition = schema.objectValue else {
        return ["\(path): schema is not an object"]
    }

    var errors: [String] = []
    if let allowedValues = definition["enum"]?.arrayValue, !allowedValues.contains(value) {
        errors.append("\(path): value is outside the advertised enum")
    }

    switch definition["type"]?.stringValue {
    case "object":
        guard let object = value.objectValue else {
            return errors + ["\(path): expected an object"]
        }
        let properties = definition["properties"]?.objectValue ?? [:]
        let required = Set(definition["required"]?.arrayValue?.compactMap(\.stringValue) ?? [])
        for key in required.subtracting(object.keys).sorted() {
            errors.append("\(path): missing required property \(key)")
        }
        if definition["additionalProperties"]?.boolValue == false {
            for key in Set(object.keys).subtracting(properties.keys).sorted() {
                errors.append("\(path): unexpected property \(key)")
            }
        }
        for key in object.keys.sorted() {
            guard let propertySchema = properties[key], let property = object[key] else { continue }
            errors += schemaValidationErrors(
                for: property,
                schema: propertySchema,
                path: "\(path).\(key)"
            )
        }
    case "array":
        guard let values = value.arrayValue else {
            return errors + ["\(path): expected an array"]
        }
        guard let itemSchema = definition["items"] else {
            return errors + ["\(path): array schema has no item definition"]
        }
        for (index, item) in values.enumerated() {
            errors += schemaValidationErrors(
                for: item,
                schema: itemSchema,
                path: "\(path)[\(index)]"
            )
        }
    case "string":
        if value.stringValue == nil {
            errors.append("\(path): expected a string")
        }
    case "integer":
        if value.intValue == nil {
            errors.append("\(path): expected an integer")
        }
    case "number":
        if value.intValue == nil && value.doubleValue == nil {
            errors.append("\(path): expected a number")
        }
    case "boolean":
        if value.boolValue == nil {
            errors.append("\(path): expected a boolean")
        }
    case .none:
        errors.append("\(path): schema has no type")
    case .some(let type):
        errors.append("\(path): unsupported schema type \(type)")
    }

    return errors
}

private struct QueryCall: Equatable, Sendable {
    let prefix: String
    let limit: Int
    let timetableSlug: String
}

private struct StationTimetableStopQuery: Equatable, Sendable {
    let prefix: String
    let line: String
    let limit: Int
    let timetableSlug: String
}

private actor MockIDOSClient: IDOSClienting {
    nonisolated let descriptor = TransitDataSourceDescriptor.idos
    var lastSuggestionQuery: QueryCall?
    var lastStationQuery: QueryCall?
    var lastStationTimetableLineQuery: QueryCall?
    var lastStationTimetableStopQuery: StationTimetableStopQuery?
    var lastStationTimetableLineMunicipality: IDOSStationTimetableMunicipality?
    var lastStationTimetableStopMunicipality: IDOSStationTimetableMunicipality?
    var lastConnectionLanguage: TransitLanguage?
    var lastBoardLanguage: TransitLanguage?
    var lastConnectionRequest: IDOSConnectionRequest?
    var lastDeparturesRequest: IDOSDeparturesRequest?
    var lastStationTimetableRequest: IDOSStationTimetableRequest?
    var lastStationTimetableLanguage: IDOSLanguage?
    var lastCalendarServiceID: String?
    var lastCalendarLanguage: IDOSLanguage?
    var lastServiceID: String?
    var lastServiceTimetable: String?
    var lastServiceLanguage: IDOSLanguage?

    func suggest(prefix: String, limit: Int, timetable: IDOSTimetable) async throws -> [IDOSSuggestion] {
        lastSuggestionQuery = QueryCall(prefix: prefix, limit: limit, timetableSlug: timetable.slug)
        return [IDOSSuggestion(timetableIdentifier: timetable.identifier, text: "Ostrava-Svinov")]
    }

    func searchStations(prefix: String, limit: Int, timetable: IDOSTimetable) async throws -> [IDOSSuggestion] {
        lastStationQuery = QueryCall(prefix: prefix, limit: limit, timetableSlug: timetable.slug)
        return [IDOSSuggestion(timetableIdentifier: timetable.identifier, text: "Praha hl.n.")]
    }

    func searchStationTimetableLines(
        prefix: String,
        limit: Int,
        timetable: IDOSTimetable
    ) async throws -> [IDOSSuggestion] {
        lastStationTimetableLineQuery = QueryCall(prefix: prefix, limit: limit, timetableSlug: timetable.slug)
        return [IDOSSuggestion(
            timetableIdentifier: timetable.identifier,
            text: "Bus 154",
            description: "Strašnická-Sídliště Libuš",
            from: "Strašnická",
            to: "Sídliště Libuš"
        )]
    }

    func searchStationTimetableLines(
        prefix: String,
        limit: Int,
        timetable: IDOSTimetable,
        municipality: IDOSStationTimetableMunicipality?
    ) async throws -> [IDOSSuggestion] {
        lastStationTimetableLineMunicipality = municipality
        return try await searchStationTimetableLines(
            prefix: prefix,
            limit: limit,
            timetable: timetable
        )
    }

    func searchStationTimetableStops(
        prefix: String,
        line: String,
        limit: Int,
        timetable: IDOSTimetable
    ) async throws -> [IDOSSuggestion] {
        lastStationTimetableStopQuery = StationTimetableStopQuery(
            prefix: prefix,
            line: line,
            limit: limit,
            timetableSlug: timetable.slug
        )
        return [IDOSSuggestion(
            timetableIdentifier: timetable.identifier,
            text: "Strašnická",
            description: "Station"
        )]
    }

    func searchStationTimetableStops(
        prefix: String,
        line: String,
        limit: Int,
        timetable: IDOSTimetable,
        municipality: IDOSStationTimetableMunicipality?
    ) async throws -> [IDOSSuggestion] {
        lastStationTimetableStopMunicipality = municipality
        return try await searchStationTimetableStops(
            prefix: prefix,
            line: line,
            limit: limit,
            timetable: timetable
        )
    }

    func findConnectionsPage(request: TransitConnectionRequest, language: TransitLanguage) async throws -> TransitConnectionPage {
        lastConnectionLanguage = language
        return try await TransitConnectionPage(connections: findConnections(request: request))
    }

    func findDeparturesPage(request: TransitDeparturesRequest, language: TransitLanguage) async throws -> TransitDeparturePage {
        lastBoardLanguage = language
        return try await TransitDeparturePage(departures: findDepartures(request: request))
    }

    func findConnections(request: IDOSConnectionRequest) async throws -> [IDOSConnection] {
        lastConnectionRequest = request
        return [
            IDOSConnection(
                timetableIdentifier: request.timetable.identifier,
                id: "connection-1",
                departureTime: "12:00",
                departureStation: "Praha hl.n.",
                arrivalTime: "14:35",
                arrivalStation: "Brno hl.n.",
                duration: "2 hod 35 min",
                legs: [
                    IDOSConnectionLeg(
                        name: "R 879",
                        departureTime: "12:00",
                        fromStation: "Praha hl.n.",
                        arrivalTime: "14:35",
                        toStation: "Brno hl.n.",
                        delay: "Aktuální zpoždění 3 minuty",
                        serviceInformation: [
                            IDOSServiceInformation(text: "Wireless internet connection"),
                        ]
                    ),
                ]
            ),
        ]
    }

    func connectionCalendar(for connection: IDOSConnection, timetable: IDOSTimetable) async throws -> String {
        "BEGIN:VCALENDAR\nEND:VCALENDAR"
    }

    func findDepartures(request: IDOSDeparturesRequest) async throws -> [IDOSDeparture] {
        lastDeparturesRequest = request
        return [
            IDOSDeparture(
                timetableIdentifier: request.timetable.identifier,
                id: "departure-1",
                time: "16:01",
                lineName: "S2",
                destination: "Opava",
                delay: "Delay is not expected",
                serviceInformation: [
                    IDOSServiceInformation(text: "Wheelchair accessible carriage"),
                ]
            ),
            IDOSDeparture(
                timetableIdentifier: request.timetable.identifier,
                id: "departure-2",
                time: "16:05",
                lineName: "S4",
                destination: "Bohumín"
            ),
        ]
    }

    func findStationTimetable(
        request: IDOSStationTimetableRequest,
        language: IDOSLanguage
    ) async throws -> IDOSStationTimetable {
        lastStationTimetableRequest = request
        lastStationTimetableLanguage = language
        return IDOSStationTimetable(
            timetable: request.timetable,
            municipality: request.municipality,
            lineName: request.line,
            transportMode: .bus,
            fromStop: request.from,
            toStop: request.to,
            stops: [
                IDOSStationTimetableStop(name: request.from, minuteOffset: 0, platform: "1", isSelected: true),
                IDOSStationTimetableStop(name: request.to, minuteOffset: 42, platform: "2"),
            ],
            schedules: [
                IDOSStationTimetableSchedule(
                    label: "17.7.2026 Friday",
                    hours: [IDOSStationTimetableHour(hour: "5", departures: ["13", "35A"])]
                ),
            ],
            explanations: ["A: runs only to stop Háje"],
            notes: ["valid from 1.7.2026"],
            shareURL: "https://idos.cz/en/pid/zjr/"
        )
    }

    func serviceDetail(id: String, timetable: IDOSTimetable) async throws -> IDOSServiceDetail {
        lastServiceID = id
        lastServiceTimetable = timetable.slug
        lastServiceLanguage = .english
        return serviceDetailFixture(id: id)
    }

    func serviceDetail(
        id: String,
        timetable: IDOSTimetable,
        language: IDOSLanguage
    ) async throws -> IDOSServiceDetail {
        lastServiceID = id
        lastServiceTimetable = timetable.slug
        lastServiceLanguage = language
        return serviceDetailFixture(id: id)
    }

    func serviceDateLimits(
        for service: TransitServiceDetail, language: TransitLanguage
    ) async throws -> TransitServiceDateLimits {
        lastCalendarServiceID = service.id
        lastCalendarLanguage = language
        guard service.id != "no-calendar" else { throw IDOSError.dateLimitsUnavailable }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Pacific/Auckland"))
        let start = try #require(TransitDate(year: 2026, month: 6, day: 29).date(in: calendar))
        let statuses: [TransitServiceDateLimits.DayStatus] = [.runs, .doesNotRun, .informationUnavailable]
        let days = try statuses.enumerated().map { index, status in
            let date = try #require(calendar.date(byAdding: .day, value: index, to: start))
            return TransitServiceDateLimits.Day(date: date, status: status)
        }
        return TransitServiceDateLimits(referenceDate: start, days: days, timeZone: calendar.timeZone)
    }

    private func serviceDetailFixture(id: String) -> IDOSServiceDetail {
        return IDOSServiceDetail(
            id: id,
            timetable: IDOSTimetable(slug: "vlaky", displayName: "Trains"),
            name: "RJ 1051 RegioJet",
            transportMode: .train,
            date: "18.6.2026",
            stops: [
                IDOSServiceStop(name: "Praha hl.n.", departureTime: "12:04"),
                IDOSServiceStop(name: "Brno hl.n.", arrivalTime: "15:44"),
            ],
            serviceInformation: [
                IDOSServiceInformation(text: "Operating dates", category: .wheelchair),
            ]
        )
    }
}
