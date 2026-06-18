//
//  ViewController.swift
//  PodcastDownloader
//
//  Created by Rizki Siraj on 18/05/26.
//

import UIKit

class ViewController: UIViewController {

    override func viewDidLoad() {
        super.viewDidLoad()
        
        Task {
                do {
                    let url = URL(string: "https://atp.fm/rss")!
                    let episodes = try await RSSParser().parse(feedURL: url, podcastID: UUID())
                    for ep in episodes.prefix(3) {
                        print("🎧", ep.title, "—", ep.duration ?? 0, "sec")
                    }
                } catch {
                    print("Parse failed:", error)
                }
            }
    }


}

