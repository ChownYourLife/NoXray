package main

import (
	"context"
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

// Keep only the country/category keys. Reading the two dat files into
// permanent byte slices costs more than 27 MiB on the router.
type GeoIndex struct {
	mu   sync.Mutex
	dir  string
	tags map[string]map[string]bool
}

func NewGeoIndex(dir string) *GeoIndex {
	return &GeoIndex{dir: dir, tags: make(map[string]map[string]bool)}
}

func (g *GeoIndex) Invalidate() {
	g.mu.Lock()
	defer g.mu.Unlock()
	clear(g.tags)
}

// Both GeoIPList and GeoSiteList use length-delimited entries (field 1)
// with a country_code string (field 1). Skip the nested CIDR/domain payloads.
func geoTags(path string) map[string]bool {
	f, err := os.Open(path)
	if err != nil {
		return nil
	}
	defer f.Close()
	info, err := f.Stat()
	if err != nil {
		return nil
	}
	var buf [4096]byte
	var window []byte
	var base int64
	field := func(pos, limit int64) (byte, int64, int64) {
		if pos >= limit {
			return 0, 0, 0
		}
		if pos-base+256 > int64(len(window)) {
			n, _ := f.ReadAt(buf[:], pos)
			window, base = buf[:n], pos
		}
		raw := window[pos-base:]
		if len(raw) < 2 || raw[0]&7 != 2 {
			return 0, 0, 0
		}
		size, n := binary.Uvarint(raw[1:])
		start := pos + 1 + int64(n)
		if n <= 0 || start > limit || size > uint64(limit-start) {
			return 0, 0, 0
		}
		return raw[0], start, start + int64(size)
	}
	tags := make(map[string]bool)
	for pos := int64(0); pos < info.Size(); {
		key, start, end := field(pos, info.Size())
		if key != 0x0a {
			return nil
		}
		for start < end {
			k, lo, hi := field(start, end)
			if k == 0 {
				break
			}
			if k == 0x0a {
				if hi-lo <= 128 && hi-base <= int64(len(window)) {
					tags[strings.ToLower(string(window[lo-base:hi-base]))] = true
				}
				break
			}
			start = hi
		}
		pos = end
	}
	return tags
}

func (g *GeoIndex) FileExists(name string) bool {
	if g == nil || g.dir == "" {
		return false
	}
	info, err := os.Stat(filepath.Join(g.dir, name))
	return err == nil && info.Size() > 0
}

func (g *GeoIndex) Contains(file, tag string) bool {
	if g == nil || g.dir == "" {
		return false
	}
	code := strings.TrimSpace(tag)
	if at := strings.IndexByte(code, '@'); at >= 0 {
		code = code[:at]
	}
	code = strings.TrimPrefix(code, "!")
	if code == "" {
		return false
	}

	g.mu.Lock()
	defer g.mu.Unlock()
	tags, loaded := g.tags[file]
	if !loaded {
		tags = geoTags(filepath.Join(g.dir, file))
		g.tags[file] = tags
	}
	return tags[strings.ToLower(code)]
}

// Problem checks a routing matcher such as geosite:google, geoip:ir, or ext:iran.dat:ads.
func (g *GeoIndex) Problem(matcher string) string {
	m := strings.TrimSpace(matcher)
	lower := strings.ToLower(m)
	var file, tag string
	switch {
	case strings.HasPrefix(lower, "geosite:"):
		file, tag = "geosite.dat", m[8:]
	case strings.HasPrefix(lower, "geoip:"):
		file, tag = "geoip.dat", m[6:]
	case strings.HasPrefix(lower, "ext:"):
		parts := strings.Split(m, ":")
		if len(parts) < 3 {
			return fmt.Sprintf("%q should look like ext:file.dat:tag", m)
		}
		file = parts[1]
		tag = strings.Join(parts[2:], ":")
	default:
		return ""
	}
	if !g.FileExists(file) {
		return fmt.Sprintf("%s is missing; update geo files in Settings", file)
	}
	if !g.Contains(file, tag) {
		return fmt.Sprintf("%q is not in %s", tag, file)
	}
	return ""
}

func IsGeoMatcher(matcher string) bool {
	lower := strings.ToLower(strings.TrimSpace(matcher))
	return strings.HasPrefix(lower, "geosite:") || strings.HasPrefix(lower, "geoip:") || strings.HasPrefix(lower, "ext:")
}

type GeoStatus struct {
	GeoIPOK      bool  `json:"geoipOk"`
	GeoSiteOK    bool  `json:"geositeOk"`
	GeoIPBytes   int64 `json:"geoipBytes"`
	GeoSiteBytes int64 `json:"geositeBytes"`
	AgeDays      int   `json:"ageDays"`
}

func (g *GeoIndex) Status() GeoStatus {
	st := GeoStatus{AgeDays: -1}
	if g == nil || g.dir == "" {
		return st
	}
	if info, err := os.Stat(filepath.Join(g.dir, "geoip.dat")); err == nil && info.Size() > 0 {
		st.GeoIPOK = true
		st.GeoIPBytes = info.Size()
	}
	if info, err := os.Stat(filepath.Join(g.dir, "geosite.dat")); err == nil && info.Size() > 0 {
		st.GeoSiteOK = true
		st.GeoSiteBytes = info.Size()
		st.AgeDays = int(time.Since(info.ModTime()).Hours() / 24)
		if st.AgeDays < 0 {
			st.AgeDays = 0
		}
	}
	return st
}

func GeoURLsForSettings(settings AppSettings) [][2]string {
	switch settings.GeoSource {
	case "chocolate4u":
		return [][2]string{
			{"geoip.dat", "https://github.com/Chocolate4U/Iran-v2ray-rules/releases/latest/download/geoip.dat"},
			{"geosite.dat", "https://github.com/Chocolate4U/Iran-v2ray-rules/releases/latest/download/geosite.dat"},
		}
	case "v2fly":
		return [][2]string{
			{"geoip.dat", "https://github.com/v2fly/geoip/releases/latest/download/geoip.dat"},
			{"geosite.dat", "https://github.com/v2fly/domain-list-community/releases/latest/download/dlc.dat"},
		}
	case "custom":
		return [][2]string{
			{"geoip.dat", strings.TrimSpace(settings.GeoIPURL)},
			{"geosite.dat", strings.TrimSpace(settings.GeoSiteURL)},
		}
	default:
		return [][2]string{
			{"geoip.dat", "https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geoip.dat"},
			{"geosite.dat", "https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geosite.dat"},
		}
	}
}

// UpdateGeoFiles downloads geoip.dat and geosite.dat for the configured GeoSource,
// verifying SHA-256 when published alongside the file and checking a minimum size.
func UpdateGeoFiles(ctx context.Context, dir string, settings AppSettings, client *http.Client) error {
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return err
	}
	if client == nil {
		client = http.DefaultClient
	}
	for _, pair := range GeoURLsForSettings(settings) {
		name, rawURL := pair[0], pair[1]
		u, err := url.Parse(rawURL)
		if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" {
			return fmt.Errorf("%s: enter a valid http(s) URL in Settings › Geo files", name)
		}
		if err := downloadGeoFile(ctx, client, rawURL, filepath.Join(dir, name)); err != nil {
			return fmt.Errorf("%s: %w", name, err)
		}
	}
	return nil
}

func downloadGeoFile(ctx context.Context, client *http.Client, fileURL, dest string) error {
	expectedSum := ""
	sumReq, err := http.NewRequestWithContext(ctx, http.MethodGet, fileURL+".sha256sum", nil)
	if err == nil {
		if sumResp, err := client.Do(sumReq); err == nil {
			sumBody, _ := io.ReadAll(io.LimitReader(sumResp.Body, 1024))
			_ = sumResp.Body.Close()
			if sumResp.StatusCode >= 200 && sumResp.StatusCode < 300 {
				fields := strings.Fields(string(sumBody))
				if len(fields) > 0 && len(fields[0]) == 64 {
					expectedSum = strings.ToLower(fields[0])
				}
			}
		}
	}

	req, err := http.NewRequestWithContext(ctx, http.MethodGet, fileURL, nil)
	if err != nil {
		return err
	}
	resp, err := client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return fmt.Errorf("download HTTP %d", resp.StatusCode)
	}

	tmp := dest + ".tmp"
	f, err := os.OpenFile(tmp, os.O_CREATE|os.O_WRONLY|os.O_TRUNC, 0o644)
	if err != nil {
		return err
	}
	h := sha256.New()
	n, err := io.Copy(io.MultiWriter(f, h), resp.Body)
	if err != nil {
		_ = f.Close()
		_ = os.Remove(tmp)
		return err
	}
	if n < 50*1024 {
		_ = f.Close()
		_ = os.Remove(tmp)
		return fmt.Errorf("file looks incomplete (%d bytes)", n)
	}
	if err := f.Sync(); err != nil {
		_ = f.Close()
		_ = os.Remove(tmp)
		return err
	}
	if err := f.Close(); err != nil {
		_ = os.Remove(tmp)
		return err
	}
	if expectedSum != "" {
		actual := hex.EncodeToString(h.Sum(nil))
		if actual != expectedSum {
			_ = os.Remove(tmp)
			return fmt.Errorf("sha256 mismatch: got %s want %s", actual, expectedSum)
		}
	}
	return os.Rename(tmp, dest)
}
