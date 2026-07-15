//
//  DownloadManager.swift
//  PodcastDownloader
//
//  Created by Rizki Siraj on 03/07/26.
//

import Foundation

enum DownloadState {
    case notStarted
    case inProgress(Double)   // 0.0 ... 1.0
    case completed(URL)       // permanent on-disk URL
    case failed(Error)
}

// MARK: - DownloadManager

final class DownloadManager: NSObject {

    // A single long-lived owner. This matters: when iOS relaunches your app to
    // finish a background download, AppDelegate has to hand the completion handler
    // to the SAME session/delegate that started the transfer. A singleton is the
    // simplest way to guarantee that.
    static let shared = DownloadManager()

    // MARK: Public surface

    /// Set by AppDelegate when the system wakes the app to deliver background events.
    var backgroundCompletionHandler: (() -> Void)?

    /// VCs subscribe to this to update their UI. Always fired on the main thread.
    var onProgressUpdate: ((String, DownloadState) -> Void)?

    /// Read-only snapshot the UI can query (e.g. in cellForRowAt).
    private(set) var downloads: [String: DownloadState] = [:]

    // MARK: Private

    private var tasks: [String: URLSessionDownloadTask] = [:]   // episodeID -> task

    // Created lazily and exactly once. Background sessions must not be created
    // more than once per identifier or you'll crash / get undefined behavior.
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: "com.yourapp.downloads")
        config.sessionSendsLaunchEvents = true   // relaunch the app to finish downloads
        config.isDiscretionary = false           // start now, don't wait for "ideal" conditions
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    override init() {
        super.init()
        _ = session   // force the session (and its delegate wiring) to exist up front
    }

    // MARK: API

    func download(episode: Episode) {
        guard tasks[episode.id] == nil else { return }   // already downloading

        let task = session.downloadTask(with: episode.audioURL)
        task.taskDescription = episode.id                 // how we map task -> episode later
        tasks[episode.id] = task
        update(episode.id, .inProgress(0))
        task.resume()
    }

    func cancelDownload(episodeID: String) {
        tasks[episodeID]?.cancel()
        tasks[episodeID] = nil
        update(episodeID, .notStarted)
    }

    // MARK: Helpers

    /// Single place that mutates state + notifies the UI. Call on the main thread.
    private func update(_ episodeID: String, _ state: DownloadState) {
        downloads[episodeID] = state
        onProgressUpdate?(episodeID, state)
    }

    private func documentsURL(for episodeID: String) -> URL {
        FileManager.default
            .urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("\(episodeID).mp3")
    }
}

// MARK: - URLSessionDownloadDelegate

extension DownloadManager: URLSessionDownloadDelegate {

    // Progress. Fires repeatedly on the session's background queue.
    func urlSession(_ session: URLSession,
                    downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {

        guard totalBytesExpectedToWrite > 0,               // -1 == unknown size
              let id = downloadTask.taskDescription else { return }

        let progress = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        DispatchQueue.main.async {
            self.update(id, .inProgress(progress))
        }
    }

    // Success. The file at `location` is a TEMP file that iOS deletes the instant
    // this method returns — so the move MUST happen synchronously, right here,
    // before we bounce anything to main.
    func urlSession(_ session: URLSession,
                    downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {

        guard let id = downloadTask.taskDescription else { return }

        let destination = documentsURL(for: id)
        try? FileManager.default.removeItem(at: destination)   // clear any stale copy

        let result: DownloadState
        do {
            try FileManager.default.moveItem(at: location, to: destination)
            result = .completed(destination)
        } catch {
            result = .failed(error)
        }

        // All dictionary mutations happen on main -> no data race on `tasks`/`downloads`.
        DispatchQueue.main.async {
            self.tasks[id] = nil
            self.update(id, result)
        }
    }

    // Failure (and cancellation). On success `error` is nil and we already
    // handled things in didFinishDownloadingTo, so we bail out.
    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    didCompleteWithError error: Error?) {

        guard let id = task.taskDescription, let error = error else { return }
        if (error as NSError).code == NSURLErrorCancelled { return }   // user cancelled, ignore

        DispatchQueue.main.async {
            self.tasks[id] = nil
            self.update(id, .failed(error))
        }
    }

    // All queued background events for this session are done. Call the handler
    // AppDelegate gave us so the system can snapshot our UI and stop the app.
    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async {
            self.backgroundCompletionHandler?()
            self.backgroundCompletionHandler = nil
        }
    }
}
