package conf

import (
	"github.com/xtls/xray-core/common/errors"
	"github.com/xtls/xray-core/proxy/tailscale"
	"google.golang.org/protobuf/proto"
)

type TailscaleConfig struct {
	StateDir   string `json:"stateDir"`
	AuthKey    string `json:"authKey"`
	Hostname   string `json:"hostname"`
	ControlURL string `json:"controlUrl"`
	ExitNode   string `json:"exitNode"`
}

func (c *TailscaleConfig) Build() (proto.Message, error) {
	if c.StateDir == "" {
		return nil, errors.New("tailscale: stateDir is not set")
	}
	return &tailscale.Config{
		StateDir:   c.StateDir,
		AuthKey:    c.AuthKey,
		Hostname:   c.Hostname,
		ControlUrl: c.ControlURL,
		ExitNode:   c.ExitNode,
	}, nil
}

func init() {
	outboundConfigLoader.cache["tailscale"] = func() interface{} { return new(TailscaleConfig) }
}
