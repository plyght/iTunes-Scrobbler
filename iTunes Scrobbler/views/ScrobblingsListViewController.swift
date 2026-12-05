//
//  ScrobblingsListViewController.swift
//  iTunes Scrobbler
//
//  Created by Melchor Garau Madrigal on 10/1/18.
//  Copyright © 2018 Melchor Garau Madrigal. All rights reserved.
//

import Cocoa

class ScrobblingsListViewController: NSViewController, NSTableViewDelegate, NSTableViewDataSource {

    @IBOutlet weak var titleLabel: NSTextField!
    @IBOutlet weak var table: NSTableView!

    public static let deletedScrobbling = NSNotification.Name(rawValue: "me.melchor9000.iTunes-Scrobbler.ScrobblingsListViewController.deletedScrobbling")

    private var list: [NSManagedObject] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        loadData()

        titleLabel.stringValue = NSLocalizedString("CACHED_SCROBBLINGS", comment: "ScrobblingListView: Title")

        table.usesAutomaticRowHeights = true

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(ScrobblingsListViewController.addedScrobbling),
            name: AppDelegate.addedScrobbling,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(ScrobblingsListViewController.scrobbled),
            name: AppDelegate.sentScrobblings,
            object: nil
        )
    }

    override func viewWillDisappear() {
        NotificationCenter.default.removeObserver(
            self,
            name: AppDelegate.addedScrobbling,
            object: nil
        )
        NotificationCenter.default.removeObserver(
            self,
            name: AppDelegate.sentScrobblings,
            object: nil
        )
    }

    @IBAction func onMenuRemoveClicked(_ sender: Any) {
        remove(row: table.clickedRow)
    }

    @objc func addedScrobbling(_ notification: Notification) {
        loadData()
    }

    @objc func scrobbled(_ notification: Notification) {
        loadData()
    }

    private func loadData() {
        self.list = DBFacade.shared.getScrobbles() ?? []
        table.reloadData()
    }

    public func numberOfRows(in tableView: NSTableView) -> Int {
        return list.count
    }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let view = tableView.makeView(withIdentifier: NSUserInterfaceItemIdentifier(rawValue: "MainCell"), owner: self) as! ScrobblingListItemView
        let item = list[row]

        let track = item.value(forKey: "track") as? String ?? "Unknown track"
        let artist = item.value(forKey: "artist") as? String ?? "Unknown artist"
        view.trackAndArtistLabel.stringValue = "\(track) - \(artist)"
        if let album = item.value(forKey: "album") as? String {
            view.albumLabel.stringValue = album
        } else {
            view.albumLabel.stringValue = ""
        }

        let date = item.value(forKey: "timestamp") as? Date
        view.whenLabel.stringValue = date.map {
            DateFormatter.localizedString(from: $0, dateStyle: .short, timeStyle: .short)
        } ?? ""

        return view
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        return true
    }

    func tableView(_ tableView: NSTableView, rowActionsForRow row: Int, edge: NSTableView.RowActionEdge) -> [NSTableViewRowAction] {
        return [ NSTableViewRowAction(style: .destructive, title: "Remove", handler: { (action, row) in
            self.remove(row: row)
        }) ]
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        return 54
    }

    private func remove(row: Int) {
        guard list.indices.contains(row) else { return }
        do {
            try DBFacade.shared.removeScrobbles([list[row]])
            list.remove(at: row)
            table.removeRows(at: IndexSet(integer: row), withAnimation: .effectFade)
            NotificationCenter.default.post(name: ScrobblingsListViewController.deletedScrobbling, object: nil)
        } catch {
            NSApp.presentError(error)
        }
    }

}

class ScrobblingListItemView: NSTableCellView {

    @IBOutlet weak var trackAndArtistLabel: NSTextField!
    @IBOutlet weak var albumLabel: NSTextField!
    @IBOutlet weak var whenLabel: NSTextField!

}
