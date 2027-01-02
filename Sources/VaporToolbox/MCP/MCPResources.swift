#if MCP
import MCP

extension Vapor.MCP {
    /// Registers handlers for listing and reading Vapor guide resources.
    ///
    /// Resource URIs identify pages in the published version indexes;
    /// unknown URIs are reported as missing resources.
    /// Resource lists are not paginated.
    ///
    /// - Parameters:
    ///   - server: The server on which to register the resource handlers.
    ///   - documentation: The source of guide indexes and Markdown pages.
    static func registerResources(on server: Server, documentation: VaporDocumentation) async {
        // List all indexed guide pages as Markdown resources.
        await server.setHandler(for: ListResources.self) { parameters, _ in
            guard parameters.cursor == nil else { throw MCPError.invalidParams("Invalid cursor") }
            return ListResources.Result(
                resources: try await documentation.allSections.map { section in
                    Resource(
                        name: section.title,
                        uri: section.resourceURI,
                        description: "\(section.version) - \(section.category) - \(section.url)",
                        mimeType: "text/markdown"
                    )
                }
            )
        }
        // Advertise the URI template for reading guide pages.
        await server.setHandler(for: ListResourceTemplates.self) { parameters, _ in
            guard parameters.cursor == nil else { throw MCPError.invalidParams("Invalid cursor") }
            return [
                Resource.Template(
                    uriTemplate: "vapor://docs/{+path}",
                    name: "doc-section",
                    description: "An indexed Vapor guide page, as Markdown.",
                    mimeType: "text/markdown"
                )
            ]
        }
        // Resolve and read an indexed guide resource URI.
        await server.setHandler(for: ReadResource.self) { parameters, _ in
            let page: VaporDocumentation.Page
            do {
                page = try await documentation.page(resourceURI: parameters.uri)
            } catch VaporDocumentation.DocumentationError.unknownResource {
                throw MCPError.resourceNotFound(uri: parameters.uri)
            }
            return [.text(page.markdown, uri: parameters.uri, mimeType: "text/markdown")]
        }
    }
}
#endif
