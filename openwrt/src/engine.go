package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"

	xlog "github.com/xtls/xray-core/common/log"
	xnet "github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/common/session"
	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/features/dns"
	"github.com/xtls/xray-core/features/routing"
	"github.com/xtls/xray-core/features/stats"
	_ "github.com/xtls/xray-core/main/distro/all"
)

type TrafficPoint struct {
	Time       int64 `json:"time"`
	ProxyUp    int64 `json:"proxyUp"`
	ProxyDown  int64 `json:"proxyDown"`
	DirectUp   int64 `json:"directUp"`
	DirectDown int64 `json:"directDown"`
}

type StatusSnapshot struct {
	AppVersion         string         `json:"appVersion"`
	Arch               string         `json:"arch"`
	Update             UpdateStatus   `json:"update"`
	Connected          bool           `json:"connected"`
	Connecting         bool           `json:"connecting"`
	Degraded           bool           `json:"degraded"`
	DegradedReason     string         `json:"degradedReason,omitempty"`
	RestartCount       int            `json:"restartCount,omitempty"`
	NextRetrySec       int            `json:"nextRetrySec,omitempty"`
	TProxyActive       bool           `json:"tproxyActive"`
	NftTablePresent    bool           `json:"nftTablePresent"`
	KillSwitch         bool           `json:"killSwitch"`
	KillSwitchLockdown bool           `json:"killSwitchLockdown"`
	DirectRulesActive  bool           `json:"directRulesActive"`
	ActiveTarget       Target         `json:"activeTarget"`
	ActiveName         string         `json:"activeName,omitempty"`
	UptimeSec          int64          `json:"uptimeSec"`
	ProxyUp            int64          `json:"proxyUp"`
	ProxyDown          int64          `json:"proxyDown"`
	DirectUp           int64          `json:"directUp"`
	DirectDown         int64          `json:"directDown"`
	ProxyUpRate        int64          `json:"proxyUpRate"`
	ProxyDownRate      int64          `json:"proxyDownRate"`
	DirectUpRate       int64          `json:"directUpRate"`
	DirectDownRate     int64          `json:"directDownRate"`
	History            []TrafficPoint `json:"history"`
	Warnings           []string       `json:"warnings"`
	Alerts             []AccountAlert `json:"alerts"`
	LastError          string         `json:"lastError,omitempty"`
	CoreVersion        string         `json:"coreVersion"`
	Geo                GeoStatus      `json:"geo"`
	Health             RouterHealth   `json:"health"`

	Tailscale map[string]TailscaleDeviceStatus `json:"tailscale,omitempty"` // by server
}

type instanceStarter func(cfg *core.Config, st State) (*core.Instance, error)
type instanceHealthProbe func(inst *core.Instance) error

type Engine struct {
	updater    routerUpdater
	store      *Store
	geo        *GeoIndex
	logs       *LogHub
	assetsDir  string
	tproxyPort int
	noTProxy   bool

	tailscaleDir string // one folder per Tailscale server, with the device's private keys

	stopCh chan struct{}
	wg     sync.WaitGroup

	transition       sync.Mutex // serialize connect, disconnect and firewall changes
	probeSlots       chan struct{}
	mu               sync.Mutex
	lockdown         bool
	activeKillSwitch bool
	applyFirewall    func(FirewallConfig) error
	checkFirewall    func() (bool, error)
	startInstance    instanceStarter
	healthProbe      instanceHealthProbe
	healthProbes     systemHealthProbes
	watchdogInterval time.Duration
	backoffBase      time.Duration
	backoffMax       time.Duration
	instance         *core.Instance
	connected        bool
	connecting       bool
	degraded         bool
	degradedReason   string
	desiredConnected bool
	desiredTarget    Target
	restartAttempts  int
	nextRetryAt      time.Time
	lastFirewallCfg  FirewallConfig
	hasFirewallCfg   bool
	tproxyActive     bool
	activeTarget     Target
	activeName       string
	startedAt        time.Time
	warnings         []string
	lastError        string
	lastConfig       string
	lastNftRules     string
	lastProxyUp      int64
	lastProxyDown    int64
	lastDirUp        int64
	lastDirDown      int64
	proxyUpRate      int64
	proxyDownRate    int64
	dirUpRate        int64
	dirDownRate      int64
	history          []TrafficPoint
	signingIn        map[string]bool // Tailscale servers, by ID
}

func defaultStartInstance(loaded *core.Config, st State) (*core.Instance, error) {
	inst, err := core.New(loaded)
	if err != nil {
		return nil, err
	}
	remote, _, _ := dnsEndpoints(st.Settings.DNS, st.Routing.Mode == "direct")
	if err := installDoH(inst, remote); err != nil {
		_ = inst.Close()
		return nil, err
	}
	if err := inst.Start(); err != nil {
		_ = inst.Close()
		return nil, err
	}
	return inst, nil
}

func defaultInstanceHealthProbe(inst *core.Instance) error {
	if inst == nil {
		return errors.New("core instance is nil")
	}
	if !inst.IsRunning() {
		return errors.New("core instance is not running")
	}
	if inst.GetFeature(routing.RouterType()) == nil {
		return errors.New("core routing feature unavailable")
	}
	return nil
}

func NewEngine(store *Store, assetsDir string, tproxyPort int, noTProxy bool) *Engine {
	if tproxyPort <= 0 {
		tproxyPort = TProxyPortV4
	}
	if assetsDir != "" {
		_ = os.Setenv("XRAY_LOCATION_ASSET", assetsDir)
	}
	logs := NewLogHub()
	inbound := store.Snapshot().Settings.Inbound
	logs.SetLevel(inbound.LogLevel)
	logs.SetAccess(inbound.AccessLog)
	xlog.RegisterHandler(logs)

	e := &Engine{
		updater:          routerUpdater{ops: defaultUpdaterOps()},
		store:            store,
		geo:              NewGeoIndex(assetsDir),
		logs:             logs,
		assetsDir:        assetsDir,
		tproxyPort:       tproxyPort,
		noTProxy:         noTProxy,
		stopCh:           make(chan struct{}),
		probeSlots:       make(chan struct{}, 2),
		history:          make([]TrafficPoint, 0, 60),
		startInstance:    defaultStartInstance,
		healthProbe:      defaultInstanceHealthProbe,
		healthProbes:     defaultSystemHealthProbes(),
		watchdogInterval: 5 * time.Second,
		backoffBase:      2 * time.Second,
		backoffMax:       60 * time.Second,

		tailscaleDir: filepath.Join(filepath.Dir(store.path), "tailscale"),
		signingIn:    map[string]bool{},
	}
	e.pruneTailscale(true)
	if !noTProxy {
		e.applyFirewall = ApplyFirewall
		e.checkFirewall = FirewallTablePresent
	}
	e.wg.Add(3)
	go e.trafficLoop()
	go e.schedulerLoop()
	go e.watchdogLoop()
	return e
}

func (e *Engine) trafficLoop() {
	defer e.wg.Done()
	ticker := time.NewTicker(time.Second)
	defer ticker.Stop()
	for {
		select {
		case <-e.stopCh:
			return
		case <-ticker.C:
			e.sampleTraffic()
		}
	}
}

func (e *Engine) sampleTraffic() {
	e.mu.Lock()
	defer e.mu.Unlock()
	if !e.connected || e.instance == nil {
		e.proxyUpRate = 0
		e.proxyDownRate = 0
		e.dirUpRate = 0
		e.dirDownRate = 0
		return
	}
	pUp, pDown, dUp, dDown := readTrafficCounters(e.instance)
	e.proxyUpRate = maxZero(pUp - e.lastProxyUp)
	e.proxyDownRate = maxZero(pDown - e.lastProxyDown)
	e.dirUpRate = maxZero(dUp - e.lastDirUp)
	e.dirDownRate = maxZero(dDown - e.lastDirDown)
	e.lastProxyUp = pUp
	e.lastProxyDown = pDown
	e.lastDirUp = dUp
	e.lastDirDown = dDown
	e.history = appendBounded(e.history, TrafficPoint{
		Time:       time.Now().Unix(),
		ProxyUp:    e.proxyUpRate,
		ProxyDown:  e.proxyDownRate,
		DirectUp:   e.dirUpRate,
		DirectDown: e.dirDownRate,
	}, 60)
}

func maxZero(v int64) int64 {
	if v < 0 {
		return 0
	}
	return v
}

func (e *Engine) schedulerLoop() {
	defer e.wg.Done()
	ticker := time.NewTicker(15 * time.Minute)
	defer ticker.Stop()
	for {
		select {
		case <-e.stopCh:
			return
		case <-ticker.C:
			st := e.store.Snapshot()
			now := time.Now().Unix()
			for _, sub := range st.Subscriptions {
				if !sub.Enabled || sub.AutoUpdateHours <= 0 {
					continue
				}
				if now-sub.UpdatedUnix >= int64(sub.AutoUpdateHours)*3600 {
					ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
					if _, _, _, err := e.RefreshSubscription(ctx, sub.ID); err != nil {
						e.logs.AddDaemon("warning", fmt.Sprintf("Auto-refresh %q failed: %v", sub.Name, err))
					} else {
						e.logs.AddDaemon("info", fmt.Sprintf("Auto-refreshed subscription %q", sub.Name))
					}
					cancel()
				}
			}
			if st.Settings.GeoUpdateDays > 0 {
				gst := e.geo.Status()
				if gst.AgeDays < 0 || gst.AgeDays >= st.Settings.GeoUpdateDays {
					ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
					if err := e.UpdateGeo(ctx); err != nil {
						e.logs.AddDaemon("warning", fmt.Sprintf("Auto geo update failed: %v", err))
					} else {
						e.logs.AddDaemon("info", "Updated geoip.dat and geosite.dat")
					}
					cancel()
				}
			}
		}
	}
}

func idleFirewall(settings AppSettings) FirewallConfig {
	mode := FirewallOff
	ks := settings.KillSwitch
	if ks.Enabled && (ks.KeepOnDisconnect || settings.AutoConnect) {
		mode = FirewallKillSwitchOnly
	}
	return FirewallConfig{Mode: mode, KillSwitch: ks.Enabled, LANDevice: os.Getenv("NOXRAY_LAN_DEVICE")}
}

// Caller holds mu. Publish only successfully committed firewall state.
func (e *Engine) installFirewall(cfg FirewallConfig) error {
	if e.applyFirewall != nil {
		if err := e.applyFirewall(cfg); err != nil {
			e.lastError = err.Error()
			return err
		}
	}
	e.lastFirewallCfg = cfg
	e.hasFirewallCfg = true
	e.lastNftRules = RenderNftRules(cfg)
	e.tproxyActive = e.applyFirewall != nil && cfg.Mode == FirewallTProxy
	e.lockdown = e.applyFirewall != nil && cfg.Mode == FirewallKillSwitchOnly
	e.activeKillSwitch = e.applyFirewall != nil && cfg.Mode != FirewallOff && cfg.KillSwitch
	return nil
}

func (e *Engine) watchdogLoop() {
	defer e.wg.Done()
	e.mu.Lock()
	interval := e.watchdogInterval
	e.mu.Unlock()
	if interval <= 0 {
		interval = 5 * time.Second
	}
	ticker := time.NewTicker(interval)
	defer ticker.Stop()
	for {
		select {
		case <-e.stopCh:
			return
		case <-ticker.C:
			e.watchdogTick()
		}
	}
}

func (e *Engine) backoffDelay(attempt int) time.Duration {
	base := e.backoffBase
	if base <= 0 {
		base = 2 * time.Second
	}
	maxD := e.backoffMax
	if maxD < base {
		maxD = 60 * time.Second
	}
	d := base
	for i := 1; i < attempt; i++ {
		if d >= maxD/2 {
			return maxD
		}
		d *= 2
	}
	if d > maxD {
		return maxD
	}
	return d
}

// watchdogTick checks the live instance health (and firewall presence if active)
// and recovers dead or degraded instances with exponential backoff.
func (e *Engine) watchdogTick() {
	e.mu.Lock()
	if e.connecting {
		e.mu.Unlock()
		return
	}
	desired := e.desiredConnected
	target := e.desiredTarget
	connected := e.connected
	inst := e.instance
	probe := e.healthProbe
	nextRetry := e.nextRetryAt
	e.mu.Unlock()

	if !desired || target.IsEmpty() {
		return
	}

	if connected {
		var probeErr error
		if probe != nil {
			probeErr = probe(inst)
		} else if inst == nil {
			probeErr = errors.New("core instance is nil")
		}
		if probeErr == nil {
			// Healthy: ensure any stale degraded flag from a prior transient failure is cleared.
			e.mu.Lock()
			if e.connected && e.degraded && !strings.HasPrefix(e.degradedReason, "Reload failed") {
				e.degraded = false
				e.degradedReason = ""
				e.restartAttempts = 0
				e.nextRetryAt = time.Time{}
			}
			e.mu.Unlock()
			return
		}
		e.logs.AddDaemon("error", "Watchdog health probe failed: "+probeErr.Error())
		e.mu.Lock()
		e.degraded = true
		e.degradedReason = "Core health probe failed: " + probeErr.Error()
		e.lastError = e.degradedReason
		if e.restartAttempts == 0 {
			e.nextRetryAt = time.Now()
		}
		nextRetry = e.nextRetryAt
		e.mu.Unlock()
	}

	if !nextRetry.IsZero() && time.Now().Before(nextRetry) {
		return
	}

	e.mu.Lock()
	e.restartAttempts++
	attempt := e.restartAttempts
	delay := e.backoffDelay(attempt)
	e.nextRetryAt = time.Now().Add(delay)
	e.mu.Unlock()

	e.logs.AddDaemon("warning", fmt.Sprintf("Watchdog attempting recovery (attempt %d, next backoff %s)", attempt, delay))
	if err := e.connectTarget(target, watchdogRecover); err != nil {
		e.mu.Lock()
		e.degraded = true
		e.degradedReason = fmt.Sprintf("Recovery attempt %d failed: %v", attempt, err)
		e.lastError = err.Error()
		e.mu.Unlock()
		e.logs.AddDaemon("error", fmt.Sprintf("Watchdog recovery attempt %d failed: %v", attempt, err))
		return
	}
	e.mu.Lock()
	e.degraded = false
	e.degradedReason = ""
	e.restartAttempts = 0
	e.nextRetryAt = time.Time{}
	e.mu.Unlock()
	e.logs.AddDaemon("info", "Watchdog recovered core instance")
}

// ReapplyFirewall reapplies the active (or idle) nftables ruleset, e.g. after
// an external full firewall flush or fw4 hook trigger.
func (e *Engine) ReapplyFirewall() error {
	e.transition.Lock()
	defer e.transition.Unlock()
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.applyFirewall == nil {
		return nil
	}
	cfg := e.lastFirewallCfg
	if !e.hasFirewallCfg {
		cfg = idleFirewall(e.store.Snapshot().Settings)
	}
	if err := e.installFirewall(cfg); err != nil {
		return err
	}
	if strings.HasPrefix(e.degradedReason, "Firewall table inet noxray is missing") {
		e.degraded = false
		e.degradedReason = ""
	}
	e.logs.AddDaemon("info", "Reapplied nftables table inet noxray")
	return nil
}

func (e *Engine) ApplyIdleFirewall() error {
	return e.applyIdle(false)
}

func (e *Engine) applyIdle(startup bool) error {
	e.transition.Lock()
	defer e.transition.Unlock()
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.connected {
		return nil
	}
	st := e.store.Snapshot()
	// Keep the full guard until the first auto-connect attempt. Starting a
	// temporary resolver here would briefly expose Direct queries at boot.
	if startup && st.Settings.AutoConnect && (!st.Target.IsEmpty() || len(st.Nodes) > 0) {
		return e.installFirewall(idleFirewall(st.Settings))
	}
	return e.applyIdleLocked(st)
}

func (e *Engine) targetDisplayName(st State, t Target) string {
	switch t.Kind {
	case "auto":
		return "Auto (Fastest)"
	case "node":
		for _, n := range st.Nodes {
			if n.ID == t.ID {
				return n.DisplayName()
			}
		}
	case "chain":
		for _, c := range st.Chains {
			if c.ID == t.ID {
				return c.DisplayTitle()
			}
		}
	}
	return "Server"
}

func (e *Engine) Connect(nodeID string) error {
	if nodeID == "" {
		return e.ConnectTarget(Target{})
	}
	return e.ConnectTarget(Target{Kind: "node", ID: nodeID})
}

func (e *Engine) ConnectTarget(target Target) error {
	return e.connectTarget(target, manualConnect)
}

type connectReason uint8

const (
	manualConnect connectReason = iota
	bootConnect
	reloadConfig
	watchdogRecover
)

func (e *Engine) connectTarget(target Target, reason connectReason) error {
	e.transition.Lock()
	defer e.transition.Unlock()
	select {
	case <-e.stopCh:
		return errors.New("engine is shutting down")
	default:
	}
	st := e.store.Snapshot()
	if reason == reloadConfig {
		// Read the live target under the transition lock. A rule edit racing a
		// disconnect must refresh the exceptions without starting a proxy.
		e.mu.Lock()
		if !e.connected {
			defer e.mu.Unlock()
			return e.applyIdleLocked(st)
		}
		if target.IsEmpty() {
			target = e.activeTarget
		}
		e.mu.Unlock()
	}
	if reason == bootConnect && (!st.Settings.AutoConnect || e.isConnected()) {
		return nil
	}
	if reason == watchdogRecover {
		e.mu.Lock()
		stillDesired := e.desiredConnected
		e.mu.Unlock()
		if !stillDesired {
			return nil
		}
	}
	if target.IsEmpty() {
		target = st.Target
	}
	if target.IsEmpty() && st.SelectedID != "" {
		target = Target{Kind: "node", ID: st.SelectedID}
	}
	if target.IsEmpty() {
		return errors.New("no server, chain, or group selected")
	}

	enableIPv6 := IPv6Enabled()
	cfgBytes, warnings, err := BuildMainConfig(st, target, BuildOptions{
		TProxyPortV4: e.tproxyPort,
		TProxyPortV6: e.tproxyPort + 1,
		EnableIPv6:   enableIPv6,
		Geo:          e.geo,
		SkipTProxyIn: e.noTProxy,
		TailscaleDir: e.tailscaleDir,
	})
	if err != nil {
		e.mu.Lock()
		if reason == reloadConfig && e.connected {
			e.degraded = true
			e.degradedReason = "Reload failed (previous instance kept): " + err.Error()
		}
		e.lastError = err.Error()
		e.mu.Unlock()
		return err
	}

	loaded, err := core.LoadConfig("json", bytes.NewReader(cfgBytes))
	if err != nil {
		e.mu.Lock()
		if reason == reloadConfig && e.connected {
			e.degraded = true
			e.degradedReason = "Reload failed (previous instance kept): " + err.Error()
		}
		e.lastError = err.Error()
		e.mu.Unlock()
		return fmt.Errorf("invalid xray config: %w", err)
	}

	// Capture previous working snapshot so a failed reload can restore it
	// cleanly instead of leaving the router disconnected.
	e.mu.Lock()
	prevConnected := e.connected && e.instance != nil
	prevConfig := e.lastConfig
	prevTarget := e.activeTarget
	prevName := e.activeName
	prevWarnings := append([]string(nil), e.warnings...)
	prevStartedAt := e.startedAt
	prevFirewallCfg := e.lastFirewallCfg
	prevHasFirewallCfg := e.hasFirewallCfg
	starter := e.startInstance
	if starter == nil {
		starter = defaultStartInstance
	}

	// Keep the guard installed across restarts, including failed starts.
	// KeepOnDisconnect only controls an intentional disconnect.
	if st.Settings.KillSwitch.Enabled {
		guard := idleFirewall(st.Settings)
		guard.Mode = FirewallKillSwitchOnly
		if err := e.installFirewall(guard); err != nil {
			e.mu.Unlock()
			return err
		}
	}
	e.connecting = true
	e.lastError = ""
	e.lastConfig = string(cfgBytes)
	if reason == manualConnect || reason == bootConnect {
		e.desiredConnected = true
		e.desiredTarget = target
	}
	if e.instance != nil {
		_ = e.instance.Close()
		e.instance = nil
		e.connected = false
	}
	e.mu.Unlock()

	e.logs.SetLevel(st.Settings.Inbound.LogLevel)
	e.logs.SetAccess(st.Settings.Inbound.AccessLog)
	inst, err := starter(loaded, st)
	xlog.RegisterHandler(e.logs)

	nextFirewallCfg := FirewallConfig{
		Mode: FirewallTProxy, TProxyPortV4: e.tproxyPort, TProxyPortV6: e.tproxyPort + 1,
		EnableIPv6: enableIPv6, KillSwitch: st.Settings.KillSwitch.Enabled,
		PrivateDirect: privateDirect(st),
		LANDevice:     os.Getenv("NOXRAY_LAN_DEVICE"),
		Tailnet:       st.Routing.Mode != "direct" && bytes.Contains(cfgBytes, []byte(`"protocol":"tailscale"`)),
	}

	e.mu.Lock()
	if err == nil {
		err = e.installFirewall(nextFirewallCfg)
	}
	if err != nil {
		if inst != nil {
			_ = inst.Close()
		}
		// Transactional rollback on reload: restore the previous working
		// instance and firewall rules when possible so a bad reload never
		// leaves the router silently disconnected.
		if reason == reloadConfig && prevConnected && prevConfig != "" {
			e.mu.Unlock()
			restored, restoreErr := e.restorePreviousInstance(starter, prevConfig, st)
			e.mu.Lock()
			if restoreErr == nil && restored != nil {
				fwRestoreErr := error(nil)
				if prevHasFirewallCfg {
					fwRestoreErr = e.installFirewall(prevFirewallCfg)
				}
				if fwRestoreErr == nil {
					e.instance = restored
					e.connected = true
					e.connecting = false
					e.activeTarget = prevTarget
					e.activeName = prevName
					e.startedAt = prevStartedAt
					e.warnings = prevWarnings
					e.lastConfig = prevConfig
					e.degraded = true
					e.degradedReason = "Reload failed; rolled back to previous config: " + err.Error()
					e.lastError = err.Error()
					e.mu.Unlock()
					e.logs.AddDaemon("warning", e.degradedReason)
					return err
				}
				_ = restored.Close()
				restoreErr = fwRestoreErr
			}
			e.logs.AddDaemon("error", fmt.Sprintf("Reload rollback failed: %v", restoreErr))
		}

		if st.Settings.KillSwitch.Enabled && st.Settings.KillSwitch.KeepOnDisconnect && hasDirectRules(st) {
			err = errors.Join(err, e.startDirectLocked(st))
		} else if !st.Settings.KillSwitch.Enabled {
			err = errors.Join(err, e.installFirewall(idleFirewall(st.Settings)))
		}
		e.connecting = false
		e.lastError = err.Error()
		if reason == reloadConfig || reason == watchdogRecover || e.desiredConnected {
			e.degraded = true
			e.degradedReason = "Connection failed: " + err.Error()
		}
		e.mu.Unlock()
		e.logs.AddDaemon("error", "Connect failed: "+err.Error())
		return err
	}
	e.mu.Unlock()

	// Avoid rewriting all subscriptions and rules to flash on every boot.
	if st.Target != target || (reason == manualConnect && !st.Settings.AutoConnect) {
		if _, err := e.store.Update(func(s *State) error {
			s.Target = target
			if reason == manualConnect {
				s.Settings.AutoConnect = true
			}
			return nil
		}); err != nil {
			warnings = append(warnings, "Failed to save auto-connect settings: "+err.Error())
		}
	}

	name := e.targetDisplayName(st, target)
	e.mu.Lock()
	e.instance = inst
	e.connected = true
	e.connecting = false
	e.desiredConnected = true
	e.desiredTarget = target
	e.degraded = false
	e.degradedReason = ""
	e.restartAttempts = 0
	e.nextRetryAt = time.Time{}
	e.activeTarget = target
	e.activeName = name
	e.startedAt = time.Now()
	e.warnings = warnings
	e.lastError = ""
	e.lastProxyUp, e.lastProxyDown, e.lastDirUp, e.lastDirDown = 0, 0, 0, 0
	e.proxyUpRate, e.proxyDownRate, e.dirUpRate, e.dirDownRate = 0, 0, 0, 0
	e.history = e.history[:0]
	e.mu.Unlock()
	e.logs.AddDaemon("info", "Connected: "+name)
	return nil
}

func (e *Engine) restorePreviousInstance(starter instanceStarter, prevConfig string, st State) (*core.Instance, error) {
	loaded, err := core.LoadConfig("json", strings.NewReader(prevConfig))
	if err != nil {
		return nil, err
	}
	inst, err := starter(loaded, st)
	xlog.RegisterHandler(e.logs)
	return inst, err
}

func (e *Engine) Disconnect() error {
	e.transition.Lock()
	defer e.transition.Unlock()
	st, err := e.store.Update(func(s *State) error {
		s.Settings.AutoConnect = false
		return nil
	})
	if err != nil {
		return err
	}
	e.mu.Lock()
	defer e.mu.Unlock()
	e.desiredConnected = false
	e.desiredTarget = Target{}
	e.degraded = false
	e.degradedReason = ""
	e.restartAttempts = 0
	e.nextRetryAt = time.Time{}
	if err := e.applyIdleLocked(st); err != nil {
		return err
	}
	e.logs.AddDaemon("info", "Disconnected")
	return nil
}

func (e *Engine) closeInstance() {
	if e.instance != nil {
		_ = e.instance.Close()
		e.instance = nil
	}
	e.connected = false
	e.connecting = false
	e.activeTarget = Target{}
	e.activeName = ""
	e.startedAt = time.Time{}
	e.proxyUpRate, e.proxyDownRate, e.dirUpRate, e.dirDownRate = 0, 0, 0, 0
}

func (e *Engine) Shutdown() {
	close(e.stopCh)
	e.wg.Wait()
	e.transition.Lock()
	defer e.transition.Unlock()
	st := e.store.Snapshot()
	e.mu.Lock()
	defer e.mu.Unlock()
	if err := e.installFirewall(idleFirewall(st.Settings)); err != nil {
		e.logs.AddDaemon("error", err.Error())
	}
	e.closeInstance()
}

func (e *Engine) Inspect() (xrayConfig string, nftRules string) {
	e.mu.Lock()
	cfg := e.lastConfig
	nft := e.lastNftRules
	e.mu.Unlock()

	st := e.store.Snapshot()
	if cfg == "" {
		t := st.Target
		if t.IsEmpty() && len(st.Nodes) > 0 {
			t = Target{Kind: "node", ID: st.Nodes[0].ID}
		}
		if !t.IsEmpty() {
			if raw, _, err := BuildMainConfig(st, t, BuildOptions{
				TProxyPortV4: e.tproxyPort,
				TProxyPortV6: e.tproxyPort + 1,
				EnableIPv6:   IPv6Enabled(),
				Geo:          e.geo,
			}); err == nil {
				cfg = string(raw)
			}
		}
	}
	if nft == "" {
		nft = RenderNftRules(idleFirewall(st.Settings))
	}
	var pretty bytes.Buffer
	if json.Indent(&pretty, []byte(cfg), "", "  ") == nil {
		cfg = pretty.String()
	}
	return cfg, nft
}

func (e *Engine) Status() StatusSnapshot {
	// Polling the dashboard should not copy every node and routing rule.
	e.store.mu.RLock()
	alerts := ComputeAccountAlerts(e.store.state.Subscriptions, time.Now())
	e.store.mu.RUnlock()
	geo := e.geo.Status()
	devices, tsDomains := e.tailscaleStatuses()

	// Inspect live nftables table presence outside mu so command execution never
	// stalls concurrent state updates.
	e.mu.Lock()
	checkFW := e.checkFirewall
	applyFW := e.applyFirewall
	e.mu.Unlock()

	nftChecked := false
	nftPresent := false
	if checkFW != nil {
		nftChecked = true
		if ok, err := checkFW(); err == nil && ok {
			nftPresent = true
		}
	}

	e.mu.Lock()
	hist := make([]TrafficPoint, len(e.history))
	copy(hist, e.history)

	tproxyActive := e.tproxyActive
	lockdown := e.lockdown
	activeKS := e.activeKillSwitch
	degraded := e.degraded
	degradedReason := e.degradedReason
	warnings := append([]string{}, e.warnings...)

	nftExpected := applyFW != nil && (tproxyActive || lockdown || activeKS)
	if nftChecked && nftExpected && !nftPresent {
		// The nftables table was wiped externally (e.g. fw4 flush / nft flush ruleset).
		// Do not report stale in-memory TPROXY or kill-switch protection as active.
		tproxyActive = false
		lockdown = false
		activeKS = false
		degraded = true
		if degradedReason == "" {
			degradedReason = "Firewall table inet noxray is missing (rules were flushed)"
		}
		warnings = append(warnings, "Firewall table inet noxray is missing (possible full firewall flush). Reconnect or reload firewall rules.")
	}

	nextRetrySec := 0
	if !e.nextRetryAt.IsZero() && time.Now().Before(e.nextRetryAt) {
		nextRetrySec = int(time.Until(e.nextRetryAt).Seconds()) + 1
	}

	snap := StatusSnapshot{
		AppVersion: AppVersion, Arch: openwrtArch(), Update: e.UpdateStatus(),
		Connected:          e.connected,
		Connecting:         e.connecting,
		Degraded:           degraded,
		DegradedReason:     degradedReason,
		RestartCount:       e.restartAttempts,
		NextRetrySec:       nextRetrySec,
		TProxyActive:       tproxyActive,
		NftTablePresent:    nftPresent,
		KillSwitch:         activeKS,
		KillSwitchLockdown: lockdown,
		DirectRulesActive:  lockdown && tproxyActive,
		ActiveTarget:       e.activeTarget,
		ActiveName:         e.activeName,
		ProxyUpRate:        e.proxyUpRate,
		ProxyDownRate:      e.proxyDownRate,
		DirectUpRate:       e.dirUpRate,
		DirectDownRate:     e.dirDownRate,
		History:            hist,
		Warnings:           warnings,
		Alerts:             alerts,
		LastError:          e.lastError,
		CoreVersion:        core.Version(),
		Geo:                geo,
		Tailscale:          devices,
	}
	if e.connected && !e.startedAt.IsZero() {
		snap.UptimeSec = int64(time.Since(e.startedAt).Seconds())
	}
	if e.connected && e.instance != nil {
		snap.ProxyUp, snap.ProxyDown, snap.DirectUp, snap.DirectDown = e.lastProxyUp, e.lastProxyDown, e.lastDirUp, e.lastDirDown
	}
	e.mu.Unlock()

	snap.Health = e.collectRouterHealth(nftPresent, nftChecked, nftExpected, devices, tsDomains)
	if snap.Health.FlowOffloading {
		snap.Warnings = append(snap.Warnings, "OpenWrt flow offloading can bypass traffic interception. Disable software and hardware flow offloading and restart NoXray.")
	}
	return snap
}

func (e *Engine) setLastError(msg string) {
	e.mu.Lock()
	e.lastError = msg
	e.mu.Unlock()
}

func readTrafficCounters(inst *core.Instance) (proxyUp, proxyDown, directUp, directDown int64) {
	f := inst.GetFeature(stats.ManagerType())
	if f == nil {
		return 0, 0, 0, 0
	}
	mgr, ok := f.(stats.Manager)
	if !ok {
		return 0, 0, 0, 0
	}
	mgr.VisitCounters(func(name string, c stats.Counter) bool {
		if !strings.HasPrefix(name, "outbound>>>") {
			return true
		}
		parts := strings.Split(name, ">>>")
		if len(parts) != 4 || parts[2] != "traffic" {
			return true
		}
		tag, dir := parts[1], parts[3]
		if tag == tagBlock || tag == tagDNSOut {
			return true
		}
		val := c.Value()
		if tag == tagDirect {
			if dir == "uplink" {
				directUp += val
			} else if dir == "downlink" {
				directDown += val
			}
		} else {
			if dir == "uplink" {
				proxyUp += val
			} else if dir == "downlink" {
				proxyDown += val
			}
		}
		return true
	})
	return
}

// core.New replaces the process-wide DNS client and outbound manager. Never
// construct a probe instance in the daemon, even briefly during validation.
type probeRequest struct {
	Config  json.RawMessage
	URL     string
	Timeout int
}

func (e *Engine) TestNode(ctx context.Context, node Node) int {
	return e.testNode(ctx, node, e.store.Snapshot().Settings)
}

func (e *Engine) testNode(ctx context.Context, node Node, settings AppSettings) int {
	cfg, err := BuildTestConfig(node, settings.DNS)
	if err != nil {
		return -1
	}
	return e.measureLatency(ctx, cfg, settings)
}

func (e *Engine) measureLatency(ctx context.Context, cfg []byte, settings AppSettings) int {
	select {
	case e.probeSlots <- struct{}{}:
		defer func() { <-e.probeSlots }()
	case <-ctx.Done():
		return -1
	}
	exe, err := os.Executable()
	if err != nil {
		return -1
	}
	timeout := clampInt(settings.LatencyTimeout, 1, 60)
	data, err := json.Marshal(probeRequest{Config: cfg, URL: settings.LatencyTestURL, Timeout: timeout})
	if err != nil {
		return -1
	}
	ctx, cancel := context.WithTimeout(ctx, time.Duration(timeout+2)*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, exe, "-probe")
	cmd.Stdin = bytes.NewReader(data)
	out, err := cmd.Output()
	if err != nil {
		return -1
	}
	ms, err := strconv.Atoi(strings.TrimSpace(string(out)))
	if err != nil {
		return -1
	}
	return ms
}

func runProbe(input io.Reader) int {
	var reqData probeRequest
	if json.NewDecoder(input).Decode(&reqData) != nil {
		return -1
	}
	inst, err := core.StartInstance("json", reqData.Config)
	if err != nil {
		return -1
	}
	defer inst.Close()
	ctx := context.Background()
	testURL := reqData.URL
	if testURL == "" {
		testURL = "https://www.gstatic.com/generate_204"
	}
	parsed, err := url.Parse(testURL)
	if err != nil || parsed.Host == "" {
		parsed, _ = url.Parse("https://www.gstatic.com/generate_204")
	}

	timeoutSec := reqData.Timeout
	if timeoutSec <= 0 {
		timeoutSec = 6
	}
	timeout := time.Duration(timeoutSec) * time.Second
	probeCtx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()

	client := &http.Client{
		Timeout: timeout,
		Transport: &http.Transport{
			DialContext: func(c context.Context, network, addr string) (net.Conn, error) {
				h, pStr, splitErr := net.SplitHostPort(addr)
				if splitErr != nil {
					h = addr
					if parsed.Scheme == "https" {
						pStr = "443"
					} else {
						pStr = "80"
					}
				}
				p, _ := strconv.Atoi(pStr)
				return core.Dial(c, inst, xnet.TCPDestination(xnet.ParseAddress(h), xnet.Port(p)))
			},
			DisableKeepAlives: true,
		},
	}

	req, err := http.NewRequestWithContext(probeCtx, http.MethodGet, parsed.String(), nil)
	if err != nil {
		return -1
	}
	start := time.Now()
	resp, err := client.Do(req)
	if err != nil {
		return -1
	}
	_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 4096))
	_ = resp.Body.Close()
	if resp.StatusCode >= 500 {
		return -1
	}
	ms := int(time.Since(start).Milliseconds())
	if ms < 1 {
		ms = 1
	}
	return ms
}

// One device can't run in a test process while the connected core may be running it.
var errNoDelayTest = errors.New("Tailscale servers don't have a delay test")

func (e *Engine) TestSingle(ctx context.Context, nodeID string) (int, error) {
	node, ok := e.store.FindNode(nodeID)
	if !ok {
		return -1, errors.New("server not found")
	}
	if node.Proto == "tailscale" {
		return -1, errNoDelayTest
	}
	ms := e.TestNode(ctx, node)
	_, err := e.store.Update(func(s *State) error {
		for i := range s.Nodes {
			if s.Nodes[i].ID == nodeID {
				s.Nodes[i].LatencyMs = ms
				break
			}
		}
		return nil
	})
	return ms, err
}

// Keep at most two child cores alive across all UI requests. A batch
// updates the router's flash once, after every probe has completed.
func measureBatch[T any](ctx context.Context, workers int, targets []T, test func(T) int) ([]int, error) {
	results := make([]int, len(targets))
	jobs := make(chan int, len(targets))
	for i := range targets {
		jobs <- i
	}
	close(jobs)
	var wg sync.WaitGroup
	for i := 0; i < min(workers, len(targets)); i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for idx := range jobs {
				if ctx.Err() != nil {
					return
				}
				results[idx] = test(targets[idx])
			}
		}()
	}
	wg.Wait()
	return results, ctx.Err()
}

func (e *Engine) TestChains(ctx context.Context, id string) (map[string]int, error) {
	st := e.store.Snapshot()
	var targets []ProxyChain
	for _, c := range st.Chains {
		if id == "" || c.ID == id {
			targets = append(targets, c)
		}
	}
	results := map[string]int{}
	if len(targets) == 0 {
		if id != "" {
			return nil, errors.New("chain or group not found")
		}
		return results, nil
	}
	b := newConfigBuilder(st, nil)
	targets = slices.DeleteFunc(targets, func(c ProxyChain) bool {
		_, ok := b.tailscaleIn(Target{Kind: "chain", ID: c.ID})
		return ok
	})
	if len(targets) == 0 {
		return nil, errNoDelayTest
	}
	if id != "" {
		if _, err := BuildChainTestConfig(st, id); err != nil {
			return nil, err
		}
	}
	delays, err := measureBatch(ctx, cap(e.probeSlots), targets, func(c ProxyChain) int {
		cfg, err := BuildChainTestConfig(st, c.ID)
		if err != nil {
			return -1
		}
		return e.measureLatency(ctx, cfg, st.Settings)
	})
	if err != nil {
		return nil, err
	}
	_, err = e.store.Update(func(s *State) error {
		for i, t := range targets {
			for j, c := range s.Chains {
				if t.ID == c.ID && t.Strategy == c.Strategy && slices.Equal(t.Hops, c.Hops) {
					s.Chains[j].LatencyMs = delays[i]
					results[c.ID] = delays[i]
					break
				}
			}
		}
		if id != "" && len(results) == 0 {
			return errors.New("chain changed during test")
		}
		return nil
	})
	return results, err
}

func (e *Engine) TestAll(ctx context.Context) ([]Node, error) {
	st := e.store.Snapshot()
	var targets []Node
	for _, n := range st.Nodes {
		if !IsNoticeNode(n.Name) && n.Proto != "tailscale" {
			targets = append(targets, n)
		}
	}
	if len(targets) == 0 {
		return st.Nodes, nil
	}
	delays, err := measureBatch(ctx, cap(e.probeSlots), targets, func(n Node) int { return e.testNode(ctx, n, st.Settings) })
	if err != nil {
		return nil, err
	}
	latMap := map[string]int{}
	for i, t := range targets {
		latMap[t.ID] = delays[i]
	}
	next, err := e.store.Update(func(s *State) error {
		for i := range s.Nodes {
			if ms, ok := latMap[s.Nodes[i].ID]; ok {
				s.Nodes[i].LatencyMs = ms
			}
		}
		return nil
	})
	return next.Nodes, err
}

func (e *Engine) SelectFastest(ctx context.Context) (Node, error) {
	nodes, err := e.TestAll(ctx)
	if err != nil {
		return Node{}, err
	}
	var best *Node
	for i := range nodes {
		n := &nodes[i]
		if IsNoticeNode(n.Name) || n.LatencyMs <= 0 {
			continue
		}
		if best == nil || n.LatencyMs < best.LatencyMs {
			best = n
		}
	}
	if best == nil {
		return Node{}, errors.New("no reachable server found")
	}
	if err := e.ConnectTarget(Target{Kind: "node", ID: best.ID}); err != nil {
		return *best, err
	}
	return *best, nil
}

func (e *Engine) ImportText(ctx context.Context, raw string) (added int, sub *Subscription, warnings []string, err error) {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		return 0, nil, nil, errors.New("nothing to import")
	}
	if !strings.ContainsAny(trimmed, "\r\n") && (strings.HasPrefix(trimmed, "http://") || strings.HasPrefix(trimmed, "https://")) {
		s, count, w, err := e.AddOrRefreshSubscription(ctx, Subscription{URL: trimmed, Enabled: true, AutoUpdateHours: 12})
		return count, &s, w, err
	}
	nodes, _, w, err := DecodeSubscription([]byte(trimmed))
	if err != nil {
		return 0, nil, w, err
	}
	_, err = e.store.Update(func(s *State) error {
		s.Nodes = append(s.Nodes, nodes...)
		if s.Target.IsEmpty() {
			for _, n := range nodes {
				if !IsNoticeNode(n.Name) {
					s.Target = Target{Kind: "node", ID: n.ID}
					break
				}
			}
		}
		return nil
	})
	return len(nodes), nil, w, err
}

var errNoServers = errors.New("the subscription returned no servers")

func (e *Engine) AddOrRefreshSubscription(ctx context.Context, reqSub Subscription) (Subscription, int, []string, error) {
	u, err := url.Parse(strings.TrimSpace(reqSub.URL))
	if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" {
		return Subscription{}, 0, nil, errors.New("invalid subscription URL")
	}
	st := e.store.Snapshot()
	ua := strings.TrimSpace(reqSub.UserAgent)
	if ua == "" {
		ua = st.Settings.SubscriptionUserAgent
	}
	if ua == "" {
		ua = "v2rayN/7.0"
	}

	body, headers, err := e.fetchURL(ctx, u.String(), map[string]string{
		"User-Agent": ua,
		"Accept":     "*/*",
	}, reqSub.UpdateViaProxy)
	if err != nil {
		if reqSub.ID != "" {
			_, _ = e.store.Update(func(s *State) error {
				for i := range s.Subscriptions {
					if s.Subscriptions[i].ID == reqSub.ID {
						s.Subscriptions[i].LastError = err.Error()
						break
					}
				}
				return nil
			})
		}
		return Subscription{}, 0, nil, err
	}
	nodes, _, warnings, err := DecodeSubscription(body)
	if err != nil {
		return Subscription{}, 0, warnings, err
	}

	nodes = FilterNodes(nodes, reqSub.IncludeFilter, reqSub.ExcludeFilter)
	title := DecodeProfileTitle(headers.Get("Profile-Title"))
	name := strings.TrimSpace(reqSub.Name)
	if name == "" {
		name = title
	}
	if name == "" {
		name = u.Host
	}
	up, down, total, expire := ParseUserInfo(headers.Get("Subscription-Userinfo"))

	hasServer := func(list []Node, subID string) bool {
		for _, n := range list {
			if n.SubscriptionID == subID && !IsNoticeNode(n.Name) {
				return true
			}
		}
		return false
	}

	var outSub Subscription
	var refreshErr error
	_, err = e.store.Update(func(s *State) error {
		idx := -1
		if reqSub.ID != "" {
			for i := range s.Subscriptions {
				if s.Subscriptions[i].ID == reqSub.ID {
					idx = i
					break
				}
			}
		}
		if idx < 0 {
			for i := range s.Subscriptions {
				if s.Subscriptions[i].URL == u.String() {
					idx = i
					break
				}
			}
		}
		if idx < 0 {
			if len(nodes) == 0 {
				return errNoServers
			}
			outSub = reqSub
			if outSub.ID == "" {
				outSub.ID = newID()
			}
			outSub.Name = name
			outSub.URL = u.String()
			outSub.Enabled = true
			if outSub.AutoUpdateHours == 0 && reqSub.AutoUpdateHours == 0 {
				outSub.AutoUpdateHours = 12
			}
			s.Subscriptions = append(s.Subscriptions, outSub)
			idx = len(s.Subscriptions) - 1
		} else {
			outSub = s.Subscriptions[idx]
			if reqSub.Name != "" {
				outSub.Name = reqSub.Name
			} else if title != "" && outSub.Name == u.Host {
				outSub.Name = title
			}
			outSub.URL = u.String()
			outSub.IncludeFilter = reqSub.IncludeFilter
			outSub.ExcludeFilter = reqSub.ExcludeFilter
			outSub.UserAgent = reqSub.UserAgent
			outSub.AutoUpdateHours = reqSub.AutoUpdateHours
			outSub.UpdateViaProxy = reqSub.UpdateViaProxy
		}
		outSub.Upload = up
		outSub.Download = down
		outSub.Total = total
		outSub.ExpireUnix = expire
		reconciled := ReconcileNodes(s.Nodes, nodes, outSub.ID)
		// An expired or broken subscription must not wipe the servers that groups and rules use.
		if len(nodes) == 0 || !hasServer(reconciled, outSub.ID) && hasServer(s.Nodes, outSub.ID) {
			refreshErr = errNoServers
			outSub.LastError = refreshErr.Error()
			s.Subscriptions[idx] = outSub
			return nil
		}
		outSub.UpdatedUnix = time.Now().Unix()
		outSub.LastError = ""
		s.Subscriptions[idx] = outSub

		kept := make([]Node, 0, len(s.Nodes)+len(reconciled))
		for _, old := range s.Nodes {
			if old.SubscriptionID != outSub.ID {
				kept = append(kept, old)
			}
		}
		s.Nodes = append(kept, reconciled...)
		if s.Target.IsEmpty() {
			for _, n := range reconciled {
				if !IsNoticeNode(n.Name) {
					s.Target = Target{Kind: "node", ID: n.ID}
					break
				}
			}
		}
		return nil
	})
	if err == nil {
		err = refreshErr
	}
	if err != nil {
		return Subscription{}, 0, warnings, err
	}
	return outSub, len(nodes), warnings, nil
}

func (e *Engine) RefreshSubscription(ctx context.Context, subID string) (Subscription, int, []string, error) {
	st := e.store.Snapshot()
	for _, sub := range st.Subscriptions {
		if sub.ID == subID {
			return e.AddOrRefreshSubscription(ctx, sub)
		}
	}
	return Subscription{}, 0, nil, errors.New("subscription not found")
}

func (e *Engine) UpdateGeo(ctx context.Context) error {
	st := e.store.Snapshot()
	client, err := e.updateClient(false)
	if err != nil {
		return err
	}
	defer client.CloseIdleConnections()
	err = UpdateGeoFiles(ctx, e.assetsDir, st.Settings, client)
	if err == nil {
		e.geo.Invalidate()
	}
	return err
}

func (e *Engine) RunLeakTest(ctx context.Context) (LeakReport, error) {
	e.mu.Lock()
	inst, connected := e.instance, e.connected
	e.mu.Unlock()
	if !connected || inst == nil {
		return LeakReport{}, errProxyRequired
	}
	resolver, ok := inst.GetFeature(dns.ClientType()).(dns.Client)
	if !ok {
		return LeakReport{}, errors.New("Xray DNS is unavailable")
	}
	client := coreHTTPClient(inst, tagControl)
	defer client.CloseIdleConnections()
	return RunLeakTest(ctx, client, resolver)
}

func (e *Engine) isConnected() bool {
	e.mu.Lock()
	defer e.mu.Unlock()
	return e.connected && e.instance != nil
}

var errProxyRequired = errors.New("connect to a proxy first")

// Never retry a failed proxy request over WAN. Disconnected imports may use
// normal OS sockets only if both the caller and the firewall permit it.
func (e *Engine) updateClient(requireProxy bool) (*http.Client, error) {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.connected && e.instance != nil {
		return coreHTTPClient(e.instance, tagControl), nil
	}
	if requireProxy || e.connecting || e.lockdown || e.store.Snapshot().Settings.KillSwitch.Enabled {
		return nil, errProxyRequired
	}
	return &http.Client{Timeout: 30 * time.Second, Transport: &http.Transport{ForceAttemptHTTP2: true}}, nil
}

// With the switch off a subscription leaves over WAN even while connected,
// except under the kill switch, which keeps every update on the proxy.
func (e *Engine) subscriptionClient(viaProxy bool) (*http.Client, error) {
	if !viaProxy && e.isConnected() && !e.store.Snapshot().Settings.KillSwitch.Enabled {
		direct := &net.Dialer{Control: markPingSocket}
		return &http.Client{Timeout: 30 * time.Second, Transport: &http.Transport{ForceAttemptHTTP2: true, DialContext: direct.DialContext}}, nil
	}
	return e.updateClient(viaProxy)
}

func coreHTTPClient(inst *core.Instance, inbound string) *http.Client {
	return &http.Client{
		Timeout: 90 * time.Second,
		Transport: &http.Transport{
			ForceAttemptHTTP2: true,
			IdleConnTimeout:   30 * time.Second,
			DialContext: func(c context.Context, network, addr string) (net.Conn, error) {
				h, port, err := net.SplitHostPort(addr)
				if err != nil {
					return nil, err
				}
				p, err := strconv.ParseUint(port, 10, 16)
				if err != nil {
					return nil, err
				}
				c = session.ContextWithInbound(c, &session.Inbound{Tag: inbound})
				return core.Dial(c, inst, xnet.TCPDestination(xnet.ParseAddress(h), xnet.Port(p)))
			},
		},
	}
}

func (e *Engine) fetchURL(ctx context.Context, rawURL string, headers map[string]string, viaProxy bool) ([]byte, http.Header, error) {
	client, err := e.subscriptionClient(viaProxy)
	if err != nil {
		return nil, nil, err
	}
	defer client.CloseIdleConnections()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, rawURL, nil)
	if err != nil {
		return nil, nil, err
	}
	for k, v := range headers {
		req.Header.Set(k, v)
	}
	resp, err := client.Do(req)
	if err != nil {
		var urlErr *url.Error
		if errors.As(err, &urlErr) {
			return nil, nil, urlErr.Err
		}
		return nil, nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return nil, nil, fmt.Errorf("subscription returned HTTP %d", resp.StatusCode)
	}
	body, err := io.ReadAll(io.LimitReader(resp.Body, 8*1024*1024)) // 8 MiB cap
	return body, resp.Header, err
}
