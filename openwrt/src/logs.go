package main

import (
	"net/netip"
	"os"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	xlog "github.com/xtls/xray-core/common/log"
	"github.com/xtls/xray-core/common/serial"
)

type LogEntry struct {
	Time    int64  `json:"time"`
	Level   string `json:"level"`
	Source  string `json:"source"` // "xray" | "daemon"
	Message string `json:"message"`
}

type ConnectionEntry struct {
	Time       int64  `json:"time"`
	Network    string `json:"network"`
	Host       string `json:"host"`
	RawIP      string `json:"rawIp,omitempty"`
	Port       int    `json:"port"`
	Inbound    string `json:"inbound"`
	Outbound   string `json:"outbound"`
	SourceIP   string `json:"sourceIp,omitempty"`
	SourceHost string `json:"sourceHost,omitempty"` // resolved LAN hostname
}

type LANDevice struct {
	IP       string `json:"ip"`
	MAC      string `json:"mac"`
	Hostname string `json:"hostname"`
}

// DnsCache maps resolved IPs back to domain names from Xray's dnsLog output.
type DnsCache struct {
	maxIPs  int
	ipToDom map[string]string
	ipOrder []string
}

func NewDnsCache() *DnsCache {
	return &DnsCache{
		maxIPs:  1024,
		ipToDom: map[string]string{},
	}
}

var dnsLogLineRe = regexp.MustCompile(`(?:got answer:|cache HIT:|cache OPTIMISTE:)\s+(\S+)\s+->\s+\[([^\]]*)\]`)

func (c *DnsCache) RecordFromLine(line string) {
	m := dnsLogLineRe.FindStringSubmatch(line)
	if len(m) < 3 {
		return
	}
	domain := strings.TrimRight(strings.ToLower(strings.TrimSpace(m[1])), ".")
	if domain == "" {
		return
	}
	if _, err := netip.ParseAddr(domain); err == nil {
		return
	}
	rawIPs := strings.FieldsFunc(m[2], func(r rune) bool { return r == ' ' || r == ',' || r == '\t' })
	for _, raw := range rawIPs {
		addr, err := netip.ParseAddr(strings.TrimSpace(raw))
		if err != nil {
			continue
		}
		ip := addr.String()
		if _, exists := c.ipToDom[ip]; !exists {
			c.ipOrder = append(c.ipOrder, ip)
		}
		c.ipToDom[ip] = domain
		if len(c.ipOrder) > c.maxIPs {
			delete(c.ipToDom, c.ipOrder[0])
			c.ipOrder = c.ipOrder[1:]
		}
	}
}

func (c *DnsCache) Lookup(ip string) string {
	addr, err := netip.ParseAddr(strings.TrimSpace(ip))
	if err != nil {
		return ""
	}
	return c.ipToDom[addr.String()]
}

// LogHub captures Xray general + access logs in-memory with zero disk writes.
type LogHub struct {
	mu          sync.Mutex
	severity    xlog.Severity
	sevAtomic   atomic.Int32
	logs        ring[LogEntry]
	connections ring[ConnectionEntry]
	access      atomic.Bool
	dns         *DnsCache
	lanNames    map[string]string
	lanUpdated  time.Time
}

func NewLogHub() *LogHub {
	h := &LogHub{
		severity:    xlog.Severity_Warning,
		logs:        ring[LogEntry]{limit: 1000},
		connections: ring[ConnectionEntry]{limit: 500},
		dns:         NewDnsCache(),
		lanNames:    map[string]string{},
	}
	h.access.Store(true)
	h.sevAtomic.Store(int32(xlog.Severity_Warning))
	return h
}

func (h *LogHub) SetAccess(enabled bool) {
	h.mu.Lock()
	defer h.mu.Unlock()
	h.access.Store(enabled)
	if !enabled {
		h.connections.reset()
		h.dns = NewDnsCache()
	}
}

func (h *LogHub) SetLevel(level string) {
	h.mu.Lock()
	defer h.mu.Unlock()
	switch strings.ToLower(strings.TrimSpace(level)) {
	case "debug":
		h.severity = xlog.Severity_Debug
	case "info":
		h.severity = xlog.Severity_Info
	case "warning":
		h.severity = xlog.Severity_Warning
	case "error":
		h.severity = xlog.Severity_Error
	case "none":
		h.severity = xlog.Severity_Unknown
	default:
		h.severity = xlog.Severity_Warning
	}
	h.sevAtomic.Store(int32(h.severity))
}

func (h *LogHub) Severity() xlog.Severity {
	h.mu.Lock()
	defer h.mu.Unlock()
	return h.severity
}

func (h *LogHub) AddDaemon(level, msg string) {
	h.mu.Lock()
	defer h.mu.Unlock()
	h.appendLogLocked(LogEntry{
		Time:    time.Now().Unix(),
		Level:   level,
		Source:  "daemon",
		Message: msg,
	})
}

func (h *LogHub) Handle(msg xlog.Message) {
	switch m := msg.(type) {
	case *xlog.AccessMessage:
		if !h.access.Load() {
			return
		}
		entry, ok := h.parseAccessMessage(m)
		if !ok {
			return
		}
		h.mu.Lock()
		if !h.access.Load() {
			h.mu.Unlock()
			return
		}
		if entry.RawIP == "" {
			if resolved := h.dns.Lookup(entry.Host); resolved != "" {
				entry.RawIP = entry.Host
				entry.Host = resolved
			}
		}
		if entry.SourceIP != "" {
			entry.SourceHost = h.lookupLANNameLocked(entry.SourceIP)
		}
		h.connections.add(entry)
		h.mu.Unlock()

	case *xlog.GeneralMessage:
		sev := xlog.Severity(h.sevAtomic.Load())
		if m.Severity > sev && (m.Severity != xlog.Severity_Info || !h.access.Load()) {
			return
		}
		text := serial.ToString(m.Content)
		isDNSLine := strings.Contains(text, "-> [")
		wantLog := sev != xlog.Severity_Unknown && m.Severity <= sev
		if !isDNSLine && !wantLog {
			return
		}
		h.mu.Lock()
		if isDNSLine && h.access.Load() {
			h.dns.RecordFromLine(text)
		}
		if wantLog {
			h.appendLogLocked(LogEntry{
				Time:    time.Now().Unix(),
				Level:   strings.ToLower(m.Severity.String()),
				Source:  "xray",
				Message: text,
			})
		}
		h.mu.Unlock()

	default:
		sev := xlog.Severity(h.sevAtomic.Load())
		text := msg.String()
		isDNSLine := strings.Contains(text, "-> [")
		wantLog := sev >= xlog.Severity_Info
		if !isDNSLine && !wantLog {
			return
		}
		h.mu.Lock()
		if isDNSLine && h.access.Load() {
			h.dns.RecordFromLine(text)
		}
		if wantLog {
			h.appendLogLocked(LogEntry{
				Time:    time.Now().Unix(),
				Level:   "info",
				Source:  "xray",
				Message: text,
			})
		}
		h.mu.Unlock()
	}
}

func (h *LogHub) appendLogLocked(e LogEntry) {
	h.logs.add(e)
}

func (h *LogHub) parseAccessMessage(m *xlog.AccessMessage) (ConnectionEntry, bool) {
	from := strings.TrimSpace(serial.ToString(m.From))
	if from == "" || strings.EqualFold(from, "DNS") {
		return ConnectionEntry{}, false
	}
	to := strings.TrimSpace(serial.ToString(m.To))
	if to == "" {
		return ConnectionEntry{}, false
	}

	netName := "tcp"
	dest := to
	if strings.HasPrefix(dest, "tcp:") {
		netName = "tcp"
		dest = dest[4:]
	} else if strings.HasPrefix(dest, "udp:") {
		netName = "udp"
		dest = dest[4:]
	}
	dest = strings.TrimPrefix(dest, "//")
	host, portStr := splitHostPort(dest)
	host = strings.Trim(host, "[]")
	port, _ := strconv.Atoi(portStr)
	if host == "" {
		return ConnectionEntry{}, false
	}

	srcIP, _ := splitHostPort(from)
	srcIP = strings.Trim(srcIP, "[]")

	inbound := ""
	outbound := ""
	detour := strings.TrimSpace(m.Detour)
	if detour != "" {
		for _, sep := range []string{"==>", ">>", "->"} {
			if idx := strings.LastIndex(detour, sep); idx >= 0 {
				outbound = strings.TrimSpace(detour[idx+len(sep):])
				if firstIdx := strings.Index(detour, sep); firstIdx >= 0 {
					inbound = strings.TrimSpace(detour[:firstIdx])
				}
				break
			}
		}
		if outbound == "" {
			outbound = detour
		}
	}
	if m.Status == xlog.AccessRejected {
		outbound = "rejected"
	}

	return ConnectionEntry{
		Time:     time.Now().Unix(),
		Network:  netName,
		Host:     host,
		Port:     port,
		Inbound:  inbound,
		Outbound: outbound,
		SourceIP: srcIP,
	}, true
}

func (h *LogHub) lookupLANNameLocked(ip string) string {
	if time.Since(h.lanUpdated) > 15*time.Second {
		names := map[string]string{}
		for _, d := range ReadLANDevices() {
			if d.Hostname != "" && d.Hostname != "*" {
				names[d.IP] = d.Hostname
			}
		}
		h.lanNames = names
		h.lanUpdated = time.Now()
	}
	return h.lanNames[ip]
}

func (h *LogHub) Connections() []ConnectionEntry {
	h.mu.Lock()
	defer h.mu.Unlock()
	return h.connections.snapshot(true)
}

func (h *LogHub) ClearConnections() {
	h.mu.Lock()
	defer h.mu.Unlock()
	h.connections.reset()
}

func (h *LogHub) Logs() []LogEntry {
	h.mu.Lock()
	defer h.mu.Unlock()
	return h.logs.snapshot(false)
}

func (h *LogHub) ClearLogs() {
	h.mu.Lock()
	defer h.mu.Unlock()
	h.logs.reset()
}

// Overwrite one slot per event. Copy in display order only when the UI reads.
type ring[T any] struct {
	items       []T
	next, limit int
}

func (r *ring[T]) add(item T) {
	if len(r.items) < r.limit {
		r.items = append(r.items, item)
		return
	}
	r.items[r.next] = item
	r.next = (r.next + 1) % r.limit
}

func (r *ring[T]) snapshot(reverse bool) []T {
	out := make([]T, len(r.items))
	for i := range out {
		j := i
		if reverse {
			j = len(out) - 1 - i
		}
		out[j] = r.items[(r.next+i)%len(out)]
	}
	return out
}

func (r *ring[T]) reset() {
	clear(r.items)
	r.items = r.items[:0]
	r.next = 0
}

func appendBounded[T any](slice []T, item T, maxLen int) []T {
	if len(slice) >= maxLen {
		copy(slice, slice[1:])
		slice[len(slice)-1] = item
		return slice
	}
	return append(slice, item)
}

// ReadLANDevices reads OpenWrt DHCP leases and ARP neighbors without failing on non-Linux hosts.
func ReadLANDevices() []LANDevice {
	byIP := map[string]*LANDevice{}
	var order []string
	ensure := func(ip string) *LANDevice {
		if d, ok := byIP[ip]; ok {
			return d
		}
		d := &LANDevice{IP: ip}
		byIP[ip] = d
		order = append(order, ip)
		return d
	}

	if data, err := os.ReadFile("/tmp/dhcp.leases"); err == nil {
		for _, line := range strings.Split(string(data), "\n") {
			fields := strings.Fields(line)
			if len(fields) < 4 {
				continue
			}
			mac, ip, host := fields[1], fields[2], fields[3]
			if _, err := netip.ParseAddr(ip); err != nil {
				continue
			}
			d := ensure(ip)
			d.MAC = strings.ToUpper(mac)
			if host != "*" {
				d.Hostname = host
			}
		}
	}

	if data, err := os.ReadFile("/proc/net/arp"); err == nil {
		lines := strings.Split(string(data), "\n")
		for i, line := range lines {
			if i == 0 {
				continue
			}
			fields := strings.Fields(line)
			if len(fields) < 4 {
				continue
			}
			ip, flags, mac := fields[0], fields[2], fields[3]
			if flags == "0x0" || mac == "00:00:00:00:00:00" {
				continue
			}
			if _, err := netip.ParseAddr(ip); err != nil {
				continue
			}
			d := ensure(ip)
			if d.MAC == "" {
				d.MAC = strings.ToUpper(mac)
			}
		}
	}

	out := make([]LANDevice, 0, len(order))
	for _, ip := range order {
		out = append(out, *byIP[ip])
	}
	return out
}
