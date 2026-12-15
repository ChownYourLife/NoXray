package main

import (
	"bytes"
	"context"
	"errors"
	"io"
	"mime"
	"net/http"
	"net/url"
	"time"

	"github.com/xtls/xray-core/common"
	"github.com/xtls/xray-core/common/buf"
	dnswire "github.com/xtls/xray-core/common/protocol/dns"
	"github.com/xtls/xray-core/common/serial"
	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/features/outbound"
	"github.com/xtls/xray-core/transport"
)

// Xray's DNS outbound can only hijack A and AAAA. For other types, accept
// its length-prefixed messages in-process and use the same DoH endpoint.
// This avoids sending TXT, HTTPS, PTR, etc. to a guessed port-53 server.
const tagDoH = "noxray-doh"
const dnsMediaType = "application/dns-message"

type dohHandler struct {
	url    string
	client *http.Client
	ctx    context.Context
	cancel context.CancelFunc
}

func dohURL(remote string) string {
	u, err := url.Parse(remote)
	if err != nil || (u.Scheme != "https" && u.Scheme != "https+one") {
		return ""
	}
	u.Scheme = "https"
	return u.String()
}

func installDoH(inst *core.Instance, remote string) error {
	endpoint := dohURL(remote)
	if endpoint == "" {
		return nil
	}
	manager, ok := inst.GetFeature(outbound.ManagerType()).(outbound.Manager)
	if !ok {
		return errors.New("Xray outbound manager unavailable")
	}
	client := coreHTTPClient(inst, tagDNSRemote)
	client.Timeout = 5 * time.Second
	client.CheckRedirect = func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }
	ctx, cancel := context.WithCancel(context.Background())
	h := &dohHandler{url: endpoint, client: client, ctx: ctx, cancel: cancel}
	if err := manager.AddHandler(ctx, h); err != nil {
		cancel()
		return err
	}
	return nil
}

func (*dohHandler) Tag() string                          { return tagDoH }
func (*dohHandler) Start() error                         { return nil }
func (*dohHandler) SenderSettings() *serial.TypedMessage { return nil }
func (*dohHandler) ProxySettings() *serial.TypedMessage  { return nil }
func (h *dohHandler) Close() error {
	h.cancel()
	h.client.CloseIdleConnections()
	return nil
}

func (h *dohHandler) Dispatch(_ context.Context, link *transport.Link) {
	reader := dnswire.NewTCPReader(link.Reader)
	writer := dnswire.TCPWriter{Writer: link.Writer}
	defer common.Close(link.Writer)
	defer reader.Interrupt()
	for {
		query, err := reader.ReadMessage()
		if err != nil {
			return
		}
		answer, err := h.exchange(query.Bytes())
		query.Release()
		if err != nil || writer.WriteMessage(buf.FromBytes(answer)) != nil {
			return
		}
	}
}

func (h *dohHandler) exchange(query []byte) ([]byte, error) {
	if len(query) < 12 || query[2]&0x80 != 0 {
		return nil, errors.New("invalid DNS query")
	}
	// HTTP correlates responses. Use ID zero upstream and restore the
	// original client ID before returning the wire message (RFC 8484).
	body := bytes.Clone(query)
	body[0], body[1] = 0, 0
	req, err := http.NewRequestWithContext(h.ctx, http.MethodPost, h.url, bytes.NewReader(body))
	if err != nil {
		return nil, err
	}
	req.Header.Set("Accept", dnsMediaType)
	req.Header.Set("Content-Type", dnsMediaType)
	resp, err := h.client.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	media, _, _ := mime.ParseMediaType(resp.Header.Get("Content-Type"))
	if resp.StatusCode != http.StatusOK || media != dnsMediaType {
		return nil, errors.New("invalid DoH response")
	}
	answer, err := io.ReadAll(io.LimitReader(resp.Body, buf.Size+1))
	if err != nil {
		return nil, err
	}
	if len(answer) < 12 || len(answer) > buf.Size || answer[2]&0x80 == 0 || answer[0] != 0 || answer[1] != 0 {
		return nil, errors.New("invalid DNS response")
	}
	copy(answer[:2], query[:2])
	return answer, nil
}
