#if MCP
import MCP

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

extension Vapor.MCP {
    /// Registers tools for discovering and retrieving Vapor guide pages.
    ///
    /// `list-versions` discovers published versions,
    /// `list-sections` lists indexed pages for one version,
    /// and `get-documentation` fetches between one and five pages by their exact indexed URLs.
    ///
    /// - Parameters:
    ///   - server: The server on which to register the tools.
    ///   - documentation: The source of guide indexes and Markdown pages.
    static func addTools(on server: Server, documentation: VaporDocumentation) async {
        await server.addTool(
            Tool(
                name: "list-versions",
                description: "List available Vapor guide versions, including the default and prereleases.",
                inputSchema: ["type": "object", "properties": [:]],
                annotations: [.readOnly, .openWorld]
            )
        ) { _, _ in
            .text(String(decoding: try JSONEncoder().encode(try await documentation.versions), as: UTF8.self))
        }

        await server.addTool(
            Tool(
                name: "list-sections",
                description: "List Vapor guide sections for a version. Use the returned URLs with get-documentation.",
                inputSchema: [
                    "type": "object",
                    "properties": [
                        "version": [
                            "type": "string",
                            "description": "Version ID from list-versions; omit to use the site's default.",
                        ]
                    ],
                ],
                annotations: [.readOnly, .openWorld]
            )
        ) { arguments, _ in
            let version = arguments["version"]?.stringValue
            if arguments["version"] != nil && (version == nil || version == "") {
                return .error("version must be a non-empty version ID from list-versions.")
            }
            return .text(String(decoding: try JSONEncoder().encode(try await documentation.sections(version: version)), as: UTF8.self))
        }

        await server.addTool(
            Tool(
                name: "get-documentation",
                description: "Fetch up to five Markdown guide pages by their indexed URLs, including across versions.",
                inputSchema: [
                    "type": "object",
                    "properties": [
                        "urls": [
                            "type": "array",
                            "items": ["type": "string"],
                            "minItems": 1,
                            "maxItems": 5,
                            "description": "Exact page URLs returned by list-sections.",
                        ]
                    ],
                    "required": ["urls"],
                ],
                annotations: [.readOnly, .openWorld]
            )
        ) { arguments, _ in
            guard let values = arguments["urls"]?.arrayValue, (1...5).contains(values.count) else {
                return .error("urls must be an array containing between one and five documentation URLs.")
            }
            let urls = values.compactMap(\.stringValue)
            guard urls.count == values.count else {
                return .error("Each documentation URL must be a string.")
            }
            return .text(String(decoding: try JSONEncoder().encode(try await documentation.pages(urls: urls)), as: UTF8.self))
        }
    }
}
#endif
