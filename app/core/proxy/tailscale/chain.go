package tailscale

import (
	"context"
	"crypto/rand"
	"crypto/subtle"
	"encoding/base64"
	"io"
	gonet "net"
	"net/http"
	"net/http/httputil"
	"net/url"
	"strings"
	"sync"

	"github.com/xtls/xray-core/common"
	"github.com/xtls/xray-core/common/errors"
	"github.com/xtls/xray-core/common/net"
	"golang.org/x/net/http/httpproxy"
	"tailscale.com/ipn/ipnext"
	"tailscale.com/net/tshttpproxy"
	"tailscale.com/tailcfg/nodecap"
	"tailscale.com/types/logger"
	"tailscale.com/types/netmap"
)

// chain carries everything a device sends to its control server and relays through another outbound
// ("dialerProxy"). Tailscale takes a dialer for the control server only; its relays, and names that
// must not be looked up on this network, go through an HTTP proxy. That is this one, on loopback.
type chain struct {
	dial   func(net.Destination) (net.Conn, error)
	server *http.Server
	url    *url.URL
	auth   string // keeps other programs out
}

// chains holds the running ones by state folder.
// shortcut: Tailscale has one proxy setting per process, so while a chain runs, the relay
// connections of any other device in the process take it too. Never the other way round.
var chains sync.Map

func init() {
	fromEnvironment := httpproxy.FromEnvironment().ProxyFunc()
	common.Must(tshttpproxy.SetProxyFunc(func(u *url.URL) (proxy *url.URL, err error) {
		chains.Range(func(_, c any) bool {
			proxy = c.(*chain).url
			return false
		})
		if proxy != nil {
			return proxy, nil
		}
		return fromEnvironment(u)
	}))
	ipnext.RegisterExtension("noxray-chain", func(_ logger.Logf, backend ipnext.SafeBackend) (ipnext.Extension, error) {
		return &relayOnly{backend}, nil
	})
}

func startChain(stateDir string, dial func(net.Destination) (net.Conn, error)) (*chain, error) {
	listener, err := gonet.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return nil, err
	}
	user := url.UserPassword("noxray", rand.Text())
	c := &chain{
		dial: dial,
		url:  &url.URL{Scheme: "http", User: user, Host: listener.Addr().String()},
		auth: "Basic " + base64.StdEncoding.EncodeToString([]byte(user.String())),
	}
	c.server = &http.Server{Handler: c}
	go c.server.Serve(listener)
	chains.Store(stateDir, c)
	return c, nil
}

func (c *chain) Close(stateDir string) {
	chains.CompareAndDelete(stateDir, c)
	c.server.Close()
}

// DialContext is tsnet's dialer for the control server. It gets to the proxy above, or, where
// Tailscale doesn't use a proxy, straight to the other outbound.
func (c *chain) DialContext(ctx context.Context, network, address string) (net.Conn, error) {
	if address == c.url.Host {
		return new(gonet.Dialer).DialContext(ctx, network, address)
	}
	if !strings.HasPrefix(network, "tcp") {
		return nil, errors.New("Tailscale can't use ", network, " behind another server")
	}
	destination, err := net.ParseDestination("tcp:" + address)
	if err != nil {
		return nil, err
	}
	return c.dial(destination)
}

func (c *chain) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if subtle.ConstantTimeCompare([]byte(r.Header.Get("Proxy-Authorization")), []byte(c.auth)) != 1 {
		w.WriteHeader(http.StatusProxyAuthRequired)
		return
	}
	if r.Method != http.MethodConnect { // a control server without TLS
		(&httputil.ReverseProxy{
			Rewrite:   func(*httputil.ProxyRequest) {},
			Transport: &http.Transport{DialContext: c.DialContext, DisableKeepAlives: true},
		}).ServeHTTP(w, r)
		return
	}
	out, err := c.DialContext(r.Context(), "tcp", r.Host)
	if err != nil {
		w.WriteHeader(http.StatusBadGateway)
		return
	}
	defer out.Close()
	in, buffered, err := http.NewResponseController(w).Hijack()
	if err != nil {
		return
	}
	defer in.Close()
	if _, err := io.WriteString(in, "HTTP/1.1 200 OK\r\n\r\n"); err != nil {
		return
	}
	done := make(chan struct{}, 2)
	go func() { io.Copy(out, buffered); done <- struct{}{} }()
	go func() { io.Copy(in, out); done <- struct{}{} }()
	<-done
}

// relayOnly keeps a chained device to its relays. Looking for direct paths, Tailscale would send UDP
// and pings from this network. Its "only-tcp-443" switch stops all of that, but follows what the
// control server says, so this says it for every network map before Tailscale applies it.
type relayOnly struct{ backend ipnext.SafeBackend }

func (*relayOnly) Name() string    { return "noxray-chain" }
func (*relayOnly) Shutdown() error { return nil }

func (r *relayOnly) Init(host ipnext.Host) error {
	if _, ok := chains.Load(r.backend.TailscaleVarRoot()); !ok {
		return ipnext.SkipExtension
	}
	r.backend.Sys().MagicSock.Get().SetOnlyTCP443(true)
	host.Hooks().OnPeerUpdate.Add(func() {
		nm := host.NodeBackend().(interface{ NetMap() *netmap.NetworkMap }).NetMap()
		if nm != nil && !nm.HasCap(nodecap.OnlyTCP443) {
			nm.AllCaps = nm.AllCaps.Clone() // the control client still reads the old set
			nm.AllCaps.Make()
			nm.AllCaps.Add(nodecap.OnlyTCP443)
		}
	})
	return nil
}
