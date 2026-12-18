// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import UIKit

/// Covers the browser while an XR session runs: the camera view, the page's web view on top of it, and a status line
/// for tracking problems. A swipe in from the left edge opens the session menu.
final class XRSessionOverlayView: UIView {
    /// How far a swipe from the left edge must travel to open the session menu.
    static let edgeSwipeDistance: CGFloat = 80

    /// VoiceOver's escape gesture, which ends the session.
    var onClose: (() -> Void)?
    /// A swipe in from the left edge, which opens the session menu.
    var onMenuRequest: (() -> Void)?
    /// Called when the overlay changes size after its first layout, for example on rotation.
    var onResize: ((CGSize) -> Void)?

    var statusMessage: String? {
        didSet {
            statusLabel.text = statusMessage
            statusLabel.isHidden = statusMessage == nil
        }
    }

    private let cameraView: UIView
    private let statusLabel: UILabel = .build { label in
        label.font = .preferredFont(forTextStyle: .footnote)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .white
        label.backgroundColor = UIColor.black.withAlphaComponent(0.6)
        label.textAlignment = .center
        label.numberOfLines = 0
        label.layer.cornerRadius = 8
        label.layer.masksToBounds = true
        label.isHidden = true
    }
    private var laidOutSize: CGSize?

    init(cameraView: UIView) {
        self.cameraView = cameraView
        super.init(frame: .zero)
        backgroundColor = .black
        addSubview(cameraView)
        cameraView.pinToSuperview()

        addSubview(statusLabel)

        let edgeSwipe = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(edgeSwiped(_:)))
        edgeSwipe.edges = .left
        addGestureRecognizer(edgeSwipe)

        let guide = safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            statusLabel.leadingAnchor.constraint(greaterThanOrEqualTo: guide.leadingAnchor, constant: 16),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: guide.trailingAnchor, constant: -16),
            statusLabel.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            statusLabel.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -16)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc
    private func edgeSwiped(_ recognizer: UIScreenEdgePanGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        if Self.isCompletedEdgeSwipe(translation: recognizer.translation(in: self)) { onMenuRequest?() }
    }

    static func isCompletedEdgeSwipe(translation: CGPoint) -> Bool {
        translation.x >= edgeSwipeDistance && abs(translation.y) < translation.x
    }

    /// VoiceOver's escape gesture also ends the session.
    override func accessibilityPerformEscape() -> Bool {
        onClose?()
        return true
    }

    private(set) var menu: XRSessionMenuView?

    /// Shows the session menu over everything else, unless it is already showing.
    func showMenu(_ items: [XRSessionMenuItem]) {
        guard menu == nil else { return }
        let menu = XRSessionMenuView(items: items)
        menu.translatesAutoresizingMaskIntoConstraints = false
        menu.onDismiss = { [weak self] in self?.menu = nil }
        addSubview(menu)
        menu.pinToSuperview()
        self.menu = menu
        UIAccessibility.post(notification: .screenChanged, argument: menu.buttons.first)
    }

    /// Places the page between the camera view and the status line.
    func embed(_ webView: UIView) {
        insertSubview(webView, aboveSubview: cameraView)
        webView.pinToSuperview()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        defer { laidOutSize = bounds.size }
        guard let laidOutSize, laidOutSize != bounds.size else { return }
        onResize?(bounds.size)
    }
}
