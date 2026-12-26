import Foundation

/// Only use data from the selected service, never the global (possibly VPN) route.
struct ServiceIPv4: Equatable {
    let ip: String
    let mask: String
    let router: String
    let manual: Bool

    init(_ output: String) {
        let lines = output.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        func address(_ prefix: String) -> String {
            guard let line = lines.first(where: { $0.hasPrefix(prefix) }) else { return "" }
            let value = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            return NetworkPolicy.number(value) == nil ? "" : value
        }
        let local = address("IP address:")
        ip = local == "0.0.0.0" ? "" : local
        mask = address("Subnet mask:")
        router = ip.isEmpty ? "" : address("Router:")
        manual = lines.contains("Manual Configuration")
    }
}

enum NetworkPolicy {
    static func number(_ text: String) -> UInt32? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var value: UInt32 = 0
        for part in parts {
            guard let byte = UInt8(part), String(byte) == part else { return nil }
            value = (value << 8) | UInt32(byte)
        }
        return value
    }

    static func gatewayError(ip: String, mask: String, router: String) -> String? {
        guard let local = number(ip), let target = number(router) else { return "IPv4 地址无效" }
        guard let net = number(mask), net != 0, (~net & (~net &+ 1)) == 0 else {
            return "无法确认子网掩码，请刷新网络信息"
        }
        guard local != target else { return "网关不能是本机 IP" }
        guard local & net == target & net else { return "网关与本机不在同一子网" }
        for address in [local, target] {
            let first = address >> 24
            guard first > 0, first != 127, first < 224 else { return "需要可用的单播地址" }
            // RFC 3021: both endpoints of a /31 are usable.
            if ~net > 1, address & ~net == 0 || address & ~net == ~net {
                return "本机或网关为网络地址或广播地址"
            }
        }
        return nil
    }
}
