//go:build !linux

package main

import "syscall"

func IPv6Enabled() bool {
	return false
}

func ApplyFirewall(cfg FirewallConfig) error {
	return nil
}

// Host development builds have no OpenWrt transparent proxy.
func markPingSocket(_, _ string, _ syscall.RawConn) error { return nil }
