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
	"time"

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

const (
	chainDialTimeout          = 20 * time.Second
	chainReadHeaderTimeout    = 15 * time.Second
	chainIdleTimeout          = 2 * time.Minute
	chainHalfCloseGracePeriod = 5 * time.Second
	chainShutdownTimeout      = 5 * time.Second
)

// chain carries everything a device sends to its control server and relays through another outbound
// ("dialerProxy"). Tailscale takes a dialer for the control server only; its relays, and names that
// must not be looked up on this network, go through an HTTP proxy. That is this one, on loopback.
//
// Each chain owns its own loopback HTTP proxy, active connection tracking, and shutdown lifecycle
// rather than sharing mutable proxy state across instances. Because Tailscale's tshttpproxy hook is
// process-wide, active chains register their own control/DERP target hosts with a host-scoped
// router so non-chained Tailscale devices and unrelated hosts keep using the environment proxy
// instead of being hijacked by an unrelated chained instance.
type chain struct {
	stateDir string
	dial     func(context.Context, net.Destination) (net.Conn, error)
	server   *http.Server
	url      *url.URL
	auth     string // keeps other programs out

	baseCtx    context.Context
	baseCancel context.CancelFunc

	closeOnce sync.Once
	wg        sync.WaitGroup

	// targetHosts records hostnames (control server, DERP relays) explicitly owned by this chain.
	hostsMu     sync.RWMutex
	targetHosts map[string]struct{}

	// activeConns tracks hijacked CONNECT tunnels so Close cancels them promptly without leaking goroutines.
	connsMu     sync.Mutex
	activeConns map[gonet.Conn]struct{}
	closed      bool
}

// chainRouter maps state folders and owned hosts to their corresponding chain instance.
// It avoids global mutable proxy URLs by scoping routing to the registered chain's hosts
// and falling back to the environment proxy when no chain owns the target.
type chainRouter struct {
	mu      sync.RWMutex
	byDir   map[string]*chain
	byHost  map[string][]*chain
	ordered []*chain
}

func newChainRouter() *chainRouter {
	return &chainRouter{
		byDir:  make(map[string]*chain),
		byHost: make(map[string][]*chain),
	}
}

func normalizeHost(raw string) string {
	h := strings.TrimSpace(strings.ToLower(raw))
	if h == "" {
		return ""
	}
	if host, _, err := gonet.SplitHostPort(h); err == nil {
		h = host
	}
	return strings.Trim(h, "[]")
}

func (r *chainRouter) register(c *chain, initialHosts ...string) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if prev, ok := r.byDir[c.stateDir]; ok && prev != c {
		r.removeLocked(prev)
	}
	r.byDir[c.stateDir] = c
	r.ordered = append(r.ordered, c)
	for _, raw := range initialHosts {
		r.addHostLocked(c, raw)
	}
}

func (r *chainRouter) addHosts(c *chain, hosts ...string) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.byDir[c.stateDir] != c {
		return
	}
	for _, raw := range hosts {
		r.addHostLocked(c, raw)
	}
}

func (r *chainRouter) addHostLocked(c *chain, raw string) {
	host := normalizeHost(raw)
	if host == "" {
		return
	}
	c.hostsMu.Lock()
	if c.targetHosts == nil {
		c.targetHosts = make(map[string]struct{})
	}
	if _, exists := c.targetHosts[host]; exists {
		c.hostsMu.Unlock()
		return
	}
	c.targetHosts[host] = struct{}{}
	c.hostsMu.Unlock()
	r.byHost[host] = append(r.byHost[host], c)
}

func (r *chainRouter) unregister(c *chain) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.byDir[c.stateDir] != c {
		return
	}
	r.removeLocked(c)
}

func (r *chainRouter) removeLocked(c *chain) {
	delete(r.byDir, c.stateDir)
	for i, existing := range r.ordered {
		if existing == c {
			r.ordered = append(r.ordered[:i], r.ordered[i+1:]...)
			break
		}
	}
	c.hostsMu.RLock()
	for host := range c.targetHosts {
		list := r.byHost[host]
		filtered := list[:0]
		for _, existing := range list {
			if existing != c {
				filtered = append(filtered, existing)
			}
		}
		if len(filtered) == 0 {
			delete(r.byHost, host)
		} else {
			r.byHost[host] = filtered
		}
	}
	c.hostsMu.RUnlock()
}

func (r *chainRouter) lookupByDir(stateDir string) (*chain, bool) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	c, ok := r.byDir[stateDir]
	return c, ok
}

// proxyFor resolves the loopback proxy URL for u.
// 1. If a chain explicitly owns u's host (its control server or DERP relay), return that chain's proxy.
// 2. If exactly one chain is active and u is a Tailscale/DERP URL not yet known from a netmap
//    (for example initial bootstrap DERP/control lookup), route it through that chain.
// 3. Otherwise return nil so the caller falls back to the environment proxy.
func (r *chainRouter) proxyFor(u *url.URL) *url.URL {
	if u == nil {
		return nil
	}
	host := normalizeHost(u.Host)
	r.mu.RLock()
	defer r.mu.RUnlock()
	if host != "" {
		if list := r.byHost[host]; len(list) > 0 {
			return list[len(list)-1].url
		}
	}
	if len(r.ordered) == 1 {
		return r.ordered[0].url
	}
	return nil
}

// defaultChainRouter bridges Tailscale's process-wide tshttpproxy and ipnext extension hooks
// to per-instance chain proxies without storing shared mutable proxy state in package globals.
var defaultChainRouter = newChainRouter()

func init() {
	fromEnvironment := httpproxy.FromEnvironment().ProxyFunc()
	common.Must(tshttpproxy.SetProxyFunc(func(u *url.URL) (*url.URL, error) {
		if proxy := defaultChainRouter.proxyFor(u); proxy != nil {
			return proxy, nil
		}
		return fromEnvironment(u)
	}))
	ipnext.RegisterExtension("noxray-chain", func(_ logger.Logf, backend ipnext.SafeBackend) (ipnext.Extension, error) {
		return &relayOnly{backend: backend, router: defaultChainRouter}, nil
	})
}

func startChain(parentCtx context.Context, stateDir, controlURL string, dial func(context.Context, net.Destination) (net.Conn, error)) (*chain, error) {
	return startChainWithRouter(parentCtx, defaultChainRouter, stateDir, controlURL, dial)
}

func startChainWithRouter(parentCtx context.Context, router *chainRouter, stateDir, controlURL string, dial func(context.Context, net.Destination) (net.Conn, error)) (*chain, error) {
	if parentCtx == nil {
		parentCtx = context.Background()
	}
	listener, err := gonet.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return nil, err
	}
	baseCtx, baseCancel := context.WithCancel(parentCtx)
	user := url.UserPassword("noxray", rand.Text())
	c := &chain{
		stateDir:    stateDir,
		dial:        dial,
		url:         &url.URL{Scheme: "http", User: user, Host: listener.Addr().String()},
		auth:        "Basic " + base64.StdEncoding.EncodeToString([]byte(user.String())),
		baseCtx:     baseCtx,
		baseCancel:  baseCancel,
		targetHosts: make(map[string]struct{}),
		activeConns: make(map[gonet.Conn]struct{}),
	}
	c.server = &http.Server{
		Handler:           c,
		ReadHeaderTimeout: chainReadHeaderTimeout,
		IdleTimeout:       chainIdleTimeout,
		BaseContext: func(gonet.Listener) context.Context {
			return baseCtx
		},
	}

	var initialHosts []string
	if controlURL != "" {
		if u, err := url.Parse(controlURL); err == nil && u.Host != "" {
			initialHosts = append(initialHosts, u.Host)
		}
	} else {
		initialHosts = append(initialHosts, "controlplane.tailscale.com", "login.tailscale.com")
	}
	if router != nil {
		router.register(c, initialHosts...)
	}

	c.wg.Add(1)
	go func() {
		defer c.wg.Done()
		_ = c.server.Serve(listener)
	}()
	return c, nil
}

func (c *chain) trackConn(conn gonet.Conn) bool {
	c.connsMu.Lock()
	defer c.connsMu.Unlock()
	if c.closed {
		return false
	}
	c.activeConns[conn] = struct{}{}
	return true
}

func (c *chain) untrackConn(conn gonet.Conn) {
	c.connsMu.Lock()
	delete(c.activeConns, conn)
	c.connsMu.Unlock()
}

func (c *chain) Close() {
	c.CloseWithRouter(defaultChainRouter)
}

func (c *chain) CloseWithRouter(router *chainRouter) {
	c.closeOnce.Do(func() {
		if router != nil {
			router.unregister(c)
		}
		c.baseCancel()

		c.connsMu.Lock()
		c.closed = true
		conns := make([]gonet.Conn, 0, len(c.activeConns))
		for conn := range c.activeConns {
			conns = append(conns, conn)
		}
		c.connsMu.Unlock()
		for _, conn := range conns {
			_ = conn.Close()
		}

		shutdownCtx, cancel := context.WithTimeout(context.Background(), chainShutdownTimeout)
		defer cancel()
		_ = c.server.Shutdown(shutdownCtx)
		_ = c.server.Close()
		c.wg.Wait()
	})
}

// DialContext is tsnet's dialer for the control server. It gets to the proxy above, or, where
// Tailscale doesn't use a proxy, straight to the other outbound.
//
// Note: for Xray's core.Dial, the passed context governs the lifetime of the entire returned
// connection (canceling it tears down the dispatched link), not just the dial handshake. Therefore
// we tie the connection's lifetime to c.baseCtx (so Close tears down every connection cleanly) and
// enforce dialCtx / chainDialTimeout strictly on the dial operation itself.
func (c *chain) DialContext(ctx context.Context, network, address string) (net.Conn, error) {
	if address == c.url.Host {
		dialCtx, cancel := c.dialContextWithTimeout(ctx)
		defer cancel()
		return (&gonet.Dialer{Timeout: chainDialTimeout}).DialContext(dialCtx, network, address)
	}
	if !strings.HasPrefix(network, "tcp") {
		return nil, errors.New("Tailscale can't use ", network, " behind another server")
	}
	destination, err := net.ParseDestination("tcp:" + address)
	if err != nil {
		return nil, err
	}
	dialCtx, cancel := c.dialContextWithTimeout(ctx)
	defer cancel()

	// Derive a per-connection lifetime context from c.baseCtx (not dialCtx) so the connection
	// outlives the dial timeout, while canceling it immediately if dialCtx fails before returning.
	connCtx, connCancel := context.WithCancel(c.baseCtx)
	type dialRes struct {
		conn net.Conn
		err  error
	}
	resCh := make(chan dialRes, 1)
	go func() {
		conn, err := c.dial(connCtx, destination)
		resCh <- dialRes{conn: conn, err: err}
	}()

	select {
	case res := <-resCh:
		if res.err != nil {
			connCancel()
			return nil, res.err
		}
		return &ctxCancelConn{Conn: res.conn, cancel: connCancel}, nil
	case <-dialCtx.Done():
		connCancel()
		go func() {
			if res := <-resCh; res.conn != nil {
				_ = res.conn.Close()
			}
		}()
		return nil, dialCtx.Err()
	}
}

type ctxCancelConn struct {
	gonet.Conn
	once   sync.Once
	cancel context.CancelFunc
}

func (c *ctxCancelConn) Close() error {
	var err error
	c.once.Do(func() {
		err = c.Conn.Close()
		c.cancel()
	})
	return err
}

func (c *ctxCancelConn) CloseWrite() error {
	type closeWriter interface{ CloseWrite() error }
	if cw, ok := c.Conn.(closeWriter); ok {
		return cw.CloseWrite()
	}
	return nil
}

func (c *chain) dialContextWithTimeout(ctx context.Context) (context.Context, context.CancelFunc) {
	if ctx == nil {
		ctx = c.baseCtx
	}
	// Tie request dials to both the caller context and the chain lifecycle context,
	// enforcing an upper bound when the caller did not set a shorter deadline.
	dialCtx, cancel := context.WithTimeout(ctx, chainDialTimeout)
	stop := context.AfterFunc(c.baseCtx, cancel)
	return dialCtx, func() {
		stop()
		cancel()
	}
}

func closeWrite(conn gonet.Conn) {
	type closeWriter interface{ CloseWrite() error }
	if cw, ok := conn.(closeWriter); ok {
		_ = cw.CloseWrite()
	}
}

func (c *chain) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if subtle.ConstantTimeCompare([]byte(r.Header.Get("Proxy-Authorization")), []byte(c.auth)) != 1 {
		w.WriteHeader(http.StatusProxyAuthRequired)
		return
	}
	if r.Method != http.MethodConnect { // a control server without TLS
		transport := &http.Transport{
			DialContext:           c.DialContext,
			DisableKeepAlives:     true,
			ResponseHeaderTimeout: chainDialTimeout,
			IdleConnTimeout:       chainIdleTimeout,
		}
		defer transport.CloseIdleConnections()
		(&httputil.ReverseProxy{
			Rewrite:   func(*httputil.ProxyRequest) {},
			Transport: transport,
		}).ServeHTTP(w, r)
		return
	}
	out, err := c.DialContext(r.Context(), "tcp", r.Host)
	if err != nil {
		w.WriteHeader(http.StatusBadGateway)
		return
	}
	if !c.trackConn(out) {
		_ = out.Close()
		w.WriteHeader(http.StatusServiceUnavailable)
		return
	}
	defer func() {
		c.untrackConn(out)
		_ = out.Close()
	}()

	in, buffered, err := http.NewResponseController(w).Hijack()
	if err != nil {
		return
	}
	if !c.trackConn(in) {
		_ = in.Close()
		return
	}
	defer func() {
		c.untrackConn(in)
		_ = in.Close()
	}()

	_ = in.SetWriteDeadline(time.Now().Add(chainDialTimeout))
	_, err = io.WriteString(in, "HTTP/1.1 200 OK\r\n\r\n")
	_ = in.SetWriteDeadline(time.Time{})
	if err != nil {
		return
	}

	c.bridge(in, buffered, out)
}

// bridge copies bidirectionally between a hijacked client connection and an upstream connection.
// On half-close (EOF from one side), it propagates CloseWrite and applies a bounded drain deadline
// so neither side hangs forever or leaks a goroutine after Close.
func (c *chain) bridge(in gonet.Conn, buffered io.Reader, out gonet.Conn) {
	c.wg.Add(1)
	defer c.wg.Done()

	inToOut := make(chan struct{})
	outToIn := make(chan struct{})

	go func() {
		defer close(inToOut)
		_, _ = io.Copy(out, buffered)
		closeWrite(out)
	}()
	go func() {
		defer close(outToIn)
		_, _ = io.Copy(in, out)
		closeWrite(in)
	}()

	var other <-chan struct{}
	var otherConn gonet.Conn
	select {
	case <-inToOut:
		other = outToIn
		otherConn = out
	case <-outToIn:
		other = inToOut
		otherConn = in
	case <-c.baseCtx.Done():
		_ = in.Close()
		_ = out.Close()
		<-inToOut
		<-outToIn
		return
	}

	// Give the remaining half-open direction a short grace period to flush cleanly, then force-close
	// both sockets so neither goroutine leaks.
	timer := time.NewTimer(chainHalfCloseGracePeriod)
	defer timer.Stop()
	select {
	case <-other:
		return
	case <-timer.C:
	case <-c.baseCtx.Done():
	}
	_ = otherConn.SetReadDeadline(time.Now())
	_ = in.Close()
	_ = out.Close()
	<-other
}

// relayOnly keeps a chained device to its relays. Looking for direct paths, Tailscale would send UDP
// and pings from this network. Its "only-tcp-443" switch stops all of that, but follows what the
// control server says, so this says it for every network map before Tailscale applies it.
type relayOnly struct {
	backend ipnext.SafeBackend
	router  *chainRouter
}

func (*relayOnly) Name() string    { return "noxray-chain" }
func (*relayOnly) Shutdown() error { return nil }

func (r *relayOnly) Init(host ipnext.Host) error {
	c, ok := r.router.lookupByDir(r.backend.TailscaleVarRoot())
	if !ok {
		return ipnext.SkipExtension
	}
	r.backend.Sys().MagicSock.Get().SetOnlyTCP443(true)
	host.Hooks().OnPeerUpdate.Add(func() {
		nm := host.NodeBackend().(interface{ NetMap() *netmap.NetworkMap }).NetMap()
		if nm == nil {
			return
		}
		if nm.DERPMap != nil {
			var hosts []string
			for _, region := range nm.DERPMap.Regions {
				if region == nil {
					continue
				}
				for _, node := range region.Nodes {
					if node == nil {
						continue
					}
					if node.HostName != "" {
						hosts = append(hosts, node.HostName)
					}
					if node.IPv4 != "" {
						hosts = append(hosts, node.IPv4)
					}
					if node.IPv6 != "" {
						hosts = append(hosts, node.IPv6)
					}
				}
			}
			r.router.addHosts(c, hosts...)
		}
		if !nm.HasCap(nodecap.OnlyTCP443) {
			nm.AllCaps = nm.AllCaps.Clone() // the control client still reads the old set
			nm.AllCaps.Make()
			nm.AllCaps.Add(nodecap.OnlyTCP443)
		}
	})
	return nil
}
