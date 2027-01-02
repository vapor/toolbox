#if MCP
import ArgumentParser
import MCP

extension Vapor {
    struct MCP: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Run the Vapor documentation MCP server or call its tools.",
            discussion: "Without a subcommand, the server runs over standard input and output.",
            subcommands: [ListVersions.self, ListSections.self, GetDocumentation.self]
        )

        func run() async throws {
            let server = await Vapor.MCP.makeServer()
            try await server.start(transport: StdioTransport())
            try await server.waitUntilFinished()
        }

        /// Creates an MCP server with Vapor documentation tools, resources, and prompts.
        ///
        /// The server is not started by this method.
        /// The ``Vapor/MCP`` starts it using the standard I/O transport.
        ///
        /// - Parameter documentation: The source of guide indexes and Markdown pages.
        /// - Returns: A configured MCP server.
        static func makeServer(documentation: VaporDocumentation = .init()) async -> Server {
            let server = Server(name: "vapor-mcp", version: "0.0.1")
            await Self.addTools(on: server, documentation: documentation)
            await Self.registerResources(on: server, documentation: documentation)
            await Self.addPrompts(on: server, documentation: documentation)
            return server
        }
    }
}
#endif
