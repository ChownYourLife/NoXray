package main

import (
	"bytes"
	"encoding/json"
	"os"
	"strings"

	xlog "github.com/xtls/xray-core/common/log"
	"github.com/xtls/xray-core/core"
)

// Only explicit rules in Rules mode can open an exception. Global, Direct,
// regional bypasses, pinned listeners and templates never lift the idle guard.
func hasDirectRules(st State) bool {
	if st.Routing.Mode != "rule" {
		return false
	}
	for _, r := range st.Routing.Rules {
		if r.Enabled && r.Outbound.Kind == "direct" {
			return true
		}
	}
	return false
}

// Use the same rule compiler and original order as the connected engine.
// This instance has no proxy credentials, observatories or mixed listeners.
// Both the first outbound (Xray's fallback) and the last rule deny traffic.
func buildDirectConfig(st State, opts BuildOptions) ([]byte, []string, error) {
	b := newConfigBuilder(st, opts.Geo)
	direct, block := directAndBlock()
	markOutbounds([]map[string]any{direct}, XrayMark, st.Settings.DNS.QueryStrategy)
	inbounds, tags := transparentInbounds(opts, map[string]any{
		"enabled":      st.Settings.Inbound.Sniffing,
		"destOverride": []string{"http", "tls", "quic"}, "routeOnly": true,
	})
	routes := []map[string]any{
		{"type": "field", "inboundTag": []string{tagDNSDirect}, "outboundTag": tagDirect},
	}
	if len(tags) > 0 {
		routes = append(routes, map[string]any{"type": "field", "inboundTag": tags, "port": "53", "outboundTag": tagDNSOut})
	}
	var dnsRules []map[string]any
	needsDNS := false
	for _, r := range st.Routing.Rules {
		if !r.Enabled {
			continue
		}
		allow := r.Outbound.Kind == "direct"
		if !allow {
			r.Outbound = RuleOutbound{Kind: "block"}
		}
		rules, err := b.convertUserRule(r, nil)
		if err != nil {
			return nil, nil, err
		}
		for _, rule := range rules {
			rule["type"] = "field"
			routes = append(routes, rule)
			domains, ok := rule["domain"].([]string)
			if !ok {
				continue
			}
			// A resolver cannot infer the original device behind dnsmasq. Never
			// turn a client-specific exception into a network-wide DNS exception.
			if allow && len(r.SourceIPs) > 0 {
				continue
			}
			if allow {
				needsDNS = true
				dnsRules = append(dnsRules, map[string]any{"action": "hijack", "domain": domains, "qType": "1,28"})
			} else {
				dnsRules = append(dnsRules, map[string]any{"action": "return", "domain": domains, "rCode": 5})
			}
		}
	}
	routes = append(routes, map[string]any{"type": "field", "network": "tcp,udp", "outboundTag": tagBlock})
	// Never let an unmatched name, an HTTPS/SVCB query or an IP-only rule
	// cause a lookup through the direct resolver.
	dnsRules = append(dnsRules, map[string]any{"action": "return", "rCode": 5})
	resolver := strings.TrimSpace(st.Settings.DNS.DirectServer)
	if resolver == "" || !needsDNS {
		resolver = defaultDoH
	}
	if err := st.Settings.DNS.validateResolver(resolver, true); err != nil {
		return nil, nil, err
	}
	if needsDNS && dohURL(resolver) == "" {
		b.warn("While disconnected, DNS for Direct domains uses your unencrypted bootstrap resolver.")
	}
	if needsDNS && !st.Settings.Inbound.Sniffing {
		b.warn("Enable sniffing to match Direct domains in transparent traffic.")
	}
	dns := map[string]any{
		"servers":       []map[string]any{{"tag": tagDNSDirect, "address": resolver, "finalQuery": true}},
		"queryStrategy": st.Settings.DNS.QueryStrategy,
	}
	if h := parseHosts(st.Settings.DNS.Hosts); len(h) > 0 {
		dns["hosts"] = h
	}
	dnsOut := map[string]any{"tag": tagDNSOut, "protocol": "dns", "settings": map[string]any{"rules": dnsRules}}
	access := "none"
	if st.Settings.Inbound.AccessLog {
		access = ""
	}
	raw, err := json.Marshal(map[string]any{
		"log": map[string]any{"loglevel": st.Settings.Inbound.LogLevel, "access": access},
		"dns": dns, "inbounds": inbounds, "outbounds": []map[string]any{block, direct, dnsOut},
		"routing": map[string]any{"domainStrategy": "AsIs", "rules": routes},
	})
	return raw, b.warnings, err
}

// The transition and engine locks serialize the change. Always commit the
// full deny policy first, including when a Direct rule is removed or invalid.
func (e *Engine) applyIdleLocked(st State) error {
	cfg := idleFirewall(st.Settings)
	if err := e.installFirewall(cfg); err != nil {
		return err
	}
	e.closeInstance()
	e.lastConfig = ""
	e.warnings = nil
	if cfg.Mode == FirewallKillSwitchOnly && st.Settings.KillSwitch.KeepOnDisconnect && hasDirectRules(st) {
		if err := e.startDirectLocked(st); err != nil {
			e.lastError = err.Error()
			return err
		}
	}
	e.lastError = ""
	return nil
}

func (e *Engine) startDirectLocked(st State) error {
	opts := BuildOptions{TProxyPortV4: e.tproxyPort, TProxyPortV6: e.tproxyPort + 1, EnableIPv6: IPv6Enabled(), Geo: e.geo, SkipTProxyIn: e.noTProxy}
	raw, warnings, err := buildDirectConfig(st, opts)
	if err != nil {
		return err
	}
	cfg, err := core.LoadConfig("json", bytes.NewReader(raw))
	if err != nil {
		return err
	}
	inst, err := core.New(cfg)
	if err == nil {
		err = inst.Start()
	}
	xlog.RegisterHandler(e.logs)
	if err == nil {
		err = e.installFirewall(FirewallConfig{Mode: FirewallTProxy, KillSwitch: true, EnableIPv6: opts.EnableIPv6,
			TProxyPortV4: opts.TProxyPortV4, TProxyPortV6: opts.TProxyPortV6, LANDevice: os.Getenv("NOXRAY_LAN_DEVICE"), PrivateDirect: privateDirect(st)})
	}
	if err != nil {
		if inst != nil {
			_ = inst.Close()
		}
		return err
	}
	e.instance = inst
	e.lockdown = true
	e.warnings = warnings
	e.lastConfig = string(raw)
	return nil
}
