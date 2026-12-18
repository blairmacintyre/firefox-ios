// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import UIKit

/// The row in Settings that opens the WebXR settings.
final class XRSettingsEntrySetting: Setting {
    private let windowUUID: WindowUUID
    private weak var settingsDelegate: SettingsDelegate?

    override var accessoryView: UIImageView? {
        guard let theme else { return nil }
        return SettingDisclosureUtility.buildDisclosureIndicator(theme: theme)
    }

    init(settings: SettingsTableViewController) {
        windowUUID = settings.windowUUID
        settingsDelegate = settings.settingsDelegate
        super.init(title: NSAttributedString(
            string: XRStrings.settingsTitle,
            attributes: [.foregroundColor: settings.currentTheme().colors.textPrimary]
        ))
    }

    override func onClick(_ navigationController: UINavigationController?) {
        let controller = XRSettingsViewController(windowUUID: windowUUID)
        controller.settingsDelegate = settingsDelegate
        navigationController?.pushViewController(controller, animated: true)
    }
}

/// The WebXR settings: where the JS layer is loaded from, the video delay, and sites with saved AR permissions.
final class XRSettingsViewController: SettingsTableViewController {
    private let xrSettings: XRSettings
    private let manager: XRSessionManager

    init(windowUUID: WindowUUID, manager: XRSessionManager = .shared) {
        self.manager = manager
        self.xrSettings = manager.settings
        super.init(style: .grouped, windowUUID: windowUUID)
        title = XRStrings.settingsTitle
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.keyboardDismissMode = .onDrag
    }

    override func generateSettings() -> [SettingSection] {
        return [layerSection(), serverSection(), videoDelaySection(), sitesSection()]
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reload()
    }

    private func serverSection() -> SettingSection {
        let server = XRLocalServer.shared
        let status = server.isRunning ? String(server.port) : XRStrings.serverOff
        let row = XRActionSetting(title: XRStrings.serverTitle, status: status, showsDisclosure: true) { [weak self] in
            guard let self else { return }
            let controller = XRLocalServerSettingsViewController(windowUUID: self.windowUUID)
            controller.settingsDelegate = self.settingsDelegate
            self.navigationController?.pushViewController(controller, animated: true)
        }
        return SettingSection(title: nil, children: [row])
    }

    private func layerSection() -> SettingSection {
        let field = StringSetting(
            placeholder: XRStrings.settingsLayerPlaceholder,
            accessibilityIdentifier: "WebXRLayerURL",
            persister: XRLayerURLPersister(settings: xrSettings),
            settingIsValid: XRLayerURLPersister.isValid
        )
        field.configureTextField(keyboardType: .URL, autocapitalizationType: .none, autocorrectionType: .no)
        field.enableClearButtonForTextField()
        var children: [Setting] = [field]
        if xrSettings.layerURL != nil {
            children.append(XRActionSetting(title: XRStrings.settingsLayerReset) { [weak self] in
                self?.xrSettings.layerURL = nil
                self?.reload()
            })
        }
        return SettingSection(
            title: NSAttributedString(string: XRStrings.settingsLayerSection),
            footerTitle: NSAttributedString(string: XRStrings.settingsLayerFooter),
            children: children
        )
    }

    private func videoDelaySection() -> SettingSection {
        let choices = XRSettings.videoDelayChoices.map { frames in
            CheckmarkSetting(
                title: NSAttributedString(string: Self.videoDelayTitle(frames)),
                subtitle: nil,
                accessibilityIdentifier: "WebXRVideoDelay\(frames)",
                isChecked: { [weak self] in self?.xrSettings.videoDelayFrames == frames },
                onChecked: { [weak self] in
                    self?.xrSettings.videoDelayFrames = frames
                    self?.tableView.reloadData()
                }
            )
        }
        return SettingSection(
            title: NSAttributedString(string: XRStrings.settingsVideoDelaySection),
            footerTitle: NSAttributedString(string: XRStrings.settingsVideoDelayFooter),
            children: choices
        )
    }

    private func sitesSection() -> SettingSection {
        let sites = manager.savedSites
        var children: [Setting] = sites.map { site in
            XRActionSetting(title: site.origin, status: XRPermissionPrompt.name(of: site.granted)) { [weak self] in
                self?.confirmRemoval(of: site.origin)
            }
        }
        if sites.isEmpty {
            children.append(XRActionSetting(title: XRStrings.settingsSitesEmpty, enabled: false))
        } else {
            children.append(XRActionSetting(title: XRStrings.settingsSitesRemoveAll, isDestructive: true) { [weak self] in
                self?.confirmRemoval(of: nil)
            })
        }
        return SettingSection(
            title: NSAttributedString(string: XRStrings.settingsSitesSection),
            footerTitle: NSAttributedString(string: XRStrings.settingsSitesFooter),
            children: children
        )
    }

    static func videoDelayTitle(_ frames: Int) -> String {
        switch frames {
        case 0: return XRStrings.settingsVideoDelayNone
        case 1: return XRStrings.settingsVideoDelayOne
        default: return String(format: XRStrings.settingsVideoDelayFrames, frames)
        }
    }

    /// Asks before removing one site's permission, or every site's when `origin` is `nil`.
    private func confirmRemoval(of origin: String?) {
        let title = origin == nil ? XRStrings.settingsSitesRemoveAll : XRStrings.settingsSitesRemove
        let alert = UIAlertController(title: origin, message: nil, preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: title, style: .destructive) { [weak self] _ in
            if let origin {
                self?.manager.forgetSite(origin)
            } else {
                self?.manager.forgetAllSites()
            }
            self?.reload()
        })
        alert.addAction(UIAlertAction(title: XRStrings.cancel, style: .cancel))
        alert.popoverPresentationController?.sourceView = tableView
        if let selected = tableView.indexPathForSelectedRow {
            alert.popoverPresentationController?.sourceRect = tableView.rectForRow(at: selected)
        }
        present(alert, animated: true)
    }

    private func reload() {
        settings = generateSettings()
        tableView.reloadData()
    }
}

/// Saves the JS layer address typed into the WebXR settings.
struct XRLayerURLPersister: SettingValuePersister {
    let settings: XRSettings

    static func isValid(_ text: String?) -> Bool {
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty || XRSettings.layerURL(from: trimmed) != nil
    }

    func readPersistedValue() -> String? {
        settings.layerURL?.absoluteString
    }

    func writePersistedValue(value: String?) {
        settings.layerURL = XRSettings.layerURL(from: value)
    }
}

/// A row that runs an action when tapped.
final class XRActionSetting: Setting {
    private let statusText: String?
    private let isDestructive: Bool
    private let showsDisclosure: Bool
    private let action: (() -> Void)?

    override var status: NSAttributedString? {
        statusText.map { NSAttributedString(string: $0) }
    }

    override var accessoryView: UIImageView? {
        guard showsDisclosure, let theme else { return nil }
        return SettingDisclosureUtility.buildDisclosureIndicator(theme: theme)
    }

    init(title: String,
         status: String? = nil,
         isDestructive: Bool = false,
         showsDisclosure: Bool = false,
         enabled: Bool = true,
         action: (() -> Void)? = nil) {
        self.statusText = status
        self.isDestructive = isDestructive
        self.showsDisclosure = showsDisclosure
        self.action = action
        super.init(title: NSAttributedString(string: title), enabled: enabled)
    }

    override func onConfigureCell(_ cell: UITableViewCell, theme: Theme) {
        super.onConfigureCell(cell, theme: theme)
        if isDestructive {
            cell.textLabel?.textColor = theme.colors.textCritical
        } else if !enabled {
            cell.textLabel?.textColor = theme.colors.textSecondary
        }
    }

    override func onClick(_ navigationController: UINavigationController?) {
        action?()
    }
}
