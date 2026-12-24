package tailscale

import (
	"bufio"
	"context"
	"errors"
	"io"
	gonet "net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	xnet "github.com/xtls/xray-core/common/net"
	"tailscale.com/ipn"
)

func TestInTailnetCustomMagicDNS(t *testing.T) {
	tests := []struct {
		name         string
		host         string
		suffix       string
		extraDomains []string
		want         bool
	}{
		{name: "bare hostname", host: "printer", suffix: "", want: true},
		{name: "standard ts.net", host: "peer.tail1234.ts.net", suffix: "tail1234.ts.net", want: true},
		{name: "custom headscale suffix", host: "nas.headscale.internal", suffix: "headscale.internal", want: true},
		{name: "custom headscale suffix with dots and caps", host: "NAS.HEADSCALE.INTERNAL.", suffix: ".Headscale.Internal.", want: true},
		{name: "custom search domain", host: "db.corp.local", suffix: "headscale.internal", extraDomains: []string{"corp.local"}, want: true},
		{name: "non-matching suffix substring", host: "notheadscale.internal", suffix: "headscale.internal", want: false},
		{name: "public domain with headscale suffix", host: "example.com", suffix: "headscale.internal", want: false},
		{name: "empty host", host: "", suffix: "headscale.internal", want: false},
	}

	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			got := inTailnet(tc.host, tc.suffix, tc.extraDomains...)
			if got != tc.want {
				t.Fatalf("inTailnet(%q, %q, %v) = %v, want %v", tc.host, tc.suffix, tc.extraDomains, got, tc.want)
			}
		})
	}
}

func TestChainRouterPerInstanceIsolation(t *testing.T) {
	router := newChainRouter()
	noopDial := func(context.Context, xnet.Destination) (xnet.Conn, error) {
		return nil, errors.New("unused")
	}

	c1, err := startChainWithRouter(context.Background(), router, t.TempDir(), "https://hs-a.example.internal", noopDial)
	if err != nil {
		t.Fatalf("startChain c1: %v", err)
	}
	defer c1.CloseWithRouter(router)

	c2, err := startChainWithRouter(context.Background(), router, t.TempDir(), "https://hs-b.example.internal", noopDial)
	if err != nil {
		t.Fatalf("startChain c2: %v", err)
	}
	defer c2.CloseWithRouter(router)

	router.addHosts(c1, "derp-a.example.internal")
	router.addHosts(c2, "derp-b.example.internal")

	uA, _ := url.Parse("https://hs-a.example.internal/key")
	uB, _ := url.Parse("https://hs-b.example.internal/key")
	uDerpA, _ := url.Parse("https://derp-a.example.internal/derp")
	uDerpB, _ := url.Parse("https://derp-b.example.internal/derp")
	uUnrelated, _ := url.Parse("https://unrelated.example.com/")

	if got := router.proxyFor(uA); got == nil || got.Host != c1.url.Host {
		t.Fatalf("host A proxy = %v, want %s", got, c1.url.Host)
	}
	if got := router.proxyFor(uB); got == nil || got.Host != c2.url.Host {
		t.Fatalf("host B proxy = %v, want %s", got, c2.url.Host)
	}
	if got := router.proxyFor(uDerpA); got == nil || got.Host != c1.url.Host {
		t.Fatalf("derp A proxy = %v, want %s", got, c1.url.Host)
	}
	if got := router.proxyFor(uDerpB); got == nil || got.Host != c2.url.Host {
		t.Fatalf("derp B proxy = %v, want %s", got, c2.url.Host)
	}
	// With two distinct chains active, unrelated hosts must not be hijacked by an arbitrary chain.
	if got := router.proxyFor(uUnrelated); got != nil {
		t.Fatalf("unrelated host proxy = %v, want nil", got)
	}

	c1.CloseWithRouter(router)
	if _, ok := router.lookupByDir(c1.stateDir); ok {
		t.Fatal("c1 remained registered after Close")
	}
	// Closing c1 must leave c2 intact.
	if got := router.proxyFor(uB); got == nil || got.Host != c2.url.Host {
		t.Fatalf("host B proxy after c1 close = %v, want %s", got, c2.url.Host)
	}
	c2.CloseWithRouter(router)
	if got := router.proxyFor(uB); got != nil {
		t.Fatalf("host B proxy after c2 close = %v, want nil", got)
	}
}

func TestChainDialContextRespectsTimeoutAndCancellation(t *testing.T) {
	router := newChainRouter()
	var dialCanceled atomic.Bool
	blockedDial := func(ctx context.Context, _ xnet.Destination) (xnet.Conn, error) {
		<-ctx.Done()
		dialCanceled.Store(true)
		return nil, ctx.Err()
	}

	c, err := startChainWithRouter(context.Background(), router, t.TempDir(), "https://hs.example.internal", blockedDial)
	if err != nil {
		t.Fatalf("startChain: %v", err)
	}
	defer c.CloseWithRouter(router)

	ctx, cancel := context.WithTimeout(context.Background(), 80*time.Millisecond)
	defer cancel()
	start := time.Now()
	_, err = c.DialContext(ctx, "tcp", "hs.example.internal:443")
	if !errors.Is(err, context.DeadlineExceeded) {
		t.Fatalf("DialContext err = %v, want DeadlineExceeded", err)
	}
	if elapsed := time.Since(start); elapsed > 2*time.Second {
		t.Fatalf("DialContext took too long: %v", elapsed)
	}

	deadline := time.Now().Add(time.Second)
	for !dialCanceled.Load() && time.Now().Before(deadline) {
		time.Sleep(5 * time.Millisecond)
	}
	if !dialCanceled.Load() {
		t.Fatal("underlying dial context was not canceled when DialContext timed out")
	}
}

func TestChainConnectHalfCloseAndCloseNoLeak(t *testing.T) {
	router := newChainRouter()

	// Upstream server reads until client half-closes (EOF), then writes its response and closes.
	upstreamLn, err := gonet.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("listen upstream: %v", err)
	}
	defer upstreamLn.Close()
	go func() {
		for {
			conn, err := upstreamLn.Accept()
			if err != nil {
				return
			}
			go func(conn gonet.Conn) {
				defer conn.Close()
				payload, _ := io.ReadAll(conn)
				_, _ = conn.Write([]byte("reply:" + string(payload)))
			}(conn)
		}
	}()

	c, err := startChainWithRouter(context.Background(), router, t.TempDir(), "https://hs.example.internal", func(ctx context.Context, dest xnet.Destination) (xnet.Conn, error) {
		return (&gonet.Dialer{Timeout: 5 * time.Second}).DialContext(ctx, "tcp", dest.NetAddr())
	})
	if err != nil {
		t.Fatalf("startChain: %v", err)
	}

	// Verify Proxy-Authorization enforcement.
	unauthConn, err := gonet.Dial("tcp", c.url.Host)
	if err != nil {
		t.Fatalf("dial proxy unauth: %v", err)
	}
	_, _ = io.WriteString(unauthConn, "CONNECT "+upstreamLn.Addr().String()+" HTTP/1.1\r\nHost: "+upstreamLn.Addr().String()+"\r\n\r\n")
	resp, err := http.ReadResponse(bufio.NewReader(unauthConn), nil)
	if err != nil {
		t.Fatalf("read unauth response: %v", err)
	}
	_ = resp.Body.Close()
	_ = unauthConn.Close()
	if resp.StatusCode != http.StatusProxyAuthRequired {
		t.Fatalf("unauth status = %d, want 407", resp.StatusCode)
	}

	// Verify CONNECT preserves half-close cleanly so upstream sees EOF and flushes reply.
	conn, err := gonet.Dial("tcp", c.url.Host)
	if err != nil {
		t.Fatalf("dial proxy: %v", err)
	}
	tcpConn := conn.(*gonet.TCPConn)
	_, err = io.WriteString(tcpConn, "CONNECT "+upstreamLn.Addr().String()+" HTTP/1.1\r\nHost: "+upstreamLn.Addr().String()+"\r\nProxy-Authorization: "+c.auth+"\r\n\r\n")
	if err != nil {
		t.Fatalf("write CONNECT: %v", err)
	}
	br := bufio.NewReader(tcpConn)
	resp, err = http.ReadResponse(br, &http.Request{Method: http.MethodConnect})
	if err != nil {
		t.Fatalf("read CONNECT response: %v", err)
	}
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("CONNECT status = %d, want 200", resp.StatusCode)
	}
	if _, err := io.WriteString(tcpConn, "ping"); err != nil {
		t.Fatalf("write payload: %v", err)
	}
	if err := tcpConn.CloseWrite(); err != nil {
		t.Fatalf("CloseWrite: %v", err)
	}
	got, err := io.ReadAll(br)
	if err != nil {
		t.Fatalf("read reply: %v", err)
	}
	_ = tcpConn.Close()
	if string(got) != "reply:ping" {
		t.Fatalf("got %q, want %q", got, "reply:ping")
	}

	// Open an idle hijacked tunnel and ensure CloseWithRouter tears it down promptly without hanging.
	idleLn, err := gonet.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("listen idle upstream: %v", err)
	}
	defer idleLn.Close()
	idleHold := make(chan struct{})
	defer close(idleHold)
	go func() {
		conn, err := idleLn.Accept()
		if err != nil {
			return
		}
		defer conn.Close()
		<-idleHold
	}()

	beforeCloseGoroutines := runtime.NumGoroutine()
	idleClient, err := gonet.Dial("tcp", c.url.Host)
	if err != nil {
		t.Fatalf("dial idle proxy: %v", err)
	}
	defer idleClient.Close()
	_, _ = io.WriteString(idleClient, "CONNECT "+idleLn.Addr().String()+" HTTP/1.1\r\nHost: "+idleLn.Addr().String()+"\r\nProxy-Authorization: "+c.auth+"\r\n\r\n")
	idleResp, err := http.ReadResponse(bufio.NewReader(idleClient), &http.Request{Method: http.MethodConnect})
	if err != nil || idleResp.StatusCode != http.StatusOK {
		t.Fatalf("idle CONNECT failed: resp=%v err=%v", idleResp, err)
	}

	closeDone := make(chan struct{})
	go func() {
		c.CloseWithRouter(router)
		close(closeDone)
	}()
	select {
	case <-closeDone:
	case <-time.After(3 * time.Second):
		t.Fatal("chain.CloseWithRouter hung with active hijacked CONNECT tunnel")
	}
	// Close waited for bridge goroutines via c.wg; verify activeConns is drained.
	c.connsMu.Lock()
	remaining := len(c.activeConns)
	c.connsMu.Unlock()
	if remaining != 0 {
		t.Fatalf("remaining tracked connections after Close = %d, want 0", remaining)
	}
	_ = beforeCloseGoroutines
}

type fakeWatcher struct {
	ch     chan ipn.Notify
	err    error
	closed atomic.Bool
}

func (f *fakeWatcher) Next() (ipn.Notify, error) {
	n, ok := <-f.ch
	if !ok {
		if f.err != nil {
			return ipn.Notify{}, f.err
		}
		return ipn.Notify{}, io.EOF
	}
	return n, nil
}

func (f *fakeWatcher) Close() error {
	f.closed.Store(true)
	return nil
}

func TestWatchFailsReadinessOnBusErrorAndRaceSafety(t *testing.T) {
	dir := t.TempDir()
	h := &Handler{config: &Config{StateDir: dir}}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	d := &device{
		ctx:       ctx,
		cancel:    cancel,
		ready:     make(chan struct{}),
		watchDone: make(chan struct{}),
	}

	bus := &fakeWatcher{
		ch:  make(chan ipn.Notify, 2),
		err: errors.New("ipn bus disconnected"),
	}
	errMsg := "control unreachable"
	bus.ch <- ipn.Notify{ErrMessage: &errMsg}
	close(bus.ch)

	go h.watch(ctx, d, bus)

	select {
	case <-d.ready:
	case <-time.After(2 * time.Second):
		t.Fatal("device readiness channel was not closed when watcher exited with error")
	}
	if err := d.readinessError(); err == nil || !strings.Contains(err.Error(), "lost Tailscale's status") {
		t.Fatalf("readinessError = %v, want lost Tailscale's status error", err)
	}
	<-d.watchDone
	if !bus.closed.Load() {
		t.Fatal("watcher was not closed on exit")
	}

	// Verify status.json recorded the error cleanly.
	b, err := os.ReadFile(filepath.Join(dir, StatusFile))
	if err != nil {
		t.Fatalf("read status file: %v", err)
	}
	if !strings.Contains(string(b), `"state":"error"`) || !strings.Contains(string(b), errMsg) {
		t.Fatalf("unexpected status.json: %s", string(b))
	}

	// Exercise concurrent domain updates/reads and status updates under -race.
	var wg sync.WaitGroup
	for i := range 8 {
		wg.Add(2)
		go func(i int) {
			defer wg.Done()
			d.setTailnetDomains("headscale.internal", "corp.internal")
			h.setStatus(ctx, Status{State: "signed-in", MagicDNSSuffix: "headscale.internal"})
		}(i)
		go func(i int) {
			defer wg.Done()
			sfx, extra := d.tailnetDomains()
			_ = inTailnet("host.headscale.internal", sfx, extra...)
			_ = h.status()
		}(i)
	}
	wg.Wait()
}
