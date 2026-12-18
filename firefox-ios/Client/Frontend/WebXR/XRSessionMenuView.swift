// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import UIKit

/// The session menu: a card of actions in the middle of the screen over a dimmed backdrop. Tapping the backdrop
/// closes it; choosing an action closes it and runs the action.
final class XRSessionMenuView: UIControl {
    private enum UX {
        static let width: CGFloat = 270
        static let cornerRadius: CGFloat = 14
        static let backdropAlpha: CGFloat = 0.3
    }

    var onDismiss: (() -> Void)?
    private(set) var buttons: [UIButton] = []

    private let card: UIVisualEffectView = .build { card in
        card.effect = UIBlurEffect(style: .systemMaterial)
        card.layer.cornerRadius = UX.cornerRadius
        card.layer.masksToBounds = true
    }
    private let stack: UIStackView = .build { stack in
        stack.axis = .vertical
        stack.spacing = 1 / UIScreen.main.scale
        stack.backgroundColor = .separator
    }

    init(items: [XRSessionMenuItem]) {
        super.init(frame: .zero)
        backgroundColor = UIColor.black.withAlphaComponent(UX.backdropAlpha)
        addTarget(self, action: #selector(backdropTapped), for: .touchUpInside)

        addSubview(card)
        card.contentView.addSubview(stack)
        stack.pinToSuperview()
        for item in items {
            let button = menuButton(for: item)
            buttons.append(button)
            stack.addArrangedSubview(button)
        }
        card.accessibilityViewIsModal = true

        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: centerXAnchor),
            card.centerYAnchor.constraint(equalTo: centerYAnchor),
            card.widthAnchor.constraint(equalToConstant: UX.width)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func menuButton(for item: XRSessionMenuItem) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.title = item.title
        configuration.buttonSize = .large
        configuration.baseForegroundColor = item.style == .destructive ? .systemRed : .label
        configuration.background.backgroundColor = .secondarySystemBackground.withAlphaComponent(0.6)
        configuration.background.cornerRadius = 0
        let action = item.action
        return UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in
            self?.dismiss()
            action()
        })
    }

    @objc
    private func backdropTapped() {
        dismiss()
    }

    /// VoiceOver's escape gesture closes the menu.
    override func accessibilityPerformEscape() -> Bool {
        dismiss()
        return true
    }

    func dismiss() {
        guard superview != nil else { return }
        removeFromSuperview()
        onDismiss?()
    }
}
