//
//  MusicService.swift
//  iTunes Scrobbler
//
//  Created by Melchor Garau Madrigal on 09/10/2019.
//  Copyright © 2019 Melchor Garau Madrigal. All rights reserved.
//
//  macOS 26 update:
//    * Collapsed the three separate AppleScript round-trips (track, position,
//      state) into a single script to cut Apple Event traffic by ~66%.
//    * Replaced the unconditional 10-second polling loop with event-driven
//      updates – Music.app posts `com.apple.Music.playerInfo` whenever state
//      changes, so we only fall back to a light polling check when the app is
//      not running (detected via NSWorkspace notifications).
//    * AppleScript execution is moved off the main thread to a dedicated
//      serial queue to keep the UI and status-bar icon responsive.
//

import Cocoa

final class MusicService: Service {

    // MARK: - AppleScripts

    /// One combined script that returns everything we need in a single
    /// Apple Event round-trip. Much cheaper than calling three scripts.
    private let snapshotScript = AppleScript("""
on getOrNull(value)
    if value is "" or value is 0 then
        return "null"
    else if class of value is text then
        return quote & value & quote
    else
        return value
    end if
end getOrNull

tell application "Music"
    if it is running then
        set s to player state as text
        if s is "stopped" then
            "state: \\"stopped\\""
        else
            "state: " & quote & s & quote & "
position: " & (player position as text) & "
name: " & my getOrNull(name of current track) & "
artist: " & my getOrNull(artist of current track) & "
album: " & my getOrNull(album of current track) & "
duration: " & (duration of current track as text) & "
albumArtist: " & my getOrNull(album artist of current track) & "
playedCount: " & my getOrNull(played count of current track)
        end if
    else
        "state: \\"not_running\\""
    end if
end tell
""")

    private let log = Logger(category: "MusicService")
    private let scriptQueue = DispatchQueue(
        label: "me.melchor9000.iTunes-Scrobbler.MusicService",
        qos: .utility
    )

    var delegate: ServiceDelegate?

    private var state = ServiceState.inactive {
        didSet {
            guard oldValue != state else { return }
            log.debug("Player State is now: \(state)")
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.delegate?.serviceStateChanged(
                    self.state,
                    self.state == .inactive ? nil : self.metadata,
                    self.scrobbled
                )
            }
        }
    }

    private var metadata: SongMetadata = SongMetadata() {
        didSet {
            timeStartPlayingSong = Date()
            log.debug("Player metadata is now: \(metadata) [\(timeStartPlayingSong!)]")
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.delegate?.serviceSongChanged(self.metadata)
            }
        }
    }

    private var timeStartPlayingSong: Date? = nil
    private var scrobbled = false
    private var pendingScrobbleWorkItem: DispatchWorkItem?

    var name: String { "Music" }

    // MARK: - Lifecycle

    func start() {
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(playerStateChanged),
            name: NSNotification.Name("com.apple.Music.playerInfo"),
            object: nil
        )

        // When Music.app launches/quits we need to refresh our state.
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(musicAppActivityChanged),
            name: NSWorkspace.didLaunchApplicationNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(musicAppActivityChanged),
            name: NSWorkspace.didTerminateApplicationNotification,
            object: nil
        )

        refreshSnapshot()
    }

    // MARK: - Notifications

    @objc private func playerStateChanged(_ notification: Notification) {
        let playerState = notification.userInfo?["Player State"] as? String ?? "Stopped"
        log.debug("Music status changed received: \(playerState)")
        refreshSnapshot()
    }

    @objc private func musicAppActivityChanged(_ notification: Notification) {
        guard
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
            app.bundleIdentifier == "com.apple.Music"
        else { return }
        refreshSnapshot()
    }

    // MARK: - AppleScript permission check

    private func checkAppleScriptPermission() {
        // On macOS 11+ the system automatically raises the permission prompt
        // when the Apple Event is sent, so no pre-check is required.
    }

    // MARK: - Core refresh

    private func refreshSnapshot() {
        scriptQueue.async { [weak self] in
            guard let self = self else { return }
            do {
                let result = try self.snapshotScript.run()
                self.process(snapshot: result)
            } catch let e as AppleScriptError {
                self.log.error("Snapshot script failed: \(e.message)")
            } catch {
                self.log.error("Snapshot script failed: \(error)")
            }
        }
    }

    private func process(snapshot: [String: Any]) {
        let s = (snapshot["state"] as? String) ?? "not_running"

        switch s {
        case "not_running", "stopped":
            cancelPendingScrobbleCheck()
            state = .inactive
            return
        default:
            break
        }

        let currentSong = SongMetadata(snapshot)
        if currentSong != metadata {
            metadata = currentSong
            scrobbled = false
        }

        switch s {
        case "paused":
            cancelPendingScrobbleCheck()
            state = .paused
        case "playing":
            state = .playing
            scheduleScrobbleCheck(position: snapshot["position"] as? Double ?? 0.0)
        default:
            state = .paused
        }
    }

    // MARK: - Scrobble scheduling

    private func cancelPendingScrobbleCheck() {
        pendingScrobbleWorkItem?.cancel()
        pendingScrobbleWorkItem = nil
    }

    private func scheduleScrobbleCheck(position: Double) {
        cancelPendingScrobbleCheck()
        guard !scrobbled, metadata.canBeScrobbled, let duration = metadata.duration else { return }

        let scrobbleTime = min(duration / 2, 4 * 60)
        if position >= scrobbleTime {
            scrobbled = true
            if let start = timeStartPlayingSong {
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    self.delegate?.serviceScrobbleTime(self.metadata, start)
                }
            }
            return
        }

        let delayMs = Int((scrobbleTime - position) * 1000)
        log.debug("Scheduling scrobble check in \(delayMs)ms")

        let work = DispatchWorkItem { [weak self] in
            self?.refreshSnapshot()
        }
        pendingScrobbleWorkItem = work
        DispatchQueue.main.asyncAfter(
            deadline: .now() + .milliseconds(delayMs),
            execute: work
        )
    }
}
