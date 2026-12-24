package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"strconv"
	"strings"
)

type uciSection struct {
	Type    string
	Name    string
	Options map[string]string
	Lists   map[string][]string
}

func (s uciSection) opt(k string) string {
	if s.Options == nil {
		return ""
	}
	return strings.TrimSpace(s.Options[k])
}

// parseUCI parses OpenWrt /etc/config/* UCI files, including multiline single/double-quoted values.
func parseUCI(text string) []uciSection {
	var sections []uciSection
	var cur *uciSection

	flush := func() {
		if cur != nil {
			sections = append(sections, *cur)
			cur = nil
		}
	}

	i := 0
	n := len(text)
	skipWS := func() {
		for i < n && (text[i] == ' ' || text[i] == '\t' || text[i] == '\r' || text[i] == '\n') {
			i++
		}
	}
	readToken := func() (string, bool) {
		for i < n && (text[i] == ' ' || text[i] == '\t') {
			i++
		}
		if i >= n || text[i] == '\n' || text[i] == '\r' || text[i] == '#' {
			return "", false
		}
		q := text[i]
		if q == '\'' || q == '"' {
			i++
			var sb strings.Builder
			for i < n {
				ch := text[i]
				if ch == '\\' && q == '"' && i+1 < n {
					i++
					sb.WriteByte(text[i])
					i++
					continue
				}
				if ch == q {
					i++
					break
				}
				if ch != '\r' {
					sb.WriteByte(ch)
				}
				i++
			}
			return sb.String(), true
		}
		start := i
		for i < n && text[i] != ' ' && text[i] != '\t' && text[i] != '\r' && text[i] != '\n' {
			i++
		}
		return text[start:i], true
	}
	skipLine := func() {
		for i < n && text[i] != '\n' {
			i++
		}
		if i < n && text[i] == '\n' {
			i++
		}
	}

	for i < n {
		skipWS()
		if i >= n {
			break
		}
		if text[i] == '#' {
			skipLine()
			continue
		}
		kw, ok := readToken()
		if !ok {
			skipLine()
			continue
		}
		switch kw {
		case "package":
			skipLine()
		case "config":
			typ, ok1 := readToken()
			name, _ := readToken()
			skipLine()
			if !ok1 || typ == "" {
				continue
			}
			flush()
			cur = &uciSection{
				Type:    typ,
				Name:    name,
				Options: map[string]string{},
				Lists:   map[string][]string{},
			}
		case "option":
			key, ok1 := readToken()
			val, _ := readToken()
			skipLine()
			if cur != nil && ok1 && key != "" {
				cur.Options[key] = val
			}
		case "list":
			key, ok1 := readToken()
			val, ok2 := readToken()
			skipLine()
			if cur != nil && ok1 && ok2 && key != "" {
				cur.Lists[key] = append(cur.Lists[key], val)
			}
		default:
			skipLine()
		}
	}
	flush()
	return sections
}

type PassWall2Summary struct {
	Subscriptions int    `json:"subscriptions"`
	Nodes         int    `json:"nodes"`
	Chains        int    `json:"chains"`
	Rules         int    `json:"rules"`
	MixedPorts    int    `json:"mixedPorts"`
	ShuntUsed     string `json:"shuntUsed,omitempty"`
}

type PassWall2ImportResult struct {
	Summary  PassWall2Summary `json:"summary"`
	Warnings []string         `json:"warnings"`
	Apply    func(*State)
}

func ImportPassWall2(uciText string, geo *GeoIndex) (PassWall2ImportResult, error) {
	sections := parseUCI(uciText)
	if len(sections) == 0 {
		return PassWall2ImportResult{}, errors.New("no UCI sections found in passwall2 config")
	}

	var warnings []string
	warn := func(msg string) {
		for _, w := range warnings {
			if w == msg {
				return
			}
		}
		warnings = append(warnings, msg)
	}

	var (
		globalSec      *uciSection
		globalRulesSec *uciSection
		globalOtherSec *uciSection
		subSecs        []uciSection
		nodeSecs       []uciSection
		shuntRuleSecs  []uciSection
		socksSecs      []uciSection
	)
	for i := range sections {
		s := sections[i]
		switch s.Type {
		case "global":
			globalSec = &s
		case "global_rules":
			globalRulesSec = &s
		case "global_other":
			globalOtherSec = &s
		case "subscribe_list":
			subSecs = append(subSecs, s)
		case "nodes":
			nodeSecs = append(nodeSecs, s)
		case "shunt_rules":
			shuntRuleSecs = append(shuntRuleSecs, s)
		case "socks":
			socksSecs = append(socksSecs, s)
		}
	}

	// 1. Subscriptions
	var subs []Subscription
	subByRemark := map[string]string{}
	for idx, sec := range subSecs {
		rawURL := sec.opt("url")
		if rawURL == "" {
			continue
		}
		name := sec.opt("remark")
		if name == "" {
			name = fmt.Sprintf("PassWall2 Sub %d", idx+1)
		}
		hours := 12
		if sec.opt("auto_update") == "0" {
			hours = 0
		} else if iv, err := strconv.Atoi(sec.opt("interval_update")); err == nil && iv > 0 {
			hours = iv
		}
		sub := Subscription{
			ID:              fmt.Sprintf("pw2sub-%d", idx+1),
			Name:            name,
			URL:             rawURL,
			Enabled:         true,
			AutoUpdateHours: hours,
			UserAgent:       sec.opt("user_agent"),
			UpdateViaProxy:  sec.opt("access_mode") == "proxy",
		}
		subs = append(subs, sub)
		subByRemark[strings.ToLower(name)] = sub.ID
	}

	// 2. Partition nodes vs balancers vs shunts vs iface
	var (
		nodes        []Node
		nodeIDs      = map[string]bool{}
		nodeNames    = map[string]string{}
		balSecs      []uciSection
		shuntSecs    []uciSection
		ifaceIDs     = map[string]bool{}
		chainedSecs  []uciSection
		nodeSecByID  = map[string]uciSection{}
	)
	for _, sec := range nodeSecs {
		if sec.Name != "" {
			nodeSecByID[sec.Name] = sec
		}
		proto := strings.ToLower(sec.opt("protocol"))
		if proto == "" {
			continue
		}
		switch proto {
		case "_shunt":
			shuntSecs = append(shuntSecs, sec)
			continue
		case "_balancing":
			balSecs = append(balSecs, sec)
			continue
		case "_iface":
			ifaceIDs[sec.Name] = true
			continue
		case "_urltest", "_default", "_direct", "_blackhole":
			continue
		}

		// Only Xray-compatible nodes (skip empty sing-box stubs or unsupported types if malformed)
		n, ok, err := convertPassWall2Node(sec, subByRemark)
		if err != nil {
			warn(fmt.Sprintf("Node %q (%s): %v (skipped)", sec.opt("remarks"), sec.Name, err))
			continue
		}
		if !ok {
			continue
		}
		if sec.opt("type") == "sing-box" && n.Proto == "http" && n.Address == "" {
			continue
		}
		nodes = append(nodes, n)
		nodeIDs[n.ID] = true
		nodeNames[n.ID] = n.DisplayName()
		if sec.opt("chain_proxy") == "1" || sec.opt("chain_proxy") == "2" {
			chainedSecs = append(chainedSecs, sec)
		}
	}

	// 3. Balancers (_balancing)
	var chains []ProxyChain
	effectiveTarget := map[string]Target{}
	for id := range nodeIDs {
		effectiveTarget[id] = Target{Kind: "node", ID: id}
	}
	for id := range ifaceIDs {
		effectiveTarget[id] = Target{Kind: "direct"}
	}

	balancerIDs := map[string]bool{}
	for _, sec := range balSecs {
		rawList := sec.Lists["balancing_node"]
		fallback := sec.opt("fallback_node")
		var hops []string
		seen := map[string]bool{}
		if fallback != "" && nodeIDs[fallback] {
			hops = append(hops, fallback)
			seen[fallback] = true
		}
		for _, id := range rawList {
			if id == "" || seen[id] || !nodeIDs[id] {
				continue
			}
			hops = append(hops, id)
			seen[id] = true
		}
		if len(hops) == 0 {
			warn(fmt.Sprintf("Balancer %q (%s) has no valid nodes (skipped)", sec.opt("remarks"), sec.Name))
			continue
		}
		strategy := mapPassWall2Strategy(sec.opt("balancingStrategy"))
		name := sec.opt("remarks")
		if name == "" {
			name = sec.Name
		}
		chains = append(chains, ProxyChain{
			ID:       sec.Name,
			Name:     name,
			Hops:     hops,
			Strategy: strategy,
		})
		balancerIDs[sec.Name] = true
		effectiveTarget[sec.Name] = Target{Kind: "chain", ID: sec.Name}
	}

	// 4. Chained nodes (chain_proxy == 1 preproxy_node, chain_proxy == 2 to_node)
	for _, sec := range chainedSecs {
		mode := sec.opt("chain_proxy")
		var hops []string
		var chName string
		if mode == "1" {
			pre := sec.opt("preproxy_node")
			if pre == "" || (!nodeIDs[pre] && !balancerIDs[pre]) {
				continue
			}
			hops = []string{pre, sec.Name}
			chName = nodeNames[sec.Name] + " (chained)"
		} else if mode == "2" {
			to := sec.opt("to_node")
			if to == "" || (!nodeIDs[to] && !balancerIDs[to]) {
				continue
			}
			hops = []string{sec.Name, to}
			toName := nodeNames[to]
			if toName == "" {
				toName = to
			}
			chName = nodeNames[sec.Name] + " → " + toName
		}
		if len(hops) == 2 {
			chID := "chain-" + sec.Name
			chains = append(chains, ProxyChain{
				ID:   chID,
				Name: chName,
				Hops: hops,
			})
			effectiveTarget[sec.Name] = Target{Kind: "chain", ID: chID}
		}
	}

	// 5. Choose primary _shunt section & convert shunt_rules
	shuntNameList := map[string]bool{}
	for _, sr := range shuntRuleSecs {
		if sr.Name != "" {
			shuntNameList[sr.Name] = true
		}
	}
	var primaryShunt *uciSection
	if globalSec != nil {
		gn := globalSec.opt("node")
		for i := range shuntSecs {
			if shuntSecs[i].Name == gn {
				primaryShunt = &shuntSecs[i]
				break
			}
		}
	}
	if primaryShunt == nil && len(shuntSecs) > 0 {
		bestScore := -1
		for i := range shuntSecs {
			score := 0
			for k, v := range shuntSecs[i].Options {
				if shuntNameList[k] && v != "" && v != "_default" {
					score++
				}
			}
			if score > bestScore {
				bestScore = score
				primaryShunt = &shuntSecs[i]
			}
		}
	}

	var rules []RoutingRule
	for _, sr := range shuntRuleSecs {
		targetVal := ""
		if primaryShunt != nil {
			targetVal = primaryShunt.opt(sr.Name)
		}
		if (targetVal == "" || targetVal == "_default") && sr.Name == "FakeDNSStale" {
			for _, other := range shuntSecs {
				if other.opt(sr.Name) == "_blackhole" {
					targetVal = "_blackhole"
					break
				}
			}
		}

		out := mapShuntOutbound(targetVal, effectiveTarget, warn, sr.Name)
		domains := parseShuntList(sr.opt("domain_list"), true, geo, warn, sr.Name)
		ips := parseShuntList(sr.opt("ip_list"), false, geo, warn, sr.Name)
		if len(domains) == 0 && len(ips) == 0 {
			continue
		}
		name := sr.opt("remarks")
		if name == "" {
			name = sr.Name
		}
		rules = append(rules, RoutingRule{
			ID:       "pw2rule-" + sr.Name,
			Name:     name,
			Enabled:  true,
			Domains:  domains,
			IPs:      ips,
			Network:  sr.opt("network"),
			Outbound: out,
		})
	}

	// 6. Extra Mixed Ports (config socks)
	var extraPorts []MixedPort
	for idx, sec := range socksSecs {
		port, err := strconv.Atoi(sec.opt("port"))
		if err != nil || port < 1 || port > 65535 {
			continue
		}
		nodeRef := sec.opt("node")
		target, ok := effectiveTarget[nodeRef]
		if !ok {
			warn(fmt.Sprintf("Socks port %d references missing node %q (skipped)", port, nodeRef))
			continue
		}
		extraPorts = append(extraPorts, MixedPort{
			ID:      fmt.Sprintf("pw2port-%d", idx+1),
			Port:    port,
			Target:  target,
			Enabled: sec.opt("enabled") == "1",
		})
	}

	// 7. Global target + DNS + GeoSource + safety checks
	var mainTarget Target
	if globalSec != nil {
		gn := globalSec.opt("node")
		if t, ok := effectiveTarget[gn]; ok && t.Kind != "direct" {
			mainTarget = t
		} else if primaryShunt != nil {
			defNode := primaryShunt.opt("default_node")
			if t, ok := effectiveTarget[defNode]; ok && t.Kind != "direct" {
				mainTarget = t
			}
		}
	}
	if mainTarget.IsEmpty() {
		if len(chains) > 0 {
			mainTarget = Target{Kind: "chain", ID: chains[0].ID}
		} else if len(nodes) > 0 {
			for _, n := range nodes {
				if !IsNoticeNode(n.Name) {
					mainTarget = Target{Kind: "node", ID: n.ID}
					break
				}
			}
		}
	}

	if globalSec != nil && globalSec.opt("enabled") == "1" {
		warn("PassWall2 is currently enabled on this router. Auto-connect was kept off in NoXray; stop/disable PassWall2 before connecting NoXray to avoid TPROXY port conflicts.")
	}

	shuntUsed := ""
	if primaryShunt != nil {
		shuntUsed = primaryShunt.Name
	}

	res := PassWall2ImportResult{
		Summary: PassWall2Summary{
			Subscriptions: len(subs),
			Nodes:         len(nodes),
			Chains:        len(chains),
			Rules:         len(rules),
			MixedPorts:    len(extraPorts),
			ShuntUsed:     shuntUsed,
		},
		Warnings: warnings,
		Apply: func(st *State) {
			// Replace prior PassWall2-imported objects cleanly for idempotency while preserving unrelated manual entries.
			st.Subscriptions = mergeByPrefix(st.Subscriptions, subs, "pw2sub-", func(s Subscription) string { return s.ID })
			pwNodeSet := map[string]bool{}
			for _, sec := range nodeSecs {
				if sec.Name != "" {
					pwNodeSet[sec.Name] = true
				}
			}
			// Copies a refresh saved under other IDs would take over the imported ones on the next refresh.
			pwSubSet := map[string]bool{}
			for _, n := range nodes {
				if n.SubscriptionID != "" {
					pwSubSet[n.SubscriptionID] = true
				}
			}
			keptNodes := st.Nodes[:0]
			for _, existing := range st.Nodes {
				if !pwNodeSet[existing.ID] && !pwSubSet[existing.SubscriptionID] {
					keptNodes = append(keptNodes, existing)
				}
			}
			st.Nodes = append(keptNodes, nodes...)

			pwChainSet := map[string]bool{}
			for _, c := range chains {
				pwChainSet[c.ID] = true
			}
			keptChains := st.Chains[:0]
			for _, existing := range st.Chains {
				if !pwChainSet[existing.ID] && !strings.HasPrefix(existing.ID, "chain-") {
					keptChains = append(keptChains, existing)
				}
			}
			st.Chains = append(keptChains, chains...)

			st.Routing.Rules = mergeByPrefix(st.Routing.Rules, rules, "pw2rule-", func(r RoutingRule) string { return r.ID })
			st.Settings.Inbound.ExtraMixedPorts = mergeByPrefix(st.Settings.Inbound.ExtraMixedPorts, extraPorts, "pw2port-", func(m MixedPort) string { return m.ID })

			if !mainTarget.IsEmpty() {
				st.Target = mainTarget
			}
			st.Routing.Mode = "rule"
			st.Routing.BypassLAN = true
			st.Routing.BypassIran = false // PassWall2's explicit Iran/iranproxy/AI/ProxyGame rules define exact precedence.
			st.Routing.BlockAds = false
			if primaryShunt != nil && primaryShunt.opt("domainStrategy") != "" {
				st.Routing.DomainStrategy = primaryShunt.opt("domainStrategy")
			}

			if globalSec != nil {
				if doh := globalSec.opt("remote_dns_doh"); doh != "" {
					st.Settings.DNS.RemoteServer = doh
				}
				if ddns := globalSec.opt("direct_dns"); ddns != "" {
					st.Settings.DNS.DirectServer = ddns
				}
				if hosts := globalSec.opt("dns_hosts"); hosts != "" {
					st.Settings.DNS.Hosts = hosts
				}
				if globalSec.opt("enabled") == "1" {
					st.Settings.AutoConnect = false
				}
			}
			if globalRulesSec != nil && strings.Contains(strings.ToLower(globalRulesSec.opt("geosite_url")), "chocolate4u") {
				st.Settings.GeoSource = "chocolate4u"
			}
			if globalOtherSec != nil && globalOtherSec.opt("url_test_url") != "" {
				st.Settings.LatencyTestURL = globalOtherSec.opt("url_test_url")
			}
		},
	}
	return res, nil
}

func mergeByPrefix[T any](existing, incoming []T, prefix string, idOf func(T) string) []T {
	out := make([]T, 0, len(existing)+len(incoming))
	for _, item := range existing {
		if !strings.HasPrefix(idOf(item), prefix) {
			out = append(out, item)
		}
	}
	return append(out, incoming...)
}

func convertPassWall2Node(sec uciSection, subByRemark map[string]string) (Node, bool, error) {
	proto := strings.ToLower(sec.opt("protocol"))
	switch proto {
	case "vless", "vmess", "trojan", "shadowsocks", "socks", "http", "hysteria2", "wireguard":
	case "ss":
		proto = "shadowsocks"
	default:
		return Node{}, false, nil
	}

	addr := sec.opt("address")
	port, _ := strconv.Atoi(sec.opt("port"))
	if addr == "" || port < 1 || port > 65535 {
		return Node{}, false, errors.New("missing address or port")
	}

	n := Node{
		ID:       sec.Name,
		Name:     sec.opt("remarks"),
		Proto:    proto,
		Address:  addr,
		Port:     port,
		UUID:     sec.opt("uuid"),
		Flow:     sec.opt("flow"),
		Password: sec.opt("password"),
		Username: sec.opt("username"),
	}
	if sec.opt("add_mode") == "2" {
		if grp := strings.ToLower(sec.opt("group")); grp != "" {
			if sid, ok := subByRemark[grp]; ok {
				n.SubscriptionID = sid
			}
		}
	}

	switch proto {
	case "vless":
		n.Encryption = sec.opt("encryption")
		if n.Encryption == "" {
			n.Encryption = "none"
		}
	case "vmess":
		n.Method = sec.opt("security")
		if n.Method == "" {
			n.Method = "auto"
		}
	case "shadowsocks":
		n.Method = sec.opt("method")
		if n.Method == "" {
			n.Method = sec.opt("ss_method")
		}
	case "hysteria2":
		if pw := sec.opt("hysteria2_auth_password"); pw != "" {
			n.Password = pw
		}
		n.Hysteria.HopPorts = sec.opt("hysteria2_hop")
		n.Hysteria.ObfsPassword = sec.opt("hysteria2_obfs_password")
		if n.Hysteria.ObfsPassword != "" {
			n.Hysteria.ObfsType = "salamander"
		}
		n.Hysteria.UpMbps, _ = strconv.Atoi(sec.opt("hysteria2_up_mbps"))
		n.Hysteria.DownMbps, _ = strconv.Atoi(sec.opt("hysteria2_down_mbps"))
	case "wireguard":
		n.WireGuard = WireGuardSettings{
			SecretKey:    sec.opt("wireguard_secret_key"),
			PublicKey:    sec.opt("wireguard_public_key"),
			PreSharedKey: sec.opt("wireguard_preSharedKey"),
			Addresses:    sec.opt("wireguard_ip_address"),
			Reserved:     sec.opt("wireguard_reserved"),
		}
		n.WireGuard.MTU, _ = strconv.Atoi(sec.opt("wireguard_mtu"))
		n.WireGuard.KeepAlive, _ = strconv.Atoi(sec.opt("wireguard_keepAlive"))
	}

	netType := normalizeNetwork(sec.opt("transport"))
	t := TransportSettings{
		Network:    netType,
		HeaderType: "none",
	}
	switch netType {
	case "tcp":
		if guise := sec.opt("tcp_guise"); guise == "http" {
			t.HeaderType = "http"
			t.Host = sec.opt("tcp_guise_http_host")
			t.Path = sec.opt("tcp_guise_http_path")
		}
	case "ws":
		t.Host = sec.opt("ws_host")
		t.Path = sec.opt("ws_path")
	case "httpupgrade":
		t.Host = sec.opt("httpupgrade_host")
		t.Path = sec.opt("httpupgrade_path")
	case "grpc":
		t.ServiceName = sec.opt("grpc_serviceName")
		t.Authority = sec.opt("grpc_authority")
		t.GRPCMultiMode = sec.opt("grpc_mode") == "multi"
	case "xhttp":
		t.Host = sec.opt("xhttp_host")
		t.Path = sec.opt("xhttp_path")
		t.XHTTPMode = sec.opt("xhttp_mode")
		if rawExtra := sec.opt("xhttp_extra"); rawExtra != "" {
			if strings.HasPrefix(rawExtra, "{") {
				t.XHTTPExtra = rawExtra
			} else if decoded, ok := decodeBase64Any(rawExtra); ok {
				var check map[string]any
				if json.Unmarshal(decoded, &check) == nil {
					t.XHTTPExtra = strings.TrimSpace(string(decoded))
				}
			}
		}
	case "kcp":
		t.HeaderType = sec.opt("mkcp_guise")
		t.KCPSeed = sec.opt("mkcp_seed")
		t.KCPMTU, _ = strconv.Atoi(sec.opt("mkcp_mtu"))
		t.KCPTTI, _ = strconv.Atoi(sec.opt("mkcp_tti"))
	}
	n.Transport = t

	tlsSec := "none"
	if sec.opt("reality") == "1" {
		tlsSec = "reality"
	} else if sec.opt("tls") == "1" || proto == "hysteria2" {
		tlsSec = "tls"
	}
	fp := sec.opt("fingerprint")
	if fp == "" {
		fp = sec.opt("utls")
	}
	n.TLS = TLSSettings{
		Security:             tlsSec,
		SNI:                  sec.opt("tls_serverName"),
		ALPN:                 sec.opt("alpn"),
		Fingerprint:          fp,
		ECHConfigList:        sec.opt("ech_config"),
		RealityPublicKey:     sec.opt("reality_publicKey"),
		RealityShortId:       sec.opt("reality_shortId"),
		RealitySpiderX:       sec.opt("reality_spiderX"),
		RealityMldsa65Verify: sec.opt("reality_mldsa65Verify"),
	}
	n.Summary = NodeSummary(n)
	return n, true, nil
}

func mapPassWall2Strategy(s string) string {
	switch strings.ToLower(strings.TrimSpace(s)) {
	case "random":
		return "random"
	case "roundrobin":
		return "roundRobin"
	case "leastload":
		return "leastLoad"
	default:
		return "leastPing"
	}
}

func mapShuntOutbound(val string, effectiveTarget map[string]Target, warn func(string), ruleName string) RuleOutbound {
	switch val {
	case "_direct":
		return RuleOutbound{Kind: "direct"}
	case "_blackhole":
		return RuleOutbound{Kind: "block"}
	case "", "_default":
		return RuleOutbound{Kind: "proxy"}
	default:
		if t, ok := effectiveTarget[val]; ok {
			if t.Kind == "direct" {
				return RuleOutbound{Kind: "direct"}
			}
			return RuleOutbound{Kind: t.Kind, ID: t.ID}
		}
		warn(fmt.Sprintf("Shunt rule %q target %q was not found; falling back to default proxy.", ruleName, val))
		return RuleOutbound{Kind: "proxy"}
	}
}

func parseShuntList(raw string, isDomain bool, geo *GeoIndex, warn func(string), ruleName string) []string {
	var out []string
	seen := map[string]bool{}
	for _, line := range strings.FieldsFunc(raw, func(r rune) bool { return r == '\r' || r == '\n' }) {
		s := strings.TrimSpace(line)
		if s == "" || strings.HasPrefix(s, "#") {
			continue
		}
		if strings.HasPrefix(strings.ToLower(s), "rule-set:") {
			warn(fmt.Sprintf("Rule %q: skipped sing-box rule-set entry %q.", ruleName, s))
			continue
		}
		if isDomain && strings.EqualFold(s, "geosite:ir") && geo != nil {
			if !geo.Contains("geosite.dat", "ir") && geo.Contains("geosite.dat", "category-ir") {
				s = "geosite:category-ir"
			}
		}
		if IsGeoMatcher(s) && geo != nil {
			if prob := geo.Problem(s); prob != "" {
				warn(fmt.Sprintf("Rule %q: skipped %s (%s).", ruleName, s, prob))
				continue
			}
		}
		if !seen[s] {
			seen[s] = true
			out = append(out, s)
		}
	}
	return out
}
