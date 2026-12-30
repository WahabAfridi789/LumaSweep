import SwiftUI
import CryptoKit
import Darwin

struct AppRelease {
    static let repository = "https://github.com/WahabAfridi789/LumaSweep/releases"
    static let endpoint = URL(string: "https://api.github.com/repos/WahabAfridi789/LumaSweep/releases/latest")!
    static let pinnedKey = "kTGlAHGg2FIpSN+6a/bSm4+yiQ5BoYYIpYGnjBllX3Y="
    static let maximum = 64 * 1024 * 1024
    let version: String
    let notes: String
    let size: Int
    var name: String { "LumaSweep-\(version)-arm64.dmg" }
    var installer: URL { URL(string: "\(Self.repository)/download/v\(version)/\(name)")! }

    static func components(_ version: String) throws -> [Int] {
        let fields = version.split(separator: ".", omittingEmptySubsequences: false)
        guard fields.count == 3 else { throw SweepError("Unsupported version.") }
        return try fields.map {
            guard $0.count <= 8, let n = Int($0), n >= 0, String(n) == $0 else {
                throw SweepError("Invalid version number.")
            }
            return n
        }
    }

    func newer(than installed: String) throws -> Bool {
        try Self.components(installed).lexicographicallyPrecedes(Self.components(version))
    }

    static func decode(_ data: Data) throws -> Self {
        struct Metadata: Decodable {
            struct Asset: Decodable { let name: String; let size: Int }
            let tag_name: String
            let body: String?
            let draft, prerelease: Bool
            let assets: [Asset]
        }
        let meta = try JSONDecoder().decode(Metadata.self, from: data)
        guard meta.tag_name.first == "v", !meta.draft, !meta.prerelease else {
            throw SweepError("This release isn’t a stable version.")
        }
        let version = String(meta.tag_name.dropFirst())
        _ = try components(version)
        let name = "LumaSweep-\(version)-arm64.dmg"
        let downloads = meta.assets.filter { $0.name == name }
        let signatures = meta.assets.filter { $0.name == name + ".sig" }
        let size = downloads.count == 1 && signatures.count == 1 && signatures.first?.size == 64
            ? downloads[0].size : 0
        return Self(version: version, notes: String((meta.body ?? "").prefix(12_000)),
                    size: (1...maximum).contains(size) ? size : 0)
    }

    func verify(digest: SHA256.Digest, length: Int, signature: Data, key: String = Self.pinnedKey) throws {
        let sha = digest.map { String(format: "%02x", $0) }.joined()
        let message = Data("LumaSweep\n\(version)\n\(name)\n\(length)\n\(sha)\n".utf8)
        guard size > 0, size <= Self.maximum, length == size, signature.count == 64,
              let raw = Data(base64Encoded: key),
              let verifier = try? Curve25519.Signing.PublicKey(rawRepresentation: raw),
              verifier.isValidSignature(signature, for: message) else {
            throw SweepError("The installer failed signature verification. Nothing was opened.")
        }
    }
}

private final class GitHubRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        let url = request.url
        let allowed = task.originalRequest?.url?.host == "github.com" &&
            url?.scheme == "https" && url?.host == "release-assets.githubusercontent.com" &&
            url?.user == nil && url?.password == nil && (url?.port ?? 443) == 443
        completionHandler(allowed ? request : nil)
    }
}

struct VerifiedInstaller {
    let url: URL
    let stamp: Fingerprint

    func isCurrent() -> Bool {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        return (try? SafeFS.info(fd)) == stamp && stamp.regular && stamp.links == 1
    }
}

enum UpdateTransport {
    static func stagingFolder() throws -> URL {
        // macOS can spell the temp directory with /var, a symlink to /private/var.
        // Canonicalize only the system-owned prefix, never an installer leaf.
        guard let resolved = realpath(FileManager.default.temporaryDirectory.path, nil) else {
            throw SafeFS.failure()
        }
        defer { free(resolved) }
        return URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
            .appendingPathComponent("LumaSweep-" + UUID().uuidString, isDirectory: true)
    }

    // Use a separate, cookie-free session. Bound actual streamed bytes even for chunked responses.
    private static func read(_ url: URL, limit: Int, into file: FileHandle? = nil) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 180
        let session = URLSession(configuration: config, delegate: GitHubRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.setValue("LumaSweep", forHTTPHeaderField: "User-Agent")
        let (stream, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              response.expectedContentLength <= limit else { throw SweepError("GitHub couldn’t provide the requested release.") }
        var buffer = Data()
        var count = 0
        for try await byte in stream {
            guard count < limit else { throw SweepError("The response exceeded its size limit.") }
            buffer.append(byte)
            count += 1
            if count % 65536 == 0 {
                try Task.checkCancellation()
                if let file {
                    try file.write(contentsOf: buffer)
                    buffer.removeAll(keepingCapacity: true)
                }
            }
        }
        try Task.checkCancellation()
        if let file {
            try file.write(contentsOf: buffer)
            guard count == limit else { throw SweepError("The download was interrupted.") }
            return Data()
        }
        return buffer
    }

    static func latest() async throws -> AppRelease {
        try await AppRelease.decode(read(AppRelease.endpoint, limit: 512 * 1024))
    }

    static func download(_ release: AppRelease, installed: String) async throws -> VerifiedInstaller {
        guard try release.newer(than: installed), (1...AppRelease.maximum).contains(release.size) else {
            throw SweepError("A signed upgrade is unavailable.")
        }
        let signature = try await read(release.installer.appendingPathExtension("sig"), limit: 64)
        guard signature.count == 64 else { throw SweepError("Invalid signature file.") }
        let fm = FileManager.default
        let root = try stagingFolder()
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let dmg = root.appendingPathComponent(release.name)
        do {
            let fd = open(dmg.path, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW_ANY, 0o600)
            guard fd >= 0 else { throw SweepError("Unable to stage the installer.") }
            let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? output.close() }
            _ = try await read(release.installer, limit: release.size, into: output)
            try output.synchronize()
            try output.seek(toOffset: 0)
            let before = try SafeFS.info(fd)
            var hash = SHA256()
            var length = 0
            while let data = try output.read(upToCount: 131072), !data.isEmpty {
                try Task.checkCancellation()
                length += data.count
                guard length <= release.size else { throw SweepError("Unexpected installer size.") }
                hash.update(data: data)
            }
            try release.verify(digest: hash.finalize(), length: length, signature: signature)
            guard try SafeFS.info(fd) == before else { throw SweepError("The installer changed during verification.") }
            let flag = "0083;\(String(Int(Date().timeIntervalSince1970), radix: 16));LumaSweep;\(UUID().uuidString)"
            guard flag.withCString({ fsetxattr(fd, "com.apple.quarantine", $0, flag.utf8.count, 0, 0) }) == 0 else {
                throw SweepError("Unable to mark the installer as downloaded. Nothing was opened.")
            }
            let marked = try SafeFS.info(fd)
            guard marked.inode == before.inode, marked.device == before.device,
                  marked.modified == before.modified, marked.modifiedNS == before.modifiedNS,
                  marked.size == before.size, marked.links == 1 else { throw SweepError("Installer changed.") }
            return VerifiedInstaller(url: dmg, stamp: marked)
        } catch {
            unlink(dmg.path)
            rmdir(root.path)
            throw error
        }
    }
}

@MainActor final class UpdateCenter: ObservableObject {
    private let preferences: UserDefaults?
    private let enabled: Bool
    private var operation: Task<Void, Never>?
    private var automaticRequest = false
    @Published private(set) var busy = false
    @Published private(set) var latest: AppRelease?
    @Published private(set) var status: String?
    @Published private(set) var lastCheck: Date?
    @Published var automatic: Bool {
        didSet {
            preferences?.set(automatic, forKey: "checkForUpdates")
            if !automatic && automaticRequest { cancel() }
            if automatic { checkIfDue() }
        }
    }
    let installed = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "4.1.0"
    var available: Bool { (try? latest?.newer(than: installed)) == true }

    init(preferences: UserDefaults?, enabled: Bool) {
        self.enabled = enabled
        self.preferences = preferences
        automatic = preferences?.bool(forKey: "checkForUpdates") ?? false
        lastCheck = preferences?.object(forKey: "lastUpdateCheck") as? Date
    }

    func checkIfDue(now: Date = Date()) {
        guard automatic, now.timeIntervalSince(lastCheck ?? .distantPast) >= 86400 else { return }
        check(background: true)
    }

    func check(background: Bool = false) {
        guard enabled, !busy else { return }
        automaticRequest = background
        busy = true
        status = "Checking GitHub…"
        lastCheck = Date()
        preferences?.set(lastCheck, forKey: "lastUpdateCheck")
        operation = Task {
            defer { finish() }
            do {
                let result = try await UpdateTransport.latest()
                try Task.checkCancellation()
                let newer = try result.newer(than: installed)
                latest = result
                status = newer ? "LumaSweep \(result.version) is available." : "You’re up to date."
            } catch { status = Task.isCancelled ? "Check cancelled." : error.localizedDescription }
        }
    }

    static var supported: Bool {
        #if arch(arm64)
        return true
        #else
        return false
        #endif
    }

    func install() {
        guard Self.supported, enabled, !busy, available, let latest, latest.size > 0 else { return }
        busy = true
        status = "Downloading and checking the signature…"
        operation = Task {
            defer { finish() }
            do {
                let file = try await UpdateTransport.download(latest, installed: installed)
                guard !Task.isCancelled, file.isCurrent(), NSWorkspace.shared.open(file.url) else {
                    throw SweepError("The installer was not opened.")
                }
                status = "Signature verified. Quit LumaSweep, then drag the new app into Applications."
            } catch { status = Task.isCancelled ? "Download cancelled." : error.localizedDescription }
        }
    }

    func cancel() { operation?.cancel() }
    private func finish() { operation = nil; busy = false; automaticRequest = false }
}

struct UpdateIndicator: View {
    @ObservedObject var center: UpdateCenter
    @EnvironmentObject private var store: Store
    var body: some View {
        if center.available && !store.compact {
            Button { store.showTool(.updates) } label: {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(.mint)
                    .frame(width: 22, height: 21)
            }.help("Update available").accessibilityLabel("Update available")
        }
    }
}

struct UpdateSettingsRow: View {
    @EnvironmentObject private var store: Store
    @ObservedObject var center: UpdateCenter
    var body: some View {
        SettingRow("Software updates", center.available ? "A new version is available." : "Check GitHub and verify installer signatures.") {
            Button("Open Updates") { store.showTool(.updates) }
        }
    }
}

struct SoftwareUpdatesView: View {
    @ObservedObject var center: UpdateCenter
    let sample: Bool
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Software Updates").font(.system(size: 30, weight: .bold, design: .rounded))
                HStack(spacing: 18) {
                    Image(systemName: "arrow.down.app.fill").font(.system(size: 46)).foregroundStyle(.mint)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("LumaSweep \(sample ? "4.1.0" : center.installed)").font(.title2.bold())
                        Text(sample ? "You’re up to date." : center.status ?? "Check for stable releases from GitHub.")
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        if !sample, let last = center.lastCheck {
                            Text("Last attempt \(last.formatted())").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if center.busy {
                        ProgressView().controlSize(.small)
                        Button("Cancel") { center.cancel() }
                    } else {
                        Button("Check now") { center.check() }.buttonStyle(.borderedProminent)
                    }
                }.padding(20).background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 18))
                VStack(alignment: .leading, spacing: 9) {
                    Toggle("Automatically check for new releases", isOn: $center.automatic).toggleStyle(.switch)
                    Text("Once a day when you open or return to LumaSweep. GitHub receives a network request. Your scans and file paths stay on this Mac.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(18).background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 18))
                if center.available, let latest = center.latest {
                    if UpdateCenter.supported && latest.size > 0 {
                        Button("Download, verify & open installer · \(bytes(Int64(latest.size)))") { center.install() }
                            .disabled(center.busy).buttonStyle(.borderedProminent).controlSize(.large)
                    } else {
                        Text("Signed installer unavailable. In-app installation is disabled.").foregroundStyle(.yellow)
                    }
                }
                Label("Installer signatures are verified with LumaSweep’s release key. Apple notarization is separate. Review macOS prompts before replacing the app in Applications.", systemImage: "checkmark.shield")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if sample || center.latest != nil {
                    Text("Release notes from GitHub").font(.title2.bold())
                    Text(verbatim: sample ? "Set a cleanup goal and review each suggestion.\nOrganize Downloads and revisit recent moves to Trash.\nTrack folder growth and inspect app leftovers." : center.latest?.notes ?? "")
                        .lineSpacing(5).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                Link("Releases on GitHub", destination: URL(string: AppRelease.repository)!)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.bottom)
        }.disabled(sample)
    }
}
