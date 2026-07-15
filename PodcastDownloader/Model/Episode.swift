//
//  Episode.swift
//  PodcastDownloader
//
//  Created by Rizki Siraj on 23/06/26.
//

import Foundation

struct Episode {
    let id: String          // guid
    let podcastID: UUID
    let title: String
    let description: String
    let audioURL: URL
    let pubDate: Date?
    let localFileURL: URL?
    let duration: TimeInterval?
    var isDownloaded: Bool {
        localFileURL != nil
    }
}
