package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"time"

	xnet "github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/proxy/tailscale"
)

const (
	tagTailnet    = "tailnet"
	tagDNSTailnet = "dns-tailnet"

	// Tailscale's own resolver and addresses, which the Tailscale outbound answers and carries.
	magicDNS             = "100.100.100.100"
	defaultTailnetSuffix = "ts.net"
	tailnetCIDR          = "100.64.0.0/10"

	signInTimeout = 10 * time.Minute
)

// TailscalePeerStatus mirrors optional peer details published into status.json.
type TailscalePeerStatus struct {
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

// TailscaleDeviceStatus is the rich per-device Tailscale status read from status.json
// and returned to the Web UI. It is a backward-compatible superset of tailscale.Status.
type TailscaleDeviceStatus struct {
	State          string                `json:"state"`
	URL            string                `json:"url,omitempty"`
	Message        string                `json:"message,omitempty"`
	MagicDNSSuffix string                `json:"magicDnsSuffix,omitempty"`
	KeyExpiry      string                `json:"keyExpiry,omitempty"`
	SelfName       string                `json:"selfName,omitempty"`
	SelfIPs        []string              `json:"selfIps,omitempty"`
	ExitNodeID     string                `json:"exitNodeId,omitempty"`
	ExitNodeName   string                `json:"exitNodeName,omitempty"`
	Relay          string                `json:"relay,omitempty"`
	Peers          []TailscalePeerStatus `json:"peers,omitempty"`
}

var unsafeIDRe = regexp.MustCompile(`[^A-Za-z0-9-]`)

// normalizeTailnetSuffix cleans a MagicDNS domain suffix (e.g. ".example.internal." -> "example.internal").
func normalizeTailnetSuffix(raw string) string {
	s := strings.ToLower(strings.TrimSpace(raw))
	s = strings.TrimPrefix(s, "domain:")
	s = strings.Trim(s, ".")
	if s == "" || strings.ContainsAny(s, " /\t\r\n") {
		return ""
	}
	return s
}

// effectiveTailnetSuffix returns the MagicDNS domain suffix for a Tailscale/Headscale
// node without hardcoding ts.net when a custom suffix is configured or discovered.
func effectiveTailnetSuffix(dir string, node Node) string {
	if s := normalizeTailnetSuffix(node.MagicDNSSuffix); s != "" {
		return s
	}
	if dir != "" {
		if s := normalizeTailnetSuffix(tailscaleStatus(tailscaleFolder(dir, node.ID)).MagicDNSSuffix); s != "" {
			return s
		}
	}
	return defaultTailnetSuffix
}

// tailscaleFolder holds one device's identity. The ID can come from an imported file, so it mustn't
// lead out of dir: the folder gets deleted.
func tailscaleFolder(dir, id string) string {
	return filepath.Join(dir, "device-"+unsafeIDRe.ReplaceAllString(id, "_"))
}

func tailscaleStatus(folder string) (s TailscaleDeviceStatus) {
	if b, err := os.ReadFile(filepath.Join(folder, tailscale.StatusFile)); err == nil {
		_ = json.Unmarshal(b, &s)
	}
	// The control server picks the link, and the browser opens it.
	if u, err := url.Parse(s.URL); err != nil || (u.Scheme != "http" && u.Scheme != "https") {
		s.URL = ""
	}
	s.MagicDNSSuffix = normalizeTailnetSuffix(s.MagicDNSSuffix)
	return s
}

func signedIn(dir string, n Node) bool {
	return tailscaleStatus(tailscaleFolder(dir, n.ID)).State == "signed-in"
}

func tailscaleOutbound(node Node, tag, dir string) (map[string]any, error) {
	settings := map[string]any{"stateDir": tailscaleFolder(dir, node.ID), "hostname": "noxray-router"}
	if control := strings.TrimSpace(node.ControlURL); control != "" {
		if u, err := url.Parse(control); err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" {
			return nil, fmt.Errorf("%s: the control server should look like https://headscale.example.com", node.DisplayName())
		}
		settings["controlUrl"] = control
	}
	if key := strings.TrimSpace(node.Password); key != "" {
		settings["authKey"] = key
	}
	if exit := strings.TrimSpace(node.Address); exit != "" {
		settings["exitNode"] = exit
	}
	ob := map[string]any{"tag": tag, "protocol": "tailscale", "settings": settings}
	// Tailscale can't put the mark on its own connections, and unmarked ones come back into the proxy.
	// The direct outbound does. This also keeps Tailscale to its relays, without UDP of its own.
	setDialerProxy(ob, tagDirect)
	return ob, nil
}

// tailscaleIn is the Tailscale server that t is or, as a chain, ends in.
func (b *configBuilder) tailscaleIn(t Target) (Node, bool) {
	id := t.ID
	if t.Kind == "chain" {
		chain := b.chains[t.ID]
		if chain.IsGroup() || len(chain.Hops) == 0 {
			return Node{}, false
		}
		id = chain.Hops[len(chain.Hops)-1]
	} else if t.Kind != "node" {
		return Node{}, false
	}
	n := b.nodes[id]
	return n, n.Proto == "tailscale"
}

// tailnetTarget is how to reach a device: a chain that ends in it is how the user wants that, so
// never go around it.
func (b *configBuilder) tailnetTarget(device Node) Target {
	for _, c := range b.st.Chains {
		t := Target{Kind: "chain", ID: c.ID}
		if n, ok := b.tailscaleIn(t); ok && n.ID == device.ID && len(c.Hops) > 1 {
			return t
		}
	}
	return Target{Kind: "node", ID: device.ID}
}

// addTailnetDomain registers the MagicDNS domain matcher for a Tailscale/Headscale device.
func (b *configBuilder) addTailnetDomain(device Node) {
	suffix := effectiveTailnetSuffix(b.tailscaleDir, device)
	matcher := "domain:" + suffix
	if !slices.Contains(b.tailnetDomains, matcher) {
		b.tailnetDomains = append(b.tailnetDomains, matcher)
	}
}

// signedInOutbounds is targetOutbounds for a config that carries traffic: a Tailscale server has to
// be signed in first, as the browser couldn't load the sign-in page through it.
func (b *configBuilder) signedInOutbounds(t Target, tag string) ([]map[string]any, error) {
	device, ok := b.tailscaleIn(t)
	if ok && b.tailscaleDir != "" {
		if !signedIn(b.tailscaleDir, device) {
			return nil, fmt.Errorf("%s: sign in to Tailscale first (Servers › Sign in)", device.DisplayName())
		}
		if b.devices[device.ID] {
			return nil, fmt.Errorf("%s can't run twice, by itself and in a chain or in two chains", device.DisplayName())
		}
	}
	obs, err := b.targetOutbounds(t, tag)
	if ok && err == nil {
		b.devices[device.ID] = true
		if b.tailnetTag == "" {
			b.tailnetTag = tag
		}
		b.addTailnetDomain(device)
	}
	return obs, err
}

// tailnetOutbounds keeps the user's Tailscale devices reachable whichever server is selected.
func (b *configBuilder) tailnetOutbounds() []map[string]any {
	if b.tailscaleDir == "" || b.tailnetTag != "" {
		return nil
	}
	for _, n := range b.st.Nodes {
		if n.Proto != "tailscale" || !signedIn(b.tailscaleDir, n) {
			continue
		}
		obs, err := b.signedInOutbounds(b.tailnetTarget(n), tagTailnet)
		if err != nil {
			b.warn(fmt.Sprintf("Your Tailscale devices can't be reached: %v", err))
		}
		return obs
	}
	return nil
}

// tailscaleRunning tells whether the connected core has this device. Caller holds mu.
func (e *Engine) tailscaleRunning(folder string) bool {
	name, _ := json.Marshal(folder)
	return e.instance != nil && strings.Contains(e.lastConfig, string(name))
}

func (e *Engine) tailscaleStatuses() (map[string]TailscaleDeviceStatus, []string) {
	var out map[string]TailscaleDeviceStatus
	var domains []string
	e.store.mu.RLock()
	defer e.store.mu.RUnlock()
	for _, n := range e.store.state.Nodes {
		if n.Proto == "tailscale" {
			if out == nil {
				out = map[string]TailscaleDeviceStatus{}
			}
			st := tailscaleStatus(tailscaleFolder(e.tailscaleDir, n.ID))
			if st.MagicDNSSuffix == "" {
				st.MagicDNSSuffix = normalizeTailnetSuffix(n.MagicDNSSuffix)
			}
			out[n.ID] = st
			if st.State == "signed-in" {
				suffix := st.MagicDNSSuffix
				if suffix == "" {
					suffix = defaultTailnetSuffix
				}
				if !slices.Contains(domains, suffix) {
					domains = append(domains, suffix)
				}
			}
		}
	}
	return out, domains
}

// ResetTailscale logs out / resets a Tailscale node's local device identity and
// cached status so the user can re-authenticate or switch tailnets cleanly.
func (e *Engine) ResetTailscale(id string) error {
	node, ok := e.store.FindNode(id)
	if !ok || node.Proto != "tailscale" {
		return errors.New("server not found")
	}
	folder := tailscaleFolder(e.tailscaleDir, id)

	e.mu.Lock()
	running := e.tailscaleRunning(folder)
	busy := e.signingIn[id]
	e.mu.Unlock()
	if busy {
		return errors.New("sign-in is currently in progress; wait or cancel before resetting")
	}

	// If the currently running core owns this Tailscale state directory,
	// disconnect cleanly first so tsnet releases files in folder.
	if running {
		if err := e.Disconnect(); err != nil {
			return err
		}
	}

	e.mu.Lock()
	defer e.mu.Unlock()
	if e.tailscaleRunning(folder) {
		return errors.New("disconnect first, then reset Tailscale state")
	}
	if err := os.RemoveAll(folder); err != nil {
		return fmt.Errorf("failed to reset Tailscale state: %w", err)
	}
	e.logs.AddDaemon("info", "Reset Tailscale identity for "+node.DisplayName())
	return nil
}

// pruneTailscale deletes the identities of deleted servers, and sign-ins that were cut off.
func (e *Engine) pruneTailscale(startup bool) {
	keep := map[string]bool{}
	for _, n := range e.store.Snapshot().Nodes {
		keep[tailscaleFolder(e.tailscaleDir, n.ID)] = true
	}
	folders, _ := filepath.Glob(filepath.Join(e.tailscaleDir, "device-*"))
	e.mu.Lock()
	defer e.mu.Unlock()
	for _, folder := range folders {
		if !keep[folder] && !e.tailscaleRunning(folder) {
			_ = os.RemoveAll(folder)
		} else if startup && tailscaleStatus(folder).State != "signed-in" {
			_ = os.Remove(filepath.Join(folder, tailscale.StatusFile))
		}
	}
}

// SignIn signs a device in with a process of its own, before any traffic depends on it, and returns
// once there is a link to open. The status tells the page how it goes on.
func (e *Engine) SignIn(id string) (TailscaleDeviceStatus, error) {
	node, ok := e.store.FindNode(id)
	if !ok || node.Proto != "tailscale" {
		return TailscaleDeviceStatus{}, errors.New("server not found")
	}
	folder := tailscaleFolder(e.tailscaleDir, id)
	e.mu.Lock()
	running, busy := e.tailscaleRunning(folder), e.signingIn[id]
	if !running && !busy {
		e.signingIn[id] = true
	}
	e.mu.Unlock()
	if running {
		return TailscaleDeviceStatus{}, errors.New("disconnect first, then sign in")
	}
	if !busy {
		if err := e.startSignIn(node, folder); err != nil {
			e.mu.Lock()
			delete(e.signingIn, id)
			e.mu.Unlock()
			return TailscaleDeviceStatus{}, err
		}
	}
	for range 80 {
		s := tailscaleStatus(folder)
		e.mu.Lock()
		busy = e.signingIn[id]
		e.mu.Unlock()
		if s.State != "" || !busy {
			return s, nil
		}
		time.Sleep(500 * time.Millisecond)
	}
	return TailscaleDeviceStatus{}, errors.New("the control server didn't answer")
}

func (e *Engine) startSignIn(node Node, folder string) error {
	st := e.store.Snapshot()
	b := newConfigBuilder(st, nil)
	b.tailscaleDir = e.tailscaleDir
	obs, err := b.targetOutbounds(b.tailnetTarget(node), tagProxy)
	if err != nil {
		return err
	}
	cfg, err := b.probeConfig(obs, st.Settings.DNS)
	if err != nil {
		return err
	}
	exe, err := os.Executable()
	if err != nil {
		return err
	}
	if err := os.MkdirAll(folder, 0o700); err != nil {
		return err
	}
	statusFile := filepath.Join(folder, tailscale.StatusFile)
	if err := os.Remove(statusFile); err != nil && !os.IsNotExist(err) {
		return err
	}
	ctx, cancel := context.WithTimeout(context.Background(), signInTimeout)
	cmd := exec.CommandContext(ctx, exe, "-sign-in", folder)
	cmd.Stdin = bytes.NewReader(cfg)
	if err := cmd.Start(); err != nil {
		cancel()
		return err
	}
	go func() {
		select {
		case <-e.stopCh:
			cancel()
		case <-ctx.Done():
		}
	}()
	go func() {
		_ = cmd.Wait()
		cancel()
		if tailscaleStatus(folder).State == "sign-in" {
			_ = os.Remove(statusFile) // the link died with the process
		}
		e.mu.Lock()
		delete(e.signingIn, node.ID)
		e.mu.Unlock()
	}()
	return nil
}

// runSignIn is that process: it runs the config from input until the device in folder is signed in.
func runSignIn(input io.Reader, folder string) error {
	cfg, err := io.ReadAll(input)
	if err != nil {
		return err
	}
	inst, err := core.StartInstance("json", cfg)
	if err != nil {
		return err
	}
	defer inst.Close()
	// The outbound starts Tailscale with its first connection.
	conn, err := core.Dial(context.Background(), inst, xnet.TCPDestination(xnet.ParseAddress(magicDNS), 80))
	if err != nil {
		return err
	}
	defer conn.Close()
	for {
		switch s := tailscaleStatus(folder); s.State {
		case "signed-in":
			return nil
		case "error":
			return errors.New(s.Message)
		}
		time.Sleep(500 * time.Millisecond)
	}
}
