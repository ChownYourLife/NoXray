package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"reflect"
	"runtime"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/proxy/tailscale"
)

// TestRenameImportedNodePreservesAllFields verifies that renaming an imported
// WireGuard node (and VLESS/Hysteria2 nodes with fields omitted in the patch)
// preserves preshared key, keepalive, MTU, reserved bytes, encryption, spiderX,
// ALPN, etc. byte-for-byte / value-for-value.
func TestRenameImportedNodePreservesAllFields(t *testing.T) {
	dir := t.TempDir()
	store, err := NewStore(dir)
	if err != nil {
		t.Fatal(err)
	}
	engine := NewEngine(store, dir, 12345, true)
	defer engine.Shutdown()
	handler := NewWebHandler(store, engine)

	wgLink := "wireguard://6G5V8x1k2m3n4p5q6r7s8t9u0v1w2x3y4z5A6B7C8E0=@10.20.30.40:51820?publickey=7H6W9y2l3n4o5q6r7s8t9u0v1w2x3y4z5A6B7C8D9F1=&presharedkey=9J8Y1a4n5p6q7s8t9u0v1w2x3y4z5A6B7C8D9F1G2H3=&address=10.66.0.2/32,fd42::2/128&reserved=11,22,33&mtu=1280&keepalive=25#Imported%20WG"
	wgImported, err := ParseLink(wgLink)
	if err != nil {
		t.Fatalf("parse wg link: %v", err)
	}
	wgImported.SubscriptionID = "sub-wg-1"
	wgImported.LatencyMs = 42

	vlessLink := "vless://11111111-2222-3333-4444-555555555555@edge.example.com:443?encryption=mlkem768x25519plus.native.0rtt.abc&flow=xtls-rprx-vision&security=reality&sni=www.google.com&fp=firefox&alpn=h2,http/1.1&pbk=3K2s8vQ6n7k7oQ8yG2lM4nR9tV1wX3zA5bC7dE9fG1k&sid=1a2b&spx=%2Fsecret&pqv=pq-verify-token&type=xhttp&mode=stream-up&path=%2Fapi&host=cdn.example.com&extra=%7B%22xPaddingBytes%22%3A%22100-200%22%7D&fm=%7B%22tcp%22%3A%5B%5D%7D#Imported%20VLESS"
	vlessImported, err := ParseLink(vlessLink)
	if err != nil {
		t.Fatalf("parse vless link: %v", err)
	}
	vlessImported.SubscriptionID = "sub-vl-1"
	vlessImported.LatencyMs = 88

	hy2Link := "hysteria2://authsecret@hy.example.com:8443?mport=20000-20100&hopinterval=45&obfs=salamander&obfs-password=salpw&upmbps=30&downmbps=150&sni=hy.example.com&alpn=h3&ech=ech-data&vcn=verify.example.com#Imported%20Hy2"
	hy2Imported, err := ParseLink(hy2Link)
	if err != nil {
		t.Fatalf("parse hy2 link: %v", err)
	}

	if _, err := store.Update(func(s *State) error {
		s.Nodes = []Node{wgImported, vlessImported, hy2Imported}
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	// Reload normalized versions as stored
	wgBefore, _ := store.FindNode(wgImported.ID)
	vlessBefore, _ := store.FindNode(vlessImported.ID)
	hy2Before, _ := store.FindNode(hy2Imported.ID)

	// 1. Rename-only patch on WireGuard (minimal payload + partial nested wireguard object)
	for _, payload := range []string{
		`{"id":"` + wgBefore.ID + `","name":"Renamed WG Minimal"}`,
		`{"id":"` + wgBefore.ID + `","proto":"wireguard","name":"Renamed WG Partial","wireguard":{"secretKey":"` + wgBefore.WireGuard.SecretKey + `","publicKey":"` + wgBefore.WireGuard.PublicKey + `"}}`,
	} {
		rec := httptest.NewRecorder()
		handler.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/api/nodes", strings.NewReader(payload)))
		if rec.Code != http.StatusOK {
			t.Fatalf("save wg failed (%d): %s", rec.Code, rec.Body.String())
		}
		got, ok := store.FindNode(wgBefore.ID)
		if !ok {
			t.Fatal("wg node disappeared")
		}
		want := wgBefore
		want.Name = got.Name
		if !reflect.DeepEqual(got, want) {
			t.Fatalf("WireGuard rename discarded fields!\ngot:  %+v\nwant: %+v", got, want)
		}
		if got.WireGuard.PreSharedKey != wgBefore.WireGuard.PreSharedKey ||
			got.WireGuard.KeepAlive != 25 ||
			got.WireGuard.MTU != 1280 ||
			got.WireGuard.Reserved != "11,22,33" ||
			got.WireGuard.Addresses != "10.66.0.2/32,fd42::2/128" {
			t.Fatalf("WireGuard settings altered: %+v", got.WireGuard)
		}
	}

	// 2. Rename-only + partial TLS/Transport edit on VLESS preserves encryption, xhttpMode, xhttpExtra, spiderX, pqv, alpn, finalmask
	vlessPayload := `{"id":"` + vlessBefore.ID + `","proto":"vless","name":"Renamed VLESS","transport":{"network":"xhttp","host":"cdn.example.com","path":"/api"},"tls":{"security":"reality","sni":"www.google.com","fingerprint":"firefox","realityPublicKey":"` + vlessBefore.TLS.RealityPublicKey + `","realityShortId":"1a2b"}}`
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/api/nodes", strings.NewReader(vlessPayload)))
	if rec.Code != http.StatusOK {
		t.Fatalf("save vless failed (%d): %s", rec.Code, rec.Body.String())
	}
	gotVL, _ := store.FindNode(vlessBefore.ID)
	wantVL := vlessBefore
	wantVL.Name = "Renamed VLESS"
	if !reflect.DeepEqual(gotVL, wantVL) {
		t.Fatalf("VLESS rename discarded fields!\ngot:  %+v\nwant: %+v", gotVL, wantVL)
	}

	// 3. Rename-only on Hysteria2 preserves hopInterval, alpn, ech, verifyPeerCertByName
	hy2Payload := `{"id":"` + hy2Before.ID + `","name":"Renamed Hy2"}`
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/api/nodes", strings.NewReader(hy2Payload)))
	if rec.Code != http.StatusOK {
		t.Fatalf("save hy2 failed (%d): %s", rec.Code, rec.Body.String())
	}
	gotHy, _ := store.FindNode(hy2Before.ID)
	wantHy := hy2Before
	wantHy.Name = "Renamed Hy2"
	if !reflect.DeepEqual(gotHy, wantHy) {
		t.Fatalf("Hysteria2 rename discarded fields!\ngot:  %+v\nwant: %+v", gotHy, wantHy)
	}
}

type mockFirewallRunner struct {
	mu          sync.Mutex
	calls       []string
	routes      map[string]bool // key: "-4" or "-6"
	rules       map[string]bool // key: "-4" or "-6"
	tableExists bool
	failOn      func(call string) error
}

func newMockFirewallRunner() *mockFirewallRunner {
	return &mockFirewallRunner{
		routes: map[string]bool{},
		rules:  map[string]bool{},
	}
}

func (m *mockFirewallRunner) Run(_ context.Context, stdin string, name string, args ...string) ([]byte, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	call := name + " " + strings.Join(args, " ")
	m.calls = append(m.calls, call)
	if m.failOn != nil {
		if err := m.failOn(call); err != nil {
			return []byte(err.Error()), err
		}
	}
	if name == "ip" && len(args) >= 3 {
		fam, obj, action := args[0], args[1], args[2]
		switch obj + ":" + action {
		case "route:show":
			if m.routes[fam] {
				return []byte("local default dev lo scope host\n"), nil
			}
			return nil, nil
		case "route:replace":
			m.routes[fam] = true
			return nil, nil
		case "route:del":
			delete(m.routes, fam)
			return nil, nil
		case "rule:show":
			if m.rules[fam] {
				return []byte("100:\tfrom all fwmark 0x1 lookup 100\n"), nil
			}
			return nil, nil
		case "rule:add":
			m.rules[fam] = true
			return nil, nil
		case "rule:del":
			delete(m.rules, fam)
			return nil, nil
		}
	}
	if name == "nft" {
		if len(args) == 2 && args[0] == "-f" && args[1] == "-" {
			if strings.Contains(stdin, "table inet noxray {") {
				m.tableExists = true
			} else if strings.Contains(stdin, "delete table inet noxray") {
				m.tableExists = false
			}
			return nil, nil
		}
		if len(args) == 4 && args[0] == "list" && args[1] == "table" && args[2] == "inet" && args[3] == "noxray" {
			if m.tableExists {
				return []byte("table inet noxray {\n}\n"), nil
			}
			return []byte("Error: No such file or directory"), errors.New("exit status 1")
		}
	}
	return nil, nil
}

func (m *mockFirewallRunner) WriteFile(_ string, _ []byte) error { return nil }

func TestTProxyPartialApplyRollback(t *testing.T) {
	t.Run("nft apply failure rolls back newly added IPv4 and IPv6 routes and rules", func(t *testing.T) {
		runner := newMockFirewallRunner()
		runner.failOn = func(call string) error {
			if call == "nft -f -" {
				return errors.New("nft syntax failure")
			}
			return nil
		}
		ops := firewallOps{runner: runner}
		err := ops.Apply(FirewallConfig{Mode: FirewallTProxy, EnableIPv6: true})
		if err == nil || !strings.Contains(err.Error(), "nft apply failed") {
			t.Fatalf("expected nft apply error, got %v", err)
		}
		if len(runner.routes) != 0 || len(runner.rules) != 0 {
			t.Fatalf("rollback left stale policy routing behind: routes=%v rules=%v", runner.routes, runner.rules)
		}
		if runner.tableExists {
			t.Fatal("table should not exist after failed nft apply")
		}
	})

	t.Run("IPv6 rule add failure rolls back IPv4 and IPv6 partial routing state", func(t *testing.T) {
		runner := newMockFirewallRunner()
		runner.failOn = func(call string) error {
			if strings.HasPrefix(call, "ip -6 rule add") {
				return errors.New("permission denied")
			}
			return nil
		}
		ops := firewallOps{runner: runner}
		err := ops.Apply(FirewallConfig{Mode: FirewallTProxy, EnableIPv6: true})
		if err == nil || !strings.Contains(err.Error(), "ip -6 rule add") {
			t.Fatalf("expected IPv6 rule add failure, got %v", err)
		}
		if len(runner.routes) != 0 || len(runner.rules) != 0 {
			t.Fatalf("partial IPv6 failure left routes/rules behind: routes=%v rules=%v", runner.routes, runner.rules)
		}
	})

	t.Run("rollback does not delete pre-existing IPv4 route/rule when only IPv6 add fails", func(t *testing.T) {
		runner := newMockFirewallRunner()
		runner.routes["-4"] = true
		runner.rules["-4"] = true
		runner.failOn = func(call string) error {
			if strings.HasPrefix(call, "ip -6 rule add") {
				return errors.New("v6 disabled")
			}
			return nil
		}
		ops := firewallOps{runner: runner}
		if err := ops.Apply(FirewallConfig{Mode: FirewallTProxy, EnableIPv6: true}); err == nil {
			t.Fatal("expected error")
		}
		if !runner.routes["-4"] || !runner.rules["-4"] {
			t.Fatalf("rollback wrongly deleted pre-existing IPv4 routing: routes=%v rules=%v", runner.routes, runner.rules)
		}
		if runner.routes["-6"] || runner.rules["-6"] {
			t.Fatalf("rollback failed to remove newly added IPv6 route: routes=%v rules=%v", runner.routes, runner.rules)
		}
	})
}

func TestFirewallStatusAccuracyAfterFullNftWipe(t *testing.T) {
	dir := t.TempDir()
	store, err := NewStore(dir)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := store.Update(func(s *State) error {
		*s = dnsTestState()
		s.Settings.KillSwitch = KillSwitchSettings{Enabled: true, KeepOnDisconnect: true}
		return nil
	}); err != nil {
		t.Fatal(err)
	}

	runner := newMockFirewallRunner()
	ops := firewallOps{runner: runner}
	e := NewEngine(store, dir, 12345, true)
	defer e.Shutdown()
	e.mu.Lock()
	e.applyFirewall = ops.Apply
	e.checkFirewall = ops.TablePresent
	e.mu.Unlock()

	if err := e.Connect("test"); err != nil {
		t.Fatalf("connect: %v", err)
	}
	st := e.Status()
	if !st.Connected || !st.TProxyActive || !st.KillSwitch || !st.NftTablePresent || st.Degraded || !st.Health.NftTableOK {
		t.Fatalf("expected healthy active firewall status, got %+v", st)
	}

	// Simulate an explicit full firewall flush (`nft flush ruleset` / `fw4 flush`).
	runner.mu.Lock()
	runner.tableExists = false
	runner.mu.Unlock()

	wiped := e.Status()
	if wiped.TProxyActive || wiped.KillSwitch || wiped.KillSwitchLockdown || wiped.NftTablePresent {
		t.Fatalf("status must not claim TPROXY/kill-switch active after nft table wipe: %+v", wiped)
	}
	if !wiped.Degraded || wiped.Health.NftTableStatus != "missing" || wiped.Health.NftTableOK {
		t.Fatalf("expected degraded + missing nft table after wipe: %+v", wiped)
	}

	// Reapply firewall restores accurate active state.
	if err := e.ReapplyFirewall(); err != nil {
		t.Fatalf("ReapplyFirewall: %v", err)
	}
	restored := e.Status()
	if !restored.TProxyActive || !restored.KillSwitch || !restored.NftTablePresent || restored.Degraded || restored.Health.NftTableStatus != "present" {
		t.Fatalf("expected restored firewall status after reapply, got %+v", restored)
	}
}

func TestTransactionalReloadRecoveryAndDegradedState(t *testing.T) {
	dir := t.TempDir()
	store, err := NewStore(dir)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := store.Update(func(s *State) error {
		*s = dnsTestState()
		return nil
	}); err != nil {
		t.Fatal(err)
	}

	e := NewEngine(store, dir, 12345, true)
	defer e.Shutdown()

	var starts atomic.Int32
	var failSecond atomic.Bool
	e.mu.Lock()
	e.startInstance = func(loaded *core.Config, st State) (*core.Instance, error) {
		n := starts.Add(1)
		if n == 2 && failSecond.Load() {
			return nil, errors.New("simulated reload start failure")
		}
		return defaultStartInstance(loaded, st)
	}
	e.mu.Unlock()

	if err := e.Connect("test"); err != nil {
		t.Fatalf("initial connect: %v", err)
	}
	if s := e.Status(); !s.Connected || s.Degraded {
		t.Fatalf("expected healthy connected state, got %+v", s)
	}

	// Trigger a reload whose new core start fails: engine must roll back to the
	// previous working instance instead of leaving the router disconnected, and
	// surface an explicit degraded state.
	failSecond.Store(true)
	err = e.connectTarget(Target{}, reloadConfig)
	if err == nil || !strings.Contains(err.Error(), "simulated reload start failure") {
		t.Fatalf("expected reload error, got %v", err)
	}
	after := e.Status()
	if !after.Connected {
		t.Fatalf("failed reload left engine disconnected instead of rolling back: %+v", after)
	}
	if !after.Degraded || !strings.Contains(after.DegradedReason, "rolled back") {
		t.Fatalf("expected explicit degraded state after rollback, got %+v", after)
	}
	if starts.Load() != 3 {
		t.Fatalf("expected 3 starts (initial, failed reload, rollback restore), got %d", starts.Load())
	}

	// Subsequent healthy reload clears the degraded state.
	failSecond.Store(false)
	if err := e.connectTarget(Target{}, reloadConfig); err != nil {
		t.Fatalf("second reload failed: %v", err)
	}
	recovered := e.Status()
	if !recovered.Connected || recovered.Degraded || recovered.DegradedReason != "" {
		t.Fatalf("expected clean non-degraded state after successful reload, got %+v", recovered)
	}
}

func TestWatchdogRecoveryWithExponentialBackoff(t *testing.T) {
	dir := t.TempDir()
	store, err := NewStore(dir)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := store.Update(func(s *State) error {
		*s = dnsTestState()
		return nil
	}); err != nil {
		t.Fatal(err)
	}

	e := NewEngine(store, dir, 12345, true)
	defer e.Shutdown()

	var probeFails atomic.Bool
	var startFailRemaining atomic.Int32
	var startCalls atomic.Int32

	e.mu.Lock()
	e.backoffBase = 25 * time.Millisecond
	e.backoffMax = 100 * time.Millisecond
	e.healthProbe = func(inst *core.Instance) error {
		if probeFails.Load() {
			return errors.New("simulated dead instance")
		}
		return defaultInstanceHealthProbe(inst)
	}
	e.startInstance = func(loaded *core.Config, st State) (*core.Instance, error) {
		startCalls.Add(1)
		if startFailRemaining.Add(-1) >= 0 {
			return nil, errors.New("temporary restart failure")
		}
		return defaultStartInstance(loaded, st)
	}
	e.mu.Unlock()

	// Verify exponential backoff curve directly.
	if d1, d2, d3, d4 := e.backoffDelay(1), e.backoffDelay(2), e.backoffDelay(3), e.backoffDelay(4); d1 != 25*time.Millisecond || d2 != 50*time.Millisecond || d3 != 100*time.Millisecond || d4 != 100*time.Millisecond {
		t.Fatalf("unexpected backoff progression: %v %v %v %v", d1, d2, d3, d4)
	}

	// Initial connect succeeds.
	if err := e.Connect("test"); err != nil {
		t.Fatalf("initial connect: %v", err)
	}

	// Simulate dead instance + 1 failed recovery attempt before succeeding.
	probeFails.Store(true)
	startFailRemaining.Store(1)

	// Tick 1: detects probe failure, attempts recovery #1 which fails -> degraded + backoff scheduled.
	e.watchdogTick()
	st1 := e.Status()
	if !st1.Degraded || st1.RestartCount != 1 {
		t.Fatalf("expected degraded with restartCount=1 after first failed recovery, got %+v", st1)
	}

	// Immediate Tick 2 before backoff elapses must NOT retry yet.
	callsBefore := startCalls.Load()
	e.watchdogTick()
	if startCalls.Load() != callsBefore {
		t.Fatalf("watchdog ignored backoff and retried immediately")
	}

	// Wait for backoff to expire, allow probe & start to succeed, then tick -> recovers cleanly.
	time.Sleep(35 * time.Millisecond)
	probeFails.Store(false)
	e.watchdogTick()

	st2 := e.Status()
	if !st2.Connected || st2.Degraded || st2.RestartCount != 0 {
		t.Fatalf("expected watchdog to recover cleanly and clear degraded state, got %+v", st2)
	}
}

func TestHeadscaleCustomMagicDNSSuffixAndHealthIndicators(t *testing.T) {
	st, dir := tailscaleState(t)
	// Configure a Headscale node with a custom MagicDNS suffix (not ts.net).
	st.Nodes[2].MagicDNSSuffix = "corp.internal"
	setSignIn(t, dir, "tail", "signed-in")

	cfg, _, err := buildTailscale(t, st, Target{Kind: "node", ID: "tail"}, dir)
	if err != nil {
		t.Fatal(err)
	}

	// DNS server for tailnet must use custom domain, not hardcoded ts.net.
	foundDNS := false
	for _, s := range cfg.DNS.Servers {
		if s.Tag == tagDNSTailnet {
			foundDNS = true
			if len(s.Domains) != 1 || s.Domains[0] != "domain:corp.internal" {
				t.Fatalf("expected custom Headscale MagicDNS domain:corp.internal, got %v", s.Domains)
			}
		}
	}
	if !foundDNS {
		t.Fatal("missing dns-tailnet server")
	}

	// Routing rule for tailnet must use custom domain, not hardcoded ts.net.
	foundRoute := false
	for _, r := range cfg.Routing.Rules {
		if r.OutboundTag == tagProxy && len(r.Domain) > 0 {
			for _, d := range r.Domain {
				if d == "domain:corp.internal" {
					foundRoute = true
				}
				if d == "domain:ts.net" {
					t.Fatalf("Headscale custom suffix must not hardcode domain:ts.net: %v", r.Domain)
				}
			}
		}
	}
	if !foundRoute {
		t.Fatal("missing routing rule for domain:corp.internal")
	}

	// Also test discovery from status.json when node.MagicDNSSuffix is left empty.
	st.Nodes[2].MagicDNSSuffix = ""
	richStatus := TailscaleDeviceStatus{
		State:          "signed-in",
		MagicDNSSuffix: "mesh.example.org",
		KeyExpiry:      time.Now().Add(48 * time.Hour).UTC().Format(time.RFC3339),
		SelfName:       "noxray-router",
		SelfIPs:        []string{"100.64.0.10"},
		Relay:          "fra",
		Peers: []TailscalePeerStatus{
			{ID: "p1", HostName: "exit-de", DNSName: "exit-de.mesh.example.org.", IPs: []string{"100.64.0.2"}, Online: true, ExitNodeOption: true, Direct: true, CurAddr: "203.0.113.5:41641"},
		},
	}
	b, _ := json.Marshal(richStatus)
	if err := os.WriteFile(filepath.Join(tailscaleFolder(dir, "tail"), tailscale.StatusFile), b, 0o600); err != nil {
		t.Fatal(err)
	}
	cfg2, _, err := buildTailscale(t, st, Target{Kind: "node", ID: "tail"}, dir)
	if err != nil {
		t.Fatal(err)
	}
	for _, s := range cfg2.DNS.Servers {
		if s.Tag == tagDNSTailnet && (len(s.Domains) != 1 || s.Domains[0] != "domain:mesh.example.org") {
			t.Fatalf("expected discovered MagicDNS suffix domain:mesh.example.org, got %v", s.Domains)
		}
	}

	// Verify router health probes: memory pressure, flow offloading, DNS rebind, Tailscale key expiry.
	storeDir := t.TempDir()
	store, err := NewStore(storeDir)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := store.Update(func(s *State) error {
		s.Nodes = []Node{{ID: "tail", Name: "Headscale", Proto: "tailscale", ControlURL: "https://hs.example.com"}}
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	tsBase := filepath.Join(storeDir, "tailscale")
	if err := os.MkdirAll(tailscaleFolder(tsBase, "tail"), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(tailscaleFolder(tsBase, "tail"), tailscale.StatusFile), b, 0o600); err != nil {
		t.Fatal(err)
	}

	eng := NewEngine(store, storeDir, 12345, true)
	defer eng.Shutdown()
	eng.mu.Lock()
	eng.healthProbes = systemHealthProbes{
		readFile: func(path string) ([]byte, error) {
			if path == "/proc/meminfo" {
				return []byte("MemTotal:       262144 kB\nMemAvailable:    20480 kB\n"), nil
			}
			return nil, os.ErrNotExist
		},
		runCmd: func(_ context.Context, name string, args ...string) ([]byte, error) {
			argLine := strings.Join(args, " ")
			switch {
			case name == "uci" && strings.Contains(argLine, "flow_offloading_hw"):
				return []byte("0\n"), nil
			case name == "uci" && strings.Contains(argLine, "flow_offloading"):
				return []byte("1\n"), nil
			case name == "uci" && strings.Contains(argLine, "rebind_protection"):
				return []byte("1\n"), nil
			case name == "uci" && strings.Contains(argLine, "rebind_domain"):
				return []byte("ts.net\n"), nil // does NOT cover mesh.example.org!
			}
			return nil, errors.New("not found")
		},
		getenv:      func(string) string { return "" },
		now:         time.Now,
		memStats:    func(ms *runtime.MemStats) { ms.Alloc = 10 << 20; ms.Sys = 40 << 20 },
		isLinuxHost: true,
	}
	eng.mu.Unlock()

	snap := eng.Status()
	if snap.Health.Memory.Pressure != "critical" {
		t.Fatalf("expected critical memory pressure, got %+v", snap.Health.Memory)
	}
	if !snap.Health.FlowOffloading {
		t.Fatalf("expected flow offloading conflict detected, got %+v", snap.Health)
	}
	if snap.Health.DNSRebind != "warn" || !strings.Contains(snap.Health.DNSRebindNote, "mesh.example.org") {
		t.Fatalf("expected DNS rebind warning for mesh.example.org, got %+v", snap.Health)
	}
	if snap.Health.TailscaleKey != "expiring" {
		t.Fatalf("expected Tailscale key expiring warning, got %+v", snap.Health)
	}
	if len(snap.Tailscale["tail"].Peers) != 1 || !snap.Tailscale["tail"].Peers[0].Direct {
		t.Fatalf("expected peer info in status snapshot, got %+v", snap.Tailscale["tail"])
	}

	// Verify Tailscale exit-node selection & logout/reset endpoints.
	handler := NewWebHandler(store, eng)

	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/api/nodes/tail/tailscale/exit-node", bytes.NewReader([]byte(`{"exitNode":"100.64.0.2"}`))))
	if rec.Code != http.StatusOK {
		t.Fatalf("exit-node endpoint failed: %d %s", rec.Code, rec.Body.String())
	}
	nAfter, _ := store.FindNode("tail")
	if nAfter.Address != "100.64.0.2" {
		t.Fatalf("expected exit node updated to 100.64.0.2, got %q", nAfter.Address)
	}

	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/api/nodes/tail/tailscale/logout", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("tailscale logout endpoint failed: %d %s", rec.Code, rec.Body.String())
	}
	if _, err := os.Stat(tailscaleFolder(tsBase, "tail")); !os.IsNotExist(err) {
		t.Fatalf("expected tailscale folder removed after logout/reset")
	}
	if eng.Status().Tailscale["tail"].State != "" {
		t.Fatalf("expected cleared tailscale status after logout/reset, got %+v", eng.Status().Tailscale["tail"])
	}
}
