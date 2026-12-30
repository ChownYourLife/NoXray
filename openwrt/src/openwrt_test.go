package main

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"io/fs"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	xlog "github.com/xtls/xray-core/common/log"
	"github.com/xtls/xray-core/core"
	_ "github.com/xtls/xray-core/main/distro/all"
)

func TestParseAndExportRoundTrip(t *testing.T) {
	links := []string{
		"vless://11111111-2222-3333-4444-555555555555@example.com:443?encryption=none&security=reality&sni=www.google.com&fp=chrome&pbk=3K2s8vQ6n7k7oQ8yG2lM4nR9tV1wX3zA5bC7dE9fG1k&sid=1a2b&type=xhttp&mode=auto&path=%2Fapi#Tehran%20Edge",
		"vmess://" + base64.StdEncoding.EncodeToString([]byte(`{"v":"2","ps":"VMess Node","add":"vm.example.com","port":"8443","id":"aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee","net":"ws","type":"none","host":"cdn.example.com","path":"/ws","tls":"tls","sni":"cdn.example.com"}`)),
		"trojan://secretpass@tr.example.com:443?sni=tr.example.com&type=tcp#Trojan",
		"ss://" + base64.RawURLEncoding.EncodeToString([]byte("aes-256-gcm:pass123")) + "@1.2.3.4:8388#SS1",
		"socks://user1:pass1@1.2.3.4:1080#Socks1",
		"hysteria2://myauth@hy.example.com:443?mport=20000-30000&hopinterval=20&obfs=salamander&obfs-password=salpw&upmbps=50&downmbps=100&sni=hy.example.com#Hy2",
		"wireguard://6G5V8x1k2m3n4p5q6r7s8t9u0v1w2x3y4z5A6B7C8E0=@10.20.30.40:51820?publickey=7H6W9y2l3n4o5q6r7s8t9u0v1w2x3y4z5A6B7C8D9F1=&address=172.16.0.2/32&reserved=1,2,3&mtu=1280#WG",
	}
	for _, raw := range links {
		n1, err := ParseLink(raw)
		if err != nil {
			t.Fatalf("parse %s: %v", raw, err)
		}
		exported, ok := ExportLink(n1)
		if !ok {
			t.Fatalf("expected exportable %s", n1.Proto)
		}
		n2, err := ParseLink(exported)
		if err != nil {
			t.Fatalf("re-parse %s -> %s: %v", n1.Proto, exported, err)
		}
		if n2.Proto != n1.Proto || n2.Address != n1.Address || n2.Port != n1.Port || n2.Name != n1.Name {
			t.Fatalf("round-trip mismatch for %s: got %+v vs %+v", n1.Proto, n2, n1)
		}
	}
}

func TestFiltersAlertsAndLegacyMigration(t *testing.T) {
	nodes := []Node{
		{Name: "DE Frankfurt"},
		{Name: "NL Amsterdam"},
		{Name: "US Ads Test"},
	}
	filtered := FilterNodes(nodes, "DE|NL", "Ads")
	if len(filtered) != 2 {
		t.Fatalf("expected 2 filtered nodes, got %d", len(filtered))
	}

	now := time.Unix(1800000000, 0)
	alerts := ComputeAccountAlerts([]Subscription{
		{ID: "s1", Name: "HighQuota", Enabled: true, Upload: 450, Download: 450, Total: 1000, ExpireUnix: now.Add(48 * time.Hour).Unix()},
		{ID: "s2", Name: "ExpiredSub", Enabled: true, ExpireUnix: now.Add(-1 * time.Hour).Unix()},
		{ID: "s3", Name: "DisabledSub", Enabled: false, ExpireUnix: now.Add(-1 * time.Hour).Unix()},
	}, now)
	if len(alerts) != 2 || !alerts[1].Urgent || alerts[0].Urgent {
		t.Fatalf("unexpected alerts: %+v", alerts)
	}

	// Legacy v1 state.json migration
	v1 := `{"nodes":[{"id":"n1","proto":"vless","address":"1.1.1.1","port":443,"uuid":"u"}],"selectedId":"n1","routing":{"bypassIran":true},"settings":{"killSwitch":true,"remoteDNS":"https://9.9.9.9/dns-query","directDNS":"8.8.8.8"}}`
	st, err := decodeStateJSON([]byte(v1))
	if err != nil {
		t.Fatalf("decode v1: %v", err)
	}
	if st.Target.Kind != "node" || st.Target.ID != "n1" || !st.Settings.KillSwitch.Enabled || st.Settings.DNS.RemoteServer != "https://9.9.9.9/dns-query" || st.Settings.DNS.DirectServer != "8.8.8.8" {
		t.Fatalf("legacy migration failed: %+v", st)
	}
}

func TestFullConfigsValidateWithEmbeddedXrayCore(t *testing.T) {
	st := defaultState()
	st.Routing.BlockQUIC = true
	st.Routing.BlockAds = true
	st.Routing.BypassIran = true
	st.Settings.Fragment.Enabled = true
	st.Settings.Mux.Enabled = true
	st.Settings.DNS.Hosts = "custom.lan 192.168.1.50"
	st.Settings.Inbound.MixedEnabled = true
	st.Settings.Inbound.MixedPort = 10808
	st.Settings.ConfigTemplate = `{"routing":{"rules":[{"type":"field","domain":["full:template.example"],"outboundTag":"direct"}]}}`

	geoDir := os.Getenv("NOXRAY_TEST_GEO")
	if geoDir == "" {
		geoDir = t.TempDir()
	}
	geo := NewGeoIndex(geoDir)
	_ = os.Setenv("XRAY_LOCATION_ASSET", geoDir)

	links := []string{
		"vless://11111111-2222-3333-4444-555555555555@example.com:443?encryption=none&security=reality&pbk=3K2s8vQ6n7k7oQ8yG2lM4nR9tV1wX3zA5bC7dE9fG1k&sid=abcd&type=tcp#VLESS-REALITY",
		"vless://11111111-2222-3333-4444-555555555555@example.com:443?encryption=none&security=tls&sni=example.com&type=xhttp&mode=auto&path=/xh#VLESS-XHTTP",
		"vmess://" + base64.StdEncoding.EncodeToString([]byte(`{"v":"2","ps":"VMess","add":"example.com","port":"443","id":"11111111-2222-3333-4444-555555555555","net":"ws","path":"/ws","tls":"tls"}`)),
		"trojan://pass123@example.com:443?sni=example.com#Trojan",
		"ss://" + base64.RawURLEncoding.EncodeToString([]byte("aes-128-gcm:pass123")) + "@1.2.3.4:8388#SS",
		"hysteria2://auth123@example.com:443?mport=20000-20010&obfs=salamander&obfs-password=sal&upmbps=20&downmbps=50&sni=example.com#Hy2",
		"wireguard://6G5V8x1k2m3n4p5q6r7s8t9u0v1w2x3y4z5A6B7C8E0=@1.2.3.4:51820?publickey=7H6W9y2l3n4o5q6r7s8t9u0v1w2x3y4z5A6B7C8D9F1=&address=172.16.0.2/32&mtu=1420#WG",
	}
	for _, l := range links {
		n, err := ParseLink(l)
		if err != nil {
			t.Fatalf("parse %s: %v", l, err)
		}
		st.Nodes = append(st.Nodes, n)
	}

	// Chain + all 4 failover group strategies + extra mixed port + custom rules with source LAN IP
	st.Chains = []ProxyChain{
		{ID: "chain-hop", Name: "2-Hop", Hops: []string{st.Nodes[0].ID, st.Nodes[2].ID}},
		{ID: "grp-ping", Name: "LeastPing", Hops: []string{st.Nodes[0].ID, st.Nodes[3].ID}, Strategy: "leastPing"},
		{ID: "grp-load", Name: "LeastLoad", Hops: []string{st.Nodes[0].ID, st.Nodes[3].ID}, Strategy: "leastLoad"},
		{ID: "grp-rr", Name: "RoundRobin", Hops: []string{st.Nodes[0].ID, st.Nodes[3].ID}, Strategy: "roundRobin"},
		{ID: "grp-rand", Name: "Random", Hops: []string{st.Nodes[0].ID, st.Nodes[3].ID}, Strategy: "random"},
	}
	st.Settings.Inbound.ExtraMixedPorts = []MixedPort{
		{ID: "mp1", Port: 10810, Target: Target{Kind: "chain", ID: "chain-hop"}, Enabled: true},
	}
	st.Routing.Rules = []RoutingRule{
		{
			ID: "r1", Name: "LAN TV Direct", Enabled: true,
			SourceIPs: []string{"192.168.1.40"},
			Domains:   []string{"youtube.com"},
			IPs:       []string{"8.8.8.8"},
			Ports:     "80,443",
			Protocols: []string{"http", "tls"},
			Outbound:  RuleOutbound{Kind: "node", ID: st.Nodes[1].ID},
		},
		{
			ID: "r2", Name: "Via Group", Enabled: true,
			Domains:  []string{"example.org"},
			Outbound: RuleOutbound{Kind: "chain", ID: "grp-load"},
		},
	}

	validateCfg := func(name string, target Target, ipv6 bool) {
		cfgBytes, _, err := BuildMainConfig(st, target, BuildOptions{
			TProxyPortV4: 12345,
			TProxyPortV6: 12346,
			EnableIPv6:   ipv6,
			Geo:          geo,
		})
		if err != nil {
			t.Fatalf("build (%s): %v", name, err)
		}
		if bytes.Contains(cfgBytes, []byte(`"localhost"`)) {
			t.Fatalf("config (%s) must not emit localhost DNS", name)
		}
		loaded, err := core.LoadConfig("json", bytes.NewReader(cfgBytes))
		if err != nil {
			t.Fatalf("LoadConfig (%s): %v\n%s", name, err, cfgBytes)
		}
		inst, err := core.New(loaded)
		if err != nil {
			t.Fatalf("core.New (%s): %v", name, err)
		}
		_ = inst.Close()
	}

	for _, n := range st.Nodes {
		validateCfg("node-"+n.Name, Target{Kind: "node", ID: n.ID}, false)
	}
	validateCfg("auto-v6", Target{Kind: "auto"}, true)
	for _, c := range st.Chains {
		validateCfg("chain-"+c.ID, Target{Kind: "chain", ID: c.ID}, false)
	}
	stDirect := st
	stDirect.Routing.Mode = "direct"
	cfgDirect, _, err := BuildMainConfig(stDirect, Target{Kind: "node", ID: st.Nodes[0].ID}, BuildOptions{
		TProxyPortV4: 12345, TProxyPortV6: 12346, Geo: geo,
	})
	if err != nil {
		t.Fatalf("build direct: %v", err)
	}
	if err := ValidateConfig(cfgDirect); err != nil {
		t.Fatalf("validate direct: %v", err)
	}
}

func TestLogHubAndLeakScore(t *testing.T) {
	hub := NewLogHub()
	hub.SetLevel("info")
	hub.Handle(&xlog.GeneralMessage{
		Severity: xlog.Severity_Info,
		Content:  "got answer: example.com. -> [93.184.216.34] 12ms",
	})
	hub.Handle(&xlog.AccessMessage{
		From:   "192.168.1.55:44123",
		To:     "tcp:93.184.216.34:443",
		Status: xlog.AccessAccepted,
		Detour: "tproxy-in -> proxy",
	})
	conns := hub.Connections()
	if len(conns) != 1 || conns[0].Host != "example.com" || conns[0].RawIP != "93.184.216.34" || conns[0].Outbound != "proxy" {
		t.Fatalf("unexpected access entry: %+v", conns)
	}
	if len(hub.Logs()) != 1 {
		t.Fatalf("expected 1 log entry")
	}

	// CleanIP scoring checks
	f := false
	tr := true
	clean := ComputeIPScore("Residential", false, nil, "DE", IPEvidence{
		RegisteredCountry: "DE",
		RPKI:              "valid",
		TorExit:           &f,
		Blocklists:        map[string]*bool{"dnsbl.dronebl.org": &f},
	})
	if *clean.Score != 90 || clean.Grade != "A" {
		t.Fatalf("expected 90/A clean score, got %d/%s", *clean.Score, clean.Grade)
	}
	risk := 80
	tor := ComputeIPScore("VPN", true, &risk, "US", IPEvidence{TorExit: &tr})
	if *tor.Score > 20 || tor.Grade != "F" {
		t.Fatalf("expected Tor capped <=20/F, got %d/%s", *tor.Score, tor.Grade)
	}
}

func TestRenderNftRules(t *testing.T) {
	off := RenderNftRules(FirewallConfig{Mode: FirewallOff})
	if off != "table inet noxray\ndelete table inet noxray\n" {
		t.Fatalf("unexpected off rules: %s", off)
	}

	tpNo6 := RenderNftRules(FirewallConfig{
		Mode:         FirewallTProxy,
		TProxyPortV4: 12345,
		TProxyPortV6: 12346,
		EnableIPv6:   false,
		KillSwitch:   true,
	})
	for _, want := range []string{
		"auto-merge",
		"meta mark 0xff return",
		"meta nfproto ipv4 meta l4proto tcp socket transparent 1 meta mark set 0x1 accept",
		"meta mark 0x1 counter drop",
		`iifname "lo" meta mark 0x1 tproxy ip to 127.0.0.1:12345 accept`,
		"meta nfproto ipv4 meta l4proto { tcp, udp } tproxy ip to :12345 meta mark set 0x1 accept",
		"meta l4proto { tcp, udp } th dport 853 counter drop",
		"th dport 53 jump intercept",
		"chain forward",
		"chain output_guard",
		"meta nfproto ipv6 counter drop",
	} {
		if !strings.Contains(tpNo6, want) {
			t.Fatalf("tpNo6 missing %q", want)
		}
	}
	if strings.Contains(tpNo6, "255.255.255.255/32") {
		t.Fatalf("bypass_v4 must not duplicate 255.255.255.255/32 inside 240.0.0.0/4")
	}

	tpV6 := RenderNftRules(FirewallConfig{
		Mode:         FirewallTProxy,
		TProxyPortV4: 12345,
		TProxyPortV6: 12346,
		EnableIPv6:   true,
		KillSwitch:   true,
	})
	for _, want := range []string{
		`iifname "lo" meta mark 0x1 tproxy ip6 to [::1]:12346 accept`,
		"meta nfproto ipv6 meta l4proto { tcp, udp } tproxy ip6 to :12346 meta mark set 0x1 accept",
		"th dport 53 meta mark set 0x1 accept",
		"chain forward",
		"chain output_guard",
	} {
		if !strings.Contains(tpV6, want) {
			t.Fatalf("tpV6 missing %q", want)
		}
	}

	ksOnly := RenderNftRules(FirewallConfig{
		Mode:       FirewallKillSwitchOnly,
		EnableIPv6: false,
		KillSwitch: true,
	})
	for _, want := range []string{"chain forward", "chain output_guard", "th dport 53 counter drop", "th dport 853 counter drop"} {
		if !strings.Contains(ksOnly, want) {
			t.Fatalf("ksOnly missing %q", want)
		}
	}
}

func TestExpandedWebAPI(t *testing.T) {
	dir := t.TempDir()
	store, err := NewStore(dir)
	if err != nil {
		t.Fatalf("new store: %v", err)
	}
	engine := NewEngine(store, filepath.Join(dir, "geo"), 12345, true)
	defer engine.Shutdown()
	handler := NewWebHandler(store, engine)

	// Static UI assets
	assets := []string{"/", "/style.css", "/i18n.js", "/routing.js", "/liquid-glass.js", "/vendor/liquid-glass/index.js", "/app.js", "/favicon.svg"}
	chunks, err := fs.Glob(uiAssets, "ui/vendor/liquid-glass/chunks/*.js")
	if err != nil || len(chunks) == 0 {
		t.Fatalf("missing glass renderer chunks: %v", err)
	}
	for _, chunk := range chunks {
		assets = append(assets, strings.TrimPrefix(chunk, "ui"))
	}
	for _, path := range assets {
		rec := httptest.NewRecorder()
		handler.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, path, nil))
		if rec.Code != http.StatusOK || rec.Body.Len() == 0 {
			t.Fatalf("asset %s failed: %d", path, rec.Code)
		}
		if strings.HasSuffix(path, ".js") && !strings.Contains(rec.Header().Get("Content-Type"), "javascript") {
			t.Fatalf("asset %s has invalid module MIME type %q", path, rec.Header().Get("Content-Type"))
		}
		if path == "/favicon.svg" && !strings.Contains(rec.Body.String(), "<svg") {
			t.Fatalf("favicon.svg missing <svg: %s", rec.Body.String())
		}
	}

	// Cross-origin blocked
	bad := httptest.NewRequest(http.MethodPost, "/api/import", strings.NewReader(`{"text":"vless://11111111-2222-3333-4444-555555555555@1.1.1.1:443#N1"}`))
	bad.Host = "192.168.32.1:9090"
	bad.Header.Set("Origin", "http://evil.example")
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, bad)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("expected 403, got %d", rec.Code)
	}

	// Create node via /api/nodes
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/api/nodes", strings.NewReader(`{"proto":"vless","name":"Manual1","address":"1.1.1.1","port":443,"uuid":"11111111-2222-3333-4444-555555555555","tls":{"security":"none"},"transport":{"network":"tcp"}}`)))
	if rec.Code != http.StatusOK {
		t.Fatalf("create node: %d %s", rec.Code, rec.Body.String())
	}
	nodeID := store.Snapshot().Nodes[0].ID

	// Duplicate + Export
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/api/nodes/"+nodeID+"/duplicate", nil))
	if rec.Code != http.StatusOK || len(store.Snapshot().Nodes) != 2 {
		t.Fatalf("duplicate failed: %d", rec.Code)
	}
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/api/nodes/"+nodeID+"/export", nil))
	if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), "vless://") {
		t.Fatalf("export failed: %d %s", rec.Code, rec.Body.String())
	}

	// Create chain + quick rule
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/api/chains", strings.NewReader(`{"name":"G1","hops":["`+nodeID+`"],"strategy":"leastPing"}`)))
	if rec.Code != http.StatusOK || len(store.Snapshot().Chains) != 1 {
		t.Fatalf("chain create failed: %d %s", rec.Code, rec.Body.String())
	}

	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/api/rules/quick", strings.NewReader(`{"sourceIp":"192.168.32.50","outboundKind":"direct"}`)))
	if rec.Code != http.StatusOK || len(store.Snapshot().Routing.Rules) != 1 {
		t.Fatalf("quick rule failed: %d %s", rec.Code, rec.Body.String())
	}

	// Inspect & Backup/Restore
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/api/inspect", nil))
	if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), "xrayConfig") {
		t.Fatalf("inspect failed: %d", rec.Code)
	}

	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/api/backup", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("backup failed: %d", rec.Code)
	}
	backupBody := rec.Body.Bytes()

	// Restore
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/api/restore", bytes.NewReader(backupBody)))
	if rec.Code != http.StatusOK || len(store.Snapshot().Nodes) != 2 {
		t.Fatalf("restore failed: %d %s", rec.Code, rec.Body.String())
	}

	// Check JSON shape of /api/status, /api/devices, /api/connections, /api/logs
	for _, ep := range []string{"/api/status", "/api/devices", "/api/connections", "/api/logs"} {
		rec = httptest.NewRecorder()
		handler.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, ep, nil))
		if rec.Code != http.StatusOK {
			t.Fatalf("%s failed: %d", ep, rec.Code)
		}
		var m map[string]any
		if json.Unmarshal(rec.Body.Bytes(), &m) != nil {
			t.Fatalf("%s invalid JSON", ep)
		}
	}
}

func TestImportPassWall2AndValidateXray(t *testing.T) {
	uci := `
config subscribe_list
	option remark 'Nodelay'
	option url 'https://example.com/sub/test'
	option user_agent 'passwall2'
	option auto_update '0'
	option access_mode 'direct'

config nodes 'sub1'
	option type 'Xray'
	option protocol 'shadowsocks'
	option group 'Nodelay'
	option add_mode '2'
	option address '87.107.191.59'
	option port '7442'
	option method '2022-blake3-aes-128-gcm'
	option password 'AAAAAAAAAAAAAAAAAAAAAA==:BBBBBBBBBBBBBBBBBBBBBB=='
	option remarks 'DE Nodelay'

config nodes 'sub2'
	option type 'Xray'
	option protocol 'vless'
	option address 'n26.nimclub.com'
	option port '443'
	option uuid '11111111-2222-3333-4444-555555555555'
	option encryption 'mlkem768x25519plus.native.0rtt.9z6JQ5swOmpjaNv4WC3O1_TYZyUuxL4cJV9NNKCDUxM'
	option flow 'xtls-rprx-vision'
	option transport 'xhttp'
	option xhttp_host 'skyroom.online'
	option xhttp_path '/'
	option xhttp_mode 'stream-up'
	option xhttp_extra 'eyJtb2RlIjoic3RyZWFtLXVwIiwibm9HUlBDSGVhZGVyIjp0cnVlLCJ4UGFkZGluZ0J5dGVzIjoiMTAwLTEwMDAifQ=='
	option remarks 'NY XHTTP'

config nodes 'vm1'
	option type 'Xray'
	option protocol 'vmess'
	option address 'bgp.nit-mizban.com'
	option port '2082'
	option uuid '2314d8d2-f4d0-4d6c-aabc-c6f49a88b214'
	option security 'auto'
	option transport 'raw'
	option remarks 'DE VMess'

config nodes 'bal_res'
	option type 'Xray'
	option protocol '_balancing'
	option remarks 'for residential'
	option balancingStrategy 'leastPing'
	option fallback_node 'sub1'
	list balancing_node 'sub1'
	list balancing_node 'vm1'

config nodes 'fr_res'
	option type 'Xray'
	option protocol 'socks'
	option address '81.18.63.227'
	option port '43795'
	option username 'u1'
	option password 'p1'
	option chain_proxy '1'
	option preproxy_node 'bal_res'
	option remarks 'france residential'

config nodes 'us_res'
	option type 'Xray'
	option protocol 'http'
	option address '223.29.140.111'
	option port '45979'
	option username 'u2'
	option password 'p2'
	option remarks 'usa residential'

config nodes 'hop_out'
	option type 'Xray'
	option protocol 'shadowsocks'
	option address '94.183.163.118'
	option port '17442'
	option method '2022-blake3-aes-128-gcm'
	option password 'AAAAAAAAAAAAAAAAAAAAAA==:BBBBBBBBBBBBBBBBBBBBBB=='
	option chain_proxy '2'
	option to_node 'us_res'
	option remarks 'NL to USA'

config nodes 'iface_dir'
	option type 'Xray'
	option protocol '_iface'
	option iface 'wan'
	option remarks 'Direct'

config nodes 'shunt_main'
	option type 'Xray'
	option protocol '_shunt'
	option domainStrategy 'IPIfNonMatch'
	option Iran '_direct'
	option AI 'fr_res'
	option ProxyGame 'bal_res'
	option BlockPublicDoH '_blackhole'
	option default_node 'sub1'

config shunt_rules 'BlockPublicDoH'
	option remarks 'Block DoH'
	option network 'tcp,udp'
	option domain_list 'domain:dns.google
domain:one.one.one.one'

config shunt_rules 'Iran'
	option remarks 'Iran'
	option network 'tcp,udp'
	option domain_list 'regexp:.*\.ir$
geosite:ir'
	option ip_list 'geoip:ir
192.168.70.1'

config shunt_rules 'AI'
	option remarks 'AI'
	option network 'tcp,udp'
	option domain_list 'domain:claude.ai'
	option ip_list '160.79.104.0/23'

config shunt_rules 'ProxyGame'
	option remarks 'ProxyGame'
	option domain_list '# comment line
steamcommunity.com
geosite:category-games
rule-set:remote:https://example.com/test.srs'

config socks 's1'
	option enabled '1'
	option port '1086'
	option node 'fr_res'

config socks 's2'
	option enabled '1'
	option port '1088'
	option node 'iface_dir'

config global
	option enabled '1'
	option node 'sub1'
	option remote_dns_doh 'https://9.9.9.9/dns-query'
	option direct_dns '192.168.70.1'
	option dns_hosts 'cloudflare-dns.com 1.1.1.1'

config global_rules
	option geosite_url 'https://github.com/Chocolate4U/Iran-v2ray-rules/releases/latest/download/geosite.dat'
`
	geoDir := os.Getenv("NOXRAY_TEST_GEO")
	if geoDir == "" {
		geoDir = t.TempDir()
	}
	geo := NewGeoIndex(geoDir)
	_ = os.Setenv("XRAY_LOCATION_ASSET", geoDir)

	dir := t.TempDir()
	store, err := NewStore(dir)
	if err != nil {
		t.Fatalf("new store: %v", err)
	}
	engine := NewEngine(store, geoDir, 12345, true)
	defer engine.Shutdown()
	handler := NewWebHandler(store, engine)

	body, _ := json.Marshal(map[string]string{"uciText": uci})
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/api/import/passwall2", bytes.NewReader(body)))
	if rec.Code != http.StatusOK {
		t.Fatalf("passwall2 import failed: %d %s", rec.Code, rec.Body.String())
	}
	var resp struct {
		Summary     PassWall2Summary `json:"summary"`
		Warnings    []string         `json:"warnings"`
		ConfigValid bool             `json:"configValid"`
		State       State            `json:"state"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &resp); err != nil {
		t.Fatalf("decode response: %v", err)
	}
	if !resp.ConfigValid {
		t.Fatalf("expected ConfigValid=true, got false; warnings=%v", resp.Warnings)
	}
	if resp.Summary.Nodes != 6 || resp.Summary.Chains != 3 || resp.Summary.Rules != 4 || resp.Summary.MixedPorts != 2 {
		t.Fatalf("unexpected summary: %+v", resp.Summary)
	}
	if resp.State.Settings.AutoConnect {
		t.Fatalf("expected AutoConnect=false when passwall2 enabled=1")
	}
	if resp.State.Settings.GeoSource != "chocolate4u" {
		t.Fatalf("expected GeoSource chocolate4u, got %q", resp.State.Settings.GeoSource)
	}
	// Verify all nodes (including post-quantum VLESS XHTTP and chain-to-balancer) validate individually.
	for _, n := range resp.State.Nodes {
		cfg, _, err := BuildMainConfig(resp.State, Target{Kind: "node", ID: n.ID}, BuildOptions{
			TProxyPortV4: 12345, TProxyPortV6: 12346, Geo: geo,
		})
		if err != nil {
			t.Fatalf("build node %s: %v", n.ID, err)
		}
		if err := ValidateConfig(cfg); err != nil {
			t.Fatalf("validate node %s: %v\n%s", n.ID, err, cfg)
		}
	}
}

func TestEngineConnectPersistsAutoConnect(t *testing.T) {
	dir := t.TempDir()
	store, err := NewStore(dir)
	if err != nil {
		t.Fatalf("new store: %v", err)
	}
	node := Node{
		ID:        "n1",
		Name:      "Local",
		Proto:     "vless",
		Address:   "1.1.1.1",
		Port:      443,
		UUID:      "11111111-2222-3333-4444-555555555555",
		Transport: TransportSettings{Network: "tcp"},
		TLS:       TLSSettings{Security: "none"},
	}
	if _, err := store.Update(func(s *State) error {
		s.Nodes = []Node{node}
		s.Settings.AutoConnect = false
		s.Settings.Inbound.MixedEnabled = false
		s.Routing.BypassIran = false
		s.Routing.BlockAds = false
		return nil
	}); err != nil {
		t.Fatalf("seed store: %v", err)
	}
	engine := NewEngine(store, dir, 12345, true)
	defer engine.Shutdown()

	if err := engine.ConnectTarget(Target{Kind: "node", ID: "n1"}); err != nil {
		t.Fatalf("ConnectTarget: %v", err)
	}
	if !store.Snapshot().Settings.AutoConnect {
		t.Fatalf("expected AutoConnect=true after ConnectTarget")
	}
	if err := engine.Disconnect(); err != nil {
		t.Fatalf("Disconnect: %v", err)
	}
	if store.Snapshot().Settings.AutoConnect {
		t.Fatalf("expected AutoConnect=false after Disconnect")
	}
}
