package main

import (
	"fmt"
	"net/netip"
	"slices"
	"strings"
)

const (
	TProxyPortV4 = 12345
	TProxyPortV6 = 12346
	TProxyMark   = 1
	XrayMark     = 255
	RouteTable   = 100
)

type FirewallMode int

const (
	FirewallOff FirewallMode = iota
	FirewallKillSwitchOnly
	FirewallTProxy
)

type FirewallConfig struct {
	Mode          FirewallMode
	TProxyPortV4  int
	TProxyPortV6  int
	EnableIPv6    bool
	KillSwitch    bool
	LANDevice     string
	PrivateDirect []netip.Prefix
	Tailnet       bool // the config carries 100.64.0.0/10 to the user's Tailscale devices
}

var (
	bypassV4CIDRs = []string{
		"0.0.0.0/8", "10.0.0.0/8", "100.64.0.0/10", "127.0.0.0/8",
		"169.254.0.0/16", "172.16.0.0/12", "192.168.0.0/16",
		"224.0.0.0/4", "240.0.0.0/4",
	}
	// The well-known NAT64 prefix can reach the public Internet.
	bypassV6CIDRs = []string{
		"::/128", "::1/128", "::ffff:0:0/96", "100::/64",
		"fc00::/7", "fe80::/10", "ff00::/8",
	}
)

// RenderNftRules replaces our table in one transaction. A failed tproxy expression
// falls through to the next rule, so each interception path ends in a drop.
func RenderNftRules(cfg FirewallConfig) string {
	const reset = "table inet noxray\ndelete table inet noxray\n"
	if cfg.Mode == FirewallOff {
		return reset
	}
	if cfg.TProxyPortV4 <= 0 {
		cfg.TProxyPortV4 = TProxyPortV4
	}
	if cfg.TProxyPortV6 <= 0 {
		cfg.TProxyPortV6 = TProxyPortV6
	}
	if cfg.LANDevice == "" || strings.ContainsAny(cfg.LANDevice, "*?") {
		cfg.LANDevice = "br-lan"
	}

	var b strings.Builder
	b.WriteString(reset + "table inet noxray {\n")
	bypassV4 := bypassV4CIDRs
	if cfg.Tailnet {
		bypassV4 = slices.DeleteFunc(slices.Clone(bypassV4), func(s string) bool { return s == tailnetCIDR })
	}
	b.WriteString(formatNftSet("bypass_v4", "ipv4_addr", bypassV4))
	b.WriteString(formatNftSet("bypass_v6", "ipv6_addr", bypassV6CIDRs))

	if cfg.Mode == FirewallTProxy {
		fmt.Fprintf(&b, `  chain intercept {
    meta nfproto ipv4 meta l4proto { tcp, udp } tproxy ip to :%d meta mark set 0x%x accept
`, cfg.TProxyPortV4, TProxyMark)
		if cfg.EnableIPv6 {
			fmt.Fprintf(&b, `    meta nfproto ipv6 meta l4proto { tcp, udp } tproxy ip6 to :%d meta mark set 0x%x accept
`, cfg.TProxyPortV6, TProxyMark)
		}
		fmt.Fprintf(&b, `    counter drop
  }

  chain prerouting {
    type filter hook prerouting priority mangle; policy accept;
    meta mark 0x%x return
    meta l4proto != { tcp, udp } return
    meta nfproto ipv4 meta l4proto tcp socket transparent 1 meta mark set 0x%x accept
`, XrayMark, TProxyMark)
		if cfg.EnableIPv6 {
			fmt.Fprintf(&b, "    meta nfproto ipv6 meta l4proto tcp socket transparent 1 meta mark set 0x%x accept\n", TProxyMark)
		}
		fmt.Fprintf(&b, `    meta nfproto ipv4 meta l4proto { tcp, udp } iifname "lo" meta mark 0x%x tproxy ip to 127.0.0.1:%d accept
`, TProxyMark, cfg.TProxyPortV4)
		if cfg.EnableIPv6 {
			fmt.Fprintf(&b, `    meta nfproto ipv6 meta l4proto { tcp, udp } iifname "lo" meta mark 0x%x tproxy ip6 to [::1]:%d accept
`, TProxyMark, cfg.TProxyPortV6)
		}
		fmt.Fprintf(&b, `    iifname "lo" meta mark 0x%x counter drop
    iifname "lo" return
    fib daddr type { local, broadcast, multicast } return
`, TProxyMark)
		if cfg.KillSwitch {
			b.WriteString("    th dport 853 counter drop\n")
		}
		b.WriteString(`    th dport 53 jump intercept
`)
		cfg.capturePrivate(&b, false)
		b.WriteString(`    ip daddr @bypass_v4 return
    ip6 daddr @bypass_v6 return
    jump intercept
  }

  chain output {
    type route hook output priority mangle; policy accept;
`)
		fmt.Fprintf(&b, `    meta mark 0x%x return
    oifname "lo" return
    meta l4proto != { tcp, udp } return
    fib daddr type { local, broadcast, multicast } return
`, XrayMark)
		if cfg.KillSwitch {
			b.WriteString("    th dport 853 counter drop\n")
		}
		if !cfg.EnableIPv6 {
			b.WriteString("    meta nfproto ipv6 th dport 53 counter drop\n")
		}
		fmt.Fprintf(&b, `    th dport 53 meta mark set 0x%x accept
`, TProxyMark)
		cfg.capturePrivate(&b, true)
		b.WriteString(`    ip daddr @bypass_v4 return
    ip6 daddr @bypass_v6 return
`)
		if !cfg.EnableIPv6 {
			b.WriteString("    meta nfproto ipv6 counter drop\n")
		}
		fmt.Fprintf(&b, "    meta mark set 0x%x accept\n  }\n", TProxyMark)
	}

	// Check the actual egress after the route hook. Mark 1 alone is never
	// permission to leave the router if an ip rule or local route is lost.
	guard := cfg.KillSwitch || cfg.Mode == FirewallKillSwitchOnly
	fmt.Fprintf(&b, `
  chain forward {
    type filter hook forward priority filter - 1; policy accept;
    meta mark 0x%x counter drop
    meta l4proto { tcp, udp } th dport 53 counter drop
`, TProxyMark)
	if guard {
		fmt.Fprintf(&b, `    meta l4proto { tcp, udp } th dport 853 counter drop
    oifname %q ip daddr @bypass_v4 return
    oifname %q ip6 daddr @bypass_v6 return
    counter drop
`, cfg.LANDevice, cfg.LANDevice)
	}
	fmt.Fprintf(&b, `  }

  chain output_guard {
    type filter hook postrouting priority filter - 1; policy accept;
    oifname "lo" return
    meta mark 0x%x return
    meta mark 0x%x counter drop
    meta l4proto { tcp, udp } th dport 53 counter drop
`, XrayMark, TProxyMark)
	if guard {
		fmt.Fprintf(&b, `    meta l4proto { tcp, udp } th dport 853 counter drop
    oifname %q return
    udp sport 68 udp dport 67 return
    udp sport 546 udp dport 547 return
    icmpv6 type { nd-router-solicit, nd-router-advert, nd-neighbor-solicit, nd-neighbor-advert } return
    counter drop
`, cfg.LANDevice)
	}
	b.WriteString("  }\n}\n")
	return b.String()
}

func formatNftSet(name, nftType string, cidrs []string) string {
	return fmt.Sprintf("  set %s {\n    type %s\n    flags interval\n    auto-merge\n    elements = { %s }\n  }\n\n",
		name, nftType, strings.Join(cidrs, ", "))
}

// A private WAN address (for example an upstream modem) normally misses
// TPROXY and hits the final drop. Send only explicitly listed private ranges
// through the same Xray policy. A match here never grants direct access.
func privateDirect(st State) []netip.Prefix {
	if !st.Settings.KillSwitch.Enabled || !hasDirectRules(st) {
		return nil
	}
	var result []netip.Prefix
	shared := netip.MustParsePrefix("100.64.0.0/10")
	for _, rule := range st.Routing.Rules {
		if !rule.Enabled || rule.Outbound.Kind != "direct" {
			continue
		}
		for _, s := range rule.IPs {
			s = strings.TrimSpace(s)
			p, err := netip.ParsePrefix(s)
			if err != nil {
				ip, err := netip.ParseAddr(s)
				if err != nil || ip.Zone() != "" {
					continue
				}
				p = netip.PrefixFrom(ip, ip.BitLen())
			}
			p = p.Masked()
			if p.Addr().IsPrivate() || shared.Contains(p.Addr()) {
				result = append(result, p)
			}
		}
	}
	return result
}

func (cfg FirewallConfig) capturePrivate(b *strings.Builder, output bool) {
	if !cfg.KillSwitch {
		return
	}
	for _, p := range cfg.PrivateDirect {
		family := "ip"
		if p.Addr().Is6() {
			if !cfg.EnableIPv6 {
				continue
			}
			family = "ip6"
		}
		if output {
			fmt.Fprintf(b, "    oifname != %q %s daddr %s meta mark set 0x%x accept\n", cfg.LANDevice, family, p, TProxyMark)
		} else {
			fmt.Fprintf(b, "    iifname %q %s daddr %s fib daddr oifname != %q jump intercept\n", cfg.LANDevice, family, p, cfg.LANDevice)
		}
	}
}
