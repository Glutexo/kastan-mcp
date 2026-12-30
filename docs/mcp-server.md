# Kaštan MCP Server

[← Documentation](README.md)

The `kastan-mcp` executable gives local and remote MCP clients read-only access to Kaštan's IDOS searches. It
uses the official Swift MCP SDK and supports local standard input and output or authenticated Streamable HTTP.
Neither transport exposes tools that change remote or local data.

## Requirements and Building

Users with Docker can run the prebuilt AMD64 or ARM64 Linux image instead of installing Swift. The
[container guide](containers.md#mcp-image) provides the complete `docker run` client configuration and image-tag
policy.

The MCP server requires Git and Swift 6.3 or newer. It supports macOS 13 or newer and Linux. Build and test the Swift package from its own repository:

```sh
git clone https://github.com/Glutexo/kastan-mcp.git
cd kastan-mcp
swift build -c release
swift test
```

Print the directory containing the resulting `kastan-mcp` executable:

```sh
swift build -c release --show-bin-path
```

## Local stdio Configuration

Configure the MCP client to launch the absolute path of the built executable. Clients that use a JSON server map
commonly accept an entry shaped like this:

```json
{
  "mcpServers": {
    "kastan": {
      "command": "/absolute/path/to/kastan-mcp"
    }
  }
}
```

The client must reserve standard input and output for MCP communication. Kaštan does not require credentials or
environment variables.
Codex and other MCP clients can advertise experimental extensions during initialization. Kaštan provides
its regular read-only tools without requiring those extensions.

## Remote Streamable HTTP

HTTP mode exposes a stateless MCP endpoint at `/mcp` and an unauthenticated liveness endpoint at `/health`.
Kaštan returns one JSON response for each MCP POST request and returns HTTP 405 for `GET /mcp`; it does not hold
an SSE stream or send server-initiated messages. This makes the server suitable for request-based container
platforms while retaining all tools and structured results from stdio mode.

For a local HTTP smoke test, generate a private token and bind the server only to localhost:

```sh
export KASTAN_MCP_BEARER_TOKEN="$(openssl rand -hex 32)"
swift run kastan-mcp \
  --transport http \
  --host 127.0.0.1 \
  --port 8080
```

This default `static` authorization mode requires `Authorization: Bearer <token>` on every `/mcp` request. Tokens
must contain at least 32 non-whitespace bytes. It is useful for local development and controlled migrations, but
OAuth is the recommended mode for an internet-facing MCP server because compatible clients can discover the
authorization server and open an interactive sign-in flow.

Remote MCP client configurations commonly use this shape:

```json
{
  "mcpServers": {
    "kastan": {
      "url": "https://example.run.app/mcp",
      "headers": {
        "Authorization": "Bearer <private-token>"
      }
    }
  }
}
```

The exact syntax for secret or environment-variable interpolation depends on the client. Do not commit the token
inside a client configuration file.

An OAuth deployment normally needs only its MCP URL in the client:

```json
{
  "mcpServers": {
    "kastan": {
      "url": "https://example.run.app/mcp"
    }
  }
}
```

On the first request, Kaštan returns a Bearer challenge pointing to its public RFC 9728 metadata. The client then
discovers the configured authorization server, runs Authorization Code with PKCE, and sends the resulting access
token on subsequent requests. Kaštan validates the RS256 signature from the configured JWKS, exact issuer, exact
resource audience, expiry, not-before time, nonempty subject, and every configured scope. It never needs an OAuth
client secret.

`KASTAN_MCP_AUTH_MODE` controls the accepted credentials:

- `static` is the backward-compatible default and accepts only `KASTAN_MCP_BEARER_TOKEN`.
- `hybrid` accepts either the static token or a valid OAuth access token. Use it only while migrating clients.
- `oauth` accepts only OAuth access tokens and does not read the static token.

Hybrid and OAuth modes expose `/.well-known/oauth-protected-resource` and the path-specific
`/.well-known/oauth-protected-resource/mcp`. They also proxy and cache the authorization server's public
`/.well-known/oauth-authorization-server` document for older MCP clients. The protected-resource document,
authorization-server metadata, and `/health` are public; `/mcp` remains protected.

HTTP configuration is available through these English command-line options and environment variables:

| Setting | Default | Behavior |
| --- | --- | --- |
| `--transport stdio\|http` / `KASTAN_MCP_TRANSPORT` | `stdio` | Selects the local or remote transport. |
| `--host` / `KASTAN_MCP_HOST` | `127.0.0.1` | Selects the HTTP bind address; Cloud Run requires `0.0.0.0`. |
| `--port` / `KASTAN_MCP_PORT` / `PORT` | `8080` | Selects the listener port in precedence order; Cloud Run supplies `PORT`. |
| `KASTAN_MCP_AUTH_MODE` | `static` | Accepts `static`, `hybrid`, or `oauth` credentials. |
| `KASTAN_MCP_BEARER_TOKEN` | required in `static` and `hybrid` | Supplies the pre-shared Bearer credential; ignored by `oauth`. |
| `KASTAN_MCP_OAUTH_ISSUER` | required in `hybrid` and `oauth` | Supplies the exact HTTPS issuer URL expected in access tokens. |
| `KASTAN_MCP_OAUTH_RESOURCE` | required in `hybrid` and `oauth` | Supplies the exact public HTTPS resource URL; its path must be `/mcp`. |
| `KASTAN_MCP_OAUTH_JWKS_URL` | `<issuer>/oauth2/jwks` | Overrides the HTTPS public-key endpoint when the provider uses another path. |
| `KASTAN_MCP_OAUTH_REQUIRED_SCOPES` | none | Requires every listed OAuth scope; accepts comma- or space-separated values. |
| `KASTAN_MCP_ALLOWED_ORIGINS` | none | Allows exact comma-separated HTTP origins; requests without `Origin` remain valid. |
| `--requests-per-minute` / `KASTAN_MCP_REQUESTS_PER_MINUTE` | `60` | Caps all authenticated `/mcp` requests in one process. |

Wildcard origins are rejected. An unlisted `Origin` receives HTTP 403. Missing, expired, incorrectly signed, or
misaddressed credentials receive 401 with the appropriate challenge; a valid token missing a required scope
receives 403 with `insufficient_scope`. An exhausted request window receives 429 with `Retry-After`, and request
bodies larger than 1 MiB receive 413. JWKS and compatibility discovery responses are bounded to 1 MiB, fetched
only over the configured HTTPS URLs, and cached; verification fails closed when keys are unavailable.

The [WorkOS OAuth guide](workos-oauth.md) documents AuthKit setup and safe migration from a static token. The
[Cloud Run guide](cloud-run.md) provides the complete hosted deployment.

## Tools

The server advertises these read-only tools:

| Tool | Required arguments | Behavior |
| --- | --- | --- |
| `suggest_places` | `prefix` | Suggests IDOS places by name. Set `stationsOnly` to `true` for stations and stops. |
| `search_station_timetable_lines` | `prefix` | Suggests MHD or integrated-transport lines together with their terminal pairs. |
| `search_station_timetable_stops` | `prefix`, `line` | Suggests stops served by one line returned by the line search. |
| `find_connections` | `from`, `to` | Finds public-transport connections between two places. |
| `find_departures` | `station` | Finds departures or arrivals on a station board. |
| `find_station_timetable` | `line`, `from`, `to` | Loads a Station Timetable for one line, direction, date, and selected stop. |
| `get_service_detail` | `id` | Loads the complete route, stop times, and information for a returned service. |
| [`get_service_calendar`](#service-operating-calendar) | `id` | Lists operating days for a service or checks one day with `date`. |
| `list_timetables` | none | Lists timetable slugs and localized names. Optionally filter by `query`. |

### Result language

Every tool accepts an optional `language` argument. Pass `"cs"` for Czech or `"en"` for English (the default).
The choice applies to one call over stdio or HTTP. Pass it again when opening a service detail or calendar.
For example, call `find_departures` with these arguments to request a Czech station board.

```json
{"station": "Ostrava-Svinov", "timetable": "vlaky", "language": "cs", "limit": 10}
```

The board uses `Vlaky` for the timetable name and `Zpoždění se neočekává` when IDOS forecasts no delay.
The same language applies to journey results, place descriptions, timetable legends, service notes, and
tool errors. The server requests that language from IDOS where supported and translates familiar messages
that still arrive in the other language. Unrecognized notices and proper names retain their original wording.

Use the original `selectedText`, line suggestion `text`, request arguments, timetable slugs and service IDs in
subsequent calls. For example, a Czech timetable can show `Autobus 154` while the line argument stays `Bus 154`.
JSON keys, service categories, transport modes and calendar status codes such as `doesNotRun` remain stable.
Tool definitions and protocol diagnostics use English.

### Place, Station, Line, and Stop Search

`suggest_places` searches all places, including addresses and municipalities, when you omit `stationsOnly`
or set it to `false`. Set it to `true` to search the IDOS station and stop catalog directly. In either mode,
the JSON text and structured content include `query`, `timetable`, and a `suggestions` array.

This example finds up to five stations or stops in the Prague + PID timetable.

```json
{"prefix": "Praha", "timetable": "pid", "stationsOnly": true, "limit": 5}
```

Clients that call `search_stations` directly can still use its original arguments and read the `stations`
array. The alias is omitted from `tools/list`. Clients that discover tools from that list should use
`suggest_places` with `stationsOnly: true` and read `suggestions`.

The three suggestion tools accept a `timetable` and a `limit` in addition to their required arguments. The default
limit is 8, and callers can request from 1 through 20 results. `search_station_timetable_stops` expects the exact
`line` value returned by `search_station_timetable_lines`, preserving its direction context.
The two Station Timetable suggestion tools also accept `municipality`; use the same value for both calls and the
final Station Timetable request when searching ODIS, IREDO, or IDOL.

### Connections

`find_connections` accepts these optional arguments:

- `timetable` selects the IDOS catalog.
- `date` accepts IDOS `d.M.yyyy` or ISO `yyyy-MM-dd`. Omit it for the current date. The returned search request uses IDOS notation.
- `time` uses the IDOS `H:mm` format; omission lets IDOS use the current time.
- `isArrival` interprets the requested time as arrival rather than departure when `true`.
- `limit` defaults to 5 and accepts values from 1 through 20.

Its journey options mirror the complete `TransitConnectionRequest` library contract:

- `onlyDirect` returns only direct connections when `true`.
- `via` is an ordered array of places through which the connection must travel.
- `transportModeFilter` is one object with `operation` (`only` or `exclude`) and a non-empty `modes` array.
- `carrierFilter` and `lineFilter` each accept an independent object with `operation` (`only` or `exclude`) and a
  non-empty `names` array. Use carrier names for `carrierFilter` and line numbers or names for `lineFilter`.
- `maxTransfers` sets a non-negative maximum number of transfers, including zero.
- `minimumTransferTime` sets the minimum transfer time in minutes; `-1` selects the timetable standard.
- `maximumTransferTime` sets a non-negative maximum transfer time in minutes.
- `maximumWalkingTime` sets a non-negative walking-transfer limit in minutes.
- `maximumCityWalkingTime` sets a separate non-negative walking-transfer limit where Urban Public Transport is
  available.
- `walkToNearbyStops` controls walking to a nearby stop at the beginning or end of the journey.
- `sameNameWalkingTransfersOnly` limits walking transfers to stops with the same name.
- `wheelchairAccessibleConnectionsOnly` limits results to connections advertised as wheelchair accessible.
- `lowFloorConnectionsOnly` limits results to connections served by low-floor vehicles.
- `preferTrainsOverBuses` prefers trains over bus alternatives.
- `trainConnectionsForWheelchairPassengers` applies the train-only wheelchair-passenger filter.
- `trainConnectionsForPassengersWithChildren` applies the train-only passengers-with-children filter.
- `connectionsForPassengersWithBicycles` applies the bicycle filter to trains and buses.
- `preferBusyRoutes` prefers routes served more frequently.
- `bedOrCouchettePreference` accepts `noLimitation`, `use`, or `doNotUse` when the timetable offers accommodation.
- `trainsWithoutCompulsoryReservationOnly` limits train journeys to services without compulsory seat reservations
  when `true`.

The tool schema lists all 29 detailed transport modes, including `cityMetro`, `cityNightBus`, `cityRailReplacement`,
and `cityDemandResponsive`. Kaštan checks each requested option and mode against the selected timetable's IDOS form
and reports a tool error for unavailable choices. The single operation makes `only` and `exclude` mutually exclusive.
`only` retains the listed modes, while `exclude` removes the listed modes from the timetable's catalog.

```json
{
  "transportModeFilter": {
    "operation": "only",
    "modes": ["regionalTrain", "longDistanceBus"]
  }
}
```

Boolean journey options accept both `true` and `false`; omission preserves the IDOS default, while an explicit
`false` preserves an active negative condition. Kaštan rejects an option unavailable for the selected timetable
before making an IDOS request. The validated request returned with every result contains the same field names and
stable values, so another MCP client can reproduce the search without translating an IDOS form.

Kaštan asks IDOS for later connections until it reaches the requested limit or no more results are available.
Returned legs include the opaque service IDs accepted by `get_service_detail` and `get_service_calendar` and any ordered service-information
items printed in the result, each with its complete IDOS text and classified category. Low-floor vehicle wording is
classified as `wheelchair` accessibility instead of general information.

### Departures and Arrivals

`find_departures` accepts `timetable`, `date`, and `time` with the same meaning and format as connection searches.
Set `isArrival` to `true` for arrivals; the default is departures. `limit` defaults to 8 and accepts values from
1 through 20. Each returned row likewise includes the service-information text and category when IDOS supplies
compact facilities or restrictions beside the service.

### Station Timetables

Use `search_station_timetable_lines` and `search_station_timetable_stops` to obtain an unambiguous line and its
stops before calling `find_station_timetable`. In the final call, `from` is the stop whose departures are displayed
and `to` selects the line direction. The optional arguments are:

- `timetable` selects an MHD or integrated-transport catalog.
- `municipality` selects a local catalog inside an integrated system that offers multiple municipalities. It accepts
  a displayed name or short IDOS identifier and follows that catalog's IDOS default when omitted.
- `date` accepts IDOS `d.M.yyyy` or ISO `yyyy-MM-dd` and defaults to the current date. The returned request uses IDOS notation.
- `wholeWeek` returns schedules for the whole week when `true`.
- `language` selects `en` or `cs` for IDOS text and defaults to English.

The result includes the complete route, minute offsets, tariff zones, platforms or stands, departures grouped by
service day and hour, lockout state, keyed `explanations` for markers used beside concrete departures, general
`notes`, and the matching IDOS URL.
Both suggestion results and the final request and result retain the resolved municipality as structured data.

| Timetable | Municipalities | Default |
| --- | --- | --- |
| ODIS | Bruntál, Český Těšín, Frýdek-Místek, Havířov, Karviná, Krnov, Nový Jičín, Opava, Orlová, Ostrava, Studénka, Třinec | Ostrava |
| IDOL | Česká Lípa, Jablonec nad Nisou, Liberec, Turnov | Česká Lípa |
| IDSOK | Hranice, Olomouc, Prostějov, Přerov, Šumperk, Zábřeh | Hranice |
| IREDO | Dvůr Králové nad Labem, Chrudim, Náchod, Přelouč, Rychnov nad Kněžnou, Týniště nad Orlicí, Vrchlabí | Dvůr Králové nad Labem |
| DÚK | Bílina, Děčín, Chomutov, Klášterec nad Ohří, Most-Litvínov, Roudnice nad Labem, Teplice, Ústí nad Labem, Varnsdorf | Ústí nad Labem |
| IDPK | Domažlice, Klatovy, Plzeň, Rokycany, Stříbro, Tachov | Plzeň |
| IDZK | Uherské Hradiště, Vsetín | Uherské Hradiště |
| IDESKA | České Budějovice, Český Krumlov, Jindřichův Hradec, Milevsko, Písek, Strakonice, Tábor, Vimperk | České Budějovice |

A municipality supplied for another timetable is rejected before IDOS is called.

### Service Details

Pass an opaque ID returned by a connection leg or departure to `get_service_detail`; clients must not parse or
construct IDs themselves. Current IDs contain their timetable. The optional `timetable` argument supplies context
for legacy IDs that do not, while `language` selects `en` or `cs` and defaults to English.

Service details include every stop supplied by IDOS, arrival and departure times, tariff zones, platforms or
tracks, distance, stop notes, and service information.

### Service Operating Calendar

Call `get_service_calendar` with the `id` of one departure or connection leg. Use the complete
service ID as returned by the search. The optional `timetable` and `language` arguments work
as in `get_service_detail`. Omit `date` to get all operating days published by IDOS.

```json
{"id": "vlaky:1-252877-18.12.2026 08:01:00"}
```

To check a single day, keep the same ID and add `date` in ISO `yyyy-MM-dd` or IDOS `d.M.yyyy`
format. This is the MCP equivalent of `kastan calendar -d`.

```json
{"id": "vlaky:1-252877-18.12.2026 08:01:00", "date": "2026-12-24", "language": "cs"}
```

The result contains `serviceID`, `name`, `timetable`, and a chronological `days` array.
With `date`, the array contains just the requested day. Each entry has an ISO `date` in the
provider's time zone and a `status` of `runs`, `doesNotRun`, or `informationUnavailable`.
The last status also covers dates outside the published calendar. Kaštan uses the operating
days supplied by IDOS without inferring dates from service notes. Failure to load the
calendar itself returns an MCP tool error.

## Timetables

Use `list_timetables` without arguments for the full IDOS catalog. Its optional `query` filter and the
`timetable` argument of all search and detail tools accept the same IDs, Czech and English names,
[Kaštan CLI shortcuts](https://github.com/Glutexo/kastan-cli/blob/v0.17.0/docs/cli.md#timetables),
and word beginnings. Case and diacritics are optional.

- Use `v` or `t` for trains, `a` or `b` for buses, `va`, `av`, `tb` or `bt` for both, and `vše` or `all` for all timetables.
- Try `jmk` or `bm` for IDS JMK / Brno, `fm` for Frýdek-Místek, or `žr` or `zr` for Žďár nad Sázavou.
- Type the beginnings of words in order. Both `vla aut` and `tra bu` find Trains + Buses. For Žďár nad Sázavou,
  use `ž n s`, `z n s` or `ž sá`. You can omit the city label and connecting words such as `nad`, `na` and `a`.
- Exact IDs, aliases, names and shortcuts take precedence. For example, `vla` selects Vlašim.

For example, call `list_timetables` with the following filter to see both Valašské Meziříčí and Velké Meziříčí.

```json
{"query": "vm"}
```

The filter runs locally and returns an empty list if no catalog entry matches. When a tool needs one
timetable, an ambiguous value such as `vm`, `kno` or `v mez` returns an error with the matching names and
slugs before contacting IDOS. Retry with one of those slugs. An unambiguous shortcut or prefix works directly,
for example in `find_connections`.

```json
{"from": "Praha", "to": "Brno", "timetable": "vla aut"}
```

The `timetable` argument also accepts custom IDOS URL slugs. Unless a tool says otherwise, it defaults to
`vlakyautobusymhdvse` (**All timetables**). The integrated-system choices mirror the current IDOS catalog:
`pid`, `idsjmk`, `odis`, `idol`, `idsok`, `iredo`, `duk`, `idpk`, `idzk`, and `ideska`.
The catalog includes 118 IDOS timetables, including 104 standalone Urban Public Transport cities. Prague uses `pid`.
The historical slug `vlakyautobusymhd` resolves to All timetables.

## Results and Errors

Every successful tool call returns readable JSON text and the same value as structured MCP content. Each tool
also publishes a matching output schema. Result models preserve semantic IDOS information such as line colors,
transport modes, platforms, tariff zones, carriers, delay details, and localized notes when available.

Invalid, missing, unknown, or out-of-range arguments return an MCP tool error without making an IDOS request.
Network and parsing failures are likewise returned as tool errors.

## Data Source

The MCP server intentionally accepts only the IDOS-compatible `IDOSClienting` boundary and uses the built-in
`IDOSDataSource` by default. The provider-neutral `TransitDataSource` architecture is available to other Kaštan
interfaces, but MCP does not expose it because this server's tool names, schemas, arguments, and result models are
an explicitly IDOS-only public contract. There is no public data-source selector; `timetable` selects a catalog
within IDOS.

The server uses publicly reachable IDOS web endpoints and parses HTML and internal JSONP responses through the
shared `Kastan` library. It is intended for low-frequency personal use, not as a stable or guaranteed data API.
