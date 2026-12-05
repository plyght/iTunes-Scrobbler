//
//  MenuController.swift
//  iTunes Scrobbler
//
//  Created by Melchor Garau Madrigal on 7/1/18.
//  Copyright © 2018 Melchor Garau Madrigal. All rights reserved.
//

import Cocoa
import ServiceManagement

fileprivate class MenuItemBuilder {
    private let item: NSMenuItem

    init(_ menu: NSMenu, _ key: String, fallback: String = "", comment: String) {
        self.item = menu.addItem(
            withTitle: NSLocalizedString(key, value: fallback, comment: comment),
            action: nil,
            keyEquivalent: ""
        )
    }

    @discardableResult
    func setTag(_ tag: Int) -> MenuItemBuilder {
        item.tag = tag
        return self
    }

    @discardableResult
    func setAction(_ selector: Selector, target: AnyObject) -> MenuItemBuilder {
        item.action = selector
        item.target = target
        return self
    }

    @discardableResult
    func setTooltip(_ title: String) -> MenuItemBuilder {
        item.toolTip = title
        return self
    }
}

class MenuController: NSObject, NSMenuItemValidation {

    private let statusBarInactiveIcon = "StatusBarInactiveTemplate"
    private let statusBarActiveNotScrobbledIcon = "StatusBarActiveNotScrobbledTemplate"
    private let statusBarActiveScrobbledIcon = "StatusBarActiveScrobbledTemplate"
    private let inactiveTag = 1
    private let scrobbledTag = 2
    private let loggedInTag = 3
    private let cacheTag = 4
    private let connectTag = 5
    private let disconnectTag = 6
    private let sendQueueTag = 7
    private let viewQueueTag = 8
    private let sendingPreferenceTag = 9
    private let deliveryStatusTag = 10
    private let retryDeliveryTag = 11
    private let verifyEmailTag = 12

    private var statusItem: NSStatusItem?
    private var cachedScrobblings: Int = 0
    private var username: String?
    private let log = Logger(category: "MenuController")

    internal var loggedIn = false
    private var loggingIn = false {
        didSet { updateAccountItems() }
    }
    internal var mustScrobble = true
    internal var openAtLogin = false
    internal var autoUpdate: Bool? = nil

    override init() {
        super.init()
        createMenu()
    }

    private func createMenu() {
        let statusMenu = NSMenu(title: "iTunes Scrobbler")
        MenuItemBuilder(statusMenu, "STATE_INACTIVE", comment: "Menu: Status when iTunes is closed or stopped")
            .setTag(inactiveTag)
        MenuItemBuilder(statusMenu, "SCROBBLED", comment: "Menu: When the song is scrobbled, this text is visible")
            .setTag(scrobbledTag)
        statusMenu.addItem(NSMenuItem.separator())

        MenuItemBuilder(statusMenu, "LOGGED_IN", comment: "Menu: When logged in")
            .setTag(loggedInTag)
            .setAction(#selector(MenuController.openUserProfile), target: self)
            .setTooltip(NSLocalizedString("Open your ListenBrainz profile", comment: ""))
        MenuItemBuilder(statusMenu, "LISTENBRAINZ_CONNECT", fallback: "Connect ListenBrainz…", comment: "")
            .setTag(connectTag)
            .setAction(#selector(MenuController.logIn), target: self)
        MenuItemBuilder(statusMenu, "LISTENBRAINZ_DISCONNECT", fallback: "Disconnect ListenBrainz", comment: "")
            .setTag(disconnectTag)
            .setAction(#selector(MenuController.logOut), target: self)
        statusMenu.addItem(NSMenuItem.separator())

        MenuItemBuilder(statusMenu, "IN_CACHE", comment: "Menu: Scrobblings to be scrobbled")
            .setTag(cacheTag)
        MenuItemBuilder(statusMenu, "", comment: "")
            .setTag(deliveryStatusTag)
        MenuItemBuilder(statusMenu, "LISTENBRAINZ_VERIFY_EMAIL", fallback: "Open MetaBrainz Profile", comment: "")
            .setTag(verifyEmailTag)
            .setAction(#selector(MenuController.openMetaBrainzProfile), target: self)
        MenuItemBuilder(statusMenu, "LISTENBRAINZ_RETRY", fallback: "Retry ListenBrainz", comment: "")
            .setTag(retryDeliveryTag)
            .setAction(#selector(MenuController.retryListenBrainz), target: self)
        MenuItemBuilder(statusMenu, "LISTENBRAINZ_SEND_QUEUE", fallback: "Send Queued Listens…", comment: "")
            .setTag(sendQueueTag)
            .setAction(#selector(MenuController.scrobbleNow), target: self)
        MenuItemBuilder(statusMenu, "SEE_SCROBBLINGS", comment: "Menu: Show cached scrobblings")
            .setTag(viewQueueTag)
            .setAction(#selector(MenuController.showCachedScrobblings), target: self)
        statusMenu.addItem(NSMenuItem.separator())

        MenuItemBuilder(statusMenu, "SEND_SCROBBLE_STATUS", comment: "Menu: Enables/Disables scrobblings sending (toggle)")
            .setTag(sendingPreferenceTag)
            .setAction(#selector(MenuController.changeSendScrobbleStatus), target: self)
        MenuItemBuilder(statusMenu, "RUN_AT_LOGIN", comment: "Menu: Run at login toggle")
            .setAction(#selector(MenuController.changeRunAtLogin), target: self)
        MenuItemBuilder(statusMenu, "AUTO_UPDATE", comment: "Menu: Auto update toggle")
            .setAction(#selector(MenuController.changeAutoUpdate), target: self)
        statusMenu.addItem(NSMenuItem.separator())

        MenuItemBuilder(statusMenu, "ABOUT", comment: "Menu: About window opener")
            .setAction(#selector(MenuController.openAboutWindow), target: self)
        MenuItemBuilder(statusMenu, "QUIT", comment: "Menu: Close the app")
            .setAction(#selector(MenuController.quit), target: self)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem!.button {
            button.image = NSImage(named: statusBarInactiveIcon)
            button.image?.isTemplate = true
            button.imageScaling = .scaleProportionallyDown
            button.setAccessibilityLabel("iTunes Scrobbler")
        }
        statusItem!.menu = statusMenu
        statusItem!.behavior = [.removalAllowed]

        statusItem!.menu!.item(withTag: scrobbledTag)!.isHidden = true
        updateDeliveryStatus(nil)
        updateScrobbleCacheCount(cachedScrobblings)

        DispatchQueue.main.async {
            self.mustScrobble = DBFacade.shared.sendScrobbles
            self.openAtLogin = DBFacade.shared.openAtLogin
        }
    }

    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(MenuController.changeRunAtLogin) {
            menuItem.state = openAtLogin ? .on : .off
        } else if menuItem.action == #selector(MenuController.logIn) {
            return !loggingIn
        } else if menuItem.action == #selector(MenuController.changeSendScrobbleStatus) {
            menuItem.state = mustScrobble ? .on : .off
        } else if menuItem.action == #selector(MenuController.changeAutoUpdate) {
            menuItem.isHidden = autoUpdate == nil
            menuItem.state = autoUpdate != nil && autoUpdate! ? .on : .off
        }
        return true
    }

    @objc func logIn() {
        guard !loggingIn, !loggedIn else { return }
        let app = NSApp.delegate! as! AppDelegate
        let alert = NSAlert()
        alert.messageText = NSLocalizedString("Connect ListenBrainz", comment: "")
        alert.informativeText = NSLocalizedString(
            "Copy the user token from your ListenBrainz settings and paste it below. Your submitted listening history is public.",
            comment: ""
        )
        alert.addButton(withTitle: NSLocalizedString("Connect", comment: ""))
        alert.addButton(withTitle: NSLocalizedString("Cancel", comment: ""))

        let tokenField = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        tokenField.placeholderString = NSLocalizedString("ListenBrainz user token", comment: "")
        tokenField.setAccessibilityLabel(tokenField.placeholderString)
        let settings = NSButton(
            title: NSLocalizedString("Open ListenBrainz Settings", comment: ""),
            target: self,
            action: #selector(openListenBrainzSettings)
        )
        let accessory = NSStackView(views: [tokenField, settings])
        accessory.orientation = .vertical
        accessory.alignment = .leading
        accessory.spacing = 8
        tokenField.widthAnchor.constraint(equalToConstant: 320).isActive = true
        accessory.frame.size = accessory.fittingSize
        alert.accessoryView = accessory
        alert.layout()
        alert.window.initialFirstResponder = tokenField
        NSApp.activate()

        while alert.runModal() == .alertFirstButtonReturn {
            let token = tokenField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty else {
                let alert = NSAlert()
                alert.messageText = NSLocalizedString("Paste your ListenBrainz user token", comment: "")
                alert.addButton(withTitle: NSLocalizedString("OK", comment: ""))
                alert.runModal()
                continue
            }
            tokenField.stringValue = ""
            loggingIn = true
            updateAccountItems()
            app.connectListenBrainz(token: token) { [weak self] result in
                guard let self else { return }
                self.loggingIn = false
                self.updateAccountItems()
                if case .failure(let error) = result {
                    let alert = NSAlert()
                    alert.messageText = NSLocalizedString("Couldn’t connect to ListenBrainz", comment: "")
                    alert.informativeText = error.localizedDescription
                    alert.alertStyle = .warning
                    alert.addButton(withTitle: NSLocalizedString("OK", comment: ""))
                    NSApp.activate()
                    alert.runModal()
                }
            }
            return
        }
    }

    @objc private func openListenBrainzSettings() {
        NSWorkspace.shared.open(URL(string: "https://listenbrainz.org/settings/")!)
    }

    @objc func logOut() {
        (NSApp.delegate! as! AppDelegate).disconnectListenBrainz()
    }

    @objc private func openMetaBrainzProfile() {
        NSWorkspace.shared.open(URL(string: "https://metabrainz.org/profile")!)
    }

    @objc private func retryListenBrainz() {
        (NSApp.delegate as? AppDelegate)?.retryListenBrainz()
    }

    @objc func scrobbleNow() {
        let app = NSApp.delegate! as! AppDelegate
        app.scrobbleNow(true)
        log.debug("User has pressed 'scrobble now' button")
    }

    @objc func showCachedScrobblings() {
        (NSApp.delegate! as! AppDelegate).openScrobblingsCacheWindow()
    }

    @objc func changeSendScrobbleStatus() {
        mustScrobble = !mustScrobble
        DBFacade.shared.sendScrobbles = mustScrobble
        (NSApp.delegate! as! AppDelegate).sendingPreferenceChanged()
        log.debug("User changed 'send scrobble' status to \(mustScrobble)")
    }

    @objc func changeRunAtLogin() {
        openAtLogin = !openAtLogin
        DBFacade.shared.openAtLogin = openAtLogin

        // macOS 13+ deprecated `SMLoginItemSetEnabled` in favour of
        // `SMAppService`. On macOS 26 the old API is gone, so use the
        // modern replacement and fall back only on older systems.
        if #available(macOS 13.0, *) {
            let service = SMAppService.loginItem(
                identifier: "me.melchor9000.iTunes-Scrobbler-Launcher"
            )
            do {
                if openAtLogin {
                    try service.register()
                } else {
                    try service.unregister()
                }
                log.debug("Changed open at login to \(openAtLogin) via SMAppService")
            } catch {
                log.error("Failed to toggle login item: \(error)")
            }
        } else {
            let ok = SMLoginItemSetEnabled(
                "me.melchor9000.iTunes-Scrobbler-Launcher" as CFString,
                openAtLogin
            )
            log.debug("Changed open at login to \(openAtLogin) " + (ok ? "successfully" : "unsuccessfully"))
        }
    }

    @objc func openAboutWindow() {
        (NSApp.delegate! as! AppDelegate).openAboutWindow()
    }

    @objc func quit() {
        log.warning("Quiting...")
        NSApplication.shared.terminate(self)
    }

    @objc func changeAutoUpdate() {
        autoUpdate! = !autoUpdate!
        DBFacade.shared.autoUpdate = autoUpdate!
        if autoUpdate! {
            log.debug("User changed auto update to on")
            (NSApp.delegate! as! AppDelegate).updater!.start()
        } else {
            log.debug("User changed auto update to off")
            (NSApp.delegate! as! AppDelegate).updater!.stop()
        }
    }

    @objc func openUserProfile() {
        if let username = self.username {
            let profile = URL(string: "https://listenbrainz.org/user/")!.appending(component: username)
            NSWorkspace.shared.open(profile)
            log.debug("User pressed in its username, profile page is opening...")
        }
    }

    internal func setSongState(_ metadata: SongMetadata, scrobbled: Bool, paused: Bool = false) {
        var text = metadata.trackTitle != nil ? metadata.trackTitle! : "?"
        if let artist = metadata.artistName {
            text += " - " + artist
        }

        let playbackState = paused
            ? NSLocalizedString("Paused", comment: "")
            : NSLocalizedString("Playing", comment: "")

        let iconName = metadata.canBeScrobbled
            ? (scrobbled ? statusBarActiveScrobbledIcon : statusBarActiveNotScrobbledIcon)
            : statusBarInactiveIcon
        let icon = NSImage(named: iconName)
        icon?.isTemplate = true
        statusItem?.button?.image = icon

        if let playbackItem = statusItem?.menu?.item(withTag: inactiveTag) {
            playbackItem.title = text
            playbackItem.toolTip = "\(playbackState): \(text)"
            playbackItem.image = NSImage(
                systemSymbolName: paused ? "pause.fill" : "play.fill",
                accessibilityDescription: playbackState
            )
            if #available(macOS 27.0, *) {
                playbackItem.preferredImageVisibility = .visible
            }
        }
        statusItem?.button?.toolTip = "\(playbackState): \(text)"
        statusItem?.button?.setAccessibilityLabel("iTunes Scrobbler, \(playbackState): \(text)")
        statusItem?.menu!.item(withTag: scrobbledTag)!.isHidden = !scrobbled
        log.debug("Changing song state to \"\(text)\" - Scrobbled? \(scrobbled)")
    }

    internal func setInactiveState() {
        if let playbackItem = statusItem?.menu?.item(withTag: inactiveTag) {
            playbackItem.title = NSLocalizedString("STATE_INACTIVE", comment: "Menu: iTunes is inactive")
            playbackItem.toolTip = nil
            playbackItem.image = nil
        }
        statusItem?.menu!.item(withTag: scrobbledTag)!.isHidden = true
        let icon = NSImage(named: statusBarInactiveIcon)
        icon?.isTemplate = true
        statusItem?.button?.image = icon
        statusItem?.button?.toolTip = nil
        statusItem?.button?.setAccessibilityLabel("iTunes Scrobbler")
        log.debug("Changing song state to inactive")
    }

    internal func setLoggedOutState() {
        username = nil
        loggedIn = false
        updateAccountItems()
    }

    internal func setLoggedInState(_ username: String) {
        self.username = username
        loggedIn = true
        statusItem?.menu!.item(withTag: loggedInTag)!.title = NSLocalizedString("LOGGED_IN", comment: "") + username
        updateAccountItems()
    }

    internal func showIfNeeded() {
        if statusItem == nil {
            createMenu()
        }
    }

    internal func updateScrobbleCacheCount(_ count: Int) {
        cachedScrobblings = count
        statusItem?.menu!.item(withTag: cacheTag)!.title = NSLocalizedString("IN_CACHE", comment: "Menu: Scrobblings to be scrobbled") + String(count)
        updateAccountItems()
        log.debug("Changing scrobble cache count to \(count)")
    }

    internal func updateDeliveryStatus(_ text: String?, canRetry: Bool = false, needsVerifiedEmail: Bool = false) {
        let item = statusItem?.menu?.item(withTag: deliveryStatusTag)
        item?.title = text ?? ""
        item?.isHidden = text == nil
        statusItem?.menu?.item(withTag: retryDeliveryTag)?.isHidden = !canRetry
        statusItem?.menu?.item(withTag: verifyEmailTag)?.isHidden = !needsVerifiedEmail
    }

    private func updateAccountItems() {
        guard let menu = statusItem?.menu else { return }
        menu.item(withTag: loggedInTag)?.isHidden = !loggedIn
        menu.item(withTag: connectTag)?.isHidden = loggedIn
        menu.item(withTag: connectTag)?.title = loggingIn
            ? NSLocalizedString("Connecting to ListenBrainz…", comment: "")
            : NSLocalizedString("LISTENBRAINZ_CONNECT", value: "Connect ListenBrainz…", comment: "")
        menu.item(withTag: disconnectTag)?.isHidden = !loggedIn
        menu.item(withTag: sendQueueTag)?.isHidden = !loggedIn || cachedScrobblings == 0
        menu.item(withTag: viewQueueTag)?.isHidden = cachedScrobblings == 0
        menu.item(withTag: sendingPreferenceTag)?.isHidden = !loggedIn
    }

}
