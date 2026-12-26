import Foundation

struct NetworkProfile: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var service = "Wi-Fi"
    var onGateway = ""
    var offGateway = ""
    var onLabel = "软路由"
    var offLabel = "主路由"
    var dnsMode = "follow"
    var customDNS = ""
    var homeSSID = ""
    var failover = false

    var valid: Bool {
        let fields = [name, service, onLabel, offLabel, homeSSID]
        let addresses = [onGateway, offGateway, customDNS]
        return fields.allSatisfy { $0.utf8.count <= 256 && $0.rangeOfCharacter(from: .controlCharacters) == nil }
            && !name.trimmingCharacters(in: .whitespaces).isEmpty
            && !service.isEmpty && !service.hasPrefix("-")
            && addresses.allSatisfy { $0.isEmpty || NetworkPolicy.number($0) != nil }
            && (onGateway.isEmpty || onGateway != offGateway)
            && ["follow", "custom", "keep"].contains(dnsMode)
            && (dnsMode != "custom" || !customDNS.isEmpty)
    }
}

struct ProfileArchive: Codable {
    var version = 1
    var profiles: [NetworkProfile]

    enum ArchiveError: LocalizedError {
        case invalid, tooMany
        var errorDescription: String? {
            switch self {
            case .invalid: return "配置格式、网关地址或 DNS 无效，请检查后重试"
            case .tooMany: return "最多保留 32 个方案，请先删除不用的方案"
            }
        }
    }

    func export() throws -> Data {
        guard profiles.allSatisfy({ $0.valid }) else { throw ArchiveError.invalid }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    static func imported(_ data: Data, into existing: [NetworkProfile]) throws -> [NetworkProfile] {
        guard data.count <= 262144, let archive = try? JSONDecoder().decode(Self.self, from: data),
              archive.version == 1, !archive.profiles.isEmpty, archive.profiles.allSatisfy({ $0.valid }) else {
            throw ArchiveError.invalid
        }
        guard existing.count + archive.profiles.count <= 32 else { throw ArchiveError.tooMany }
        var names = Set(existing.map(\.name))
        return archive.profiles.map { item in
            var copy = item
            copy.id = UUID()
            copy.failover = false
            var suffix = 2
            while names.contains(copy.name) {
                copy.name = String(item.name.prefix(48)) + " (\(suffix))"
                suffix += 1
            }
            names.insert(copy.name)
            return copy
        }
    }
}

/// Ignore rapid refreshes and disarm after a switch attempt, even if the write failed.
struct FailoverMonitor {
    private(set) var failures = 0
    private var lastMiss: TimeInterval?
    private var attempted = false

    mutating func observe(primaryOK: Bool, backupOK: Bool, eligible: Bool, now: TimeInterval) -> Bool {
        if primaryOK || !eligible {
            self = Self()
            return false
        }
        if let last = lastMiss {
            if now - last < 10 { return false }
            if now - last > 45 { failures = 0 }
        }
        lastMiss = now
        failures = min(3, failures + 1)
        guard failures == 3, backupOK, !attempted else { return false }
        attempted = true
        return true
    }
}
