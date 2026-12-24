package main

import (
	"context"
	"fmt"
	"net/netip"
	"slices"
	"strings"
	"time"
)

const (
	TProxyPortV4         = 12345
	TProxyPortV6         = 12346
	TProxyMark           = 1
	XrayMark             = 255
	RouteTable           = 100
	firewallCmdTimeout   = 10 * time.Second
	firewallQuickTimeout = 5 * time.Second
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

// firewallRunner abstracts nft/ip/sysctl execution so rollback and table-presence
// checks can be tested deterministically on any host OS.
type firewallRunner interface {
	Run(ctx context.Context, stdin string, name string, args ...string) ([]byte, error)
	WriteFile(path string, data []byte) error
}

// firewallOps performs policy routing, nftables apply with rollback, and live
// table presence inspection using a mockable command runner.
type firewallOps struct {
	runner firewallRunner
}

func (f firewallOps) Apply(cfg FirewallConfig) error {
	if f.runner == nil {
		return nil
	}
	var routesAdded []string
	var rulesAdded []string
	if cfg.Mode == FirewallTProxy {
		var err error
		routesAdded, rulesAdded, err = f.setupPolicyRouting(cfg.EnableIPv6)
		if err != nil {
			f.rollbackPolicyRouting(routesAdded, rulesAdded)
			return err
		}
	}
	ctx, cancel := context.WithTimeout(context.Background(), firewallCmdTimeout)
	defer cancel()
	out, err := f.runner.Run(ctx, RenderNftRules(cfg), "nft", "-f", "-")
	if err != nil {
		if cfg.Mode == FirewallTProxy {
			// Roll back routes/rules created by this failed attempt.
			f.rollbackPolicyRouting(routesAdded, rulesAdded)
		}
		return fmt.Errorf("nft apply failed: %w (%s)", err, strings.TrimSpace(string(out)))
	}
	// The old rules may still be routing traffic until nft commits.
	if cfg.Mode != FirewallTProxy {
		f.cleanupPolicyRouting()
	}
	return nil
}

func (f firewallOps) TablePresent() (bool, error) {
	if f.runner == nil {
		return false, nil
	}
	ctx, cancel := context.WithTimeout(context.Background(), firewallQuickTimeout)
	defer cancel()
	out, err := f.runner.Run(ctx, "", "nft", "list", "table", "inet", "noxray")
	if err != nil {
		return false, fmt.Errorf("nft table inet noxray absent: %w (%s)", err, strings.TrimSpace(string(out)))
	}
	return strings.Contains(string(out), "table inet noxray"), nil
}

func (f firewallOps) setupPolicyRouting(enableIPv6 bool) (routesAdded []string, rulesAdded []string, err error) {
	// Only the loopback reinjection path needs relaxed reverse-path checks.
	// Keep the administrator's WAN and LAN anti-spoofing settings intact.
	_ = f.runner.WriteFile("/proc/sys/net/ipv4/conf/lo/rp_filter", []byte("0\n"))
	table, mark := fmt.Sprint(RouteTable), fmt.Sprintf("0x%x", TProxyMark)
	for _, family := range []string{"-4", "-6"} {
		if family == "-6" && !enableIPv6 {
			continue
		}
		ctx, cancel := context.WithTimeout(context.Background(), firewallQuickTimeout)
		routeShow, routeShowErr := f.runner.Run(ctx, "", "ip", family, "route", "show", "table", table)
		cancel()
		routeExisted := routeShowErr == nil && strings.Contains(string(routeShow), "local default")

		ctx, cancel = context.WithTimeout(context.Background(), firewallQuickTimeout)
		out, runErr := f.runner.Run(ctx, "", "ip", family, "route", "replace", "local", "default", "dev", "lo", "table", table)
		cancel()
		if runErr != nil {
			return routesAdded, rulesAdded, fmt.Errorf("ip %s route replace: %w (%s)", family, runErr, strings.TrimSpace(string(out)))
		}
		if !routeExisted {
			routesAdded = append(routesAdded, family)
		}

		// Avoid accumulating duplicate rules on consecutive applications.
		ctx, cancel = context.WithTimeout(context.Background(), firewallQuickTimeout)
		out, runErr = f.runner.Run(ctx, "", "ip", family, "rule", "show", "priority", "100", "fwmark", mark, "table", table)
		cancel()
		if runErr != nil {
			return routesAdded, rulesAdded, fmt.Errorf("read %s policy rules: %w (%s)", family, runErr, strings.TrimSpace(string(out)))
		}
		if len(strings.TrimSpace(string(out))) == 0 {
			ctx, cancel = context.WithTimeout(context.Background(), firewallQuickTimeout)
			out, runErr = f.runner.Run(ctx, "", "ip", family, "rule", "add", "fwmark", mark, "table", table, "priority", "100")
			cancel()
			if runErr != nil {
				return routesAdded, rulesAdded, fmt.Errorf("ip %s rule add: %w (%s)", family, runErr, strings.TrimSpace(string(out)))
			}
			rulesAdded = append(rulesAdded, family)
		}
	}
	return routesAdded, rulesAdded, nil
}

// rollbackPolicyRouting undoes only the routes and rules created by a failed
// apply attempt, in reverse order, without disturbing unrelated tables.
func (f firewallOps) rollbackPolicyRouting(routesAdded, rulesAdded []string) {
	mark, table := fmt.Sprintf("0x%x", TProxyMark), fmt.Sprint(RouteTable)
	for i := len(rulesAdded) - 1; i >= 0; i-- {
		ctx, cancel := context.WithTimeout(context.Background(), firewallQuickTimeout)
		_, _ = f.runner.Run(ctx, "", "ip", rulesAdded[i], "rule", "del", "priority", "100", "fwmark", mark, "table", table)
		cancel()
	}
	for i := len(routesAdded) - 1; i >= 0; i-- {
		ctx, cancel := context.WithTimeout(context.Background(), firewallQuickTimeout)
		_, _ = f.runner.Run(ctx, "", "ip", routesAdded[i], "route", "del", "local", "default", "dev", "lo", "table", table)
		cancel()
	}
}

func (f firewallOps) cleanupPolicyRouting() {
	// Never flush a shared routing table. Remove only our rule and lo route.
	mark, table := fmt.Sprintf("0x%x", TProxyMark), fmt.Sprint(RouteTable)
	for _, family := range []string{"-4", "-6"} {
		ctx, cancel := context.WithTimeout(context.Background(), firewallQuickTimeout)
		_, _ = f.runner.Run(ctx, "", "ip", family, "rule", "del", "priority", "100", "fwmark", mark, "table", table)
		cancel()
		ctx, cancel = context.WithTimeout(context.Background(), firewallQuickTimeout)
		_, _ = f.runner.Run(ctx, "", "ip", family, "route", "del", "local", "default", "dev", "lo", "table", table)
		cancel()
	}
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
