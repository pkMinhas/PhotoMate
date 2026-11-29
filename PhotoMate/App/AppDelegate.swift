import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    let model = EditorModel()
    private(set) var window: NSWindow!
    private var closeConfirmed = false
    /// A file passed by "Open With" before the window exists.
    private var pendingURL: URL?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // No window restoration, so nothing about an editing session is saved.
        UserDefaults.standard.register(defaults: ["NSQuitAlwaysKeepsWindows": false])
        NSApp.mainMenu = MainMenu.make(target: self)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let root = ContentView(model: model,
                               openPanel: { [weak self] in self?.openDocument(nil) },
                               open: { [weak self] url in self?.open(url) },
                               export: { [weak self] in self?.exportImage(nil) },
                               overwrite: { [weak self] in self?.overwriteOriginal(nil) },
                               toggleBackground: { [weak self] in self?.toggleBackground() })
        window = NSWindow(contentViewController: NSHostingController(rootView: root))
        window.title = "PhotoMate"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.contentMinSize = ContentView.minimumSize
        window.setContentSize(NSSize(width: 1180, height: 760))
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()

        if let url = pendingURL {
            pendingURL = nil
            open(url)
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        if window == nil { pendingURL = url } else { open(url) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Closing the window already asked. A hidden or minimized window has not.
        if closeConfirmed { return .terminateNow }
        return confirmDiscard() ? .terminateNow : .terminateCancel
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        closeConfirmed = confirmDiscard()
        return closeConfirmed
    }

    // MARK: - Actions

    @objc func openDocument(_ sender: Any?) {
        guard !model.isBusy, window.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ImageLoader.supportedTypes
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            panel.orderOut(nil)
            self?.open(url)
        }
    }

    func open(_ url: URL) {
        guard !model.isBusy, window.attachedSheet == nil, confirmDiscard() else { return }
        model.isBusy = true
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try ImageLoader.load(url) }
            }.value
            model.isBusy = false
            switch result {
            case .success(let image):
                model.load(image)
                window.title = url.lastPathComponent
            case .failure(let error):
                show(error, title: "Could not open \(url.lastPathComponent)")
            }
        }
    }

    @objc func exportImage(_ sender: Any?) {
        guard let image = model.image, !model.isBusy, !model.isCropping, !model.isRemovingBackground,
              window.attachedSheet == nil
        else { return }

        let options = ExportOptions()
        let panel = NSSavePanel()
        let baseName = image.url.deletingPathExtension().lastPathComponent + "-edited"
        panel.allowedContentTypes = [options.format.type]
        panel.nameFieldStringValue = baseName + "." + options.format.fileExtension
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        let accessory = NSHostingView(rootView: ExportOptionsView(options: options,
                                                             hasTransparency: image.hasAlpha
                                                                 || model.state.backgroundRemoved))
        accessory.frame.size = accessory.fittingSize
        panel.accessoryView = accessory
        options.formatChanged = { [weak panel] format in panel?.allowedContentTypes = [format.type] }
        let guardSource = SourceGuard(source: image.url)
        panel.delegate = guardSource

        panel.beginSheetModal(for: window) { [weak self] response in
            withExtendedLifetime(guardSource) {}
            guard let self, response == .OK, let url = panel.url else { return }
            panel.orderOut(nil)
            write(image, to: url, format: options.format, quality: options.quality / 100,
                  keepMetadata: options.keepMetadata)
        }
    }

    private func write(_ image: LoadedImage, to url: URL, format: ExportFormat, quality: Double,
                       keepMetadata: Bool) {
        let state = model.state
        let mask = model.mask
        model.isBusy = true
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result {
                    let data = try Exporter.encode(image, state: state, mask: mask, format: format,
                                                   quality: quality, keepMetadata: keepMetadata)
                    try Exporter.write(data, to: url, source: image.url)
                }
            }.value
            model.isBusy = false
            switch result {
            case .success: model.markExported(state)
            case .failure(let error): show(error, title: "Export failed")
            }
        }
    }

    /// Saves the edits in place of the original, without metadata, and deletes the original.
    @objc func overwriteOriginal(_ sender: Any?) {
        guard let image = model.image, !model.isBusy, !model.isCropping, !model.isRemovingBackground,
              window.attachedSheet == nil
        else { return }
        let state = model.state
        let mask = model.mask
        let format = Exporter.overwriteFormat(image, state: state)
        let source = image.url
        let target = Exporter.overwriteTarget(for: source, format: format)
        model.isBusy = true
        Task {
            let encoded = await Task.detached(priority: .userInitiated) {
                Result { try Exporter.encode(image, state: state, mask: mask, format: format, quality: 0.9) }
            }.value
            switch encoded {
            case .success(let data):
                replace(source, with: data, at: target, state: state, askedForFolder: false)
            case .failure(let error):
                model.isBusy = false
                show(error, title: "Overwrite failed")
            }
        }
    }

    private func replace(_ source: URL, with data: Data, at target: URL, state: EditState, askedForFolder: Bool) {
        model.isBusy = true
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try Exporter.replaceOriginal(data, source: source, target: target) }
            }.value
            model.isBusy = false
            switch result {
            case .success:
                guard model.image?.url == source else { return }
                model.moveSource(to: target)
                model.markExported(state)
                window.title = target.lastPathComponent
                model.showToast("Original overwritten: \(target.lastPathComponent)")
            case .failure(let error) where !askedForFolder && Exporter.isPermissionError(error):
                // The sandbox only grants the opened file. A new name or deleting needs its folder.
                requestFolderAccess(for: source, target: target) { [weak self] granted in
                    guard granted else { return }
                    self?.replace(source, with: data, at: target, state: state, askedForFolder: true)
                }
            case .failure(let error):
                show(error, title: "Overwrite failed")
            }
        }
    }

    private func requestFolderAccess(for source: URL, target: URL, completion: @escaping (Bool) -> Void) {
        let folder = source.deletingLastPathComponent()
        let panel = NSOpenPanel()
        panel.directoryURL = folder
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Allow"
        panel.message = "To save \(target.lastPathComponent) and delete \(source.lastPathComponent), "
            + "PhotoMate needs access to the folder \"\(folder.lastPathComponent)\"."
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return completion(false) }
            panel.orderOut(nil)
            guard Exporter.isSameFile(url, folder) else {
                self?.showSheet(title: "Overwrite failed",
                                message: "Choose the folder \"\(folder.lastPathComponent)\" that holds the original.")
                return completion(false)
            }
            completion(true)
        }
    }

    // Not left to the responder chain: the window does not reliably adopt the model's undo manager.
    @objc func undoEdit(_ sender: Any?) {
        if let text = textUndoManager { text.undo() } else if window.attachedSheet == nil { model.undo() }
    }

    @objc func redoEdit(_ sender: Any?) {
        if let text = textUndoManager { text.redo() } else if window.attachedSheet == nil { model.redo() }
    }

    /// While text is being typed, such as a file name, undo belongs to the text.
    private var textUndoManager: UndoManager? {
        (NSApp.keyWindow?.firstResponder as? NSText)?.undoManager
    }

    private func toggleBackground() {
        Task {
            guard let message = await model.toggleBackground() else { return }
            showSheet(title: "Background not removed", message: message)
        }
    }

    @objc func zoomIn(_ sender: Any?) { model.zoomBy(1.25) }
    @objc func zoomOut(_ sender: Any?) { model.zoomBy(0.8) }
    @objc func zoomToFit(_ sender: Any?) { model.fit() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(undoEdit(_:)):
            textUndoManager?.canUndo ?? (model.canUndo && !model.isBusy && window.attachedSheet == nil)
        case #selector(redoEdit(_:)):
            textUndoManager?.canRedo ?? (model.canRedo && !model.isBusy && window.attachedSheet == nil)
        case #selector(openDocument(_:)): !model.isBusy
        case #selector(exportImage(_:)), #selector(overwriteOriginal(_:)):
            model.image != nil && !model.isBusy && !model.isCropping && !model.isRemovingBackground
        case #selector(zoomIn(_:)), #selector(zoomOut(_:)), #selector(zoomToFit(_:)):
            model.image != nil && !model.isCropping
        default: true
        }
    }

    // MARK: - Alerts

    /// Nothing is autosaved, so ask before unexported edits are lost.
    private func confirmDiscard() -> Bool {
        guard model.hasUnexportedEdits else { return true }
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Discard unexported edits?"
        alert.informativeText = "Your edits have not been exported and will be lost."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Discard Edits").hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func show(_ error: Error, title: String) {
        showSheet(title: title, message: error.localizedDescription)
    }

    private func showSheet(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.beginSheetModal(for: window)
    }
}

/// Stops the save dialog from targeting the original photo.
private final class SourceGuard: NSObject, NSOpenSavePanelDelegate {
    let source: URL

    init(source: URL) { self.source = source }

    func panel(_ sender: Any, validate url: URL) throws {
        if Exporter.isSameFile(url, source) { throw ExportError.overwritesSource }
    }
}
