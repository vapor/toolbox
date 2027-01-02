#if MCP
import ArgumentParser
import MCP
import Testing

@testable import VaporToolbox

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

@Suite("Vapor MCP Server Tests")
struct MCPServerTests {
    private static let routingURL = "https://docs.vapor.codes/basics/routing/index.md"
    private static let fluentURL = "https://docs.vapor.codes/fluent/model/index.md"
    private static let betaURL = "https://docs.vapor.codes/5.0/getting-started/hello-world/index.md"
    private static let versions = """
        [
          {"id":"4.0","name":"4.0 (latest)","path":"/","isDefault":true,"isPrerelease":false,"deprecated":false},
          {"id":"5.0","name":"5.0 Beta","path":"/5.0/","isDefault":false,"isPrerelease":true,"deprecated":false}
        ]
        """
    private static let index = """
        # Vapor Docs
        ## Basics
        - [Routing](https://docs.vapor.codes/basics/routing/index.md)
        ## Fluent
        - [Model](https://docs.vapor.codes/fluent/model/index.md)
        ## Translations
        - [Italiano](https://docs.vapor.codes/it/llms.txt)
        - [External](https://example.com/index.md)
        - [Wrong version](https://docs.vapor.codes/5.0/getting-started/hello-world/index.md)
        """
    private static let betaIndex = """
        # Vapor Docs
        ## Getting Started
        - [Hello, world](https://docs.vapor.codes/5.0/getting-started/hello-world/index.md)
        - [Wrong version](https://docs.vapor.codes/basics/routing/index.md)
        """

    private static var documentation: VaporDocumentation {
        VaporDocumentation { url in
            switch url.absoluteString {
            case "https://docs.vapor.codes/versions.json": Self.versions
            case "https://docs.vapor.codes/llms.txt": Self.index
            case "https://docs.vapor.codes/5.0/llms.txt": Self.betaIndex
            case Self.routingURL: "# Routing\nRouting documentation."
            case Self.fluentURL: "# Model\nModel documentation."
            case Self.betaURL: "# Hello, world\nVapor 5 hello world."
            default: throw VaporDocumentation.DocumentationError.unknownURL(url.absoluteString)
            }
        }
    }

    @Test("CLI commands call the corresponding documentation tools")
    func cliTools() async throws {
        func call(_ arguments: [String]) async throws -> String {
            let parsed = try Vapor.parseAsRoot(["mcp"] + arguments)
            let command = try #require(parsed as? any MCPToolCommand)
            return try await command.toolOutput(documentation: Self.documentation)
        }

        let guideVersions = try await call(["list-versions"])
        let decoder = JSONDecoder()
        #expect(try decoder.decode([VaporDocumentation.Version].self, from: Data(guideVersions.utf8)).count == 2)
        let sections = try await call(["list-sections", "--version", "5.0"])
        #expect(try decoder.decode([VaporDocumentation.Section].self, from: Data(sections.utf8)).first?.url == Self.betaURL)
        let guides = try await call(["get-documentation", Self.routingURL, Self.betaURL])
        #expect(try decoder.decode([VaporDocumentation.Page].self, from: Data(guides.utf8)).map(\.url) == [Self.routingURL, Self.betaURL])
    }

    @Test(
        "CLI reports tool validation and fetch errors",
        arguments: [
            (["get-documentation"], "between one and five"),
            (["get-documentation", "https://example.com/index.md"], "not in the Vapor guide index"),
        ]
    )
    func cliErrors(arguments: [String], expected: String) async throws {
        let command = try #require(try Vapor.parseAsRoot(["mcp"] + arguments) as? any MCPToolCommand)
        do {
            _ = try await command.toolOutput(documentation: Self.documentation)
            Issue.record("Expected an error for \(arguments)")
        } catch {
            #expect(String(describing: error).contains(expected))
        }
    }

    @Test("Discovers versions and selects the corresponding index")
    func versions() async throws {
        let versions = try await Self.documentation.versions
        #expect(versions.map(\.id) == ["4.0", "5.0"])
        #expect(versions[0].isDefault)
        #expect(versions[1].isPrerelease)
        let beta = try await Self.documentation.sections(version: "5.0")
        #expect(beta.map(\.url) == [Self.betaURL])
        #expect(beta.map(\.version) == ["5.0"])
        await #expect(throws: VaporDocumentation.DocumentationError.self) {
            try await Self.documentation.sections(version: "6.0")
        }
    }

    @Test("Lists only guide pages with their categories")
    func listSections() async throws {
        let sections = try await Self.documentation.sections()
        #expect(sections.map(\.title) == ["Routing", "Model"])
        #expect(sections.map(\.category) == ["Basics", "Fluent"])
        #expect(sections.map(\.url) == [Self.routingURL, Self.fluentURL])
    }

    @Test("Parses Markdown index structure and ignores unsafe links")
    func markdownIndex() async throws {
        let index = """
            ```markdown
            ## Not a category
            - [Not a page](https://docs.vapor.codes/fake/index.md)
            ```

            ## **Basics** &amp; More ##
            * [**Routing** guide](https://docs.vapor.codes/basics/routing/index.md "Routing"): Description
            * [Reference][model]
            * [Wrong version](https://docs.vapor.codes/5.0/getting-started/hello-world/index.md)
            * [Query](https://docs.vapor.codes/basics/routing/index.md?x=1)
            * [Fragment](https://docs.vapor.codes/basics/routing/index.md#section)
            * [Port](https://docs.vapor.codes:443/basics/routing/index.md)
            * [External](https://example.com/index.md)

            Another category
            ----------------
            - [Hello](https://docs.vapor.codes/getting-started/hello-world/index.md)

            [model]: https://docs.vapor.codes/fluent/model/index.md
            """
        let documentation = VaporDocumentation { url in
            url.absoluteString == "https://docs.vapor.codes/versions.json" ? Self.versions : index
        }
        let sections = try await documentation.sections()
        #expect(sections.map(\.title) == ["Routing guide", "Reference", "Hello"])
        #expect(sections.map(\.category) == ["Basics & More", "Basics & More", "Another category"])
        #expect(
            sections.map(\.url) == [
                Self.routingURL,
                Self.fluentURL,
                "https://docs.vapor.codes/getting-started/hello-world/index.md",
            ]
        )
    }

    @Test("Does not treat code blocks as index entries")
    func codeBlockIsNotIndex() async throws {
        let documentation = VaporDocumentation { url in
            if url.absoluteString == "https://docs.vapor.codes/versions.json" { return Self.versions }
            return """
                ```
                ## Fake
                - [Fake](https://docs.vapor.codes/fake/index.md)
                ```
                """
        }
        do {
            _ = try await documentation.sections()
            Issue.record("Expected an invalid index error")
        } catch VaporDocumentation.DocumentationError.invalidIndex {
            // Expected: the code block does not contain index entries.
        }
    }

    @Test("Fetches indexed pages and rejects unknown URLs")
    func fetchPages() async throws {
        let pages = try await Self.documentation.pages(urls: [Self.fluentURL, Self.betaURL, Self.routingURL])
        #expect(pages.map(\.url) == [Self.fluentURL, Self.betaURL, Self.routingURL])
        #expect(pages[0].markdown == "# Model\nModel documentation.")
        #expect(pages[1].markdown == "# Hello, world\nVapor 5 hello world.")

        await #expect(throws: VaporDocumentation.DocumentationError.self) {
            try await Self.documentation.pages(urls: ["https://example.com/index.md"])
        }
    }

    @Test("Reports an invalid index")
    func invalidIndex() async {
        let documentation = VaporDocumentation { url in
            url.absoluteString == "https://docs.vapor.codes/versions.json" ? Self.versions : "# No guide pages"
        }
        await #expect(throws: VaporDocumentation.DocumentationError.self) {
            try await documentation.sections()
        }
    }

    @Test("Rejects unsafe or ambiguous version manifests")
    func invalidVersions() async {
        let malformed = """
            [
              {"id":"4.0","name":"4.0","path":"/","isDefault":true,"isPrerelease":false,"deprecated":false},
              {"id":"5.0","name":"5.0","path":"/../","isDefault":false,"isPrerelease":true,"deprecated":false}
            ]
            """
        let documentation = VaporDocumentation { _ in malformed }
        await #expect(throws: VaporDocumentation.DocumentationError.self) {
            try await documentation.versions
        }
    }

    @Test("Validates and decodes HTTP responses")
    func httpResponse() async throws {
        let url = try #require(URL(string: Self.routingURL))
        let text = try await VaporDocumentation.responseText(status: 201, url: url) {
            Array("Vapor guide".utf8)
        }
        #expect(text == "Vapor guide")

        var collectedBody = false
        do {
            _ = try await VaporDocumentation.responseText(status: 404, url: url) {
                collectedBody = true
                return [UInt8]()
            }
            Issue.record("Expected an HTTP status error")
        } catch VaporDocumentation.DocumentationError.requestFailed(let failedURL, let status) {
            #expect(failedURL == Self.routingURL)
            #expect(status == 404)
        }
        #expect(!collectedBody)

        await #expect(throws: VaporDocumentation.DocumentationError.self) {
            try await VaporDocumentation.responseText(status: 200, url: url) { [UInt8(0xff)] }
        }
    }

    @Test("MCP client can discover and call documentation tools")
    func mcpTools() async throws {
        let server = await Vapor.MCP.makeServer(documentation: Self.documentation)
        let (clientTransport, serverTransport) = InMemoryTransport.makePair()
        try await server.start(transport: serverTransport)
        let client = Client(name: "test-client", version: "1.0.0")
        try await client.connect(transport: clientTransport)

        let tools = try await client.listTools()
        #expect(tools.tools.map(\.name) == ["list-versions", "list-sections", "get-documentation"])

        let versionResult = try await client.callTool(name: "list-versions")
        let versionText = try #require(versionResult.content.first?.textValue)
        let versions = try JSONDecoder().decode([VaporDocumentation.Version].self, from: Data(versionText.utf8))
        #expect(versions.map(\.id) == ["4.0", "5.0"])

        let listed = try await client.callTool(name: "list-sections")
        let listText = try #require(listed.content.first?.textValue)
        let sections = try JSONDecoder().decode([VaporDocumentation.Section].self, from: Data(listText.utf8))
        #expect(sections.first?.url == Self.routingURL)

        let betaResult = try await client.callTool(name: "list-sections", arguments: ["version": "5.0"])
        let betaText = try #require(betaResult.content.first?.textValue)
        let beta = try JSONDecoder().decode([VaporDocumentation.Section].self, from: Data(betaText.utf8))
        #expect(beta.first?.url == Self.betaURL)
        let invalidVersion = try await client.callTool(name: "list-sections", arguments: ["version": "6.0"])
        #expect(invalidVersion.isError)
        let wrongType = try await client.callTool(name: "list-sections", arguments: ["version": 5])
        #expect(wrongType.isError)

        let fetched = try await client.callTool(
            name: "get-documentation",
            arguments: ["urls": [MCP.Value.string(Self.routingURL), MCP.Value.string(Self.betaURL)]]
        )
        let pageText = try #require(fetched.content.first?.textValue)
        let pages = try JSONDecoder().decode([VaporDocumentation.Page].self, from: Data(pageText.utf8))
        #expect(pages.first?.markdown == "# Routing\nRouting documentation.")
        #expect(pages.last?.markdown == "# Hello, world\nVapor 5 hello world.")

        let invalid = try await client.callTool(name: "get-documentation", arguments: ["urls": []])
        #expect(invalid.isError)
        let unknown = try await client.callTool(
            name: "get-documentation",
            arguments: ["urls": [MCP.Value.string("https://example.com/index.md")]]
        )
        #expect(unknown.isError)

        let resources = try await client.listResources()
        #expect(
            resources.resources.map(\.uri) == [
                "vapor://docs/basics/routing/index.md",
                "vapor://docs/fluent/model/index.md",
                "vapor://docs/5.0/getting-started/hello-world/index.md",
            ]
        )
        #expect(resources.resources.first?.mimeType == "text/markdown")
        let templates = try await client.listResourceTemplates()
        #expect(templates.templates.map(\.uriTemplate) == ["vapor://docs/{+path}"])

        let resource = try await client.readResource(uri: "vapor://docs/basics/routing/index.md")
        let contents = try #require(resource.contents.first)
        #expect(contents.uri == "vapor://docs/basics/routing/index.md")
        #expect(contents.mimeType == "text/markdown")
        #expect(contents.body == .text("# Routing\nRouting documentation."))
        let betaResource = try await client.readResource(uri: "vapor://docs/5.0/getting-started/hello-world/index.md")
        #expect(betaResource.contents.first?.body == .text("# Hello, world\nVapor 5 hello world."))
        await #expect(throws: MCPError.self) {
            try await client.readResource(uri: "vapor://docs/../index.md")
        }

        let prompts = try await client.listPrompts()
        #expect(prompts.prompts.map(\.name) == ["vapor-task"])
        let prompt = try await client.getPrompt(name: "vapor-task", arguments: ["task": "Add a route"])
        #expect(prompt.messages.count == 2)
        let instructions = try #require(prompt.messages[0].content.textValue)
        #expect(instructions.contains("list-sections"))
        #expect(instructions.contains("list-versions"))
        #expect(instructions.contains("get-documentation"))
        #expect(instructions.contains("4.0 | Basics | Routing | \(Self.routingURL)"))
        #expect(instructions.contains("4.0 | Fluent | Model | \(Self.fluentURL)"))
        #expect(instructions.contains("5.0 | Getting Started | Hello, world | \(Self.betaURL)"))
        #expect(prompt.messages[1].content.textValue == "Add a route")
        let promptWithoutTask = try await client.getPrompt(name: "vapor-task")
        #expect(promptWithoutTask.messages.count == 1)
        #expect(promptWithoutTask.messages[0].content.textValue?.contains(Self.betaURL) == true)

        await client.disconnect()
        await server.stop()
    }

    @Test("Prompt reports unavailable guide indexes")
    func promptIndexFailure() async throws {
        let documentation = VaporDocumentation { _ in throw VaporDocumentation.DocumentationError.invalidIndex }
        let server = await Vapor.MCP.makeServer(documentation: documentation)
        let (clientTransport, serverTransport) = InMemoryTransport.makePair()
        try await server.start(transport: serverTransport)
        let client = Client(name: "test-client", version: "1.0.0")
        try await client.connect(transport: clientTransport)

        #expect(try await client.listPrompts().prompts.map(\.name) == ["vapor-task"])
        await #expect(throws: (any Error).self) {
            try await client.getPrompt(name: "vapor-task")
        }

        await client.disconnect()
        await server.stop()
    }

    @Test(
        "Documentation fetch errors are reported by MCP tools",
        arguments: [
            VaporDocumentation.DocumentationError.requestFailed(Self.routingURL, 404),
            .invalidResponse(Self.routingURL),
        ]
    )
    func documentationFetchErrors(failure: VaporDocumentation.DocumentationError) async throws {
        let documentation = VaporDocumentation { _ in throw failure }
        let server = await Vapor.MCP.makeServer(documentation: documentation)
        let (clientTransport, serverTransport) = InMemoryTransport.makePair()
        try await server.start(transport: serverTransport)
        let client = Client(name: "test-client", version: "1.0.0")
        try await client.connect(transport: clientTransport)

        for (name, arguments): (String, [String: MCP.Value]) in [
            ("list-versions", [:]),
            ("list-sections", [:]),
            ("get-documentation", ["urls": [MCP.Value.string(Self.routingURL)]]),
        ] {
            let result = try await client.callTool(name: name, arguments: arguments)
            #expect(result.isError)
            #expect(result.content.first?.textValue == failure.errorDescription)
        }

        await client.disconnect()
        await server.stop()
    }

    @Test("Unexpected tool errors use the SDK's sanitized response")
    func unexpectedToolError() async throws {
        struct UnexpectedError: Error, CustomStringConvertible {
            var description: String { "Internal detail" }
        }
        let documentation = VaporDocumentation { _ in throw UnexpectedError() }
        let server = await Vapor.MCP.makeServer(documentation: documentation)
        let (clientTransport, serverTransport) = InMemoryTransport.makePair()
        try await server.start(transport: serverTransport)
        let client = Client(name: "test-client", version: "1.0.0")
        try await client.connect(transport: clientTransport)

        let result = try await client.callTool(name: "list-versions")
        #expect(result.isError)
        #expect(result.content.first?.textValue == "The tool failed.")

        await client.disconnect()
        await server.stop()
    }
}
#endif
