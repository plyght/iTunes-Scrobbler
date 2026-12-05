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
tell application "Music"
    if it is not running then return {"not_running"}
    set playbackState to player state as text
    if playbackState is "stopped" then return {playbackState}
    set positionSeconds to player position
    tell current track
        return {playbackState, positionSeconds, name, artist, album, duration, album artist, played count}
    end tell
end tell
""")

    private let log = Logger(category: "MusicService")
    private let scriptQueue = DispatchQueue(
        label: "me.melchor9000.iTunes-Scrobbler.MusicService",
        qos: .utility
    )

    var delegate: ServiceDelegate?

    private var state = ServiceState.inactive
    private var metadata = SongMetadata()
    private var timeStartPlayingSong: Date?
    private var scrobbled = false
    private var pendingScrobbleWorkItem: DispatchWorkItem?
    private var refreshPending = false
    private var reportedPermissionDenied = false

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
        scriptQueue.async { [weak self] in
            guard let self, !self.refreshPending else { return }
            self.refreshPending = true
            self.scriptQueue.asyncAfter(deadline: .now() + .milliseconds(100)) { [weak self] in
                guard let self else { return }
                self.refreshPending = false
                self.readSnapshot()
            }
        }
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
        scriptQueue.async { [weak self] in self?.readSnapshot() }
    }

    private func readSnapshot() {
        do {
            let result = try snapshotScript.runEvent()
            reportedPermissionDenied = false
            process(snapshot: result)
        } catch let error as AppleScriptError {
            log.error("Snapshot script failed: \(error.message)")
            if error.number == -1743 && !reportedPermissionDenied {
                reportedPermissionDenied = true
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.delegate?.permissionCheckFailed(self, .Denied)
                }
            }
        } catch {
            log.error("Snapshot script failed: \(error.localizedDescription)")
        }
    }

    private func process(snapshot: NSAppleEventDescriptor) {
        let nextState: ServiceState
        switch snapshot.atIndex(1)?.stringValue {
        case "playing": nextState = .playing
        case "paused": nextState = .paused
        default: nextState = .inactive
        }

        let previousState = state
        state = nextState
        if nextState == .inactive {
            cancelPendingScrobbleCheck()
            timeStartPlayingSong = nil
            scrobbled = false
            if previousState != .inactive { notifyState(.inactive, metadata: nil) }
            return
        }

        let currentSong = SongMetadata(musicSnapshot: snapshot)
        let position = snapshot.atIndex(2)?.doubleValue ?? 0
        let songChanged = timeStartPlayingSong == nil || currentSong != metadata
        if songChanged {
            metadata = currentSong
            timeStartPlayingSong = Date().addingTimeInterval(position.isFinite ? -max(0, position) : 0)
            scrobbled = false
        }

        if previousState != nextState || (songChanged && nextState == .paused) {
            notifyState(nextState, metadata: currentSong)
        } else if songChanged {
            DispatchQueue.main.async { [weak self] in self?.delegate?.serviceSongChanged(currentSong) }
        }

        if nextState == .playing {
            scheduleScrobbleCheck(position: position.isFinite ? max(0, position) : 0)
        } else {
            cancelPendingScrobbleCheck()
        }
    }

    private func notifyState(_ state: ServiceState, metadata: SongMetadata?) {
        let wasScrobbled = scrobbled
        DispatchQueue.main.async { [weak self] in
            self?.delegate?.serviceStateChanged(state, metadata, wasScrobbled)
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
                let song = metadata
                DispatchQueue.main.async { [weak self] in self?.delegate?.serviceScrobbleTime(song, start) }
            }
            return
        }

        let delayMs = Int((scrobbleTime - position) * 1000)
        log.debug("Scheduling scrobble check in \(delayMs)ms")

        let work = DispatchWorkItem { [weak self] in
            self?.readSnapshot()
        }
        pendingScrobbleWorkItem = work
        scriptQueue.asyncAfter(
            deadline: .now() + .milliseconds(delayMs),
            execute: work
        )
    }
}
