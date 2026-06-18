//
//  RSSParser.swift
//  PodcastDownloader
//
//  Created by Rizki Siraj on 18/06/26.
//

import Foundation

// MARK: - Episode model (assumed to exist elsewhere; sketched here for completeness)
struct Episode {
    let id: String          // guid
    let podcastID: UUID
    let title: String
    let description: String
    let audioURL: URL
    let pubDate: Date?
    let duration: TimeInterval?
}

// MARK: - RSSParser

final class RSSParser: NSObject, XMLParserDelegate {

    enum ParseError: Error {
        case malformedFeed
        case parserFailed(Error)
    }

    // MARK: State (only touched on XMLParser's serial callback thread + before/after parse)
    private var continuation: CheckedContinuation<[Episode], Error>?
    private var podcastID: UUID = UUID()
    private var episodes: [Episode] = []
    private var currentBuilder: EpisodeBuilder?
    private var currentElement: String = ""
    private var currentCharacters: String = ""

    private struct EpisodeBuilder {
        var guid: String?
        var title: String?
        var description: String?
        var audioURL: URL?
        var pubDate: Date?
        var duration: TimeInterval?

        func build(podcastID: UUID) -> Episode? {
            // audioURL is the only truly required field — title/guid we can fall back on
            guard let audioURL else { return nil }
            return Episode(
                id: guid ?? audioURL.absoluteString,
                podcastID: podcastID,
                title: title ?? "(Untitled)",
                description: description ?? "",
                audioURL: audioURL,
                pubDate: pubDate,
                duration: duration
            )
        }
    }

    // MARK: Public API

    func parse(feedURL: URL, podcastID: UUID) async throws -> [Episode] {
        let (data, _) = try await URLSession.shared.data(from: feedURL)

        // Reset state for this parse
        self.podcastID = podcastID
        self.episodes = []
        self.currentBuilder = nil
        self.currentElement = ""
        self.currentCharacters = ""

        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.shouldProcessNamespaces = false   // keep "itunes:duration" intact as elementName

        return try await withCheckedThrowingContinuation { cont in
            self.continuation = cont
            if !parser.parse() {
                // parser returned false but no delegate error fired
                if let err = parser.parserError {
                    resume(throwing: ParseError.parserFailed(err))
                } else {
                    resume(throwing: ParseError.malformedFeed)
                }
            } else {
                resume(returning: episodes)
            }
        }
    }

    // Guarded resume — continuation must only fire once
    private func resume(returning value: [Episode]) {
        continuation?.resume(returning: value)
        continuation = nil
    }
    private func resume(throwing error: Error) {
        continuation?.resume(throwing: error)
        continuation = nil
    }

    // MARK: XMLParserDelegate

    func parser(_ parser: XMLParser,
                didStartElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {

        currentElement = elementName
        currentCharacters = ""

        if elementName == "item" {
            currentBuilder = EpisodeBuilder()
        } else if elementName == "enclosure", currentBuilder != nil {
            // <enclosure url="..." type="audio/mpeg" length="..."/>
            if let urlString = attributeDict["url"], let url = URL(string: urlString) {
                currentBuilder?.audioURL = url
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentCharacters += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        // Many feeds wrap <description> in CDATA
        if let s = String(data: CDATABlock, encoding: .utf8) {
            currentCharacters += s
        }
    }

    func parser(_ parser: XMLParser,
                didEndElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?) {

        let text = currentCharacters.trimmingCharacters(in: .whitespacesAndNewlines)

        // Only map fields when we're inside an <item>
        if currentBuilder != nil {
            switch elementName {
            case "guid":
                currentBuilder?.guid = text
            case "title":
                currentBuilder?.title = text
            case "description":
                currentBuilder?.description = text
            case "pubDate":
                currentBuilder?.pubDate = Self.rfc822Formatter.date(from: text)
            case "itunes:duration":
                currentBuilder?.duration = Self.parseDuration(text)
            case "item":
                if let ep = currentBuilder?.build(podcastID: podcastID) {
                    episodes.append(ep)
                }
                currentBuilder = nil
            default:
                break
            }
        }

        currentCharacters = ""
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
        resume(throwing: ParseError.parserFailed(parseError))
    }

    // MARK: Helpers

    /// itunes:duration is either "HH:MM:SS", "MM:SS", or a plain seconds string.
    static func parseDuration(_ raw: String) -> TimeInterval? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.contains(":") {
            let parts = trimmed.split(separator: ":").compactMap { Double($0) }
            switch parts.count {
            case 3: return parts[0] * 3600 + parts[1] * 60 + parts[2]
            case 2: return parts[0] * 60 + parts[1]
            case 1: return parts[0]
            default: return nil
            }
        }
        return Double(trimmed)
    }

    static let rfc822Formatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 0)
        df.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        return df
    }()
}
