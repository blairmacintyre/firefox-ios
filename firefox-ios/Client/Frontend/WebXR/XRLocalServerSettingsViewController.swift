// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import UIKit
import UniformTypeIdentifiers

/// Settings for the local web server: on/off, port, and the sites imported from .zip files.
final class XRLocalServerSettingsViewController: SettingsTableViewController, UIDocumentPickerDelegate {
    private let server: XRLocalServer
    private let download: @Sendable (URL) async throws -> URL
    /// The site a picked zip replaces; `nil` when the picker adds a new site.
    private var replacing: String?
    private var busy: UIAlertController?

    init(windowUUID: WindowUUID,
         server: XRLocalServer = .shared,
         download: @escaping @Sendable (URL) async throws -> URL = XRLocalServerSettingsViewController.download) {
        self.server = server
        self.download = download
        super.init(style: .grouped, windowUUID: windowUUID)
        title = XRStrings.serverTitle
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.keyboardDismissMode = .onDrag
    }

    override func generateSettings() -> [SettingSection] {
        return [serverSection(), sitesSection()]
    }

    private func serverSection() -> SettingSection {
        let toggle = BoolSetting(title: XRStrings.serverTitle,
                                 prefs: nil,
                                 prefKey: XRSettings.localServerEnabledKey,
                                 defaultValue: server.settings.localServerEnabled) { [weak self] isOn in
            self?.setServerEnabled(isOn)
        }
        let port = StringSetting(
            placeholder: String(XRSettings.defaultLocalServerPort),
            accessibilityIdentifier: "WebXRLocalServerPort",
            persister: XRLocalServerPortPersister(settings: server.settings) { [weak self] in
                self?.server.applySettings()
                self?.reload()
            },
            settingIsValid: XRLocalServerPortPersister.isValid
        )
        port.configureTextField(keyboardType: .numberPad, autocapitalizationType: .none, autocorrectionType: .no)
        return SettingSection(
            title: NSAttributedString(string: XRStrings.serverSection),
            footerTitle: NSAttributedString(string: serverStatus()),
            children: [toggle, port]
        )
    }

    private func sitesSection() -> SettingSection {
        var children: [Setting] = server.store.sites().map { site in
            XRActionSetting(title: site.name, status: Self.size(site.byteCount)) { [weak self] in
                self?.showActions(for: site)
            }
        }
        children.append(XRActionSetting(title: XRStrings.serverAddFromFiles) { [weak self] in
            self?.pickZip(replacing: nil)
        })
        children.append(XRActionSetting(title: XRStrings.serverAddFromURL) { [weak self] in
            self?.askForDownload()
        })
        return SettingSection(
            title: NSAttributedString(string: XRStrings.serverSitesSection),
            footerTitle: NSAttributedString(
                string: String(format: XRStrings.serverSitesFooter, server.baseURL.absoluteString)
            ),
            children: children
        )
    }

    func serverStatus() -> String {
        if server.isRunning {
            return String(format: XRStrings.serverRunning, server.baseURL.absoluteString)
        }
        if server.settings.localServerEnabled, let error = server.lastError {
            return String(format: XRStrings.serverFailed, error.localizedDescription)
        }
        return XRStrings.serverStopped
    }

    func setServerEnabled(_ isOn: Bool) {
        server.settings.localServerEnabled = isOn
        server.applySettings()
        reload()
    }

    // MARK: Site actions

    private func showActions(for site: XRLocalSite) {
        let sheet = UIAlertController(title: site.name,
                                      message: server.url(for: site).absoluteString,
                                      preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: XRStrings.serverOpen, style: .default) { [weak self] _ in
            self?.open(site)
        })
        sheet.addAction(UIAlertAction(title: XRStrings.serverCopyAddress, style: .default) { [weak self] _ in
            guard let self else { return }
            UIPasteboard.general.url = self.server.url(for: site)
        })
        sheet.addAction(UIAlertAction(title: XRStrings.serverRename, style: .default) { [weak self] _ in
            self?.askForName(title: XRStrings.serverRename, suggested: site.name) { name in
                try self?.server.store.rename(site.name, to: name)
            }
        })
        sheet.addAction(UIAlertAction(title: XRStrings.serverReplace, style: .default) { [weak self] _ in
            self?.pickZip(replacing: site.name)
        })
        sheet.addAction(UIAlertAction(title: XRStrings.serverDelete, style: .destructive) { [weak self] _ in
            do {
                try self?.server.store.delete(site.name)
            } catch {
                self?.showError(error)
            }
            self?.reload()
        })
        sheet.addAction(UIAlertAction(title: XRStrings.cancel, style: .cancel))
        anchor(sheet)
        present(sheet, animated: true)
    }

    /// Opens a site in a new tab, turning the server on first if it is off.
    func open(_ site: XRLocalSite) {
        if !server.isRunning {
            server.settings.localServerEnabled = true
            server.applySettings()
            reload()
        }
        guard server.isRunning else {
            showError(server.lastError ?? XRLocalSiteError.notFound)
            return
        }
        let url = server.url(for: site)
        if let settingsDelegate {
            settingsDelegate.settingsOpenURLInNewTab(url)
        } else {
            UIPasteboard.general.url = url
        }
    }

    // MARK: Importing

    private func pickZip(replacing name: String?) {
        replacing = name
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.zip], asCopy: true)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let zip = urls.first else { return }
        if let replacing {
            importZip(zip, as: replacing)
            return
        }
        let suggested = XRLocalSiteStore.suggestedName(from: zip.lastPathComponent).map(server.store.uniqueName) ?? ""
        DispatchQueue.main.async { [weak self] in
            self?.askForName(title: XRStrings.serverAddTitle, suggested: suggested) { name in
                self?.importZip(zip, as: name)
            }
        }
    }

    private func askForDownload() {
        let alert = UIAlertController(title: XRStrings.serverAddFromURL,
                                      message: XRStrings.serverDownloadMessage,
                                      preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = "https://example.com/site.zip"
            field.keyboardType = .URL
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
        }
        alert.addAction(UIAlertAction(title: XRStrings.cancel, style: .cancel))
        alert.addAction(UIAlertAction(title: XRStrings.serverDownload, style: .default) { [weak self, weak alert] _ in
            guard let self else { return }
            guard let url = XRSettings.layerURL(from: alert?.textFields?.first?.text) else {
                self.showError(URLError(.badURL))
                return
            }
            let suggested = XRLocalSiteStore.suggestedName(from: url.lastPathComponent)
                ?? XRLocalSiteStore.suggestedName(from: url.host ?? "")
                ?? ""
            let unique = self.server.store.uniqueName(from: suggested)
            self.askForName(title: XRStrings.serverAddTitle, suggested: unique) { name in
                self.downloadZip(from: url, as: name)
            }
        })
        present(alert, animated: true)
    }

    private func downloadZip(from url: URL, as name: String) {
        showBusy()
        let download = self.download
        let store = server.store
        Task { [weak self] in
            do {
                let zip = try await download(url)
                defer { try? FileManager.default.removeItem(at: zip) }
                _ = try await Task.detached { try store.importZip(at: zip, as: name) }.value
                self?.finishImport(error: nil)
            } catch {
                self?.finishImport(error: error)
            }
        }
    }

    private func importZip(_ zip: URL, as name: String) {
        showBusy()
        let store = server.store
        Task { [weak self] in
            do {
                _ = try await Task.detached { try store.importZip(at: zip, as: name) }.value
                try? FileManager.default.removeItem(at: zip)
                self?.finishImport(error: nil)
            } catch {
                self?.finishImport(error: error)
            }
        }
    }

    private func finishImport(error: Error?) {
        let show = { [weak self] in
            self?.reload()
            if let error { self?.showError(error) }
        }
        if let busy {
            self.busy = nil
            busy.dismiss(animated: true, completion: show)
        } else {
            show()
        }
    }

    /// Downloads a URL to a temporary file, failing for responses other than 2xx.
    nonisolated static func download(_ url: URL) async throws -> URL {
        let (file, response) = try await URLSession.shared.download(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            try? FileManager.default.removeItem(at: file)
            throw URLError(.badServerResponse)
        }
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".zip")
        try FileManager.default.moveItem(at: file, to: destination)
        return destination
    }

    // MARK: Alerts

    /// Asks for a site name, then runs `action` with a valid one; asks before replacing an existing site.
    private func askForName(title: String, suggested: String, action: @escaping (String) throws -> Void) {
        let alert = UIAlertController(title: title, message: XRStrings.serverNameMessage, preferredStyle: .alert)
        alert.addTextField { field in
            field.text = suggested
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
            field.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: XRStrings.cancel, style: .cancel))
        alert.addAction(UIAlertAction(title: XRStrings.serverSave, style: .default) { [weak self, weak alert] _ in
            guard let self else { return }
            let name = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespaces) ?? ""
            guard XRLocalSiteStore.isValidName(name) else {
                self.showError(XRLocalSiteError.invalidName)
                return
            }
            let run = {
                do {
                    try action(name)
                } catch {
                    self.showError(error)
                }
                self.reload()
            }
            if title == XRStrings.serverAddTitle, self.server.store.site(named: name) != nil {
                self.confirmReplace(name, then: run)
            } else {
                run()
            }
        })
        present(alert, animated: true)
    }

    private func confirmReplace(_ name: String, then action: @escaping () -> Void) {
        let alert = UIAlertController(title: String(format: XRStrings.serverReplaceConfirm, name),
                                      message: nil,
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: XRStrings.cancel, style: .cancel))
        alert.addAction(UIAlertAction(title: XRStrings.serverReplace, style: .destructive) { _ in action() })
        present(alert, animated: true)
    }

    private func showBusy() {
        let alert = UIAlertController(title: XRStrings.serverImporting, message: nil, preferredStyle: .alert)
        busy = alert
        present(alert, animated: true)
    }

    private func showError(_ error: Error) {
        let alert = UIAlertController(title: XRStrings.serverErrorTitle,
                                      message: Self.message(for: error),
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: XRStrings.serverOK, style: .default))
        present(alert, animated: true)
    }

    static func message(for error: Error) -> String {
        switch error {
        case XRLocalSiteError.invalidName: return XRStrings.serverInvalidName
        case XRLocalSiteError.alreadyExists: return XRStrings.serverNameTaken
        case XRLocalSiteError.emptyArchive: return XRStrings.serverEmptyZip
        case is XRZipError: return XRStrings.serverBadZip
        default: return error.localizedDescription
        }
    }

    static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func anchor(_ sheet: UIAlertController) {
        sheet.popoverPresentationController?.sourceView = tableView
        if let selected = tableView.indexPathForSelectedRow {
            sheet.popoverPresentationController?.sourceRect = tableView.rectForRow(at: selected)
        }
    }

    private func reload() {
        settings = generateSettings()
        tableView.reloadData()
    }
}

/// Saves the local server port typed into its settings.
struct XRLocalServerPortPersister: SettingValuePersister {
    let settings: XRSettings
    let onChange: () -> Void

    static func isValid(_ text: String?) -> Bool {
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty || XRSettings.localServerPort(from: trimmed) != nil
    }

    func readPersistedValue() -> String? {
        String(settings.localServerPort)
    }

    func writePersistedValue(value: String?) {
        let port = XRSettings.localServerPort(from: value) ?? XRSettings.defaultLocalServerPort
        guard port != settings.localServerPort else { return }
        settings.localServerPort = port
        onChange()
    }
}
