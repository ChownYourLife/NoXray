//go:build linux

package main

import (
	"context"
	"os"
	"os/exec"
	"strings"
	"syscall"
)

type osFirewallRunner struct{}

func (osFirewallRunner) Run(ctx context.Context, stdin string, name string, args ...string) ([]byte, error) {
	cmd := exec.CommandContext(ctx, name, args...)
	if stdin != "" {
		cmd.Stdin = strings.NewReader(stdin)
	}
	return cmd.CombinedOutput()
}

func (osFirewallRunner) WriteFile(path string, data []byte) error {
	return os.WriteFile(path, data, 0o644)
}

var linuxFirewall = firewallOps{runner: osFirewallRunner{}}

func IPv6Enabled() bool {
	data, err := os.ReadFile("/proc/sys/net/ipv6/conf/all/disable_ipv6")
	if err != nil {
		return false
	}
	return strings.TrimSpace(string(data)) == "0"
}

func ApplyFirewall(cfg FirewallConfig) error {
	return linuxFirewall.Apply(cfg)
}

func FirewallTablePresent() (bool, error) {
	return linuxFirewall.TablePresent()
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
