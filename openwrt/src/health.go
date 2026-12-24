package main

import (
	"bufio"
	"context"
	"fmt"
	"os"
	"os/exec"
	"runtime"
	"strconv"
	"strings"
	"time"
)

type MemoryHealth struct {
	GoAllocBytes     uint64  `json:"goAllocBytes"`
	GoSysBytes       uint64  `json:"goSysBytes"`
	SystemTotalBytes uint64  `json:"systemTotalBytes,omitempty"`
	SystemAvailBytes uint64  `json:"systemAvailBytes,omitempty"`
	UsedPercent      int     `json:"usedPercent,omitempty"`
	Pressure         string  `json:"pressure"` // "ok" | "warn" | "critical"
	Detail           string  `json:"detail,omitempty"`
}

type RouterHealth struct {
	Memory         MemoryHealth `json:"memory"`
	NftTableStatus string       `json:"nftTableStatus"` // "present" | "missing" | "disabled" | "unknown"
	NftTableOK     bool         `json:"nftTableOk"`
	FlowOffloading bool         `json:"flowOffloading"`
	FlowOffloadHW  bool         `json:"flowOffloadHw,omitempty"`
	DNSRebind      string       `json:"dnsRebind"` // "ok" | "warn" | "unknown"
	DNSRebindNote  string       `json:"dnsRebindNote,omitempty"`
	TailscaleKey   string       `json:"tailscaleKey"` // "ok" | "expiring" | "expired" | "none"
	TailscaleNote  string       `json:"tailscaleNote,omitempty"`
}

type systemHealthProbes struct {
	readFile    func(string) ([]byte, error)
	runCmd      func(ctx context.Context, name string, args ...string) ([]byte, error)
	getenv      func(string) string
	now         func() time.Time
	memStats    func(*runtime.MemStats)
	isLinuxHost bool
}

func defaultSystemHealthProbes() systemHealthProbes {
	return systemHealthProbes{
		readFile: os.ReadFile,
		runCmd: func(ctx context.Context, name string, args ...string) ([]byte, error) {
			return exec.CommandContext(ctx, name, args...).CombinedOutput()
		},
		getenv:      os.Getenv,
		now:         time.Now,
		memStats:    runtime.ReadMemStats,
		isLinuxHost: runtime.GOOS == "linux",
	}
}

func (e *Engine) collectRouterHealth(nftPresent bool, nftChecked bool, nftExpected bool, devices map[string]TailscaleDeviceStatus, tailscaleDomains []string) RouterHealth {
	probes := e.healthProbes
	if probes.readFile == nil {
		probes = defaultSystemHealthProbes()
	}
	now := probes.now()

	h := RouterHealth{
		Memory:         probeMemoryHealth(probes),
		NftTableStatus: "disabled",
		NftTableOK:     true,
		DNSRebind:      "unknown",
		TailscaleKey:   "none",
	}

	// 1. nftables table presence
	switch {
	case e.applyFirewall == nil:
		h.NftTableStatus = "disabled"
		h.NftTableOK = true
	case nftChecked && nftPresent:
		h.NftTableStatus = "present"
		h.NftTableOK = true
	case nftChecked && !nftPresent:
		if nftExpected {
			h.NftTableStatus = "missing"
			h.NftTableOK = false
		} else {
			h.NftTableStatus = "disabled"
			h.NftTableOK = true
		}
	default:
		h.NftTableStatus = "unknown"
		h.NftTableOK = !nftExpected
	}

	// 2. Flow offloading conflict detection (env set by init script or live UCI)
	swOff, hwOff := probeFlowOffloading(probes)
	h.FlowOffloading = swOff || hwOff
	h.FlowOffloadHW = hwOff

	// 3. DNS rebind protection vs Tailscale/Headscale MagicDNS domains
	h.DNSRebind, h.DNSRebindNote = probeDNSRebind(probes, tailscaleDomains)

	// 4. Tailscale key expiry status across configured Tailscale devices
	h.TailscaleKey, h.TailscaleNote = summarizeTailscaleKeyExpiry(devices, now)

	return h
}

func probeMemoryHealth(probes systemHealthProbes) MemoryHealth {
	var ms runtime.MemStats
	if probes.memStats != nil {
		probes.memStats(&ms)
	}
	mh := MemoryHealth{
		GoAllocBytes: ms.Alloc,
		GoSysBytes:   ms.Sys,
		Pressure:     "ok",
	}
	if raw, err := probes.readFile("/proc/meminfo"); err == nil {
		total, avail := parseProcMeminfo(string(raw))
		if total > 0 {
			mh.SystemTotalBytes = total
			mh.SystemAvailBytes = avail
			used := total - min(avail, total)
			pct := int((used * 100) / total)
			mh.UsedPercent = pct
			switch {
			case pct >= 90 || avail < 24*1024*1024:
				mh.Pressure = "critical"
				mh.Detail = fmt.Sprintf("%d%% RAM used (%d MiB available)", pct, avail/(1024*1024))
			case pct >= 80 || avail < 48*1024*1024:
				mh.Pressure = "warn"
				mh.Detail = fmt.Sprintf("%d%% RAM used (%d MiB available)", pct, avail/(1024*1024))
			default:
				mh.Detail = fmt.Sprintf("%d%% RAM used (%d MiB available)", pct, avail/(1024*1024))
			}
			return mh
		}
	}
	// Fallback when /proc/meminfo is unavailable (e.g. non-Linux dev host)
	if ms.Sys >= 180*1024*1024 {
		mh.Pressure = "critical"
	} else if ms.Sys >= 140*1024*1024 {
		mh.Pressure = "warn"
	}
	mh.Detail = fmt.Sprintf("Go heap %d MiB / sys %d MiB", ms.Alloc/(1024*1024), ms.Sys/(1024*1024))
	return mh
}

func parseProcMeminfo(content string) (totalBytes, availBytes uint64) {
	var memTotal, memAvail, memFree, buffers, cached uint64
	scanner := bufio.NewScanner(strings.NewReader(content))
	for scanner.Scan() {
		fields := strings.Fields(scanner.Text())
		if len(fields) < 2 {
			continue
		}
		val, err := strconv.ParseUint(fields[1], 10, 64)
		if err != nil {
			continue
		}
		bytesVal := val * 1024
		switch fields[0] {
		case "MemTotal:":
			memTotal = bytesVal
		case "MemAvailable:":
			memAvail = bytesVal
		case "MemFree:":
			memFree = bytesVal
		case "Buffers:":
			buffers = bytesVal
		case "Cached:":
			cached = bytesVal
		}
	}
	if memAvail == 0 && memTotal > 0 {
		memAvail = memFree + buffers + cached
	}
	return memTotal, memAvail
}

func probeFlowOffloading(probes systemHealthProbes) (sw, hw bool) {
	if probes.getenv("NOXRAY_FLOW_OFFLOAD") == "1" {
		sw = true
	}
	if probes.getenv("NOXRAY_FLOW_OFFLOAD_HW") == "1" {
		hw = true
	}
	if probes.runCmd != nil && probes.isLinuxHost {
		ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
		defer cancel()
		if out, err := probes.runCmd(ctx, "uci", "-q", "get", "firewall.@defaults[0].flow_offloading"); err == nil {
			sw = strings.TrimSpace(string(out)) == "1"
		}
		if out, err := probes.runCmd(ctx, "uci", "-q", "get", "firewall.@defaults[0].flow_offloading_hw"); err == nil {
			hw = strings.TrimSpace(string(out)) == "1"
		}
	}
	return sw, hw
}

func probeDNSRebind(probes systemHealthProbes, tailscaleDomains []string) (string, string) {
	if len(tailscaleDomains) == 0 {
		return "ok", "No Tailscale domains configured"
	}
	if probes.runCmd == nil || !probes.isLinuxHost {
		return "unknown", "Cannot inspect dnsmasq on this host"
	}
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	rebindProt, err := probes.runCmd(ctx, "uci", "-q", "get", "dhcp.@dnsmasq[0].rebind_protection")
	if err == nil && strings.TrimSpace(string(rebindProt)) == "0" {
		return "ok", "dnsmasq rebind_protection is disabled"
	}
	rebindOut, err := probes.runCmd(ctx, "uci", "-q", "get", "dhcp.@dnsmasq[0].rebind_domain")
	allowed := map[string]bool{}
	if err == nil {
		for _, tok := range strings.Fields(strings.ToLower(string(rebindOut))) {
			tok = strings.Trim(tok, ".'\"")
			if tok != "" {
				allowed[tok] = true
			}
		}
	}
	var missing []string
	for _, dom := range tailscaleDomains {
		d := normalizeTailnetSuffix(dom)
		if d == "" {
			continue
		}
		if !domainCoveredByRebindList(d, allowed) {
			missing = append(missing, d)
		}
	}
	if len(missing) > 0 {
		return "warn", "dnsmasq rebind protection blocks private MagicDNS answers for " + strings.Join(missing, ", ")
	}
	return "ok", "dnsmasq allows MagicDNS domains"
}

func domainCoveredByRebindList(domain string, allowed map[string]bool) bool {
	d := normalizeTailnetSuffix(domain)
	for allow := range allowed {
		if d == allow || strings.HasSuffix(d, "."+allow) {
			return true
		}
	}
	return false
}

func summarizeTailscaleKeyExpiry(devices map[string]TailscaleDeviceStatus, now time.Time) (string, string) {
	if len(devices) == 0 {
		return "none", ""
	}
	const warnWindow = 7 * 24 * time.Hour
	worst := "ok"
	var soonest time.Time
	var soonestNote string
	hasSignedIn := false
	for _, dev := range devices {
		if dev.State == "signed-in" {
			hasSignedIn = true
		}
		if strings.TrimSpace(dev.KeyExpiry) == "" {
			continue
		}
		exp, err := time.Parse(time.RFC3339, dev.KeyExpiry)
		if err != nil {
			continue
		}
		if !exp.After(now) {
			return "expired", "Tailscale device key expired on " + exp.UTC().Format("2006-01-02")
		}
		rem := exp.Sub(now)
		if rem <= warnWindow {
			if worst != "expiring" || soonest.IsZero() || exp.Before(soonest) {
				worst = "expiring"
				soonest = exp
				days := int((rem.Hours() + 23.999) / 24)
				if days < 1 {
					days = 1
				}
				soonestNote = fmt.Sprintf("Tailscale key expires in %d day(s) (%s)", days, exp.UTC().Format("2006-01-02"))
			}
		} else if soonest.IsZero() || exp.Before(soonest) {
			soonest = exp
		}
	}
	if worst == "expiring" {
		return "expiring", soonestNote
	}
	if !hasSignedIn {
		return "none", ""
	}
	if !soonest.IsZero() {
		return "ok", "Key valid until " + soonest.UTC().Format("2006-01-02")
	}
	return "ok", "Key expiry disabled or not reported"
}
