// Package tailscale is NoXray's Tailscale outbound: a Tailscale device inside Xray (tsnet). It
// reaches the devices of the user's tailnet, and the internet through an exit node.
//
// tool/build_core.sh lays this folder over the Xray-core checkout.
package tailscale

import (
	"context"
	"encoding/json"
	"fmt"
	"maps"
	"net/netip"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/xtls/xray-core/common"
	"github.com/xtls/xray-core/common/buf"
	"github.com/xtls/xray-core/common/errors"
	"github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/common/session"
	"github.com/xtls/xray-core/common/signal"
	"github.com/xtls/xray-core/common/task"
	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/features/dns"
	"github.com/xtls/xray-core/features/policy"
	"github.com/xtls/xray-core/proxy/wireguard"
	"github.com/xtls/xray-core/transport"
	"github.com/xtls/xray-core/transport/internet"
	"tailscale.com/envknob"
	"tailscale.com/ipn"
	"tailscale.com/ipn/ipnstate"
	"tailscale.com/net/tsaddr"
	"tailscale.com/tailcfg"
	"tailscale.com/tsnet"
	"tailscale.com/types/key"
)

// StatusFile, in the state folder, tells NoXray where sign-in stands. It outlives the process.
const StatusFile = "status.json"

// PeerInfo captures a lightweight, JSON-serializable snapshot of a peer for status consumers.
type PeerInfo struct {
	ID             string   `json:"id"`
	HostName       string   `json:"hostName,omitempty"`
	DNSName        string   `json:"dnsName,omitempty"`
	IPs            []string `json:"ips,omitempty"`
	Online         bool     `json:"online"`
	ExitNodeOption bool     `json:"exitNodeOption,omitempty"`
	ExitNode       bool     `json:"exitNode,omitempty"`
	Relay          string   `json:"relay,omitempty"`
	CurAddr        string   `json:"curAddr,omitempty"`
	Direct         bool     `json:"direct,omitempty"`
	KeyExpiry      string   `json:"keyExpiry,omitempty"`
}

// Status is persisted in StatusFile. All fields beyond State/URL/Message are optional (omitempty)
// so existing readers remain backward compatible while richer UIs can inspect peers, exit nodes,
// custom Headscale MagicDNS suffixes, relay/direct status, and key expiry.
type Status struct {
	State          string     `json:"state"`                       // "sign-in", "signed-in" or "error"
	URL            string     `json:"url,omitempty"`               // for "sign-in"
	Message        string     `json:"message,omitempty"`           // for "error"
	MagicDNSSuffix string     `json:"magicDnsSuffix,omitempty"`    // lowercase, trimmed of leading/trailing dots
	KeyExpiry      string     `json:"keyExpiry,omitempty"`         // RFC3339 timestamp of Self.KeyExpiry
	SelfName       string     `json:"selfName,omitempty"`          // Self.HostName or trimmed Self.DNSName
	SelfIPs        []string   `json:"selfIps,omitempty"`           // assigned Tailscale IPs
	ExitNodeID     string     `json:"exitNodeId,omitempty"`        // active exit node stable ID
	ExitNodeName   string     `json:"exitNodeName,omitempty"`      // active exit node display/DNS name
	Relay          string     `json:"relay,omitempty"`             // Self.Relay DERP region code
	Peers          []PeerInfo `json:"peers,omitempty"`             // sorted snapshot of tailnet peers
}

// Timeouts for Tailscale startup, local control operations, DNS lookups, and MagicDNS queries.
const (
	upTimeout         = 30 * time.Second
	configureTimeout  = 15 * time.Second
	dnsLookupTimeout  = 10 * time.Second
	magicDNSTimeout   = 10 * time.Second
	defaultDialTimeout = 15 * time.Second
	maxMagicDNSInFlight = 32
)

func init() {
	// Tailscale would otherwise upload its logs to log.tailscale.com.
	envknob.SetNoLogsNoSupport()
	common.Must(common.RegisterConfig((*Config)(nil), func(ctx context.Context, config interface{}) (interface{}, error) {
		h := &Handler{config: config.(*Config), instance: core.MustFromContext(ctx)}
		if s, _ := session.StreamSettingsFromContext(ctx).(*internet.MemoryStreamConfig); s != nil && s.SocketSettings != nil {
			h.dialerProxy = s.SocketSettings.DialerProxy
		}
		return h, core.RequireFeatures(ctx, func(d dns.Client, p policy.Manager) {
			h.dns = d
			h.policy = p
		})
	}))
}

type ipnWatcher interface {
	Next() (ipn.Notify, error)
	Close() error
}

// device is one running tsnet server.
type device struct {
	*tsnet.Server
	ctx    context.Context
	cancel context.CancelFunc
	chain  *chain // nil when it connects by itself

	ready     chan struct{} // closed once ready or failed permanently
	readyOnce sync.Once
	readyErr  atomic.Pointer[error] // non-nil when startup failed before becoming ready

	suffixMu sync.RWMutex
	suffix   string   // primary MagicDNS domain (lowercase, no leading/trailing dots)
	domains  []string // additional custom/search domains advertised by the control server

	watchDone chan struct{} // closed when the watch goroutine exits
	closeOnce sync.Once
	closeErr  error
}

func (d *device) markReady() {
	d.readyOnce.Do(func() {
		close(d.ready)
	})
}

func (d *device) failReady(err error) {
	if err == nil {
		err = errors.New("Tailscale stopped before becoming ready")
	}
	d.readyOnce.Do(func() {
		d.readyErr.Store(&err)
		close(d.ready)
	})
}

func (d *device) readinessError() error {
	if ep := d.readyErr.Load(); ep != nil {
		return *ep
	}
	return nil
}

func (d *device) setTailnetDomains(suffix string, extra ...string) {
	cleanSuffix := normalizeDomain(suffix)
	cleaned := make([]string, 0, len(extra))
	for _, dom := range extra {
		if norm := normalizeDomain(dom); norm != "" && norm != cleanSuffix && !slices.Contains(cleaned, norm) {
			cleaned = append(cleaned, norm)
		}
	}
	d.suffixMu.Lock()
	d.suffix = cleanSuffix
	d.domains = cleaned
	d.suffixMu.Unlock()
}

func (d *device) tailnetDomains() (string, []string) {
	d.suffixMu.RLock()
	defer d.suffixMu.RUnlock()
	if len(d.domains) == 0 {
		return d.suffix, nil
	}
	out := make([]string, len(d.domains))
	copy(out, d.domains)
	return d.suffix, out
}

func (d *device) close() error {
	d.closeOnce.Do(func() {
		d.failReady(errors.New("Tailscale is closed"))
		d.cancel()
		var serverErr error
		if d.Server != nil {
			serverErr = d.Server.Close()
		}
		if d.chain != nil {
			d.chain.Close()
		}
		if d.watchDone != nil {
			<-d.watchDone
		}
		d.closeErr = serverErr
	})
	return d.closeErr
}

type Handler struct {
	config      *Config
	instance    *core.Instance
	dialerProxy string // the outbound in front of this one
	dns         dns.Client
	policy      policy.Manager

	mu       sync.Mutex
	statusMu sync.Mutex // serializes read-modify-write on status.json
	device   *device
	closed   bool
}

// up starts Tailscale on the first connection and waits until it can carry traffic.
func (h *Handler) up(ctx context.Context) (*device, error) {
	d, err := h.start()
	if err != nil {
		return nil, err
	}
	waitCtx, cancel := context.WithTimeout(ctx, upTimeout)
	defer cancel()
	select {
	case <-d.ready:
		if err := d.readinessError(); err != nil {
			return nil, err
		}
		return d, nil
	case <-d.ctx.Done():
		if err := d.readinessError(); err != nil {
			return nil, err
		}
		return nil, errors.New("Tailscale is closed").Base(d.ctx.Err())
	case <-waitCtx.Done():
		return nil, errors.New("Tailscale isn't connected yet").Base(waitCtx.Err())
	}
}

func (h *Handler) start() (*device, error) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.closed {
		return nil, errors.New("Tailscale is closed")
	}
	if h.device != nil {
		// If a previous start failed permanently (e.g. watcher exited before ready), clean it up and retry.
		select {
		case <-dDone(h.device):
			if h.device.readinessError() != nil {
				old := h.device
				h.device = nil
				go old.close()
			} else {
				return h.device, nil
			}
		default:
			return h.device, nil
		}
	}
	ctx, cancel := context.WithCancel(context.Background())
	d := &device{
		Server: &tsnet.Server{
			Dir:        h.config.StateDir,
			AuthKey:    h.config.AuthKey,
			Hostname:   h.config.Hostname,
			ControlURL: h.config.ControlUrl,
			UserLogf:   func(string, ...any) {}, // says little but the sign-in link, which is private
			Logf: func(format string, args ...any) {
				errors.LogDebug(ctx, "tailscale: ", strings.TrimSpace(fmt.Sprintf(format, args...)))
			},
		},
		ctx:       ctx,
		cancel:    cancel,
		ready:     make(chan struct{}),
		watchDone: make(chan struct{}),
	}
	var err error
	if h.dialerProxy != "" {
		d.chain, err = startChain(ctx, h.config.StateDir, h.config.ControlUrl, func(dialCtx context.Context, destination net.Destination) (net.Conn, error) {
			return core.Dial(session.SetForcedOutboundTagToContext(dialCtx, h.dialerProxy), h.instance, destination)
		})
		if err != nil {
			close(d.watchDone)
			cancel()
			return nil, errors.New("couldn't start Tailscale behind ", h.dialerProxy).Base(err)
		}
		d.SystemDial = d.chain.DialContext
	}
	if err = d.Start(); err == nil {
		var watcher ipnWatcher
		if lc, e := d.LocalClient(); e != nil {
			err = e
		} else if watcher, err = lc.WatchIPNBus(ctx, ipn.NotifyInitialState|ipn.NotifyPeerChanges); err == nil {
			go h.watch(ctx, d, watcher)
		}
	}
	if err != nil {
		close(d.watchDone)
		_ = d.close()
		return nil, errors.New("couldn't start Tailscale").Base(err)
	}
	h.device = d
	return d, nil
}

func dDone(d *device) <-chan struct{} {
	return d.ready
}

func (h *Handler) status() (s Status) {
	h.statusMu.Lock()
	defer h.statusMu.Unlock()
	return h.statusLocked()
}

func (h *Handler) statusLocked() (s Status) {
	if b, err := os.ReadFile(filepath.Join(h.config.StateDir, StatusFile)); err == nil {
		_ = json.Unmarshal(b, &s)
	}
	return s
}

func (h *Handler) setStatus(ctx context.Context, s Status) {
	h.statusMu.Lock()
	defer h.statusMu.Unlock()
	h.setStatusLocked(ctx, s)
}

func (h *Handler) setStatusLocked(ctx context.Context, s Status) {
	b, _ := json.Marshal(s)
	path := filepath.Join(h.config.StateDir, StatusFile)
	tmp := fmt.Sprintf("%s.new.%d", path, time.Now().UnixNano())
	err := os.WriteFile(tmp, b, 0o600)
	if err == nil {
		err = os.Rename(tmp, path)
		if err != nil {
			_ = os.Remove(tmp)
		}
	}
	if err != nil {
		errors.LogErrorInner(ctx, err, "couldn't save Tailscale's status")
	}
}

func (h *Handler) setErrorStatusIfNotSignedIn(ctx context.Context, message string) {
	h.statusMu.Lock()
	defer h.statusMu.Unlock()
	if h.statusLocked().State != "signed-in" {
		h.setStatusLocked(ctx, Status{State: "error", Message: message})
	}
}

// watch keeps the status up to date (a device's key can expire while it runs) and finishes the
// setup the first time Tailscale connects.
func (h *Handler) watch(ctx context.Context, d *device, bus ipnWatcher) {
	defer close(d.watchDone)
	defer bus.Close()
	isReady := false
	for {
		n, err := bus.Next()
		if err != nil {
			if ctx.Err() == nil {
				errors.LogErrorInner(ctx, err, "lost Tailscale's status")
				if !isReady {
					d.failReady(errors.New("lost Tailscale's status before ready").Base(err))
				}
			} else if !isReady {
				d.failReady(errors.New("Tailscale stopped").Base(ctx.Err()))
			}
			return
		}
		if n.ErrMessage != nil && *n.ErrMessage != "" {
			errors.LogError(ctx, "Tailscale: ", *n.ErrMessage)
			h.setErrorStatusIfNotSignedIn(ctx, *n.ErrMessage)
		}
		if n.BrowseToURL != nil && *n.BrowseToURL != "" {
			errors.LogWarning(ctx, "Tailscale needs you to sign in")
			h.setStatus(ctx, Status{State: "sign-in", URL: *n.BrowseToURL})
		}
		if isReady && (n.SelfChange != nil || len(n.PeersChanged) > 0 || len(n.PeersRemoved) > 0) {
			h.refreshSnapshot(ctx, d)
		}
		if n.State == nil {
			continue
		}
		switch *n.State {
		case ipn.NeedsMachineAuth:
			errors.LogWarning(ctx, "Tailscale: an admin of your tailnet has to approve this device")
		case ipn.Stopped:
			if !isReady {
				d.failReady(errors.New("Tailscale stopped before connecting"))
			}
		case ipn.Running:
			if isReady {
				h.refreshSnapshot(ctx, d)
				continue
			}
			cfgCtx, cfgCancel := context.WithTimeout(ctx, configureTimeout)
			snap, err := h.configure(cfgCtx, d)
			cfgCancel()
			if err != nil {
				errors.LogErrorInner(ctx, err, "couldn't set up Tailscale")
				// Record signed-in state without marking ready so callers don't think configure succeeded;
				// if the error persists on retries, waitCtx in up() bounds the wait.
				h.setStatus(ctx, Status{State: "signed-in"})
				continue
			}
			h.setStatus(ctx, snap)
			isReady = true
			d.markReady()
		}
	}
}

func (h *Handler) refreshSnapshot(ctx context.Context, d *device) {
	snapCtx, cancel := context.WithTimeout(ctx, configureTimeout)
	defer cancel()
	lc, err := d.LocalClient()
	if err != nil {
		return
	}
	st, err := lc.Status(snapCtx)
	if err != nil {
		return
	}
	h.updateTailnetDomains(snapCtx, d, st)
	h.setStatus(ctx, buildSignedInStatus(st, d))
}

func (h *Handler) updateTailnetDomains(ctx context.Context, d *device, st *ipnstate.Status) {
	suffix := ""
	if st != nil {
		if st.CurrentTailnet != nil {
			suffix = st.CurrentTailnet.MagicDNSSuffix
		}
		if suffix == "" {
			suffix = st.MagicDNSSuffix
		}
	}
	var extra []string
	if lc, err := d.LocalClient(); err == nil {
		if dnsCfg, err := lc.DNSConfig(ctx); err == nil && dnsCfg != nil {
			extra = dnsCfg.Domains
		}
	}
	d.setTailnetDomains(suffix, extra...)
}

func buildSignedInStatus(st *ipnstate.Status, d *device) Status {
	out := Status{State: "signed-in"}
	if st == nil {
		return out
	}
	suffix := ""
	if st.CurrentTailnet != nil {
		suffix = normalizeDomain(st.CurrentTailnet.MagicDNSSuffix)
	}
	if suffix == "" {
		suffix = normalizeDomain(st.MagicDNSSuffix)
	}
	if suffix == "" && d != nil {
		suffix, _ = d.tailnetDomains()
	}
	out.MagicDNSSuffix = suffix

	for _, ip := range st.TailscaleIPs {
		out.SelfIPs = append(out.SelfIPs, ip.String())
	}
	if st.Self != nil {
		if st.Self.HostName != "" {
			out.SelfName = st.Self.HostName
		} else {
			out.SelfName = strings.TrimSuffix(st.Self.DNSName, ".")
		}
		out.Relay = st.Self.Relay
		if st.Self.KeyExpiry != nil && !st.Self.KeyExpiry.IsZero() {
			out.KeyExpiry = st.Self.KeyExpiry.UTC().Format(time.RFC3339)
		}
	}
	if st.ExitNodeStatus != nil {
		out.ExitNodeID = string(st.ExitNodeStatus.ID)
	}

	peers := make([]PeerInfo, 0, len(st.Peer))
	for _, p := range st.Peer {
		if p == nil {
			continue
		}
		if d != nil && d.chain != nil && p.Location != nil {
			continue
		}
		info := PeerInfo{
			ID:             string(p.ID),
			HostName:       p.HostName,
			DNSName:        strings.TrimSuffix(p.DNSName, "."),
			Online:         p.Online,
			ExitNodeOption: p.ExitNodeOption,
			ExitNode:       p.ExitNode,
			Relay:          p.Relay,
			CurAddr:        p.CurAddr,
			Direct:         p.CurAddr != "",
		}
		for _, ip := range p.TailscaleIPs {
			info.IPs = append(info.IPs, ip.String())
		}
		if p.KeyExpiry != nil && !p.KeyExpiry.IsZero() {
			info.KeyExpiry = p.KeyExpiry.UTC().Format(time.RFC3339)
		}
		if p.ExitNode || (out.ExitNodeID != "" && string(p.ID) == out.ExitNodeID) {
			out.ExitNodeID = string(p.ID)
			if info.DNSName != "" {
				out.ExitNodeName = info.DNSName
			} else if info.HostName != "" {
				out.ExitNodeName = info.HostName
			}
		}
		peers = append(peers, info)
	}
	slices.SortFunc(peers, func(a, b PeerInfo) int {
		if c := strings.Compare(a.DNSName, b.DNSName); c != 0 {
			return c
		}
		if c := strings.Compare(a.HostName, b.HostName); c != 0 {
			return c
		}
		return strings.Compare(a.ID, b.ID)
	})
	out.Peers = peers
	return out
}

// configure sets the exit node, and accepts the subnets other devices share.
func (h *Handler) configure(ctx context.Context, d *device) (Status, error) {
	lc, err := d.LocalClient()
	if err != nil {
		return Status{}, err
	}
	status, err := lc.Status(ctx)
	if err != nil {
		return Status{}, err
	}
	h.updateTailnetDomains(ctx, d, status)

	// Clone peer map before mutating when filtering out Mullvad peers on chained devices.
	filteredStatus := *status
	if d.chain != nil && status.Peer != nil {
		filteredStatus.Peer = maps.Clone(status.Peer)
		// Mullvad's servers have no relay: their traffic would leave from this network.
		maps.DeleteFunc(filteredStatus.Peer, func(_ key.NodePublic, p *ipnstate.PeerStatus) bool { return p.Location != nil })
	}
	prefs := ipn.Prefs{RouteAll: true}
	if h.config.ExitNode == "" {
		prefs.ExitNodeID = pickExitNode(&filteredStatus)
	} else if err := prefs.SetExitNodeIP(h.config.ExitNode, &filteredStatus); err != nil {
		// The tailnet still works; what needs the exit node is refused in Process.
		errors.LogErrorInner(ctx, err, "Tailscale can't use the exit node ", h.config.ExitNode)
	}
	_, err = lc.EditPrefs(ctx, &ipn.MaskedPrefs{
		Prefs: prefs, RouteAllSet: true, ExitNodeIDSet: true, ExitNodeIPSet: true, AutoExitNodeSet: true,
	})
	if err != nil {
		return Status{}, err
	}
	// Re-fetch status after EditPrefs so ExitNodeStatus/Peer.ExitNode reflect the selected exit node.
	if updated, err := lc.Status(ctx); err == nil {
		status = updated
	}
	return buildSignedInStatus(status, d), nil
}

// pickExitNode takes the first online exit node by name: the user's own devices before Mullvad's
// servers, which have a location. (Tailscale's "auto:any" needs a right that tailnets may not grant.)
func pickExitNode(status *ipnstate.Status) tailcfg.StableNodeID {
	var best *ipnstate.PeerStatus
	for _, p := range status.Peer {
		if !p.ExitNodeOption || !p.Online {
			continue
		}
		if best == nil || (p.Location == nil) && best.Location != nil ||
			(p.Location == nil) == (best.Location == nil) && p.DNSName < best.DNSName {
			best = p
		}
	}
	if best == nil {
		return ""
	}
	return best.ID
}

func normalizeDomain(domain string) string {
	return strings.ToLower(strings.Trim(strings.TrimSpace(domain), "."))
}

// resolve finds the address to dial. Names outside the tailnet go to Xray's DNS, not the system's.
func (h *Handler) resolve(ctx context.Context, d *device, address net.Address) (netip.Addr, error) {
	if address.Family().IsIP() {
		ip, _ := netip.AddrFromSlice(address.IP())
		return ip.Unmap(), nil
	}
	host := normalizeDomain(address.Domain())
	suffix, extraDomains := d.tailnetDomains()
	if inTailnet(host, suffix, extraDomains...) || session.SkipDNSResolveFromContext(ctx) {
		lookupCtx, cancel := context.WithTimeout(ctx, dnsLookupTimeout)
		defer cancel()
		ips, err := d.LookupIP(lookupCtx, "ip", host)
		if err != nil {
			return netip.Addr{}, err
		}
		for _, ip := range ips {
			if ip.Is4() {
				return ip, nil
			}
		}
		if len(ips) == 0 {
			return netip.Addr{}, dns.ErrEmptyResponse
		}
		return ips[0], nil
	}
	if h.dns == nil {
		return netip.Addr{}, errors.New("Xray DNS client unavailable")
	}
	ips, _, err := h.dns.LookupIP(host, dns.IPOption{IPv4Enable: true})
	if err != nil {
		return netip.Addr{}, err
	}
	if len(ips) == 0 {
		return netip.Addr{}, dns.ErrEmptyResponse
	}
	ip, _ := netip.AddrFromSlice(ips[0])
	return ip.Unmap(), nil
}

// inTailnet reports whether host should be resolved via Tailscale's MagicDNS.
// It handles bare machine names, the tailnet's advertised MagicDNS suffix (including custom
// Headscale domains such as "example.internal"), any additional tailnet search domains, and
// standard ".ts.net" names.
func inTailnet(host, suffix string, extraDomains ...string) bool {
	host = normalizeDomain(host)
	if host == "" {
		return false
	}
	if !strings.Contains(host, ".") {
		return true
	}
	if hasDomainSuffix(host, suffix) {
		return true
	}
	for _, dom := range extraDomains {
		if hasDomainSuffix(host, dom) {
			return true
		}
	}
	// Only default to ts.net when no custom suffix was advertised or when the host explicitly ends in ts.net.
	return hasDomainSuffix(host, "ts.net")
}

func hasDomainSuffix(host, suffix string) bool {
	suffix = normalizeDomain(suffix)
	if suffix == "" {
		return false
	}
	return host == suffix || strings.HasSuffix(host, "."+suffix)
}

func (h *Handler) handshakeTimeout() time.Duration {
	if h.policy != nil {
		if d := h.policy.ForLevel(0).Timeouts.Handshake; d > 0 {
			return d
		}
	}
	return defaultDialTimeout
}

// Process implements proxy.Outbound.
func (h *Handler) Process(ctx context.Context, link *transport.Link, _ internet.Dialer) error {
	outbounds := session.OutboundsFromContext(ctx)
	if len(outbounds) == 0 {
		return errors.New("target not specified")
	}
	ob := outbounds[len(outbounds)-1]
	if !ob.Target.IsValid() {
		return errors.New("target not specified")
	}
	ob.Name = "tailscale"
	ob.CanSpliceCopy = 3

	d, err := h.up(ctx)
	if err != nil {
		return err
	}
	ip, err := h.resolve(ctx, d, ob.Target.Address)
	if err != nil {
		return errors.New("couldn't find ", ob.Target.Address).Base(err)
	}
	target := netip.AddrPortFrom(ip, uint16(ob.Target.Port))

	var conn interface{ Close() error }
	var reader buf.Reader
	var writer buf.Writer
	if ob.Target.Network == net.Network_UDP && target.Port() == 53 && ip == tsaddr.TailscaleServiceIP() {
		c := newMagicDNS(ctx, d, ob.Target)
		conn, reader, writer = c, c, c
	} else {
		// tsnet dials addresses it has no route for outside the tailnet: that would go around the VPN.
		if !d.Sys().Dialer.Get().UseNetstackForIP(ip) {
			return errors.New(ip, " isn't in your tailnet, and there is no exit node for it")
		}
		if ob.Target.Network == net.Network_TCP {
			dialCtx, cancel := context.WithTimeout(ctx, h.handshakeTimeout())
			c, err := d.Dial(dialCtx, "tcp", target.String())
			cancel()
			if err != nil {
				return errors.New("failed to connect to ", target).Base(err)
			}
			conn, reader, writer = c, buf.NewReader(c), buf.NewWriter(c)
		} else {
			self, self6 := d.TailscaleIPs()
			if ip.Is6() {
				self = self6
			}
			if !self.IsValid() {
				return errors.New("Tailscale has no address for ", ip)
			}
			c, err := d.ListenPacket("udp", netip.AddrPortFrom(self, 0).String())
			if err != nil {
				return errors.New("failed to open a UDP socket").Base(err)
			}
			udp := &wireguard.UDPConnClient{PacketConn: c, Dest: net.UDPDestination(net.IPAddress(ip.AsSlice()), ob.Target.Port).RawNetAddr().(*net.UDPAddr)}
			conn, reader, writer = c, udp, udp
		}
	}
	defer conn.Close()

	timeouts := h.policy.ForLevel(0).Timeouts
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	stopOnDeviceClose := context.AfterFunc(d.ctx, cancel)
	defer stopOnDeviceClose()
	timer := signal.CancelAfterInactivity(ctx, cancel, timeouts.ConnectionIdle)
	request := func() error {
		defer timer.SetTimeout(timeouts.DownlinkOnly)
		return buf.Copy(link.Reader, writer, buf.UpdateActivity(timer))
	}
	response := func() error {
		defer timer.SetTimeout(timeouts.UplinkOnly)
		return buf.Copy(reader, link.Writer, buf.UpdateActivity(timer))
	}
	if err := task.Run(ctx, request, task.OnSuccess(response, task.Close(link.Writer))); err != nil {
		common.Interrupt(link.Reader)
		common.Interrupt(link.Writer)
		return errors.New("connection ends").Base(err)
	}
	return nil
}

// Close implements common.Closable.
func (h *Handler) Close() error {
	h.mu.Lock()
	h.closed = true
	d := h.device
	h.device = nil
	h.mu.Unlock()
	if d == nil {
		return nil
	}
	return d.close()
}

// magicDNS answers queries sent to 100.100.100.100, which tsnet itself doesn't take.
type magicDNS struct {
	ctx       context.Context
	cancel    context.CancelFunc
	device    *device
	server    net.Destination
	answers   chan *buf.Buffer
	sem       chan struct{}
	wg        sync.WaitGroup
	closeOnce sync.Once
}

func newMagicDNS(ctx context.Context, d *device, server net.Destination) *magicDNS {
	ctx, cancel := context.WithCancel(ctx)
	return &magicDNS{
		ctx:     ctx,
		cancel:  cancel,
		device:  d,
		server:  server,
		answers: make(chan *buf.Buffer, 16),
		sem:     make(chan struct{}, maxMagicDNSInFlight),
	}
}

func (m *magicDNS) Close() error {
	m.closeOnce.Do(func() {
		m.cancel()
		m.wg.Wait()
		for {
			select {
			case b := <-m.answers:
				b.Release()
			default:
				return
			}
		}
	})
	return nil
}

func (m *magicDNS) WriteMultiBuffer(mb buf.MultiBuffer) error {
	defer buf.ReleaseMulti(mb)
	for _, b := range mb {
		query := append([]byte(nil), b.Bytes()...)
		select {
		case m.sem <- struct{}{}:
		case <-m.ctx.Done():
			return m.ctx.Err()
		}
		m.wg.Add(1)
		go func() {
			defer m.wg.Done()
			defer func() { <-m.sem }()
			qCtx, qCancel := context.WithTimeout(m.ctx, magicDNSTimeout)
			answer, err := m.device.Sys().DNSManager.Get().Query(qCtx, query, "udp", netip.MustParseAddrPort("127.0.0.1:0"))
			qCancel()
			if err != nil {
				errors.LogInfoInner(m.ctx, err, "MagicDNS didn't answer")
				return
			}
			resp := buf.New()
			resp.Write(answer)
			resp.UDP = &m.server
			select {
			case m.answers <- resp:
			case <-m.ctx.Done():
				resp.Release()
			}
		}()
	}
	return nil
}

func (m *magicDNS) ReadMultiBuffer() (buf.MultiBuffer, error) {
	select {
	case b := <-m.answers:
		return buf.MultiBuffer{b}, nil
	case <-m.ctx.Done():
		return nil, m.ctx.Err()
	}
}
