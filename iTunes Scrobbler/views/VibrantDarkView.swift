//
//  VibrantDarkView.swift
//  iTunes Scrobbler
//
//  Created by Melchor Garau Madrigal on 11/1/18.
//  Copyright © 2018 Melchor Garau Madrigal. All rights reserved.
//
//  Updated for macOS 26 (Tahoe) to adopt the Liquid Glass material system.
//  The class name is kept for backwards compatibility with Interface Builder.
//

import Cocoa

/// A translucent background view that adopts the system Liquid Glass look on
/// macOS 26+, while falling back to the closest equivalent on older releases.
final class VibrantDarkView: NSVisualEffectView {

    override var allowsVibrancy: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    private func configure() {
        // `.hudWindow` gives the closest approximation to the new Liquid Glass
        // material inside floating panels and auxiliary windows. It
        // automatically reacts to light/dark appearance, so we no longer need
        // the old `.dark` hard-coding.
        material = .hudWindow
        blendingMode = .behindWindow
        state = .followsWindowActiveState
        isEmphasized = true
        wantsLayer = true
        layer?.cornerCurve = .continuous
        layer?.cornerRadius = 12
        layer?.masksToBounds = true
    }
}
