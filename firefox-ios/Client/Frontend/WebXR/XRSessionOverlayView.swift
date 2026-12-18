// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import UIKit

/// Covers the browser while an XR session runs: the camera view, the page's web view on top of it, a close button
/// and a status line for tracking problems. A swipe in from the left edge also ends the session.
final class XRSessionOverlayView: UIView {
    /// How far a swipe from the left edge must travel to end the session.
    static let edgeSwipeDistance: CGFloat = 80

    var onClose: (() -> Void)?
    /// Long press on the close button; a developer control until the WebXR settings exist.
    var onCloseLongPress: (() -> Void)?
    /// Called when the overlay changes size after its first layout, for example on rotation.
    var onResize: ((CGSize) -> Void)?

    /// Hidden when the page draws its own exit control; the edge swipe still works.
    var showsCloseButton = true {
        didSet { closeButton.isHidden = !showsCloseButton }
    }

    var statusMessage: String? {
        didSet {
            statusLabel.text = statusMessage
            statusLabel.isHidden = statusMessage == nil
        }
    }

    private let cameraView: UIView
    private let closeButton = UIButton(type: .close)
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

        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.accessibilityLabel = XRStrings.close
        closeButton.addAction(UIAction { [weak self] _ in self?.onClose?() }, for: .primaryActionTriggered)
        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(closeButtonLongPressed(_:)))
        closeButton.addGestureRecognizer(longPress)
        addSubview(closeButton)
        addSubview(statusLabel)

        let edgeSwipe = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(edgeSwiped(_:)))
        edgeSwipe.edges = .left
        addGestureRecognizer(edgeSwipe)

        let guide = safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            closeButton.topAnchor.constraint(equalTo: guide.topAnchor, constant: 8),
            closeButton.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -16),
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
        if Self.isCompletedEdgeSwipe(translation: recognizer.translation(in: self)) { onClose?() }
    }

    static func isCompletedEdgeSwipe(translation: CGPoint) -> Bool {
        translation.x >= edgeSwipeDistance && abs(translation.y) < translation.x
    }

    /// VoiceOver's escape gesture ends the session, since the close button may be hidden.
    override func accessibilityPerformEscape() -> Bool {
        onClose?()
        return true
    }

    @objc
    private func closeButtonLongPressed(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began else { return }
        onCloseLongPress?()
    }

    /// Places the page between the camera view and the controls.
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
