package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"net/http/httptest"
	"strings"
	"testing"

	xnet "github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/common/session"
	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/features/routing"
	routed "github.com/xtls/xray-core/features/routing/session"
)

func directState() State {
	st := dnsTestState()
	st.Settings.KillSwitch = KillSwitchSettings{Enabled: true, KeepOnDisconnect: true}
	st.Settings.Inbound.Sniffing = true
	st.Settings.Inbound.MixedEnabled = true
	st.Routing.BypassIran = true
	st.Routing.Rules = []RoutingRule{
		{Enabled: true, Domains: []string{"forbidden.example.org"}, IPs: []string{"203.0.113.42"}, Outbound: RuleOutbound{Kind: "chain", ID: "missing"}},
		{Enabled: true, Domains: []string{"example.org", "regexp:.*\\.ir$"}, IPs: []string{"203.0.113.0/24", "192.168.70.1", "fd00:1::/64"}, Outbound: RuleOutbound{Kind: "direct"}},
		{Enabled: true, Ports: "443", SourceIPs: []string{"192.168.32.3"}, Network: "tcp", Outbound: RuleOutbound{Kind: "direct"}},
		{Enabled: false, Domains: []string{"example.com"}, Outbound: RuleOutbound{Kind: "direct"}},
	}
	return st
}

func TestDirectPolicy(t *testing.T) {
	st := directState()
	st.Settings.ConfigTemplate = "invalid"
	raw, _, err := buildDirectConfig(st, BuildOptions{TProxyPortV4: 12345, TProxyPortV6: 12346, EnableIPv6: true})
	if err != nil {
		t.Fatal(err)
	}
	var cfg struct {
		Outbounds []struct {
			Tag      string
			Settings struct {
				Rules []struct {
					Action string
					RCode  int
					Domain []string
					QType  string
				}
			}
		}
		Routing  struct{ DomainStrategy string }
		Inbounds []struct{ Tag string }
	}
	if err := json.Unmarshal(raw, &cfg); err != nil {
		t.Fatal(err)
	}
	if len(cfg.Inbounds) != 2 || cfg.Inbounds[0].Tag != tagTProxyIn || cfg.Inbounds[1].Tag != tagTProxyIn6 || len(cfg.Outbounds) != 3 || cfg.Outbounds[0].Tag != tagBlock || strings.Contains(string(raw), "relay.example") || cfg.Routing.DomainStrategy != "AsIs" {
		t.Fatal("unsafe idle config")
	}
	rules := cfg.Outbounds[2].Settings.Rules
	if len(rules) != 3 || rules[0].RCode != 5 || rules[0].Domain[0] != "domain:forbidden.example.org" || rules[1].Action != "hijack" || rules[1].QType != "1,28" || len(rules[1].Domain) != 2 || rules[2].RCode != 5 || len(rules[2].Domain) != 0 {
		t.Fatalf("idle DNS policy: %+v", rules)
	}
	raw, _, err = buildDirectConfig(st, BuildOptions{SkipTProxyIn: true})
	if err != nil {
		t.Fatal(err)
	}
	loaded, err := core.LoadConfig("json", bytes.NewReader(raw))
	if err != nil {
		t.Fatal(err)
	}
	inst, err := core.New(loaded)
	if err != nil {
		t.Fatal(err)
	}
	defer inst.Close()
	router := inst.GetFeature(routing.RouterType()).(routing.Router)
	for _, tc := range []struct {
		domain, ip string
		port       xnet.Port
		src, want  string
	}{
		{"", "203.0.113.42", 443, "192.168.32.3", tagBlock},
		{"", "203.0.113.38", 80, "192.168.32.4", tagDirect},
		{"forbidden.example.org", "203.0.113.38", 443, "192.168.32.4", tagBlock},
		{"ok.example.org", "198.51.100.1", 443, "192.168.32.4", tagDirect},
		{"site.ir", "198.51.100.1", 443, "192.168.32.4", tagDirect},
		{"example.com", "198.51.100.1", 443, "192.168.32.4", tagBlock},
		{"", "198.51.100.1", 443, "192.168.32.3", tagDirect},
		{"", "198.51.100.1", 80, "192.168.32.3", tagBlock},
		{"", "192.168.70.1", 80, "192.168.32.4", tagDirect},
		{"", "192.168.70.2", 80, "192.168.32.4", tagBlock},
	} {
		ob := &session.Outbound{Target: xnet.TCPDestination(xnet.ParseAddress(tc.ip), tc.port)}
		if tc.domain != "" {
			ob.RouteTarget = xnet.TCPDestination(xnet.DomainAddress(tc.domain), tc.port)
		}
		route, err := router.PickRoute(&routed.Context{Inbound: &session.Inbound{Tag: tagTProxyIn, Source: xnet.TCPDestination(xnet.ParseAddress(tc.src), 24567)}, Outbound: ob})
		if err != nil || route.GetOutboundTag() != tc.want {
			t.Errorf("%+v: wrong route %v (%v)", tc, route, err)
		}
	}
	fw := RenderNftRules(FirewallConfig{KillSwitch: true, EnableIPv6: true, Mode: FirewallTProxy, PrivateDirect: privateDirect(st)})
	for _, want := range []string{"ip daddr 192.168.70.1/32 fib", "ip6 daddr fd00:1::/64 fib", "ip daddr 192.168.70.1/32 meta mark set"} {
		if !strings.Contains(fw, want) {
			t.Fatal(want)
		}
	}
}

func TestDirectDisconnectLifecycle(t *testing.T) {
	dir := t.TempDir()
	store, err := NewStore(dir)
	if err != nil {
		t.Fatal(err)
	}
	change := func(fn func(*State)) {
		t.Helper()
		if _, err := store.Update(func(st *State) error { fn(st); return nil }); err != nil {
			t.Fatal(err)
		}
	}
	change(func(s *State) { *s = directState(); s.Settings.Inbound.MixedEnabled = false })
	e := NewEngine(store, dir, 12345, true)
	defer e.Shutdown()
	var modes []FirewallMode
	e.applyFirewall = func(cfg FirewallConfig) error { modes = append(modes, cfg.Mode); return nil }
	if err := e.applyIdle(true); err != nil || !e.Status().KillSwitchLockdown || e.Status().DirectRulesActive {
		t.Fatal("boot must wait for auto-connect before permitting direct DNS")
	}
	if err := e.connectTarget(store.Snapshot().Target, bootConnect); err != nil {
		t.Fatal(err)
	}
	change(func(s *State) { s.Settings.AutoConnect = false })
	if err := e.connectTarget(store.Snapshot().Target, reloadConfig); err != nil || store.Snapshot().Settings.AutoConnect {
		t.Fatal("reload changed boot preference")
	}
	if err := e.Connect("test"); err != nil {
		t.Fatal(err)
	}
	if e.Status().DirectRulesActive || !e.Status().Connected {
		t.Fatal("did not reconnect")
	}
	if err := e.Disconnect(); err != nil {
		t.Fatal(err)
	}
	if s := e.Status(); s.Connected || !s.DirectRulesActive || !s.KillSwitchLockdown || !s.TProxyActive || store.Snapshot().Settings.AutoConnect {
		t.Fatalf("incorrect disconnect: %+v", s)
	}
	if _, err := e.RunLeakTest(context.Background()); !errors.Is(err, errProxyRequired) {
		t.Fatal("probe available offline")
	}
	if _, err := e.updateClient(false); !errors.Is(err, errProxyRequired) {
		t.Fatal("updates available offline")
	}
	w := httptest.NewRecorder()
	NewWebHandler(store, e).ServeHTTP(w, httptest.NewRequest("POST", "/api/rules", strings.NewReader(`{"rules":[]}`)))
	if w.Code != 200 {
		t.Fatal(w.Code)
	}
	if s := e.Status(); s.DirectRulesActive || !s.KillSwitchLockdown || e.instance != nil {
		t.Fatal("retained stale exception")
	}
	for _, mode := range modes {
		if mode == FirewallOff {
			t.Fatal("firewall opened during transition")
		}
	}
	change(func(s *State) {
		*s = directState()
		s.Settings.AutoConnect = false
		s.Routing.Rules[1].Ports = "invalid"
	})
	if err := e.ApplyIdleFirewall(); err == nil || !e.Status().KillSwitchLockdown || e.instance != nil {
		t.Fatal("invalid exceptions must fail closed")
	}
	change(func(s *State) { s.Settings.KillSwitch.KeepOnDisconnect = false })
	if err := e.ApplyIdleFirewall(); err != nil || e.Status().KillSwitchLockdown || e.Status().TProxyActive {
		t.Fatal("failed to remove lockdown")
	}
}
