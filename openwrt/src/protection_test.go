package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	xlog "github.com/xtls/xray-core/common/log"
	xnet "github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/common/session"
	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/features/outbound"
)

func TestKillSwitchSurvivesRestart(t *testing.T) {
	dir := t.TempDir()
	store, err := NewStore(dir)
	if err != nil {
		t.Fatal(err)
	}
	for _, keep := range []bool{false, true} {
		want := KillSwitchSettings{Enabled: true, KeepOnDisconnect: keep}
		if _, err := store.Update(func(st *State) error {
			st.Settings.KillSwitch = want
			return nil
		}); err != nil {
			t.Fatal(err)
		}
		reopened, err := NewStore(dir)
		if err != nil {
			t.Fatal(err)
		}
		st := reopened.Snapshot()
		if st.Settings.KillSwitch != want {
			t.Fatalf("restart lost protection: %+v", st.Settings.KillSwitch)
		}
		if idleFirewall(st.Settings).Mode != FirewallKillSwitchOnly {
			t.Fatal("unprotected auto-connect")
		}
		st.Settings.AutoConnect = false
		if (idleFirewall(st.Settings).Mode == FirewallKillSwitchOnly) != keep {
			t.Fatal("wrong manual disconnect policy")
		}
	}
}

func TestFirewallGuards(t *testing.T) {
	for _, v6 := range []bool{false, true} {
		for _, ks := range []bool{false, true} {
			rules := RenderNftRules(FirewallConfig{Mode: FirewallTProxy, EnableIPv6: v6, KillSwitch: ks, LANDevice: "trusted"})
			for _, want := range []string{"hook postrouting priority filter - 1", "meta mark 0x1 counter drop", "th dport 53 jump intercept", "iifname \"lo\" meta mark 0x1 counter drop"} {
				if !strings.Contains(rules, want) {
					t.Fatal(want)
				}
			}
			if strings.Contains(rules, "64:ff9b::") || strings.Contains(rules, "meta mark 0x1 return") {
				t.Fatal("unsafe bypass")
			}
			if strings.Index(rules, "th dport 53 jump intercept") > strings.Index(rules, "ip daddr @bypass_v4") {
				t.Fatal("private WAN DNS bypasses capture")
			}
			if strings.Contains(rules, "tproxy ip6") != v6 || strings.Contains(rules, "meta nfproto ipv6 th dport 53 counter drop") == v6 {
				t.Fatal("IPv6 policy mismatch")
			}
			if strings.Contains(rules, "th dport 853 counter drop") != ks {
				t.Fatal("DoT policy mismatch")
			}
			if ks && !strings.Contains(rules, "oifname \"trusted\" return") {
				t.Fatal("LAN management not preserved")
			}
		}
	}
	guard := RenderNftRules(FirewallConfig{Mode: FirewallKillSwitchOnly})
	if strings.Contains(guard, "tproxy ") || strings.Contains(guard, "ip daddr @bypass_v4 accept") || !strings.HasSuffix(guard, "    counter drop\n  }\n}\n") {
		t.Fatal("idle guard must block public and private WAN egress")
	}
}

func dnsTestState() State {
	st := defaultState()
	st.Routing.BlockAds = false
	st.Settings.DNS.DirectServer = "https://8.8.8.8/dns-query"
	st.Settings.Inbound.Sniffing = false
	st.Nodes = []Node{{ID: "test", Proto: "socks", Address: "relay.example", Port: 1080}}
	st.Target = Target{Kind: "node", ID: "test"}
	st.Routing.Rules = []RoutingRule{
		{Enabled: true, Domains: []string{"private.example"}, Outbound: RuleOutbound{Kind: "direct"}},
		{Enabled: true, Domains: []string{"proxy.private.example"}, Outbound: RuleOutbound{Kind: "proxy"}},
	}
	return st
}

func TestResolverSelection(t *testing.T) {
	st := dnsTestState()
	for _, split := range []bool{false, true} {
		st.Settings.DNS.SplitDNS = split
		raw, _, err := BuildMainConfig(st, st.Target, BuildOptions{EnableIPv6: true})
		if err != nil {
			t.Fatal(err)
		}
		var cfg struct {
			DNS struct {
				Servers []struct {
					Address, Tag             string
					Domains                  []string
					FinalQuery, SkipFallback bool
				}
			}
			Inbounds  []struct{ Sniffing struct{ Enabled bool } }
			Outbounds []struct {
				Tag            string
				StreamSettings struct {
					Sockopt struct{ DomainStrategy, DialerProxy string }
				}
			}
		}
		if err := json.Unmarshal(raw, &cfg); err != nil {
			t.Fatal(err)
		}
		servers := cfg.DNS.Servers
		want := 2
		if split {
			want++
		}
		if len(servers) != want || servers[0].Address != st.Settings.DNS.DirectServer || servers[0].Tag != tagDNSDirect ||
			!servers[0].SkipFallback || !servers[0].FinalQuery || strings.Join(servers[0].Domains, ",") != "full:relay.example" ||
			servers[1].Tag != tagDNSRemote || !servers[1].FinalQuery || servers[1].SkipFallback {
			t.Fatalf("resolver policy %+v", servers)
		}
		if split && (!servers[2].SkipFallback || servers[2].Tag != tagDNSDirect || len(servers[1].Domains) != 1) {
			t.Fatalf("split policy %+v", servers)
		}
		for _, in := range cfg.Inbounds {
			if in.Sniffing.Enabled {
				t.Fatal("sniffing was forced on")
			}
		}
		for _, out := range cfg.Outbounds {
			so := out.StreamSettings.Sockopt
			if (out.Tag == tagProxy || out.Tag == tagDirect) && so.DomainStrategy != "ForceIPv4" {
				t.Fatal("system resolver fallback possible")
			}
			if out.Tag == tagDNSOut && so.DialerProxy != tagDoH {
				t.Fatal("non-IP query bypasses DoH")
			}
		}
	}
	probe, err := BuildTestConfig(st.Nodes[0], st.Settings.DNS)
	if err != nil || !bytes.Contains(probe, []byte(st.Settings.DNS.DirectServer)) || !bytes.Contains(probe, []byte(`"inboundTag":["dns-direct"]`)) {
		t.Fatalf("probe bootstrap: %s %v", probe, err)
	}
	if err := ValidateConfig(probe); err != nil {
		t.Fatal(err)
	}
	for _, bad := range []string{"localhost", "127.0.0.1", "::1", "https://[::ffff:127.0.0.1]/dns-query", "https+local://8.8.8.8/dns-query", "udp+local://8.8.8.8", "tcp://localhost:53", "https://8.8.8.8:65536/dns-query"} {
		if _, _, err := dnsEndpoints(DNSSettings{RemoteServer: bad}, false); err == nil {
			t.Errorf("accepted %q", bad)
		}
	}
	if _, _, err := dnsEndpoints(DNSSettings{DirectServer: "https://resolver.example/query"}, false); err == nil {
		t.Fatal("recursive bootstrap")
	}
	if _, d, err := dnsEndpoints(DNSSettings{}, false); err != nil || d != defaultDoH {
		t.Fatal("empty bootstrap must use DoH")
	}
}

func TestNonAddressDNSViaDoH(t *testing.T) {
	// Exercise the real Xray DNS outbound and its internal TCP framing. The
	// only network endpoint here is a local TLS server with a test certificate.
	st := dnsTestState()
	raw, _, err := BuildMainConfig(st, st.Target, BuildOptions{})
	if err != nil {
		t.Fatal(err)
	}
	var cfg map[string]any
	if err := json.Unmarshal(raw, &cfg); err != nil {
		t.Fatal(err)
	}
	delete(cfg, "inbounds")
	raw, _ = json.Marshal(cfg)
	loaded, err := core.LoadConfig("json", bytes.NewReader(raw))
	if err != nil {
		t.Fatal(err)
	}
	inst, err := core.New(loaded)
	if err != nil {
		t.Fatal(err)
	}
	defer inst.Close()
	if err := installDoH(inst, st.Settings.DNS.RemoteServer); err != nil {
		t.Fatal(err)
	}
	h := inst.GetFeature(outbound.ManagerType()).(outbound.Manager).GetHandler(tagDoH).(*dohHandler)
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, err := io.ReadAll(r.Body)
		if err != nil || r.Method != "POST" || r.Header.Get("Content-Type") != dnsMediaType || len(body) < 12 || body[0] != 0 || body[1] != 0 {
			t.Error("invalid DoH request")
			w.WriteHeader(400)
			return
		}
		body[2] |= 128
		w.Header().Set("Content-Type", dnsMediaType)
		_, _ = w.Write(body)
	}))
	defer server.Close()
	h.url = server.URL + "/dns-query"
	h.client = server.Client()
	if err := inst.Start(); err != nil {
		t.Fatal(err)
	}
	ctx := session.ContextWithInbound(context.Background(), &session.Inbound{Tag: tagTProxyIn})
	conn, err := core.Dial(ctx, inst, xnet.TCPDestination(xnet.ParseAddress("192.0.2.1"), 53))
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	for _, typ := range []byte{16, 65, 12} {
		query := []byte{0, 19, 0x12, 0x34, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0, 1, 'a', 0, 0, typ, 0, 1}
		if _, err := conn.Write(query); err != nil {
			t.Fatal(err)
		}
		got := make([]byte, len(query))
		done := make(chan error, 1)
		go func() { _, err := io.ReadFull(conn, got); done <- err }()
		select {
		case err := <-done:
			if err != nil {
				t.Fatal(err)
			}
		case <-time.After(3 * time.Second):
			t.Fatal("timed out waiting for proxied DNS")
		}
		query[4] |= 128
		if !bytes.Equal(got, query) {
			t.Fatalf("got %x, want %x", got, query)
		}
	}
}

func TestNoDirectFallback(t *testing.T) {
	dir := t.TempDir()
	store, err := NewStore(dir)
	if err != nil {
		t.Fatal(err)
	}
	engine := NewEngine(store, dir, 12345, true)
	defer engine.Shutdown()
	if _, err := engine.updateClient(true); !errors.Is(err, errProxyRequired) {
		t.Fatal("proxy-only subscription permitted while disconnected")
	}
	if _, err := engine.RunLeakTest(context.Background()); !errors.Is(err, errProxyRequired) {
		t.Fatal("direct leak test permitted")
	}
	if _, err := store.Update(func(s *State) error { s.Settings.KillSwitch.Enabled = true; return nil }); err != nil {
		t.Fatal(err)
	}
	if _, err := engine.updateClient(false); !errors.Is(err, errProxyRequired) {
		t.Fatal("direct updates permitted during lockdown")
	}
}

func TestSubscriptionProxySwitch(t *testing.T) {
	site := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { io.WriteString(w, "direct") }))
	defer site.Close()
	store, err := NewStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	// An empty core can't carry anything: only a direct request succeeds.
	inst, err := core.New(&core.Config{})
	if err != nil {
		t.Fatal(err)
	}
	e := &Engine{store: store, connected: true, instance: inst}
	// Linux lets only root set the bypass mark, so a refused mark also means the request went direct.
	direct := func(viaProxy bool) (bool, error) {
		_, _, err := e.fetchURL(context.Background(), site.URL, nil, viaProxy)
		return err == nil || errors.Is(err, os.ErrPermission), err
	}
	if ok, err := direct(false); !ok {
		t.Fatalf("direct update: %v", err)
	}
	if ok, _ := direct(true); ok {
		t.Fatal("proxied update went direct")
	}
	if _, err := store.Update(func(s *State) error { s.Settings.KillSwitch.Enabled = true; return nil }); err != nil {
		t.Fatal(err)
	}
	if ok, _ := direct(false); ok {
		t.Fatal("direct update bypassed the kill switch")
	}
}

func TestFailedFirewallCommitPreservesLockdown(t *testing.T) {
	dir := t.TempDir()
	store, err := NewStore(dir)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := store.Update(func(s *State) error {
		*s = dnsTestState()
		s.Settings.KillSwitch = KillSwitchSettings{Enabled: true, KeepOnDisconnect: false}
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	engine := NewEngine(store, dir, 12345, true)
	var applied []FirewallMode
	failed := errors.New("mock nft failure")
	engine.applyFirewall = func(cfg FirewallConfig) error {
		applied = append(applied, cfg.Mode)
		if cfg.Mode == FirewallTProxy {
			return failed
		}
		return nil
	}
	defer engine.Shutdown()
	if err := engine.Connect("test"); !errors.Is(err, failed) {
		t.Fatalf("connect: %v", err)
	}
	if len(applied) != 2 || applied[0] != FirewallKillSwitchOnly || applied[1] != FirewallTProxy || !engine.Status().KillSwitchLockdown {
		t.Fatalf("guard lost on failure: %v", applied)
	}
}

func TestBoundedLogsAndGeoIndex(t *testing.T) {
	var r = ring[int]{limit: 3}
	for i := 1; i <= 8; i++ {
		r.add(i)
	}
	for i, want := range []int{6, 7, 8} {
		if r.snapshot(false)[i] != want || r.snapshot(true)[2-i] != want {
			t.Fatal("ring order")
		}
	}
	r.reset()
	if len(r.snapshot(false)) != 0 {
		t.Fatal("ring did not reset")
	}
	hub := NewLogHub()
	hub.SetAccess(false)
	hub.Handle(&xlog.AccessMessage{From: "192.168.1.1:1234", To: "tcp:example.com:443"})
	if len(hub.Connections()) > 0 {
		t.Fatal("recorded access with logging disabled")
	}
	d := t.TempDir()
	path := filepath.Join(d, "geoip.dat")
	if err := os.WriteFile(path, []byte{10, 10, 10, 2, 'I', 'R', 18, 4, 10, 2, 'U', 'S'}, 0600); err != nil {
		t.Fatal(err)
	}
	g := NewGeoIndex(d)
	if !g.Contains("geoip.dat", "ir") || g.Contains("geoip.dat", "us") {
		t.Fatal("matched embedded data instead of a country tag")
	}
	if err := os.WriteFile(path, []byte{10, 255}, 0600); err != nil {
		t.Fatal(err)
	}
	g.Invalidate()
	if g.Contains("geoip.dat", "ir") {
		t.Fatal("retained stale tags")
	}
}

func BenchmarkGeoCold(b *testing.B) {
	dir := os.Getenv("NOXRAY_TEST_GEO")
	if dir == "" {
		b.Skip("set NOXRAY_TEST_GEO to the directory containing both geo files")
	}
	b.ReportAllocs()
	for i := 0; i < b.N; i++ {
		g := NewGeoIndex(dir)
		if !g.Contains("geoip.dat", "ir") || !g.Contains("geosite.dat", "google") {
			b.Fatal("missing tags")
		}
		g.Contains("geosite.dat", "category-ads-all")
		g.Contains("geosite.dat", "category-ir")
	}
}

func BenchmarkAccess(b *testing.B) {
	hub := NewLogHub()
	msg := &xlog.AccessMessage{
		From:   "192.168.1.50:44123",
		To:     "tcp:93.184.216.34:443",
		Status: xlog.AccessAccepted,
		Detour: "tproxy-in -> proxy",
	}
	b.ReportAllocs()
	for i := 0; i < b.N; i++ {
		hub.Handle(msg)
	}
}
