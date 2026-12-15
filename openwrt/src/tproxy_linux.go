//go:build linux

package main

import (
	"context"
	"fmt"
	"os"
	"os/exec"
	"strings"
	"syscall"
	"time"
)

func IPv6Enabled() bool {
	data, err := os.ReadFile("/proc/sys/net/ipv6/conf/all/disable_ipv6")
	if err != nil {
		return false
	}
	return strings.TrimSpace(string(data)) == "0"
}

func ApplyFirewall(cfg FirewallConfig) error {
	if cfg.Mode == FirewallTProxy {
		if err := setupPolicyRouting(cfg.EnableIPv6); err != nil {
			return err
		}
	}
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, "nft", "-f", "-")
	cmd.Stdin = strings.NewReader(RenderNftRules(cfg))
	if out, err := cmd.CombinedOutput(); err != nil {
		return fmt.Errorf("nft apply failed: %w (%s)", err, strings.TrimSpace(string(out)))
	}
	// The old rules may still be routing traffic until nft commits.
	if cfg.Mode != FirewallTProxy {
		cleanupPolicyRouting()
	}
	return nil
}

func setupPolicyRouting(enableIPv6 bool) error {
	// Only the loopback reinjection path needs relaxed reverse-path checks.
	// Keep the administrator's WAN and LAN anti-spoofing settings intact.
	_ = os.WriteFile("/proc/sys/net/ipv4/conf/lo/rp_filter", []byte("0\n"), 0644)
	for _, family := range []string{"-4", "-6"} {
		if family == "-6" && !enableIPv6 {
			continue
		}
		table, mark := fmt.Sprint(RouteTable), fmt.Sprintf("0x%x", TProxyMark)
		if err := runCmd("ip", family, "route", "replace", "local", "default", "dev", "lo", "table", table); err != nil {
			return err
		}
		// Avoid accumulating duplicate rules on consecutive applications.
		args := []string{family, "rule", "show", "priority", "100", "fwmark", mark, "table", table}
		out, err := exec.Command("ip", args...).Output()
		if err != nil {
			return fmt.Errorf("read %s policy rules: %w", family, err)
		}
		if len(out) == 0 {
			if err := runCmd("ip", family, "rule", "add", "fwmark", mark, "table", table, "priority", "100"); err != nil {
				return err
			}
		}
	}
	return nil
}

func cleanupPolicyRouting() {
	// Never flush a shared routing table. Remove only our rule and lo route.
	for _, family := range []string{"-4", "-6"} {
		mark, table := fmt.Sprintf("0x%x", TProxyMark), fmt.Sprint(RouteTable)
		_ = runCmd("ip", family, "rule", "del", "priority", "100", "fwmark", mark, "table", table)
		_ = runCmd("ip", family, "route", "del", "local", "default", "dev", "lo", "table", table)
	}
}

func runCmd(name string, args ...string) error {
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	out, err := exec.CommandContext(ctx, name, args...).CombinedOutput()
	if err != nil {
		return fmt.Errorf("%s %s: %w (%s)", name, strings.Join(args, " "), err, strings.TrimSpace(string(out)))
	}
	return nil
}

// Set the existing Xray bypass mark before connect. Fail closed if the
// kernel refuses the mark, so a probe cannot be recaptured by TProxy.
func markPingSocket(_, _ string, raw syscall.RawConn) error {
	var markErr error
	if err := raw.Control(func(fd uintptr) {
		markErr = syscall.SetsockoptInt(int(fd), syscall.SOL_SOCKET, syscall.SO_MARK, XrayMark)
	}); err != nil {
		return err
	}
	return markErr
}
