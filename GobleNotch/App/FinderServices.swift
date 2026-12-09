import AppKit

/// Finder right-click actions (macOS Services). Declared in Info.plist → NSServices;
/// every entry calls `run(_:userData:error:)` with its NSUserData telling which action.
/// Finder shows them under right-click → Quick Actions / Services, filtered by file type.
@MainActor
final class FinderServices: NSObject {
    private let env: AppEnvironment
    private let screens: ScreenManager

    init(env: AppEnvironment, screens: ScreenManager) {
        self.env = env
        self.screens = screens
    }

    func register() {
        NSApp.servicesProvider = self      // stays synchronous: a launch-time service request needs it
        // Refreshing the system Services list isn't needed for the first frame: after launch.
        DispatchQueue.main.async { NSUpdateDynamicServices() }
    }

    @objc func run(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        let urls = (pboard.readObjects(forClasses: [NSURL.self],
                                       options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        guard !urls.isEmpty else { error.pointee = "No files selected"; return }
        Log.feature.info("Finder service \(userData ?? "?", privacy: .public) on \(urls.count) file(s)")

        switch userData ?? "" {
        case "convert":
            // Same "Convert to…" picker as dropping on the notch's Convert zone.
            if FileActionCatalog.convertTargets(for: urls).count > 1, let model = targetModel() {
                model.askConvert(urls)
            } else {
                env.actions.run(FileActionCatalog.defaultConvert(for: urls), on: urls, options: .init())
            }
        case "compress": env.actions.run(.compress, on: urls, options: .init())
        case "jpg": env.actions.run(.convert(.jpg), on: urls, options: .init())
        case "png": env.actions.run(.convert(.png), on: urls, options: .init())
        case "pdf": env.actions.run(.convert(.pdf), on: urls, options: .init())
        case "mp4": env.actions.run(.convert(.mp4), on: urls, options: .init())
        case "cutout": env.actions.run(.removeBackground, on: urls, options: .init())
        case "ocr": env.actions.run(.ocr, on: urls, options: .init())
        case "merge": env.actions.run(.mergePDFs, on: urls, options: .init())
        case "zip": env.actions.run(.zip, on: urls, options: .init())
        case "shelf": env.shelf.add(urls); env.showToast("Added \(urls.count) to Shelf")
        default: error.pointee = "Unknown Goble Notch action"
        }
    }

    /// The notch on the screen under the cursor (Finder's window is usually there).
    private func targetModel() -> NotchViewModel? { screens.controllerUnderCursor()?.model }
}
