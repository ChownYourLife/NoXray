//go:build ignore

// Run by build_core.sh for the iOS device archive and the macOS bridge tests.
// Apply the change to a private copy so even a local XRAY_SRC stays untouched.
package main

import (
	"encoding/json"
	"log"
	"os"
	"path/filepath"
	"strings"
)

func main() {
	source := filepath.Join(os.Args[1], "proxy/tun/tun_darwin.go")
	target := filepath.Join(os.Args[2], "tun_darwin.go")
	data, err := os.ReadFile(source)
	if err != nil {
		log.Fatal(err)
	}

	const before = `	_, err := t.tunFile.Write(b.Bytes())
	return err
}`
	const after = `	_, err := t.tunFile.Write(b.Bytes())
	// Darwin reports a full socket-pair receive queue as ENOBUFS.
	// Drop this packet so a burst does not tear down the UDP flow.
	if !t.ownsFd && errors.Is(err, unix.ENOBUFS) {
		return nil
	}
	return err
}`
	if strings.Count(string(data), before) != 1 {
		log.Fatalf("review the iOS backpressure patch: WritePacket changed in %s", source)
	}
	if err := os.WriteFile(target, []byte(strings.Replace(string(data), before, after, 1)), 0644); err != nil {
		log.Fatal(err)
	}
	if err := json.NewEncoder(os.Stdout).Encode(map[string]map[string]string{"Replace": {source: target}}); err != nil {
		log.Fatal(err)
	}
}
