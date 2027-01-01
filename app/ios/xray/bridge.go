// This archive runs inside the packet tunnel extension, in a separate process
// from Flutter. Only the extension owns the socket pair and the Xray instance.
package main

import "C"

import (
	"encoding/json"
	"os"
	"runtime/debug"
	"strconv"
	"sync"

	"github.com/xtls/xray-core/common/log"
	"github.com/xtls/xray-core/common/platform"
	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/infra/conf"
	_ "github.com/xtls/xray-core/main/distro/all"
)

var (
	mu      sync.Mutex
	running *core.Instance
)

type discardLog struct{}

func (discardLog) Handle(log.Message) {}

func init() {
	// Leave room for Swift, packet buffers and the extension's native code.
	debug.SetMemoryLimit(24 << 20)
	// Config parsing can emit warnings before Xray installs its own logger.
	log.RegisterHandler(discardLog{})
}

// NXStart borrows fd for the duration of this call. DarwinTun duplicates
// it synchronously during Start. Swift closes its copy on either outcome.
// Never return config parsing errors to iOS logs as they can include secrets.
//
//export NXStart
func NXStart(config, assets *C.char, fd C.int) C.int {
	if config == nil || assets == nil || !start(C.GoString(config), C.GoString(assets), int(fd)) {
		return 1
	}
	return 0
}

func start(config, assets string, fd int) (ok bool) {
	mu.Lock()
	defer mu.Unlock()
	if running != nil || fd < 0 || assets == "" {
		return false
	}

	// The core's config builders can panic on malformed nested settings.
	// Never propagate a panic across the C boundary or keep a partial tunnel.
	var instance *core.Instance
	defer func() {
		if recover() != nil {
			ok = false
		}
		if !ok && instance != nil {
			_ = instance.Close()
		}
	}()

	// Reject env overrides before Build, which would otherwise apply them to
	// this process, including the descriptor used by the TUN inbound.
	var cfg conf.Config
	if json.Unmarshal([]byte(config), &cfg) != nil || len(cfg.Env) != 0 ||
		len(cfg.InboundConfigs) != 1 || cfg.InboundConfigs[0].Protocol != "tun" ||
		len(cfg.OutboundConfigs) == 0 || cfg.API != nil || cfg.Metrics != nil {
		return false
	}
	cfg.LogConfig = &conf.LogConfig{LogLevel: "none"}

	if os.Setenv(platform.AssetLocation, assets) != nil || os.Setenv(platform.TunFdKey, strconv.Itoa(fd)) != nil {
		return false
	}
	defer os.Unsetenv(platform.TunFdKey)

	built, err := cfg.Build()
	if err != nil {
		return false
	}
	instance, err = core.New(built)
	if err != nil || instance.Start() != nil {
		return false
	}
	running = instance
	return true
}

//export NXStop
func NXStop() {
	mu.Lock()
	defer mu.Unlock()
	if running != nil {
		_ = running.Close()
		running = nil
		debug.FreeOSMemory()
	}
}

func main() {}
