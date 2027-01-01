package main

import (
	"fmt"
	"net"
	"runtime"
	"testing"
	"time"

	"golang.org/x/sys/unix"
)

const inbound = `"inbounds":[{"tag":"tun-in","protocol":"tun","settings":{"name":"xray0","mtu":1500}}]`

func TestRejectInvalidConfig(t *testing.T) {
	fds, err := unix.Socketpair(unix.AF_UNIX, unix.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatal(err)
	}
	defer unix.Close(fds[0])
	defer unix.Close(fds[1])
	defer NXStop()
	for _, cfg := range []string{
		`{`,
		`{"outbounds":[{"protocol":"freedom"}]}`,
		`{` + inbound + `}`,
		`{` + inbound + `,"outbounds":[{"protocol":"unknown"}]}`,
		`{` + inbound + `,"outbounds":[{"protocol":"freedom"}],"env":{"XRAY_TUN_FD":"3"}}`,
		`{` + inbound + `,"outbounds":[{"protocol":"freedom"}],"geodata":{"assets":[null]}}`,
	} {
		if start(cfg, t.TempDir(), fds[0]) {
			t.Fatal("invalid tunnel config was accepted")
		}
	}
}

func TestDarwinPacketTunnel(t *testing.T) {
	if runtime.GOOS != "darwin" {
		t.Skip("Xray's Darwin TUN accepts a socket pair on macOS and iOS")
	}

	// Send a real IP packet through the extension's utun wire format. Route
	// the documentation address to a local UDP server so the test is offline.
	server, err := net.ListenPacket("udp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer server.Close()
	cfg := fmt.Sprintf(`{%s,"outbounds":[{"protocol":"freedom","settings":{"redirect":"%s"}}]}`, inbound, server.LocalAddr())
	for range 2 {
		exchange(t, cfg, server)
	}
}

func exchange(t *testing.T, cfg string, server net.PacketConn) {
	t.Helper()
	fds, err := unix.Socketpair(unix.AF_UNIX, unix.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatal(err)
	}
	defer unix.Close(fds[0])
	assets := t.TempDir()
	started := start(cfg, assets, fds[1])
	unix.Close(fds[1]) // Swift also closes the borrowed descriptor immediately.
	if !started {
		t.Fatal("Xray failed to start")
	}
	defer NXStop()
	if start(cfg, assets, fds[0]) {
		t.Fatal("started a second instance")
	}

	packet := []byte{
		0, 0, 0, unix.AF_INET,
		0x45, 0, 0, 32, 0, 0, 0, 0, 64, 17, 0xae, 0xca, 10, 0, 0, 2, 192, 0, 2, 1,
		0x30, 0x39, 0x1b, 0x58, 0, 12, 0, 0, 'p', 'i', 'n', 'g',
	}
	if _, err := unix.Write(fds[0], packet); err != nil {
		t.Fatal(err)
	}
	if err := server.SetDeadline(time.Now().Add(5 * time.Second)); err != nil {
		t.Fatal(err)
	}
	buf := make([]byte, 1504)
	n, addr, err := server.ReadFrom(buf)
	if err != nil || string(buf[:n]) != "ping" {
		t.Fatalf("UDP request failed: %v", err)
	}
	if _, err := server.WriteTo([]byte("pong"), addr); err != nil {
		t.Fatal(err)
	}
	if err := unix.SetsockoptTimeval(fds[0], unix.SOL_SOCKET, unix.SO_RCVTIMEO, &unix.Timeval{Sec: 5}); err != nil {
		t.Fatal(err)
	}
	n, err = unix.Read(fds[0], buf)
	if err != nil || n != len(packet) || buf[3] != unix.AF_INET || string(buf[32:n]) != "pong" {
		t.Fatalf("tunnel reply failed: %v (%d bytes)", err, n)
	}
	NXStop() // The deferred second stop should also be safe.
}
