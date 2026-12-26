import SystemConfiguration
import Foundation

enum GuardProxy {
    static func run() -> GuardCheck {
        evaluate(SCDynamicStoreCopyProxies(nil) as? [String:Any])
    }

    // Only the enable switches. Never resolve an address, download a proxy
    // script or show a PAC URL that could contain credentials.
    static func evaluate(_ values: [String:Any]?) -> GuardCheck {
        let unavailable = GuardCheck("proxy","System proxies",.unknown,"Unverified",
            "The system didn’t return usable proxy settings. Review the active network service in Network settings.", .network)
        guard let values else { return unavailable }
        let modes = [(kSCPropNetProxiesHTTPEnable,"HTTP"),(kSCPropNetProxiesHTTPSEnable,"HTTPS"),
                     (kSCPropNetProxiesSOCKSEnable,"SOCKS"),(kSCPropNetProxiesProxyAutoConfigEnable,"Auto configuration"),
                     (kSCPropNetProxiesProxyAutoDiscoveryEnable,"Auto discovery")]
        var found = [String]()
        for (key,name) in modes {
            guard let raw = values[key as String] else { continue }
            guard let flag = raw as? NSNumber, flag == 1 || flag == 0 else { return unavailable }
            if flag.boolValue { found.append(name) }
        }
        if found.isEmpty {
            return GuardCheck("proxy","System proxies",.pass,"None seen",
                "No global HTTP, HTTPS, SOCKS or automatic proxy switch is on. App-specific proxies, VPNs and network filters are outside this check.",.network)
        }
        return GuardCheck("proxy","System proxies",.review,"\(found.count) enabled",
            found.joined(separator:", ") + ". Proxies can redirect traffic. Verify these choices under Network → Details → Proxies. Work networks and developer tools may use them intentionally.",.network)
    }
}
