package main

import (
	"archive/tar"
	"compress/gzip"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"io/fs"
	"log"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"slices"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"
)

const (
	routerBinary = "/usr/bin/noxray-openwrt"
	routerInit   = "/etc/init.d/noxray"
	archiveLimit = 128 << 20
)

var (
	errUpdateBusy        = errors.New("update already in progress")
	errUpdateUnavailable = errors.New("automatic installation unavailable")
	errUpdateNetwork     = errors.New("could not download release data")
	errUpdateArchive     = errors.New("invalid update archive")
	errUpdateChecksum    = errors.New("downloaded archive checksum mismatch")
	errUpdateBinary      = errors.New("incompatible update binary")
	errUpdateRestart     = errors.New("restart NoXray manually")
	errUpdateStorage     = errors.New("could not write update files")
)

type ReleaseInfo struct {
	Version     string `json:"version"`
	Tag         string `json:"tag"`
	URL         string `json:"url"`
	PublishedAt string `json:"publishedAt"`
	AssetName   string `json:"assetName"`
	AssetURL    string `json:"assetUrl"`
	AssetSize   int64  `json:"assetSize"`
	SHA256      string `json:"sha256"`
	CanInstall  bool   `json:"canInstall"`
}

type UpdateStatus struct {
	CurrentVersion  string       `json:"currentVersion"`
	Arch            string       `json:"arch"`
	Checking        bool         `json:"checking"`
	Installing      bool         `json:"installing"`
	Stage           string       `json:"stage"`
	Available       bool         `json:"available"`
	Latest          *ReleaseInfo `json:"latest,omitempty"`
	LastCheckedUnix int64        `json:"lastCheckedUnix"`
	LastError       string       `json:"lastError"`
	CanInstall      bool         `json:"canInstall"`
}

type updaterOps struct {
	latestURL, releases, root, arch, currentVersion string
	eligible                                        func() bool
	verify                                          func(context.Context, string, string) error
	restart                                         func() error
}

type routerUpdater struct {
	mu     sync.Mutex
	status UpdateStatus
	ops    updaterOps
}

func defaultUpdaterOps() updaterOps {
	return updaterOps{
		latestURL: "https://api.github.com/repos/ChownYourLife/NoXray/releases/latest",
		releases:  "https://github.com/ChownYourLife/NoXray/releases",
		root:      "/", arch: openwrtArch(), currentVersion: AppVersion,
		eligible: canSelfUpdate, verify: verifyRouterBinary,
		restart: func() error {
			// Give the HTTP response time to flush before procd signals the old daemon.
			cmd := exec.Command("/bin/sh", "-c", "sleep 1; exec /etc/init.d/noxray restart")
			cmd.SysProcAttr = &syscall.SysProcAttr{Setsid: true}
			// Nil standard streams attach to the null device.
			if err := cmd.Start(); err != nil {
				return err
			}
			go func() {
				if err := cmd.Wait(); err != nil {
					log.Printf("NoXray restart failed: %v", err)
				}
			}()
			return nil
		},
	}
}

func canSelfUpdate() bool {
	if runtime.GOOS != "linux" {
		return false
	}
	if _, err := os.Stat("/etc/openwrt_release"); err != nil {
		return false
	}
	exe, err := os.Executable()
	if err != nil {
		return false
	}
	exe, err = filepath.EvalSymlinks(exe)
	if err != nil || exe != routerBinary {
		return false
	}
	init, err := os.Lstat(routerInit)
	if err != nil || !init.Mode().IsRegular() || init.Mode()&0111 == 0 {
		return false
	}
	f, err := os.CreateTemp(filepath.Dir(exe), ".noxray-write-test-*")
	if err != nil {
		return false
	}
	f.Close()
	return os.Remove(f.Name()) == nil
}

func openwrtArchFor(arch string) string {
	if arch == "arm" {
		return "armv7"
	}
	return arch
}
func openwrtArch() string { return openwrtArchFor(runtime.GOARCH) }

func numericVersion(s string) ([3]uint64, bool) {
	var v [3]uint64
	parts := strings.Split(strings.TrimPrefix(s, "v"), ".")
	if len(parts) > 3 {
		return v, false
	}
	for i, p := range parts {
		n, err := strconv.ParseUint(p, 10, 64)
		if err != nil {
			return v, false
		}
		v[i] = n
	}
	return v, true
}

func isNewerVersion(candidate, current string) bool {
	a, ok := numericVersion(candidate)
	b, valid := numericVersion(current)
	return ok && valid && slices.Compare(a[:], b[:]) > 0
}

func (e *Engine) UpdateStatus() UpdateStatus {
	u := &e.updater
	u.mu.Lock()
	defer u.mu.Unlock()
	s := u.status
	s.CurrentVersion = u.ops.currentVersion
	s.Arch = u.ops.arch
	if s.Latest != nil {
		r := *s.Latest
		s.Latest = &r
	}
	return s
}

func (u *routerUpdater) begin(install bool) error {
	u.mu.Lock()
	defer u.mu.Unlock()
	if u.status.Checking || u.status.Installing {
		return errUpdateBusy
	}
	u.status.Checking = !install
	u.status.Installing = install
	u.status.LastError = ""
	u.status.Stage = "checking"
	return nil
}
func (u *routerUpdater) stage(stage string) { u.mu.Lock(); u.status.Stage = stage; u.mu.Unlock() }
func (u *routerUpdater) finish(err error) {
	u.mu.Lock()
	defer u.mu.Unlock()
	u.status.Checking = false
	u.status.Installing = false
	u.status.Stage = ""
	if err != nil {
		u.status.LastError = err.Error()
	}
	if err == errUpdateRestart {
		u.status.CanInstall = false
	}
}

// Transport errors can contain signed redirect URLs. Keep those out of status and API responses.
func releaseStream(ctx context.Context, c *http.Client, url, accept string) (io.ReadCloser, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		return nil, errUpdateNetwork
	}
	req.Header.Set("Accept", accept)
	req.Header.Set("User-Agent", "NoXray-OpenWrt/"+AppVersion)
	res, err := c.Do(req)
	if err != nil {
		return nil, errUpdateNetwork
	}
	if res.StatusCode != http.StatusOK {
		res.Body.Close()
		return nil, errUpdateNetwork
	}
	return res.Body, nil
}
func releaseData(ctx context.Context, c *http.Client, url, accept string) ([]byte, error) {
	body, err := releaseStream(ctx, c, url, accept)
	if err != nil {
		return nil, err
	}
	defer body.Close()
	const limit = 2 << 20
	data, err := io.ReadAll(io.LimitReader(body, limit+1))
	if err != nil || len(data) > limit {
		return nil, errUpdateNetwork
	}
	return data, nil
}
func validSHA(s string) string {
	if len(s) != sha256.Size*2 {
		return ""
	}
	if _, err := hex.DecodeString(s); err != nil {
		return ""
	}
	return strings.ToLower(s)
}
func manifestSHA(data []byte, name string) string {
	var digest string
	for _, line := range strings.Split(string(data), "\n") {
		fields := strings.Fields(line)
		if len(fields) == 2 && strings.TrimPrefix(fields[1], "*") == name {
			if digest != "" || validSHA(fields[0]) == "" {
				return ""
			}
			digest = validSHA(fields[0])
		}
	}
	return digest
}

func (ops updaterOps) latest(ctx context.Context, c *http.Client) (*ReleaseInfo, error) {
	data, err := releaseData(ctx, c, ops.latestURL, "application/vnd.github+json")
	if err != nil {
		return nil, err
	}
	var meta struct {
		Tag               string `json:"tag_name"`
		Published         string `json:"published_at"`
		Draft, Prerelease bool
		Assets            []struct {
			Name, Digest string
			Size         int64
			URL          string `json:"browser_download_url"`
		}
	}
	if json.Unmarshal(data, &meta) != nil || meta.Draft || meta.Prerelease {
		return nil, errUpdateNetwork
	}
	if _, ok := numericVersion(meta.Tag); !ok {
		return nil, errUpdateNetwork
	}
	r := &ReleaseInfo{Version: strings.TrimPrefix(meta.Tag, "v"), Tag: meta.Tag, URL: ops.releases + "/tag/" + meta.Tag, PublishedAt: meta.Published}
	// Accept only exact release paths, never arbitrary URLs supplied by metadata or callers.
	prefix := ops.releases + "/download/" + meta.Tag + "/"
	target := "noxray-openwrt-" + ops.arch + ".tar.gz"
	var manifest string
	for _, a := range meta.Assets {
		if a.URL != prefix+a.Name {
			continue
		}
		switch a.Name {
		case target:
			if r.AssetName != "" {
				return nil, errUpdateNetwork
			}
			r.AssetName = a.Name
			r.AssetURL = a.URL
			r.AssetSize = a.Size
			if strings.HasPrefix(a.Digest, "sha256:") {
				r.SHA256 = validSHA(strings.TrimPrefix(a.Digest, "sha256:"))
			}
		case "SHA256SUMS.txt":
			manifest = a.URL
		}
	}
	if r.AssetName != "" && r.SHA256 == "" && manifest != "" {
		if sums, err := releaseData(ctx, c, manifest, "text/plain"); err == nil {
			r.SHA256 = manifestSHA(sums, target)
		}
	}
	r.CanInstall = isNewerVersion(meta.Tag, ops.currentVersion) && r.SHA256 != "" && r.AssetSize > 0 && r.AssetSize <= archiveLimit && ops.eligible()
	return r, nil
}

func (e *Engine) checkRelease(ctx context.Context) (*ReleaseInfo, error) {
	u := &e.updater
	ctx, cancel := context.WithTimeout(ctx, 30*time.Second)
	defer cancel()
	client, err := e.updateClient(false)
	var r *ReleaseInfo
	if err == nil {
		defer client.CloseIdleConnections()
		r, err = u.ops.latest(ctx, client)
	}
	u.mu.Lock()
	defer u.mu.Unlock()
	u.status.LastCheckedUnix = time.Now().Unix()
	u.status.Latest = r
	u.status.Available = r != nil && isNewerVersion(r.Tag, u.ops.currentVersion)
	u.status.CanInstall = r != nil && r.CanInstall
	return r, err
}
func (e *Engine) CheckUpdate(ctx context.Context) error {
	if err := e.updater.begin(false); err != nil {
		return err
	}
	_, err := e.checkRelease(ctx)
	e.updater.finish(err)
	return err
}

func (e *Engine) ApplyUpdate(ctx context.Context) (err error) {
	u := &e.updater
	if err = u.begin(true); err != nil {
		return err
	}
	defer func() {
		if err != nil {
			u.finish(err)
		}
	}()
	s := e.UpdateStatus()
	r := s.Latest
	if !s.Available || r == nil {
		r, err = e.checkRelease(ctx)
		if err != nil {
			return err
		}
	}
	if !r.CanInstall || !isNewerVersion(r.Version, u.ops.currentVersion) || validSHA(r.SHA256) == "" || !u.ops.eligible() {
		return errUpdateUnavailable
	}
	if err = e.downloadAndInstall(ctx, r); err != nil {
		return err
	}
	u.stage("restarting") // Stay busy until the new daemon takes over.
	if err = u.ops.restart(); err != nil {
		return errUpdateRestart
	}
	return nil
}

func (e *Engine) downloadAndInstall(ctx context.Context, r *ReleaseInfo) error {
	client, err := e.updateClient(false)
	if err != nil {
		return err
	}
	defer client.CloseIdleConnections()
	client.Timeout = 5 * time.Minute
	dir, err := os.MkdirTemp("", "noxray-update-*")
	if err != nil {
		return errUpdateStorage
	}
	defer os.RemoveAll(dir)
	e.updater.stage("downloading")
	archive, err := os.Create(filepath.Join(dir, "release.tar.gz"))
	if err != nil {
		return errUpdateStorage
	}
	defer archive.Close()
	body, err := releaseStream(ctx, client, r.AssetURL, "application/octet-stream")
	if err != nil {
		return err
	}
	hash := sha256.New()
	n, err := io.Copy(io.MultiWriter(archive, hash), io.LimitReader(body, archiveLimit+1))
	body.Close()
	if err != nil {
		if errors.Is(err, syscall.ENOSPC) {
			return errUpdateStorage
		}
		return errUpdateNetwork
	}
	e.updater.stage("verifying")
	if n > archiveLimit || n != r.AssetSize || hex.EncodeToString(hash.Sum(nil)) != r.SHA256 {
		return errUpdateChecksum
	}
	if _, err = archive.Seek(0, io.SeekStart); err != nil {
		return errUpdateStorage
	}
	e.updater.stage("extracting")
	return e.installRelease(ctx, archive, r.Version)
}

func verifyRouterBinary(ctx context.Context, file, version string) error {
	ctx, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()
	out, err := exec.CommandContext(ctx, file, "-version").Output()
	if err != nil || !strings.HasPrefix(string(out), "noxray-openwrt "+version+" (Xray-core ") {
		return errUpdateBinary
	}
	return nil
}

// Stage each file beside its destination so rename is atomic even when /tmp is a separate filesystem.
type routerFile struct {
	dest           string
	mode           fs.FileMode
	staged, backup string
	committed      bool
}

func (f *routerFile) stage(src io.Reader) error {
	tmp, err := os.CreateTemp(filepath.Dir(f.dest), ".noxray-update-*")
	if err != nil {
		return err
	}
	f.staged = tmp.Name()
	if _, err = io.Copy(tmp, src); err == nil {
		err = tmp.Chmod(f.mode)
	}
	if err == nil {
		err = tmp.Sync()
	}
	if closeErr := tmp.Close(); err == nil {
		err = closeErr
	}
	return err
}
func (f *routerFile) saveOriginal() error {
	backup := f.staged + ".old"
	err := os.Link(f.dest, backup)
	if os.IsNotExist(err) {
		return nil
	}
	if err == nil {
		f.backup = backup
		return nil
	}
	// Some overlay filesystems cannot hardlink a file from the lower layer.
	old, err := os.Open(f.dest)
	if err != nil {
		return err
	}
	defer old.Close()
	info, err := old.Stat()
	if err != nil {
		return err
	}
	copyFile := routerFile{dest: f.dest, mode: info.Mode().Perm()}
	err = copyFile.stage(old)
	f.backup = copyFile.staged
	return err
}
func (f *routerFile) cleanup(rollback bool) {
	if f.staged == "" {
		return
	}
	if rollback && f.committed {
		if f.backup != "" {
			if err := os.Rename(f.backup, f.dest); err != nil {
				log.Printf("NoXray update rollback: %v", err)
				return
			}
		} else {
			_ = os.Remove(f.dest)
		}
	}
	if f.backup != "" {
		_ = os.Remove(f.backup)
	}
	_ = os.Remove(f.staged)
}

func (e *Engine) installRelease(ctx context.Context, archive io.Reader, version string) (err error) {
	u := &e.updater
	root := u.ops.root
	assets := "/usr/share/noxray"
	if root == "/" && e.assetsDir != "" {
		assets = e.assetsDir
	}
	file := func(dest string, mode fs.FileMode) *routerFile {
		return &routerFile{dest: filepath.Join(root, dest), mode: mode}
	}
	binary := file(routerBinary, 0755)
	files := map[string]*routerFile{
		"noxray-openwrt":     binary,
		"noxray.init":        file(routerInit, 0755),
		"noxray.fw4.include": file("/usr/share/noxray/fw4-include.sh", 0755),
		"luci/menu.json":     file("/usr/share/luci/menu.d/luci-app-noxray.json", 0644),
		"luci/acl.json":      file("/usr/share/rpcd/acl.d/luci-app-noxray.json", 0644),
		"luci/view.js":       file("/www/luci-static/resources/view/noxray/main.js", 0644),
		"geoip.dat":          file(filepath.Join(assets, "geoip.dat"), 0644),
		"geosite.dat":        file(filepath.Join(assets, "geosite.dat"), 0644),
	}
	defer func() {
		for _, f := range files {
			f.cleanup(err != nil)
		}
	}()
	gz, err := gzip.NewReader(archive)
	if err != nil {
		return errUpdateArchive
	}
	defer gz.Close()
	limited := &io.LimitedReader{R: gz, N: 256 << 20}
	tr := tar.NewReader(limited)
	prefix := u.ops.arch + "/"
	seen := map[string]bool{}
	for {
		if err = ctx.Err(); err != nil {
			return err
		}
		h, readErr := tr.Next()
		if readErr == io.EOF {
			break
		}
		if readErr != nil {
			return errUpdateArchive
		}
		name := strings.TrimSuffix(h.Name, "/")
		if !fs.ValidPath(name) || strings.Contains(name, "\\") || seen[name] || len(seen) >= 128 {
			return errUpdateArchive
		}
		seen[name] = true
		if h.Typeflag == tar.TypeDir && (name == u.ops.arch || strings.HasPrefix(name, prefix)) {
			continue
		}
		if (h.Typeflag != tar.TypeReg && h.Typeflag != tar.TypeRegA) || !strings.HasPrefix(name, prefix) || name != h.Name || h.Size > archiveLimit {
			return errUpdateArchive
		}
		key := strings.TrimPrefix(name, prefix)
		f := files[key]
		if f == nil {
			continue
		}
		if _, err = os.Stat(filepath.Dir(f.dest)); os.IsNotExist(err) && f != binary {
			continue
		} else if err != nil {
			return errUpdateStorage
		}
		if info, statErr := os.Lstat(f.dest); statErr == nil {
			if strings.HasSuffix(key, ".dat") {
				continue
			}
			if !info.Mode().IsRegular() {
				return errUpdateUnavailable
			}
		} else if !os.IsNotExist(statErr) {
			return errUpdateStorage
		}
		if h.Size == 0 {
			return errUpdateArchive
		}
		if err = f.stage(tr); err != nil {
			return errUpdateStorage
		}
	}
	if _, err = io.Copy(io.Discard, limited); err != nil || limited.N == 0 || binary.staged == "" {
		return errUpdateArchive
	}
	if err = u.ops.verify(ctx, binary.staged, version); err != nil {
		return errUpdateBinary
	}
	if err = ctx.Err(); err != nil {
		return err
	}
	u.stage("installing")
	// Keep the running executable intact until all ancillary files have committed.
	luci := false
	for key, f := range files {
		if f == binary || f.staged == "" {
			continue
		}
		if strings.HasSuffix(key, ".dat") {
			// A concurrent geo refresh must win over the bundled copy.
			if err = os.Link(f.staged, f.dest); os.IsExist(err) {
				continue
			} else if err != nil {
				return errUpdateStorage
			}
		} else {
			if err = f.saveOriginal(); err != nil {
				return errUpdateStorage
			}
			if err = os.Rename(f.staged, f.dest); err != nil {
				return errUpdateStorage
			}
		}
		f.committed = true
		luci = luci || strings.HasPrefix(key, "luci/")
	}
	if err = os.Rename(binary.staged, binary.dest); err != nil {
		return errUpdateStorage
	}
	if luci {
		matches, _ := filepath.Glob(filepath.Join(root, "tmp/luci-indexcache*"))
		for _, path := range matches {
			_ = os.Remove(path)
		}
		_ = os.RemoveAll(filepath.Join(root, "tmp/luci-modulecache"))
	}
	return nil
}
