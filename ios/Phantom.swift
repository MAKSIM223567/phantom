import UIKit
import WebKit
import AVFoundation
import UniformTypeIdentifiers

@main
final class App: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let c = UISceneConfiguration(name: nil, sessionRole: session.role)
        c.delegateClass = GameScene.self
        return c
    }
}

final class GameScene: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private let game = Game()
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let win = UIWindow(windowScene: scene)
        win.rootViewController = game
        window = win
        win.makeKeyAndVisible()
    }
    func sceneWillResignActive(_ scene: UIScene) {
        UIApplication.shared.isIdleTimerDisabled = false
        game.sleep()
    }
    func sceneDidBecomeActive(_ scene: UIScene) {
        UIApplication.shared.isIdleTimerDisabled = true
        game.wake()
    }
}

private struct Backup: Codable {
    let format: String
    let data: [String:String]
    static let maximum = 16 * 1024 * 1024
    static let main = "world-requiem-2d-v1"
    static let keys = Set([main, "requiem-ascension-settings"] + (1...5).map { main + "-slot-" + String($0) })
    static func read(_ url: URL) throws -> Backup {
        guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= maximum else { throw CocoaError(.fileReadTooLarge) }
        let file = try JSONDecoder().decode(Backup.self, from: Data(contentsOf: url))
        guard file.format == "PHANTOM/1", Set(file.data.keys).isSubset(of: keys),
              file.data.values.allSatisfy({ value in
                (try? JSONSerialization.jsonObject(with: Data(value.utf8))) is [String:Any]
              }) else { throw CocoaError(.fileReadCorruptFile) }
        return file
    }
    func write(_ url: URL) throws {
        let bytes = try JSONEncoder().encode(self)
        guard bytes.count <= Self.maximum else { throw CocoaError(.fileWriteOutOfSpace) }
        try bytes.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

private final class Link: NSObject, WKScriptMessageHandler {
    weak var owner: Game?
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let owner = owner,
              message.webView === owner.web, let body = message.body as? [String:Any] else { return }
        owner.receive(body)
    }
}

final class Game: UIViewController, WKNavigationDelegate, UIDocumentPickerDelegate {
    fileprivate var web: WKWebView?
    private let fm = FileManager.default
    private var saves: [String:String] = [:]
    private var ready = false
    private var restoring = false
    private var lastHaptic: TimeInterval = 0
    private var recoveryCount = 0
    private lazy var folder = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    private var file: URL { folder.appendingPathComponent("profile.json") }
    private var previous: URL { folder.appendingPathComponent("before-import.json") }
    private let loading = UILabel()
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .landscape }
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.06, green: 0.04, blue: 0.1, alpha: 1)
        loading.frame = view.bounds
        loading.autoresizingMask = [.flexibleWidth,.flexibleHeight]
        loading.numberOfLines = 0
        loading.textAlignment = .center
        loading.textColor = UIColor(red: 1, green: 0.86, blue: 0.58, alpha: 1)
        loading.font = .boldSystemFont(ofSize: 22)
        view.addSubview(loading)
        open()
    }
    private func open() {
        ready = false
        restoring = false
        web?.removeFromSuperview()
        web = nil
        loading.isHidden = false
        loading.text = "P H A N T O M"
        guard let page = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Game")
        else { loading.text = "Не найден пакет игры"; return }
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            saves = fm.fileExists(atPath: file.path) ? try Backup.read(file).data : [:]
            let seed = String(decoding: try JSONEncoder().encode(saves), as: UTF8.self)
            let config = WKWebViewConfiguration()
            config.allowsInlineMediaPlayback = true
            config.mediaTypesRequiringUserActionForPlayback = []
            config.websiteDataStore = .nonPersistent()
            let link = Link()
            link.owner = self
            config.userContentController.add(link, name: "phantom")
            config.userContentController.addUserScript(WKUserScript(
                source: "window.__phantomSeed=" + seed + ";", injectionTime: .atDocumentStart, forMainFrameOnly: true))
            let pane = WKWebView(frame: view.bounds, configuration: config)
            pane.navigationDelegate = self
            pane.autoresizingMask = [.flexibleWidth,.flexibleHeight]
            pane.allowsBackForwardNavigationGestures = false
            pane.allowsLinkPreview = false
            pane.isOpaque = false
            pane.backgroundColor = view.backgroundColor
            pane.scrollView.contentInsetAdjustmentBehavior = .never
            pane.scrollView.isScrollEnabled = false
            pane.scrollView.bounces = false
            pane.scrollView.pinchGestureRecognizer?.isEnabled = false
            view.insertSubview(pane, belowSubview: loading)
            web = pane
            pane.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
        } catch { loading.text = "Не удалось открыть сохранение.\nФайл оставлен без изменений." }
    }
    func wake() {
        let audio = AVAudioSession.sharedInstance()
        try? audio.setCategory(.ambient, mode: .default)
        try? audio.setActive(true)
        if ready { web?.evaluateJavaScript("window.phantomWake()") }
    }
    func sleep() {
        if ready { web?.evaluateJavaScript("window.phantomSleep()") }
    }
    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let page = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Game")
        decisionHandler(action.targetFrame?.isMainFrame == true && action.request.url?.isFileURL == true &&
                        action.request.url?.standardizedFileURL == page?.standardizedFileURL ? .allow : .cancel)
    }
    func webViewWebContentProcessDidTerminate(_ view: WKWebView) {
        guard view === web else { return }
        recoveryCount += 1
        if recoveryCount <= 2 { open() }
        else { loading.isHidden = false; loading.text = "Перезапусти PHANTOM" }
    }
    func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        loading.text = "Ошибка запуска. Перезапусти PHANTOM"
    }
    private func status(_ text: String) {
        web?.callAsyncJavaScript("window.phantomStatus(text)", arguments: ["text":text], in: nil, in: .page, completionHandler: nil)
    }
    fileprivate func receive(_ body: [String:Any]) {
        guard let cmd = body["cmd"] as? String, !restoring else { return }
        do {
            switch cmd {
            case "ready":
                ready = true
                loading.isHidden = true
                #if targetEnvironment(simulator)
                if ProcessInfo.processInfo.arguments.contains("--smoke") {
                    let count = body["count"] as? Int ?? 0
                    try String(count).write(to: folder.appendingPathComponent("boot.ok"), atomically: true, encoding: .utf8)
                }
                #endif
            case "store":
                guard let key = body["key"] as? String, Backup.keys.contains(key),
                      let value = body["value"] as? String else { return }
                var next = saves
                next[key] = value
                try Backup(format:"PHANTOM/1", data:next).write(file)
                saves = next
            case "haptic":
                let now = ProcessInfo.processInfo.systemUptime
                if now - lastHaptic > 0.10 {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    lastHaptic = now
                }
            case "export":
                guard presentedViewController == nil else { return }
                let url = fm.temporaryDirectory.appendingPathComponent("PHANTOM-save.json")
                try Backup(format:"PHANTOM/1", data:saves).write(url)
                present(UIDocumentPickerViewController(forExporting:[url], asCopy:true), animated:true)
            case "pick":
                guard presentedViewController == nil else { return }
                let picker = UIDocumentPickerViewController(forOpeningContentTypes:[.json], asCopy:true)
                picker.delegate = self
                present(picker, animated:true)
            case "replace":
                guard let next = body["files"] as? [String:String], next[Backup.main] != nil,
                      Set(next.keys).isSubset(of: Backup.keys) else { return }
                if saves[Backup.main] != nil { try Backup(format:"PHANTOM/1",data:saves).write(previous) }
                try Backup(format:"PHANTOM/1",data:next).write(file)
                restoring = true
                DispatchQueue.main.async { [weak self] in self?.open() }
            default: break
            }
        } catch { status("Ошибка записи. Проверь свободное место и повтори сохранение.") }
    }
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        do {
            let backup = try Backup.read(url)
            guard backup.data[Backup.main] != nil else { throw CocoaError(.fileReadCorruptFile) }
            web?.callAsyncJavaScript("window.phantomImport(files)", arguments:["files":backup.data],
                                     in:nil, in:.page, completionHandler:nil)
        } catch { status("Файл не подходит. Прогресс не изменён.") }
    }
}
