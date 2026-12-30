package main

import (
	"context"
	"flag"
	"fmt"
	"log"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/xtls/xray-core/core"
)

// Overridden by build.sh from the Flutter pubspec.
var AppVersion = "1.1.3"

func main() {
	dataDir := flag.String("data", "/etc/noxray", "directory for persistent state.json")
	assetsDir := flag.String("assets", "/usr/share/noxray", "directory containing geoip.dat and geosite.dat")
	listenAddr := flag.String("listen", ":9090", "HTTP Web UI listen address")
	tproxyPort := flag.Int("tproxy-port", TProxyPortV4, "nftables TPROXY IPv4 port (IPv6 uses port+1)")
	noTProxy := flag.Bool("no-tproxy", false, "disable nftables and policy routing (for local dev/testing)")
	showVersion := flag.Bool("version", false, "print version and exit")
	probe := flag.Bool("probe", false, "run one isolated latency test from stdin")
	signIn := flag.String("sign-in", "", "sign in the Tailscale device in this folder, with the config from stdin")
	bootGuard := flag.Bool("boot-guard", false, "install the configured kill switch before networking starts")
	flag.Parse()
	if *probe {
		fmt.Println(runProbe(os.Stdin))
		return
	}
	if *signIn != "" {
		if err := runSignIn(os.Stdin, *signIn); err != nil {
			log.Fatal(err)
		}
		return
	}

	if *showVersion {
		fmt.Printf("noxray-openwrt %s (Xray-core %s)\n", AppVersion, core.Version())
		return
	}

	store, err := NewStore(*dataDir)
	if err != nil {
		log.Fatalf("store init: %v", err)
	}
	if *bootGuard {
		cfg := idleFirewall(store.Snapshot().Settings)
		if cfg.Mode == FirewallKillSwitchOnly {
			if err := ApplyFirewall(cfg); err != nil {
				log.Fatal(err)
			}
		}
		return
	}
	engine := NewEngine(store, *assetsDir, *tproxyPort, *noTProxy)

	// Also install the idle policy on manual starts and procd respawns.
	if err := engine.applyIdle(true); err != nil {
		log.Printf("warning: idle firewall setup failed: %v", err)
	}

	st := store.Snapshot()
	bootCtx, bootCancel := context.WithCancel(context.Background())
	if st.Settings.AutoConnect {
		go func() {
			for {
				cur := store.Snapshot()
				if !cur.Settings.AutoConnect || engine.isConnected() {
					return
				}
				target := cur.Target
				if target.IsEmpty() && cur.SelectedID != "" {
					target = Target{Kind: "node", ID: cur.SelectedID}
				}
				if target.IsEmpty() && len(cur.Nodes) > 0 {
					target = Target{Kind: "auto"}
				}
				if !target.IsEmpty() {
					if err := engine.connectTarget(target, bootConnect); err != nil {
						log.Printf("auto-connect failed (retrying in 5s): %v", err)
						if cur.Settings.KillSwitch.Enabled && cur.Settings.KillSwitch.KeepOnDisconnect && hasDirectRules(cur) && !engine.Status().DirectRulesActive {
							if idleErr := engine.ApplyIdleFirewall(); idleErr != nil {
								log.Printf("Direct rules unavailable: %v", idleErr)
							}
						}
					} else {
						log.Printf("auto-connected to %s:%s", target.Kind, target.ID)
						return
					}
				}
				select {
				case <-bootCtx.Done():
					return
				case <-time.After(5 * time.Second):
				}
			}
		}()
	}

	srv := &http.Server{
		Addr:              *listenAddr,
		Handler:           NewWebHandler(store, engine),
		ReadHeaderTimeout: 10 * time.Second,
		IdleTimeout:       60 * time.Second,
		MaxHeaderBytes:    32 << 10,
	}

	go func() {
		log.Printf("NoXray OpenWrt %s listening on %s (Xray %s, tproxy=%v)", AppVersion, *listenAddr, core.Version(), !*noTProxy)
		if err := srv.ListenAndServe(); err != nil && err != http.ErrServerClosed {
			log.Fatalf("http server: %v", err)
		}
	}()

	sigCh := make(chan os.Signal, 1)
	signal.Notify(sigCh, syscall.SIGINT, syscall.SIGTERM, syscall.SIGHUP)
	for {
		sig := <-sigCh
		if sig == syscall.SIGHUP {
			log.Printf("received SIGHUP, reapplying firewall rules")
			if err := engine.ReapplyFirewall(); err != nil {
				log.Printf("firewall reapply failed: %v", err)
			}
			continue
		}
		log.Printf("received %s, shutting down", sig)
		break
	}
	bootCancel()

	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	_ = srv.Shutdown(ctx)
	engine.Shutdown()
}
