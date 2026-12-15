package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"regexp"
	"strconv"
	"strings"
	"sync"

	"github.com/xtls/xray-core/features/dns"
)

type DNSServerInfo struct {
	IP          string `json:"ip"`
	Country     string `json:"country"`
	CountryCode string `json:"countryCode"`
	ASN         string `json:"asn"`
}

type ScoreFactor struct {
	Name   string `json:"name"`
	Points int    `json:"points"`
}

type IPScore struct {
	Score             *int          `json:"score"`
	Grade             string        `json:"grade"`
	Factors           []ScoreFactor `json:"factors"`
	Checked           int           `json:"checked"`
	SourceCount       int           `json:"sourceCount"`
	RegisteredCountry string        `json:"registeredCountry,omitempty"`
	BlocklistHits     []string      `json:"blocklistHits"`
}

type IPEvidence struct {
	Check             map[string]any
	RegisteredCountry string
	RPKI              string
	TorExit           *bool
	Blocklists        map[string]*bool
}

type LeakReport struct {
	IP          string          `json:"ip"`
	Country     string          `json:"country"`
	CountryCode string          `json:"countryCode"`
	Provider    string          `json:"provider"`
	IPType      string          `json:"ipType,omitempty"`
	DNSServers  []DNSServerInfo `json:"dnsServers"`
	ViaNoXray   bool            `json:"viaNoXray"`
	DNSLeak     bool            `json:"dnsLeak"`
	IPInIran    bool            `json:"ipInIran"`
	Score       IPScore         `json:"score"`
}

var dnsblZones = [][2]string{
	{"dnsbl.dronebl.org", "DroneBL"},
	{"b.barracudacentral.org", "Barracuda"},
	{"bl.spamcop.net", "SpamCop"},
	{"dnsbl-1.uceprotect.net", "UCEPROTECT"},
	{"all.s5h.net", "s5h"},
}

func ComputeIPScore(ipType string, flagged bool, risk *int, locatedCountry string, ev IPEvidence) IPScore {
	checked := 0
	if ipType != "" {
		checked++
	}
	if ev.RegisteredCountry != "" || ev.RPKI != "" {
		checked++
	}
	if ev.TorExit != nil {
		checked++
	}
	for _, v := range ev.Blocklists {
		if v != nil {
			checked++
			break
		}
	}

	var hits []string
	var emailHits []string
	for _, z := range dnsblZones {
		if v := ev.Blocklists[z[0]]; v != nil && *v {
			hits = append(hits, z[1])
			if z[0] != "dnsbl.dronebl.org" {
				emailHits = append(emailHits, z[1])
			}
		}
	}
	if hits == nil {
		hits = []string{}
	}

	if ipType == "" {
		return IPScore{
			Factors:           []ScoreFactor{},
			Checked:           checked,
			SourceCount:       4,
			RegisteredCountry: ev.RegisteredCountry,
			BlocklistHits:     hits,
		}
	}

	score := 60
	switch ipType {
	case "Residential", "Wireless":
		score = 80
	case "Business":
		score = 70
	}

	factors := []ScoreFactor{}
	var anon *ScoreFactor
	if flagged {
		name := "proxy"
		if ipType == "VPN" {
			name = "vpn"
		}
		anon = &ScoreFactor{Name: name, Points: -25}
	}
	var fraud *ScoreFactor
	if risk != nil {
		if *risk >= 67 {
			fraud = &ScoreFactor{Name: "fraudHigh", Points: -25}
		} else if *risk >= 34 {
			fraud = &ScoreFactor{Name: "fraudMedium", Points: -10}
		}
	}
	if anon != nil && (fraud == nil || anon.Points <= fraud.Points) {
		factors = append(factors, *anon)
	} else if fraud != nil {
		factors = append(factors, *fraud)
	}

	if v := ev.Blocklists["dnsbl.dronebl.org"]; v != nil && *v {
		factors = append(factors, ScoreFactor{Name: "attackList", Points: -20})
	}
	if len(emailHits) > 0 {
		factors = append(factors, ScoreFactor{Name: "emailList", Points: -5})
	}

	native := ev.RegisteredCountry != "" && locatedCountry != "" && ev.RegisteredCountry == locatedCountry
	if ev.RegisteredCountry != "" && locatedCountry != "" && !native {
		factors = append(factors, ScoreFactor{Name: "foreignRegistration", Points: -10})
	}
	if strings.HasPrefix(ev.RPKI, "invalid") {
		factors = append(factors, ScoreFactor{Name: "rpkiInvalid", Points: -10})
	}

	if len(factors) == 0 && (ev.TorExit == nil || !*ev.TorExit) {
		bonus := 2
		if checked == 4 {
			bonus = 5
		}
		if native {
			factors = append(factors, ScoreFactor{Name: "nativeRegistration", Points: bonus})
		}
		if ev.RPKI == "valid" {
			factors = append(factors, ScoreFactor{Name: "rpkiValid", Points: bonus})
		}
	}

	for _, f := range factors {
		score += f.Points
	}
	if score < 0 {
		score = 0
	} else if score > 100 {
		score = 100
	}
	if ev.TorExit != nil && *ev.TorExit {
		delta := 20 - score
		if delta > 0 {
			delta = 0
		}
		factors = append(factors, ScoreFactor{Name: "tor", Points: delta})
		if score > 20 {
			score = 20
		}
	}

	return IPScore{
		Score:             &score,
		Grade:             gradeForScore(score),
		Factors:           factors,
		Checked:           checked,
		SourceCount:       4,
		RegisteredCountry: ev.RegisteredCountry,
		BlocklistHits:     hits,
	}
}

func gradeForScore(s int) string {
	switch {
	case s >= 91:
		return "A+"
	case s >= 81:
		return "A"
	case s >= 66:
		return "B"
	case s >= 46:
		return "C"
	case s >= 21:
		return "D"
	default:
		return "F"
	}
}

var bashIDRe = regexp.MustCompile(`^[0-9a-f]{8,64}$`)

func RunLeakTest(ctx context.Context, client *http.Client, resolver dns.Client) (LeakReport, error) {
	if client == nil || resolver == nil {
		return LeakReport{}, errProxyRequired
	}
	getText := func(c context.Context, rawURL string) (string, error) {
		req, err := http.NewRequestWithContext(c, http.MethodGet, rawURL, nil)
		if err != nil {
			return "", err
		}
		resp, err := client.Do(req)
		if err != nil {
			return "", err
		}
		defer resp.Body.Close()
		if resp.StatusCode < 200 || resp.StatusCode >= 300 {
			return "", fmt.Errorf("HTTP %d from %s", resp.StatusCode, rawURL)
		}
		b, err := io.ReadAll(io.LimitReader(resp.Body, 4*1024*1024))
		return string(b), err
	}

	idBody, err := getText(ctx, "https://bash.ws/id")
	if err != nil {
		return LeakReport{}, err
	}
	id := strings.TrimSpace(idBody)
	if !bashIDRe.MatchString(id) {
		return LeakReport{}, errors.New("bash.ws returned invalid test id")
	}

	var wg sync.WaitGroup
	for i := 1; i <= 8; i++ {
		wg.Add(1)
		go func(idx int) {
			defer wg.Done()
			if ctx.Err() == nil {
				_, _, _ = resolver.LookupIP(fmt.Sprintf("%d.%s.bash.ws", idx, id), dns.IPOption{IPv4Enable: true, IPv6Enable: true})
			}
		}(i)
	}
	wg.Wait()

	rawJSON, err := getText(ctx, fmt.Sprintf("https://bash.ws/dnsleak/test/%s?json", id))
	if err != nil {
		return LeakReport{}, err
	}
	var entries []map[string]any
	if err := json.Unmarshal([]byte(rawJSON), &entries); err != nil {
		return LeakReport{}, err
	}

	str := func(m map[string]any, k string) string {
		if m == nil {
			return ""
		}
		if s, ok := m[k].(string); ok {
			return strings.TrimSpace(s)
		}
		if m[k] != nil {
			return strings.TrimSpace(fmt.Sprint(m[k]))
		}
		return ""
	}

	var me map[string]any
	dnsMap := map[string]DNSServerInfo{}
	var dnsOrder []string
	for _, e := range entries {
		switch str(e, "type") {
		case "ip":
			if me == nil {
				me = e
			}
		case "dns":
			ip := str(e, "ip")
			if ip == "" {
				continue
			}
			if _, ok := dnsMap[ip]; !ok {
				dnsOrder = append(dnsOrder, ip)
				dnsMap[ip] = DNSServerInfo{
					IP:          ip,
					Country:     str(e, "country_name"),
					CountryCode: strings.ToUpper(str(e, "country")),
					ASN:         str(e, "asn"),
				}
			}
		}
	}

	ip := str(me, "ip")
	var ev IPEvidence
	if ip != "" {
		ev = gatherIPEvidence(ctx, ip, getText, resolver)
	}

	info, _ := ev.Check[ip].(map[string]any)
	scored := ev.Check != nil && str(ev.Check, "status") == "ok" && info != nil
	cc := strings.ToUpper(str(me, "country"))
	country := str(me, "country_name")
	provider := str(me, "asn")
	ipType := ""
	var riskPtr *int
	if scored {
		if v := strings.ToUpper(str(info, "isocode")); v != "" {
			cc = v
		}
		if v := str(info, "country"); v != "" {
			country = v
		}
		if v := str(info, "provider"); v != "" {
			provider = v
		}
		ipType = str(info, "type")
		if r, err := strconv.Atoi(str(info, "risk")); err == nil {
			riskPtr = &r
		}
	}

	dnsList := make([]DNSServerInfo, 0, len(dnsOrder))
	dnsLeak := false
	for _, dIP := range dnsOrder {
		d := dnsMap[dIP]
		if d.CountryCode == "IR" {
			dnsLeak = true
		}
		dnsList = append(dnsList, d)
	}

	return LeakReport{
		IP:          ip,
		Country:     country,
		CountryCode: cc,
		Provider:    provider,
		IPType:      ipType,
		DNSServers:  dnsList,
		ViaNoXray:   true,
		DNSLeak:     dnsLeak,
		IPInIran:    cc == "IR",
		Score:       ComputeIPScore(ipType, scored && str(info, "proxy") == "yes", riskPtr, cc, ev),
	}, nil
}

func gatherIPEvidence(ctx context.Context, ip string, getText func(context.Context, string) (string, error), resolver dns.Client) IPEvidence {
	getJSON := func(u string) map[string]any {
		body, err := getText(ctx, u)
		if err != nil {
			return nil
		}
		var m map[string]any
		if json.Unmarshal([]byte(body), &m) != nil {
			return nil
		}
		return m
	}

	const ripe = "https://stat.ripe.net/data"
	ev := IPEvidence{Blocklists: map[string]*bool{}}
	var mu sync.Mutex
	var wg sync.WaitGroup

	wg.Add(4)
	go func() {
		defer wg.Done()
		m := getJSON(fmt.Sprintf("https://proxycheck.io/v2/%s?vpn=1&risk=1&asn=1", ip))
		mu.Lock()
		ev.Check = m
		mu.Unlock()
	}()
	go func() {
		defer wg.Done()
		netInfo := getJSON(fmt.Sprintf("%s/network-info/data.json?resource=%s&sourceapp=noxray", ripe, ip))
		data, _ := netInfo["data"].(map[string]any)
		asns, _ := data["asns"].([]any)
		prefix, _ := data["prefix"].(string)
		if len(asns) == 0 || prefix == "" {
			return
		}
		rpki := getJSON(fmt.Sprintf("%s/rpki-validation/data.json?resource=AS%v&prefix=%s&sourceapp=noxray", ripe, asns[0], prefix))
		if d, ok := rpki["data"].(map[string]any); ok {
			if st, ok := d["status"].(string); ok {
				mu.Lock()
				ev.RPKI = st
				mu.Unlock()
			}
		}
	}()
	go func() {
		defer wg.Done()
		m := getJSON(fmt.Sprintf("%s/rir-stats-country/data.json?resource=%s&sourceapp=noxray", ripe, ip))
		data, _ := m["data"].(map[string]any)
		locs, _ := data["located_resources"].([]any)
		if len(locs) > 0 {
			if first, ok := locs[0].(map[string]any); ok {
				if cc, ok := first["location"].(string); ok && len(cc) == 2 {
					mu.Lock()
					ev.RegisteredCountry = strings.ToUpper(cc)
					mu.Unlock()
				}
			}
		}
	}()
	go func() {
		defer wg.Done()
		body, err := getText(ctx, "https://check.torproject.org/torbulkexitlist")
		if err != nil {
			return
		}
		found := false
		for _, line := range strings.Split(body, "\n") {
			if strings.TrimSpace(line) == ip {
				found = true
				break
			}
		}
		mu.Lock()
		ev.TorExit = &found
		mu.Unlock()
	}()

	for _, z := range dnsblZones {
		zone := z[0]
		wg.Add(1)
		go func(zName string) {
			defer wg.Done()
			res := checkDNSBL(ctx, resolver, ip, zName)
			mu.Lock()
			ev.Blocklists[zName] = res
			mu.Unlock()
		}(zone)
	}
	wg.Wait()
	return ev
}

func checkDNSBL(ctx context.Context, resolver dns.Client, ip, zone string) *bool {
	parts := strings.Split(ip, ".")
	if len(parts) != 4 {
		return nil
	}
	rev := parts[3] + "." + parts[2] + "." + parts[1] + "." + parts[0] + "." + zone
	if ctx.Err() != nil {
		return nil
	}
	addrs, _, err := resolver.LookupIP(rev, dns.IPOption{IPv4Enable: true})
	if err != nil {
		if dns.RCodeFromError(err) == 3 {
			f := false
			return &f
		}
		return nil
	}
	for _, a := range addrs {
		if strings.HasPrefix(a.String(), "127.255.") {
			return nil
		}
	}
	for _, a := range addrs {
		if strings.HasPrefix(a.String(), "127.") {
			t := true
			return &t
		}
	}
	f := false
	return &f
}
