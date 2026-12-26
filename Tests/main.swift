import Foundation

var count = 0
func check(_ condition: Bool, line: Int = #line) {
    precondition(condition, "Failed at line \(line)")
    count += 1
}

for invalid in ["", "1.2.3", "1..2.3", "01.2.3.4", "+1.2.3.4", "1.2.3.256", "1.2.3.4\n", "-0.1.2.3"] {
    check(NetworkPolicy.number(invalid) == nil)
}
check(NetworkPolicy.number("255.255.255.255") == UInt32.max)
func allowed(_ router: String, _ mask: String = "255.255.255.0", _ ip: String = "192.168.1.10") -> Bool {
    NetworkPolicy.gatewayError(ip: ip, mask: mask, router: router) == nil
}
check(allowed("192.168.1.1"))
check(allowed("192.168.0.1", "255.255.254.0"))
check(allowed("192.168.1.11", "255.255.255.254"))
for gateway in ["192.168.1.0", "192.168.1.255", "192.168.1.10", "192.168.2.1", "invalid"] {
    check(!allowed(gateway))
}
for mask in ["", "0.0.0.0", "255.0.255.0", "255.255.255.255"] {
    check(!allowed("192.168.1.1", mask))
}
check(!allowed("127.0.0.1", "255.0.0.0", "127.0.0.2"))
check(!allowed("224.0.0.1", "255.0.0.0", "224.0.0.2"))
let fields = """
IP address: 192.168.1.10
Subnet mask: 255.255.255.0
Router: 192.168.1.1
IPv6 Router: fe80::1
"""
let manual = ServiceIPv4("Manual Configuration\n" + fields)
check(manual.manual && manual.router == "192.168.1.1")
check(manual.mask == "255.255.255.0" && manual.ip == "192.168.1.10")
check(!ServiceIPv4("DHCP Configuration\n" + fields).manual)
check(!ServiceIPv4(fields).manual)
check(ServiceIPv4("IP address: none\nRouter: 192.168.1.1").router.isEmpty)
check(ServiceIPv4("IP address: 0.0.0.0").ip.isEmpty)
check(ServiceIPv4("IP address: 192.168.1.10\nRouter: none\nIPv6 Router: fe80::1").router.isEmpty)
check(ServiceIPv4("").ip.isEmpty)
var monitor = FailoverMonitor()
func sample(_ time: Double, up: Bool = false, backup: Bool = true, enabled: Bool = true) -> Bool {
    monitor.observe(primaryOK: up, backupOK: backup, eligible: enabled, now: time)
}
check(!sample(0))
check(!sample(2) && monitor.failures == 1)
check(!sample(15))
check(!sample(30, backup: false))
check(sample(45))
check(!sample(60))
check(!sample(75, up: true) && monitor.failures == 0)
check(!sample(90))
check(!sample(105))
check(!sample(120, enabled: false) && monitor.failures == 0)
check(!sample(135))
check(!sample(150))
check(!sample(250) && monitor.failures == 1)
check(!sample(265))
check(sample(280))

let home = NetworkProfile(name: "家里", onGateway: "192.168.1.2", offGateway: "192.168.1.1", dnsMode: "custom", customDNS: "1.1.1.1", homeSSID: "家里的 Wi-Fi", failover: true)
let work = NetworkProfile(name: "公司", service: "Ethernet", dnsMode: "keep")
let archive = ProfileArchive(profiles: [home, work])
let data = try archive.export()
let copies = try ProfileArchive.imported(data, into: [home])
check(copies.count == 2)
check(copies[0].name == "家里 (2)" && copies[0].id != home.id)
check(!copies[0].failover && copies[0].homeSSID == home.homeSSID)
check(copies[0].customDNS == home.customDNS && copies[1].service == work.service)
check((try? ProfileArchive.imported(Data("bad".utf8), into: [])) == nil)
check((try? ProfileArchive.imported(data, into: Array(repeating: work, count: 31))) == nil)
let unsupported = try ProfileArchive(version: 2, profiles: [work]).export()
check((try? ProfileArchive.imported(unsupported, into: [])) == nil)
var bad = home
bad.offGateway = home.onGateway
check(!bad.valid)
bad = home
bad.service = "Wi-Fi\nOther"
check(!bad.valid)
bad = home
bad.customDNS = ""
check(!bad.valid)
let mixed = try JSONEncoder().encode(ProfileArchive(profiles: [home, bad]))
check((try? ProfileArchive.imported(mixed, into: [])) == nil)
print("Passed \(count) policy, failover and profile checks")
