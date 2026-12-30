import AppKit
import Foundation
import Darwin

enum Guardrails {
    static func project(_ fd: Int32, cancelled: () -> Bool = { Task.isCancelled }) throws -> Bool {
        for marker in [
            ".git", ".hg", ".svn", "Package.swift", "package.json", "Cargo.toml", "go.mod", "pyproject.toml",
            "pom.xml", "build.gradle", "build.gradle.kts", "settings.gradle.kts", "pubspec.yaml",
            "project.godot", "Podfile", "CMakeLists.txt", ".idea", "composer.json", "Gemfile"
        ] {
            var st = stat()
            if fstatat(fd,marker,&st,AT_SYMLINK_NOFOLLOW) == 0 { return true }
            if errno != ENOENT { throw SafeFS.failure() }
        }
        let copy = openat(fd,".",O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard copy >= 0 else { throw SafeFS.failure() }
        guard let directory = fdopendir(copy) else { close(copy); throw SafeFS.failure() }
        defer { closedir(directory) }
        while true {
            if cancelled() { throw CancellationError() }
            errno = 0
            guard let p = readdir(directory) else {
                if errno != 0 { throw SafeFS.failure() }
                return false
            }
            var val = p.pointee
            guard val.d_type == DT_DIR || val.d_type == DT_UNKNOWN else { continue }
            let n = Int(val.d_namlen)
            let s = withUnsafeBytes(of:&val.d_name) { String(decoding:$0.prefix(n),as:UTF8.self).lowercased() }
            if s.hasSuffix(".xcodeproj") || s.hasSuffix(".xcworkspace") { return true }
        }
    }

    static func developerBusy() -> Bool {
        if !NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.dt.Xcode").isEmpty { return true }
        // Examine only process names. No arguments or environment data are collected.
        var query = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var length = 0
        guard sysctl(&query,3,nil,&length,nil,0) == 0, length > 0 else { return true }
        let stride = MemoryLayout<kinfo_proc>.stride
        var entries = Array(repeating:kinfo_proc(), count:length/stride+64)
        length = entries.count*stride
        let status = entries.withUnsafeMutableBytes { sysctl(&query,3,$0.baseAddress,&length,nil,0) }
        guard status == 0 else { return true }
        for var p in entries.prefix(length/stride) {
            let command = withUnsafeBytes(of:&p.kp_proc.p_comm) { String(decoding:$0.prefix(while:{ $0 != 0 }),as:UTF8.self) }
            if ["Xcode","xcodebuild","swift-build","swift-frontend","clang","XCBBuildService","swift-driver","swiftc"].contains(command) { return true }
        }
        return false
    }
}

struct Inventory {
    private struct FileIdentity: Hashable { let device: dev_t; let inode: ino_t }
    let policy: Policy
    let device: dev_t
    let appFound: (String) -> Bool
    let cancelled: () -> Bool
    let progress: (ProgressUpdate) -> Void
    var preferred = Locale.preferredLanguages
    var busy: () -> Bool = Guardrails.developerBusy
    private var home: HomeLayout { policy.layout }

    // A dedicated Space Lens walk never runs cleanup discovery, plist reads,
    // duplicate detection or image decoding, even if those settings are on.
    static func folderMap(_ path: String, layout: HomeLayout,
                          cancelled: @escaping () -> Bool = { Task.isCancelled },
                          progress: @escaping (ProgressUpdate) -> Void = { _ in }) throws -> Report {
        let policy = Policy(layout:layout,criteria:Criteria(deep:false,compare:false))
        let device = try SafeFS.checkMapFolder(path,policy:policy,cancelled:cancelled)
        var report = Report()
        let walker = StorageWalker(home:layout,device:device,cancelled:cancelled,progress:progress)
        try walker.run([path],into:&report)
        return report
    }

    // Only cleanup inventory uses eligibility filters. Storage measurement is separate.
    func collect(report: inout Report) throws -> [Entry] {
        var entries: [Entry] = []
        var notes: [Notice] = []
        var issueCount = 0
        var count = report.visited
        var map = ScanMap(report.space,enabled:!policy.criteria.wideMap)
        report.space = SpaceIndex()
        var last = Date.distantPast
        var stale = [Entry]()
        // A folder row is meaningful on its own even when another folder
        // shares a file with it. The overview counts that file once overall.
        var lastRowForLink = [FileIdentity: Int]()
        var rowNumber = 0
        let threshold = policy.now.addingTimeInterval(-30*86400)
        var phase = ""
        var protectedProject = false
        var rootBlocked = false
        var staleLimited = false
        func warn(_ path: String,_ message: String) {
            issueCount += 1
            if notes.count < 150 { notes.append(Notice(path:path,message:message)) }
        }

        func children(_ path: String, depth: Int = 0, optional: Bool = false,
                      checkProject: Bool = false, checkRoot: Bool = false,
                      body: (String,Fingerprint,ino_t,String) throws -> Void) throws {
            if cancelled() { throw CancellationError() }
            guard depth < 64 else { warn(path,"Depth limit reached."); return }
            let fd: Int32
            do { fd = try SafeFS.openPath(path,directory:true) }
            catch let e as POSIXError where optional && e.code == .ENOENT { return }
            catch { warn(path,error.localizedDescription); return }
            guard let stream = fdopendir(fd) else { warn(path,SafeFS.failure().localizedDescription); close(fd); return }
            defer { closedir(stream) }
            let base = try SafeFS.info(fd)
            guard base.device == device || path.hasPrefix(home.machine + "/System/") else { return }
            if checkRoot || checkProject {
                do {
                    let marked = try Guardrails.project(fd,cancelled:cancelled)
                    if checkRoot { rootBlocked = marked }
                    if checkProject && marked { protectedProject = true }
                } catch is CancellationError { throw CancellationError() }
                catch {
                    // Incomplete access must prevent any moves under this tree.
                    if checkRoot { rootBlocked = true }
                    if checkProject { protectedProject = true }
                    warn(path,error.localizedDescription)
                }
            }
            while true {
                if cancelled() { throw CancellationError() }
                errno = 0
                guard let ptr = readdir(stream) else {
                    if errno != 0 { warn(path,SafeFS.failure().localizedDescription) }
                    break
                }
                var val = ptr.pointee
                let n = Int(val.d_namlen)
                guard let name = withUnsafeBytes(of:&val.d_name,{String(bytes:$0.prefix(n),encoding:.utf8)}),
                      !name.contains("/"), name.rangeOfCharacter(from:.controlCharacters) == nil else {
                    if checkProject { protectedProject = true }
                    continue
                }
                if name == "." || name == ".." { continue }
                if !checkProject && name.hasPrefix(".") { continue }
                let location = SafeFS.childPath(name, in: path)
                do {
                    let st = try SafeFS.child(name,in:fd)
                    guard st.device == base.device, (st.regular || st.directory),
                          st.flags & UInt32(SF_DATALESS | UF_HIDDEN | UF_DATAVAULT) == 0 else {
                        if checkProject { protectedProject = true }
                        continue
                    }
                    // Never suggest a stale sibling when hidden work is recent or
                    // a hidden subtree cannot be checked. Don't descend into it.
                    if name.hasPrefix(".") {
                        if st.directory || st.date > threshold { protectedProject = true }
                        continue
                    }
                    count += 1
                    if count % 512 == 0, Date().timeIntervalSince(last) > 0.15 {
                        last = Date()
                        progress(ProgressUpdate(label:phase,visited:count,location:path))
                    }
                    try body(location,st,base.inode,name)
                } catch is CancellationError { throw CancellationError() }
                catch { warn(location,error.localizedDescription) }
            }
        }

        let isBusy = busy()
        func measure(_ path: String, _ st: Fingerprint, _ parent: ino_t, in directory: String, root: String,
                     depth: Int, developer: Bool, latest: inout Date) throws -> Int64 {
            latest = max(latest,st.date)
            let eligibleTree = developer && !isBusy && !rootBlocked && !protectedProject && latest <= threshold
            if st.regular {
                if st.links > 1 {
                    let link = FileIdentity(device: st.device, inode: st.inode)
                    if let prior = lastRowForLink.updateValue(rowNumber, forKey: link) {
                        return prior == rowNumber ? 0 : st.size
                    }
                }
                map.add(path,in:directory,size:st.size,root:root)
                if eligibleTree && policy.classify(path,st) == .generated {
                    if stale.count < 20_000 {
                        stale.append(Entry(path:path,kind:.generated,reason:policy.explanation(.generated),stamp:st,parent:parent))
                    } else { staleLimited = true }
                }
                return st.size
            }
            var total: Int64 = 0
            try children(path,depth:depth,checkProject:eligibleTree) { child,info,p,_ in
                total += try measure(child,info,p,in:path,root:root,depth:depth+1,developer:developer,latest:&latest)
            }
            return total
        }

        func summarize(_ path: String, _ st: Fingerprint, _ parent: ino_t, kind: Kind, root: String) throws {
            rowNumber += 1
            let dev = kind == .builds || kind == .modules
            var latest = Date.distantPast
            let start = stale.count
            let failures = notes.count
            protectedProject = false
            let directory = st.regular ? (path as NSString).deletingLastPathComponent : root
            let size = try measure(path,st,parent,in:directory,root:root,depth:0,developer:dev,latest:&latest)
            let active = latest > threshold || isBusy || protectedProject || rootBlocked || failures != notes.count || notes.count == 150
            if active { stale.removeLast(stale.count-start) }
            guard size > 0 else { return }
            var reason = policy.explanation(kind)
            if dev && active { reason += " Project markers, recent activity, build tools or incomplete access prevent cleanup." }
            entries.append(Entry(path:path,kind:kind,reason:reason,stamp:st,parent:parent,measured:size))
        }

        let roots: [(String,Kind)] = [
            (home.caches,.machineCache),(home.logs,.machineLog),
            (home.machine+"/Library/Caches",.machineCache),(home.machine+"/System/Library/Caches",.machineCache),
            (home.machine+"/Library/Logs",.machineLog),(home.machine+"/private/var/log",.machineLog),
            (home.derived,.builds),(home.xcache,.modules),(home.developer+"/Archives",.archives),
            (home.backup,.backups),(home.support,.support)]
        for (root,kind) in roots {
            phase = kind.rawValue
            progress(ProgressUpdate(label:phase,visited:count,location:root))
            rootBlocked = false
            try children(root,optional:true,checkRoot:kind == .builds || kind == .modules) { path,st,p,name in
                if root == home.caches || root == home.logs {
                    guard name.lowercased().hasPrefix("com.apple."), path != home.xcache else { return }
                }
                if kind == .support {
                    guard st.directory, name.range(of:"^[a-zA-Z0-9-]+(\\.[a-zA-Z0-9-]+){2,}$",options:.regularExpression) != nil,
                          !name.lowercased().hasPrefix("com.apple."), !appFound(name) else { return }
                }
                if kind == .backups && !st.directory { return }
                if kind == .archives && st.directory && !name.hasSuffix(".xcarchive") {
                    try children(path) { child,info,par,_ in
                        if child.hasSuffix(".xcarchive") { try summarize(child,info,par,kind:.archives,root:root) }
                    }
                    return
                }
                if (kind == .builds || kind == .modules) && st.regular && !rootBlocked && !isBusy &&
                    stale.count < 20_000 && policy.classify(path,st) == .generated {
                    // Do not list an aggregate and a selectable item at the same path.
                    stale.append(Entry(path:path,kind:.generated,reason:policy.explanation(.generated),stamp:st,parent:p))
                    map.add(path,in:root,size:st.size,root:root)
                    return
                }
                let group: Kind = kind == .builds && name == "ModuleCache.noindex" ? .modules : kind
                try summarize(path,st,p,kind:group,root:root)
            }
        }

        rootBlocked = false
        phase = "Language Files"
        let languages = Set(preferred.map { $0.lowercased().prefix(while:{ $0 != "-" && $0 != "_" }).description } + ["en","english","base","default"])
        for apps in [home.machine+"/Applications", home.home+"/Applications"] {
            try children(apps,optional:true) { app,st,_,_ in
                guard st.directory && app.hasSuffix(".app") else { return }
                try children(app+"/Contents/Resources",optional:true) { path,folder,p,_ in
                    guard folder.directory, path.hasSuffix(".lproj") else { return }
                    let identifier = ((path as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased()
                    let base = String(identifier.prefix(while:{ $0 != "-" && $0 != "_" }))
                    if !languages.contains(base) { try summarize(path,folder,p,kind:.languages,root:app) }
                }
            }
        }
        report.space = map.finish()
        report.visited = count
        for issue in notes { report.warn(issue.path,issue.message) }
        report.problemCount += issueCount - notes.count
        if policy.criteria.wideMap {
            let areas = [home.home,home.machine + "/Applications",home.machine + "/Library",home.machine + "/System/Applications",home.machine + "/opt",home.machine + "/usr/local"]
            let walker = StorageWalker(home:home,device:device,cancelled:cancelled,progress:progress)
            try walker.run(areas,into:&report)
        }
        if staleLimited { report.warn(home.derived,"At most 20,000 generated artifacts are shown.") }
        return entries + stale
    }

    func checkPlist(_ path: String, _ st: Fingerprint, agent: Bool) throws -> Kind? {
        guard st.size <= 2_000_000 else { return nil }
        let data = try CheckedRead.data(path,st,limit:2_000_000)
        guard let plist = try? PropertyListSerialization.propertyList(from:data,options:[],format:nil) else {
            return agent ? .damagedAgent : .broken
        }
        if agent {
            guard let values = plist as? [String:Any], values["Label"] as? String != nil else { return .damagedAgent }
            let program = (values["Program"] as? String) ?? (values["ProgramArguments"] as? [String])?.first
            if let program, program.hasPrefix("/Applications/"), !program.contains("/../"),
               !FileManager.default.fileExists(atPath:home.machine + program) { return .damagedAgent }
        }
        return nil
    }
}
