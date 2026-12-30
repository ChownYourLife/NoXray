package main

import (
	"context"
	"embed"
	"encoding/json"
	"errors"
	"io"
	"io/fs"
	"net/http"
	"net/url"
	"os"
	"slices"
	"strings"
	"time"
)

//go:embed ui
var uiAssets embed.FS

func NewWebHandler(store *Store, engine *Engine) http.Handler {
	mux := http.NewServeMux()
	uiFS, _ := fs.Sub(uiAssets, "ui")

	serveAsset := func(name, contentType string) http.HandlerFunc {
		data, _ := fs.ReadFile(uiFS, name)
		return func(w http.ResponseWriter, r *http.Request) {
			w.Header().Set("Content-Type", contentType)
			w.Header().Set("Cache-Control", "no-store")
			_, _ = w.Write(data)
		}
	}

	mux.HandleFunc("GET /", func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/" {
			http.NotFound(w, r)
			return
		}
		serveAsset("index.html", "text/html; charset=utf-8")(w, r)
	})
	mux.HandleFunc("GET /style.css", serveAsset("style.css", "text/css; charset=utf-8"))
	mux.HandleFunc("GET /i18n.js", serveAsset("i18n.js", "application/javascript; charset=utf-8"))
	mux.HandleFunc("GET /routing.js", serveAsset("routing.js", "application/javascript; charset=utf-8"))
	mux.HandleFunc("GET /liquid-glass.js", serveAsset("liquid-glass.js", "application/javascript; charset=utf-8"))
	vendorFS, _ := fs.Sub(uiFS, "vendor")
	vendorHandler := http.StripPrefix("/vendor/", http.FileServer(http.FS(vendorFS)))
	mux.HandleFunc("GET /vendor/", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		vendorHandler.ServeHTTP(w, r)
	})
	mux.HandleFunc("GET /app.js", serveAsset("app.js", "application/javascript; charset=utf-8"))
	mux.HandleFunc("GET /favicon.svg", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "image/svg+xml; charset=utf-8")
		w.Header().Set("Cache-Control", "no-store")
		_, _ = io.WriteString(w, renderFaviconSVG(engine.Status()))
	})

	mux.HandleFunc("GET /api/status", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, engine.Status())
	})

	mux.HandleFunc("GET /api/update", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, engine.UpdateStatus())
	})
	updateError := func(w http.ResponseWriter, err error) {
		code := http.StatusBadGateway
		switch err {
		case errUpdateBusy:
			code = http.StatusConflict
		case errProxyRequired, errUpdateUnavailable:
			code = http.StatusBadRequest
		case errUpdateStorage, errUpdateRestart:
			code = http.StatusInternalServerError
		}
		writeError(w, code, err)
	}
	mux.HandleFunc("POST /api/update/check", func(w http.ResponseWriter, r *http.Request) {
		if err := engine.CheckUpdate(r.Context()); err != nil {
			updateError(w, err)
			return
		}
		writeJSON(w, http.StatusOK, engine.UpdateStatus())
	})
	mux.HandleFunc("POST /api/update/apply", func(w http.ResponseWriter, r *http.Request) {
		ctx, cancel := context.WithTimeout(r.Context(), 5*time.Minute)
		defer cancel()
		if err := engine.ApplyUpdate(ctx); err != nil {
			updateError(w, err)
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"update": engine.UpdateStatus(), "restarting": true})
		if f, ok := w.(http.Flusher); ok {
			f.Flush()
		}
	})

	mux.HandleFunc("GET /api/state", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, store.Snapshot())
	})

	mux.HandleFunc("POST /api/connect", func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Kind   string `json:"kind"`
			ID     string `json:"id"`
			NodeID string `json:"nodeId"`
		}
		_ = json.NewDecoder(http.MaxBytesReader(w, r.Body, 64*1024)).Decode(&body)
		t := Target{Kind: body.Kind, ID: body.ID}
		if t.Kind == "" && body.NodeID != "" {
			t = Target{Kind: "node", ID: body.NodeID}
		}
		if err := engine.ConnectTarget(t); err != nil {
			writeError(w, http.StatusBadRequest, err)
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{
			"status": engine.Status(),
			"state":  store.Snapshot(),
		})
	})

	mux.HandleFunc("POST /api/disconnect", func(w http.ResponseWriter, r *http.Request) {
		if err := engine.Disconnect(); err != nil {
			writeError(w, http.StatusInternalServerError, err)
			return
		}
		writeJSON(w, http.StatusOK, engine.Status())
	})

	mux.HandleFunc("POST /api/import", func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Text string `json:"text"`
		}
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 2*1024*1024)).Decode(&body); err != nil {
			writeError(w, http.StatusBadRequest, err)
			return
		}
		ctx, cancel := context.WithTimeout(r.Context(), 25*time.Second)
		defer cancel()
		count, sub, warnings, err := engine.ImportText(ctx, body.Text)
		if err != nil {
			writeError(w, http.StatusBadRequest, err)
			return
		}
		if warnings == nil {
			warnings = []string{}
		}
		writeJSON(w, http.StatusOK, map[string]any{
			"added":        count,
			"subscription": sub,
			"warnings":     warnings,
			"state":        store.Snapshot(),
		})
	})

	mux.HandleFunc("POST /api/import/passwall2", func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			UCIText string `json:"uciText"`
		}
		if r.Body != nil {
			_ = json.NewDecoder(http.MaxBytesReader(w, r.Body, 2*1024*1024)).Decode(&body)
		}
		uciText := body.UCIText
		if strings.TrimSpace(uciText) == "" {
			raw, err := os.ReadFile("/etc/config/passwall2")
			if err != nil {
				writeError(w, http.StatusNotFound, errors.New("could not read /etc/config/passwall2: "+err.Error()))
				return
			}
			uciText = string(raw)
		}

		res, err := ImportPassWall2(uciText, engine.geo)
		if err != nil {
			writeError(w, http.StatusBadRequest, err)
			return
		}
		st, err := store.Update(func(s *State) error {
			res.Apply(s)
			return nil
		})
		if err != nil {
			writeError(w, http.StatusInternalServerError, err)
			return
		}

		configValid := false
		warnings := append([]string{}, res.Warnings...)
		if !st.Target.IsEmpty() {
			cfgBytes, cfgWarns, buildErr := BuildMainConfig(st, st.Target, BuildOptions{
				TProxyPortV4: engine.tproxyPort,
				TProxyPortV6: engine.tproxyPort + 1,
				EnableIPv6:   IPv6Enabled(),
				Geo:          engine.geo,
			})
			warnings = append(warnings, cfgWarns...)
			if buildErr != nil {
				warnings = append(warnings, "Config build check: "+buildErr.Error())
			} else if valErr := ValidateConfig(cfgBytes); valErr != nil {
				warnings = append(warnings, "Xray validation check: "+valErr.Error())
			} else {
				configValid = true
			}
		}
		if warnings == nil {
			warnings = []string{}
		}
		writeJSON(w, http.StatusOK, map[string]any{
			"summary":     res.Summary,
			"warnings":    warnings,
			"configValid": configValid,
			"state":       st,
			"status":      engine.Status(),
		})
	})

	mux.HandleFunc("POST /api/nodes", func(w http.ResponseWriter, r *http.Request) {
		rawBody, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 512*1024))
		if err != nil {
			writeError(w, http.StatusBadRequest, err)
			return
		}
		var patch map[string]json.RawMessage
		if err := json.Unmarshal(rawBody, &patch); err != nil {
			writeError(w, http.StatusBadRequest, err)
			return
		}
		var idHolder struct {
			ID string `json:"id"`
		}
		_ = json.Unmarshal(rawBody, &idHolder)

		var node Node
		isNew := true
		if idHolder.ID != "" {
			if existing, ok := store.FindNode(idHolder.ID); ok {
				node = existing
				isNew = false
			}
		}
		if err := applyNodePatch(&node, rawBody, patch, !isNew); err != nil {
			writeError(w, http.StatusBadRequest, err)
			return
		}
		if node.Proto == "" {
			node.Proto = "vless"
		}
		if node.Proto == "custom" {
			if _, err := FlattenCustomOutbounds(node.CustomJSON, tagProxy); err != nil {
				writeError(w, http.StatusBadRequest, err)
				return
			}
		} else if node.Proto == "tailscale" {
			if _, err := tailscaleOutbound(node, tagProxy, ""); err != nil {
				writeError(w, http.StatusBadRequest, err)
				return
			}
		} else if _, err := buildProtocolOutbound(node, tagProxy); err != nil {
			writeError(w, http.StatusBadRequest, err)
			return
		}
		if isNew {
			if node.ID == "" {
				node.ID = newID()
			}
		}
		st, err := store.Update(func(s *State) error {
			replaced := false
			for i := range s.Nodes {
				if s.Nodes[i].ID == node.ID {
					merged := s.Nodes[i]
					if err := applyNodePatch(&merged, rawBody, patch, true); err != nil {
						return err
					}
					if merged.Proto == "" {
						merged.Proto = "vless"
					}
					if merged.SubscriptionID == "" {
						merged.SubscriptionID = s.Nodes[i].SubscriptionID
					}
					merged.LatencyMs = s.Nodes[i].LatencyMs
					node = merged
					s.Nodes[i] = merged
					replaced = true
					break
				}
			}
			if !replaced {
				s.Nodes = append(s.Nodes, node)
			}
			if s.Target.IsEmpty() {
				s.Target = Target{Kind: "node", ID: node.ID}
			}
			return nil
		})
		if err != nil {
			writeError(w, http.StatusInternalServerError, err)
			return
		}
		stActive := engine.Status()
		if !isNew && stActive.Connected && stActive.ActiveTarget.Kind == "node" && stActive.ActiveTarget.ID == node.ID {
			if err := engine.connectTarget(Target{}, reloadConfig); err != nil {
				writeError(w, http.StatusBadRequest, err)
				return
			}
		}
		writeJSON(w, http.StatusOK, map[string]any{"node": node, "state": st})
	})

	mux.HandleFunc("POST /api/nodes/{id}/sign-in", func(w http.ResponseWriter, r *http.Request) {
		s, err := engine.SignIn(r.PathValue("id"))
		if err != nil {
			writeError(w, http.StatusBadRequest, err)
			return
		}
		writeJSON(w, http.StatusOK, s)
	})

	mux.HandleFunc("POST /api/nodes/{id}/tailscale/logout", func(w http.ResponseWriter, r *http.Request) {
		if err := engine.ResetTailscale(r.PathValue("id")); err != nil {
			writeError(w, http.StatusBadRequest, err)
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{
			"status": engine.Status(),
			"state":  store.Snapshot(),
		})
	})

	mux.HandleFunc("POST /api/nodes/{id}/tailscale/exit-node", func(w http.ResponseWriter, r *http.Request) {
		id := r.PathValue("id")
		var body struct {
			ExitNode string `json:"exitNode"`
		}
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 16*1024)).Decode(&body); err != nil {
			writeError(w, http.StatusBadRequest, err)
			return
		}
		var updated Node
		st, err := store.Update(func(s *State) error {
			for i := range s.Nodes {
				if s.Nodes[i].ID == id && s.Nodes[i].Proto == "tailscale" {
					s.Nodes[i].Address = strings.TrimSpace(body.ExitNode)
					updated = s.Nodes[i]
					return nil
				}
			}
			return errors.New("Tailscale server not found")
		})
		if err != nil {
			writeError(w, http.StatusNotFound, err)
			return
		}
		stActive := engine.Status()
		if stActive.Connected && stActive.ActiveTarget.Kind == "node" && stActive.ActiveTarget.ID == id {
			if err := engine.connectTarget(Target{}, reloadConfig); err != nil {
				writeError(w, http.StatusBadRequest, err)
				return
			}
		}
		writeJSON(w, http.StatusOK, map[string]any{
			"node":   updated,
			"state":  st,
			"status": engine.Status(),
		})
	})

	mux.HandleFunc("POST /api/firewall/reapply", func(w http.ResponseWriter, r *http.Request) {
		if err := engine.ReapplyFirewall(); err != nil {
			writeError(w, http.StatusInternalServerError, err)
			return
		}
		writeJSON(w, http.StatusOK, engine.Status())
	})

	mux.HandleFunc("POST /api/nodes/{id}/duplicate", func(w http.ResponseWriter, r *http.Request) {
		id := r.PathValue("id")
		var copyNode Node
		st, err := store.Update(func(s *State) error {
			for _, n := range s.Nodes {
				if n.ID == id {
					copyNode = n
					copyNode.ID = newID()
					copyNode.SubscriptionID = ""
					copyNode.LatencyMs = 0
					copyNode.Name = strings.TrimSpace(n.DisplayName() + " (copy)")
					s.Nodes = append(s.Nodes, copyNode)
					return nil
				}
			}
			return errors.New("server not found")
		})
		if err != nil {
			writeError(w, http.StatusNotFound, err)
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"node": copyNode, "state": st})
	})

	mux.HandleFunc("GET /api/nodes/{id}/export", func(w http.ResponseWriter, r *http.Request) {
		id := r.PathValue("id")
		node, ok := store.FindNode(id)
		if !ok {
			writeError(w, http.StatusNotFound, errors.New("server not found"))
			return
		}
		if node.Proto == "custom" {
			writeJSON(w, http.StatusOK, map[string]any{"link": node.CustomJSON, "isJson": true})
			return
		}
		link, ok := ExportLink(node)
		if !ok {
			writeError(w, http.StatusBadRequest, errors.New("cannot export this protocol as a link"))
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"link": link, "isJson": false})
	})

	mux.HandleFunc("DELETE /api/nodes/{id}", func(w http.ResponseWriter, r *http.Request) {
		id := r.PathValue("id")
		active := engine.Status().ActiveTarget
		wasActive := active.Kind == "node" && active.ID == id
		st, err := store.Update(func(s *State) error {
			nodes := s.Nodes[:0]
			for _, n := range s.Nodes {
				if n.ID != id {
					nodes = append(nodes, n)
				}
			}
			s.Nodes = nodes
			if s.Target.Kind == "node" && s.Target.ID == id {
				s.Target = Target{}
			}
			return nil
		})
		if err != nil {
			writeError(w, http.StatusInternalServerError, err)
			return
		}
		if wasActive {
			if err := engine.Disconnect(); err != nil {
				writeError(w, http.StatusInternalServerError, err)
				return
			}
		}
		engine.pruneTailscale(false)
		writeJSON(w, http.StatusOK, st)
	})

	mux.HandleFunc("POST /api/subscriptions", func(w http.ResponseWriter, r *http.Request) {
		var sub Subscription
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 64*1024)).Decode(&sub); err != nil {
			writeError(w, http.StatusBadRequest, err)
			return
		}
		if sub.ID != "" {
			// Save settings without re-fetching unless requested; caller can click refresh.
			var found bool
			st, err := store.Update(func(s *State) error {
				for i := range s.Subscriptions {
					if s.Subscriptions[i].ID == sub.ID {
						cur := s.Subscriptions[i]
						cur.Name = sub.Name
						cur.URL = strings.TrimSpace(sub.URL)
						cur.Enabled = sub.Enabled
						cur.AutoUpdateHours = sub.AutoUpdateHours
						cur.UserAgent = sub.UserAgent
						cur.IncludeFilter = sub.IncludeFilter
						cur.ExcludeFilter = sub.ExcludeFilter
						cur.UpdateViaProxy = sub.UpdateViaProxy
						s.Subscriptions[i] = cur
						found = true
						break
					}
				}
				if !found {
					return errors.New("subscription not found")
				}
				return nil
			})
			if err != nil {
				writeError(w, http.StatusNotFound, err)
				return
			}
			writeJSON(w, http.StatusOK, map[string]any{"state": st})
			return
		}

		ctx, cancel := context.WithTimeout(r.Context(), 25*time.Second)
		defer cancel()
		saved, count, warnings, err := engine.AddOrRefreshSubscription(ctx, sub)
		if err != nil {
			writeError(w, http.StatusBadRequest, err)
			return
		}
		if warnings == nil {
			warnings = []string{}
		}
		writeJSON(w, http.StatusOK, map[string]any{
			"added":        count,
			"subscription": saved,
			"warnings":     warnings,
			"state":        store.Snapshot(),
		})
	})

	mux.HandleFunc("POST /api/subscriptions/refresh-all", func(w http.ResponseWriter, r *http.Request) {
		ctx, cancel := context.WithTimeout(r.Context(), 60*time.Second)
		defer cancel()
		st := store.Snapshot()
		totalAdded := 0
		var errs []string
		for _, sub := range st.Subscriptions {
			if !sub.Enabled {
				continue
			}
			_, count, _, err := engine.RefreshSubscription(ctx, sub.ID)
			if err != nil {
				errs = append(errs, sub.Name+": "+err.Error())
			} else {
				totalAdded += count
			}
		}
		writeJSON(w, http.StatusOK, map[string]any{
			"added":  totalAdded,
			"errors": errs,
			"state":  store.Snapshot(),
		})
	})

	mux.HandleFunc("POST /api/subscriptions/{id}/refresh", func(w http.ResponseWriter, r *http.Request) {
		id := r.PathValue("id")
		ctx, cancel := context.WithTimeout(r.Context(), 25*time.Second)
		defer cancel()
		sub, count, warnings, err := engine.RefreshSubscription(ctx, id)
		if err != nil {
			writeError(w, http.StatusBadRequest, err)
			return
		}
		if warnings == nil {
			warnings = []string{}
		}
		writeJSON(w, http.StatusOK, map[string]any{
			"added":        count,
			"subscription": sub,
			"warnings":     warnings,
			"state":        store.Snapshot(),
		})
	})

	mux.HandleFunc("DELETE /api/subscriptions/{id}", func(w http.ResponseWriter, r *http.Request) {
		id := r.PathValue("id")
		active := engine.Status().ActiveTarget
		var deletedActive bool
		st, err := store.Update(func(s *State) error {
			subs := s.Subscriptions[:0]
			for _, sub := range s.Subscriptions {
				if sub.ID != id {
					subs = append(subs, sub)
				}
			}
			s.Subscriptions = subs
			nodes := s.Nodes[:0]
			for _, n := range s.Nodes {
				if n.SubscriptionID == id {
					if active.Kind == "node" && active.ID == n.ID {
						deletedActive = true
					}
					if s.Target.Kind == "node" && s.Target.ID == n.ID {
						s.Target = Target{}
					}
					continue
				}
				nodes = append(nodes, n)
			}
			s.Nodes = nodes
			return nil
		})
		if err != nil {
			writeError(w, http.StatusInternalServerError, err)
			return
		}
		if deletedActive {
			if err := engine.Disconnect(); err != nil {
				writeError(w, http.StatusInternalServerError, err)
				return
			}
		}
		writeJSON(w, http.StatusOK, st)
	})

	testChains := func(w http.ResponseWriter, r *http.Request) {
		results, err := engine.TestChains(r.Context(), r.PathValue("id"))
		if err != nil {
			writeError(w, http.StatusBadRequest, err)
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"latencies": results})
	}
	mux.HandleFunc("POST /api/chains/test", testChains)
	mux.HandleFunc("POST /api/chains/{id}/test", testChains)

	mux.HandleFunc("POST /api/chains", func(w http.ResponseWriter, r *http.Request) {
		var chain ProxyChain
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 128*1024)).Decode(&chain); err != nil {
			writeError(w, http.StatusBadRequest, err)
			return
		}
		if len(chain.Hops) == 0 {
			writeError(w, http.StatusBadRequest, errors.New("select at least one server"))
			return
		}
		chain.LatencyMs = 0
		if chain.ID == "" {
			chain.ID = newID()
		}
		st, err := store.Update(func(s *State) error {
			replaced := false
			for i := range s.Chains {
				if s.Chains[i].ID == chain.ID {
					s.Chains[i] = chain
					replaced = true
					break
				}
			}
			if !replaced {
				s.Chains = append(s.Chains, chain)
			}
			return nil
		})
		if err != nil {
			writeError(w, http.StatusInternalServerError, err)
			return
		}
		stActive := engine.Status()
		if stActive.Connected && stActive.ActiveTarget.Kind == "chain" && stActive.ActiveTarget.ID == chain.ID {
			if err := engine.connectTarget(Target{}, reloadConfig); err != nil {
				writeError(w, http.StatusBadRequest, err)
				return
			}
		}
		writeJSON(w, http.StatusOK, map[string]any{"chain": chain, "state": st})
	})

	mux.HandleFunc("DELETE /api/chains/{id}", func(w http.ResponseWriter, r *http.Request) {
		id := r.PathValue("id")
		active := engine.Status().ActiveTarget
		wasActive := active.Kind == "chain" && active.ID == id
		st, err := store.Update(func(s *State) error {
			out := s.Chains[:0]
			for _, c := range s.Chains {
				if c.ID != id {
					out = append(out, c)
				}
			}
			s.Chains = out
			if s.Target.Kind == "chain" && s.Target.ID == id {
				s.Target = Target{}
			}
			return nil
		})
		if err != nil {
			writeError(w, http.StatusInternalServerError, err)
			return
		}
		if wasActive {
			if err := engine.Disconnect(); err != nil {
				writeError(w, http.StatusInternalServerError, err)
				return
			}
		}
		writeJSON(w, http.StatusOK, st)
	})

	mux.HandleFunc("POST /api/rules", func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Rules    []RoutingRule `json:"rules"`
			Rule     *RoutingRule  `json:"rule"`
			Position *int          `json:"position"`
		}
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 512*1024)).Decode(&body); err != nil {
			writeError(w, http.StatusBadRequest, err)
			return
		}
		if (body.Rule == nil) == (body.Rules == nil) {
			writeError(w, http.StatusBadRequest, errors.New("supply one rule or a list of rules"))
			return
		}
		st, err := store.Update(func(s *State) error {
			builder := newConfigBuilder(*s, engine.geo)
			if body.Rules != nil {
				for i := range body.Rules {
					rule := &body.Rules[i]
					if rule.ID == "" {
						rule.ID = newID()
					}
					if rule.Enabled {
						if err := builder.validateRule(*rule); err != nil {
							return err
						}
					}
				}
				s.Routing.Rules = body.Rules
				return nil
			}
			rule := *body.Rule
			if err := builder.validateRule(rule); err != nil {
				return err
			}
			rules := s.Routing.Rules
			pos := len(rules)
			if rule.ID == "" {
				rule.ID = newID()
			} else {
				for i, existing := range rules {
					if existing.ID == rule.ID {
						pos = i
						rules = slices.Delete(rules, i, i+1)
						break
					}
				}
			}
			if body.Position != nil {
				pos = *body.Position
			}
			if pos < 0 || pos > len(rules) {
				return errors.New("invalid rule priority")
			}
			s.Routing.Rules = slices.Insert(rules, pos, rule)
			return nil
		})
		if err != nil {
			writeError(w, http.StatusBadRequest, err)
			return
		}
		if err := engine.connectTarget(Target{}, reloadConfig); err != nil {
			writeError(w, http.StatusBadRequest, err)
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"state": st, "status": engine.Status()})
	})

	mux.HandleFunc("POST /api/rules/quick", func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Name         string `json:"name"`
			Domain       string `json:"domain"`
			IP           string `json:"ip"`
			SourceIP     string `json:"sourceIp"`
			OutboundKind string `json:"outboundKind"`
			OutboundID   string `json:"outboundId"`
		}
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 64*1024)).Decode(&body); err != nil {
			writeError(w, http.StatusBadRequest, err)
			return
		}
		if body.OutboundKind == "" {
			body.OutboundKind = "direct"
		}
		rule := RoutingRule{
			ID:       newID(),
			Name:     strings.TrimSpace(body.Name),
			Enabled:  true,
			Outbound: RuleOutbound{Kind: body.OutboundKind, ID: body.OutboundID},
		}
		if d := strings.TrimSpace(body.Domain); d != "" {
			rule.Domains = []string{d}
			if rule.Name == "" {
				rule.Name = d
			}
		}
		if ip := strings.TrimSpace(body.IP); ip != "" {
			rule.IPs = []string{ip}
			if rule.Name == "" {
				rule.Name = ip
			}
		}
		if src := strings.TrimSpace(body.SourceIP); src != "" {
			rule.SourceIPs = []string{src}
			if rule.Name == "" {
				rule.Name = "LAN " + src
			}
		}
		st, err := store.Update(func(s *State) error {
			// Prepend quick rules so they take precedence over later rules.
			s.Routing.Rules = append([]RoutingRule{rule}, s.Routing.Rules...)
			return nil
		})
		if err != nil {
			writeError(w, http.StatusInternalServerError, err)
			return
		}
		if err := engine.connectTarget(Target{}, reloadConfig); err != nil {
			writeError(w, http.StatusBadRequest, err)
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"rule": rule, "state": st, "status": engine.Status()})
	})

	mux.HandleFunc("DELETE /api/rules/{id}", func(w http.ResponseWriter, r *http.Request) {
		id := r.PathValue("id")
		st, err := store.Update(func(s *State) error {
			out := s.Routing.Rules[:0]
			for _, rule := range s.Routing.Rules {
				if rule.ID != id {
					out = append(out, rule)
				}
			}
			s.Routing.Rules = out
			return nil
		})
		if err != nil {
			writeError(w, http.StatusInternalServerError, err)
			return
		}
		if err := engine.connectTarget(Target{}, reloadConfig); err != nil {
			writeError(w, http.StatusBadRequest, err)
			return
		}
		writeJSON(w, http.StatusOK, st)
	})

	mux.HandleFunc("GET /api/devices", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, map[string]any{"devices": ReadLANDevices()})
	})

	mux.HandleFunc("GET /api/connections", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, map[string]any{"connections": engine.logs.Connections()})
	})

	mux.HandleFunc("DELETE /api/connections", func(w http.ResponseWriter, r *http.Request) {
		engine.logs.ClearConnections()
		writeJSON(w, http.StatusOK, map[string]any{"connections": []ConnectionEntry{}})
	})

	mux.HandleFunc("GET /api/logs", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, map[string]any{"logs": engine.logs.Logs()})
	})

	mux.HandleFunc("DELETE /api/logs", func(w http.ResponseWriter, r *http.Request) {
		engine.logs.ClearLogs()
		writeJSON(w, http.StatusOK, map[string]any{"logs": []LogEntry{}})
	})

	mux.HandleFunc("GET /api/inspect", func(w http.ResponseWriter, r *http.Request) {
		cfg, nft := engine.Inspect()
		writeJSON(w, http.StatusOK, map[string]any{"xrayConfig": cfg, "nftRules": nft})
	})

	mux.HandleFunc("POST /api/leak-test", func(w http.ResponseWriter, r *http.Request) {
		ctx, cancel := context.WithTimeout(r.Context(), 45*time.Second)
		defer cancel()
		report, err := engine.RunLeakTest(ctx)
		if err != nil {
			writeError(w, http.StatusBadGateway, err)
			return
		}
		writeJSON(w, http.StatusOK, report)
	})

	mux.HandleFunc("POST /api/nodes/{id}/ping", pingHandler(engine, dialPing))

	mux.HandleFunc("POST /api/test", func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			NodeID string `json:"nodeId"`
		}
		_ = json.NewDecoder(http.MaxBytesReader(w, r.Body, 16*1024)).Decode(&body)
		ctx, cancel := context.WithTimeout(r.Context(), 60*time.Second)
		defer cancel()
		if body.NodeID != "" {
			ms, err := engine.TestSingle(ctx, body.NodeID)
			if err != nil {
				writeError(w, http.StatusBadRequest, err)
				return
			}
			writeJSON(w, http.StatusOK, map[string]any{"latencyMs": ms, "state": store.Snapshot()})
			return
		}
		if _, err := engine.TestAll(ctx); err != nil {
			writeError(w, http.StatusInternalServerError, err)
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"state": store.Snapshot()})
	})

	mux.HandleFunc("POST /api/fastest", func(w http.ResponseWriter, r *http.Request) {
		ctx, cancel := context.WithTimeout(r.Context(), 60*time.Second)
		defer cancel()
		best, err := engine.SelectFastest(ctx)
		if err != nil {
			writeError(w, http.StatusBadRequest, err)
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{
			"best":   best,
			"status": engine.Status(),
			"state":  store.Snapshot(),
		})
	})

	mux.HandleFunc("POST /api/settings", func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Routing  *RoutingSettings `json:"routing"`
			Settings *AppSettings     `json:"settings"`
			Target   *Target          `json:"target"`
		}
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 256*1024)).Decode(&body); err != nil {
			writeError(w, http.StatusBadRequest, err)
			return
		}
		if body.Settings != nil || body.Routing != nil {
			cur := store.Snapshot()
			if body.Settings != nil {
				cur.Settings = *body.Settings
			}
			if body.Routing != nil {
				cur.Routing = *body.Routing
			}
			if _, _, err := dnsEndpoints(cur.Settings.DNS, cur.Routing.Mode == "direct"); err != nil {
				writeError(w, http.StatusBadRequest, err)
				return
			}
		}
		st, err := store.Update(func(s *State) error {
			if body.Routing != nil {
				// Preserve existing rules if caller omitted them (e.g. partial routing toggle update).
				if body.Routing.Rules == nil {
					body.Routing.Rules = s.Routing.Rules
				}
				s.Routing = *body.Routing
			}
			if body.Settings != nil {
				s.Settings = *body.Settings
			}
			if body.Target != nil {
				s.Target = *body.Target
			}
			return nil
		})
		if err != nil {
			writeError(w, http.StatusInternalServerError, err)
			return
		}
		engine.logs.SetLevel(st.Settings.Inbound.LogLevel)
		engine.logs.SetAccess(st.Settings.Inbound.AccessLog)

		if err := engine.connectTarget(Target{}, reloadConfig); err != nil {
			writeError(w, http.StatusBadRequest, err)
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{
			"state":  st,
			"status": engine.Status(),
		})
	})

	mux.HandleFunc("POST /api/geo/update", func(w http.ResponseWriter, r *http.Request) {
		ctx, cancel := context.WithTimeout(r.Context(), 3*time.Minute)
		defer cancel()
		if err := engine.UpdateGeo(ctx); err != nil {
			writeError(w, http.StatusBadGateway, err)
			return
		}
		writeJSON(w, http.StatusOK, engine.Status())
	})

	mux.HandleFunc("GET /api/backup", func(w http.ResponseWriter, r *http.Request) {
		data, err := store.ExportJSON()
		if err != nil {
			writeError(w, http.StatusInternalServerError, err)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		w.Header().Set("Content-Disposition", `attachment; filename="noxray-openwrt-state.json"`)
		_, _ = w.Write(data)
	})

	mux.HandleFunc("POST /api/restore", func(w http.ResponseWriter, r *http.Request) {
		body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 4*1024*1024))
		if err != nil {
			writeError(w, http.StatusBadRequest, err)
			return
		}
		st, err := store.RestoreJSON(body)
		if err != nil {
			writeError(w, http.StatusBadRequest, err)
			return
		}
		engine.logs.SetLevel(st.Settings.Inbound.LogLevel)
		engine.logs.SetAccess(st.Settings.Inbound.AccessLog)
		if status := engine.Status(); status.Connected {
			if !st.Target.IsEmpty() {
				err = engine.connectTarget(st.Target, reloadConfig)
			} else {
				err = engine.Disconnect()
			}
		} else {
			err = engine.ApplyIdleFirewall()
		}
		if err != nil {
			writeError(w, http.StatusBadRequest, err)
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{
			"state":  st,
			"status": engine.Status(),
		})
	})

	return sameOriginGuard(mux)
}

func sameOriginGuard(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("X-Content-Type-Options", "nosniff")
		w.Header().Set("Referrer-Policy", "no-referrer")
		if strings.HasPrefix(r.URL.Path, "/api/") {
			w.Header().Set("Cache-Control", "no-store")
			if r.Header.Get("Sec-Fetch-Site") == "cross-site" {
				http.Error(w, `{"error":"cross-site request blocked"}`, http.StatusForbidden)
				return
			}
		}
		if r.Method != http.MethodGet && r.Method != http.MethodHead && r.Method != http.MethodOptions {
			if origin := r.Header.Get("Origin"); origin != "" {
				u, err := url.Parse(origin)
				if err != nil || !strings.EqualFold(u.Host, r.Host) {
					http.Error(w, `{"error":"cross-origin request blocked"}`, http.StatusForbidden)
					return
				}
			}
		}
		next.ServeHTTP(w, r)
	})
}

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(v)
}

func writeError(w http.ResponseWriter, code int, err error) {
	writeJSON(w, code, map[string]string{"error": err.Error()})
}

// applyNodePatch merges a JSON node payload onto dst. For existing nodes,
// omitted top-level and nested object keys are preserved so partial edits
// (such as renaming an imported WireGuard or VLESS node) never discard fields
// that the editor does not expose or did not send.
func applyNodePatch(dst *Node, rawBody []byte, patch map[string]json.RawMessage, existing bool) error {
	if !existing {
		return json.Unmarshal(rawBody, dst)
	}
	origProto := dst.Proto
	if rawProto, ok := patch["proto"]; ok {
		var nextProto string
		if err := json.Unmarshal(rawProto, &nextProto); err != nil {
			return err
		}
		if nextProto != "" && origProto != "" && nextProto != origProto {
			// Protocol changed explicitly: replace protocol-specific fields while keeping identity/metadata.
			subID := dst.SubscriptionID
			lat := dst.LatencyMs
			id := dst.ID
			*dst = Node{}
			if err := json.Unmarshal(rawBody, dst); err != nil {
				return err
			}
			dst.ID = id
			if dst.SubscriptionID == "" {
				dst.SubscriptionID = subID
			}
			dst.LatencyMs = lat
			return nil
		}
	}

	// Start from existing struct: json.Unmarshal updates only fields present in
	// rawBody and preserves omitted fields at both top-level and nested structs.
	// Guard against explicit null nested objects wiping existing sub-structs.
	base := *dst
	if err := json.Unmarshal(rawBody, dst); err != nil {
		return err
	}
	isNullRaw := func(key string) bool {
		raw, ok := patch[key]
		return ok && strings.TrimSpace(string(raw)) == "null"
	}
	if isNullRaw("transport") {
		dst.Transport = base.Transport
	}
	if isNullRaw("tls") {
		dst.TLS = base.TLS
	}
	if isNullRaw("hysteria") {
		dst.Hysteria = base.Hysteria
	}
	if isNullRaw("wireguard") {
		dst.WireGuard = base.WireGuard
	}
	dst.ID = base.ID
	if dst.SubscriptionID == "" {
		dst.SubscriptionID = base.SubscriptionID
	}
	dst.LatencyMs = base.LatencyMs
	return nil
}

func renderFaviconSVG(st StatusSnapshot) string {
	ring := `<circle cx="32" cy="32" r="29" fill="none" stroke="rgba(255,255,255,0.22)" stroke-width="4"/>`
	dot := ""
	foxOpacity := ` opacity="0.48"`
	switch {
	case st.Connecting:
		ring = `<circle cx="32" cy="32" r="29" fill="none" stroke="#FFB347" stroke-width="4.5" stroke-dasharray="10 6" stroke-linecap="round"/>`
		foxOpacity = ""
	case st.Connected:
		ring = `<path d="M 32 3 A 29 29 0 0 0 32 61" fill="none" stroke="#1E6BFF" stroke-width="4.5" stroke-linecap="round"/>` +
			`<path d="M 32 3 A 29 29 0 0 1 32 61" fill="none" stroke="#FF8A00" stroke-width="4.5" stroke-linecap="round"/>`
		dot = `<circle cx="54" cy="54" r="6" fill="#2FD388" stroke="#0B1222" stroke-width="2"/>`
		foxOpacity = ""
	case st.KillSwitchLockdown:
		ring = `<circle cx="32" cy="32" r="29" fill="none" stroke="#F0848F" stroke-width="4.5"/>`
		dot = `<circle cx="54" cy="54" r="6" fill="#F0848F" stroke="#0B1222" stroke-width="2"/>`
		foxOpacity = ` opacity="0.55"`
	}
	return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64">` +
		`<circle cx="32" cy="32" r="31" fill="#0B1222"/>` +
		ring +
		`<g transform="translate(13,13) scale(0.374)"` + foxOpacity + `>` +
		`<path fill="#1E6BFF" fill-rule="evenodd" d="M12.59,0 L13.95,36.9 L0,60.03 L26.7,71.6 L50.85,100 L51.19,71.43 L40.31,71.26 L45.92,28.74 L39.63,26.53 Z M23.47,46.43 L24.32,46.43 L41.32,53.4 L33.16,56.97 Z"/>` +
		`<path fill="#E8EEF9" d="M18.54,11.22 L18.03,34.35 L34.87,26.87 Z"/>` +
		`<path fill="#E8EEF9" d="M0.17,60.2 L27.04,71.77 L50.68,100 L51.02,71.43 L40.48,71.43 L40.31,69.56 L17.69,58.5 Z"/>` +
		`<path fill="#FF8A00" fill-rule="evenodd" d="M88.94,0 L62.08,26.53 L59.86,27.21 L55.78,56.46 L65.48,56.46 L65.65,56.97 L53.4,96.94 L74.83,71.6 L101.53,60.03 L87.58,36.73 Z M78.06,46.43 L68.37,56.97 L60.21,53.4 L77.72,46.26 Z"/>` +
		`<path fill="#E8EEF9" d="M83.16,11.22 L66.84,26.87 L83.5,34.35 Z"/>` +
		`<path fill="#E8EEF9" d="M101.36,60.2 L83.84,58.5 L62.08,69.22 L61.4,70.58 L53.4,96.94 L74.83,71.6 Z"/>` +
		`</g>` + dot + `</svg>`
}
