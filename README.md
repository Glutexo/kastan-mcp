# 🌰 Kaštan MCP

Give MCP clients read-only access to public-transport searches through IDOS. The server uses the
[Kaštan Swift library](https://github.com/Glutexo/kastan) and supports local stdio and authenticated
remote Streamable HTTP.

Configure your MCP client to run `docker run --rm --interactive ghcr.io/glutexo/kastan-mcp:latest` for local stdio.
To build the executable from this checkout, use Git and Swift 6.3 or newer and run `swift build -c release`.

The [documentation](docs/README.md) covers client configuration, available tools, OAuth, and Cloud Run.
