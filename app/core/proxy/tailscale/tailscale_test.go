package tailscale_test

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http/httptest"
	"net/netip"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	mdns "github.com/miekg/dns"
	xnet "github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/features/stats"
	"github.com/xtls/xray-core/infra/conf/serial"
	_ "github.com/xtls/xray-core/main/distro/all"
	"github.com/xtls/xray-core/proxy/tailscale"
	"tailscale.com/ipn"
	"tailscale.com/net/netns"
	"tailscale.com/tailcfg"
	"tailscale.com/tsnet"
	"tailscale.com/tstest/integration"
	"tailscale.com/tstest/integration/testcontrol"
	"tailscale.com/types/logger"
)

func echo(c net.Conn) {
	defer c.Close()
	io.Copy(c, c)
}

// A local control server, a peer, and Xray with the outbound: signs in through the link, reaches the
// peer by name and address over TCP and UDP, and reaches the internet only with an exit node.
func TestOutbound(t *testing.T) {
	netns.SetEnabled(false)
	defer netns.SetEnabled(true)
	control := &testcontrol.Server{
		DERPMap:        integration.RunDERPAndSTUN(t, logger.Discard, "127.0.0.1"),
		DNSConfig:      &tailcfg.DNSConfig{Proxied: true},
		MagicDNSDomain: "tail-scale.ts.net",
		AllOnline:      true,
		Logf:           logger.Discard,
	}
	control.HTTPTestServer = httptest.NewServer(control)
	defer control.HTTPTestServer.Close()
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
	defer cancel()

	peer := &tsnet.Server{Dir: t.TempDir(), Hostname: "peer", ControlURL: control.BaseURL(), UserLogf: logger.Discard}
	defer peer.Close()
	status, err := peer.Up(ctx)
	if err != nil {
		t.Fatal(err)
	}
	peerIP := status.TailscaleIPs[0]
	ln, err := peer.Listen("tcp", ":7")
	if err != nil {
		t.Fatal(err)
	}
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go echo(c)
		}
	}()
	pc, err := peer.ListenPacket("udp", netip.AddrPortFrom(peerIP, 7).String())
	if err != nil {
		t.Fatal(err)
	}
	go func() {
		b := make([]byte, 1500)
		for {
			n, from, err := pc.ReadFrom(b)
			if err != nil {
				return
			}
			pc.WriteTo(b[:n], from)
		}
	}()
	// Answers for the whole internet when the peer is an exit node.
	peer.RegisterFallbackTCPHandler(func(_, dst netip.AddrPort) (func(net.Conn), bool) {
		return echo, dst.Addr() == netip.MustParseAddr("203.0.113.9")
	})

	control.RequireAuth = true // from here on: a browser sign-in
	state := t.TempDir()
	authKey := ""
	start := func(exitNode string) *core.Instance {
		settings, _ := json.Marshal(map[string]string{
			"stateDir": state, "hostname": "noxray", "controlUrl": control.BaseURL(), "exitNode": exitNode, "authKey": authKey,
		})
		config, err := serial.LoadJSONConfig(strings.NewReader(fmt.Sprintf(
			`{"log":{"loglevel":"warning"},"dns":{"hosts":{"site.test":"203.0.113.9"}},"outbounds":[{"protocol":"tailscale","settings":%s}]}`, settings)))
		if err != nil {
			t.Fatal(err)
		}
		instance, err := core.New(config)
		if err != nil {
			t.Fatal(err)
		}
		if err := instance.Start(); err != nil {
			t.Fatal(err)
		}
		return instance
	}
	try := func(x *core.Instance, host string, port int) error {
		c, err := core.Dial(ctx, x, xnet.TCPDestination(xnet.ParseAddress(host), xnet.Port(port)))
		if err != nil {
			return err
		}
		defer c.Close()
		c.SetDeadline(time.Now().Add(20 * time.Second))
		if _, err := c.Write([]byte("hello")); err != nil {
			return err
		}
		b := make([]byte, 5)
		if _, err := io.ReadFull(c, b); err != nil {
			return err
		}
		if string(b) != "hello" {
			return fmt.Errorf("got %q", b)
		}
		return nil
	}

	x := start("")
	readStatus := func() (s tailscale.Status) {
		if b, err := os.ReadFile(filepath.Join(state, tailscale.StatusFile)); err == nil {
			json.Unmarshal(b, &s)
		}
		return s
	}
	signedIn := make(chan error, 1)
	go func() {
		for ctx.Err() == nil {
			if s := readStatus(); s.State == "sign-in" {
				if !control.CompleteAuth(s.URL) {
					signedIn <- fmt.Errorf("bad sign-in link %q", s.URL)
					return
				}
				signedIn <- nil
				return
			}
			time.Sleep(50 * time.Millisecond)
		}
	}()
	if err := try(x, peerIP.String(), 7); err != nil {
		t.Fatal("peer by address: ", err)
	}
	if err := <-signedIn; err != nil {
		t.Fatal(err)
	}
	if s := readStatus(); s.State != "signed-in" || s.URL != "" || s.Message != "" {
		t.Error("after signing in: ", s)
	} else if s.MagicDNSSuffix != "tail-scale.ts.net" {
		t.Errorf("MagicDNSSuffix = %q, want tail-scale.ts.net", s.MagicDNSSuffix)
	} else if len(s.Peers) == 0 {
		t.Errorf("expected peer snapshot in status.json, got none: %+v", s)
	}
	if err := try(x, "peer.tail-scale.ts.net", 7); err != nil {
		t.Error("peer by name: ", err)
	}

	exchange := func(to string, message []byte) []byte {
		t.Helper()
		udp, err := core.DialUDP(ctx, x)
		if err != nil {
			t.Fatal(err)
		}
		defer udp.Close()
		addr, _ := net.ResolveUDPAddr("udp", to)
		if _, err := udp.WriteTo(message, addr); err != nil {
			t.Fatal(to, ": ", err)
		}
		b := make([]byte, 1500)
		got := make(chan int, 1)
		go func() {
			n, _, err := udp.ReadFrom(b)
			if err != nil {
				n = 0
			}
			got <- n
		}()
		select {
		case n := <-got:
			return b[:n]
		case <-time.After(15 * time.Second):
			t.Fatal(to, ": no answer")
			return nil
		}
	}
	if got := exchange(netip.AddrPortFrom(peerIP, 7).String(), []byte("ping")); string(got) != "ping" {
		t.Errorf("UDP echo: %q", got)
	}
	query := new(mdns.Msg).SetQuestion("peer.tail-scale.ts.net.", mdns.TypeA)
	raw, _ := query.Pack()
	answer := new(mdns.Msg)
	if err := answer.Unpack(exchange("100.100.100.100:53", raw)); err != nil || answer.Id != query.Id || len(answer.Answer) != 1 ||
		!strings.Contains(answer.Answer[0].String(), peerIP.String()) {
		t.Errorf("MagicDNS: %v %v", err, answer)
	}

	if err := try(x, "203.0.113.9", 80); err == nil {
		t.Error("reached the internet without an exit node")
	}
	x.Close()

	// A refused auth key says so.
	signedInState := state
	state = t.TempDir()
	control.RequireAuthKey, authKey = "right", "wrong"
	x = start("")
	go try(x, peerIP.String(), 7)
	for i := 0; readStatus().State != "error" && i < 200; i++ {
		time.Sleep(50 * time.Millisecond)
	}
	if s := readStatus(); s.State != "error" || s.Message == "" {
		t.Error("with a wrong auth key: ", s)
	}
	x.Close()
	state = signedInState
	control.RequireAuthKey, authKey = "", ""

	// The same device again, without signing in, now with the peer as its exit node.
	internet := []netip.Prefix{netip.MustParsePrefix("0.0.0.0/0"), netip.MustParsePrefix("::/0")}
	lc, err := peer.LocalClient()
	if err != nil {
		t.Fatal(err)
	}
	if _, err := lc.EditPrefs(ctx, &ipn.MaskedPrefs{Prefs: ipn.Prefs{AdvertiseRoutes: internet}, AdvertiseRoutesSet: true}); err != nil {
		t.Fatal(err)
	}
	control.SetSubnetRoutes(status.Self.PublicKey, internet)
	for _, exitNode := range []string{"peer", ""} {
		x = start(exitNode)
		if err := try(x, "site.test", 80); err != nil {
			t.Errorf("through the exit node %q: %v", exitNode, err)
		}
		if s := readStatus(); s.State != "signed-in" {
			t.Error("asked to sign in again: ", s)
		}
		x.Close()
	}
}

// Behind another outbound, nothing may leave this device by itself: not its sign-in, its relay
// connections, its name lookups or its search for direct paths.
func TestChain(t *testing.T) {
	netns.SetEnabled(false)
	defer netns.SetEnabled(true)
	const peerPort = 41999
	stun, err := net.ListenPacket("udp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer stun.Close()
	strangers := make(chan net.Addr, 100) // who looks for its own address, the peer aside
	go func() {
		b := make([]byte, 1500)
		for {
			_, from, err := stun.ReadFrom(b)
			if err != nil {
				return
			}
			if from.(*net.UDPAddr).Port != peerPort {
				strangers <- from
			}
		}
	}()
	derpMap := integration.RunDERPAndSTUN(t, logger.Discard, "127.0.0.1")
	for _, region := range derpMap.Regions {
		region.Nodes[0].STUNPort = stun.LocalAddr().(*net.UDPAddr).Port
	}
	control := &testcontrol.Server{
		DERPMap: derpMap, DNSConfig: &tailcfg.DNSConfig{Proxied: true}, MagicDNSDomain: "tail-scale.ts.net", AllOnline: true, Logf: logger.Discard,
	}
	control.HTTPTestServer = httptest.NewServer(control)
	defer control.HTTPTestServer.Close()
	ctx, cancel := context.WithTimeout(context.Background(), time.Minute)
	defer cancel()

	peer := &tsnet.Server{Dir: t.TempDir(), Hostname: "peer", ControlURL: control.BaseURL(), UserLogf: logger.Discard, Port: peerPort}
	defer peer.Close()
	status, err := peer.Up(ctx)
	if err != nil {
		t.Fatal(err)
	}
	ln, err := peer.Listen("tcp", ":7")
	if err != nil {
		t.Fatal(err)
	}
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go echo(c)
		}
	}()

	start := func(dialerProxy string) *core.Instance {
		// Only Xray's DNS knows control.test, so looking it up on this network fails.
		config, err := serial.LoadJSONConfig(strings.NewReader(fmt.Sprintf(`{
			"log": {"loglevel": "warning"}, "stats": {}, "policy": {"system": {"statsOutboundUplink": true}},
			"dns": {"hosts": {"control.test": "127.0.0.1"}},
			"outbounds": [
				{"protocol": "tailscale", "settings": {"stateDir": %q, "hostname": "chained", "controlUrl": %q},
				 "streamSettings": {"sockopt": {"dialerProxy": %q}}},
				{"tag": "front", "protocol": "freedom", "settings": {"domainStrategy": "UseIPv4"}}
			]}`, t.TempDir(), strings.Replace(control.BaseURL(), "127.0.0.1", "control.test", 1), dialerProxy)))
		if err != nil {
			t.Fatal(err)
		}
		instance, err := core.New(config)
		if err != nil {
			t.Fatal(err)
		}
		if err := instance.Start(); err != nil {
			t.Fatal(err)
		}
		return instance
	}
	dial := func(x *core.Instance) net.Conn {
		c, err := core.Dial(ctx, x, xnet.TCPDestination(xnet.ParseAddress(status.TailscaleIPs[0].String()), 7))
		if err != nil {
			t.Fatal(err)
		}
		return c
	}

	x := start("front")
	defer x.Close()
	c := dial(x)
	defer c.Close()
	c.SetDeadline(time.Now().Add(40 * time.Second))
	message := make([]byte, 1<<20)
	go c.Write(message)
	if _, err := io.ReadFull(c, message); err != nil {
		t.Fatal("peer behind another outbound: ", err)
	}
	counter := x.GetFeature(stats.ManagerType()).(stats.Manager).GetCounter("outbound>>>front>>>traffic>>>uplink")
	if counter == nil || counter.Value() < int64(len(message)) {
		t.Error("the relay connection went around the other outbound")
	}
	time.Sleep(3 * time.Second) // the search for direct paths goes on in the background
	select {
	case from := <-strangers:
		t.Error("UDP left from ", from)
	default:
	}
	lc, _ := peer.LocalClient()
	if status, err = lc.Status(ctx); err != nil {
		t.Fatal(err)
	}
	for _, p := range status.Peer {
		if p.HostName == "chained" && p.CurAddr != "" {
			t.Error("a direct path to ", p.CurAddr)
		}
	}

	// Without the other outbound it must fail, not connect by itself.
	nodes := control.NumNodes()
	y := start("gone")
	c = dial(y)
	defer c.Close()
	time.AfterFunc(5*time.Second, func() { y.Close() })
	go c.Write([]byte("hello"))
	if _, err := io.ReadFull(c, make([]byte, 5)); err == nil {
		t.Error("connected without the outbound in front of it")
	}
	if control.NumNodes() != nodes {
		t.Error("signed in without the outbound in front of it")
	}
}

// TestCustomMagicDNSSuffix verifies that Headscale / custom MagicDNS domains (not ending in ts.net)
// resolve peers by FQDN and publish the custom suffix in status.json.
func TestCustomMagicDNSSuffix(t *testing.T) {
	netns.SetEnabled(false)
	defer netns.SetEnabled(true)
	const customDomain = "headscale.internal"
	control := &testcontrol.Server{
		DERPMap:        integration.RunDERPAndSTUN(t, logger.Discard, "127.0.0.1"),
		DNSConfig:      &tailcfg.DNSConfig{Proxied: true, Domains: []string{customDomain}},
		MagicDNSDomain: customDomain,
		AllOnline:      true,
		Logf:           logger.Discard,
	}
	control.HTTPTestServer = httptest.NewServer(control)
	defer control.HTTPTestServer.Close()
	ctx, cancel := context.WithTimeout(context.Background(), time.Minute)
	defer cancel()

	peer := &tsnet.Server{Dir: t.TempDir(), Hostname: "nas", ControlURL: control.BaseURL(), UserLogf: logger.Discard}
	defer peer.Close()
	if _, err := peer.Up(ctx); err != nil {
		t.Fatal(err)
	}
	ln, err := peer.Listen("tcp", ":7")
	if err != nil {
		t.Fatal(err)
	}
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go echo(c)
		}
	}()

	state := t.TempDir()
	settings, _ := json.Marshal(map[string]string{
		"stateDir": state, "hostname": "noxray", "controlUrl": control.BaseURL(),
	})
	config, err := serial.LoadJSONConfig(strings.NewReader(fmt.Sprintf(
		`{"log":{"loglevel":"warning"},"outbounds":[{"protocol":"tailscale","settings":%s}]}`, settings)))
	if err != nil {
		t.Fatal(err)
	}
	instance, err := core.New(config)
	if err != nil {
		t.Fatal(err)
	}
	if err := instance.Start(); err != nil {
		t.Fatal(err)
	}
	defer instance.Close()

	c, err := core.Dial(ctx, instance, xnet.TCPDestination(xnet.ParseAddress("nas."+customDomain), 7))
	if err != nil {
		t.Fatalf("dial custom MagicDNS FQDN: %v", err)
	}
	defer c.Close()
	c.SetDeadline(time.Now().Add(20 * time.Second))
	if _, err := c.Write([]byte("ping")); err != nil {
		t.Fatal(err)
	}
	buf := make([]byte, 4)
	if _, err := io.ReadFull(c, buf); err != nil {
		t.Fatal(err)
	}
	if string(buf) != "ping" {
		t.Fatalf("got %q, want ping", buf)
	}

	b, err := os.ReadFile(filepath.Join(state, tailscale.StatusFile))
	if err != nil {
		t.Fatalf("read status.json: %v", err)
	}
	var st tailscale.Status
	if err := json.Unmarshal(b, &st); err != nil {
		t.Fatalf("unmarshal status.json: %v", err)
	}
	if st.MagicDNSSuffix != customDomain {
		t.Fatalf("status.json magicDnsSuffix = %q, want %q", st.MagicDNSSuffix, customDomain)
	}
}
