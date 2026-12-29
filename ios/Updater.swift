import CryptoKit

// The only release authority is this project's HTTPS Pages origin. A manifest
// cannot supply a host, redirect, relative path, native executable or archive.
private let releaseRoot = URL(string: "https://maksim223567.github.io/phantom/ios-feed/")!
private enum PatchError: Error { case incompatible, badPackage, disk, stale }

private struct Pack: Codable, Equatable {
    let build: Int
    let bridge: Int
    let version: String
    let bytes: Int
    let sha256: String
    var legal: Bool {
        (57000...2147483646).contains(build) && bridge == 1 &&
        (1024...48*1024*1024).contains(bytes) &&
        version.range(of: #"\A[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\z"#, options:.regularExpression) != nil &&
        sha256.utf8.count == 64 && sha256.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
    func validate(_ data: Data) -> Bool {
        guard legal, data.count == bytes,
              data.prefix(1024*1024).range(of:Data("<meta name=\"phantom-game\" content=\"1/\(build)/\(version)\">".utf8)) != nil,
              data.suffix(7) == Data("</html>".utf8) else { return false }
        let hash = SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
        return hash == sha256
    }
}

// One bounded download per instance. Redirects and mismatched response sizes fail closed.
private final class Fetch: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let limit: Int
    private var data = Data()
    private var accepted = false
    private let done: (Data?) -> Void
    init(limit:Int, done:@escaping (Data?)->Void) { self.limit = limit; self.done = done }
    func get(_ leaf:String) {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.httpCookieStorage = nil
        c.urlCredentialStorage = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.timeoutIntervalForRequest = limit < 4096 ? 8 : 18
        c.timeoutIntervalForResource = limit < 4096 ? 12 : 100
        let session = URLSession(configuration:c,delegate:self,delegateQueue:nil)
        let url = releaseRoot.appendingPathComponent(leaf)
        session.dataTask(with:url).resume()
        session.finishTasksAndInvalidate()
    }
    func urlSession(_ session:URLSession, task:URLSessionTask, willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest, completionHandler:@escaping (URLRequest?)->Void) { completionHandler(nil) }
    func urlSession(_ session:URLSession, dataTask:URLSessionDataTask, didReceive response:URLResponse,
                    completionHandler:@escaping (URLSession.ResponseDisposition)->Void) {
        accepted = (response as? HTTPURLResponse)?.statusCode == 200 && response.expectedContentLength <= Int64(limit)
        completionHandler(accepted ? .allow : .cancel)
    }
    func urlSession(_ session:URLSession, dataTask:URLSessionDataTask, didReceive chunk:Data) {
        guard accepted, chunk.count <= limit-data.count else { accepted=false; dataTask.cancel(); return }
        data.append(chunk)
    }
    func urlSession(_ session:URLSession, task:URLSessionTask, didCompleteWithError error:Error?) {
        done(accepted && error == nil ? data : nil)
    }
}

private struct Channel: Codable {
    var active:Pack?
    var previous:Pack?
    var pending:Pack?
    var trial:Pack?
    var automatic = true
    var highest = 0
}

private final class Updater {
    private(set) var state = Channel()
    private(set) var busy = false
    private(set) var note = ""
    var changed: (() -> Void)?
    let root:URL
    let embedded:Int
    let version:String
    private var stateURL:URL { root.appendingPathComponent("channel.json") }
    private var builtIn:URL { Bundle.main.bundleURL.appendingPathComponent("Game/index.html") }
    private(set) var runningPack:Pack?
    var display:String { runningPack?.version ?? version }
    var info:[String:Any] {
        let queued = state.pending?.version ?? ""
        let status = (!busy && !queued.isEmpty) ? "Версия \(queued) загружена. " + (state.automatic ? "Запустится при новом открытии приложения." : "Нажми «Применить».") : note
        return ["version":display, "text":status, "checking":busy, "auto":state.automatic,
                "pending":queued,"previous":state.active == nil ? "" : (state.previous?.version ?? version)]
    }
    init(folder:URL, embedded:Int, version:String) {
        self.root=folder.appendingPathComponent("GameUpdates",isDirectory:true)
        self.embedded=embedded
        self.version=version
        if let data=try? Data(contentsOf:stateURL),let old=try? JSONDecoder().decode(Channel.self,from:data) {
            state=old
        }
    }
    private func put(_ next:Channel) throws {
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        try JSONEncoder().encode(next).write(to:stateURL,options:.atomic)
        state=next
    }
    private func path(_ p:Pack)->URL {
        root.appendingPathComponent(p.sha256,isDirectory:true).appendingPathComponent("index.html")
    }
    private func good(_ item:Pack?)->Pack? {
        guard let p=item,p.legal,p.build>embedded,let data=try? Data(contentsOf:path(p),options:.mappedIfSafe),p.validate(data) else {return nil}
        return p
    }
    private func trim() {
        let keep = Set([state.active,state.previous,state.trial,state.pending].compactMap{$0?.sha256})
        for leaf in (try? FileManager.default.contentsOfDirectory(atPath:root.path)) ?? [] {
            if leaf.count==64 && leaf.allSatisfy({ $0.isHexDigit }) && !keep.contains(leaf) {
                try? FileManager.default.removeItem(at:root.appendingPathComponent(leaf))
            }
        }
    }
    func boot(allowTrial:Bool, force:Bool=false, snapshot:()throws->Void)->URL {
        var next=state
        var rejected = next.trial != nil
        next.trial=nil
        // Recover interrupted launches before trusting an update again.
        if next.active != nil && good(next.active) == nil {
            next.active=good(next.previous); next.previous=nil; rejected=true
        }
        if next.pending != nil && good(next.pending) == nil { next.pending=nil; rejected=true }
        if let p=next.pending, p.build <= (next.active?.build ?? embedded) { next.pending=nil }
        if rejected { note="Вернули рабочую версию. Прогресс сохранён." }
        do {
            if allowTrial && !rejected && (next.automatic || force),let p=next.pending {
                try snapshot()
                next.trial=p
                next.pending=nil
            }
            if next != state { try put(next) }
            runningPack=next.trial ?? next.active
        } catch {
            note="Не удалось подготовить обновление. Проверь свободное место."
            runningPack=good(state.active)
        }
        if !busy { trim() }
        return runningPack.map(path) ?? builtIn
    }
    func ready() throws {
        if let trial=state.trial, runningPack == trial {
            var next=state
            next.previous=state.active
            next.active=trial
            next.trial=nil
            try put(next)
            trim()
            note="Обновление установлено."
        }
        if note.isEmpty { note=state.automatic ? "Игра на устройстве" : "Автообновления выключены" }
    }
    func revert() throws {
        guard state.active != nil, state.trial == nil, !busy else { throw PatchError.stale }
        var next=state
        next.active=good(next.previous); next.previous=nil; next.pending=nil
        try put(next)
        note="Восстановлена предыдущая версия."
    }
    func toggle() throws {
        var next=state
        next.automatic.toggle()
        try put(next)
        if !busy {note=state.automatic ? "Автообновления включены" : "Автообновления выключены"}
        changed?()
    }
    private func report(_ s:String, checking:Bool=false) {
        note=s; busy=checking; changed?()
    }
    private var floor:Int { max(embedded,state.highest,state.active?.build ?? 0,state.pending?.build ?? 0) }
    static func prepare(_ p:Pack,_ data:Data,at target:URL) throws {
        guard p.validate(data) else { throw PatchError.badPackage }
        try FileManager.default.createDirectory(at:target.deletingLastPathComponent(),withIntermediateDirectories:true)
        try data.write(to:target,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
        guard p.validate(try Data(contentsOf:target,options:.mappedIfSafe)) else { throw PatchError.disk }
    }
    func enqueue(_ p:Pack) throws {
        guard p.legal,p.build>floor else {throw PatchError.stale}
        var next=state
        next.pending=p
        next.highest=p.build
        try put(next)
        trim()
    }
    func check(manual:Bool) {
        if busy || state.trial != nil || (!manual && !state.automatic) { return }
        report("Проверяем обновления…",checking:true)
        Fetch(limit:2048) { data in
            DispatchQueue.main.async {
                guard let data=data, let p=try? JSONDecoder().decode(Pack.self,from:data) else {
                    self.report("Нет связи с сервером. Можно играть офлайн.");return
                }
                guard p.legal else {
                    self.report(p.bridge != 1 ? "Для этой версии нужен новый IPA." : "Некорректный ответ сервера.");return
                }
                guard p.build>self.floor else {
                    self.report(p.build > (self.state.active?.build ?? self.embedded) ? "Эта сборка отложена после отката." : "Установлена актуальная версия.");return
                }
                if !manual && !self.state.automatic { self.report("Автообновления выключены");return }
                self.report("Загрузка \(p.version) · \((p.bytes+999999)/1000000) МБ",checking:true)
                let target=self.path(p)
                Fetch(limit:p.bytes) { bytes in
                    // URLSession runs this on its serial background delegate queue.
                    guard let bytes=bytes else {
                        DispatchQueue.main.async {self.report("Загрузка прервана. Игра доступна офлайн.")}
                        return
                    }
                    do {try Updater.prepare(p,bytes,at:target)}
                    catch {
                        DispatchQueue.main.async {self.report("Пакет не прошёл проверку или не хватило места.")}
                        return
                    }
                    DispatchQueue.main.async {
                        if !manual && !self.state.automatic {self.trim(); self.report("Автообновления выключены");return}
                        do {
                            try self.enqueue(p)
                            self.report("Обновление готово.")
                        } catch { self.report("Не удалось проверить или записать пакет. Старая версия сохранена.") }
                    }
                }.get(p.sha256+".txt")
            }
        }.get("stable.json")
    }
}
extension Channel: Equatable {}
