import XCTest
@testable import NoXrayCore

final class ShareLinkTests: XCTestCase {
    func testVLESSRealityLink() throws {
        let link = "vless://5783a3e7-e373-51cd-8642-c83782b807c5@example.com:443?encryption=none&flow=xtls-rprx-vision&security=reality&sni=www.microsoft.com&fp=chrome&pbk=PUBKEY&sid=ab12&type=tcp#%F0%9F%87%A9%F0%9F%87%AA%20Germany"
        let node = try ProxyLink.parse(link)
        XCTAssertEqual(node.proto, .vless)
        XCTAssertEqual(node.address, "example.com")
        XCTAssertEqual(node.port, 443)
        XCTAssertEqual(node.flow, "xtls-rprx-vision")
        XCTAssertEqual(node.tls.security, "reality")
        XCTAssertEqual(node.tls.realityPublicKey, "PUBKEY")
        XCTAssertEqual(node.tls.realityShortId, "ab12")
        XCTAssertEqual(node.name, "🇩🇪 Germany")
    }

    func testRawUnicodeNameAndIPv6() throws {
        let node = try ProxyLink.parse("trojan://p%40ss@[2001:db8::1]:8443?type=ws&path=%2Fws&host=cdn.example.com#سرور آلمان")
        XCTAssertEqual(node.address, "2001:db8::1")
        XCTAssertEqual(node.port, 8443)
        XCTAssertEqual(node.password, "p@ss")
        XCTAssertEqual(node.tls.security, "tls") // trojan defaults to TLS
        XCTAssertEqual(node.transport.network, "ws")
        XCTAssertEqual(node.transport.path, "/ws")
        XCTAssertEqual(node.name, "سرور آلمان")
    }

    func testVMessJSONLink() throws {
        let json = #"{"v":"2","ps":"vm","add":"1.2.3.4","port":"8080","id":"11111111-2222-3333-4444-555555555555","aid":"0","scy":"auto","net":"grpc","type":"multi","host":"","path":"svc","tls":"tls","sni":"a.com"}"#
        let node = try ProxyLink.parse("vmess://" + Base64.encode(json))
        XCTAssertEqual(node.proto, .vmess)
        XCTAssertEqual(node.port, 8080)
        XCTAssertEqual(node.transport.network, "grpc")
        XCTAssertEqual(node.transport.serviceName, "svc")
        XCTAssertTrue(node.transport.grpcMultiMode)
    }

    func testShadowsocksVariants() throws {
        let sip002 = try ProxyLink.parse("ss://" + Base64.encodeURLSafe("aes-256-gcm:secret") + "@9.9.9.9:8388#ss")
        XCTAssertEqual(sip002.method, "aes-256-gcm")
        XCTAssertEqual(sip002.password, "secret")
        let legacy = try ProxyLink.parse("ss://" + Base64.encode("chacha20-ietf-poly1305:pw@host.com:443") + "#old")
        XCTAssertEqual(legacy.address, "host.com")
        XCTAssertEqual(legacy.port, 443)
        let plain = try ProxyLink.parse("ss://2022-blake3-aes-128-gcm:YWJj%3D@1.1.1.1:443#new")
        XCTAssertEqual(plain.password, "YWJj=")
    }

    func testHysteria2PortHopping() throws {
        let node = try ProxyLink.parse("hy2://pass@hy.example.com:443,20000-30000/?sni=hy.example.com&obfs=salamander&obfs-password=x#hy")
        XCTAssertEqual(node.port, 443)
        XCTAssertEqual(node.hysteria.hopPorts, "443,20000-30000")
        XCTAssertEqual(node.hysteria.obfsType, "salamander")
    }

    func testRoundTripVLESS() throws {
        let original = try ProxyLink.parse("vless://id@h.com:443?security=tls&sni=h.com&type=xhttp&path=%2Fx&mode=auto#n")
        let exported = try XCTUnwrap(ProxyLink.export(original))
        let again = try ProxyLink.parse(exported)
        XCTAssertEqual(again.transport.network, "xhttp")
        XCTAssertEqual(again.transport.path, "/x")
        XCTAssertEqual(again.tls.sni, "h.com")
    }
}

final class SubscriptionTests: XCTestCase {
    func testBase64Subscription() {
        let body = Base64.encode("vless://id@a.com:443?security=tls#a\ntrojan://pw@b.com:443#b\ngarbage://x")
        let result = SubscriptionDecoder.decode(Data(body.utf8))
        XCTAssertEqual(result.nodes.count, 2)
        XCTAssertEqual(result.failures.count, 1)
    }

    func testUserInfoHeader() {
        let usage = SubscriptionDecoder.parseUserInfo("upload=100; download=200; total=1000; expire=1700000000")
        XCTAssertEqual(usage.upload, 100)
        XCTAssertEqual(usage.download, 200)
        XCTAssertEqual(usage.total, 1000)
        XCTAssertNotNil(usage.expire)
    }

    func testJSONSubscription() {
        let body = #"[{"remarks":"cfg","outbounds":[{"tag":"proxy","protocol":"vless","settings":{"vnext":[{"address":"x.com","port":443,"users":[{"id":"u","encryption":"none"}]}]},"streamSettings":{"sockopt":{"dialerProxy":"fragment"}}},{"tag":"fragment","protocol":"freedom","settings":{}},{"tag":"direct","protocol":"freedom"}]}]"#
        let result = SubscriptionDecoder.decode(Data(body.utf8))
        XCTAssertEqual(result.nodes.count, 1)
        XCTAssertEqual(result.nodes.first?.address, "x.com")
    }
}

final class ConfigBuilderTests: XCTestCase {
    func makeStore() throws -> (AppStore, Node, Node) {
        var store = AppStore()
        var a = try ProxyLink.parse("vless://id@a.com:443?security=reality&sni=s.com&pbk=K&sid=01&type=tcp#A")
        a.id = UUID()
        var b = try ProxyLink.parse("trojan://pw@b.com:443?type=ws&path=%2F&host=b.com#B")
        b.id = UUID()
        store.nodes = [a, b]
        return (store, a, b)
    }

    func testMainConfigHasProxyFirstAndFinalRule() throws {
        let (store, a, _) = try makeStore()
        let builder = XrayConfigBuilder(store: store)
        let config = try builder.buildMain(target: .node(a.id), metricsPort: 12345)
        XCTAssertEqual(config["outbounds"]?[0]?["tag"]?.stringValue, "proxy")
        XCTAssertEqual(config["outbounds"]?[0]?["streamSettings"]?["realitySettings"]?["publicKey"]?.stringValue, "K")
        let rules = config["routing"]?["rules"]?.arrayValue ?? []
        XCTAssertEqual(rules.last?["outboundTag"]?.stringValue, "proxy")
        XCTAssertEqual(config["metrics"]?["listen"]?.stringValue, "127.0.0.1:12345")
    }

    func testChainUsesDialerProxy() throws {
        var (store, a, b) = try makeStore()
        var chain = ProxyChain()
        chain.name = "A→B"
        chain.hops = [a.id, b.id]
        store.chains = [chain]
        let config = try XrayConfigBuilder(store: store).buildMain(target: .chain(chain.id), metricsPort: nil)
        let outbounds = config["outbounds"]?.arrayValue ?? []
        XCTAssertEqual(outbounds[0]["tag"]?.stringValue, "proxy-hop1")
        XCTAssertEqual(outbounds[1]["tag"]?.stringValue, "proxy")
        XCTAssertEqual(outbounds[1]["streamSettings"]?["sockopt"]?["dialerProxy"]?.stringValue, "proxy-hop1")
    }

    func testCustomConfigTagsAreRewritten() throws {
        var store = AppStore()
        var node = Node()
        node.proto = .custom
        node.customJSON = #"{"outbounds":[{"tag":"proxy","protocol":"vless","settings":{},"streamSettings":{"sockopt":{"dialerProxy":"frag"}}},{"tag":"frag","protocol":"freedom","settings":{}}]}"#
        store.nodes = [node]
        let config = try XrayConfigBuilder(store: store).buildMain(target: .node(node.id), metricsPort: nil)
        let outbounds = config["outbounds"]?.arrayValue ?? []
        XCTAssertEqual(outbounds[0]["streamSettings"]?["sockopt"]?["dialerProxy"]?.stringValue, "proxy~frag")
        XCTAssertEqual(outbounds[1]["tag"]?.stringValue, "proxy~frag")
    }

    func testTunConfigBindsOutboundsAndHijacksDNS() throws {
        var (store, a, b) = try makeStore()
        var chain = ProxyChain()
        chain.hops = [a.id, b.id]
        store.chains = [chain]
        store.settings.dns.directServer = "localhost"
        store.settings.dns.queryStrategy = "UseIP"
        let tun = TunContext(inboundPort: 20000, bindInterface: "en0", bootstrapDNS: ["192.168.1.1"])
        let builder = XrayConfigBuilder(store: store)
        let config = try builder.buildMain(target: .chain(chain.id), metricsPort: nil, tun: tun)

        // The inbound the TUN frontend forwards to, with sniffing on.
        let inbounds = config["inbounds"]?.arrayValue ?? []
        let fromTun = inbounds.first { $0["tag"]?.stringValue == XrayConfigBuilder.tunInboundTag }
        XCTAssertEqual(fromTun?["port"]?.intValue, 20000)
        XCTAssertEqual(fromTun?["sniffing"]?["enabled"]?.boolValue, true)

        // Outbounds that dial out themselves are bound to en0; the chained hop isn't.
        let outbounds = config["outbounds"]?.arrayValue ?? []
        func outbound(_ tag: String) -> JSON? { outbounds.first { $0["tag"]?.stringValue == tag } }
        XCTAssertEqual(outbound("proxy-hop1")?["streamSettings"]?["sockopt"]?["interface"]?.stringValue, "en0")
        XCTAssertNil(outbound("proxy")?["streamSettings"]?["sockopt"]?["interface"])
        XCTAssertEqual(outbound("proxy")?["streamSettings"]?["sockopt"]?["dialerProxy"]?.stringValue, "proxy-hop1")
        XCTAssertEqual(outbound("direct")?["streamSettings"]?["sockopt"]?["interface"]?.stringValue, "en0")
        XCTAssertNil(outbound("block")?["streamSettings"])
        XCTAssertEqual(outbound(XrayConfigBuilder.dnsTag)?["protocol"]?.stringValue, "dns")

        // DNS captured by the TUN goes to the DNS outbound first; bootstrap DNS goes out directly.
        let rules = config["routing"]?["rules"]?.arrayValue ?? []
        XCTAssertEqual(rules.first?["inboundTag"]?[0]?.stringValue, XrayConfigBuilder.tunInboundTag)
        XCTAssertEqual(rules.first?["outboundTag"]?.stringValue, XrayConfigBuilder.dnsTag)
        XCTAssertTrue(rules.contains { rule in
            rule["outboundTag"]?.stringValue == "direct" && rule["inboundTag"]?[0]?.stringValue == "dns-direct"
        })

        // Server names resolve through the bootstrap DNS; "localhost" is never used (it would loop).
        let dns = config["dns"]
        XCTAssertEqual(dns?["queryStrategy"]?.stringValue, "UseIP")
        XCTAssertEqual(outbound("proxy-hop1")?["streamSettings"]?["sockopt"]?["domainStrategy"], "ForceIP")
        let servers = dns?["servers"]?.arrayValue ?? []
        XCTAssertFalse(servers.contains(.string("localhost")))
        XCTAssertFalse(servers.contains { $0["address"]?.stringValue == "localhost" })
        let bootstrap = servers.first { $0["address"]?.stringValue == "192.168.1.1" && $0["skipFallback"]?.boolValue == true }
        XCTAssertEqual(bootstrap?["finalQuery"], true)
        let domains = bootstrap?["domains"]?.arrayValue ?? []
        XCTAssertTrue(domains.contains(.string("full:a.com")))
        XCTAssertTrue(domains.contains(.string("full:b.com")))
    }

    func testLatencyConfigBindsAroundTun() throws {
        let (store, a, _) = try makeStore()
        let tun = TunContext(inboundPort: 20000, bindInterface: "en7", bootstrapDNS: [])
        let built = XrayConfigBuilder(store: store).buildLatencyTest([(target: .node(a.id), port: 30000)], tun: tun)
        XCTAssertTrue(built.failures.isEmpty)
        XCTAssertEqual(built.config["outbounds"]?[0]?["streamSettings"]?["sockopt"]?["interface"]?.stringValue, "en7")
        XCTAssertEqual(built.config["dns"]?["servers"]?[0]?.stringValue, "1.1.1.1")
        XCTAssertEqual(built.config["routing"]?["rules"]?[0]?["outboundTag"]?.stringValue, "direct")
    }

    func testNoTunLeavesConfigUnbound() throws {
        let (store, a, _) = try makeStore()
        let config = try XrayConfigBuilder(store: store).buildMain(target: .node(a.id), metricsPort: nil)
        XCTAssertNil(config["outbounds"]?[0]?["streamSettings"]?["sockopt"]?["interface"])
        XCTAssertEqual(config["inbounds"]?.arrayValue?.count, 2)
    }

    func testCaptureModeIsExclusive() {
        var settings = AppSettings()
        XCTAssertEqual(settings.captureMode, .systemProxy)
        settings.captureMode = .tun
        XCTAssertTrue(settings.tun.enabled)
        XCTAssertFalse(settings.systemProxy.enabled)
        settings.captureMode = .manual
        XCTAssertFalse(settings.tun.enabled)
        XCTAssertFalse(settings.systemProxy.enabled)
        XCTAssertTrue(TunSettings.isValidInterfaceName("utun217"))
        XCTAssertFalse(TunSettings.isValidInterfaceName("utun"))
        XCTAssertFalse(TunSettings.isValidInterfaceName("en0"))
    }

    func testDomainNormalization() {
        XCTAssertEqual(XrayConfigBuilder.normalizeDomainMatcher("*.Google.com"), "domain:google.com")
        XCTAssertEqual(XrayConfigBuilder.normalizeDomainMatcher("https://x.org/path"), "domain:x.org")
        XCTAssertEqual(XrayConfigBuilder.normalizeDomainMatcher("geosite:telegram"), "geosite:telegram")
    }

    func testJSONRoundTrip() throws {
        let text = #"{"a": [1, 2.5, "x\n", true, null], /* comment */ "b": {"c": "é"},}"#
        let json = try JSON.parse(text)
        XCTAssertEqual(json["a"]?[1], .double(2.5))
        XCTAssertEqual(json["b"]?["c"]?.stringValue, "é")
        XCTAssertEqual(try JSON.parse(json.serialized()), json)
    }
}
