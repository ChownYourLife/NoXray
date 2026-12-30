package main

import (
	"archive/tar"
	"bytes"
	"compress/gzip"
	"context"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"io/fs"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
)

func TestRouterVersions(t *testing.T) {
	for _, tc := range []struct {
		next, current string
		newer         bool
	}{
		{"1.1.4", "1.1.3", true}, {"2.10.0", "2.9.1", true}, {"v1.2.0", "1.1.3", true}, {"1.2", "1.1.9", true}, {"2", "1.9", true},
		{"1.2", "1.2.0", false}, {"v1.1.2", "1.1.3", false}, {"", "1", false}, {"nightly", "1", false}, {"2.0.0-rc1", "1", false}, {"2..1", "1", false}, {"2.1.1.1", "1", false}, {"18446744073709551616", "1", false}, {"2", "dev", false},
	} {
		if isNewerVersion(tc.next, tc.current) != tc.newer {
			t.Errorf("compare %q to %q", tc.next, tc.current)
		}
	}
	for arch, want := range map[string]string{"arm": "armv7", "arm64": "arm64", "amd64": "amd64", "mips": "mips"} {
		if openwrtArchFor(arch) != want {
			t.Errorf("wrong mapping for %s", arch)
		}
	}
}

const fixtureBinary = "#!/bin/sh\n[ \"$1\" = -version ] || exit 1\necho 'noxray-openwrt 1.1.4 (Xray-core 26.0)'\n"
const fixtureName = "noxray-openwrt-arm64.tar.gz"

func fixtureArchive(t *testing.T, variant string) []byte {
	t.Helper()
	var buf bytes.Buffer
	gz := gzip.NewWriter(&buf)
	tw := tar.NewWriter(gz)
	entry := func(name, body string, kind byte) {
		h := &tar.Header{Name: name, Size: int64(len(body)), Mode: 0777, Typeflag: kind}
		if kind == tar.TypeSymlink || kind == tar.TypeLink {
			h.Linkname = "../outside"
		}
		if err := tw.WriteHeader(h); err != nil {
			t.Fatal(err)
		}
		if _, err := tw.Write([]byte(body)); err != nil {
			t.Fatal(err)
		}
	}
	entry("arm64/", "", tar.TypeDir)
	entry("arm64/luci/", "", tar.TypeDir)
	for _, key := range []string{"noxray.init", "noxray.fw4.include", "luci/menu.json", "luci/acl.json", "luci/view.js", "geoip.dat", "geosite.dat", "install.sh", "state.json"} {
		entry("arm64/"+key, "new "+key, tar.TypeReg)
	}
	if variant != "missing" {
		entry("arm64/noxray-openwrt", fixtureBinary, tar.TypeReg)
	}
	switch variant {
	case "traversal":
		entry("arm64/../evil", "bad", tar.TypeReg)
	case "absolute":
		entry("/evil", "bad", tar.TypeReg)
	case "duplicate":
		entry("arm64/noxray-openwrt", "bad", tar.TypeReg)
	case "symlink":
		entry("arm64/link", "", tar.TypeSymlink)
	case "hardlink":
		entry("arm64/link", "", tar.TypeLink)
	case "wrongroot":
		entry("amd64/file", "bad", tar.TypeReg)
	}
	if err := tw.Close(); err != nil {
		t.Fatal(err)
	}
	if err := gz.Close(); err != nil {
		t.Fatal(err)
	}
	return buf.Bytes()
}

type updateFixture struct {
	*Engine
	root               string
	restarts, requests atomic.Int32
}

func (f *updateFixture) path(name string) string { return filepath.Join(f.root, name) }
func (f *updateFixture) assertFile(t *testing.T, name, content string, mode fs.FileMode) {
	t.Helper()
	data, err := os.ReadFile(f.path(name))
	if err != nil || string(data) != content {
		t.Fatalf("%s: got %q, %v", name, data, err)
	}
	info, err := os.Stat(f.path(name))
	if err != nil || info.Mode().Perm() != mode {
		t.Errorf("%s: want mode %o, got %v, %v", name, mode, info, err)
	}
}
func newUpdateFixture(t *testing.T, variant string) *updateFixture {
	t.Helper()
	store, err := NewStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	f := &updateFixture{Engine: NewEngine(store, t.TempDir(), 12345, true), root: t.TempDir()}
	t.Cleanup(f.Shutdown)
	for path, body := range map[string]string{
		routerBinary: "old binary", routerInit: "old init", "/etc/noxray/state.json": "private", "/etc/noxray/tailscale/key": "secret", "/usr/share/noxray/geoip.dat": "custom",
		"/usr/share/luci/menu.d/luci-app-noxray.json": "old menu", "/usr/share/rpcd/acl.d/luci-app-noxray.json": "old acl", "/www/luci-static/resources/view/noxray/main.js": "old view", "/tmp/luci-indexcache.1": "old cache", "/tmp/luci-modulecache/old": "cache",
	} {
		if err := os.MkdirAll(filepath.Dir(f.path(path)), 0755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(f.path(path), []byte(body), 0600); err != nil {
			t.Fatal(err)
		}
	}
	archive := fixtureArchive(t, variant)
	digest := fmt.Sprintf("%x", sha256.Sum256(archive))
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		f.requests.Add(1)
		if !strings.HasPrefix(r.UserAgent(), "NoXray-OpenWrt/") {
			t.Error("no user agent")
		}
		switch r.URL.Path {
		case "/latest":
			if r.Header.Get("Accept") != "application/vnd.github+json" {
				t.Error("wrong release request")
			}
			tag := "v1.1.4"
			if variant == "same" {
				tag = "v1.1.3"
			}
			asset := func(name, sha string) map[string]any {
				return map[string]any{"name": name, "digest": sha, "size": len(archive), "browser_download_url": "http://" + r.Host + "/download/" + tag + "/" + name}
			}
			assets := []map[string]any{asset("noxray-openwrt-amd64.tar.gz", "sha256:"+digest), asset("noxray-1.1.0-arm64.ipk", "sha256:"+digest)}
			target := asset(fixtureName, "sha256:"+strings.ToUpper(digest))
			switch variant {
			case "badsha":
				target["digest"] = "sha256:" + strings.Repeat("0", 64)
			case "manifest", "wrongmanifest":
				delete(target, "digest")
				assets = append(assets, asset("SHA256SUMS.txt", ""))
			case "invalid":
				target["digest"] = "sha256:no"
			case "unsigned":
				delete(target, "digest")
			case "external":
				target["browser_download_url"] = "https://example.org/" + fixtureName
			case "oversize":
				target["size"] = archiveLimit + 1
			}
			if variant != "noasset" {
				assets = append(assets, target)
			}
			_ = json.NewEncoder(w).Encode(map[string]any{"tag_name": tag, "assets": assets, "draft": variant == "draft", "prerelease": variant == "prerelease"})
		case "/download/v1.1.4/SHA256SUMS.txt":
			fmt.Fprintf(w, "%s  %s.bak\n", digest, fixtureName)
			if variant == "manifest" {
				fmt.Fprintf(w, "%s *%s\n", digest, fixtureName)
			}
		case "/download/v1.1.4/" + fixtureName:
			w.Write(archive)
		default:
			t.Errorf("unexpected fetch %s", r.URL.Path)
			http.NotFound(w, r)
		}
	}))
	t.Cleanup(srv.Close)
	f.updater.ops = updaterOps{root: f.root, latestURL: srv.URL + "/latest", releases: srv.URL, arch: "arm64", currentVersion: "1.1.3", eligible: func() bool { return variant != "host" },
		verify: func(ctx context.Context, file, version string) error {
			if variant == "verifier" {
				return errUpdateBinary
			}
			if variant == "rollback" {
				if err := os.Remove(file); err != nil {
					t.Fatal(err)
				}
				return nil
			}
			return verifyRouterBinary(ctx, file, version)
		}, restart: func() error {
			f.restarts.Add(1)
			if variant == "restart" {
				return errors.New("failed")
			}
			return nil
		}}
	return f
}

func TestRouterReleaseCheck(t *testing.T) {
	for _, variant := range []string{"digest", "manifest", "wrongmanifest", "invalid", "unsigned", "external", "oversize", "host", "noasset", "same", "draft", "prerelease"} {
		t.Run(variant, func(t *testing.T) {
			f := newUpdateFixture(t, variant)
			err := f.CheckUpdate(t.Context())
			s := f.UpdateStatus()
			if variant == "draft" || variant == "prerelease" {
				if err == nil || s.Available || s.LastError == "" {
					t.Fatal(s)
				}
				return
			}
			if err != nil || s.Available != (variant != "same") || s.LastCheckedUnix == 0 || s.Latest == nil || s.Checking {
				t.Fatalf("%+v %v", s, err)
			}
			want := variant == "digest" || variant == "manifest"
			if s.CanInstall != want || s.Latest.CanInstall != want {
				t.Fatalf("%+v", s.Latest)
			}
			if want {
				if s.Latest.AssetName != fixtureName || len(s.Latest.SHA256) != 64 || s.Latest.Version != "1.1.4" {
					t.Fatal(s.Latest)
				}
				s.Latest.SHA256 = "modified"
				if f.UpdateStatus().Latest.SHA256 == "modified" {
					t.Fatal("mutable cached release")
				}
			} else if err := f.ApplyUpdate(t.Context()); err != errUpdateUnavailable || f.restarts.Load() != 0 {
				t.Fatalf("unexpected apply: %v", err)
			}
		})
	}
}

func TestRouterUpdateAPI(t *testing.T) {
	f := newUpdateFixture(t, "manifest")
	handler := NewWebHandler(f.store, f.Engine)
	call := func(method, path, header, value string, want int) string {
		t.Helper()
		r := httptest.NewRequest(method, "/api/update"+path, nil)
		if header != "" {
			r.Header.Set(header, value)
		}
		w := httptest.NewRecorder()
		handler.ServeHTTP(w, r)
		if w.Code != want {
			t.Fatalf("%s: %d %s", path, w.Code, w.Body.String())
		}
		return w.Body.String()
	}
	call("POST", "/apply", "Origin", "https://example.net", 403)
	call("POST", "/check", "Sec-Fetch-Site", "cross-site", 403)
	if !strings.Contains(call("GET", "", "", "", 200), `"currentVersion":"1.1.3"`) || f.requests.Load() != 0 {
		t.Fatal("status fetched release")
	}
	if !strings.Contains(call("POST", "/check", "", "", 200), `"available":true`) {
		t.Fatal("release missing")
	}
	if !strings.Contains(call("POST", "/apply", "", "", 200), `"restarting":true`) {
		t.Fatal("restart missing")
	}
	if f.restarts.Load() != 1 || f.UpdateStatus().Stage != "restarting" || !f.UpdateStatus().Installing {
		t.Fatal(f.UpdateStatus())
	}
	call("POST", "/apply", "", "", 409)
	call("POST", "/check", "", "", 409)
	f.assertFile(t, routerBinary, fixtureBinary, 0755)
	f.assertFile(t, routerInit, "new noxray.init", 0755)
	f.assertFile(t, "usr/share/noxray/fw4-include.sh", "new noxray.fw4.include", 0755)
	f.assertFile(t, "usr/share/luci/menu.d/luci-app-noxray.json", "new luci/menu.json", 0644)
	f.assertFile(t, "usr/share/rpcd/acl.d/luci-app-noxray.json", "new luci/acl.json", 0644)
	f.assertFile(t, "www/luci-static/resources/view/noxray/main.js", "new luci/view.js", 0644)
	f.assertFile(t, "etc/noxray/state.json", "private", 0600)
	f.assertFile(t, "etc/noxray/tailscale/key", "secret", 0600)
	f.assertFile(t, "usr/share/noxray/geoip.dat", "custom", 0600)
	f.assertFile(t, "usr/share/noxray/geosite.dat", "new geosite.dat", 0644)
	for _, file := range []string{"tmp/luci-indexcache.1", "tmp/luci-modulecache"} {
		if _, err := os.Stat(f.path(file)); !os.IsNotExist(err) {
			t.Errorf("stale %s", file)
		}
	}
}

func TestRouterUpdateFailures(t *testing.T) {
	for variant, want := range map[string]error{"badsha": errUpdateChecksum, "traversal": errUpdateArchive, "absolute": errUpdateArchive, "duplicate": errUpdateArchive, "symlink": errUpdateArchive, "hardlink": errUpdateArchive, "wrongroot": errUpdateArchive, "missing": errUpdateArchive, "verifier": errUpdateBinary, "restart": errUpdateRestart, "rollback": errUpdateStorage} {
		t.Run(variant, func(t *testing.T) {
			f := newUpdateFixture(t, variant)
			if err := f.ApplyUpdate(t.Context()); err != want {
				t.Fatalf("got %v want %v", err, want)
			}
			if s := f.UpdateStatus(); s.Installing || s.Stage != "" || s.LastError != want.Error() {
				t.Fatalf("%+v", s)
			}
			if variant == "restart" {
				f.assertFile(t, routerBinary, fixtureBinary, 0755)
				if f.restarts.Load() != 1 {
					t.Fatal("not scheduled")
				}
				return
			}
			if f.restarts.Load() != 0 {
				t.Fatal("unexpected restart")
			}
			f.assertFile(t, routerBinary, "old binary", 0600)
			f.assertFile(t, routerInit, "old init", 0600)
			f.assertFile(t, "usr/share/luci/menu.d/luci-app-noxray.json", "old menu", 0600)
			if _, err := os.Stat(f.path("usr/share/noxray/geosite.dat")); !os.IsNotExist(err) {
				t.Error("new geo file left behind")
			}
			if err := filepath.WalkDir(f.root, func(path string, d fs.DirEntry, err error) error {
				if err == nil && strings.HasPrefix(d.Name(), ".noxray-update-") {
					t.Errorf("leftover %s", path)
				}
				return err
			}); err != nil {
				t.Fatal(err)
			}
		})
	}
}

func TestRouterUpdateGuard(t *testing.T) {
	f := newUpdateFixture(t, "digest")
	if err := f.updater.begin(false); err != nil {
		t.Fatal(err)
	}
	if f.CheckUpdate(t.Context()) != errUpdateBusy || f.ApplyUpdate(t.Context()) != errUpdateBusy {
		t.Fatal("overlapping update allowed")
	}
	f.updater.finish(nil)
	if _, err := f.store.Update(func(s *State) error { s.Settings.KillSwitch.Enabled = true; return nil }); err != nil {
		t.Fatal(err)
	}
	if f.CheckUpdate(t.Context()) != errProxyRequired || f.ApplyUpdate(t.Context()) != errProxyRequired || f.requests.Load() != 0 {
		t.Fatal("direct request during lockdown")
	}
}
