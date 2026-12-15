package main

import (
	"net/http/httptest"
	"strings"
	"testing"
)

func TestRuleEditorPriorityAndValidation(t *testing.T) {
	dir := t.TempDir()
	store, err := NewStore(dir)
	if err != nil {
		t.Fatal(err)
	}
	e := NewEngine(store, dir, 12345, true)
	defer e.Shutdown()
	h := NewWebHandler(store, e)
	post := func(body string, code int) {
		t.Helper()
		w := httptest.NewRecorder()
		h.ServeHTTP(w, httptest.NewRequest("POST", "/api/rules", strings.NewReader(body)))
		if w.Code != code {
			t.Fatalf("expected HTTP %d got %d: %s", code, w.Code, w.Body.String())
		}
	}
	post(`{"rule":{"id":"a","enabled":true,"domains":["example.org"],"outbound":{"kind":"proxy"}}}`, 200)
	post(`{"rule":{"id":"b","enabled":true,"ips":["192.0.2.0/24"],"outbound":{"kind":"direct"}},"position":0}`, 200)
	if r := store.Snapshot().Routing.Rules; r[0].ID != "b" || r[1].ID != "a" {
		t.Fatal("failed to insert before existing rules")
	}
	post(`{"rule":{"id":"b","enabled":false,"ips":["192.0.2.0/24"],"outbound":{"kind":"direct"}},"position":1}`, 200)
	before, _ := store.ExportJSON()
	for _, invalid := range []string{
		`{"rule":{"enabled":true,"domains":["regexp:["],"outbound":{"kind":"block"}}}`,
		`{"rule":{"enabled":true,"ips":["bad-cidr/78"],"outbound":{"kind":"direct"}}}`,
		`{"rule":{"enabled":true,"outbound":{"kind":"direct"}}}`,
		`{"rule":{"enabled":true,"domains":["test.org"],"outbound":{"kind":"chain","id":"missing"}}}`,
		`{"rule":{"enabled":true,"domains":["test.org"],"outbound":{"kind":"direct"}},"position":6}`,
		`{"rule":{"enabled":true,"domains":["geosite:missing"],"outbound":{"kind":"block"}}}`,
	} {
		post(invalid, 400)
	}
	reopened, err := NewStore(dir)
	if err != nil {
		t.Fatal(err)
	}
	after, _ := reopened.ExportJSON()
	if string(before) != string(after) {
		t.Fatal("invalid rule changed the saved state")
	}
	if r := reopened.Snapshot().Routing.Rules; len(r) != 2 || r[0].ID != "a" || r[1].ID != "b" || r[1].Enabled {
		t.Fatal("lost order or enabled state")
	}
}
