// Compiled only on the macOS builder, never included in the app.
private func verifyChannel() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer {try? FileManager.default.removeItem(at:dir)}
    let sample=try Data(contentsOf:URL(fileURLWithPath:"iPhone/Game/index.html"))
    let info=try JSONDecoder().decode(Pack.self,from:Data(contentsOf:URL(fileURLWithPath:"iPhone/stable.json")))
    precondition(info.validate(sample))
    var bad=sample
    bad[sample.count/2] ^= 1
    precondition(!info.validate(bad))
    precondition(!info.validate(sample.dropLast()))
    for invalid in ["../../test","",String(repeating:"A",count:64)] {
        let p=Pack(build:info.build,bridge:1,version:info.version,bytes:info.bytes,sha256:invalid)
        precondition(!p.legal)
    }
    precondition(!Pack(build:info.build,bridge:2,version:info.version,bytes:info.bytes,sha256:info.sha256).legal)
    print("PASS exact feed marker, hash, byte limits, bridge and path rejection")
    func manager(_ leaf:String)->Updater {
        Updater(folder:dir.appendingPathComponent(leaf),embedded:info.build-1,version:"embedded")
    }
    func stage(_ u:Updater) throws {
        let target=u.root.appendingPathComponent(info.sha256).appendingPathComponent("index.html")
        try Updater.prepare(info,sample,at:target)
        try u.enqueue(info)
    }
    let first=manager("A")
    try stage(first)
    var snapshots=0
    _=first.boot(allowTrial:true){snapshots+=1}
    precondition(first.state.active==nil && first.state.trial==info && snapshots==1)
    let restarted=manager("A")
    _=restarted.boot(allowTrial:true){}
    precondition(restarted.runningPack==nil && restarted.state.trial==nil)
    do {try restarted.enqueue(info);fatalError("replayed failed update")} catch PatchError.stale {}
    print("PASS interrupted boot and replay guard")
    let safe=manager("B")
    try stage(safe)
    _=safe.boot(allowTrial:true){throw PatchError.disk}
    precondition(safe.state.pending==info && safe.runningPack==nil)
    try safe.toggle()
    _=safe.boot(allowTrial:true){}
    precondition(safe.runningPack==nil && !safe.state.automatic)
    _=safe.boot(allowTrial:true,force:true){}
    try safe.ready()
    precondition(safe.state.active==info && safe.state.trial==nil)
    let offline=manager("B")
    _=offline.boot(allowTrial:true){}
    precondition(offline.runningPack==info)
    try offline.revert()
    _=offline.boot(allowTrial:false){}
    precondition(offline.runningPack==nil)
    print("PASS disk failure, manual apply, offline relaunch, rollback")
}
try verifyChannel()
