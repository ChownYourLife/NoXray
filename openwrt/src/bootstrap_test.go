package main

import (
	"bytes"
	"encoding/json"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/features/dns"
)

const shecanURL = "https://free.shecan.ir/dns-query"

func TestBootstrapMappingValidation(t *testing.T) {
	s := DNSSettings{DirectServer: shecanURL, QueryStrategy: "UseIPv4"}
	for _, hosts := range []string{"", "domain:shecan.ir 178.22.122.100", "free.shecan.ir another.example", "free.shecan.ir 0.0.0.0", "free.shecan.ir ::ffff:127.0.0.1", "free.shecan.ir 178.22.122.100,::1", "free.shecan.ir fe80::1%lo", "free.shecan.ir 2001:db8::1", "free.shecan.ir 178.22.122.100\nfull:free.shecan.ir 185.51.200.2"} {
		s.Hosts = hosts
		if _, _, err := dnsEndpoints(s, false); err == nil {
			t.Errorf("accepted unsafe pin %q", hosts)
		}
	}
	s.Hosts = "free.shecan.ir 178.22.122.100,185.51.200.2 # static"
	if _, d, err := dnsEndpoints(s, false); err != nil || d != shecanURL {
		t.Fatalf("DoH hostname lost: %q %v", d, err)
	}
	s.DirectServer = "udp://free.shecan.ir"
	if _, _, err := dnsEndpoints(s, false); err == nil {
		t.Error("allowed a plain hostname")
	}
	s.DirectServer = shecanURL
	s.QueryStrategy = "UseIPv6"
	if _, _, err := dnsEndpoints(s, false); err == nil {
		t.Error("accepted IPv4-only mapping")
	}
	s.Hosts = "full:free.shecan.ir 2001:db8::1"
	if _, _, err := dnsEndpoints(s, false); err != nil {
		t.Fatal(err)
	}
}

func TestBootstrapMappingInAllEngines(t *testing.T) {
	st := dnsTestState()
	st.Settings.DNS.DirectServer = shecanURL
	st.Settings.DNS.Hosts = "dns.google.com 8.8.8.8\nfree.shecan.ir 178.22.122.100"
	opts := BuildOptions{SkipTProxyIn: true}
	main, _, err := BuildMainConfig(st, st.Target, opts)
	if err != nil {
		t.Fatal(err)
	}
	idle, _, err := buildDirectConfig(st, opts)
	if err != nil {
		t.Fatal(err)
	}
	probe, err := BuildTestConfig(st.Nodes[0], st.Settings.DNS)
	if err != nil {
		t.Fatal(err)
	}
	for label, cfg := range map[string][]byte{"connected": main, "disconnected": idle, "probe": probe} {
		t.Run(label, func(t *testing.T) {
			if !bytes.Contains(cfg, []byte(shecanURL)) {
				t.Fatal("missing TLS hostname")
			}
			inst, err := core.StartInstance("json", cfg)
			if err != nil {
				t.Fatal(err)
			}
			defer inst.Close()
			resolver := inst.GetFeature(dns.ClientType()).(dns.Client)
			for name, want := range map[string]string{"free.shecan.ir": "178.22.122.100", "dns.google.com": "8.8.8.8"} {
				ips, _, err := resolver.LookupIP(name, dns.IPOption{IPv4Enable: true})
				if err != nil || len(ips) != 1 || ips[0].String() != want {
					t.Fatalf("%s: %v %v", name, ips, err)
				}
			}
		})
	}
}

func TestBootstrapSettingsAPI(t *testing.T) {
	dir := t.TempDir()
	store, err := NewStore(dir)
	if err != nil {
		t.Fatal(err)
	}
	e := NewEngine(store, dir, 12345, true)
	defer e.Shutdown()
	h := NewWebHandler(store, e)
	s := store.Snapshot().Settings
	s.DNS.DirectServer = shecanURL
	post := func() *httptest.ResponseRecorder {
		body, _ := json.Marshal(map[string]AppSettings{"settings": s})
		w := httptest.NewRecorder()
		h.ServeHTTP(w, httptest.NewRequest("POST", "/api/settings", bytes.NewReader(body)))
		return w
	}
	if w := post(); w.Code != 400 || !strings.Contains(w.Body.String(), "Static Hosts") || store.Snapshot().Settings.DNS.DirectServer == shecanURL {
		t.Fatal("missing pin not rejected safely")
	}
	s.DNS.Hosts = "free.shecan.ir 178.22.122.100"
	if w := post(); w.Code != 200 {
		t.Fatal(w.Code, w.Body.String())
	}
	saved, err := NewStore(dir)
	if err != nil || saved.Snapshot().Settings.DNS != s.DNS {
		t.Fatal("mapped bootstrap did not persist")
	}
}
