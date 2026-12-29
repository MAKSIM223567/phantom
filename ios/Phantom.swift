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
    private var allowedPage:URL?
    private var timeout:DispatchWorkItem?
    private var pendingWrites=[String:String]()
    private var lastChecked:TimeInterval = -1000
    private var checked=false
    private var diskIssue=false
    private lazy var patches:Updater = {
        var build = (Bundle.main.object(forInfoDictionaryKey:"PHGameBuild") as? NSNumber)?.intValue ?? 57000
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--smoke") {build -= 1}
        #endif
        let up=Updater(folder:folder, embedded:build, version:Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "5.7.0")
        up.changed={ [weak self] in self?.notifyMenu() }
        return up
    }()
    private func notifyMenu() {
        guard ready else {return}
        web?.callAsyncJavaScript("window.phantomUpdate(info)", arguments:["info":patches.info], in:nil, in:.page, completionHandler:nil)
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--smoke") && !patches.busy {
            let mark = patches.state.pending != nil ? "staged.ok" : "status.txt"
            try? patches.note.write(to:folder.appendingPathComponent(mark),atomically:true,encoding:.utf8)
        }
        #endif
    }
    private func autoCheck() {
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--offline") {return}
        #endif
        let now=ProcessInfo.processInfo.systemUptime
        guard ready, patches.state.automatic, !patches.busy, now-lastChecked>900 else {return}
        checked=true
        lastChecked=now
        patches.check(manual:false)
    }
    private func backup() throws {
        if diskIssue { throw PatchError.disk }
        if saves[Backup.main] != nil {
            try Backup(format:"PHANTOM/1",data:saves).write(folder.appendingPathComponent("before-update.json"))
        }
    }
    private func store(_ delta:[String:String]) throws {
        guard !delta.isEmpty else {return}
        var next=saves
        for (k,v) in delta {
            guard Backup.keys.contains(k), v.utf8.count<=Backup.maximum,
                  (try? JSONSerialization.jsonObject(with: Data(v.utf8))) is [String:Any] else {throw PatchError.disk}
            next[k]=v
        }
        try Backup(format:"PHANTOM/1",data:next).write(file)
        saves=next
    }
    private func failed(_ pane:WKWebView) {
        guard pane === web else {return}
        timeout?.cancel()
        recoveryCount += 1
        if !ready && patches.state.trial != nil {
            open(allowTrial:false)
        } else if patches.state.active != nil && recoveryCount <= 2 {
            do { try patches.revert();open(allowTrial:false) }
            catch { loading.isHidden=false; loading.text="Не удалось переключить версию" }
        } else if recoveryCount<=2 {open(allowTrial:false)}
        else { loading.isHidden=false; loading.text="Перезапусти PHANTOM" }
    }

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
        open(allowTrial:true)
    }
    private func open(allowTrial:Bool=false,force:Bool=false) {
        timeout?.cancel()
        pendingWrites.removeAll()
        allowedPage=nil
        ready = false
        restoring = false
        web?.removeFromSuperview()
        web = nil
        loading.isHidden = false
        loading.text = "P H A N T O M"
        guard Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Game") != nil
        else { loading.text = "Не найден пакет игры"; return }
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            saves = fm.fileExists(atPath: file.path) ? try Backup.read(file).data : [:]
            let page=patches.boot(allowTrial:allowTrial,force:force,snapshot:backup)
            allowedPage=page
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
            pane.isUserInteractionEnabled=false
            pane.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
            let watchdog=DispatchWorkItem { [weak self,weak pane] in
                guard let self=self, !self.ready, let pane=pane, pane === self.web else {return}
                self.failed(pane)
            }
            timeout=watchdog
            DispatchQueue.main.asyncAfter(deadline:.now()+35,execute:watchdog)
        } catch { loading.text = "Не удалось открыть сохранение.\nФайл оставлен без изменений." }
    }
    func wake() {
        let audio = AVAudioSession.sharedInstance()
        try? audio.setCategory(.ambient, mode: .default)
        try? audio.setActive(true)
        if ready { web?.evaluateJavaScript("window.phantomWake()"); autoCheck() }
    }
    func sleep() {
        if ready { web?.evaluateJavaScript("window.phantomSleep()") }
    }
    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let page = allowedPage
        decisionHandler(action.targetFrame?.isMainFrame == true && action.request.url?.isFileURL == true &&
                        action.request.url?.standardizedFileURL == page?.standardizedFileURL ? .allow : .cancel)
    }
    func webViewWebContentProcessDidTerminate(_ view: WKWebView) {
        failed(view)
    }
    func webView(_ view:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error) {
        failed(view)
    }
    func webView(_ view:WKWebView,didFail navigation:WKNavigation!,withError error:Error) {
        failed(view)
    }
    private func status(_ text: String) {
        web?.callAsyncJavaScript("window.phantomStatus(text)", arguments: ["text":text], in: nil, in: .page, completionHandler: nil)
    }
    fileprivate func receive(_ body: [String:Any]) {
        guard let cmd = body["cmd"] as? String, !restoring else { return }
        if !ready && cmd != "ready" && cmd != "store" {return}
        do {
            switch cmd {
            case "ready":
                guard !ready,let web=web else {return}
                let serial=(Bundle.main.object(forInfoDictionaryKey:"PHGameBuild") as? NSNumber)?.intValue ?? 57000
                guard body["bridge"] as? Int == 1, body["build"] as? Int == (patches.runningPack?.build ?? serial),
                      let count=body["count"] as? Int, count>=930 else {failed(web);return}
                do {try patches.ready()} catch {failed(web);return}
                timeout?.cancel()
                ready=true
                web.isUserInteractionEnabled=true
                loading.isHidden=true
                notifyMenu()
                #if targetEnvironment(simulator)
                if ProcessInfo.processInfo.arguments.contains("--smoke") {
                    let source=patches.runningPack == nil ? "bundle" : "cache"
                    let resultURL = folder.appendingPathComponent("boot.ok")
                    let probe = """
                    (() => {
                      let by = k=>document.getElementById(k);
                      by('menusettings').click();
                      by('tourOpen').click();
                      const tabs=()=>by('tourTabs').querySelectorAll('button');
                      const cards=()=>by('tourCards').querySelectorAll('button');
                      if(tabs().length!==5 || by('tourPanel').offsetWidth<1)return 'missing';
                      let ids=new Set();
                      for(let i=0;i<5;i++){
                        tabs()[i].click();
                        for(let card of cards()){
                          if(card.clientWidth<1 || card.scrollWidth>card.clientWidth+1)return 'layout';
                          ids.add(card.querySelector('b').textContent);
                        }
                      }
                      if(ids.size!==50)return 'count';
                      const last=cards()[cards().length-1];last.click();
                      if(!by('arenaValue').textContent.includes('Патагония')) return 'pick';
                      by('tourOpen').click();by('tourRandom').click();
                      if(!by('arenaValue').textContent.includes('Случайная'))return 'random';
                      by('closesettings').click();
                      return 'ok';
                    })()
                    """
                    web.evaluateJavaScript(probe) { result, error in
                        let status = (result as? String) ?? "javascript-error"
                        let marker = status == "ok" ? (source+"-"+String(count)) : ("atlas-"+status)
                        try? marker.write(to:resultURL,atomically:true,encoding:.utf8)
                    }
                }
                #endif
                if !checked { autoCheck() }
                try store(pendingWrites)
                pendingWrites.removeAll()
            case "store":
                guard let key=body["key"] as? String,Backup.keys.contains(key),let value=body["value"] as? String else {return}
                if !ready {pendingWrites[key]=value;return}
                try store([key:value])
            case "info": notifyMenu()
            case "check":
                if ready { patches.check(manual:true) }
            case "auto":
                if ready {try patches.toggle();if patches.state.automatic {patches.check(manual:false)}}
            case "apply","rollback":
                guard ready,!patches.busy,let version=body["version"] as? String else {return}
                if cmd=="apply" {
                    guard patches.state.pending?.version==version else {return}
                } else {
                    guard patches.info["previous"] as? String == version else {return}
                    try backup()
                    try patches.revert()
                }
                restoring=true
                DispatchQueue.main.async { [weak self] in self?.open(allowTrial:cmd=="apply",force:cmd=="apply") }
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
        } catch { if cmd=="store" || cmd=="ready" {diskIssue=true};status("Ошибка записи. Проверь свободное место и повтори сохранение.") }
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
