package main

import (
	"bytes"
	"context"
	"errors"
	"io"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"strconv"
	"strings"
	"time"

	"github.com/miekg/dns"
)

// Ping measures the router-to-server TCP handshake. Unlike a delay test it
// never starts a core, sends application data, or updates stored latency.
type pingResult struct {
	MS      int64  `json:"ms,omitempty"`
	Failure string `json:"failure,omitempty"`
}

type pingDial func(context.Context, netip.AddrPort) (net.Conn, error)

func dialPing(ctx context.Context, endpoint netip.AddrPort) (net.Conn, error) {
	d := net.Dialer{Control: markPingSocket}
	return d.DialContext(ctx, "tcp", endpoint.String())
}

func directPing(ctx context.Context, node Node, settings DNSSettings, dial pingDial) pingResult {
	switch strings.ToLower(node.Proto) {
	case "wireguard", "tailscale", "hysteria", "hysteria2", "tuic":
		return pingResult{Failure: "unsupported"}
	}
	switch strings.ToLower(node.Transport.Network) {
	case "kcp", "mkcp", "udp", "quic", "h3", "hysteria":
		return pingResult{Failure: "unsupported"}
	}
	host := strings.TrimSpace(node.Address)
	if host == "" || node.Port < 1 || node.Port > 65535 || IsNoticeNode(node.Name) {
		return pingResult{Failure: "unsupported"}
	}
	ip, err := netip.ParseAddr(strings.TrimSuffix(strings.TrimPrefix(host, "["), "]"))
	if err != nil {
		ip, err = pingResolve(ctx, host, settings, dial)
		if err != nil {
			return pingResult{Failure: "dns"}
		}
	}
	if !ip.IsValid() || ip.Zone() != "" || !ip.Unmap().IsGlobalUnicast() {
		return pingResult{Failure: "unsupported"}
	}
	start := time.Now()
	conn, err := dial(ctx, netip.AddrPortFrom(ip.Unmap(), uint16(node.Port)))
	elapsed := time.Since(start)
	if err != nil {
		if errors.Is(err, context.DeadlineExceeded) {
			return pingResult{Failure: "timeout"}
		}
		return pingResult{Failure: "failed"}
	}
	conn.Close()
	return pingResult{MS: max(1, elapsed.Round(time.Millisecond).Milliseconds())}
}

// Use exact static mappings or the configured bootstrap DoH server. Both
// connections take numeric endpoints, with no system DNS or HTTP proxy.
func pingResolve(ctx context.Context, host string, settings DNSSettings, dial pingDial) (netip.Addr, error) {
	var zero netip.Addr
	noIP := errors.New("no compatible direct address")
	static := func(name string) (netip.Addr, bool) {
		for key, value := range parseHosts(settings.Hosts) {
			if !strings.EqualFold(strings.TrimPrefix(key, "full:"), strings.TrimSuffix(name, ".")) {
				continue
			}
			values, ok := value.([]string)
			if !ok {
				values = []string{value.(string)}
			}
			for _, raw := range values {
				ip, err := netip.ParseAddr(raw)
				if err == nil && (settings.QueryStrategy == "UseIP" || ip.Unmap().Is6() == (settings.QueryStrategy == "UseIPv6")) {
					return ip, true
				}
			}
			return zero, true
		}
		return zero, false
	}
	if ip, found := static(host); found {
		return ip, nil
	}
	_, direct, err := dnsEndpoints(settings, false)
	if err != nil {
		return zero, err
	}
	endpoint := dohURL(direct)
	if endpoint == "" {
		return zero, noIP
	}
	u, err := url.Parse(endpoint)
	if err != nil {
		return zero, err
	}
	resolver, err := netip.ParseAddr(u.Hostname())
	if err != nil {
		resolver, _ = static(u.Hostname())
	}
	if !resolver.IsValid() {
		return zero, noIP
	}
	port := 443
	if u.Port() != "" {
		port, _ = strconv.Atoi(u.Port())
	} // validated by dnsEndpoints
	// Bind dials to the probe lifetime even when net/http detaches a dial.
	transport := &http.Transport{DialContext: func(_ context.Context, _, _ string) (net.Conn, error) {
		return dial(ctx, netip.AddrPortFrom(resolver, uint16(port)))
	}}
	defer transport.CloseIdleConnections()
	client := &http.Client{Transport: transport, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	types := []uint16{dns.TypeA}
	switch settings.QueryStrategy {
	case "UseIPv6":
		types = []uint16{dns.TypeAAAA}
	case "UseIP":
		types = append(types, dns.TypeAAAA)
	}
	for _, typ := range types {
		query := new(dns.Msg).SetQuestion(dns.Fqdn(host), typ)
		wire, err := query.Pack()
		if err != nil {
			return zero, err
		}
		req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(wire))
		if err != nil {
			return zero, err
		}
		req.Header.Set("Accept", "application/dns-message")
		req.Header.Set("Content-Type", "application/dns-message")
		resp, err := client.Do(req)
		if err != nil {
			return zero, err
		}
		body, err := io.ReadAll(io.LimitReader(resp.Body, 65536))
		resp.Body.Close()
		var msg dns.Msg
		if err != nil || resp.StatusCode != http.StatusOK || msg.Unpack(body) != nil ||
			!msg.Response || msg.Id != query.Id || msg.Rcode != dns.RcodeSuccess ||
			len(msg.Question) != 1 || msg.Question[0] != query.Question[0] {
			return zero, noIP
		}
		name := query.Question[0].Name
		for _, rr := range msg.Answer {
			if !strings.EqualFold(rr.Header().Name, name) {
				continue
			}
			switch a := rr.(type) {
			case *dns.CNAME:
				name = a.Target
			case *dns.A:
				if typ == dns.TypeA {
					return netip.ParseAddr(a.A.String())
				}
			case *dns.AAAA:
				if typ == dns.TypeAAAA {
					return netip.ParseAddr(a.AAAA.String())
				}
			}
		}
	}
	return zero, noIP
}

func pingHandler(engine *Engine, dial pingDial) http.HandlerFunc {
	slots := make(chan struct{}, 4)
	return func(w http.ResponseWriter, r *http.Request) {
		select {
		case slots <- struct{}{}:
			defer func() { <-slots }()
		case <-r.Context().Done():
			return
		}
		engine.mu.Lock()
		locked := engine.lockdown && !engine.connected
		engine.mu.Unlock()
		if locked {
			writeJSON(w, http.StatusOK, pingResult{Failure: "locked"})
			return
		}
		st := engine.store.Snapshot()
		for _, node := range st.Nodes {
			if node.ID == r.PathValue("id") {
				ctx, cancel := context.WithTimeout(r.Context(), time.Duration(clampInt(st.Settings.LatencyTimeout, 1, 60))*time.Second)
				defer cancel()
				writeJSON(w, http.StatusOK, directPing(ctx, node, st.Settings.DNS, dial))
				return
			}
		}
		writeError(w, http.StatusNotFound, errors.New("server not found"))
	}
}
