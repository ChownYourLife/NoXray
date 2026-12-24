package main

import (
	"context"
	"io"
	"net/http"
	"net/http/httptest"
	"testing"
)

func refNode(id, name, addr, uuid string) Node {
	return Node{ID: id, SubscriptionID: "s", Name: name, Proto: "vless", Address: addr, Port: 443, UUID: uuid}
}

func TestReconcileKeepsIDsWhenPanelRotates(t *testing.T) {
	old := []Node{refNode("a", "DE", "de.example", "u1"), refNode("b", "FR", "fr.example", "u1"), refNode("c", "Old name", "nl.example", "u1")}
	got := ReconcileNodes(old, []Node{
		refNode("x", "FR", "fr2.example", "u2"),     // address and UUID changed
		refNode("y", "DE", "de.example", "u2"),      // UUID changed
		refNode("z", "Renamed", "nl.example", "u2"), // name and UUID changed
	}, "s")
	for i, want := range []string{"b", "a", "c"} {
		if got[i].ID != want {
			t.Errorf("%s: got ID %q, want %q", got[i].Name, got[i].ID, want)
		}
	}
}

func TestReconcileDoesNotGuessBetweenLookalikes(t *testing.T) {
	old := []Node{refNode("a", "CDN", "cdn.example", "u1"), refNode("b", "CDN", "cdn.example", "u2")}
	got := ReconcileNodes(old, []Node{refNode("x", "CDN", "cdn.example", "u3"), refNode("y", "CDN", "cdn.example", "u2")}, "s")
	if got[0].ID != "x" || got[1].ID != "b" {
		t.Fatalf("got %q, %q", got[0].ID, got[1].ID)
	}
}

func TestRefreshWithoutServersKeepsOldOnes(t *testing.T) {
	const uuid = "11111111-2222-3333-4444-555555555555"
	for name, body := range map[string]string{
		"notice only":  "vless://" + uuid + "@127.0.0.1:1?security=none#Subscription%20expired",
		"broken links": "vless://broken",
	} {
		t.Run(name, func(t *testing.T) {
			srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
				w.Header().Set("Subscription-Userinfo", "expire=1700000000")
				_, _ = io.WriteString(w, body)
			}))
			defer srv.Close()
			dir := t.TempDir()
			store, err := NewStore(dir)
			if err != nil {
				t.Fatal(err)
			}
			if _, err := store.Update(func(s *State) error {
				s.Subscriptions = []Subscription{{ID: "s", Name: "Sub", URL: srv.URL, Enabled: true}}
				s.Nodes = []Node{refNode("a", "DE", "de.example", uuid)}
				return nil
			}); err != nil {
				t.Fatal(err)
			}
			engine := NewEngine(store, dir, 12345, true)
			defer engine.Shutdown()
			if _, _, _, err := engine.RefreshSubscription(context.Background(), "s"); err == nil {
				t.Error("expected an error")
			}
			st := store.Snapshot()
			if len(st.Nodes) != 1 || st.Nodes[0].ID != "a" {
				t.Errorf("servers were replaced: %+v", st.Nodes)
			}
			if st.Subscriptions[0].LastError == "" || st.Subscriptions[0].ExpireUnix != 1700000000 {
				t.Errorf("subscription status not recorded: %+v", st.Subscriptions[0])
			}
		})
	}
}

func TestPassWall2ReimportReplacesDriftedServers(t *testing.T) {
	res, err := ImportPassWall2(`
config subscribe_list
	option remark 'Sub'
	option url 'https://sub.example/x'

config nodes 'pwnode'
	option remarks 'DE'
	option protocol 'vless'
	option address 'de.example'
	option port '443'
	option uuid 'u1'
	option add_mode '2'
	option group 'Sub'
`, nil)
	if err != nil {
		t.Fatal(err)
	}
	drifted := refNode("drifted", "DE", "de.example", "u1")
	drifted.SubscriptionID = "pw2sub-1"
	st := State{Nodes: []Node{drifted, {ID: "manual", Name: "Mine"}}}
	res.Apply(&st)
	if len(st.Nodes) != 2 || st.Nodes[0].ID != "manual" || st.Nodes[1].ID != "pwnode" {
		t.Fatalf("unexpected servers: %+v", st.Nodes)
	}
}
