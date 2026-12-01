import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public struct LocalAddress: Identifiable {
    public let interface: String
    public let address: String
    public var id: String { interface + " " + address }
    public static func all() -> [LocalAddress] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else { return [] }
        defer { freeifaddrs(head) }
        var current = head, result = [LocalAddress]()
        while let item = current {
            defer { current = item.pointee.ifa_next }
            guard let addr = item.pointee.ifa_addr, item.pointee.ifa_flags & UInt32(IFF_UP) != 0, [AF_INET, AF_INET6].contains(Int32(addr.pointee.sa_family)) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            #if canImport(Darwin)
            let length=socklen_t(addr.pointee.sa_len)
            #else
            let length=socklen_t(Int32(addr.pointee.sa_family)==AF_INET6 ? MemoryLayout<sockaddr_in6>.size : MemoryLayout<sockaddr_in>.size)
            #endif
            guard getnameinfo(addr, length, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            result.append(LocalAddress(interface: String(cString: item.pointee.ifa_name), address: String(cString: host)))
        }
        return result.sorted { $0.id < $1.id }
    }
}
