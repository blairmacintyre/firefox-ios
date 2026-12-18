// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import UIKit
import XRKit

/// Asks whether a site may start an AR session, listing what it would share, with a button for each level the
/// site asked for, a switch for room maps if it asked for them, and an option to remember the answer. Dismissing the
/// sheet refuses.
final class XRPermissionViewController: UIViewController {
    private enum UX {
        static let margin: CGFloat = 24
        static let spacing: CGFloat = 16
        static let rowSpacing: CGFloat = 12
        static let iconSize: CGFloat = 28
    }

    let request: XRSessionRequest
    let offersRemember: Bool
    private var completion: ((XRPermissionAnswer) -> Void)?

    private let scrollView: UIScrollView = .build()
    private let stack: UIStackView = .build { stack in
        stack.axis = .vertical
        stack.spacing = UX.spacing
        stack.alignment = .fill
    }
    private(set) lazy var rememberSwitch: UISwitch = .build { $0.isOn = true }
    private(set) lazy var worldMapSwitch: UISwitch = .build { $0.isOn = true }
    private(set) var choiceButtons: [UIButton] = []

    init(request: XRSessionRequest,
         offersRemember: Bool,
         completion: @escaping (XRPermissionAnswer) -> Void) {
        self.request = request
        self.offersRemember = offersRemember
        self.completion = completion
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .pageSheet
        if let sheet = sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        view.addSubview(scrollView)
        scrollView.addSubview(stack)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: UX.margin),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -UX.margin),
            stack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: UX.margin),
            stack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -UX.margin)
        ])
        buildContent()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        finish(with: .denied)
    }

    private func buildContent() {
        let title = label(XRStrings.promptTitle, style: .title2, weight: .bold)
        title.accessibilityTraits.insert(.header)
        stack.addArrangedSubview(title)
        stack.addArrangedSubview(label(String(format: XRStrings.promptSiteWants, request.origin), style: .body))

        let features: UIStackView = .build { $0.axis = .vertical; $0.spacing = UX.rowSpacing }
        for feature in XRPermissionPrompt.features(for: request.requested, wantsWorldMap: request.wantsWorldMap) {
            features.addArrangedSubview(featureRow(symbol: feature.symbol, text: feature.text))
        }
        stack.addArrangedSubview(features)

        if request.wantsWorldMap {
            stack.addArrangedSubview(switchRow(XRStrings.promptAllowWorldMap, worldMapSwitch))
        }
        if offersRemember {
            stack.addArrangedSubview(switchRow(XRStrings.promptRemember, rememberSwitch))
        }

        let buttons: UIStackView = .build { $0.axis = .vertical; $0.spacing = UX.rowSpacing }
        for (index, choice) in XRPermissionPrompt.choices(for: request.requested).enumerated() {
            let button = choiceButton(choice, isPrimary: index == 0)
            choiceButtons.append(button)
            buttons.addArrangedSubview(button)
        }
        stack.setCustomSpacing(UX.margin, after: stack.arrangedSubviews.last ?? features)
        stack.addArrangedSubview(buttons)
    }

    private func label(_ text: String, style: UIFont.TextStyle, weight: UIFont.Weight? = nil) -> UILabel {
        return .build { label in
            label.text = text
            if let weight {
                let size = UIFont.preferredFont(forTextStyle: style).pointSize
                label.font = UIFontMetrics(forTextStyle: style).scaledFont(for: .systemFont(ofSize: size, weight: weight))
            } else {
                label.font = .preferredFont(forTextStyle: style)
            }
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 0
        }
    }

    private func featureRow(symbol: String, text: String) -> UIView {
        let icon: UIImageView = .build { icon in
            icon.image = UIImage(systemName: symbol)
            icon.tintColor = .tintColor
            icon.contentMode = .scaleAspectFit
            icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .title3)
        }
        let row: UIStackView = .build { row in
            row.axis = .horizontal
            row.spacing = UX.rowSpacing
            row.alignment = .center
            row.isAccessibilityElement = true
            row.accessibilityLabel = text
        }
        row.addArrangedSubview(icon)
        row.addArrangedSubview(label(text, style: .body))
        NSLayoutConstraint.activate([icon.widthAnchor.constraint(equalToConstant: UX.iconSize)])
        return row
    }

    private func switchRow(_ title: String, _ toggle: UISwitch) -> UIView {
        let text = label(title, style: .body)
        let row: UIStackView = .build { row in
            row.axis = .horizontal
            row.spacing = UX.rowSpacing
            row.alignment = .center
        }
        toggle.accessibilityLabel = title
        row.addArrangedSubview(text)
        row.addArrangedSubview(toggle)
        return row
    }

    private func choiceButton(_ choice: XRPermissionChoice, isPrimary: Bool) -> UIButton {
        var configuration: UIButton.Configuration
        if isPrimary && choice.authorization.allowsSession {
            configuration = .filled()
        } else if choice.authorization.allowsSession {
            configuration = .gray()
        } else {
            configuration = .plain()
        }
        configuration.title = choice.title
        configuration.buttonSize = .large
        configuration.titleLineBreakMode = .byWordWrapping
        let authorization = choice.authorization
        return UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in
            self?.choose(authorization)
        })
    }

    func choose(_ authorization: XRAuthorization) {
        finish(with: authorization)
        dismiss(animated: true)
    }

    private func finish(with authorization: XRAuthorization) {
        guard let completion else { return }
        self.completion = nil
        let remember = !offersRemember || rememberSwitch.isOn
        let worldMap = request.wantsWorldMap && worldMapSwitch.isOn
        completion(XRPermissionAnswer(
            grant: XRSessionGrant(authorization: authorization, worldMap: worldMap),
            remember: remember
        ))
    }
}
