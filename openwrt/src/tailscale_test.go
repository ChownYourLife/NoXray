package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/xtls/xray-core/proxy/tailscale"
)

func tailscaleState(t *testing.T) (State, string) {
	t.Helper()
	st := defaultState()
	plain := func(id string) Node {
		return Node{ID: id, Name: id, Proto: "socks", Address: "192.0.2.1", Port: 1080}
	}
	st.Nodes = []Node{plain("one"), plain("two"), {ID: "tail", Name: "tail", Proto: "tailscale", Address: "exit", ControlURL: "https://hs.example.com:9919"}}
	st.Routing.BypassIran, st.Routing.BlockAds = false, false
	return st, t.TempDir()
}

func setSignIn(t *testing.T, dir, id, state string) {
	t.Helper()
	folder := tailscaleFolder(dir, id)
	if err := os.MkdirAll(folder, 0o700); err != nil {
		t.Fatal(err)
	}
	b, _ := json.Marshal(tailscale.Status{State: state, URL: "https://hs.example.com/register/x"})
	if err := os.WriteFile(filepath.Join(folder, tailscale.StatusFile), b, 0o600); err != nil {
		t.Fatal(err)
	}
}

type builtConfig struct {
	DNS struct {
		Servers []struct {
			Address, Tag string
			Domains      []string
		}
	}
	Outbounds []struct {
		Tag, Protocol  string
		Settings       map[string]any
		StreamSettings struct {
			Sockopt struct {
				DialerProxy string
				Mark        int
			}
		}
	}
	Routing struct {
		Rules []struct {
			IP, Domain, InboundTag []string
			OutboundTag            string
		}
	}
}

func buildTailscale(t *testing.T, st State, target Target, dir string) (builtConfig, []string, error) {
	t.Helper()
	raw, warnings, err := BuildMainConfig(st, target, BuildOptions{SkipTProxyIn: true, TailscaleDir: dir})
	var cfg builtConfig
	if err == nil {
		if err := ValidateConfig(raw); err != nil {
			t.Fatal(err)
		}
		if err := json.Unmarshal(raw, &cfg); err != nil {
			t.Fatal(err)
		}
	}
	return cfg, warnings, err
}

// via is the outbound that the Tailscale device's own connections take, and tag is the device's.
func (c builtConfig) device(t *testing.T) (tag, via string) {
	t.Helper()
	for _, o := range c.Outbounds {
		if o.Protocol == "tailscale" {
			if tag != "" {
				t.Fatal("the device runs twice")
			}
			tag, via = o.Tag, o.StreamSettings.Sockopt.DialerProxy
		}
	}
	return tag, via
}

func TestTailscaleConfig(t *testing.T) {
	st, dir := tailscaleState(t)
	tail, one := Target{Kind: "node", ID: "tail"}, Target{Kind: "node", ID: "one"}

	if _, _, err := buildTailscale(t, st, tail, dir); err == nil || !strings.Contains(err.Error(), "sign in") {
		t.Fatalf("a device that isn't signed in must not carry traffic: %v", err)
	}
	if cfg, _, err := buildTailscale(t, st, one, dir); err != nil {
		t.Fatal(err)
	} else if tag, _ := cfg.device(t); tag != "" {
		t.Fatal("a device that isn't signed in must not run beside another server")
	}

	setSignIn(t, dir, "tail", "signed-in")
	for _, c := range []struct {
		target Target
		tag    string
	}{{tail, tagProxy}, {one, tagTailnet}} {
		cfg, _, err := buildTailscale(t, st, c.target, dir)
		if err != nil {
			t.Fatal(err)
		}
		// Unmarked connections would come back into the proxy: they take the marked direct outbound.
		if tag, via := cfg.device(t); tag != c.tag || via != tagDirect {
			t.Fatalf("got %s via %s", tag, via)
		}
		for _, o := range cfg.Outbounds {
			if o.Tag == tagDirect && o.StreamSettings.Sockopt.Mark != XrayMark {
				t.Fatal("the direct outbound lost its mark")
			}
		}
		// The control server's name must not be looked up through the device it signs in.
		if s := cfg.DNS.Servers[0]; s.Tag != tagDNSDirect || !strings.Contains(strings.Join(s.Domains, " "), "full:hs.example.com") {
			t.Fatalf("control server isn't looked up directly: %+v", s)
		}
		if s := cfg.DNS.Servers[1]; s.Address != magicDNS || s.Tag != tagDNSTailnet {
			t.Fatalf("no MagicDNS: %+v", s)
		}
		tailnet, lan := -1, -1
		for i, r := range cfg.Routing.Rules {
			if len(r.IP) == 1 && r.IP[0] == tailnetCIDR && r.OutboundTag == c.tag {
				tailnet = i
			}
			if len(r.IP) > 1 && r.OutboundTag == tagDirect {
				lan = i
			}
		}
		if tailnet < 0 || lan < tailnet {
			t.Fatalf("the tailnet rule (%d) has to come before Bypass LAN (%d)", tailnet, lan)
		}
	}

	st.Routing.Mode = "direct"
	if cfg, _, err := buildTailscale(t, st, one, dir); err != nil {
		t.Fatal(err)
	} else if tag, _ := cfg.device(t); tag != "" {
		t.Fatal("Direct mode must not start the device")
	}
}

func TestTailscaleChains(t *testing.T) {
	st, dir := tailscaleState(t)
	setSignIn(t, dir, "tail", "signed-in")
	chain := Target{Kind: "chain", ID: "c"}
	build := func(target Target, strategy string, hops ...string) (builtConfig, error) {
		st.Chains = []ProxyChain{{ID: "c", Name: "c", Strategy: strategy, Hops: hops}}
		cfg, _, err := buildTailscale(t, st, target, dir)
		return cfg, err
	}
	cfg, err := build(chain, "", "one", "tail")
	if err != nil {
		t.Fatal(err)
	}
	if tag, via := cfg.device(t); tag != tagProxy || via != tagProxy+"-hop1" {
		t.Fatalf("got %s via %s", tag, via)
	}
	// With another server selected the device still doesn't go around its chain.
	if cfg, err = build(Target{Kind: "node", ID: "two"}, "", "one", "tail"); err != nil {
		t.Fatal(err)
	}
	if tag, via := cfg.device(t); tag != tagTailnet || via != tagTailnet+"-hop1" {
		t.Fatalf("got %s via %s", tag, via)
	}
	if _, err := build(chain, "", "tail", "one"); err == nil {
		t.Fatal("Tailscale can't be in the middle of a chain")
	}
	if _, err := build(chain, "leastPing", "one", "tail"); err == nil {
		t.Fatal("Tailscale can't be in a group")
	}

	st.Routing.Rules = []RoutingRule{{ID: "r", Name: "r", Enabled: true, Domains: []string{"domain:example.org"}, Outbound: RuleOutbound{Kind: "node", ID: "tail"}}}
	if cfg, err = build(chain, "", "one", "tail"); err != nil {
		t.Fatal(err)
	}
	cfg.device(t) // once
}

func TestTailnetFirewall(t *testing.T) {
	for _, tailnet := range []bool{false, true} {
		rules := RenderNftRules(FirewallConfig{Mode: FirewallTProxy, Tailnet: tailnet})
		if strings.Contains(rules, tailnetCIDR) == tailnet {
			t.Fatalf("tailnet=%v: 100.64.0.0/10 has to bypass the proxy only without a device", tailnet)
		}
	}
	if len(bypassV4CIDRs) != 9 {
		t.Fatal("the shared list changed")
	}
}

func TestTailscaleIdentities(t *testing.T) {
	dir := t.TempDir()
	store, err := NewStore(dir)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := store.Update(func(s *State) error {
		s.Nodes = []Node{{ID: "tail", Proto: "tailscale"}, {ID: "half", Proto: "tailscale"}, {ID: "../../x", Proto: "tailscale"}}
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	base := filepath.Join(dir, "tailscale")
	setSignIn(t, base, "tail", "signed-in")
	setSignIn(t, base, "half", "sign-in")
	setSignIn(t, base, "gone", "signed-in")
	if f := tailscaleFolder(base, "../../x"); filepath.Dir(f) != base {
		t.Fatalf("an ID leads out of the folder: %s", f)
	}
	e := NewEngine(store, dir, 12345, true)
	defer e.Shutdown()
	status := e.Status().Tailscale
	if status["tail"].State != "signed-in" || status["half"].State != "" {
		t.Fatalf("got %+v", status)
	}
	if _, err := os.Stat(tailscaleFolder(base, "gone")); !os.IsNotExist(err) {
		t.Fatal("a deleted server's identity is still there")
	}
	if _, err := e.TestSingle(t.Context(), "tail"); err != errNoDelayTest {
		t.Fatalf("got %v", err)
	}
}
