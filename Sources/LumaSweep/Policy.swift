import Foundation
import Darwin

// Both discovery and cleanup use this policy. UI labels are never authorization.
struct Policy {
    let layout: HomeLayout
    let criteria: Criteria
    var now = Date()

    private static let blockedDirs: Set<String> = [
        "backup", "archives.xcarchive", "library", "system", "applications", "users", "private", "volumes", "network",
        "bin", "sbin", "usr", "etc", "var", "dev", "cores", "opt",
        "icloud drive", "mobile documents", "cloudstorage", "dropbox", "onedrive",
        "google drive", "backups.backupdb", "backups", "time machine backups",
        "mail", "messages", "photos library", "keychains", "cookies", "passwords",
        "wallets", "node_modules", "mobilebackup", "mobilesync", "containers", "group containers"
    ]
    private static let protectedExtensions: Set<String> = [
        "xcarchive","xcresult","xcassets","backupdb","timemachine","app","bundle","plugin","framework","kext","appex","xpc","prefpane","rtfd",
        "photoslibrary","photolibrary","aplibrary","imovielibrary","fcpbundle","logicx",
        "sparsebundle","sparseimage","backupbundle","pvm","vmwarevm","vmdk","vdi","vm",
        "xcodeproj","xcworkspace","playground","band","pages","numbers","key",
        "p8","p12","pfx","pem","ppk","jks","keytab","cer","crt","gpg","asc","keystore","keychain","keychain-db",
        "kdbx","1pux","vault","wallet","ovpn","mobileprovision","mobileconfig",
        "sqlite","sqlite3","db","db3","realm","mdb","sql","bak","bkp","backup","alias","icloud",
        "lock","lck","partial","crdownload","download","part","webloc","bookmark"
    ]
    private static let archiveExtensions: Set<String> = [
        "zip","7z","tar","rar","gz","gzip","xz","bz2","bzip2","tgz","zst","zstd","lz4","lzma"
    ]
    private static let documents: Set<String> = [
        "txt","rtf","pdf","doc","docx","odt","xls","xlsx","csv","ppt","pptx","md",
        "jpg","jpeg","heic","png","raw","tiff","mov","mp4","m4a","wav","mp3","psd",
        "zip","7z","tar","rar","swift","py","js","sh","json","xml","plist","yaml","yml"
    ]
    static func safeName(_ name: String) -> Bool {
        let s = name.lowercased()
        guard !s.isEmpty, !s.hasPrefix("."), !s.contains("/"),
              s.rangeOfCharacter(from: .controlCharacters) == nil,
              !s.hasPrefix("com.apple."), s != "com.apple", !s.hasPrefix("apple."),
              !s.hasPrefix("onedrive - "), !s.hasPrefix("dropbox ("),
              !s.hasPrefix("id_rsa"), !s.hasPrefix("id_ed25519"), !s.hasPrefix("id_ecdsa"), !s.hasPrefix("id_dsa"),
              !s.hasSuffix("-wal"), !s.hasSuffix("-shm"), !s.hasSuffix("-journal"),
              !blockedDirs.contains(s)
        else { return false }
        // A backup can be a directory such as “Phone Backups” or “ProjectBackups”,
        // as well as an archive with a date suffix. Avoid regex work on ordinary names.
        if s.contains("backup"), s.range(of:"backups?([^a-z]|$)",options:.regularExpression) != nil { return false }
        var original = s as NSString
        var ext = original.pathExtension
        while archiveExtensions.contains(ext) {
            original = original.deletingPathExtension as NSString
            ext = original.pathExtension
        }
        return !protectedExtensions.contains(ext)
    }

    func relative(_ path: String, to root: String) -> [String]? {
        guard path.hasPrefix(root + "/") else { return nil }
        let pieces = path.dropFirst(root.count + 1).split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        return !pieces.isEmpty && pieces.allSatisfy(Self.safeName) ? pieces : nil
    }

    func validFolder(_ path: String) -> Bool {
        relative(path, to: layout.home) != nil
    }

    enum Area {
        case caches, logs, preferences, agents, personal
    }

    // The scanner has validated the root, each component and the descriptor chain
    // already. Cleanup still revalidates the full path through classify(_:_:).
    func eligible(_ stamp: Fingerprint) -> Bool {
        stamp.regular && !stamp.restricted && stamp.links == 1 && stamp.uid == getuid() &&
            stamp.size > 0 && stamp.mode & 0o6111 == 0 && stamp.date <= now
    }

    func classifyCheckedFile(_ name: String, _ stamp: Fingerprint, in area: Area) -> Kind? {
        let age = now.timeIntervalSince(stamp.date) / 86400
        let ext = (name as NSString).pathExtension.lowercased()
        switch area {
        case .caches:
            if ["temp", "tmp"].contains(ext), age >= 2 { return .temp }
            // Compressed caches may wrap personal documents or entire folders.
            // Recognized rotated logs remain eligible under the separate log rule.
            if age >= 7, !Self.documents.contains(ext), !Self.archiveExtensions.contains(ext) { return .cache }
        case .logs:
            let lower = name.lowercased()
            if age >= 7, ["ips","log","crash","hang","spin"].contains(ext) ||
                lower.hasSuffix(".log.gz") || (lower.contains(".log.") && Int(ext) != nil) { return .logs }
        case .preferences:
            guard ext == "plist" else { return nil }
            let key = (name.lowercased() as NSString).deletingPathExtension
            if key.split(separator: ".").count >= 3,
               key.range(of: "^[a-z0-9-]+(\\.[a-z0-9-]+){2,}$", options: .regularExpression) != nil {
                return .leftover
            }
        case .agents:
            if ext == "plist" { return .agent }
        case .personal:
            if ["dmg", "pkg", "xip"].contains(ext), age >= 7 { return .installer }
            let big = stamp.size >= Int64(criteria.megabytes) * 1_000_000
            let old = age >= Double(criteria.days)
            if big && old { return .both }
            if big { return .large }
            if old { return .old }
        }
        return nil
    }

    func classify(_ path: String, _ stamp: Fingerprint) -> Kind? {
        guard eligible(stamp) else { return nil }
        let name = (path as NSString).lastPathComponent
        if criteria.deep, now.timeIntervalSince(stamp.date) >= 30 * 86400,
           ["o","pcm","dia","swiftmodule","swiftdeps","d","pch","indexstore","swiftinterface"].contains((name as NSString).pathExtension.lowercased()),
           developerRoot(path) != nil { return .generated }
        let area: Area
        if relative(path, to: layout.caches) != nil { area = .caches }
        else if relative(path, to: layout.logs) != nil { area = .logs }
        else if relative(path, to: layout.preferences)?.count == 1 { area = .preferences }
        else if relative(path, to: layout.agents)?.count == 1 { area = .agents }
        else if let folder = criteria.folder, validFolder(folder), relative(path, to: folder) != nil { area = .personal }
        else { return nil }
        return classifyCheckedFile(name,stamp,in:area)
    }

    func developerRoot(_ path: String) -> String? {
        if let parts = relative(path, to: layout.derived), parts.count >= 2 {
            if parts[0] == "ModuleCache.noindex" { return layout.derived }
            if parts.count >= 4, parts[1] == "Build", parts[2] == "Intermediates.noindex" { return layout.derived }
        }
        if relative(path, to: layout.xcache) != nil { return layout.xcache }
        return nil
    }

    func personalCandidate(_ path: String, _ st: Fingerprint) -> Bool {
        guard criteria.compare, st.size > Int64(criteria.minimumKB) * 1000,
              let root = criteria.folder, validFolder(root), relative(path, to: root) != nil else { return false }
        return eligible(st)
    }

    func explanation(_ kind: Kind) -> String {
        switch kind {
        case .cache: return "Cached for at least 7 days. Apps may download or rebuild this file. Check for offline data."
        case .temp: return "Temporary cache file unchanged for 2 days or more. Check for unfinished work first."
        case .logs: return "Diagnostic log unchanged for 7 days or more. Keep it if you’re troubleshooting."
        case .leftover: return "No installed app matched this preference filename. Helpers and external apps can be missed. Settings are protected."
        case .installer: return "Installer or disk image at least 7 days old. Keep it if it’s mounted or your only copy."
        case .large: return "At least \(criteria.megabytes) MB in your chosen folder. Size alone doesn’t mean it’s unused."
        case .old: return "Unmodified for at least \(criteria.days) days. Last opened may be more recent."
        case .both: return "At least \(criteria.megabytes) MB and unmodified for \(criteria.days)+ days. Check the original before moving."
        case .generated: return "Generated Xcode output unchanged for 30 days. Quit Xcode and stop builds before moving it. It may need rebuilding."
        case .machineCache: return "Shared system cache. Another user or a system service may depend on it. Inventory only."
        case .machineLog: return "Shared diagnostic logs. Retain them for troubleshooting. System data stays protected."
        case .builds: return "Derived build output, indexes or dependencies. This project folder is protected. Only eligible stale artifacts are listed separately."
        case .modules: return "Xcode compiler or module cache. Shared build state is protected."
        case .languages: return "Localization outside the preferred language list. Installed app resources are protected to preserve signatures."
        case .backups: return "Local device backup. Age cannot establish whether it is replaceable. Manage backups in Finder."
        case .archives: return "Xcode archive may contain release symbols and signed builds. Manage in Organizer."
        case .broken: return "This preference file could not be parsed as a property list. It may use a private format. Keep it for review."
        case .support: return "No installed app matches this bundle-style support directory. It can contain personal data or helper settings."
        case .damagedAgent: return "This launch configuration is invalid or points to a missing application. Inspect it in Finder."
        case .duplicate: return "Equal file data verified byte for byte. Names and metadata may differ."
        case .similar: return "Similar color and structure in locally decoded previews. Inspect both originals before deciding."
        case .agent: return "User launch agent configuration. Its presence doesn’t prove it runs at login. Manage permissions in System Settings."
        }
    }
}
