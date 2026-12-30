#if MCP
import AsyncHTTPClient
import Foundation
import NIOCore
import NIOHTTP1

/// Fetches versioned Vapor guide indexes and their indexed Markdown pages.
///
/// The index is fetched for each lookup,
/// so available sections follow the published documentation rather than a bundled copy.
struct VaporDocumentation: Sendable {
    /// A documentation version published in Kiln's version manifest.
    struct Version: Codable, Sendable {
        /// The identifier used to select this version.
        let id: String
        /// The display name, including any prerelease label.
        let name: String
        /// The version's path on the documentation site.
        let path: String
        /// Whether this is the site's default version.
        let isDefault: Bool
        /// Whether the version is a prerelease.
        let isPrerelease: Bool
        /// Whether the version is deprecated.
        let deprecated: Bool
    }

    /// A guide page listed in the documentation index.
    struct Section: Codable, Sendable {
        /// The identifier of the documentation version.
        let version: String
        /// The heading under which the page appears in the index.
        let category: String
        /// The page title in the index.
        let title: String
        /// The indexed URL of the page's Markdown.
        let url: String

        /// The MCP resource URI corresponding to the indexed URL.
        var resourceURI: String { "vapor://docs/" + url.dropFirst("https://docs.vapor.codes/".count) }
    }

    /// A guide page and its Markdown contents.
    struct Page: Codable, Sendable {
        /// The title from the documentation index.
        let title: String
        /// The indexed source URL.
        let url: String
        /// The unmodified Markdown fetched from the source URL.
        let markdown: String
    }

    /// Errors encountered while discovering or fetching guide pages.
    enum DocumentationError: LocalizedError {
        /// The index did not contain any recognized guide pages.
        case invalidIndex
        /// The version manifest was empty or contained ambiguous or unsafe paths.
        case invalidVersions
        /// The requested version was not present in the version manifest.
        case unknownVersion(String)
        /// A requested URL was not present in the guide index.
        case unknownURL(String)
        /// A requested resource URI was not present in the guide index.
        case unknownResource(String)
        /// A request returned an unsuccessful HTTP status.
        case requestFailed(String, Int)
        /// A response body was not valid UTF-8.
        case invalidResponse(String)

        var errorDescription: String? {
            switch self {
            case .invalidIndex:
                "The Vapor documentation index did not contain any guide pages."
            case .invalidVersions:
                "The Vapor documentation version manifest is invalid."
            case .unknownVersion(let version):
                "Unknown Vapor documentation version: \(version)"
            case .unknownURL(let url):
                "Documentation URL is not in the Vapor guide index: \(url)"
            case .unknownResource(let uri):
                "Documentation resource is not in the Vapor guide index: \(uri)"
            case .requestFailed(let url, let status):
                "Failed to fetch \(url): HTTP \(status)."
            case .invalidResponse(let url):
                "The response from \(url) was not UTF-8 documentation."
            }
        }
    }

    private static let origin = "https://docs.vapor.codes"
    private static let versionsURL = URL(string: "https://docs.vapor.codes/versions.json")!
    private let fetch: @Sendable (URL) async throws -> String

    /// Creates a documentation source.
    ///
    /// - Parameter fetch: Fetches UTF-8 text at a URL. Defaults to an HTTP request.
    init(fetch: @escaping @Sendable (URL) async throws -> String = Self.fetchURL) {
        self.fetch = fetch
    }

    /// Fetches the versions published by the documentation site.
    var versions: [Version] {
        get async throws {
            let manifest = try await self.fetch(Self.versionsURL)
            let versions = try JSONDecoder().decode([Version].self, from: Data(manifest.utf8))
            let ids = Set(versions.map(\.id))
            let paths = Set(versions.map(\.path))
            guard !versions.isEmpty,
                ids.count == versions.count,
                paths.count == versions.count,
                versions.filter(\.isDefault).count == 1,
                versions.allSatisfy({ !$0.id.isEmpty && Self.isValidVersionPath($0.path) })
            else { throw DocumentationError.invalidVersions }
            return versions
        }
    }

    /// Fetches the index and returns the recognized guide sections in index order.
    ///
    /// - Parameter version: A published version identifier, or `nil` for the default.
    /// - Returns: The indexed sections for the selected version.
    /// - Throws: A ``DocumentationError`` if the index has no recognized pages, or an error from the fetch operation.
    func sections(version: String? = nil) async throws -> [Section] {
        let versions = try await self.versions
        let selected: Version
        if let version {
            guard let match = versions.first(where: { $0.id == version }) else {
                throw DocumentationError.unknownVersion(version)
            }
            selected = match
        } else {
            guard let match = versions.first(where: \.isDefault) else { throw DocumentationError.invalidVersions }
            selected = match
        }
        return try await self.sections(for: selected, allVersions: versions)
    }

    /// Fetches the indexed sections for all published versions.
    var allSections: [Section] {
        get async throws {
            let versions = try await self.versions
            var sections: [Section] = []
            for version in versions {
                sections += try await self.sections(for: version, allVersions: versions)
            }
            return sections
        }
    }

    /// Fetches and parses the guide index for one published documentation version.
    ///
    /// The index is an `llms.txt` document whose Markdown headings establish each following section's category.
    /// Only secure, version-matching `index.md` URLs are included.
    ///
    /// - Parameters:
    ///   - version: The documentation version whose index should be fetched.
    ///   - versions: All published versions, used to validate URL ownership.
    /// - Returns: The indexed guide sections in source order.
    /// - Throws: ``DocumentationError/invalidVersions`` if the version URL is unsafe,
    ///     ``DocumentationError/invalidIndex`` if no sections are found,
    ///     or an error from the index fetch operation.
    private func sections(for version: Version, allVersions: [Version]) async throws -> [Section] {
        guard let indexURL = URL(string: Self.origin + version.path + "llms.txt") else {
            throw DocumentationError.invalidVersions
        }
        var category = ""
        var sections: [Section] = []
        for line in try await self.fetch(indexURL).split(whereSeparator: \.isNewline) {
            // Markdown level-two headings define the category for following entries.
            if line.hasPrefix("## ") {
                category = String(line.dropFirst(3))
                continue
            }
            // Ignore headings and malformed or unrelated index entries.
            guard line.hasPrefix("- ["),
                let separator = line.range(of: "]("),
                line.hasSuffix(")")
            else { continue }
            let title = String(line[line.index(line.startIndex, offsetBy: 3)..<separator.lowerBound])
            let urlString = String(line[separator.upperBound..<line.index(before: line.endIndex)])
            // Require an HTTPS docs.vapor.codes Markdown URL owned by this version.
            guard let url = URL(string: urlString),
                urlString.hasPrefix("https://docs.vapor.codes/"),
                url.scheme == "https",
                url.host == "docs.vapor.codes",
                url.port == nil,
                url.user == nil,
                url.password == nil,
                url.query == nil,
                url.fragment == nil,
                url.path.hasSuffix("/index.md"),
                Self.version(for: urlString, in: allVersions)?.id == version.id
            else { continue }
            sections.append(Section(version: version.id, category: category, title: title, url: urlString))
        }
        guard !sections.isEmpty else { throw DocumentationError.invalidIndex }
        return sections
    }

    /// Fetches Markdown pages for exact URLs from the relevant version indexes.
    ///
    /// All URLs are checked against the index before any page is fetched.
    ///
    /// - Parameter urls: The exact indexed URLs, in the desired result order.
    /// - Returns: The requested pages in the same order as the URLs.
    /// - Throws: A ``DocumentationError`` for an unknown URL or invalid response,
    ///   or an error from the fetch operation.
    func pages(urls: [String]) async throws -> [Page] {
        let versions = try await self.versions
        var indexes: [String: [Section]] = [:]
        var selected: [Section] = []
        for url in urls {
            guard let version = Self.version(for: url, in: versions) else {
                throw DocumentationError.unknownURL(url)
            }
            if indexes[version.id] == nil {
                indexes[version.id] = try await self.sections(for: version, allVersions: versions)
            }
            guard let section = indexes[version.id]?.first(where: { $0.url == url }) else {
                throw DocumentationError.unknownURL(url)
            }
            selected.append(section)
        }
        var pages: [Page] = []
        for section in selected {
            pages.append(try await self.page(for: section))
        }
        return pages
    }

    /// Fetches the indexed guide page identified by an MCP resource URI.
    ///
    /// - Parameter resourceURI: The exact resource URI from an indexed section.
    /// - Returns: The corresponding Markdown page.
    /// - Throws: A ``DocumentationError`` for an unknown URI or invalid response,
    ///   or an error from the fetch operation.
    func page(resourceURI: String) async throws -> Page {
        let prefix = "vapor://docs/"
        guard resourceURI.hasPrefix(prefix) else { throw DocumentationError.unknownResource(resourceURI) }
        let url = Self.origin + "/" + resourceURI.dropFirst(prefix.count)
        let versions = try await self.versions
        guard let version = Self.version(for: url, in: versions) else {
            throw DocumentationError.unknownResource(resourceURI)
        }
        let sections = try await self.sections(for: version, allVersions: versions)
        guard let section = sections.first(where: { $0.resourceURI == resourceURI }) else {
            throw DocumentationError.unknownResource(resourceURI)
        }
        return try await self.page(for: section)
    }

    private static func isValidVersionPath(_ path: String) -> Bool {
        guard path.hasPrefix("/"), path.hasSuffix("/") else { return false }
        if path == "/" { return true }
        let components = path.dropFirst().dropLast().split(separator: "/", omittingEmptySubsequences: false)
        return components.allSatisfy { component in
            !component.isEmpty && component != "." && component != ".."
                && component.utf8.allSatisfy {
                    (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
                        || $0 == 45 || $0 == 46 || $0 == 95
                }
        }
    }

    private static func version(for url: String, in versions: [Version]) -> Version? {
        versions.filter { url.hasPrefix(Self.origin + $0.path) }.max { $0.path.count < $1.path.count }
    }

    /// Fetches the Markdown for a section already selected from the index.
    private func page(for section: Section) async throws -> Page {
        guard let url = URL(string: section.url) else {
            throw DocumentationError.unknownURL(section.url)
        }
        return Page(title: section.title, url: section.url, markdown: try await self.fetch(url))
    }

    /// Fetches a UTF-8 document, rejecting unsuccessful responses.
    private static func fetchURL(_ url: URL) async throws -> String {
        let request = HTTPClientRequest(url: url.absoluteString)
        let response = try await HTTPClient.shared.execute(request, timeout: .seconds(30))
        return try await self.responseText(status: Int(response.status.code), url: url) {
            try await response.body.collect(upTo: .max).readableBytesView
        }
    }

    /// Validates an HTTP response and decodes its body as UTF-8.
    ///
    /// - Parameters:
    ///   - status: The response's HTTP status code.
    ///   - url: The requested URL, included in any reported error.
    ///   - body: Collects the response body after its status is validated.
    /// - Returns: The response body as a string.
    /// - Throws: A ``DocumentationError`` for an unsuccessful status or invalid UTF-8,
    ///   or an error encountered while collecting the body.
    static func responseText<Bytes: Sequence>(
        status: Int, url: URL, body: () async throws -> Bytes
    ) async throws -> String where Bytes.Element == UInt8 {
        guard (200..<300).contains(status) else {
            throw DocumentationError.requestFailed(url.absoluteString, status)
        }
        guard let text = String(bytes: try await body(), encoding: .utf8) else {
            throw DocumentationError.invalidResponse(url.absoluteString)
        }
        return text
    }
}
#endif
