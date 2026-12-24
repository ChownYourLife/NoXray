package main

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"sync"
)

type TransportSettings struct {
	Network       string `json:"network"`
	HeaderType    string `json:"headerType,omitempty"`
	Host          string `json:"host,omitempty"`
	Path          string `json:"path,omitempty"`
	ServiceName   string `json:"serviceName,omitempty"`
	GRPCMultiMode bool   `json:"grpcMultiMode,omitempty"`
	Authority     string `json:"authority,omitempty"`
	XHTTPMode     string `json:"xhttpMode,omitempty"`
	XHTTPExtra    string `json:"xhttpExtra,omitempty"`
	KCPSeed       string `json:"kcpSeed,omitempty"`
	KCPMTU        int    `json:"kcpMTU,omitempty"`
	KCPTTI        int    `json:"kcpTTI,omitempty"`
}

type TLSSettings struct {
	Security             string `json:"security"`
	SNI                  string `json:"sni,omitempty"`
	ALPN                 string `json:"alpn,omitempty"`
	Fingerprint          string `json:"fingerprint,omitempty"`
	AllowInsecure        bool   `json:"allowInsecure,omitempty"`
	PinnedPeerCertSha256 string `json:"pinnedPeerCertSha256,omitempty"`
	VerifyPeerCertByName string `json:"verifyPeerCertByName,omitempty"`
	ECHConfigList        string `json:"echConfigList,omitempty"`
	RealityPublicKey     string `json:"realityPublicKey,omitempty"`
	RealityShortId       string `json:"realityShortId,omitempty"`
	RealitySpiderX       string `json:"realitySpiderX,omitempty"`
	RealityMldsa65Verify string `json:"realityMldsa65Verify,omitempty"`
}

type HysteriaSettings struct {
	HopPorts     string `json:"hopPorts,omitempty"`
	HopInterval  int    `json:"hopInterval,omitempty"`
	ObfsType     string `json:"obfsType,omitempty"`
	ObfsPassword string `json:"obfsPassword,omitempty"`
	UpMbps       int    `json:"upMbps,omitempty"`
	DownMbps     int    `json:"downMbps,omitempty"`
}

type WireGuardSettings struct {
	SecretKey    string `json:"secretKey,omitempty"`
	PublicKey    string `json:"publicKey,omitempty"`
	PreSharedKey string `json:"preSharedKey,omitempty"`
	Addresses    string `json:"addresses,omitempty"`
	Reserved     string `json:"reserved,omitempty"`
	MTU          int    `json:"mtu,omitempty"`
	KeepAlive    int    `json:"keepAlive,omitempty"`
}

type Node struct {
	ID             string            `json:"id"`
	Name           string            `json:"name"`
	Proto          string            `json:"proto"`
	Address        string            `json:"address"`
	Port           int               `json:"port"`
	UUID           string            `json:"uuid,omitempty"`
	Encryption     string            `json:"encryption,omitempty"`
	Flow           string            `json:"flow,omitempty"`
	Password       string            `json:"password,omitempty"`
	Method         string            `json:"method,omitempty"`
	Username       string            `json:"username,omitempty"`
	Transport      TransportSettings `json:"transport"`
	TLS            TLSSettings       `json:"tls"`
	Hysteria       HysteriaSettings  `json:"hysteria"`
	WireGuard      WireGuardSettings `json:"wireguard"`
	FinalMaskJSON  string            `json:"finalmaskJSON,omitempty"`
	CustomJSON     string            `json:"customJSON,omitempty"`
	ControlURL     string            `json:"controlURL,omitempty"`     // Tailscale: a Headscale server; Address is the exit node
	MagicDNSSuffix string            `json:"magicDNSSuffix,omitempty"` // Tailscale/Headscale: custom MagicDNS domain suffix (e.g. corp.internal)
	SubscriptionID string            `json:"subscriptionId,omitempty"`
	LatencyMs      int               `json:"latencyMs"` // 0 untested, -1 failed, >0 ms
	Summary        string            `json:"summary,omitempty"`
}

func (n Node) DisplayName() string {
	if n.Name != "" {
		return n.Name
	}
	if n.Address != "" {
		return n.Address
	}
	return n.Proto
}

type Subscription struct {
	ID              string `json:"id"`
	Name            string `json:"name"`
	URL             string `json:"url"`
	Enabled         bool   `json:"enabled"`
	AutoUpdateHours int    `json:"autoUpdateHours"`
	UserAgent       string `json:"userAgent,omitempty"`
	IncludeFilter   string `json:"includeFilter,omitempty"`
	ExcludeFilter   string `json:"excludeFilter,omitempty"`
	UpdateViaProxy  bool   `json:"updateViaProxy"`
	LastError       string `json:"lastError,omitempty"`
	Upload          int64  `json:"upload,omitempty"`
	Download        int64  `json:"download,omitempty"`
	Total           int64  `json:"total,omitempty"`
	ExpireUnix      int64  `json:"expireUnix,omitempty"`
	UpdatedUnix     int64  `json:"updatedUnix,omitempty"`
}

type ProxyChain struct {
	LatencyMs int      `json:"latencyMs,omitempty"` // 0 untested, -1 failed, >0 ms
	ID        string   `json:"id"`
	Name      string   `json:"name"`
	Hops      []string `json:"hops"`
	Strategy  string   `json:"strategy,omitempty"` // "" = chain, or leastPing|leastLoad|roundRobin|random
}

func (c ProxyChain) IsGroup() bool {
	return c.Strategy != ""
}

func (c ProxyChain) DisplayTitle() string {
	if c.Name != "" {
		return c.Name
	}
	if c.IsGroup() {
		return "Group"
	}
	return "Chain"
}

type Target struct {
	Kind string `json:"kind"` // "node" | "chain" | "auto"
	ID   string `json:"id"`
}

func (t Target) IsEmpty() bool {
	return t.Kind == "" || (t.Kind != "auto" && t.Kind != "direct" && t.ID == "")
}

type RuleOutbound struct {
	Kind string `json:"kind"` // "proxy" | "direct" | "block" | "node" | "chain"
	ID   string `json:"id,omitempty"`
}

type RoutingRule struct {
	ID        string       `json:"id"`
	Name      string       `json:"name"`
	Enabled   bool         `json:"enabled"`
	Domains   []string     `json:"domains"`
	IPs       []string     `json:"ips"`
	SourceIPs []string     `json:"sourceIps"`
	Ports     string       `json:"ports,omitempty"`
	Network   string       `json:"network,omitempty"`
	Protocols []string     `json:"protocols"`
	Outbound  RuleOutbound `json:"outbound"`
}

type RoutingSettings struct {
	Mode           string        `json:"mode"`           // "rule" | "global" | "direct"
	DomainStrategy string        `json:"domainStrategy"` // "IPIfNonMatch" | "IPOnDemand" | "AsIs"
	BypassLAN      bool          `json:"bypassLAN"`
	BypassIran     bool          `json:"bypassIran"`
	BlockAds       bool          `json:"blockAds"`
	BlockQUIC      bool          `json:"blockQUIC"`
	Rules          []RoutingRule `json:"rules"`
}

const defaultDoH = "https://1.1.1.1/dns-query"

type DNSSettings struct {
	SplitDNS      bool   `json:"splitDNS"`
	RemoteServer  string `json:"remoteServer"`
	DirectServer  string `json:"directServer"`
	QueryStrategy string `json:"queryStrategy"` // "UseIPv4" | "UseIP" | "UseIPv6"
	Hosts         string `json:"hosts"`
}

type FragmentSettings struct {
	Enabled bool   `json:"enabled"`
	Packets string `json:"packets"`
	Lengths string `json:"lengths"`
	Delays  string `json:"delays"`
}

type MuxSettings struct {
	Enabled         bool   `json:"enabled"`
	Concurrency     int    `json:"concurrency"`
	XudpConcurrency int    `json:"xudpConcurrency"`
	XudpProxyUDP443 string `json:"xudpProxyUDP443"` // "reject" | "allow" | "skip"
}

type MixedPort struct {
	ID      string `json:"id"`
	Port    int    `json:"port"`
	Target  Target `json:"target"`
	Enabled bool   `json:"enabled"`
}

type InboundSettings struct {
	MixedEnabled    bool        `json:"mixedEnabled"`
	MixedPort       int         `json:"mixedPort"`
	AllowLAN        bool        `json:"allowLAN"`
	Sniffing        bool        `json:"sniffing"`
	LogLevel        string      `json:"logLevel"`
	AccessLog       bool        `json:"accessLog"`
	ExtraMixedPorts []MixedPort `json:"extraMixedPorts"`
}

type KillSwitchSettings struct {
	Enabled          bool `json:"enabled"`
	KeepOnDisconnect bool `json:"keepOnDisconnect"`
}

type AppSettings struct {
	Language              string             `json:"language"` // "en" | "fa"
	AutoConnect           bool               `json:"autoConnect"`
	DNS                   DNSSettings        `json:"dns"`
	Fragment              FragmentSettings   `json:"fragment"`
	Mux                   MuxSettings        `json:"mux"`
	Inbound               InboundSettings    `json:"inbound"`
	KillSwitch            KillSwitchSettings `json:"killSwitch"`
	LatencyTestURL        string             `json:"latencyTestURL"`
	LatencyTimeout        int                `json:"latencyTimeout"`
	SubscriptionUserAgent string             `json:"subscriptionUserAgent"`
	GeoSource             string             `json:"geoSource"` // "loyalsoldier" | "chocolate4u" | "v2fly" | "custom"
	GeoIPURL              string             `json:"geoipURL"`
	GeoSiteURL            string             `json:"geositeURL"`
	GeoUpdateDays         int                `json:"geoUpdateDays"`
	ConfigTemplate        string             `json:"configTemplate"`
}

type State struct {
	Nodes         []Node          `json:"nodes"`
	Subscriptions []Subscription  `json:"subscriptions"`
	Chains        []ProxyChain    `json:"chains"`
	SelectedID    string          `json:"selectedId,omitempty"`
	Target        Target          `json:"target"`
	Routing       RoutingSettings `json:"routing"`
	Settings      AppSettings     `json:"settings"`
}

func defaultState() State {
	return State{
		Nodes:         []Node{},
		Subscriptions: []Subscription{},
		Chains:        []ProxyChain{},
		Routing: RoutingSettings{
			Mode:           "rule",
			DomainStrategy: "IPIfNonMatch",
			BypassLAN:      true,
			BypassIran:     false,
			BlockAds:       true,
			BlockQUIC:      false,
			Rules:          []RoutingRule{},
		},
		Settings: AppSettings{
			Language:    "en",
			AutoConnect: true,
			DNS: DNSSettings{
				RemoteServer:  defaultDoH,
				DirectServer:  "",
				QueryStrategy: "UseIPv4",
			},
			Fragment: FragmentSettings{
				Enabled: false,
				Packets: "tlshello",
				Lengths: "100-200",
				Delays:  "10-20",
			},
			Mux: MuxSettings{
				Enabled:         false,
				Concurrency:     8,
				XudpConcurrency: 16,
				XudpProxyUDP443: "reject",
			},
			Inbound: InboundSettings{
				MixedEnabled:    false,
				MixedPort:       10808,
				AllowLAN:        false,
				Sniffing:        true,
				LogLevel:        "warning",
				AccessLog:       true,
				ExtraMixedPorts: []MixedPort{},
			},
			KillSwitch: KillSwitchSettings{
				Enabled:          false,
				KeepOnDisconnect: true,
			},
			LatencyTestURL:        "https://www.gstatic.com/generate_204",
			LatencyTimeout:        6,
			SubscriptionUserAgent: "v2rayN/7.0",
			GeoSource:             "loyalsoldier",
			GeoUpdateDays:         7,
		},
	}
}

func normalizeState(st *State) {
	if st.Nodes == nil {
		st.Nodes = []Node{}
	}
	for i := range st.Nodes {
		st.Nodes[i].Summary = NodeSummary(st.Nodes[i])
	}
	if st.Subscriptions == nil {
		st.Subscriptions = []Subscription{}
	}
	if st.Chains == nil {
		st.Chains = []ProxyChain{}
	}
	for i := range st.Chains {
		if st.Chains[i].Hops == nil {
			st.Chains[i].Hops = []string{}
		}
	}
	if st.Routing.Mode == "" {
		st.Routing.Mode = "rule"
	}
	if st.Routing.DomainStrategy == "" {
		st.Routing.DomainStrategy = "IPIfNonMatch"
	}
	if st.Routing.Rules == nil {
		st.Routing.Rules = []RoutingRule{}
	}
	for i := range st.Routing.Rules {
		if st.Routing.Rules[i].Domains == nil {
			st.Routing.Rules[i].Domains = []string{}
		}
		if st.Routing.Rules[i].IPs == nil {
			st.Routing.Rules[i].IPs = []string{}
		}
		if st.Routing.Rules[i].SourceIPs == nil {
			st.Routing.Rules[i].SourceIPs = []string{}
		}
		if st.Routing.Rules[i].Protocols == nil {
			st.Routing.Rules[i].Protocols = []string{}
		}
		if st.Routing.Rules[i].Outbound.Kind == "" {
			st.Routing.Rules[i].Outbound.Kind = "direct"
		}
	}
	if st.Target.Kind == "" && st.SelectedID != "" {
		st.Target = Target{Kind: "node", ID: st.SelectedID}
	}
	if st.Target.Kind == "node" {
		st.SelectedID = st.Target.ID
	} else {
		st.SelectedID = ""
	}
	if st.Settings.Language != "fa" {
		st.Settings.Language = "en"
	}
	if st.Settings.DNS.RemoteServer == "" {
		st.Settings.DNS.RemoteServer = defaultDoH
	}
	if st.Settings.DNS.QueryStrategy == "" {
		st.Settings.DNS.QueryStrategy = "UseIPv4"
	}
	if st.Settings.Fragment.Packets == "" {
		st.Settings.Fragment.Packets = "tlshello"
	}
	if st.Settings.Fragment.Lengths == "" {
		st.Settings.Fragment.Lengths = "100-200"
	}
	if st.Settings.Fragment.Delays == "" {
		st.Settings.Fragment.Delays = "10-20"
	}
	if st.Settings.Mux.Concurrency <= 0 {
		st.Settings.Mux.Concurrency = 8
	}
	if st.Settings.Mux.XudpConcurrency <= 0 {
		st.Settings.Mux.XudpConcurrency = 16
	}
	if st.Settings.Mux.XudpProxyUDP443 == "" {
		st.Settings.Mux.XudpProxyUDP443 = "reject"
	}
	if st.Settings.Inbound.MixedPort <= 0 {
		st.Settings.Inbound.MixedPort = 10808
	}
	if st.Settings.Inbound.LogLevel == "" {
		st.Settings.Inbound.LogLevel = "warning"
	}
	if st.Settings.Inbound.ExtraMixedPorts == nil {
		st.Settings.Inbound.ExtraMixedPorts = []MixedPort{}
	}
	if st.Settings.LatencyTestURL == "" {
		st.Settings.LatencyTestURL = "https://www.gstatic.com/generate_204"
	}
	if st.Settings.LatencyTimeout <= 0 {
		st.Settings.LatencyTimeout = 6
	}
	if st.Settings.SubscriptionUserAgent == "" {
		st.Settings.SubscriptionUserAgent = "v2rayN/7.0"
	}
	switch st.Settings.GeoSource {
	case "loyalsoldier", "chocolate4u", "v2fly", "custom":
	default:
		st.Settings.GeoSource = "loyalsoldier"
	}
}

// v1 stored a boolean here. Decode only that shape as a bool. Trying to
// unmarshal a modern object into *bool allocates a false value even on error.
func (ks *KillSwitchSettings) UnmarshalJSON(data []byte) error {
	switch string(data) {
	case "true", "false":
		ks.Enabled = string(data) == "true"
		return nil
	default:
		type settings KillSwitchSettings
		return json.Unmarshal(data, (*settings)(ks))
	}
}

func decodeStateJSON(data []byte) (State, error) {
	st := defaultState()
	if err := json.Unmarshal(data, &st); err != nil {
		return State{}, err
	}
	var v1 struct {
		Settings struct {
			RemoteDNS string `json:"remoteDNS"`
			DirectDNS string `json:"directDNS"`
		} `json:"settings"`
	}
	if err := json.Unmarshal(data, &v1); err != nil {
		return State{}, err
	}
	legacy := v1.Settings
	if legacy.RemoteDNS != "" && st.Settings.DNS.RemoteServer == defaultState().Settings.DNS.RemoteServer {
		st.Settings.DNS.RemoteServer = legacy.RemoteDNS
	}
	if legacy.DirectDNS != "" && st.Settings.DNS.DirectServer == "" {
		st.Settings.DNS.DirectServer = legacy.DirectDNS
	}
	normalizeState(&st)
	return st, nil
}

func newID() string {
	var b [8]byte
	if _, err := rand.Read(b[:]); err != nil {
		return "0000000000000000"
	}
	return hex.EncodeToString(b[:])
}

// Store persists State to state.json atomically.
type Store struct {
	mu    sync.RWMutex
	path  string
	state State
}

func NewStore(dataDir string) (*Store, error) {
	if err := os.MkdirAll(dataDir, 0o700); err != nil {
		return nil, err
	}
	s := &Store{
		path:  filepath.Join(dataDir, "state.json"),
		state: defaultState(),
	}
	if err := s.load(); err != nil {
		return nil, err
	}
	return s, nil
}

func (s *Store) load() error {
	data, err := os.ReadFile(s.path)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	st, err := decodeStateJSON(data)
	if err != nil {
		return err
	}
	s.state = st
	return nil
}

func (s *Store) Snapshot() State {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return cloneState(s.state)
}

func (s *Store) Update(fn func(*State) error) (State, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	next := cloneState(s.state)
	if err := fn(&next); err != nil {
		return State{}, err
	}
	normalizeState(&next)
	if err := writeAtomicJSON(s.path, next); err != nil {
		return State{}, err
	}
	s.state = next
	return cloneState(next), nil
}

func (s *Store) ExportJSON() ([]byte, error) {
	st := s.Snapshot()
	return json.MarshalIndent(st, "", "  ")
}

func (s *Store) RestoreJSON(data []byte) (State, error) {
	st, err := decodeStateJSON(data)
	if err != nil {
		return State{}, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if err := writeAtomicJSON(s.path, st); err != nil {
		return State{}, err
	}
	s.state = st
	return cloneState(st), nil
}

func (s *Store) FindNode(id string) (Node, bool) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	for _, n := range s.state.Nodes {
		if n.ID == id {
			return n, true
		}
	}
	return Node{}, false
}

func (s *Store) FindChain(id string) (ProxyChain, bool) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	for _, c := range s.state.Chains {
		if c.ID == id {
			return c, true
		}
	}
	return ProxyChain{}, false
}

func cloneState(st State) State {
	out := st
	out.Nodes = append([]Node(nil), st.Nodes...)
	out.Subscriptions = append([]Subscription(nil), st.Subscriptions...)
	out.Chains = make([]ProxyChain, len(st.Chains))
	for i, c := range st.Chains {
		out.Chains[i] = c
		out.Chains[i].Hops = append([]string(nil), c.Hops...)
	}
	out.Routing.Rules = make([]RoutingRule, len(st.Routing.Rules))
	for i, r := range st.Routing.Rules {
		out.Routing.Rules[i] = r
		out.Routing.Rules[i].Domains = append([]string(nil), r.Domains...)
		out.Routing.Rules[i].IPs = append([]string(nil), r.IPs...)
		out.Routing.Rules[i].SourceIPs = append([]string(nil), r.SourceIPs...)
		out.Routing.Rules[i].Protocols = append([]string(nil), r.Protocols...)
	}
	out.Settings.Inbound.ExtraMixedPorts = append([]MixedPort(nil), st.Settings.Inbound.ExtraMixedPorts...)
	return out
}

func writeAtomicJSON(path string, v any) error {
	data, err := json.MarshalIndent(v, "", "  ")
	if err != nil {
		return err
	}
	tmp := path + ".tmp"
	f, err := os.OpenFile(tmp, os.O_CREATE|os.O_WRONLY|os.O_TRUNC, 0o600)
	if err != nil {
		return err
	}
	if _, err := f.Write(data); err != nil {
		_ = f.Close()
		_ = os.Remove(tmp)
		return err
	}
	if err := f.Sync(); err != nil {
		_ = f.Close()
		_ = os.Remove(tmp)
		return err
	}
	if err := f.Close(); err != nil {
		_ = os.Remove(tmp)
		return err
	}
	if err := os.Chmod(tmp, 0o600); err != nil {
		_ = os.Remove(tmp)
		return err
	}
	return os.Rename(tmp, path)
}
