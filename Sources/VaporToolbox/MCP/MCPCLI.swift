#if MCP
import ArgumentParser
import MCP

/// A command that invokes one of the local documentation MCP tools.
protocol MCPToolCommand: AsyncParsableCommand {
    var toolName: String { get }
    var toolArguments: [String: MCP.Value] { get }
}

extension MCPToolCommand {
    mutating func run() async throws {
        print(try await self.toolOutput())
    }

    /// Calls the same handler used by MCP clients and returns its text response.
    func toolOutput(documentation: VaporDocumentation = .init()) async throws -> String {
        let server = await Vapor.MCP.makeServer(documentation: documentation)
        let (clientTransport, serverTransport) = InMemoryTransport.makePair()
        let client = Client(name: "vapor-mcp-cli", version: "0.0.1")
        try await server.start(transport: serverTransport)
        let result: CallTool.Result
        do {
            try await client.connect(transport: clientTransport)
            result = try await client.callTool(name: self.toolName, arguments: self.toolArguments)
        } catch {
            await client.disconnect()
            await server.stop()
            throw error
        }
        await client.disconnect()
        await server.stop()

        let text = result.content.compactMap(\.textValue)
        if result.isError {
            throw MCPCLIError(message: text.isEmpty ? "The MCP tool failed without an error message." : text.joined(separator: "\n"))
        }
        guard text.count == 1, let output = text.first else {
            throw MCPCLIError(message: "The MCP tool returned an unexpected response.")
        }
        return output
    }
}

private struct MCPCLIError: Error, CustomStringConvertible {
    let message: String
    var description: String { self.message }
}

extension Vapor.MCP {
    /// Lists published guide versions.
    struct ListVersions: MCPToolCommand {
        static let configuration = CommandConfiguration(abstract: "List guide versions.")

        var toolName: String { "list-versions" }
        var toolArguments: [String: MCP.Value] { [:] }
    }

    /// Lists indexed guide sections for a selected version.
    struct ListSections: MCPToolCommand {
        static let configuration = CommandConfiguration(abstract: "List guide sections.")

        @Option(help: "Guide version ID; defaults to the site's default.")
        var version: String?

        var toolName: String { "list-sections" }
        var toolArguments: [String: MCP.Value] { self.version.map { ["version": .string($0)] } ?? [:] }
    }

    /// Retrieves one to five indexed guide pages.
    struct GetDocumentation: MCPToolCommand {
        static let configuration = CommandConfiguration(abstract: "Fetch guide pages by URL.")

        @Argument(help: "One to five URLs returned by list-sections.")
        var urls: [String] = []

        var toolName: String { "get-documentation" }
        var toolArguments: [String: MCP.Value] { ["urls": .array(self.urls.map { .string($0) })] }
    }
}
#endif
