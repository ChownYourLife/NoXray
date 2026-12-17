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
	"strings"
	"sync"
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

type Status struct {
	State   string `json:"state"`             // "sign-in", "signed-in" or "error"
	URL     string `json:"url,omitempty"`     // for "sign-in"
	Message string `json:"message,omitempty"` // for "error"
}

// How long a connection waits for Tailscale to come up. Signing in takes longer: until then
// connections fail, and work once it's done.
const upTimeout = 30 * time.Second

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

// device is one running tsnet server.
type device struct {
	*tsnet.Server
	cancel context.CancelFunc
	chain  *chain        // nil when it connects by itself
	ready  chan struct{} // closed when signed in, connected and the exit node is set
	suffix string        // the tailnet's MagicDNS domain; set before ready
}

type Handler struct {
	config      *Config
	instance    *core.Instance
	dialerProxy string // the outbound in front of this one
	dns         dns.Client
	policy      policy.Manager

	mu     sync.Mutex
	device *device
	closed bool
}

// up starts Tailscale on the first connection and waits until it can carry traffic.
func (h *Handler) up(ctx context.Context) (*device, error) {
	d, err := h.start()
	if err != nil {
		return nil, err
	}
	ctx, cancel := context.WithTimeout(ctx, upTimeout)
	defer cancel()
	select {
	case <-d.ready:
		return d, nil
	case <-ctx.Done():
		return nil, errors.New("Tailscale isn't connected yet").Base(ctx.Err())
	}
}

func (h *Handler) start() (*device, error) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.closed {
		return nil, errors.New("Tailscale is closed")
	}
	if h.device != nil {
		return h.device, nil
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
		cancel: cancel,
		ready:  make(chan struct{}),
	}
	var err error
	if h.dialerProxy != "" {
		d.chain, err = startChain(h.config.StateDir, func(destination net.Destination) (net.Conn, error) {
			return core.Dial(session.SetForcedOutboundTagToContext(ctx, h.dialerProxy), h.instance, destination)
		})
		if err != nil {
			cancel()
			return nil, errors.New("couldn't start Tailscale behind ", h.dialerProxy).Base(err)
		}
		d.SystemDial = d.chain.DialContext
	}
	if err = d.Start(); err == nil {
		var watcher interface {
			Next() (ipn.Notify, error)
			Close() error
		}
		if lc, e := d.LocalClient(); e != nil {
			err = e
		} else if watcher, err = lc.WatchIPNBus(ctx, ipn.NotifyInitialState); err == nil {
			go h.watch(ctx, d, watcher)
		}
	}
	if err != nil {
		d.close()
		return nil, errors.New("couldn't start Tailscale").Base(err)
	}
	h.device = d
	return d, nil
}

func (d *device) close() error {
	d.cancel()
	err := d.Server.Close()
	if d.chain != nil {
		d.chain.Close(d.Dir)
	}
	return err
}

func (h *Handler) status() (s Status) {
	if b, err := os.ReadFile(filepath.Join(h.config.StateDir, StatusFile)); err == nil {
		json.Unmarshal(b, &s)
	}
	return s
}

func (h *Handler) setStatus(ctx context.Context, s Status) {
	b, _ := json.Marshal(s)
	path := filepath.Join(h.config.StateDir, StatusFile)
	err := os.WriteFile(path+".new", b, 0o600)
	if err == nil {
		err = os.Rename(path+".new", path)
	}
	if err != nil {
		errors.LogErrorInner(ctx, err, "couldn't save Tailscale's status")
	}
}

// watch keeps the status up to date (a device's key can expire while it runs) and finishes the
// setup the first time Tailscale connects.
func (h *Handler) watch(ctx context.Context, d *device, bus interface {
	Next() (ipn.Notify, error)
	Close() error
}) {
	defer bus.Close()
	isReady := false
	for {
		n, err := bus.Next()
		if err != nil {
			if ctx.Err() == nil {
				errors.LogErrorInner(ctx, err, "lost Tailscale's status")
			}
			return
		}
		if n.ErrMessage != nil {
			errors.LogError(ctx, "Tailscale: ", *n.ErrMessage)
			if h.status().State != "signed-in" {
				h.setStatus(ctx, Status{State: "error", Message: *n.ErrMessage})
			}
		}
		if n.BrowseToURL != nil && *n.BrowseToURL != "" {
			errors.LogWarning(ctx, "Tailscale needs you to sign in")
			h.setStatus(ctx, Status{State: "sign-in", URL: *n.BrowseToURL})
		}
		if n.State == nil {
			continue
		}
		switch *n.State {
		case ipn.NeedsMachineAuth:
			errors.LogWarning(ctx, "Tailscale: an admin of your tailnet has to approve this device")
		case ipn.Running:
			h.setStatus(ctx, Status{State: "signed-in"})
			if isReady {
				continue
			}
			if err := h.configure(ctx, d); err != nil {
				errors.LogErrorInner(ctx, err, "couldn't set up Tailscale")
				continue
			}
			isReady = true
			close(d.ready)
		}
	}
}

// configure sets the exit node, and accepts the subnets other devices share.
func (h *Handler) configure(ctx context.Context, d *device) error {
	lc, err := d.LocalClient()
	if err != nil {
		return err
	}
	status, err := lc.Status(ctx)
	if err != nil {
		return err
	}
	if status.CurrentTailnet != nil {
		d.suffix = strings.ToLower(strings.Trim(status.CurrentTailnet.MagicDNSSuffix, "."))
	}
	if d.chain != nil {
		// Mullvad's servers have no relay: their traffic would leave from this network.
		maps.DeleteFunc(status.Peer, func(_ key.NodePublic, p *ipnstate.PeerStatus) bool { return p.Location != nil })
	}
	prefs := ipn.Prefs{RouteAll: true}
	if h.config.ExitNode == "" {
		prefs.ExitNodeID = pickExitNode(status)
	} else if err := prefs.SetExitNodeIP(h.config.ExitNode, status); err != nil {
		// The tailnet still works; what needs the exit node is refused in Process.
		errors.LogErrorInner(ctx, err, "Tailscale can't use the exit node ", h.config.ExitNode)
	}
	_, err = lc.EditPrefs(ctx, &ipn.MaskedPrefs{
		Prefs: prefs, RouteAllSet: true, ExitNodeIDSet: true, ExitNodeIPSet: true, AutoExitNodeSet: true,
	})
	return err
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

// resolve finds the address to dial. Names outside the tailnet go to Xray's DNS, not the system's.
func (h *Handler) resolve(ctx context.Context, d *device, address net.Address) (netip.Addr, error) {
	if address.Family().IsIP() {
		ip, _ := netip.AddrFromSlice(address.IP())
		return ip.Unmap(), nil
	}
	host := strings.ToLower(strings.TrimSuffix(address.Domain(), "."))
	if inTailnet(host, d.suffix) || session.SkipDNSResolveFromContext(ctx) {
		ips, err := d.LookupIP(ctx, "ip", host)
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

func inTailnet(host, suffix string) bool {
	return !strings.Contains(host, ".") || strings.HasSuffix(host, ".ts.net") ||
		suffix != "" && strings.HasSuffix(host, "."+suffix)
}

// Process implements proxy.Outbound.
func (h *Handler) Process(ctx context.Context, link *transport.Link, _ internet.Dialer) error {
	outbounds := session.OutboundsFromContext(ctx)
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
			dialCtx, cancel := context.WithTimeout(ctx, h.policy.ForLevel(0).Timeouts.Handshake)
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
	defer h.mu.Unlock()
	h.closed = true
	if h.device == nil {
		return nil
	}
	err := h.device.close()
	h.device = nil
	return err
}

// magicDNS answers queries sent to 100.100.100.100, which tsnet itself doesn't take.
type magicDNS struct {
	ctx     context.Context
	cancel  context.CancelFunc
	device  *device
	server  net.Destination
	answers chan *buf.Buffer
}

func newMagicDNS(ctx context.Context, d *device, server net.Destination) *magicDNS {
	ctx, cancel := context.WithCancel(ctx)
	return &magicDNS{ctx: ctx, cancel: cancel, device: d, server: server, answers: make(chan *buf.Buffer, 16)}
}

func (m *magicDNS) Close() error {
	m.cancel()
	return nil
}

func (m *magicDNS) WriteMultiBuffer(mb buf.MultiBuffer) error {
	defer buf.ReleaseMulti(mb)
	for _, b := range mb {
		query := append([]byte(nil), b.Bytes()...)
		go func() {
			answer, err := m.device.Sys().DNSManager.Get().Query(m.ctx, query, "udp", netip.MustParseAddrPort("127.0.0.1:0"))
			if err != nil {
				errors.LogInfoInner(m.ctx, err, "MagicDNS didn't answer")
				return
			}
			b := buf.New()
			b.Write(answer)
			b.UDP = &m.server
			select {
			case m.answers <- b:
			case <-m.ctx.Done():
				b.Release()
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
