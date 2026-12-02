import Foundation
import Logging
import MCP

/// Lets clients advertise experimental capabilities that Kaštan does not use.
actor MCPClientTransport: Transport, HTTPContextProviding {
    private let transport: any Transport

    nonisolated let logger: Logger

    init(_ transport: any Transport) async {
        self.transport = transport
        self.logger = await transport.logger
    }

    func connect() async throws {
        try await transport.connect()
    }

    func disconnect() async {
        await transport.disconnect()
    }

    func send(_ data: Data) async throws {
        try await transport.send(data)
    }

    func httpRequestContext(for id: ID) async -> HTTPRequest? {
        await (transport as? any HTTPContextProviding)?.httpRequestContext(for: id)
    }

    func receive() -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await data in await transport.receive() {
                        continuation.yield(Self.compatibleInitialize(data))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func compatibleInitialize(_ data: Data) -> Data {
        // Swift MCP SDK 0.12.1 decodes experimental capabilities as [String: String].
        guard var request = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              request["method"] as? String == Initialize.name,
              var params = request["params"] as? [String: Any],
              var capabilities = params["capabilities"] as? [String: Any],
              let experimental = capabilities["experimental"] as? [String: Any],
              !(experimental is [String: String]) else {
            return data
        }

        capabilities["experimental"] = experimental.compactMapValues { $0 as? String }
        params["capabilities"] = capabilities
        request["params"] = params
        return (try? JSONSerialization.data(withJSONObject: request)) ?? data
    }
}
