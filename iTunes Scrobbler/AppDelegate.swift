//
//  AppDelegate.swift
//  iTunes Scrobbler
//
//  Created by Melchor Garau Madrigal on 7/1/18.
//  Copyright © 2018 Melchor Garau Madrigal. All rights reserved.
//

import Cocoa

@main
final class AppDelegate: NSObject, NSApplicationDelegate, ServiceDelegate, NSWindowDelegate {

    internal static let addedScrobbling = NSNotification.Name(rawValue: "me.melchor9000.iTunes-Scrobbler.AppDelegate.addedScrobbling")
    internal static let sentScrobblings = NSNotification.Name(rawValue: "me.melchor9000.iTunes-Scrobbler.AppDelegate.sentScrobblings")

    internal var service: Service
    internal let menu = MenuController()
    private var account: ListenBrainzAccount?
    private let listenBrainz = ListenBrainz()
    internal let storyboard: NSStoryboard
    internal let updater: GithubUpdater?
    internal var aboutWindow: NSWindowController?
    internal var scrobblingsWindow: NSWindowController?

    private let log = Logger(category: "AppDelegate")

    override init() {
        self.storyboard = NSStoryboard(name: "Main", bundle: nil)
        self.updater = GithubUpdater()

        // Deployment target is macOS 26 – `Music.app` is the only
        // supported player, so skip the legacy iTunes branch entirely.
        self.service = MusicService()

        super.init()
        self.service.delegate = self
    }

    func applicationDidFinishLaunching(_ aNotification: Notification) {
        NSSetUncaughtExceptionHandler() { e in
            let log = Logger(category: "UncaughtExceptionHandler")
            log.fatal("Uncaught exception occurred :(")
            log.fatal("Name: \(e.name)")
            log.fatal("Reason: \(e.reason ?? "N/A")")
            log.fatal("User Info: \(e.userInfo ?? ["Nothing": "At All"])")
            log.fatal("Stack:")
            zip(e.callStackSymbols, e.callStackReturnAddresses).forEach() { log.fatal(" - [\($0.1)] \($0.0)") }
        }

        menu.setLoggedOutState()
        do {
            account = try ListenBrainzAccount.load()
            if let account {
                menu.setLoggedInState(account.username)
                scrobbleNow()
            }
        } catch {
            menu.updateDeliveryStatus("Could not read the ListenBrainz token from Keychain")
        }
        updateScrobbleCacheCount()

        service.start()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(AppDelegate.deletedRowInTable),
            name: ScrobblingsListViewController.deletedScrobbling,
            object: nil
        )

        let launcherAppId = "me.melchor9000.iTunes-Scrobbler-Launcher"
        let runningApps = NSWorkspace.shared.runningApplications
        let isRunning = !runningApps.filter { $0.bundleIdentifier == launcherAppId }.isEmpty
        if isRunning {
            DistributedNotificationCenter.default().post(
                name: Notification.Name(rawValue: "me.melchor9000.iTunes-Scrobbler.killLauncher"),
                object: Bundle.main.bundleIdentifier!
            )
        }

        if updater != nil {
            menu.autoUpdate = DBFacade.shared.autoUpdate
            if menu.autoUpdate! {
                updater!.start()
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        menu.showIfNeeded()
        return true
    }

    func applicationWillTerminate(_ aNotification: Notification) {
        if let updater = updater {
            updater.stop()
            updater.applyUpdate()
        }
    }

    @objc func deletedRowInTable(_ notification: NSNotification) {
        updateScrobbleCacheCount()
    }

    internal func openAboutWindow() {
        if aboutWindow == nil {
            aboutWindow = self.storyboard.instantiateController(withIdentifier: "about") as? NSWindowController
            aboutWindow!.showWindow(self)
            aboutWindow!.window!.delegate = self
            log.debug("Opened 'About' window")
        }
    }

    internal func openScrobblingsCacheWindow() {
        if scrobblingsWindow == nil {
            scrobblingsWindow = self.storyboard.instantiateController(withIdentifier: "scrobbleList") as? NSWindowController
            scrobblingsWindow!.showWindow(self)
            scrobblingsWindow!.window!.delegate = self
            log.debug("Opened 'Scrobbling Cache' window")
        }
    }

    internal func permissionCheckFailed(_ service: Service, _ what: ServicePermissionStatus) {
        let name = service.name
        let title = NSString(format: NSLocalizedString("REQUEST_PERMISSION_TITLE", comment: "Request permission: Title") as NSString, name) as String
        switch what {
        case .Denied:
            let alert = NSAlert()
            alert.informativeText = NSString(format: NSLocalizedString("REQUEST_PERMISSION_DENIED", comment: "Request permission: Permission denied") as NSString, name, name) as String
            alert.messageText = title
            alert.alertStyle = .critical
            alert.addButton(withTitle: NSLocalizedString("IS_ALLOWED", comment: "Request permission: Is allowed button")) //1000
            alert.addButton(withTitle: NSLocalizedString("QUIT", comment: "Request permission: Quit app button"))         //1001
            let res = alert.runModal()

            if res.rawValue == 1001 {
                exit(1)
            } else if res.rawValue == 1000 {
                // https://stackoverflow.com/questions/29847611/restarting-osx-app-programmatically
                let url = URL(fileURLWithPath: Bundle.main.resourcePath!)
                let path = url.deletingLastPathComponent().deletingLastPathComponent().absoluteString
                let task = Process()
                task.launchPath = "/usr/bin/open"
                task.arguments = [ path ]
                task.launch()
                exit(0)
            }

        default: break
        }
    }

    // MARK: - Window delegate

    func windowWillClose(_ notification: Notification) {
        if let who = notification.object as? NSWindow {
            if scrobblingsWindow != nil && who == scrobblingsWindow!.window! {
                scrobblingsWindow = nil
                log.debug("Closed 'Scrobbling Cache' window")
            } else if aboutWindow != nil && who == aboutWindow!.window! {
                aboutWindow = nil
                log.debug("Closed 'About' window")
            }
        }
    }

    // MARK: - Service Delegate

    private var currentPlayback: SongMetadata?

    func serviceStateChanged(_ state: ServiceState, _ metadata: SongMetadata?, _ scrobbled: Bool) {
        switch state {
        case .inactive:
            menu.setInactiveState()
            setCurrentPlayback(nil)
        case .playing:
            if let metadata { menu.setSongState(metadata, scrobbled: scrobbled) }
            setCurrentPlayback(metadata)
        case .paused:
            if let metadata { menu.setSongState(metadata, scrobbled: scrobbled, paused: true) }
            setCurrentPlayback(nil)
        }
    }

    func serviceSongChanged(_ metadata: SongMetadata) {
        menu.setSongState(metadata, scrobbled: false)
        setCurrentPlayback(metadata)
    }

    private func setCurrentPlayback(_ metadata: SongMetadata?) {
        if let metadata, let currentPlayback, metadata == currentPlayback { return }
        if metadata == nil && currentPlayback == nil { return }
        currentPlayback = metadata
        if account != nil && (DBFacade.shared.sendScrobbles || didPublishPlayback) {
            playbackNeedsUpdate = true
            deliver()
        }
    }

    func serviceScrobbleTime(_ metadata: SongMetadata, _ time: Date) {
        menu.setSongState(metadata, scrobbled: true)

        //Save always the scrobblings, just in case
        if metadata.canBeScrobbled {
            if let lastScrobbling = DBFacade.shared.getLastScrobble() {
                let m2 = SongMetadata(managedObject: lastScrobbling)
                let tm2 = lastScrobbling.value(forKey: "timestamp") as! Date
                let diff = time.timeIntervalSinceReferenceDate - tm2.timeIntervalSinceReferenceDate
                if m2 == metadata && diff < metadata.duration! {
                    log.warning("Same song scrobbling in less than duration time, not doing it")
                    return
                }
            } else {
                let last = DBFacade.shared.lastScrobble
                let diff = time.timeIntervalSince1970 - last.0.timeIntervalSince1970
                if metadata.hash == last.1 && diff < metadata.duration! {
                    log.warning("Same song scrobbling in less than duration time 2, not doing it")
                    return
                }
            }

            do {
                try DBFacade.shared.saveScrobble(metadata, time: time)
                NotificationCenter.default.post(name: AppDelegate.addedScrobbling, object: nil)
                DBFacade.shared.lastScrobble = (time, metadata.hash)
                scrobbleNow()
            } catch let error as NSError {
                log.error("Could not save scrobbling in cache \(error), \(error.userInfo)")
                NSApplication.shared.presentError(error)
            }
            updateScrobbleCacheCount()
        } else {
            log.info("The song '\(metadata.artistName ?? "unknown") - \(metadata.trackTitle ?? "unknown")' with duration \(metadata.duration ?? -1) cannot be scrobbled")
        }
    }

    private var queueRequested = false
    private var manualFlush = false
    private var includeHeldListens = false
    private var playbackNeedsUpdate = false
    private var didPublishPlayback = false
    private var deliveryBusy = false
    private var pausedForAuthentication = false
    private var deliveryBlocked = false
    private var deliveryTimer: DispatchWorkItem?
    private var nextRequestTime = DispatchTime.now()
    private var failures = 0

    func connectListenBrainz(token: String, completion: @escaping (Result<String, Error>) -> Void) {
        listenBrainz.validate(token: token) { result in
            let result = result.flatMap { username -> Result<String, Error> in
                do {
                    let account = ListenBrainzAccount(username: username, token: token)
                    try account.save()
                    self.account = account
                    self.pausedForAuthentication = false
                    self.deliveryBlocked = false
                    self.failures = 0
                    self.menu.setLoggedInState(username)
                    self.menu.updateDeliveryStatus(nil)
                    self.nextRequestTime = max(self.nextRequestTime, .now() + .seconds(1))
                    self.sendingPreferenceChanged()
                    return .success(username)
                } catch {
                    return .failure(error)
                }
            }
            completion(result)
        }
    }

    func disconnectListenBrainz() {
        do {
            try ListenBrainzAccount.remove()
            account = nil
            pausedForAuthentication = false
            deliveryBlocked = false
            playbackNeedsUpdate = false
            didPublishPlayback = false
            queueRequested = false
            manualFlush = false
            includeHeldListens = false
            deliveryTimer?.cancel()
            deliveryTimer = nil
            menu.setLoggedOutState()
            menu.updateDeliveryStatus(nil)
        } catch {
            NSApp.presentError(error)
        }
    }

    func sendingPreferenceChanged() {
        guard account != nil else { return }
        let sending = DBFacade.shared.sendScrobbles
        if sending {
            playbackNeedsUpdate = currentPlayback != nil
            queueRequested = true
        } else {
            playbackNeedsUpdate = true
        }
        deliver()
    }

    func scrobbleNow(_ force: Bool = false) {
        guard let account, !pausedForAuthentication, force || DBFacade.shared.sendScrobbles else { return }
        if force {
            do {
                let held = try DBFacade.shared.countHeldListens()
                if held > 0 && !includeHeldListens {
                    let alert = NSAlert()
                    alert.messageText = "Send plays saved before the ListenBrainz switch?"
                    alert.informativeText = "There are \(held) older plays. Sending them will add them to the public ListenBrainz profile for \(account.username)."
                    alert.addButton(withTitle: "Send New Plays Only")
                    alert.addButton(withTitle: "Include Older Plays")
                    alert.addButton(withTitle: "Cancel")
                    let choice = alert.runModal()
                    if choice == .alertThirdButtonReturn { return }
                    guard self.account?.token == account.token else { return }
                    includeHeldListens = choice == .alertSecondButtonReturn
                }
                manualFlush = true
                deliveryBlocked = false
            } catch {
                NSApp.presentError(error)
                return
            }
        }
        queueRequested = true
        deliver()
    }

    func retryListenBrainz() {
        guard account != nil, !pausedForAuthentication else { return }
        deliveryBlocked = false
        menu.updateDeliveryStatus(nil)
        sendingPreferenceChanged()
    }

    private func deliver() {
        guard let account, !pausedForAuthentication, !deliveryBlocked, !deliveryBusy, deliveryTimer == nil else { return }
        let sendsAutomatically = DBFacade.shared.sendScrobbles
        let canSendQueue = queueRequested && (sendsAutomatically || manualFlush)
        let playback = sendsAutomatically ? currentPlayback : nil

        if playbackNeedsUpdate && playback == nil && !didPublishPlayback {
            playbackNeedsUpdate = false
        }
        guard playbackNeedsUpdate || canSendQueue else { return }

        if nextRequestTime > .now() {
            let timer = DispatchWorkItem { [weak self] in
                self?.deliveryTimer = nil
                self?.deliver()
            }
            deliveryTimer = timer
            DispatchQueue.main.asyncAfter(deadline: nextRequestTime, execute: timer)
            return
        }

        if playbackNeedsUpdate {
            playbackNeedsUpdate = false
            beginRequest()
            let completed: (Result<Void, Error>) -> Void = { result in
                if self.account?.token == account.token {
                    switch result {
                    case .success:
                        self.didPublishPlayback = playback != nil
                    case .failure(let error):
                        if self.isTransient(error) || self.isSubmissionRestricted(error) {
                            self.playbackNeedsUpdate = true
                        }
                    }
                }
                self.finishRequest(result, token: account.token)
            }
            if let playback {
                listenBrainz.playingNow(playback, token: account.token, completion: completed)
            } else {
                listenBrainz.clearPlayingNow(token: account.token, completion: completed)
            }
        } else {
            deliverQueuedListens(to: account)
        }
    }

    //TODO Do something about unscrobbled songs
    private func deliverQueuedListens(to account: ListenBrainzAccount) {
        do {
            let rows = try DBFacade.shared.getListensForDelivery(
                includeHeld: includeHeldListens, limit: ListenBrainz.maxBatchSize / 2)
            let batch = rows.compactMap { row -> (NSManagedObject, ListenBrainz.Listen)? in
                guard let timestamp = row.value(forKey: "timestamp") as? Date,
                      let listen = ListenBrainz.Listen(SongMetadata(managedObject: row), at: timestamp) else { return nil }
                return (row, listen)
            }
            guard !batch.isEmpty else {
                resetFlush()
                if !rows.isEmpty { menu.updateDeliveryStatus("Some saved listens could not be sent") }
                return
            }

            beginRequest()
            listenBrainz.submit(batch.map { $0.1 }, token: account.token) { result in
                switch result {
                case .success:
                    do {
                        try DBFacade.shared.removeScrobbles(batch.map { $0.0 })
                        self.log.info("Sent \(batch.count) listens to ListenBrainz")
                        NotificationCenter.default.post(name: AppDelegate.sentScrobblings, object: nil)
                        self.updateScrobbleCacheCount()
                    } catch {
                        self.resetFlush()
                        self.deliveryBusy = false
                        self.menu.updateDeliveryStatus("Listens sent, but the local queue could not be updated")
                        self.log.error("Could not update the listen queue: \(error.localizedDescription)")
                        return
                    }
                case .failure(let error):
                    if self.account?.token == account.token && !self.isTransient(error) &&
                        !self.isSubmissionRestricted(error) {
                        self.resetFlush()
                    }
                }
                self.finishRequest(result, token: account.token)
            }
        } catch {
            resetFlush()
            menu.updateDeliveryStatus("Could not read the saved listens")
        }
    }

    private func resetFlush() {
        queueRequested = false
        manualFlush = false
        includeHeldListens = false
    }

    private func beginRequest() {
        deliveryBusy = true
        nextRequestTime = .now() + .seconds(1)
    }

    private func finishRequest(_ result: Result<Void, Error>, token: String) {
        deliveryBusy = false
        if account?.token == token {
            switch result {
            case .success:
                failures = 0
                menu.updateDeliveryStatus(nil)
            case .failure(let error):
                let http = error as? ListenBrainz.HTTPError
                if http?.reason == .invalidToken {
                    pausedForAuthentication = true
                    includeHeldListens = false
                    manualFlush = false
                    menu.setLoggedOutState()
                    menu.updateDeliveryStatus("Reconnect ListenBrainz to resume sending")
                } else if isSubmissionRestricted(error) {
                    deliveryBlocked = true
                    let status: String
                    switch http?.reason {
                    case .unverifiedEmail: status = "Verify your MetaBrainz email to resume sending"
                    case .pausedAccount: status = "ListenBrainz has paused this account"
                    default: status = "ListenBrainz refused the upload. Your listens are saved"
                    }
                    menu.updateDeliveryStatus(status, canRetry: true,
                                              needsVerifiedEmail: http?.reason == .unverifiedEmail)
                } else if isTransient(error) {
                    failures = min(failures + 1, 7)
                    let seconds = max(http?.retryAfter ?? 0, min(300, pow(2, Double(failures))))
                    nextRequestTime = .now() + min(seconds, 86_400)
                    menu.updateDeliveryStatus("Could not reach ListenBrainz. Retrying automatically")
                } else {
                    menu.updateDeliveryStatus("ListenBrainz rejected a request. Saved listens stay on this Mac")
                }
                let status = http.map { "HTTP \($0.statusCode): " } ?? ""
                log.warning("ListenBrainz request failed: \(status)\(error.localizedDescription)")
            }
        }
        deliver()
    }

    private func isSubmissionRestricted(_ error: Error) -> Bool {
        guard let http = error as? ListenBrainz.HTTPError, http.reason != .invalidToken else { return false }
        return http.statusCode == 401 || http.statusCode == 403
    }

    private func isTransient(_ error: Error) -> Bool {
        if error is URLError { return true }
        guard let http = error as? ListenBrainz.HTTPError else { return false }
        return http.statusCode == 429 || http.statusCode >= 500
    }

    private func updateScrobbleCacheCount() {
        if let count = DBFacade.shared.getScrobblesCount() {
            menu.updateScrobbleCacheCount(count)
        }
    }

    // MARK: - Core Data stack

    lazy var persistentContainer: NSPersistentContainer = {
        /*
         The persistent container for the application. This implementation
         creates and returns a container, having loaded the store for the
         application to it. This property is optional since there are legitimate
         error conditions that could cause the creation of the store to fail.
        */
        let container = NSPersistentContainer(name: "iTunes_Scrobbler")
        container.loadPersistentStores(completionHandler: { (storeDescription, error) in
            if let error = error {
                // Replace this implementation with code to handle the error appropriately.
                // fatalError() causes the application to generate a crash log and terminate. You should not use this function in a shipping application, although it may be useful during development.
                 
                /*
                 Typical reasons for an error here include:
                 * The parent directory does not exist, cannot be created, or disallows writing.
                 * The persistent store is not accessible, due to permissions or data protection when the device is locked.
                 * The device is out of space.
                 * The store could not be migrated to the current model version.
                 Check the error message to determine what the actual problem was.
                 */
                fatalError("Unresolved error \(error)")
            }
        })
        return container
    }()

    // MARK: - Core Data Saving and Undo support

    @IBAction func saveAction(_ sender: AnyObject?) {
        // Performs the save action for the application, which is to send the save: message to the application's managed object context. Any encountered errors are presented to the user.
        let context = persistentContainer.viewContext

        if !context.commitEditing() {
            log.error("\(NSStringFromClass(type(of: self))) unable to commit editing before saving")
        }
        if context.hasChanges {
            do {
                try context.save()
            } catch {
                // Customize this code block to include application-specific recovery steps.
                let nserror = error as NSError
                NSApplication.shared.presentError(nserror)
            }
        }
    }

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        // Returns the NSUndoManager for the application. In this case, the manager returned is that of the managed object context for the application.
        return persistentContainer.viewContext.undoManager
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Save changes in the application's managed object context before the application terminates.
        let context = persistentContainer.viewContext
        
        if !context.commitEditing() {
            log.error("\(NSStringFromClass(type(of: self))) unable to commit editing to terminate")
            return .terminateCancel
        }
        
        if !context.hasChanges {
            return .terminateNow
        }
        
        do {
            try context.save()
        } catch {
            let nserror = error as NSError

            // Customize this code block to include application-specific recovery steps.
            let result = sender.presentError(nserror)
            if (result) {
                return .terminateCancel
            }
            
            let question = NSLocalizedString("Could not save changes while quitting. Quit anyway?", comment: "Quit without saves error question message")
            let info = NSLocalizedString("Quitting now will lose any changes you have made since the last successful save", comment: "Quit without saves error question info");
            let quitButton = NSLocalizedString("Quit anyway", comment: "Quit anyway button title")
            let cancelButton = NSLocalizedString("Cancel", comment: "Cancel button title")
            let alert = NSAlert()
            alert.messageText = question
            alert.informativeText = info
            alert.addButton(withTitle: quitButton)
            alert.addButton(withTitle: cancelButton)
            
            let answer = alert.runModal()
            if answer == .alertSecondButtonReturn {
                return .terminateCancel
            }
        }
        // If we got here, it is time to quit.
        return .terminateNow
    }

}

