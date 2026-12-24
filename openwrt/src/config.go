package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"net/netip"
	"net/url"
	"regexp"
	"slices"
	"strconv"
	"strings"

	"github.com/xtls/xray-core/core"
)

const (
	tagProxy      = "proxy"
	tagDirect     = "direct"
	tagBlock      = "block"
	tagDNSOut     = "dns-out"
	tagControl    = "noxray-control"
	tagDNSNonIPLo = "dns-nonip-lo"
	tagDNSNonIPIn = "lo-dns-nonip"
	tagDNSRemote  = "dns-remote"
	tagDNSDirect  = "dns-direct"
	tagTProxyIn   = "tproxy-in"
	tagTProxyIn6  = "tproxy-in6"
	tagMixedIn    = "mixed-in"
)

var privateCIDRs = []string{
	"10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "127.0.0.0/8",
	"169.254.0.0/16", "100.64.0.0/10", "224.0.0.0/4", "255.255.255.255/32",
	"::1/128", "fc00::/7", "fe80::/10", "ff00::/8",
}

type BuildOptions struct {
	TProxyPortV4 int
	TProxyPortV6 int
	EnableIPv6   bool
	Geo          *GeoIndex
	SkipTProxyIn bool // true when validating without binding TPROXY sockets
	TailscaleDir string
}

type balancerSpec struct {
	tag      string
	members  []string
	strategy string
}

type configBuilder struct {
	st            State
	geo           *GeoIndex
	nodes         map[string]Node
	chains        map[string]ProxyChain
	balancers     []balancerSpec
	loopbackRules []map[string]any
	warnings      []string
	tailscaleDir   string          // where Tailscale servers keep their identities; empty when only checking
	tailnetTag     string          // the outbound that leads to the user's Tailscale devices
	tailnetDomains []string        // MagicDNS domain matchers (e.g. "domain:ts.net" or custom Headscale suffix)
	devices        map[string]bool // the Tailscale servers in the config so far
}

func newConfigBuilder(st State, geo *GeoIndex) *configBuilder {
	nodes := make(map[string]Node, len(st.Nodes))
	for _, n := range st.Nodes {
		if _, ok := nodes[n.ID]; !ok {
			nodes[n.ID] = n
		}
	}
	chains := make(map[string]ProxyChain, len(st.Chains))
	for _, c := range st.Chains {
		if _, ok := chains[c.ID]; !ok {
			chains[c.ID] = c
		}
	}
	return &configBuilder{st: st, geo: geo, nodes: nodes, chains: chains, devices: map[string]bool{}}
}

func (b *configBuilder) warn(msg string) {
	for _, w := range b.warnings {
		if w == msg {
			return
		}
	}
	b.warnings = append(b.warnings, msg)
}

func (b *configBuilder) autoCandidates() []Node {
	var out []Node
	for _, n := range b.st.Nodes {
		if IsNoticeNode(n.Name) || NodeUnsupportedReason(n) != "" || n.Proto == "tailscale" {
			continue
		}
		out = append(out, n)
		if len(out) >= 32 {
			break
		}
	}
	return out
}

func NodeUnsupportedReason(n Node) string {
	if n.Proto == "vless" || n.Proto == "vmess" || n.Proto == "trojan" {
		netName := normalizeNetwork(n.Transport.Network)
		switch netName {
		case "h2", "http", "h3", "quic":
			return fmt.Sprintf("transport %s was removed from Xray-core (use XHTTP instead)", strings.ToUpper(netName))
		case "tcp", "ws", "grpc", "httpupgrade", "xhttp", "kcp":
		default:
			return fmt.Sprintf("unknown transport %q", netName)
		}
	}
	return ""
}

func directAndBlock() (map[string]any, map[string]any) {
	directOutbound := map[string]any{
		"tag":      tagDirect,
		"protocol": "freedom",
		"settings": map[string]any{},
	}
	// NoDelay's Xray-core deprecated blackhole; use freedom with a block firewall rule.
	blockOutbound := map[string]any{
		"tag":      tagBlock,
		"protocol": "freedom",
		"settings": map[string]any{
			"firewall": []map[string]any{
				{"action": "block", "logLevel": "none"},
			},
		},
	}
	return directOutbound, blockOutbound
}

func transparentInbounds(opts BuildOptions, sniffObj map[string]any) ([]map[string]any, []string) {
	inbounds := []map[string]any{}
	var tproxyTags []string
	if !opts.SkipTProxyIn {
		inbounds = append(inbounds, map[string]any{
			"tag":      tagTProxyIn,
			"listen":   "0.0.0.0",
			"port":     opts.TProxyPortV4,
			"protocol": "dokodemo-door",
			"settings": map[string]any{
				"network":        "tcp,udp",
				"followRedirect": true,
			},
			"streamSettings": map[string]any{
				"sockopt": map[string]any{"tproxy": "tproxy"},
			},
			"sniffing": sniffObj,
		})
		tproxyTags = append(tproxyTags, tagTProxyIn)
		if opts.EnableIPv6 {
			inbounds = append(inbounds, map[string]any{
				"tag":      tagTProxyIn6,
				"listen":   "::",
				"port":     opts.TProxyPortV6,
				"protocol": "dokodemo-door",
				"settings": map[string]any{
					"network":        "tcp,udp",
					"followRedirect": true,
				},
				"streamSettings": map[string]any{
					"sockopt": map[string]any{"tproxy": "tproxy", "v6only": true},
				},
				"sniffing": sniffObj,
			})
			tproxyTags = append(tproxyTags, tagTProxyIn6)
		}
	}

	return inbounds, tproxyTags
}

// BuildMainConfig generates a full NoDelay Xray-core v26 JSON config for OpenWrt TPROXY + optional Mixed ports.
func BuildMainConfig(st State, target Target, opts BuildOptions) ([]byte, []string, error) {
	if opts.TProxyPortV4 <= 0 {
		opts.TProxyPortV4 = TProxyPortV4
	}
	if opts.TProxyPortV6 <= 0 {
		opts.TProxyPortV6 = TProxyPortV6
	}

	b := newConfigBuilder(st, opts.Geo)
	b.tailscaleDir = opts.TailscaleDir

	outbounds, err := b.signedInOutbounds(target, tagProxy)
	if err != nil {
		return nil, nil, err
	}

	targetKey := func(t Target) string { return t.Kind + ":" + t.ID }
	targetTags := map[string]string{targetKey(target): tagProxy}

	// Outbounds for routing rules pinned to a specific server or chain/group.
	ruleTags := map[string]string{}
	if st.Routing.Mode == "rule" {
		for _, rule := range st.Routing.Rules {
			if !rule.Enabled {
				continue
			}
			var rt Target
			switch rule.Outbound.Kind {
			case "node":
				rt = Target{Kind: "node", ID: rule.Outbound.ID}
			case "chain":
				rt = Target{Kind: "chain", ID: rule.Outbound.ID}
			default:
				continue
			}
			rk := targetKey(rt)
			if existing, ok := targetTags[rk]; ok {
				ruleTags[rk] = existing
				continue
			}
			tag := "rule-" + shortID(rt.ID)
			obs, err := b.signedInOutbounds(rt, tag)
			if err != nil {
				b.warn(fmt.Sprintf("Rule %q: %v (skipped)", rule.Name, err))
				continue
			}
			outbounds = append(outbounds, obs...)
			targetTags[rk] = tag
			ruleTags[rk] = tag
		}
	}

	// Extra mixed ports pinned to specific servers, chains, or groups.
	type activeMixed struct {
		port   int
		inTag  string
		outTag string
	}
	seenPorts := map[int]bool{
		opts.TProxyPortV4: true,
		opts.TProxyPortV6: true,
	}
	if st.Settings.Inbound.MixedEnabled {
		p := st.Settings.Inbound.MixedPort
		if p < 1 || p > 65535 || seenPorts[p] {
			return nil, nil, fmt.Errorf("local mixed port %d is invalid or collides with TPROXY port", p)
		}
		seenPorts[p] = true
	}

	var mixedList []activeMixed
	for _, mp := range st.Settings.Inbound.ExtraMixedPorts {
		if !mp.Enabled {
			continue
		}
		if mp.Port < 1 || mp.Port > 65535 {
			b.warn(fmt.Sprintf("Port %d: invalid port (skipped).", mp.Port))
			continue
		}
		if seenPorts[mp.Port] {
			return nil, nil, fmt.Errorf("port %d is used more than once", mp.Port)
		}
		if mp.Target.IsEmpty() {
			b.warn(fmt.Sprintf("Port %d: no server selected (skipped).", mp.Port))
			continue
		}
		seenPorts[mp.Port] = true
		var outTag string
		if mp.Target.Kind == "direct" {
			outTag = tagDirect
		} else {
			tk := targetKey(mp.Target)
			var ok bool
			outTag, ok = targetTags[tk]
			if !ok {
				tag := "port-" + shortID(mp.Target.ID)
				obs, err := b.signedInOutbounds(mp.Target, tag)
				if err != nil {
					b.warn(fmt.Sprintf("Port %d: %v (skipped).", mp.Port, err))
					continue
				}
				outbounds = append(outbounds, obs...)
				targetTags[tk] = tag
				outTag = tag
			}
		}
		mixedList = append(mixedList, activeMixed{
			port:   mp.Port,
			inTag:  fmt.Sprintf("mixed-%d", mp.Port),
			outTag: outTag,
		})
	}

	if st.Routing.Mode != "direct" {
		outbounds = append(outbounds, b.tailnetOutbounds()...)
	}
	b.preconnect(outbounds)
	directOutbound, blockOutbound := directAndBlock()
	remote, direct, err := dnsEndpoints(st.Settings.DNS, st.Routing.Mode == "direct")
	if err != nil {
		return nil, nil, err
	}
	// The DoH handler only uses TCP framing inside Xray. For a plain DNS
	// endpoint preserve its configured host and custom port.
	dnsHost, dnsPort := remote, 53
	if u, err := url.Parse(remote); err == nil && u.Hostname() != "" {
		dnsHost = u.Hostname()
		if u.Port() != "" {
			dnsPort, _ = strconv.Atoi(u.Port())
		}
	}
	dnsOutbound := map[string]any{
		"tag":      tagDNSOut,
		"protocol": "dns",
		"settings": map[string]any{
			"rewriteNetwork": "tcp",
			"rewriteAddress": dnsHost,
			"rewritePort":    dnsPort,
			"rules": []map[string]any{
				{"action": "hijack", "qType": "1,28"},
				{"action": "direct"},
			},
		},
	}

	outbounds = append(outbounds, directOutbound, blockOutbound)
	markOutbounds(outbounds, XrayMark, st.Settings.DNS.QueryStrategy)
	if dohURL(remote) != "" {
		dnsOutbound["streamSettings"] = map[string]any{
			"sockopt": map[string]any{"dialerProxy": tagDoH},
		}
	} else if st.Routing.Mode != "direct" {
		outbounds = append(outbounds, map[string]any{
			"tag":      tagDNSNonIPLo,
			"protocol": "loopback",
			"settings": map[string]any{"inboundTag": tagDNSNonIPIn},
		})
		b.loopbackRules = append(b.loopbackRules, map[string]any{
			"type":        "field",
			"inboundTag":  []string{tagDNSNonIPIn},
			"outboundTag": tagProxy,
		})
		dnsOutbound["streamSettings"] = map[string]any{
			"sockopt": map[string]any{"dialerProxy": tagDNSNonIPLo},
		}
	} else {
		dnsOutbound["streamSettings"] = map[string]any{
			"sockopt": map[string]any{"mark": XrayMark},
		}
	}
	outbounds = append(outbounds, dnsOutbound)

	sniffObj := map[string]any{
		"enabled":      st.Settings.Inbound.Sniffing,
		"destOverride": []string{"http", "tls", "quic"},
		"routeOnly":    true,
	}

	inbounds, tproxyTags := transparentInbounds(opts, sniffObj)

	listenAddr := "127.0.0.1"
	if st.Settings.Inbound.AllowLAN {
		listenAddr = "0.0.0.0"
	}
	if st.Settings.Inbound.MixedEnabled {
		inbounds = append(inbounds, map[string]any{
			"tag":      tagMixedIn,
			"listen":   listenAddr,
			"port":     st.Settings.Inbound.MixedPort,
			"protocol": "mixed",
			"settings": map[string]any{"auth": "noauth", "udp": true},
			"sniffing": sniffObj,
		})
	}
	for _, mp := range mixedList {
		inbounds = append(inbounds, map[string]any{
			"tag":      mp.inTag,
			"listen":   listenAddr,
			"port":     mp.port,
			"protocol": "mixed",
			"settings": map[string]any{"auth": "noauth", "udp": true},
			"sniffing": sniffObj,
		})
	}

	serverDomains := collectServerDomains(outbounds)
	if (len(serverDomains) != 0 || st.Settings.DNS.SplitDNS) && dohURL(direct) == "" {
		b.warn("Bootstrap DNS is unencrypted and runs outside the proxy. Use an HTTPS resolver with an IP address.")
	}
	if st.Routing.Mode == "direct" {
		b.warn("Direct mode uses your WAN address for client traffic, even with the kill switch on.")
	}
	dnsObj := b.buildDNSConfig(remote, direct, serverDomains)

	var mixedPairs [][2]string
	for _, mp := range mixedList {
		mixedPairs = append(mixedPairs, [2]string{mp.inTag, mp.outTag})
	}
	routingObj, err := b.buildRoutingConfig(tproxyTags, ruleTags, mixedPairs)
	if err != nil {
		return nil, nil, err
	}

	logLevel := st.Settings.Inbound.LogLevel
	if logLevel == "" {
		logLevel = "warning"
	}
	accessLog := "none"
	if st.Settings.Inbound.AccessLog {
		accessLog = ""
	}

	cfg := map[string]any{
		"log": map[string]any{
			"loglevel": logLevel,
			"access":   accessLog,
			"dnsLog":   st.Settings.Inbound.AccessLog,
		},
		"stats": map[string]any{},
		"policy": map[string]any{
			"levels": map[string]any{
				"0": map[string]any{
					"handshake":    4,
					"connIdle":     120,
					"uplinkOnly":   1,
					"downlinkOnly": 2,
				},
			},
			"system": map[string]any{
				"statsOutboundUplink":   true,
				"statsOutboundDownlink": true,
			},
		},
		"dns":       dnsObj,
		"inbounds":  inbounds,
		"outbounds": outbounds,
		"routing":   routingObj,
	}

	b.applyBalancers(cfg)
	if strings.TrimSpace(st.Settings.ConfigTemplate) != "" {
		b.warn("Custom templates can override DNS and proxy routing. Check the effective configuration in Inspect.")
	}
	if err := applyConfigTemplate(cfg, st.Settings.ConfigTemplate); err != nil {
		return nil, nil, err
	}

	raw, err := json.Marshal(cfg)
	return raw, b.warnings, err
}

func (b *configBuilder) targetOutbounds(t Target, tag string) ([]map[string]any, error) {
	switch t.Kind {
	case "auto":
		usable := b.autoCandidates()
		if len(usable) == 0 {
			return nil, errors.New("no usable servers available")
		}
		if len(usable) == 1 {
			return b.nodeOutbounds(usable[0], tag, "", true, true)
		}
		members := make([]string, len(usable))
		var obs []map[string]any
		for i, n := range usable {
			members[i] = fmt.Sprintf("%s.m%d", tag, i)
			built, err := b.nodeOutbounds(n, members[i], "", true, true)
			if err != nil {
				return nil, err
			}
			obs = append(obs, built...)
		}
		b.balancers = append(b.balancers, balancerSpec{tag: tag, members: members, strategy: "leastPing"})
		return obs, nil

	case "node":
		node, ok := b.nodes[t.ID]
		if !ok {
			return nil, errors.New("the selected server no longer exists")
		}
		return b.nodeOutbounds(node, tag, "", true, true)

	case "chain":
		chain, ok := b.chains[t.ID]
		if !ok {
			return nil, errors.New("the selected chain or group no longer exists")
		}
		if len(chain.Hops) == 0 {
			return nil, fmt.Errorf("%q has no servers", chain.DisplayTitle())
		}
		if chain.IsGroup() {
			var hops []Node
			for _, id := range chain.Hops {
				if n, exists := b.nodes[id]; exists {
					hops = append(hops, n)
				}
			}
			if len(hops) == 0 {
				return nil, fmt.Errorf("group %q has no servers left", chain.DisplayTitle())
			}
			if slices.ContainsFunc(hops, func(n Node) bool { return n.Proto == "tailscale" }) {
				return nil, fmt.Errorf("%q: Tailscale can't be part of a group", chain.DisplayTitle())
			}
			if len(hops) == 1 {
				return b.nodeOutbounds(hops[0], tag, "", true, true)
			}
			members := make([]string, len(hops))
			var obs []map[string]any
			for i, n := range hops {
				members[i] = fmt.Sprintf("%s.m%d", tag, i)
				built, err := b.nodeOutbounds(n, members[i], "", true, true)
				if err != nil {
					return nil, err
				}
				obs = append(obs, built...)
			}
			b.balancers = append(b.balancers, balancerSpec{tag: tag, members: members, strategy: chain.Strategy})
			return obs, nil
		}

		// Multi-hop chain: each hop may be a Node or a balancer ProxyChain (via loopback).
		var result []map[string]any
		prevTag := ""
		for i, hopID := range chain.Hops {
			isExit := i == len(chain.Hops)-1
			hopTag := tag
			if !isExit {
				hopTag = fmt.Sprintf("%s-hop%d", tag, i+1)
			}
			if hopNode, exists := b.nodes[hopID]; exists {
				if hopNode.Proto == "tailscale" && !isExit {
					return nil, fmt.Errorf("%q: Tailscale can only be the last server of a chain", chain.DisplayTitle())
				}
				built, err := b.nodeOutbounds(hopNode, hopTag, prevTag, i == 0, isExit)
				if err != nil {
					return nil, err
				}
				result = append(result, built...)
			} else if hopGroup, exists := b.chains[hopID]; exists && hopGroup.IsGroup() {
				if prevTag != "" {
					return nil, fmt.Errorf("chain %q: balancer group %q can only be the first hop", chain.DisplayTitle(), hopGroup.DisplayTitle())
				}
				balTag := hopTag + "-bal"
				built, err := b.targetOutbounds(Target{Kind: "chain", ID: hopID}, balTag)
				if err != nil {
					return nil, err
				}
				result = append(result, built...)
				loIn := "lo-" + hopTag
				result = append(result, map[string]any{
					"tag":      hopTag,
					"protocol": "loopback",
					"settings": map[string]any{"inboundTag": loIn},
				})
				b.loopbackRules = append(b.loopbackRules, map[string]any{
					"type":        "field",
					"inboundTag":  []string{loIn},
					"outboundTag": balTag,
				})
			} else {
				return nil, fmt.Errorf("chain %q uses a server that was deleted", chain.DisplayTitle())
			}
			prevTag = hopTag
		}
		return result, nil

	default:
		return nil, errors.New("no server, chain, or group selected")
	}
}

func (b *configBuilder) nodeOutbounds(node Node, tag, dialerProxy string, isEntry, isExit bool) ([]map[string]any, error) {
	if reason := NodeUnsupportedReason(node); reason != "" {
		return nil, fmt.Errorf("%s: %s", node.DisplayName(), reason)
	}
	if node.Proto == "custom" {
		obs, err := FlattenCustomOutbounds(node.CustomJSON, tag)
		if err != nil {
			return nil, fmt.Errorf("%s: %w", node.DisplayName(), err)
		}
		if dialerProxy != "" && len(obs) > 0 {
			setDialerProxy(obs[len(obs)-1], dialerProxy)
		}
		return obs, nil
	}

	if node.Proto == "tailscale" {
		ob, err := tailscaleOutbound(node, tag, b.tailscaleDir)
		if err != nil {
			return nil, err
		}
		if dialerProxy != "" {
			setDialerProxy(ob, dialerProxy)
		}
		return []map[string]any{ob}, nil
	}

	ob, err := buildProtocolOutbound(node, tag)
	if err != nil {
		return nil, err
	}
	ss, _ := ob["streamSettings"].(map[string]any)
	if ss == nil {
		ss = map[string]any{}
	}

	if b.st.Settings.Fragment.Enabled && isEntry && fragmentApplies(node) {
		fm, _ := ss["finalmask"].(map[string]any)
		if fm == nil {
			fm = map[string]any{}
		}
		var tcpMasks []any
		if existing, ok := fm["tcp"].([]any); ok {
			tcpMasks = append(tcpMasks, existing...)
		} else if existingMaps, ok := fm["tcp"].([]map[string]any); ok {
			for _, m := range existingMaps {
				tcpMasks = append(tcpMasks, m)
			}
		}
		tcpMasks = append(tcpMasks, fragmentMask(b.st.Settings.Fragment))
		fm["tcp"] = tcpMasks
		ss["finalmask"] = fm
	}
	if dialerProxy != "" {
		so, _ := ss["sockopt"].(map[string]any)
		if so == nil {
			so = map[string]any{}
		}
		so["dialerProxy"] = dialerProxy
		ss["sockopt"] = so
	}
	if len(ss) > 0 {
		ob["streamSettings"] = ss
	}

	if isExit && b.st.Settings.Mux.Enabled && muxApplies(node) {
		mux := b.st.Settings.Mux
		settings, _ := ob["settings"].(map[string]any)
		if settings == nil {
			settings = map[string]any{}
		}
		conc := clampInt(mux.Concurrency, 0, 1024)
		xconc := clampInt(mux.XudpConcurrency, 0, 1024)
		udp443 := mux.XudpProxyUDP443
		if udp443 == "" {
			udp443 = "reject"
		}
		settings["multiplex"] = map[string]any{
			"concurrency":     conc,
			"xudpConcurrency": xconc,
			"xudpProxyUDP443": udp443,
		}
		ob["settings"] = settings
	}
	return []map[string]any{ob}, nil
}

// preconnect keeps eight REALITY connections ready, so a request doesn't wait for the handshakes.
// Members of a group are left out: each server in it would hold eight idle connections.
func (b *configBuilder) preconnect(outbounds []map[string]any) {
	members := map[string]bool{}
	for _, spec := range b.balancers {
		for _, tag := range spec.members {
			members[tag] = true
		}
	}
	for _, ob := range outbounds {
		proto, _ := ob["protocol"].(string)
		tag, _ := ob["tag"].(string)
		ss, _ := ob["streamSettings"].(map[string]any)
		settings, _ := ob["settings"].(map[string]any)
		security, _ := ss["security"].(string)
		network, _ := ss["network"].(string)
		if !strings.EqualFold(proto, "vless") || !strings.EqualFold(security, "reality") ||
			normalizeNetwork(network) != "tcp" || settings == nil || members[tag] {
			continue
		}
		if _, set := settings["testpre"]; !set {
			settings["testpre"] = 8
		}
	}
}

func setDialerProxy(ob map[string]any, dialer string) {
	ss, _ := ob["streamSettings"].(map[string]any)
	if ss == nil {
		ss = map[string]any{}
	}
	so, _ := ss["sockopt"].(map[string]any)
	if so == nil {
		so = map[string]any{}
	}
	so["dialerProxy"] = dialer
	ss["sockopt"] = so
	ob["streamSettings"] = ss
}

func clampInt(v, lo, hi int) int {
	if v < lo {
		return lo
	}
	if v > hi {
		return hi
	}
	return v
}

func fragmentApplies(node Node) bool {
	netName := normalizeNetwork(node.Transport.Network)
	sec := strings.ToLower(node.TLS.Security)
	switch node.Proto {
	case "vless", "vmess", "trojan":
		switch netName {
		case "tcp", "ws", "grpc", "httpupgrade", "xhttp":
			return sec == "tls" || sec == "reality"
		}
	case "socks", "http":
		return sec == "tls"
	}
	return false
}

func fragmentMask(f FragmentSettings) map[string]any {
	packets := strings.TrimSpace(f.Packets)
	if packets == "" {
		packets = "tlshello"
	}
	settings := map[string]any{"packets": packets}
	if lengths := splitCommaList(f.Lengths); len(lengths) > 0 {
		settings["lengths"] = lengths
	}
	if delays := splitCommaList(f.Delays); len(delays) > 0 {
		settings["delays"] = delays
	}
	return map[string]any{"type": "fragment", "settings": settings}
}

func muxApplies(node Node) bool {
	switch node.Proto {
	case "vmess":
	case "vless":
		if strings.TrimSpace(node.Flow) != "" {
			return false
		}
	default:
		return false
	}
	netName := normalizeNetwork(node.Transport.Network)
	return netName != "xhttp" && netName != "kcp"
}

func (b *configBuilder) applyBalancers(root map[string]any) {
	if len(b.balancers) == 0 {
		return
	}
	tags := map[string]bool{}
	balList := make([]map[string]any, 0, len(b.balancers))
	var burst, plain []string
	for _, spec := range b.balancers {
		tags[spec.tag] = true
		balList = append(balList, map[string]any{
			"tag":         spec.tag,
			"selector":    spec.members,
			"strategy":    map[string]any{"type": spec.strategy},
			"fallbackTag": spec.members[0],
		})
		if spec.strategy == "leastLoad" {
			burst = append(burst, spec.members...)
		} else {
			plain = append(plain, spec.members...)
		}
	}

	routing, _ := root["routing"].(map[string]any)
	if routing != nil {
		if rawRules, ok := routing["rules"].([]map[string]any); ok {
			rewritten := make([]map[string]any, 0, len(rawRules))
			for _, rule := range rawRules {
				if outTag, ok := rule["outboundTag"].(string); ok && tags[outTag] {
					cp := make(map[string]any, len(rule))
					for k, v := range rule {
						if k != "outboundTag" {
							cp[k] = v
						}
					}
					cp["balancerTag"] = outTag
					rewritten = append(rewritten, cp)
				} else {
					rewritten = append(rewritten, rule)
				}
			}
			routing["rules"] = rewritten
		}
		routing["balancers"] = balList
		root["routing"] = routing
	}

	probeURL := b.st.Settings.LatencyTestURL
	if probeURL == "" {
		probeURL = "https://www.gstatic.com/generate_204"
	}
	timeoutSec := b.st.Settings.LatencyTimeout
	if timeoutSec <= 0 {
		timeoutSec = 6
	}
	if len(plain) > 0 {
		root["observatory"] = map[string]any{
			"subjectSelector":   plain,
			"probeURL":          probeURL,
			"probeInterval":     "1m",
			"enableConcurrency": true,
		}
	}
	if len(burst) > 0 {
		root["burstObservatory"] = map[string]any{
			"subjectSelector": burst,
			"pingConfig": map[string]any{
				"destination": probeURL,
				"interval":    "1m",
				"sampling":    3,
				"timeout":     fmt.Sprintf("%ds", timeoutSec),
			},
		}
	}
}

func applyConfigTemplate(cfg map[string]any, text string) error {
	trimmed := strings.TrimSpace(text)
	if trimmed == "" {
		return nil
	}
	var over map[string]any
	if err := json.Unmarshal([]byte(trimmed), &over); err != nil {
		return fmt.Errorf("config template is not a valid JSON object: %w", err)
	}
	if rawIn, ok := over["inbounds"].([]any); ok {
		delete(over, "inbounds")
		if cur, ok := cfg["inbounds"].([]map[string]any); ok {
			combined := make([]any, 0, len(cur)+len(rawIn))
			for _, item := range cur {
				combined = append(combined, item)
			}
			combined = append(combined, rawIn...)
			cfg["inbounds"] = combined
		}
	}
	if rawOut, ok := over["outbounds"].([]any); ok {
		delete(over, "outbounds")
		if cur, ok := cfg["outbounds"].([]map[string]any); ok {
			combined := make([]any, 0, len(cur)+len(rawOut))
			for _, item := range cur {
				combined = append(combined, item)
			}
			combined = append(combined, rawOut...)
			cfg["outbounds"] = combined
		}
	}
	if routingOver, ok := over["routing"].(map[string]any); ok {
		delete(over, "routing")
		routing, _ := cfg["routing"].(map[string]any)
		if routing == nil {
			routing = map[string]any{}
		}
		if rawRules, ok := routingOver["rules"].([]any); ok {
			delete(routingOver, "rules")
			combined := append([]any{}, rawRules...)
			switch cur := routing["rules"].(type) {
			case []map[string]any:
				for _, r := range cur {
					combined = append(combined, r)
				}
			case []any:
				combined = append(combined, cur...)
			}
			routing["rules"] = combined
		}
		if rawBals, ok := routingOver["balancers"].([]any); ok {
			delete(routingOver, "balancers")
			var combined []any
			switch cur := routing["balancers"].(type) {
			case []map[string]any:
				for _, b := range cur {
					combined = append(combined, b)
				}
			case []any:
				combined = append(combined, cur...)
			}
			combined = append(combined, rawBals...)
			routing["balancers"] = combined
		}
		mergeMaps(routing, routingOver)
		cfg["routing"] = routing
	}
	mergeMaps(cfg, over)
	return nil
}

func mergeMaps(dst, src map[string]any) {
	for k, v := range src {
		if vMap, ok := v.(map[string]any); ok {
			if curMap, ok := dst[k].(map[string]any); ok {
				mergeMaps(curMap, vMap)
				continue
			}
		}
		dst[k] = v
	}
}

// BuildTestConfig generates a minimal inbound-less Xray config for isolated core.Dial latency probing.
func BuildTestConfig(node Node, settings DNSSettings) ([]byte, error) {
	b := &configBuilder{}
	proxyOutbounds, err := b.nodeOutbounds(node, tagProxy, "", true, true)
	if err != nil {
		return nil, err
	}
	return b.probeConfig(proxyOutbounds, settings)
}

// Compile only the requested path. User routing rules, mixed listeners and
// custom configuration overlays must never redirect a latency measurement.
func BuildChainTestConfig(st State, chainID string) ([]byte, error) {
	b := newConfigBuilder(st, nil)
	obs, err := b.targetOutbounds(Target{Kind: "chain", ID: chainID}, tagProxy)
	if err != nil {
		return nil, err
	}
	return b.probeConfig(obs, st.Settings.DNS)
}

func (b *configBuilder) probeConfig(proxyOutbounds []map[string]any, settings DNSSettings) ([]byte, error) {
	directOutbound := map[string]any{
		"tag":      tagDirect,
		"protocol": "freedom",
		"settings": map[string]any{},
	}
	outbounds := append(proxyOutbounds, directOutbound)
	_, direct, err := dnsEndpoints(settings, false)
	if err != nil {
		return nil, err
	}
	markOutbounds(outbounds, XrayMark, settings.QueryStrategy)
	dns := map[string]any{
		"servers":       []map[string]any{{"address": direct, "tag": tagDNSDirect}},
		"queryStrategy": settings.QueryStrategy,
	}
	if hosts := parseHosts(settings.Hosts); len(hosts) > 0 {
		dns["hosts"] = hosts
	}
	rules := []map[string]any{{"type": "field", "inboundTag": []string{tagDNSDirect}, "outboundTag": tagDirect}}
	rules = append(rules, b.loopbackRules...)
	rules = append(rules, map[string]any{"type": "field", "network": "tcp,udp", "outboundTag": tagProxy})
	cfg := map[string]any{
		"log":       map[string]any{"loglevel": "none"},
		"dns":       dns,
		"outbounds": outbounds,
		"routing": map[string]any{
			"domainStrategy": "AsIs",
			"rules":          rules,
		},
	}
	b.applyBalancers(cfg)
	return json.Marshal(cfg)
}

func buildProtocolOutbound(node Node, tag string) (map[string]any, error) {
	label := node.DisplayName()
	addr := strings.TrimSpace(node.Address)
	if addr == "" {
		return nil, fmt.Errorf("%s: server address is empty", label)
	}
	if node.Port < 1 || node.Port > 65535 {
		return nil, fmt.Errorf("%s: invalid port %d", label, node.Port)
	}

	ob := map[string]any{"tag": tag}
	switch node.Proto {
	case "vless":
		if strings.TrimSpace(node.UUID) == "" {
			return nil, fmt.Errorf("%s: missing user ID", label)
		}
		enc := strings.TrimSpace(node.Encryption)
		if enc == "" {
			enc = "none"
		}
		settings := map[string]any{
			"address":    addr,
			"port":       node.Port,
			"id":         strings.TrimSpace(node.UUID),
			"encryption": enc,
			"level":      0,
		}
		if f := strings.TrimSpace(node.Flow); f != "" {
			settings["flow"] = f
		}
		ss, err := buildStreamSettings(node)
		if err != nil {
			return nil, err
		}
		ob["protocol"] = "vless"
		ob["settings"] = settings
		ob["streamSettings"] = ss

	case "vmess":
		if strings.TrimSpace(node.UUID) == "" {
			return nil, fmt.Errorf("%s: missing user ID", label)
		}
		sec := strings.TrimSpace(node.Method)
		if sec == "" {
			sec = "auto"
		}
		ss, err := buildStreamSettings(node)
		if err != nil {
			return nil, err
		}
		ob["protocol"] = "vmess"
		ob["settings"] = map[string]any{
			"address":  addr,
			"port":     node.Port,
			"id":       strings.TrimSpace(node.UUID),
			"security": sec,
			"level":    0,
		}
		ob["streamSettings"] = ss

	case "trojan":
		if node.Password == "" {
			return nil, fmt.Errorf("%s: missing password", label)
		}
		ss, err := buildStreamSettings(node)
		if err != nil {
			return nil, err
		}
		ob["protocol"] = "trojan"
		ob["settings"] = map[string]any{
			"address":  addr,
			"port":     node.Port,
			"password": node.Password,
			"level":    0,
		}
		ob["streamSettings"] = ss

	case "shadowsocks":
		if strings.TrimSpace(node.Method) == "" || node.Password == "" {
			return nil, fmt.Errorf("%s: Shadowsocks needs a method and password", label)
		}
		ob["protocol"] = "shadowsocks"
		ob["settings"] = map[string]any{
			"address":  addr,
			"port":     node.Port,
			"method":   strings.TrimSpace(node.Method),
			"password": node.Password,
			"level":    0,
		}

	case "socks", "http":
		settings := map[string]any{
			"address": addr,
			"port":    node.Port,
		}
		if node.Username != "" {
			settings["user"] = node.Username
			settings["pass"] = node.Password
		}
		ob["protocol"] = node.Proto
		ob["settings"] = settings
		if node.TLS.Security == "tls" {
			ob["streamSettings"] = map[string]any{
				"security":    "tls",
				"tlsSettings": buildTLSObject(node, true),
			}
		}

	case "wireguard":
		w := node.WireGuard
		if strings.TrimSpace(w.SecretKey) == "" || strings.TrimSpace(w.PublicKey) == "" {
			return nil, fmt.Errorf("%s: WireGuard needs a private key and peer public key", label)
		}
		host := addr
		if strings.Contains(host, ":") {
			host = "[" + host + "]"
		}
		peer := map[string]any{
			"publicKey": strings.TrimSpace(w.PublicKey),
			"endpoint":  fmt.Sprintf("%s:%d", host, node.Port),
		}
		if psk := strings.TrimSpace(w.PreSharedKey); psk != "" {
			peer["preSharedKey"] = psk
		}
		if w.KeepAlive > 0 {
			peer["keepAlive"] = w.KeepAlive
		}
		addrs := splitCommaList(w.Addresses)
		if len(addrs) == 0 {
			addrs = []string{"172.16.0.2/32"}
		}
		mtu := w.MTU
		if mtu <= 0 {
			mtu = 1420
		}
		settings := map[string]any{
			"secretKey":   strings.TrimSpace(w.SecretKey),
			"address":     addrs,
			"peers":       []map[string]any{peer},
			"mtu":         mtu,
			"noKernelTun": true, // use gVisor netstack so routers don't need kmod-tun/wg
		}
		if res := parseReservedBytes(w.Reserved); len(res) == 3 {
			settings["reserved"] = res
		}
		ob["protocol"] = "wireguard"
		ob["settings"] = settings

	case "hysteria2":
		tlsObj := buildTLSObject(node, false)
		if _, hasALPN := tlsObj["alpn"]; !hasALPN {
			tlsObj["alpn"] = []string{"h3"}
		}
		stream := map[string]any{
			"network": "hysteria",
			"hysteriaSettings": map[string]any{
				"version": 2,
				"auth":    node.Password,
			},
			"security":    "tls",
			"tlsSettings": tlsObj,
		}
		if fm, ok, err := parseFinalMask(node.FinalMaskJSON, label); err != nil {
			return nil, err
		} else if ok {
			stream["finalmask"] = fm
		} else {
			fm := map[string]any{}
			var udp []map[string]any
			if hp := strings.TrimSpace(node.Hysteria.HopPorts); hp != "" {
				iv := node.Hysteria.HopInterval
				if iv < 5 {
					iv = 30
				}
				udp = append(udp, map[string]any{
					"type": "udphop",
					"settings": map[string]any{
						"mode":        "intervalLocal,intervalRemote",
						"interval":    iv,
						"remotePorts": strings.ReplaceAll(hp, " ", ""),
					},
				})
			}
			if node.Hysteria.ObfsType == "salamander" && node.Hysteria.ObfsPassword != "" {
				udp = append(udp, map[string]any{
					"type":     "salamander",
					"settings": map[string]any{"password": node.Hysteria.ObfsPassword},
				})
			}
			if len(udp) > 0 {
				fm["udp"] = udp
			}
			quic := map[string]any{}
			if node.Hysteria.UpMbps > 0 {
				quic["brutalUp"] = fmt.Sprintf("%d mbps", node.Hysteria.UpMbps)
			}
			if node.Hysteria.DownMbps > 0 {
				quic["brutalDown"] = fmt.Sprintf("%d mbps", node.Hysteria.DownMbps)
			}
			if len(quic) > 0 {
				fm["quicParams"] = quic
			}
			if len(fm) > 0 {
				stream["finalmask"] = fm
			}
		}
		ob["protocol"] = "hysteria"
		ob["settings"] = map[string]any{
			"version": 2,
			"address": addr,
			"port":    node.Port,
		}
		ob["streamSettings"] = stream

	default:
		return nil, fmt.Errorf("%s: unsupported protocol %q", label, node.Proto)
	}
	return ob, nil
}

func buildStreamSettings(node Node) (map[string]any, error) {
	label := node.DisplayName()
	t := node.Transport
	netName := normalizeNetwork(t.Network)
	stream := map[string]any{}

	switch netName {
	case "tcp":
		stream["network"] = "tcp"
		if strings.ToLower(t.HeaderType) == "http" {
			paths := splitCommaList(t.Path)
			if len(paths) == 0 {
				paths = []string{"/"}
			}
			hosts := splitCommaList(t.Host)
			req := map[string]any{"path": paths}
			if len(hosts) > 0 {
				req["headers"] = map[string]any{"Host": hosts}
			}
			stream["tcpSettings"] = map[string]any{
				"header": map[string]any{"type": "http", "request": req},
			}
		}
	case "ws":
		p := t.Path
		if p == "" {
			p = "/"
		}
		ws := map[string]any{"path": p}
		if t.Host != "" {
			ws["host"] = t.Host
		}
		stream["network"] = "ws"
		stream["wsSettings"] = ws
	case "httpupgrade":
		p := t.Path
		if p == "" {
			p = "/"
		}
		hu := map[string]any{"path": p}
		if t.Host != "" {
			hu["host"] = t.Host
		}
		stream["network"] = "httpupgrade"
		stream["httpupgradeSettings"] = hu
	case "grpc":
		gs := map[string]any{"serviceName": t.ServiceName}
		if t.GRPCMultiMode {
			gs["multiMode"] = true
		}
		if t.Authority != "" {
			gs["authority"] = t.Authority
		}
		stream["network"] = "grpc"
		stream["grpcSettings"] = gs
	case "xhttp":
		p := t.Path
		if p == "" {
			p = "/"
		}
		xh := map[string]any{"path": p}
		if t.Host != "" {
			xh["host"] = t.Host
		}
		if m := strings.TrimSpace(t.XHTTPMode); m != "" {
			xh["mode"] = m
		}
		if extraRaw := strings.TrimSpace(t.XHTTPExtra); extraRaw != "" {
			var extra map[string]any
			if err := json.Unmarshal([]byte(extraRaw), &extra); err != nil {
				return nil, fmt.Errorf("%s: invalid XHTTP extra JSON: %w", label, err)
			}
			xh["extra"] = extra
		}
		stream["network"] = "xhttp"
		stream["xhttpSettings"] = xh
	case "kcp":
		ks := map[string]any{}
		if t.KCPMTU > 0 {
			ks["mtu"] = t.KCPMTU
		}
		if t.KCPTTI > 0 {
			ks["tti"] = t.KCPTTI
		}
		stream["network"] = "kcp"
		stream["kcpSettings"] = ks
		if strings.TrimSpace(node.FinalMaskJSON) == "" {
			stream["finalmask"] = map[string]any{"udp": legacyKCPMasks(t)}
		}
	default:
		return nil, fmt.Errorf("%s: unsupported transport %q", label, netName)
	}

	switch strings.ToLower(node.TLS.Security) {
	case "tls":
		stream["security"] = "tls"
		stream["tlsSettings"] = buildTLSObject(node, true)
	case "reality":
		if strings.TrimSpace(node.TLS.RealityPublicKey) == "" {
			return nil, fmt.Errorf("%s: REALITY public key (pbk) is missing", label)
		}
		stream["security"] = "reality"
		stream["realitySettings"] = buildRealityObject(node)
	}

	if fm, ok, err := parseFinalMask(node.FinalMaskJSON, label); err != nil {
		return nil, err
	} else if ok {
		stream["finalmask"] = fm
	}
	return stream, nil
}

func hostHeaderSNI(node Node) string {
	netName := normalizeNetwork(node.Transport.Network)
	if netName != "ws" && netName != "httpupgrade" && netName != "xhttp" {
		return ""
	}
	hosts := splitCommaList(node.Transport.Host)
	if len(hosts) == 0 {
		return ""
	}
	if _, err := netip.ParseAddr(hosts[0]); err == nil {
		return ""
	}
	return hosts[0]
}

func buildTLSObject(node Node, withFingerprint bool) map[string]any {
	s := node.TLS
	tls := map[string]any{}
	sni := strings.TrimSpace(s.SNI)
	if sni == "" {
		sni = hostHeaderSNI(node)
	}
	if sni != "" {
		tls["serverName"] = sni
	}
	if withFingerprint {
		fp := strings.TrimSpace(s.Fingerprint)
		if fp == "" {
			fp = "chrome"
		}
		tls["fingerprint"] = fp
	}
	if alpn := splitCommaList(s.ALPN); len(alpn) > 0 {
		tls["alpn"] = alpn
	}
	if pins := normalizePin(s.PinnedPeerCertSha256); pins != "" {
		tls["pinnedPeerCertSha256"] = pins
	}
	if v := strings.TrimSpace(s.VerifyPeerCertByName); v != "" {
		tls["verifyPeerCertByName"] = v
	}
	if e := strings.TrimSpace(s.ECHConfigList); e != "" {
		tls["echConfigList"] = e
	}
	// Never emit allowInsecure: NoDelay's core rejects configs that contain it.
	return tls
}

func buildRealityObject(node Node) map[string]any {
	s := node.TLS
	sni := strings.TrimSpace(s.SNI)
	if sni == "" {
		sni = hostHeaderSNI(node)
	}
	fp := strings.TrimSpace(s.Fingerprint)
	if fp == "" {
		fp = "chrome"
	}
	r := map[string]any{
		"fingerprint": fp,
		"publicKey":   strings.TrimSpace(s.RealityPublicKey),
		"shortId":     strings.TrimSpace(s.RealityShortId),
	}
	if sni != "" {
		r["serverName"] = sni
	}
	if s.RealitySpiderX != "" {
		r["spiderX"] = s.RealitySpiderX
	}
	if pqv := strings.TrimSpace(s.RealityMldsa65Verify); pqv != "" {
		r["mldsa65Verify"] = pqv
	}
	return r
}

func parseFinalMask(raw, label string) (map[string]any, bool, error) {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		return nil, false, nil
	}
	var m map[string]any
	if err := json.Unmarshal([]byte(trimmed), &m); err != nil {
		return nil, false, fmt.Errorf("%s: invalid finalmask JSON: %w", label, err)
	}
	return m, true, nil
}

func legacyKCPMasks(t TransportSettings) []map[string]any {
	seedSettings := map[string]any{}
	if t.KCPSeed != "" {
		seedSettings["value"] = t.KCPSeed
	}
	masks := []map[string]any{
		{"type": "mkcp-legacy", "settings": seedSettings},
	}
	header := ""
	switch strings.ToLower(t.HeaderType) {
	case "wechat-video", "wechat":
		header = "wechat"
	case "srtp", "utp", "dtls", "wireguard", "dns":
		header = strings.ToLower(t.HeaderType)
	}
	if header != "" {
		masks = append(masks, map[string]any{
			"type":     "mkcp-legacy",
			"settings": map[string]any{"header": header},
		})
	}
	return masks
}

// Use Xray DNS exclusively. UseIP strategies fall back to the OS resolver on error.
func markOutbounds(outbounds []map[string]any, mark int, queryStrategy string) {
	strategy := "ForceIPv4"
	switch queryStrategy {
	case "UseIPv6":
		strategy = "ForceIPv6"
	case "UseIP":
		strategy = "ForceIP"
	}
	for _, ob := range outbounds {
		proto, _ := ob["protocol"].(string)
		tag, _ := ob["tag"].(string)
		switch strings.ToLower(proto) {
		case "blackhole", "dns", "loopback":
			continue
		}
		if tag == tagBlock {
			continue
		}
		if _, hasPS := ob["proxySettings"]; hasPS {
			continue
		}
		ss, _ := ob["streamSettings"].(map[string]any)
		if ss == nil {
			ss = map[string]any{}
		}
		so, _ := ss["sockopt"].(map[string]any)
		if so == nil {
			so = map[string]any{}
		}
		if _, hasDialer := so["dialerProxy"]; hasDialer {
			continue
		}
		so["mark"] = mark
		if _, hasDS := so["domainStrategy"]; !hasDS {
			so["domainStrategy"] = strategy
		}
		ss["sockopt"] = so
		ob["streamSettings"] = ss
	}
}

func collectServerDomains(outbounds []map[string]any) []string {
	seen := map[string]bool{}
	var out []string
	add := func(raw any) {
		s, ok := raw.(string)
		if !ok {
			return
		}
		host := strings.Trim(strings.ToLower(strings.TrimSpace(s)), "[].")
		if host == "" || host == "localhost" || !strings.Contains(host, ".") {
			return
		}
		if _, err := netip.ParseAddr(host); err == nil {
			return
		}
		m := "full:" + host
		if !seen[m] {
			seen[m] = true
			out = append(out, m)
		}
	}
	for _, ob := range outbounds {
		settings, ok := ob["settings"].(map[string]any)
		if !ok {
			continue
		}
		add(settings["address"])
		if proto, _ := ob["protocol"].(string); proto == "tailscale" {
			control, _ := settings["controlUrl"].(string)
			if u, err := url.Parse(control); err == nil {
				add(u.Hostname())
			}
			if !seen["domain:tailscale.com"] {
				seen["domain:tailscale.com"] = true
				out = append(out, "domain:tailscale.com")
			}
		}
		if peers, ok := settings["peers"].([]any); ok {
			for _, p := range peers {
				if pm, ok := p.(map[string]any); ok {
					if ep, ok := pm["endpoint"].(string); ok {
						h, _ := splitHostPort(ep)
						add(h)
					}
				}
			}
		}
		if peers, ok := settings["peers"].([]map[string]any); ok {
			for _, pm := range peers {
				if ep, ok := pm["endpoint"].(string); ok {
					h, _ := splitHostPort(ep)
					add(h)
				}
			}
		}
	}
	return out
}

// Direct resolvers need an address before DNS is available. For DoH, keep
// the hostname in the URL for SNI and certificate verification.
func dnsEndpoints(settings DNSSettings, directMode bool) (string, string, error) {
	remote, direct := strings.TrimSpace(settings.RemoteServer), strings.TrimSpace(settings.DirectServer)
	if remote == "" {
		remote = defaultDoH
	}
	if direct == "" {
		direct = defaultDoH
	}
	if err := settings.validateResolver(remote, directMode); err != nil {
		return "", "", fmt.Errorf("remote DNS: %w", err)
	}
	if err := settings.validateResolver(direct, true); err != nil {
		return "", "", fmt.Errorf("bootstrap DNS: %w", err)
	}
	return remote, direct, nil
}

func (settings DNSSettings) validateResolver(raw string, direct bool) error {
	addr, err := netip.ParseAddr(raw)
	if err != nil {
		u, err := url.Parse(raw)
		if err != nil || u.Hostname() == "" || u.User != nil || u.Fragment != "" {
			return errors.New("use a resolver IP or a DNS URL")
		}
		if u.Port() != "" {
			port, err := strconv.ParseUint(u.Port(), 10, 16)
			if err != nil || port == 0 {
				return errors.New("invalid DNS port")
			}
		}
		switch u.Scheme {
		case "https", "https+one", "tcp", "udp":
		default:
			return errors.New("use https, tcp or udp without a local transport override")
		}
		host := strings.TrimSuffix(strings.ToLower(u.Hostname()), ".")
		if host == "localhost" || strings.HasSuffix(host, ".localhost") {
			return errors.New("localhost would create a DNS loop")
		}
		addr, err = netip.ParseAddr(host)
		if err != nil {
			if direct {
				if u.Scheme != "https" && u.Scheme != "https+one" {
					return errors.New("use a literal IP address for plain DNS")
				}
				if strings.HasSuffix(u.Hostname(), ".") || strings.ContainsAny(host, ":%") {
					return errors.New("use a DNS hostname without a zone or trailing dot")
				}
				return settings.validateStaticResolver(host)
			}
			return nil
		}
	}
	addr = addr.Unmap()
	if !addr.IsGlobalUnicast() || addr.Zone() != "" {
		return errors.New("use a unicast address outside loopback and link-local ranges")
	}
	return nil
}

// Only exact Static Hosts entries can supply a bootstrap address. Wildcard
// matches and aliases could trigger another resolver lookup before startup.
func (settings DNSSettings) validateStaticResolver(host string) error {
	var found, compatible bool
	for name, value := range parseHosts(settings.Hosts) {
		if !strings.EqualFold(strings.TrimPrefix(name, "full:"), host) {
			continue
		}
		if found {
			return fmt.Errorf("keep one Static Hosts entry for %s", host)
		}
		found = true
		addresses, ok := value.([]string)
		if !ok {
			addresses = []string{value.(string)}
		}
		for _, raw := range addresses {
			ip, err := netip.ParseAddr(raw)
			ip = ip.Unmap()
			if err != nil || ip.Zone() != "" || !ip.IsGlobalUnicast() {
				return fmt.Errorf("use only unicast IP addresses for %s in Static Hosts", host)
			}
			if settings.QueryStrategy == "UseIP" || ip.Is6() == (settings.QueryStrategy == "UseIPv6") {
				compatible = true
			}
		}
	}
	if !found {
		return fmt.Errorf("add %s and its IP address on one line in Static Hosts to use this HTTPS resolver", host)
	}
	if !compatible {
		return fmt.Errorf("the Static Hosts address for %s must match the DNS query strategy", host)
	}
	return nil
}

func iranDomainMatchers(geo *GeoIndex) []string {
	domains := []string{"domain:ir"}
	for _, tag := range []string{"category-ir", "ir"} {
		if geo.Contains("geosite.dat", tag) {
			domains = append(domains, "geosite:"+tag)
		}
	}
	return domains
}

func (b *configBuilder) buildDNSConfig(remote, direct string, serverDomains []string) map[string]any {
	// Keep one shared cache/HTTP2 connection per resolver. Only bootstrap
	// names need a direct path before the proxy is reachable.
	remoteServer := map[string]any{"address": remote, "tag": tagDNSRemote, "finalQuery": true}
	servers := make([]any, 0, 3)
	if len(serverDomains) > 0 {
		servers = append(servers, map[string]any{
			"address": direct, "domains": serverDomains,
			"skipFallback": true, "finalQuery": true, "tag": tagDNSDirect,
		})
	}
	if b.tailnetTag != "" {
		domains := b.tailnetDomains
		if len(domains) == 0 {
			domains = []string{"domain:" + defaultTailnetSuffix}
		}
		servers = append(servers, map[string]any{
			"address": magicDNS, "domains": domains,
			"skipFallback": true, "finalQuery": true, "tag": tagDNSTailnet,
		})
	}
	// Exact server names must win over any overlapping routing rules.
	servers = append(servers, remoteServer)
	if b.st.Routing.Mode == "rule" && b.st.Settings.DNS.SplitDNS {
		var proxiedDomains []string
		var directDomains []string
		seenDirect := map[string]bool{}
		addDirectDomain := func(m string) {
			if m != "" && !seenDirect[m] {
				seenDirect[m] = true
				directDomains = append(directDomains, m)
			}
		}
		if b.st.Routing.BypassIran {
			for _, m := range iranDomainMatchers(b.geo) {
				addDirectDomain(m)
			}
		}
		for _, r := range b.st.Routing.Rules {
			if !r.Enabled {
				continue
			}
			switch r.Outbound.Kind {
			case "proxy", "node", "chain":
				for _, d := range r.Domains {
					if m := NormalizeDomainMatcher(d); m != "" {
						proxiedDomains = append(proxiedDomains, m)
					}
				}
			case "direct":
				for _, d := range r.Domains {
					addDirectDomain(NormalizeDomainMatcher(d))
				}
			}
		}
		if len(directDomains) > 0 {
			if len(proxiedDomains) > 0 {
				remoteServer["domains"] = proxiedDomains
			}
			servers = append(servers, map[string]any{
				"address": direct, "domains": directDomains,
				"skipFallback": true, "finalQuery": true, "tag": tagDNSDirect,
			})
		}
	}

	dnsObj := map[string]any{
		"servers":                servers,
		"queryStrategy":          b.st.Settings.DNS.QueryStrategy,
		"disableFallbackIfMatch": true,
	}
	if hosts := parseHosts(b.st.Settings.DNS.Hosts); len(hosts) > 0 {
		dnsObj["hosts"] = hosts
	}
	return dnsObj
}

func parseHosts(text string) map[string]any {
	hosts := map[string]any{}
	for _, line := range strings.FieldsFunc(text, func(r rune) bool { return r == '\r' || r == '\n' }) {
		clean := strings.TrimSpace(strings.Split(line, "#")[0])
		fields := strings.Fields(clean)
		if len(fields) < 2 {
			continue
		}
		var vals []string
		for _, f := range fields[1:] {
			vals = append(vals, splitCommaList(f)...)
		}
		if len(vals) == 1 {
			hosts[fields[0]] = vals[0]
		} else if len(vals) > 1 {
			hosts[fields[0]] = vals
		}
	}
	return hosts
}

func (b *configBuilder) buildRoutingConfig(tproxyTags []string, ruleTags map[string]string, mixedPairs [][2]string) (map[string]any, error) {
	rules := []map[string]any{}
	add := func(r map[string]any) {
		r["type"] = "field"
		rules = append(rules, r)
	}

	add(map[string]any{"inboundTag": []string{tagControl}, "outboundTag": tagProxy})
	if len(tproxyTags) > 0 {
		add(map[string]any{"inboundTag": tproxyTags, "port": "53", "outboundTag": tagDNSOut})
	}
	for _, mp := range mixedPairs {
		add(map[string]any{"inboundTag": []string{mp[0]}, "outboundTag": mp[1]})
	}
	for _, lr := range b.loopbackRules {
		add(lr)
	}

	mode := b.st.Routing.Mode
	if mode == "direct" {
		add(map[string]any{"network": "tcp,udp", "outboundTag": tagDirect})
		return map[string]any{"domainStrategy": "AsIs", "rules": rules}, nil
	}

	add(map[string]any{"inboundTag": []string{tagDNSDirect}, "outboundTag": tagDirect})
	add(map[string]any{"inboundTag": []string{tagDNSRemote}, "outboundTag": tagProxy})
	if b.tailnetTag != "" {
		add(map[string]any{"inboundTag": []string{tagDNSTailnet}, "outboundTag": b.tailnetTag})
	}

	if mode == "rule" {
		for _, rule := range b.st.Routing.Rules {
			if !rule.Enabled {
				continue
			}
			xrayRules, err := b.convertUserRule(rule, ruleTags)
			if err != nil {
				return nil, err
			}
			for _, xr := range xrayRules {
				add(xr)
			}
		}
	}

	if b.tailnetTag != "" {
		// Before Bypass LAN, which would send 100.64.0.0/10 direct.
		domains := b.tailnetDomains
		if len(domains) == 0 {
			domains = []string{"domain:" + defaultTailnetSuffix}
		}
		add(map[string]any{"ip": []string{tailnetCIDR}, "outboundTag": b.tailnetTag})
		add(map[string]any{"domain": domains, "outboundTag": b.tailnetTag})
	}
	if b.st.Routing.BlockAds {
		if b.geo.Contains("geosite.dat", "category-ads-all") {
			add(map[string]any{"domain": []string{"geosite:category-ads-all"}, "outboundTag": tagBlock})
		} else {
			b.warn("Ad blocking requires geosite:category-ads-all, which is missing from geosite.dat.")
		}
	}
	if b.st.Routing.BlockQUIC {
		add(map[string]any{"network": "udp", "port": "443", "outboundTag": tagBlock})
	}
	if b.st.Routing.BypassLAN {
		add(map[string]any{"ip": privateCIDRs, "outboundTag": tagDirect})
		add(map[string]any{"domain": []string{"full:localhost", "domain:local", "domain:lan"}, "outboundTag": tagDirect})
	}
	if mode == "rule" && b.st.Routing.BypassIran {
		add(map[string]any{"domain": iranDomainMatchers(b.geo), "outboundTag": tagDirect})
		if b.geo.Contains("geoip.dat", "ir") {
			add(map[string]any{"ip": []string{"geoip:ir"}, "outboundTag": tagDirect})
		} else {
			b.warn("geoip:ir is missing from geoip.dat; only .ir domains bypass the proxy.")
		}
	}
	add(map[string]any{"network": "tcp,udp", "outboundTag": tagProxy})

	ds := b.st.Routing.DomainStrategy
	if mode != "rule" || ds == "" {
		ds = "AsIs"
	}
	return map[string]any{"domainStrategy": ds, "rules": rules}, nil
}

var validPortsRe = regexp.MustCompile(`^[0-9,\- ]+$`)

func (b *configBuilder) convertUserRule(rule RoutingRule, ruleTags map[string]string) ([]map[string]any, error) {
	name := strings.TrimSpace(rule.Name)
	if name == "" {
		name = "Untitled rule"
	}
	var outTag string
	switch rule.Outbound.Kind {
	case "proxy":
		outTag = tagProxy
	case "direct":
		outTag = tagDirect
	case "block":
		outTag = tagBlock
	case "node", "chain":
		t, ok := ruleTags[rule.Outbound.Kind+":"+rule.Outbound.ID]
		if !ok {
			b.warn(fmt.Sprintf("Rule %q points to an unavailable server or chain (skipped).", name))
			return nil, nil
		}
		outTag = t
	default:
		return nil, fmt.Errorf("rule %q has an unknown outbound %q", name, rule.Outbound.Kind)
	}

	common := map[string]any{}
	if ports := strings.TrimSpace(rule.Ports); ports != "" {
		if !validPortsRe.MatchString(ports) {
			return nil, fmt.Errorf("rule %q: invalid port specification %q", name, ports)
		}
		common["port"] = strings.ReplaceAll(ports, " ", "")
	}
	if netVal := strings.ReplaceAll(strings.ToLower(rule.Network), " ", ""); netVal != "" {
		switch netVal {
		case "tcp", "udp", "tcp,udp", "udp,tcp":
			common["network"] = netVal
		default:
			return nil, fmt.Errorf("rule %q: network must be tcp, udp, or tcp,udp", name)
		}
	}
	if len(rule.Protocols) > 0 {
		common["protocol"] = append([]string(nil), rule.Protocols...)
	}
	var sources []string
	for _, s := range rule.SourceIPs {
		if trimmed := strings.TrimSpace(s); trimmed != "" {
			sources = append(sources, trimmed)
		}
	}
	if len(sources) > 0 {
		common["source"] = sources
	}

	var domains []string
	for _, d := range rule.Domains {
		if m := NormalizeDomainMatcher(d); m != "" {
			domains = append(domains, m)
		}
	}
	var ips []string
	for _, ip := range rule.IPs {
		if trimmed := strings.TrimSpace(ip); trimmed != "" {
			ips = append(ips, trimmed)
		}
	}
	for _, matcher := range append(append([]string{}, domains...), ips...) {
		if !IsGeoMatcher(matcher) {
			continue
		}
		if b.geo == nil {
			return nil, fmt.Errorf("rule %q uses %s, but geo files are missing", name, matcher)
		}
		if problem := b.geo.Problem(matcher); problem != "" {
			return nil, fmt.Errorf("rule %q: %s", name, problem)
		}
	}

	cloneCommon := func() map[string]any {
		m := make(map[string]any, len(common)+2)
		for k, v := range common {
			m[k] = v
		}
		m["outboundTag"] = outTag
		return m
	}

	var out []map[string]any
	if len(domains) > 0 {
		r := cloneCommon()
		r["domain"] = domains
		out = append(out, r)
	}
	if len(ips) > 0 {
		r := cloneCommon()
		r["ip"] = ips
		out = append(out, r)
	}
	if len(out) == 0 && len(common) > 0 {
		out = append(out, cloneCommon())
	}
	return out, nil
}

func NormalizeDomainMatcher(raw string) string {
	val := strings.TrimSpace(raw)
	if val == "" {
		return ""
	}
	lower := strings.ToLower(val)
	for _, p := range []string{"domain:", "full:", "keyword:", "regexp:", "geosite:", "ext:", "dotless:"} {
		if strings.HasPrefix(lower, p) {
			return val
		}
	}
	d := val
	if scheme := strings.Index(d, "://"); scheme >= 0 {
		d = d[scheme+3:]
	}
	if slash := strings.IndexByte(d, '/'); slash >= 0 {
		d = d[:slash]
	}
	d = strings.TrimPrefix(d, "*.")
	d = strings.TrimLeft(d, ".")
	if d == "" {
		return ""
	}
	return "domain:" + strings.ToLower(d)
}

func shortID(id string) string {
	l := strings.ToLower(id)
	if len(l) > 8 {
		return l[:8]
	}
	return l
}

func splitCommaList(s string) []string {
	var out []string
	for _, p := range strings.Split(s, ",") {
		p = strings.TrimSpace(p)
		if p != "" {
			out = append(out, p)
		}
	}
	return out
}

// Parsing checks the generated config without changing the running core's
// process-wide dialer. Only create full instances in tests or at connect time.
func ValidateConfig(cfgBytes []byte) error {
	_, err := core.LoadConfig("json", bytes.NewReader(cfgBytes))
	return err
}

func parseReservedBytes(s string) []int {
	var out []int
	for _, p := range splitCommaList(s) {
		if v, err := strconv.Atoi(p); err == nil {
			out = append(out, v)
		}
	}
	return out
}

// Validate before saving so a missing geo tag or invalid address in the
// editor cannot leave the next boot with an unusable ruleset.
func (b *configBuilder) validateRule(r RoutingRule) error {
	tags := map[string]string{}
	out := r.Outbound
	switch out.Kind {
	case "node", "chain":
		if _, err := b.targetOutbounds(Target{Kind: out.Kind, ID: out.ID}, tagProxy); err != nil {
			return err
		}
		tags[out.Kind+":"+out.ID] = tagProxy
	}
	rules, err := b.convertUserRule(r, tags)
	if err != nil {
		return err
	}
	if len(rules) == 0 {
		return errors.New("add at least one match condition")
	}
	for _, rule := range rules {
		rule["type"] = "field"
		domains, _ := rule["domain"].([]string)
		for _, d := range domains {
			if pattern, ok := strings.CutPrefix(d, "regexp:"); ok {
				if _, err := regexp.Compile(pattern); err != nil {
					return err
				}
			}
		}
	}
	raw, err := json.Marshal(map[string]any{"routing": map[string]any{"rules": rules}})
	if err != nil {
		return err
	}
	return ValidateConfig(raw)
}
