package main

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/xtls/xray-core/core"
)

// Each proxy accepts only the expected next hop. The origin is a local HTTP
// server so this verifies the whole path without reaching any real server.
func localHop(t *testing.T, id, next string, calls chan<- string) Node {
	t.Helper()
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != "CONNECT" || r.Host != next {
			http.Error(w, "wrong hop", 403)
			return
		}
		dest, err := net.DialTimeout("tcp", next, time.Second)
		if err != nil {
			http.Error(w, "unavailable", 502)
			return
		}
		defer dest.Close()
		src, rw, err := w.(http.Hijacker).Hijack()
		if err != nil {
			return
		}
		defer src.Close()
		calls <- id
		fmt.Fprint(src, "HTTP/1.1 200 Connection Established\r\n\r\n")
		go func() { io.Copy(dest, rw); dest.Close() }()
		io.Copy(src, dest)
	}))
	t.Cleanup(srv.Close)
	host, p, _ := net.SplitHostPort(srv.Listener.Addr().String())
	port, _ := strconv.Atoi(p)
	return Node{ID: id, Proto: "http", Address: host, Port: port, Transport: TransportSettings{Network: "tcp"}}
}

func TestFullChainLatency(t *testing.T) {
	calls := make(chan string, 10)
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { calls <- "origin"; w.WriteHeader(204) }))
	defer srv.Close()
	exit := localHop(t, "exit", srv.Listener.Addr().String(), calls)
	entry := localHop(t, "entry", net.JoinHostPort(exit.Address, strconv.Itoa(exit.Port)), calls)
	st := defaultState()
	st.Nodes = []Node{entry, exit}
	st.Chains = []ProxyChain{{ID: "both", Hops: []string{"entry", "exit"}}}
	st.Settings.Inbound.MixedEnabled = true
	st.Settings.ConfigTemplate = "invalid"
	st.Routing.Mode = "direct"
	cfg, err := BuildChainTestConfig(st, "both")
	if err != nil {
		t.Fatal(err)
	}
	if bytes.Contains(cfg, []byte("inbounds")) || !bytes.Contains(cfg, []byte(`"dialerProxy":"proxy-hop1"`)) {
		t.Fatal("incorrect chain wiring")
	}
	input, _ := json.Marshal(probeRequest{Config: cfg, URL: srv.URL, Timeout: 3})
	if ms := runProbe(bytes.NewReader(input)); ms <= 0 {
		t.Fatalf("chain failed at %d hops", len(calls))
	}
	for _, want := range []string{"entry", "exit", "origin"} {
		select {
		case got := <-calls:
			if got != want {
				t.Fatalf("got %s want %s", got, want)
			}
		default:
			t.Fatal("skipped", want)
		}
	}
}

func TestChainProbeGroups(t *testing.T) {
	st := dnsTestState()
	second := st.Nodes[0]
	second.ID = "two"
	st.Nodes = append(st.Nodes, second)
	for _, strategy := range []string{"random", "roundRobin", "leastLoad", "leastPing"} {
		st.Chains = []ProxyChain{{ID: "group", Strategy: strategy, Hops: []string{"test", "two"}}, {ID: "path", Hops: []string{"group", "two"}}}
		for _, id := range []string{"group", "path"} {
			cfg, err := BuildChainTestConfig(st, id)
			if err != nil {
				t.Fatal(err)
			}
			if !bytes.Contains(cfg, []byte("balancerTag")) || (id == "path" && !bytes.Contains(cfg, []byte("lo-proxy-hop1"))) {
				t.Fatal("missing balancer route")
			}
			loaded, err := core.LoadConfig("json", bytes.NewReader(cfg))
			if err != nil {
				t.Fatal(err)
			}
			inst, err := core.New(loaded)
			if err != nil {
				t.Fatal(err)
			}
			inst.Close()
		}
	}
	st.Chains[1].Hops = []string{"not-a-server", "two"}
	if _, err := BuildChainTestConfig(st, "path"); err == nil {
		t.Fatal("a missing hop must never reduce the path")
	}
}

func TestChainProbeCancellation(t *testing.T) {
	dir := t.TempDir()
	store, err := NewStore(dir)
	if err != nil {
		t.Fatal(err)
	}
	_, err = store.Update(func(st *State) error {
		*st = dnsTestState()
		st.Chains = []ProxyChain{{ID: "path", Hops: []string{"test"}, LatencyMs: 73}}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	e := NewEngine(store, dir, 12345, true)
	defer e.Shutdown()
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	if _, err := e.TestChains(ctx, ""); err == nil || store.Snapshot().Chains[0].LatencyMs != 73 {
		t.Fatal("cancelled result saved")
	}
	w := httptest.NewRecorder()
	NewWebHandler(store, e).ServeHTTP(w, httptest.NewRequest("POST", "/api/chains/nonexistent/test", nil))
	if w.Code != 400 {
		t.Fatalf("missing chain gave %d", w.Code)
	}
}

func TestRealityPreconnect(t *testing.T) {
	reality := `{"tag":"proxy","protocol":"vless","settings":{"vnext":[{"address":"v.example","port":443,"users":[{"id":"u"}]}]},"streamSettings":{"network":"raw","security":"reality"}}`
	node := func(id, network, security string) Node {
		return Node{ID: id, Proto: "vless", Address: "v.example", Port: 443, UUID: "11111111-2222-3333-4444-555555555555",
			Transport: TransportSettings{Network: network}, TLS: TLSSettings{Security: security, RealityPublicKey: "K"}}
	}
	st := dnsTestState()
	st.Nodes = []Node{node("tcp", "tcp", "reality"), node("tcp2", "tcp", "reality"), node("xhttp", "xhttp", "reality"),
		node("tls", "tcp", "tls"), {ID: "panel", Proto: "custom", CustomJSON: reality}}
	st.Chains = []ProxyChain{{ID: "group", Hops: []string{"tcp", "tcp2"}, Strategy: "leastPing"}}
	count := func(raw []byte, err error) int {
		t.Helper()
		if err != nil {
			t.Fatal(err)
		}
		return bytes.Count(raw, []byte(`"testpre":8`))
	}
	for target, want := range map[Target]int{
		{Kind: "node", ID: "tcp"}: 1, {Kind: "node", ID: "panel"}: 1, {Kind: "node", ID: "xhttp"}: 0,
		{Kind: "node", ID: "tls"}: 0, {Kind: "chain", ID: "group"}: 0,
	} {
		raw, _, err := BuildMainConfig(st, target, BuildOptions{})
		if got := count(raw, err); got != want {
			t.Errorf("%s: %d outbounds pre-connect, want %d", target.ID, got, want)
		}
	}
	if got := count(BuildTestConfig(st.Nodes[0], st.Settings.DNS)); got != 0 {
		t.Error("delay test pre-connects")
	}
}

func TestShadowsocksFastOpen(t *testing.T) {
	ss := func(id string) Node {
		return Node{ID: id, Proto: "shadowsocks", Address: "s.example", Port: 8388, Method: "aes-256-gcm", Password: "p"}
	}
	custom := func(id, sockopt string) Node {
		return Node{ID: id, Proto: "custom", CustomJSON: `{"outbounds":[{"tag":"proxy","protocol":"shadowsocks",` +
			`"settings":{"servers":[{"address":"s.example","port":8388,"method":"aes-256-gcm","password":"p"}]},` +
			`"streamSettings":{"sockopt":{` + sockopt + `}}},{"tag":"fragment","protocol":"freedom"}]}`}
	}
	st := dnsTestState()
	st.Nodes = []Node{ss("entry"), ss("exit"), custom("off", `"tcpFastOpen":false`), custom("fragment", `"dialerProxy":"fragment"`),
		{ID: "trojan", Proto: "trojan", Address: "t.example", Port: 443, Password: "p"}}
	hops := []string{"entry", "exit"}
	st.Chains = []ProxyChain{{ID: "chain", Hops: hops}, {ID: "group", Hops: hops, Strategy: "leastPing"}}
	values := func(raw []byte, err error) string {
		t.Helper()
		if err != nil {
			t.Fatal(err)
		}
		var config struct {
			Outbounds []struct {
				Tag            string
				StreamSettings struct{ Sockopt struct{ TCPFastOpen any } }
			}
		}
		if err := json.Unmarshal(raw, &config); err != nil {
			t.Fatal(err)
		}
		got := map[string]any{}
		for _, ob := range config.Outbounds {
			if strings.HasPrefix(ob.Tag, tagProxy) {
				got[ob.Tag] = ob.StreamSettings.Sockopt.TCPFastOpen
			}
		}
		return fmt.Sprint(got)
	}
	build := func(target Target) string {
		raw, _, err := BuildMainConfig(st, target, BuildOptions{})
		return values(raw, err)
	}
	if got := build(Target{Kind: "node", ID: "entry"}); got != "map[proxy:<nil>]" {
		t.Error("off by default: tcpFastOpen is ", got)
	}
	if err := json.Unmarshal([]byte(`{"shadowsocksFastOpen":true}`), &st.Settings); err != nil {
		t.Fatal(err)
	}
	for target, want := range map[Target]string{
		{Kind: "node", ID: "entry"}:    "map[proxy:true]",
		{Kind: "node", ID: "off"}:      "map[proxy:false]",
		{Kind: "node", ID: "fragment"}: "map[proxy:<nil> proxy~fragment:<nil>]",
		{Kind: "node", ID: "trojan"}:   "map[proxy:<nil>]",
		{Kind: "chain", ID: "chain"}:   "map[proxy:<nil> proxy-hop1:true]",
		{Kind: "chain", ID: "group"}:   "map[proxy.m0:true proxy.m1:true]",
	} {
		if got := build(target); got != want {
			t.Errorf("%s: tcpFastOpen is %s, want %s", target.ID, got, want)
		}
	}
	if got := values(BuildTestConfig(st.Nodes[0], st.Settings.DNS)); got != "map[proxy:<nil>]" {
		t.Error("delay test: tcpFastOpen is ", got)
	}
}
