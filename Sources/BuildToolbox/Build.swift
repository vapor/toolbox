import ArgumentParser
import Subprocess

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

@main
struct Build: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "BuildToolbox",
        abstract: "Build the Vapor Toolbox in release mode."
    )

    @Flag(help: "Build without the MCP server.")
    var disableMCP = false

    func run() async throws {
        try await Self.withVersion(in: "Sources/VaporToolbox/Version.swift", as: Self.currentVersion) {
            _ = try await Subprocess.run(
                .name("swift"),
                arguments: self.buildArguments,
                output: .discarded
            )
        }
    }

    /// Creates the arguments for a release build of the toolbox.
    /// Disables the default package traits when `--disable-mcp` is specified.
    var buildArguments: Arguments {
        var arguments = [
            "build",
            "--disable-sandbox",
            "--configuration", "release",
            "-Xswiftc", "-cross-module-optimization",
        ]
        if self.disableMCP {
            arguments.append("--disable-default-traits")
        }
        return Arguments(arguments)
    }

    /// Writes a version into a file before running an operation.
    ///
    /// Replaces occurrences of `nil` with the quoted version.
    /// The updated file is retained on success;
    /// if the operation throws, restoration of the original contents is attempted before rethrowing the error.
    ///
    /// - Parameters:
    ///   - file: The path to the version source file.
    ///   - version: The version string to embed.
    ///   - operation: The operation to run after updating the file.
    /// - Throws: A file access error or an error from the operation.
    static func withVersion(in file: String, as version: String, _ operation: @Sendable () async throws -> Void) async throws {
        let fileURL = URL(filePath: file)
        let originalFileContents = try String(contentsOf: fileURL, encoding: .utf8)

        try originalFileContents
            .replacing("nil", with: "\"\(version)\"")
            .write(to: fileURL, atomically: true, encoding: .utf8)

        do {
            try await operation()
        } catch {
            // Revert the file change
            try? originalFileContents.write(to: fileURL, atomically: true, encoding: .utf8)
            throw error
        }
    }

    /// The current Git tag, or the branch and commit when no tag is returned.
    /// - Returns: `"unknown"` if neither yields a version
    /// - Throws: Errors returned by the Git subprocesses if they fail to run.
    static var currentVersion: String {
        get async throws {
            let tag = try await Subprocess.run(
                .name("git"),
                arguments: ["describe", "--tags", "--exact-match"],
                output: .string(limit: 4096)
            ).standardOutput
            if !tag.isEmpty {
                return tag.trimmingCharacters(in: .whitespacesAndNewlines)
            }

            async let branchSubprocess = Subprocess.run(
                .name("git"),
                arguments: ["symbolic-ref", "-q", "--short", "HEAD"],
                output: .string(limit: 4096)
            )
            async let commitSubprocess = Subprocess.run(
                .name("git"),
                arguments: ["rev-parse", "--short", "HEAD"],
                output: .string(limit: 4096)
            )
            let (branch, commit) = try await (branchSubprocess.standardOutput, commitSubprocess.standardOutput)
            if !branch.isEmpty, !commit.isEmpty {
                return
                    "\(branch.trimmingCharacters(in: .whitespacesAndNewlines)) (\(commit.trimmingCharacters(in: .whitespacesAndNewlines)))"
            }

            return "unknown"
        }
    }
}
