// Copies the login cookies for ONE site from Chrome or Safari into PiP.
//
// - Runs only when the user picks it from the menu, and only for the site that is open.
// - Chrome encrypts its cookies; macOS itself asks the user before PiP can read the key.
// - Safari's cookies are readable only if the user gives PiP Full Disk Access.
// - Cookies go straight into PiP's web view. They are never logged, uploaded or written elsewhere.
// - Saved passwords are deliberately not read.

import CommonCrypto
import Foundation
import Security
import SQLite3

enum LoginImportError: LocalizedError {
    case browserNotFound(String)
    case keychainDenied
    case needsFullDiskAccess
    case unreadable(String)

    var errorDescription: String? {
        switch self {
        case .browserNotFound(let name): return "No \(name) cookies were found on this Mac."
        case .keychainDenied: return "PiP wasn't allowed to use Chrome's cookie key, so nothing was imported."
        case .needsFullDiskAccess:
            return "macOS protects Safari's cookies. To import them, turn on PiP under Full Disk Access in System Settings, then quit and reopen PiP."
        case .unreadable(let what): return "\(what) couldn't be read. Its format may have changed."
        }
    }
}

struct ChromeProfile {
    let name: String
    let cookieFile: URL
}

enum LoginImport {
    /// "www.youtube.com" → "youtube.com", "www.bbc.co.uk" → "bbc.co.uk"
    static func site(for host: String) -> String {
        let labels = host.lowercased().split(separator: ".").map(String.init)
        guard labels.count > 2, Int(labels.last!) == nil else { return labels.joined(separator: ".") }
        let secondLevel: Set = ["co", "com", "org", "net", "gov", "edu", "ac", "gen", "ne", "or", "go", "gob"]
        let keep = labels.last!.count == 2 && secondLevel.contains(labels[labels.count - 2]) ? 3 : 2
        return labels.suffix(keep).joined(separator: ".")
    }

    static func matches(_ cookieDomain: String, site: String) -> Bool {
        let d = (cookieDomain.hasPrefix(".") ? String(cookieDomain.dropFirst()) : cookieDomain).lowercased()
        return d == site || d.hasSuffix("." + site)
    }

    // MARK: Chrome

    static func chromeProfiles() -> [ChromeProfile] {
        let root = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Google/Chrome")
        var names: [String: String] = [:]
        if let data = try? Data(contentsOf: root.appendingPathComponent("Local State")),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let cache = (json["profile"] as? [String: Any])?["info_cache"] as? [String: [String: Any]] {
            names = cache.compactMapValues { $0["name"] as? String }
        }
        let folders = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return folders.filter { $0 == "Default" || $0.hasPrefix("Profile ") }.sorted().compactMap { folder in
            for path in ["Network/Cookies", "Cookies"] {
                let file = root.appendingPathComponent(folder).appendingPathComponent(path)
                if FileManager.default.fileExists(atPath: file.path) {
                    return ChromeProfile(name: names[folder] ?? folder, cookieFile: file)
                }
            }
            return nil
        }
    }

    /// macOS shows its own permission prompt here.
    static func chromeKeychainPassword() throws -> Data {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "Chrome Safe Storage",
            kSecAttrAccount: "Chrome",
            kSecReturnData: true,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else {
            throw LoginImportError.keychainDenied
        }
        return data
    }

    static func chromeCookies(file: URL, password: Data, site: String) throws -> [HTTPCookie] {
        // immutable=1 reads the file as it is, without locking it against a running Chrome
        var parts = URLComponents(url: file, resolvingAgainstBaseURL: false)!
        parts.queryItems = [URLQueryItem(name: "immutable", value: "1")]
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(parts.string!, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else {
            throw LoginImportError.unreadable("Chrome's cookie file")
        }

        var version = 0
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT value FROM meta WHERE key='version'", -1, &stmt, nil) == SQLITE_OK,
           sqlite3_step(stmt) == SQLITE_ROW {
            version = Int(sqlite3_column_int64(stmt, 0))
        }
        sqlite3_finalize(stmt)
        stmt = nil

        let sql = """
        SELECT host_key, name, value, encrypted_value, path, expires_utc, is_secure, is_httponly, samesite
        FROM cookies
        """
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LoginImportError.unreadable("Chrome's cookie file")
        }
        defer { sqlite3_finalize(stmt) }

        let key = deriveChromeKey(password)
        func text(_ i: Int32) -> String { sqlite3_column_text(stmt, i).map { String(cString: $0) } ?? "" }

        var cookies: [HTTPCookie] = []
        var failed = 0
        while sqlite3_step(stmt) == SQLITE_ROW {
            let host = text(0)
            guard matches(host, site: site) else { continue }   // other sites are never decrypted

            var value = text(2)
            let length = Int(sqlite3_column_bytes(stmt, 3))
            if length > 0, let blob = sqlite3_column_blob(stmt, 3) {
                guard let plain = decryptChrome(Data(bytes: blob, count: length), key: key, host: host,
                                                hashPrefixed: version >= 24) else { failed += 1; continue }
                value = plain
            }
            let micros = sqlite3_column_int64(stmt, 5)   // microseconds since 1601
            let expires = micros > 0 ? Date(timeIntervalSince1970: Double(micros) / 1_000_000 - 11_644_473_600) : nil
            let sameSite: String? = [1: "lax", 2: "strict"][Int(sqlite3_column_int(stmt, 8))]
            if let c = cookie(domain: host, name: text(1), value: value, path: text(4), expires: expires,
                              secure: sqlite3_column_int(stmt, 6) != 0, httpOnly: sqlite3_column_int(stmt, 7) != 0,
                              sameSite: sameSite) { cookies.append(c) }
        }
        if cookies.isEmpty && failed > 0 { throw LoginImportError.unreadable("Chrome's encrypted cookies") }
        return cookies
    }

    static func deriveChromeKey(_ password: Data) -> [UInt8] {
        let salt = Array("saltysalt".utf8)
        var key = [UInt8](repeating: 0, count: kCCKeySizeAES128)
        password.withUnsafeBytes { p in
            _ = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), p.bindMemory(to: Int8.self).baseAddress, password.count,
                                     salt, salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1), 1003, &key, key.count)
        }
        return key
    }

    private static func decryptChrome(_ data: Data, key: [UInt8], host: String, hashPrefixed: Bool) -> String? {
        guard data.prefix(3) == Data("v10".utf8) else { return nil }
        let input = [UInt8](data.dropFirst(3))
        let iv = [UInt8](repeating: 0x20, count: kCCBlockSizeAES128)
        var out = [UInt8](repeating: 0, count: input.count + kCCBlockSizeAES128)
        var count = 0
        guard CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                      key, key.count, iv, input, input.count, &out, out.count, &count) == kCCSuccess else { return nil }
        var plain = Array(out.prefix(count))
        if hashPrefixed {
            // Newer Chrome puts SHA-256(host) before the value; check it, then drop it
            var hash = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
            let hostBytes = Array(host.utf8)
            CC_SHA256(hostBytes, CC_LONG(hostBytes.count), &hash)
            guard plain.starts(with: hash) else { return nil }
            plain.removeFirst(hash.count)
        }
        return String(bytes: plain, encoding: .utf8)
    }

    // MARK: Safari

    static func safariCookies(site: String) throws -> [HTTPCookie] {
        let file = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Containers/com.apple.Safari/Data/Library/Cookies/Cookies.binarycookies")
        do {
            return try parseSafari(Data(contentsOf: file), site: site)
        } catch let error as CocoaError where error.code == .fileReadNoPermission {
            throw LoginImportError.needsFullDiskAccess
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            throw LoginImportError.browserNotFound("Safari")
        }
    }

    static func parseSafari(_ data: Data, site: String) throws -> [HTTPCookie] {
        let b = [UInt8](data)
        let bad = LoginImportError.unreadable("Safari's cookie file")
        func u32(_ at: Int, bigEndian: Bool = false) throws -> Int {
            guard at >= 0, at + 4 <= b.count else { throw bad }
            let v = b[at..<at + 4]
            return (bigEndian ? Array(v) : v.reversed()).reduce(0) { $0 << 8 | Int($1) }
        }
        func string(_ at: Int, end: Int) throws -> String {
            guard at >= 0, at < end, end <= b.count, let stop = b[at..<end].firstIndex(of: 0) else { throw bad }
            return String(decoding: b[at..<stop], as: UTF8.self)
        }

        guard b.starts(with: Array("cook".utf8)) else { throw bad }
        let pages = try u32(4, bigEndian: true)
        guard pages <= b.count / 4 else { throw bad }
        var page = 8 + pages * 4
        var cookies: [HTTPCookie] = []
        for p in 0..<pages {
            let count = try u32(page + 4)
            guard count <= b.count / 4 else { throw bad }
            for i in 0..<count {
                let start = page + (try u32(page + 8 + i * 4))
                let end = start + (try u32(start))
                guard end <= b.count, start + 56 <= end else { throw bad }
                let domain = try string(start + (try u32(start + 16)), end: end)
                guard matches(domain, site: site) else { continue }
                let flags = try u32(start + 8)
                let bits = b[start + 40..<start + 48].reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
                let expiry = Double(bitPattern: bits)
                if let c = cookie(domain: domain,
                                  name: try string(start + (try u32(start + 20)), end: end),
                                  value: try string(start + (try u32(start + 28)), end: end),
                                  path: try string(start + (try u32(start + 24)), end: end),
                                  expires: expiry > 0 ? Date(timeIntervalSinceReferenceDate: expiry) : nil,
                                  secure: flags & 1 != 0, httpOnly: flags & 4 != 0, sameSite: nil) {
                    cookies.append(c)
                }
            }
            page += try u32(8 + p * 4, bigEndian: true)
        }
        return cookies
    }

    // MARK: Shared

    private static func cookie(domain: String, name: String, value: String, path: String, expires: Date?,
                               secure: Bool, httpOnly: Bool, sameSite: String?) -> HTTPCookie? {
        if let expires, expires < Date() { return nil }
        var p: [HTTPCookiePropertyKey: Any] = [
            .domain: domain, .name: name, .value: value, .path: path.isEmpty ? "/" : path,
        ]
        if let expires { p[.expires] = expires }
        if secure { p[.secure] = "TRUE" }
        if httpOnly { p[HTTPCookiePropertyKey("HttpOnly")] = "TRUE" }
        if let sameSite { p[.sameSitePolicy] = sameSite }
        return HTTPCookie(properties: p)
    }
}
