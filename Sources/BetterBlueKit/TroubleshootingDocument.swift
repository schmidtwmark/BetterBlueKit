//
//  TroubleshootingDocument.swift
//  BetterBlueKit
//
//  Single-source-of-truth accessor for the bundled troubleshooting
//  markdown. The actual content lives in `Troubleshooting.md` next to
//  this file; the repo-root `Troubleshooting.md` is a symlink to the
//  same file so GitHub renders the canonical copy.
//

import Foundation

/// Accessor for the bundled troubleshooting markdown document.
///
/// Usage:
/// ```swift
/// Text(try! AttributedString(markdown: TroubleshootingDocument.markdown))
/// ```
///
/// Splitting into sections:
/// ```swift
/// for section in TroubleshootingDocument.sections {
///     // section.title, section.body
/// }
/// ```
public enum TroubleshootingDocument {
    private static let unavailableMessage = "Troubleshooting content is unavailable in this build."

    /// Safe resource lookup that never traps when a SwiftPM `.resources`
    /// bundle is absent (e.g., embedded `.so` inside an Android APK, static
    /// Linux executables, or WASI).
    private static func loadMarkdown() -> String {
        if let url = locateResourceURL(),
           let data = try? Data(contentsOf: url),
           let text = String(data: data, encoding: .utf8) {
            return text
        }
        return unavailableMessage
    }

    private static func locateResourceURL() -> URL? {
        #if canImport(Darwin)
        if let url = Bundle.module.url(forResource: "Troubleshooting", withExtension: "md") {
            return url
        }
        #else
        let bundleName = "BetterBlueKit_BetterBlueKit.resources"
        let candidateRoots: [URL] = [
            Bundle.main.bundleURL,
            Bundle.main.resourceURL,
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath),
        ].compactMap { $0 }

        for root in candidateRoots {
            let bundleURL = root.appendingPathComponent(bundleName)
            if FileManager.default.fileExists(atPath: bundleURL.path),
               let bundle = Bundle(url: bundleURL),
               let url = bundle.url(forResource: "Troubleshooting", withExtension: "md") {
                return url
            }
        }
        for bundle in Bundle.allBundles {
            if let url = bundle.url(forResource: "Troubleshooting", withExtension: "md") {
                return url
            }
        }
        #endif
        return nil
    }

    /// The raw markdown content.
    public static let markdown: String = loadMarkdown()

    /// A parsed section of the document.
    public struct Section: Identifiable, Sendable {
        public let title: String
        /// Markdown body of the section with the `##` heading stripped.
        public let body: String

        public var id: String { title }
    }

    /// Top-level H2 sections, in document order. Skips the H1 intro.
    public static let sections: [Section] = {
        let lines = markdown.components(separatedBy: .newlines)
        var sections: [Section] = []
        var currentTitle: String?
        var currentBody: [String] = []

        for line in lines {
            if line.hasPrefix("## ") {
                if let title = currentTitle {
                    sections.append(Section(
                        title: title,
                        body: currentBody.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    ))
                }
                currentTitle = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                currentBody = []
            } else if currentTitle != nil {
                currentBody.append(line)
            }
        }

        if let title = currentTitle {
            sections.append(Section(
                title: title,
                body: currentBody.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            ))
        }

        return sections
    }()
}
