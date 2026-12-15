package main

import (
	"context"
	"encoding/json"
	"errors"
	"net"
	"net/http/httptest"
	"net/netip"
	"reflect"
	"testing"
)

func TestDirectPingWhileConnected(t *testing.T) {
	store, err := NewStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	_, err = store.Update(func(st *State) error {
		*st = dnsTestState()
		st.Nodes = append(st.Nodes, Node{ID: "other", Proto: "vless", Address: "203.0.113.8", Port: 8443, LatencyMs: 167})
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	before := store.Snapshot()
	e := &Engine{store: store, connected: true, activeTarget: before.Target}
	calls := 0
	ping := pingHandler(e, func(_ context.Context, ep netip.AddrPort) (net.Conn, error) {
		calls++
		if ep.String() != "203.0.113.8:8443" {
			t.Fatalf("unexpected endpoint %v", ep)
		}
		client, server := net.Pipe()
		server.Close()
		return client, nil
	})
	request := func(id string, code int) pingResult {
		w := httptest.NewRecorder()
		r := httptest.NewRequest("POST", "/api/nodes/"+id+"/ping", nil)
		r.SetPathValue("id", id)
		ping(w, r)
		if w.Code != code {
			t.Fatalf("status %d", w.Code)
		}
		var result pingResult
		if err := json.Unmarshal(w.Body.Bytes(), &result); err != nil {
			t.Fatal(err)
		}
		return result
	}
	if request("other", 200).MS <= 0 || !e.connected || e.activeTarget != before.Target || !reflect.DeepEqual(before, store.Snapshot()) {
		t.Fatal("ping modified runtime or stored settings")
	}
	request("missing", 404)
	e.connected = false
	e.lockdown = true
	if request("other", 200).Failure != "locked" || calls != 1 {
		t.Fatal("ping bypassed lockdown or unknown ID")
	}
}

func TestDirectPingResolution(t *testing.T) {
	for _, tc := range []struct {
		name, host, proto, endpoint, reason string
		settings                            DNSSettings
	}{
		{"static", "edge.example", "vmess", "192.0.2.3:443", "failed", DNSSettings{Hosts: "full:edge.example 192.0.2.3"}},
		{"IPv6", "[2001:db8::1]", "http", "[2001:db8::1]:443", "failed", DNSSettings{}},
		{"DoH IP", "edge.example", "vmess", "1.1.1.1:443", "dns", DNSSettings{}},
		{"pinned DoH", "edge.example", "vless", "192.0.2.8:8443", "dns", DNSSettings{DirectServer: "https://dns.example:8443/dns-query", Hosts: "dns.example 192.0.2.8"}},
		{"plaintext", "edge.example", "http", "", "dns", DNSSettings{DirectServer: "8.8.8.8"}},
		{"UDP only", "192.0.2.1", "hysteria2", "", "unsupported", DNSSettings{}},
	} {
		t.Run(tc.name, func(t *testing.T) {
			n := Node{Address: tc.host, Proto: tc.proto, Port: 443}
			calls := make(chan string, 4)
			result := directPing(context.Background(), n, tc.settings, func(_ context.Context, ep netip.AddrPort) (net.Conn, error) {
				calls <- ep.String()
				return nil, errors.New("mark refused")
			})
			if result.Failure != tc.reason || result.MS != 0 {
				t.Fatalf("unexpected result %+v", result)
			}
			if tc.endpoint != "" {
				select {
				case got := <-calls:
					if got != tc.endpoint {
						t.Fatalf("wrong dial %s", got)
					}
				default:
					t.Fatal("missing dial")
				}
			}
			if len(calls) != 0 {
				t.Fatal("unexpected fallback dial")
			}
		})
	}
}
