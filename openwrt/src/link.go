package main

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"
)

type linkParts struct {
	scheme     string
	userinfo   string
	hasUser    bool
	host       string
	portString string
	path       string
	query      map[string]string
	fragment   string
}

func (p linkParts) q(keys ...string) string {
	for _, k := range keys {
		if v, ok := p.query[strings.ToLower(k)]; ok && strings.TrimSpace(v) != "" {
			return strings.TrimSpace(v)
		}
	}
	return ""
}

func splitLink(raw string) (linkParts, error) {
	link := strings.TrimSpace(raw)
	sep := strings.Index(link, "://")
	if sep < 0 {
		return linkParts{}, errors.New("malformed link: missing ://")
	}
	parts := linkParts{
		scheme: strings.ToLower(link[:sep]),
		query:  map[string]string{},
	}
	rest := link[sep+3:]
	if hash := strings.IndexByte(rest, '#'); hash >= 0 {
		parts.fragment = strings.TrimSpace(pctDecode(rest[hash+1:]))
		rest = rest[:hash]
	}
	if q := strings.IndexByte(rest, '?'); q >= 0 {
		parts.query = parseQueryMap(rest[q+1:])
		rest = rest[:q]
	}
	hostPart := rest
	if at := strings.LastIndexByte(rest, '@'); at >= 0 {
		parts.userinfo = rest[:at]
		parts.hasUser = true
		hostPart = rest[at+1:]
	}
	if slash := strings.IndexByte(hostPart, '/'); slash >= 0 {
		parts.path = hostPart[slash:]
		hostPart = hostPart[:slash]
	}
	host, port := splitHostPort(hostPart)
	parts.host = strings.TrimSpace(pctDecode(host))
	parts.portString = port
	return parts, nil
}

func splitHostPort(s string) (string, string) {
	v := strings.TrimSpace(s)
	if strings.HasPrefix(v, "[") {
		if closeIdx := strings.IndexByte(v, ']'); closeIdx > 0 {
			host := v[1:closeIdx]
			after := v[closeIdx+1:]
			if strings.HasPrefix(after, ":") {
				return host, after[1:]
			}
			return host, ""
		}
	}
	if colon := strings.LastIndexByte(v, ':'); colon >= 0 {
		return v[:colon], v[colon+1:]
	}
	return v, ""
}

func parseQueryMap(query string) map[string]string {
	out := map[string]string{}
	for _, pair := range strings.Split(query, "&") {
		if pair == "" {
			continue
		}
		eq := strings.IndexByte(pair, '=')
		rawKey := pair
		rawVal := ""
		if eq >= 0 {
			rawKey = pair[:eq]
			rawVal = pair[eq+1:]
		}
		key := strings.ToLower(strings.TrimSpace(pctDecode(rawKey)))
		if key != "" {
			out[key] = pctDecode(rawVal)
		}
	}
	return out
}

func pctDecode(s string) string {
	// Keep literal '+' intact like Uri.decodeComponent in Dart.
	decoded, err := url.PathUnescape(s)
	if err != nil {
		return s
	}
	return decoded
}

func decodeBase64Any(s string) ([]byte, bool) {
	clean := strings.TrimSpace(strings.ReplaceAll(strings.ReplaceAll(s, "\n", ""), "\r", ""))
	if clean == "" {
		return nil, false
	}
	for _, enc := range []*base64.Encoding{
		base64.RawStdEncoding,
		base64.StdEncoding,
		base64.RawURLEncoding,
		base64.URLEncoding,
	} {
		if b, err := enc.DecodeString(clean); err == nil {
			return b, true
		}
	}
	return nil, false
}

func isTruthy(s string) bool {
	switch strings.ToLower(strings.TrimSpace(s)) {
	case "1", "true", "yes", "on":
		return true
	default:
		return false
	}
}

func normalizePin(s string) string {
	parts := strings.FieldsFunc(s, func(r rune) bool { return r == ',' || r == ';' })
	out := make([]string, 0, len(parts))
	for _, p := range parts {
		p = strings.ToLower(strings.ReplaceAll(strings.ReplaceAll(p, ":", ""), " ", ""))
		if p != "" {
			out = append(out, p)
		}
	}
	return strings.Join(out, ",")
}

func normalizeNetwork(net string) string {
	switch strings.ToLower(strings.TrimSpace(net)) {
	case "", "tcp", "raw":
		return "tcp"
	case "ws", "websocket":
		return "ws"
	case "grpc", "gun":
		return "grpc"
	case "httpupgrade":
		return "httpupgrade"
	case "xhttp", "splithttp":
		return "xhttp"
	case "kcp", "mkcp":
		return "kcp"
	default:
		return strings.ToLower(strings.TrimSpace(net))
	}
}

func leadingInt(s string) (int, bool) {
	i := 0
	for i < len(s) && s[i] >= '0' && s[i] <= '9' {
		i++
	}
	if i == 0 {
		return 0, false
	}
	v, err := strconv.Atoi(s[:i])
	return v, err == nil
}

func fillEndpoint(node *Node, p linkParts) error {
	node.Address = p.host
	if node.Address == "" {
		return errors.New("missing server address")
	}
	port, ok := leadingInt(p.portString)
	if !ok || port < 1 || port > 65535 {
		return fmt.Errorf("invalid port %q", p.portString)
	}
	node.Port = port
	return nil
}

func applyStreamParameters(p linkParts, node *Node, defaultSec string) {
	netType := normalizeNetwork(p.q("type", "net", "network"))
	t := TransportSettings{
		Network:     netType,
		HeaderType:  p.q("headertype", "header"),
		Host:        p.q("host"),
		Path:        p.q("path"),
		ServiceName: p.q("servicename"),
		Authority:   p.q("authority"),
	}
	if t.HeaderType == "" {
		t.HeaderType = "none"
	}
	mode := p.q("mode")
	switch t.Network {
	case "grpc":
		t.GRPCMultiMode = strings.ToLower(mode) == "multi"
		if t.ServiceName == "" && t.Path != "" {
			t.ServiceName = strings.TrimPrefix(t.Path, "/")
			t.Path = ""
		}
	case "xhttp":
		t.XHTTPMode = mode
		t.XHTTPExtra = p.q("extra")
	case "kcp":
		t.KCPSeed = p.q("seed")
		t.KCPMTU, _ = strconv.Atoi(p.q("mtu"))
		t.KCPTTI, _ = strconv.Atoi(p.q("tti"))
	}
	node.Transport = t

	sec := strings.ToLower(p.q("security"))
	if sec == "xtls" {
		sec = "tls"
	}
	if sec == "" {
		sec = defaultSec
	}
	node.TLS = TLSSettings{
		Security:             sec,
		SNI:                  p.q("sni", "peer", "servername"),
		ALPN:                 p.q("alpn"),
		Fingerprint:          p.q("fp", "fingerprint"),
		AllowInsecure:        isTruthy(p.q("allowinsecure", "insecure", "allow_insecure", "skip-cert-verify")),
		PinnedPeerCertSha256: normalizePin(p.q("pcs", "pinnedpeercertsha256", "pinsha256")),
		VerifyPeerCertByName: p.q("vcn", "verifypeercertbyname"),
		ECHConfigList:        p.q("ech"),
		RealityPublicKey:     p.q("pbk", "publickey"),
		RealityShortId:       p.q("sid", "shortid"),
		RealitySpiderX:       p.q("spx", "spiderx"),
		RealityMldsa65Verify: p.q("pqv", "mldsa65verify"),
	}
	node.FinalMaskJSON = p.q("fm", "finalmask")
}

// ParseLink parses one proxy share link into a Node.
func ParseLink(raw string) (Node, error) {
	link := strings.TrimSpace(raw)
	sep := strings.Index(link, "://")
	if sep < 0 {
		return Node{}, errors.New("malformed link: missing ://")
	}
	scheme := strings.ToLower(link[:sep])
	var (
		node Node
		err  error
	)
	switch scheme {
	case "vless":
		node, err = parseVless(link)
	case "vmess":
		node, err = parseVmess(link)
	case "trojan":
		node, err = parseTrojan(link)
	case "ss":
		node, err = parseShadowsocks(link)
	case "socks", "socks5":
		node, err = parseSocks(link)
	case "hysteria2", "hy2":
		node, err = parseHysteria2(link)
	case "wireguard", "wg":
		node, err = parseWireGuard(link)
	default:
		return Node{}, fmt.Errorf("unsupported link type %q", scheme)
	}
	if err != nil {
		return Node{}, err
	}
	if node.ID == "" {
		node.ID = newID()
	}
	return node, nil
}

func parseVless(link string) (Node, error) {
	p, err := splitLink(link)
	if err != nil {
		return Node{}, err
	}
	n := Node{Proto: "vless", UUID: strings.TrimSpace(pctDecode(p.userinfo))}
	if n.UUID == "" {
		return Node{}, errors.New("missing user id")
	}
	if err := fillEndpoint(&n, p); err != nil {
		return Node{}, err
	}
	n.Encryption = p.q("encryption")
	if n.Encryption == "" {
		n.Encryption = "none"
	}
	n.Flow = p.q("flow")
	applyStreamParameters(p, &n, "none")
	n.Name = p.fragment
	return n, nil
}

func parseTrojan(link string) (Node, error) {
	p, err := splitLink(link)
	if err != nil {
		return Node{}, err
	}
	n := Node{Proto: "trojan", Password: pctDecode(p.userinfo)}
	if n.Password == "" {
		return Node{}, errors.New("missing password")
	}
	if err := fillEndpoint(&n, p); err != nil {
		return Node{}, err
	}
	applyStreamParameters(p, &n, "tls")
	n.Name = p.fragment
	return n, nil
}

func parseVmess(rawLink string) (Node, error) {
	link := strings.TrimSpace(rawLink)
	body := link[len("vmess://"):]
	payload := body
	fragment := ""
	if hash := strings.IndexByte(payload, '#'); hash >= 0 {
		fragment = strings.TrimSpace(pctDecode(payload[hash+1:]))
		payload = payload[:hash]
	}
	queryString := ""
	if q := strings.IndexByte(payload, '?'); q >= 0 {
		queryString = payload[q+1:]
		payload = payload[:q]
	}

	if b, ok := decodeBase64Any(pctDecode(payload)); ok {
		decoded := strings.TrimSpace(toLossyUTF8(b))
		if strings.HasPrefix(decoded, "{") {
			var m map[string]any
			if err := json.Unmarshal([]byte(decoded), &m); err == nil {
				n, err := vmessFromJSON(m)
				if err != nil {
					return Node{}, err
				}
				if n.Name == "" {
					n.Name = fragment
				}
				return n, nil
			}
		}
		if at := strings.LastIndexByte(decoded, '@'); at >= 0 {
			creds := decoded[:at]
			host, portStr := splitHostPort(decoded[at+1:])
			port, err := strconv.Atoi(strings.TrimSpace(portStr))
			if host == "" || err != nil || port < 1 || port > 65535 {
				return Node{}, errors.New("invalid VMess endpoint")
			}
			n := Node{Proto: "vmess", Address: host, Port: port, Method: "auto"}
			if colon := strings.IndexByte(creds, ':'); colon >= 0 {
				n.Method = creds[:colon]
				n.UUID = creds[colon+1:]
			} else {
				n.UUID = creds
			}
			q := linkParts{query: parseQueryMap(queryString)}
			n.Name = q.q("remarks", "remark")
			if n.Name == "" {
				n.Name = fragment
			}
			n.Transport.Network = "tcp"
			n.Transport.HeaderType = "none"
			switch strings.ToLower(q.q("obfs")) {
			case "websocket", "ws":
				n.Transport.Network = "ws"
				n.Transport.Host = q.q("obfsparam", "host")
				n.Transport.Path = q.q("path")
			case "grpc":
				n.Transport.Network = "grpc"
				n.Transport.ServiceName = q.q("path", "servicename")
			}
			n.TLS.Security = "none"
			if isTruthy(q.q("tls")) {
				n.TLS.Security = "tls"
				n.TLS.SNI = q.q("peer", "sni")
				n.TLS.AllowInsecure = isTruthy(q.q("allowinsecure", "insecure"))
			}
			return n, nil
		}
	}

	if strings.Contains(body, "@") {
		p, err := splitLink(link)
		if err != nil {
			return Node{}, err
		}
		n := Node{Proto: "vmess", UUID: strings.TrimSpace(pctDecode(p.userinfo))}
		if n.UUID == "" {
			return Node{}, errors.New("missing user id")
		}
		if err := fillEndpoint(&n, p); err != nil {
			return Node{}, err
		}
		n.Method = p.q("encryption")
		if n.Method == "" {
			n.Method = "auto"
		}
		applyStreamParameters(p, &n, "none")
		n.Name = p.fragment
		return n, nil
	}
	return Node{}, errors.New("unrecognized VMess format")
}

func vmessFromJSON(m map[string]any) (Node, error) {
	str := func(k string) string {
		v, ok := m[k]
		if !ok || v == nil {
			return ""
		}
		switch val := v.(type) {
		case string:
			return strings.TrimSpace(val)
		case float64:
			return strconv.FormatInt(int64(val), 10)
		case bool:
			if val {
				return "true"
			}
			return "false"
		default:
			b, _ := json.Marshal(val)
			return string(b)
		}
	}
	port, _ := strconv.Atoi(str("port"))
	n := Node{
		Proto:   "vmess",
		Name:    str("ps"),
		Address: str("add"),
		Port:    port,
		UUID:    str("id"),
		Method:  str("scy"),
	}
	if n.Method == "" {
		n.Method = "auto"
	}
	if n.Address == "" || n.UUID == "" || n.Port < 1 || n.Port > 65535 {
		return Node{}, errors.New("VMess JSON missing address, port or id")
	}
	t := TransportSettings{
		Network:    normalizeNetwork(str("net")),
		HeaderType: "none",
		Host:       str("host"),
		Path:       str("path"),
	}
	typ := str("type")
	switch t.Network {
	case "grpc":
		t.ServiceName = t.Path
		t.Path = ""
		t.GRPCMultiMode = strings.ToLower(typ) == "multi"
		t.Authority = str("authority")
		if t.Authority == "" {
			t.Authority = t.Host
		}
		t.Host = ""
	case "kcp":
		if typ != "" {
			t.HeaderType = typ
		}
		t.KCPSeed = t.Path
		t.Path = ""
	case "tcp":
		if typ != "" {
			t.HeaderType = typ
		}
	case "xhttp":
		if typ != "none" {
			t.XHTTPMode = typ
		}
		t.XHTTPExtra = str("extra")
	}
	n.Transport = t

	sec := strings.ToLower(str("tls"))
	if sec != "tls" && sec != "reality" {
		sec = "none"
	}
	n.TLS = TLSSettings{
		Security:             sec,
		SNI:                  str("sni"),
		ALPN:                 str("alpn"),
		Fingerprint:          str("fp"),
		AllowInsecure:        isTruthy(str("allowInsecure")) || isTruthy(str("insecure")),
		PinnedPeerCertSha256: normalizePin(str("pcs")),
		ECHConfigList:        str("ech"),
		RealityPublicKey:     str("pbk"),
		RealityShortId:       str("sid"),
		RealitySpiderX:       str("spx"),
	}
	return n, nil
}

func parseShadowsocks(link string) (Node, error) {
	main := strings.TrimSpace(link)[len("ss://"):]
	n := Node{Proto: "shadowsocks"}
	if hash := strings.IndexByte(main, '#'); hash >= 0 {
		n.Name = strings.TrimSpace(pctDecode(main[hash+1:]))
		main = main[:hash]
	}
	queryString := ""
	if q := strings.IndexByte(main, '?'); q >= 0 {
		queryString = main[q+1:]
		main = main[:q]
	}
	main = strings.TrimRight(main, "/")
	if plugin := parseQueryMap(queryString)["plugin"]; strings.TrimSpace(plugin) != "" {
		return Node{}, fmt.Errorf("Shadowsocks plugin %q is not supported by Xray", strings.Split(plugin, ";")[0])
	}
	var creds, hostPort string
	if at := strings.LastIndexByte(main, '@'); at >= 0 {
		userinfo := pctDecode(main[:at])
		hostPort = main[at+1:]
		if strings.Contains(userinfo, ":") {
			creds = userinfo
		} else {
			b, ok := decodeBase64Any(userinfo)
			if !ok {
				return Node{}, errors.New("cannot decode Shadowsocks credentials")
			}
			creds = string(b)
		}
	} else {
		b, ok := decodeBase64Any(pctDecode(main))
		if !ok {
			return Node{}, errors.New("cannot decode Shadowsocks link")
		}
		decoded := string(b)
		at2 := strings.LastIndexByte(decoded, '@')
		if at2 < 0 {
			return Node{}, errors.New("cannot decode Shadowsocks link")
		}
		creds = decoded[:at2]
		hostPort = decoded[at2+1:]
	}
	colon := strings.IndexByte(creds, ':')
	if colon < 0 {
		return Node{}, errors.New("Shadowsocks credentials must be method:password")
	}
	n.Method = strings.ToLower(strings.TrimSpace(creds[:colon]))
	n.Password = creds[colon+1:]
	host, portStr := splitHostPort(hostPort)
	n.Address = strings.TrimSpace(pctDecode(host))
	port, err := strconv.Atoi(strings.TrimSpace(portStr))
	if n.Address == "" || err != nil || port < 1 || port > 65535 {
		return Node{}, errors.New("invalid Shadowsocks endpoint")
	}
	n.Port = port
	if n.Method == "" || n.Password == "" {
		return Node{}, errors.New("missing Shadowsocks method or password")
	}
	return n, nil
}

func parseSocks(link string) (Node, error) {
	p, err := splitLink(link)
	if err != nil {
		return Node{}, err
	}
	n := Node{Proto: "socks", Name: p.fragment}
	if err := fillEndpoint(&n, p); err != nil {
		return Node{}, err
	}
	if p.hasUser && p.userinfo != "" {
		creds := pctDecode(p.userinfo)
		if !strings.Contains(creds, ":") {
			if b, ok := decodeBase64Any(creds); ok {
				creds = string(b)
			}
		}
		if colon := strings.IndexByte(creds, ':'); colon >= 0 {
			n.Username = creds[:colon]
			n.Password = creds[colon+1:]
		} else {
			n.Username = creds
		}
	}
	return n, nil
}

func parseHysteria2(link string) (Node, error) {
	p, err := splitLink(link)
	if err != nil {
		return Node{}, err
	}
	n := Node{
		Proto:    "hysteria2",
		Password: pctDecode(p.userinfo),
		Address:  p.host,
		Name:     p.fragment,
	}
	if n.Address == "" {
		return Node{}, errors.New("missing server address")
	}
	portSpec := strings.TrimSpace(p.portString)
	if portSpec == "" {
		n.Port = 443
	} else {
		port, ok := leadingInt(portSpec)
		if !ok || port < 1 || port > 65535 {
			return Node{}, fmt.Errorf("invalid port %q", portSpec)
		}
		n.Port = port
		if strings.ContainsAny(portSpec, ",-") {
			n.Hysteria.HopPorts = portSpec
		}
	}
	if mp := p.q("mport", "ports"); mp != "" {
		n.Hysteria.HopPorts = mp
	}
	n.Hysteria.HopInterval, _ = leadingInt(p.q("hopinterval", "hop-interval", "hop_interval"))
	n.Hysteria.ObfsType = strings.ToLower(p.q("obfs"))
	n.Hysteria.ObfsPassword = p.q("obfs-password", "obfspassword", "obfs_password")
	n.Hysteria.UpMbps, _ = leadingInt(p.q("upmbps", "up"))
	n.Hysteria.DownMbps, _ = leadingInt(p.q("downmbps", "down"))
	n.TLS = TLSSettings{
		Security:             "tls",
		SNI:                  p.q("sni", "peer"),
		ALPN:                 p.q("alpn"),
		AllowInsecure:        isTruthy(p.q("insecure", "allowinsecure")),
		PinnedPeerCertSha256: normalizePin(p.q("pinsha256", "pcs")),
		VerifyPeerCertByName: p.q("vcn"),
		ECHConfigList:        p.q("ech"),
	}
	n.FinalMaskJSON = p.q("fm", "finalmask")
	return n, nil
}

func parseWireGuard(link string) (Node, error) {
	p, err := splitLink(link)
	if err != nil {
		return Node{}, err
	}
	n := Node{Proto: "wireguard", Name: p.fragment}
	if err := fillEndpoint(&n, p); err != nil {
		return Node{}, err
	}
	w := WireGuardSettings{
		SecretKey:    strings.TrimSpace(pctDecode(p.userinfo)),
		PublicKey:    p.q("publickey", "peer_public_key", "pbk"),
		PreSharedKey: p.q("presharedkey", "psk"),
		Addresses:    p.q("address", "addresses", "ip"),
		Reserved:     p.q("reserved"),
	}
	if w.SecretKey == "" {
		w.SecretKey = p.q("privatekey", "secretkey")
	}
	w.MTU, _ = strconv.Atoi(p.q("mtu"))
	if w.MTU <= 0 {
		w.MTU = 1420
	}
	w.KeepAlive, _ = strconv.Atoi(p.q("keepalive"))
	if w.SecretKey == "" || w.PublicKey == "" {
		return Node{}, errors.New("WireGuard link needs a private key and peer public key")
	}
	n.WireGuard = w
	return n, nil
}

func toLossyUTF8(b []byte) string {
	if utf8.Valid(b) {
		return string(b)
	}
	return string(bytes.ToValidUTF8(b, []byte("\uFFFD")))
}

// DecodeSubscription parses base64/plain share links or Xray JSON configs.
func DecodeSubscription(data []byte) (nodes []Node, format string, failures []string, err error) {
	text := strings.TrimSpace(strings.TrimPrefix(toLossyUTF8(data), "\uFEFF"))
	if text == "" {
		return nil, "", nil, errors.New("the subscription is empty")
	}
	if strings.HasPrefix(text, "[") || strings.HasPrefix(text, "{") {
		var parsed any
		if json.Unmarshal([]byte(text), &parsed) == nil {
			nodes = nodesFromCustomJSON(parsed)
			if len(nodes) == 0 {
				return nil, "Xray JSON", nil, errors.New("JSON does not contain any proxy outbound")
			}
			return nodes, "Xray JSON", nil, nil
		}
	}
	if strings.Contains(text, "proxies:") && (strings.Contains(text, "- name:") || strings.Contains(text, "proxy-groups:")) {
		return nil, "Clash YAML", nil, errors.New("Clash/Mihomo YAML is not supported; use the v2ray/base64 URL (?format=v2ray)")
	}
	linksText := text
	if strings.Contains(text, "://") {
		format = "Share links"
	} else {
		b, ok := decodeBase64Any(text)
		if !ok {
			return nil, "", nil, errors.New("unrecognized subscription format")
		}
		decoded := strings.TrimSpace(toLossyUTF8(b))
		if strings.HasPrefix(decoded, "[") || strings.HasPrefix(decoded, "{") {
			var parsed any
			if json.Unmarshal([]byte(decoded), &parsed) == nil {
				nodes = nodesFromCustomJSON(parsed)
				if len(nodes) == 0 {
					return nil, "Xray JSON (base64)", nil, errors.New("JSON does not contain any proxy outbound")
				}
				return nodes, "Xray JSON (base64)", nil, nil
			}
		}
		format = "Base64 share links"
		linksText = decoded
	}

	nodes, failures = ParseManyLinks(linksText)
	if len(nodes) == 0 && len(failures) == 0 {
		return nil, format, failures, errors.New("no share links found")
	}
	return nodes, format, failures, nil
}

func ParseManyLinks(text string) ([]Node, []string) {
	var nodes []Node
	var failures []string
	lines := strings.FieldsFunc(text, func(r rune) bool { return r == '\r' || r == '\n' })
	for _, raw := range lines {
		line := strings.TrimSpace(raw)
		if line == "" || !strings.Contains(line, "://") {
			continue
		}
		candidates := []string{line}
		if strings.Count(line, "://") > 1 {
			candidates = nil
			for _, f := range strings.Fields(line) {
				if strings.Contains(f, "://") {
					candidates = append(candidates, f)
				}
			}
		}
		for _, c := range candidates {
			n, err := ParseLink(c)
			if err != nil {
				preview := c
				if len(preview) > 48 {
					preview = preview[:48] + "..."
				}
				failures = append(failures, fmt.Sprintf("%s — %v", preview, err))
				continue
			}
			nodes = append(nodes, n)
		}
	}
	return nodes, failures
}

var noticePattern = regexp.MustCompile(`(?i)حجم|مصرف|باقی\s*مانده|انقضا|منقضی|@\w*bot\b|channel:|remaining|expire|traffic left|days? left`)

func IsNoticeNode(name string) bool {
	return noticePattern.MatchString(name)
}

func ParseUserInfo(header string) (upload, download, total, expireUnix int64) {
	for _, part := range strings.Split(header, ";") {
		eq := strings.IndexByte(part, '=')
		if eq < 0 {
			continue
		}
		k := strings.ToLower(strings.TrimSpace(part[:eq]))
		vStr := strings.Split(strings.TrimSpace(part[eq+1:]), ".")[0]
		v, err := strconv.ParseInt(vStr, 10, 64)
		if err != nil {
			continue
		}
		switch k {
		case "upload":
			upload = v
		case "download":
			download = v
		case "total":
			total = v
		case "expire":
			if v > 0 {
				if v > 100000000000 {
					v /= 1000
				}
				expireUnix = v
			}
		}
	}
	return
}

func DecodeProfileTitle(header string) string {
	v := strings.TrimSpace(header)
	if v == "" {
		return ""
	}
	if strings.HasPrefix(strings.ToLower(v), "base64:") {
		if b, ok := decodeBase64Any(v[7:]); ok {
			return strings.TrimSpace(toLossyUTF8(b))
		}
	}
	return v
}

func nodeIdentityKey(n Node) string {
	return strings.Join([]string{n.Proto, strings.ToLower(n.Address), strconv.Itoa(n.Port), n.Name, n.UUID, n.Password}, "|")
}

func nodeServerKey(n Node) string {
	return strings.Join([]string{n.Proto, strings.ToLower(n.Address), strconv.Itoa(n.Port), n.UUID, n.Password}, "|")
}

func nodeNameKey(n Node) string { return strings.TrimSpace(n.Name) }

func nodeEndpointKey(n Node) string {
	if n.Address == "" {
		return ""
	}
	return strings.Join([]string{n.Proto, strings.ToLower(n.Address), strconv.Itoa(n.Port)}, "|")
}

// ReconcileNodes preserves existing node IDs and latencies across subscription refreshes,
// so groups, rules and ports keep pointing at their servers.
func ReconcileNodes(oldNodes, incoming []Node, subID string) []Node {
	var old []Node
	for _, n := range oldNodes {
		if n.SubscriptionID == subID {
			old = append(old, n)
		}
	}
	out := append([]Node{}, incoming...)
	used := map[string]bool{}
	matched := make([]bool, len(out))
	// Exact matches claim their IDs first. Panels also rotate credentials and addresses, so a name
	// or endpoint is enough when only one server has it on both sides; a guess could misroute traffic.
	for _, pass := range []struct {
		key    func(Node) string
		unique bool
	}{{nodeIdentityKey, false}, {nodeServerKey, false}, {nodeNameKey, true}, {nodeEndpointKey, true}} {
		byKey := map[string][]Node{}
		for _, n := range old {
			byKey[pass.key(n)] = append(byKey[pass.key(n)], n)
		}
		count := map[string]int{}
		for _, n := range out {
			count[pass.key(n)]++
		}
		for i := range out {
			k := pass.key(out[i])
			if matched[i] || k == "" || pass.unique && (len(byKey[k]) != 1 || count[k] != 1) {
				continue
			}
			for _, m := range byKey[k] {
				if !used[m.ID] {
					out[i].ID, out[i].LatencyMs = m.ID, m.LatencyMs
					used[m.ID], matched[i] = true, true
					break
				}
			}
		}
	}
	for i := range out {
		out[i].SubscriptionID = subID
		if out[i].ID == "" {
			out[i].ID = newID()
		}
	}
	return out
}

// Custom JSON configs & outbounds

var nonProxyProtocols = map[string]bool{
	"freedom": true, "blackhole": true, "dns": true, "loopback": true,
	"direct": true, "block": true, "tunnel": true, "dokodemo-door": true,
}

func nodesFromCustomJSON(v any) []Node {
	var out []Node
	switch val := v.(type) {
	case []any:
		for i, item := range val {
			m, ok := item.(map[string]any)
			if !ok {
				continue
			}
			if _, hasOut := m["outbounds"]; hasOut {
				if n, ok := nodeFromConfigMap(m, fmt.Sprintf("Config %d", i+1)); ok {
					out = append(out, n)
				}
			} else if _, hasProto := m["protocol"]; hasProto {
				if n, ok := nodeFromOutboundMap(m, fmt.Sprintf("Outbound %d", i+1)); ok {
					out = append(out, n)
				}
			}
		}
	case map[string]any:
		if _, hasOut := val["outbounds"]; hasOut {
			if n, ok := nodeFromConfigMap(val, "Custom config"); ok {
				out = append(out, n)
			}
		} else if _, hasProto := val["protocol"]; hasProto {
			if n, ok := nodeFromOutboundMap(val, "Custom outbound"); ok {
				out = append(out, n)
			}
		}
	}
	return out
}

func nodeFromConfigMap(cfg map[string]any, fallback string) (Node, bool) {
	rawList, _ := cfg["outbounds"].([]any)
	var list []map[string]any
	for _, it := range rawList {
		if m, ok := it.(map[string]any); ok {
			list = append(list, m)
		}
	}
	idx := mainOutboundIndex(list)
	if idx < 0 {
		return Node{}, false
	}
	name := ""
	for _, k := range []string{"remarks", "ps", "name"} {
		if s, ok := cfg[k].(string); ok && strings.TrimSpace(s) != "" {
			name = strings.TrimSpace(s)
			break
		}
	}
	if name == "" {
		name = fallback
	}
	addr, port := describeOutbound(list[idx])
	pretty, _ := json.MarshalIndent(cfg, "", "  ")
	return Node{
		ID:         newID(),
		Name:       name,
		Proto:      "custom",
		Address:    addr,
		Port:       port,
		CustomJSON: string(pretty),
	}, true
}

func nodeFromOutboundMap(ob map[string]any, fallback string) (Node, bool) {
	proto, _ := ob["protocol"].(string)
	if nonProxyProtocols[strings.ToLower(proto)] {
		return Node{}, false
	}
	tag, _ := ob["tag"].(string)
	name := tag
	if name == "" || name == "proxy" {
		name = fallback
	}
	addr, port := describeOutbound(ob)
	pretty, _ := json.MarshalIndent(ob, "", "  ")
	return Node{
		ID:         newID(),
		Name:       name,
		Proto:      "custom",
		Address:    addr,
		Port:       port,
		CustomJSON: string(pretty),
	}, true
}

func mainOutboundIndex(list []map[string]any) int {
	isProxy := func(o map[string]any) bool {
		p, _ := o["protocol"].(string)
		return p != "" && !nonProxyProtocols[strings.ToLower(p)]
	}
	for i, o := range list {
		if t, _ := o["tag"].(string); t == "proxy" && isProxy(o) {
			return i
		}
	}
	for i, o := range list {
		if isProxy(o) {
			return i
		}
	}
	return -1
}

func describeOutbound(ob map[string]any) (string, int) {
	settings, _ := ob["settings"].(map[string]any)
	if settings == nil {
		return "", 0
	}
	asInt := func(v any) int {
		switch x := v.(type) {
		case float64:
			return int(x)
		case int:
			return x
		case string:
			p, _ := strconv.Atoi(x)
			return p
		}
		return 0
	}
	for _, key := range []string{"vnext", "servers"} {
		if arr, ok := settings[key].([]any); ok && len(arr) > 0 {
			if first, ok := arr[0].(map[string]any); ok {
				addr, _ := first["address"].(string)
				return addr, asInt(first["port"])
			}
		}
	}
	if addr, ok := settings["address"].(string); ok {
		return addr, asInt(settings["port"])
	}
	if peers, ok := settings["peers"].([]any); ok && len(peers) > 0 {
		if p, ok := peers[0].(map[string]any); ok {
			if ep, ok := p["endpoint"].(string); ok {
				h, portStr := splitHostPort(ep)
				port, _ := strconv.Atoi(portStr)
				return h, port
			}
		}
	}
	return "", 0
}

// FlattenCustomOutbounds extracts the main proxy outbound and its transitive dialerProxy/proxySettings
// dependencies, flattening legacy vnext/servers lists for NoDelay's Xray-core v26.
func FlattenCustomOutbounds(rawJSON, mainTag string) ([]map[string]any, error) {
	var parsed any
	if err := json.Unmarshal([]byte(rawJSON), &parsed); err != nil {
		return nil, fmt.Errorf("invalid custom JSON: %w", err)
	}
	var list []map[string]any
	switch val := parsed.(type) {
	case []any:
		for _, it := range val {
			if m, ok := it.(map[string]any); ok {
				list = append(list, m)
			}
		}
	case map[string]any:
		if arr, ok := val["outbounds"].([]any); ok {
			for _, it := range arr {
				if m, ok := it.(map[string]any); ok {
					list = append(list, m)
				}
			}
		} else if _, ok := val["protocol"]; ok {
			list = append(list, val)
		} else {
			return nil, errors.New("JSON has no outbounds array and is not an outbound")
		}
	default:
		return nil, errors.New("expected JSON object or array")
	}
	mainIdx := mainOutboundIndex(list)
	if mainIdx < 0 {
		return nil, errors.New("custom config has no proxy outbound")
	}

	byTag := map[string]int{}
	for i, o := range list {
		if t, _ := o["tag"].(string); t != "" {
			if _, exists := byTag[t]; !exists {
				byTag[t] = i
			}
		}
	}

	refs := func(o map[string]any) []string {
		var r []string
		if ss, ok := o["streamSettings"].(map[string]any); ok {
			if so, ok := ss["sockopt"].(map[string]any); ok {
				if dp, _ := so["dialerProxy"].(string); dp != "" {
					r = append(r, dp)
				}
			}
		}
		if ps, ok := o["proxySettings"].(map[string]any); ok {
			if tag, _ := ps["tag"].(string); tag != "" {
				r = append(r, tag)
			}
		}
		return r
	}

	queue := []int{mainIdx}
	seen := map[int]bool{}
	var included []int
	for len(queue) > 0 {
		idx := queue[0]
		queue = queue[1:]
		if seen[idx] {
			continue
		}
		seen[idx] = true
		included = append(included, idx)
		for _, ref := range refs(list[idx]) {
			if next, ok := byTag[ref]; ok && !seen[next] {
				queue = append(queue, next)
			}
		}
	}

	tagMap := map[string]string{}
	for _, idx := range included {
		orig, _ := list[idx]["tag"].(string)
		if orig == "" {
			continue
		}
		if idx == mainIdx {
			tagMap[orig] = mainTag
		} else {
			tagMap[orig] = mainTag + "~" + orig
		}
	}

	out := make([]map[string]any, 0, len(included))
	for _, idx := range included {
		ob := deepCopyMap(list[idx])
		if ss, ok := ob["streamSettings"].(map[string]any); ok {
			if so, ok := ss["sockopt"].(map[string]any); ok {
				if dp, _ := so["dialerProxy"].(string); dp != "" {
					if mapped, ok := tagMap[dp]; ok {
						so["dialerProxy"] = mapped
					}
				}
			}
			// Strip allowInsecure if present in custom JSON: NoDelay's core rejects it.
			if ts, ok := ss["tlsSettings"].(map[string]any); ok {
				delete(ts, "allowInsecure")
			}
		}
		if ps, ok := ob["proxySettings"].(map[string]any); ok {
			if tag, _ := ps["tag"].(string); tag != "" {
				if mapped, ok := tagMap[tag]; ok {
					ps["tag"] = mapped
				}
			}
		}
		flattenOutboundSettings(ob)
		orig, _ := ob["tag"].(string)
		if idx == mainIdx {
			ob["tag"] = mainTag
		} else if mapped, ok := tagMap[orig]; ok {
			ob["tag"] = mapped
		} else {
			ob["tag"] = fmt.Sprintf("%s~%d", mainTag, idx)
		}
		out = append(out, ob)
	}
	return out, nil
}

func flattenOutboundSettings(ob map[string]any) {
	proto, _ := ob["protocol"].(string)
	var listKey string
	switch strings.ToLower(proto) {
	case "vless", "vmess":
		listKey = "vnext"
	case "trojan", "shadowsocks", "socks", "http":
		listKey = "servers"
	default:
		return
	}
	settings, ok := ob["settings"].(map[string]any)
	if !ok {
		return
	}
	if _, hasAddr := settings["address"]; hasAddr {
		return
	}
	arr, ok := settings[listKey].([]any)
	if !ok || len(arr) == 0 {
		return
	}
	server, ok := arr[0].(map[string]any)
	if !ok {
		return
	}
	var user map[string]any
	if users, ok := server["users"].([]any); ok && len(users) > 0 {
		user, _ = users[0].(map[string]any)
	}
	delete(settings, listKey)
	for k, v := range server {
		if k != "users" {
			settings[k] = v
		}
	}
	for k, v := range user {
		settings[k] = v
	}
}

func deepCopyMap(m map[string]any) map[string]any {
	b, _ := json.Marshal(m)
	var out map[string]any
	_ = json.Unmarshal(b, &out)
	return out
}

func pctEncode(s string) string {
	return strings.ReplaceAll(url.QueryEscape(s), "+", "%20")
}

// NodeSummary returns a short human-readable capability summary like "XHTTP · REALITY · Vision".
func NodeSummary(n Node) string {
	var parts []string
	switch n.Proto {
	case "vless", "vmess", "trojan":
		netName := map[string]string{
			"tcp":         "TCP",
			"ws":          "WebSocket",
			"grpc":        "gRPC",
			"httpupgrade": "HTTPUpgrade",
			"xhttp":       "XHTTP",
			"kcp":         "mKCP",
		}[normalizeNetwork(n.Transport.Network)]
		if netName == "" {
			netName = strings.ToUpper(n.Transport.Network)
		}
		if netName != "" {
			parts = append(parts, netName)
		}
		switch strings.ToLower(n.TLS.Security) {
		case "reality":
			parts = append(parts, "REALITY")
		case "tls":
			parts = append(parts, "TLS")
		}
		if strings.HasPrefix(n.Flow, "xtls-rprx-vision") {
			parts = append(parts, "Vision")
		}
	case "hysteria2":
		if n.Hysteria.ObfsType != "" {
			parts = append(parts, strings.ToUpper(n.Hysteria.ObfsType[:1])+n.Hysteria.ObfsType[1:])
		}
		if n.Hysteria.HopPorts != "" {
			parts = append(parts, "port hopping")
		}
	case "shadowsocks":
		if n.Method != "" {
			parts = append(parts, n.Method)
		}
	}
	return strings.Join(parts, " · ")
}

// FilterNodes applies optional case-insensitive include and exclude regular expressions to node names.
func FilterNodes(nodes []Node, includePattern, excludePattern string) []Node {
	compile := func(p string) *regexp.Regexp {
		p = strings.TrimSpace(p)
		if p == "" {
			return nil
		}
		re, err := regexp.Compile("(?i)" + p)
		if err != nil {
			return nil
		}
		return re
	}
	inc := compile(includePattern)
	exc := compile(excludePattern)
	if inc == nil && exc == nil {
		return nodes
	}
	out := make([]Node, 0, len(nodes))
	for _, n := range nodes {
		if inc != nil && !inc.MatchString(n.Name) {
			continue
		}
		if exc != nil && exc.MatchString(n.Name) {
			continue
		}
		out = append(out, n)
	}
	return out
}

type AccountAlert struct {
	SubscriptionID   string `json:"subscriptionId"`
	SubscriptionName string `json:"subscriptionName"`
	Key              string `json:"key"`
	Message          string `json:"message"`
	Urgent           bool   `json:"urgent"`
}

// ComputeAccountAlerts flags subscriptions at >=80% quota, <=3 days left, exhausted, or expired.
func ComputeAccountAlerts(subs []Subscription, now time.Time) []AccountAlert {
	alerts := []AccountAlert{}
	for _, sub := range subs {
		if !sub.Enabled {
			continue
		}
		name := strings.TrimSpace(sub.Name)
		if name == "" {
			if u, err := url.Parse(sub.URL); err == nil && u.Host != "" {
				name = u.Host
			} else {
				name = "Subscription"
			}
		}
		var expired, lowDays bool
		var daysLeft int
		if sub.ExpireUnix > 0 {
			exp := time.Unix(sub.ExpireUnix, 0)
			if !exp.After(now) {
				expired = true
			} else {
				rem := exp.Sub(now)
				if rem <= 72*time.Hour {
					lowDays = true
					daysLeft = int((rem.Hours() + 23.999) / 24)
					if daysLeft < 1 {
						daysLeft = 1
					}
					if daysLeft > 3 {
						daysLeft = 3
					}
				}
			}
		}

		used := sub.Upload + sub.Download
		hasQuota := sub.Total > 0 && (sub.Upload > 0 || sub.Download > 0)
		exhausted := hasQuota && used >= sub.Total
		var pct int
		var highUsage bool
		if hasQuota {
			pct = int((used * 100) / sub.Total)
			if pct > 100 {
				pct = 100
			}
			highUsage = !exhausted && float64(used)/float64(sub.Total) >= 0.80
		}

		if !expired && !exhausted && !lowDays && !highUsage {
			continue
		}

		pctBucket := 0
		if exhausted {
			pctBucket = 100
		} else if pct >= 90 {
			pctBucket = 90
		} else if pct >= 80 {
			pctBucket = 80
		}
		expiryTag := "ok"
		if expired {
			expiryTag = "expired"
		} else if lowDays {
			expiryTag = fmt.Sprintf("d%d", daysLeft)
		}
		key := fmt.Sprintf("%s|q%d|%s", sub.ID, pctBucket, expiryTag)

		var msg string
		switch {
		case expired && exhausted:
			msg = fmt.Sprintf("%s has expired and used all its data.", name)
		case expired:
			msg = fmt.Sprintf("%s has expired.", name)
		case exhausted:
			msg = fmt.Sprintf("%s has used all its data.", name)
		case highUsage && lowDays:
			d := fmt.Sprintf("%d days left", daysLeft)
			if daysLeft <= 1 {
				d = "1 day left"
			}
			msg = fmt.Sprintf("%s: %d%% data used · %s.", name, pct, d)
		case highUsage:
			msg = fmt.Sprintf("%s: %d%% of data used.", name, pct)
		default:
			d := fmt.Sprintf("%d days left", daysLeft)
			if daysLeft <= 1 {
				d = "1 day left"
			}
			msg = fmt.Sprintf("%s: %s.", name, d)
		}

		alerts = append(alerts, AccountAlert{
			SubscriptionID:   sub.ID,
			SubscriptionName: name,
			Key:              key,
			Message:          msg,
			Urgent:           expired || exhausted,
		})
	}
	return alerts
}

// ExportLink formats a Node back into a share link matching app/lib/core/share_link.dart.
func ExportLink(n Node) (string, bool) {
	host := n.Address
	if strings.Contains(host, ":") {
		host = "[" + host + "]"
	}
	name := pctEncode(n.Name)

	switch n.Proto {
	case "vless":
		enc := n.Encryption
		if enc == "" {
			enc = "none"
		}
		q := [][2]string{{"encryption", enc}}
		if n.Flow != "" {
			q = append(q, [2]string{"flow", n.Flow})
		}
		q = append(q, streamQueryPairs(n)...)
		return fmt.Sprintf("vless://%s@%s:%d?%s#%s", pctEncode(n.UUID), host, n.Port, encodeQueryPairs(q), name), true
	case "trojan":
		return fmt.Sprintf("trojan://%s@%s:%d?%s#%s", pctEncode(n.Password), host, n.Port, encodeQueryPairs(streamQueryPairs(n)), name), true
	case "vmess":
		b, _ := json.Marshal(vmessExportJSON(n))
		return "vmess://" + base64.StdEncoding.EncodeToString(b), true
	case "shadowsocks":
		cred := base64.RawURLEncoding.EncodeToString([]byte(n.Method + ":" + n.Password))
		return fmt.Sprintf("ss://%s@%s:%d#%s", cred, host, n.Port, name), true
	case "socks":
		if n.Username == "" {
			return fmt.Sprintf("socks://%s:%d#%s", host, n.Port, name), true
		}
		cred := base64.RawURLEncoding.EncodeToString([]byte(n.Username + ":" + n.Password))
		return fmt.Sprintf("socks://%s@%s:%d#%s", cred, host, n.Port, name), true
	case "hysteria2":
		var q [][2]string
		if n.TLS.SNI != "" {
			q = append(q, [2]string{"sni", n.TLS.SNI})
		}
		if n.TLS.ALPN != "" {
			q = append(q, [2]string{"alpn", n.TLS.ALPN})
		}
		if n.Hysteria.ObfsType != "" {
			q = append(q, [2]string{"obfs", n.Hysteria.ObfsType}, [2]string{"obfs-password", n.Hysteria.ObfsPassword})
		}
		if n.TLS.PinnedPeerCertSha256 != "" {
			q = append(q, [2]string{"pinSHA256", n.TLS.PinnedPeerCertSha256})
		}
		if n.TLS.AllowInsecure {
			q = append(q, [2]string{"insecure", "1"})
		}
		if n.TLS.VerifyPeerCertByName != "" {
			q = append(q, [2]string{"vcn", n.TLS.VerifyPeerCertByName})
		}
		if n.Hysteria.HopPorts != "" {
			q = append(q, [2]string{"mport", n.Hysteria.HopPorts})
		}
		if n.Hysteria.HopInterval > 0 {
			q = append(q, [2]string{"hopinterval", strconv.Itoa(n.Hysteria.HopInterval)})
		}
		if n.Hysteria.UpMbps > 0 {
			q = append(q, [2]string{"upmbps", strconv.Itoa(n.Hysteria.UpMbps)})
		}
		if n.Hysteria.DownMbps > 0 {
			q = append(q, [2]string{"downmbps", strconv.Itoa(n.Hysteria.DownMbps)})
		}
		if n.TLS.ECHConfigList != "" {
			q = append(q, [2]string{"ech", n.TLS.ECHConfigList})
		}
		if n.FinalMaskJSON != "" {
			q = append(q, [2]string{"fm", n.FinalMaskJSON})
		}
		qs := ""
		if len(q) > 0 {
			qs = "?" + encodeQueryPairs(q)
		}
		return fmt.Sprintf("hysteria2://%s@%s:%d/%s#%s", pctEncode(n.Password), host, n.Port, qs, name), true
	case "wireguard":
		w := n.WireGuard
		q := [][2]string{{"publickey", w.PublicKey}}
		if w.Addresses != "" {
			q = append(q, [2]string{"address", strings.ReplaceAll(w.Addresses, " ", "")})
		}
		if w.Reserved != "" {
			q = append(q, [2]string{"reserved", strings.ReplaceAll(w.Reserved, " ", "")})
		}
		if w.PreSharedKey != "" {
			q = append(q, [2]string{"presharedkey", w.PreSharedKey})
		}
		mtu := w.MTU
		if mtu <= 0 {
			mtu = 1420
		}
		q = append(q, [2]string{"mtu", strconv.Itoa(mtu)})
		if w.KeepAlive > 0 {
			q = append(q, [2]string{"keepalive", strconv.Itoa(w.KeepAlive)})
		}
		return fmt.Sprintf("wireguard://%s@%s:%d?%s#%s", pctEncode(w.SecretKey), host, n.Port, encodeQueryPairs(q), name), true
	default:
		return "", false
	}
}

func encodeQueryPairs(pairs [][2]string) string {
	parts := make([]string, len(pairs))
	for i, p := range pairs {
		parts[i] = p[0] + "=" + pctEncode(p[1])
	}
	return strings.Join(parts, "&")
}

func streamQueryPairs(n Node) [][2]string {
	t := n.Transport
	s := n.TLS
	sec := s.Security
	if sec == "" {
		sec = "none"
	}
	q := [][2]string{{"security", sec}}
	if sec == "tls" || sec == "reality" {
		if s.SNI != "" {
			q = append(q, [2]string{"sni", s.SNI})
		}
		fp := s.Fingerprint
		if fp == "" {
			fp = "chrome"
		}
		q = append(q, [2]string{"fp", fp})
		if s.ALPN != "" {
			q = append(q, [2]string{"alpn", s.ALPN})
		}
	}
	if sec == "tls" {
		if s.ECHConfigList != "" {
			q = append(q, [2]string{"ech", s.ECHConfigList})
		}
		if s.PinnedPeerCertSha256 != "" {
			q = append(q, [2]string{"pcs", s.PinnedPeerCertSha256})
		}
		if s.VerifyPeerCertByName != "" {
			q = append(q, [2]string{"vcn", s.VerifyPeerCertByName})
		}
		if s.AllowInsecure {
			q = append(q, [2]string{"allowInsecure", "1"})
		}
	}
	if sec == "reality" {
		q = append(q, [2]string{"pbk", s.RealityPublicKey})
		if s.RealityShortId != "" {
			q = append(q, [2]string{"sid", s.RealityShortId})
		}
		if s.RealitySpiderX != "" {
			q = append(q, [2]string{"spx", s.RealitySpiderX})
		}
		if s.RealityMldsa65Verify != "" {
			q = append(q, [2]string{"pqv", s.RealityMldsa65Verify})
		}
	}
	netName := normalizeNetwork(t.Network)
	q = append(q, [2]string{"type", netName})
	switch netName {
	case "tcp":
		if t.HeaderType == "http" {
			q = append(q, [2]string{"headerType", "http"})
			if t.Host != "" {
				q = append(q, [2]string{"host", t.Host})
			}
			if t.Path != "" {
				q = append(q, [2]string{"path", t.Path})
			}
		}
	case "ws", "httpupgrade":
		if t.Host != "" {
			q = append(q, [2]string{"host", t.Host})
		}
		p := t.Path
		if p == "" {
			p = "/"
		}
		q = append(q, [2]string{"path", p})
	case "xhttp":
		if t.Host != "" {
			q = append(q, [2]string{"host", t.Host})
		}
		p := t.Path
		if p == "" {
			p = "/"
		}
		q = append(q, [2]string{"path", p})
		if t.XHTTPMode != "" {
			q = append(q, [2]string{"mode", t.XHTTPMode})
		}
		if t.XHTTPExtra != "" {
			q = append(q, [2]string{"extra", t.XHTTPExtra})
		}
	case "grpc":
		q = append(q, [2]string{"serviceName", t.ServiceName})
		mode := "gun"
		if t.GRPCMultiMode {
			mode = "multi"
		}
		q = append(q, [2]string{"mode", mode})
		if t.Authority != "" {
			q = append(q, [2]string{"authority", t.Authority})
		}
	case "kcp":
		if t.HeaderType != "" && t.HeaderType != "none" {
			q = append(q, [2]string{"headerType", t.HeaderType})
		}
		if t.KCPSeed != "" {
			q = append(q, [2]string{"seed", t.KCPSeed})
		}
		if t.KCPMTU > 0 {
			q = append(q, [2]string{"mtu", strconv.Itoa(t.KCPMTU)})
		}
		if t.KCPTTI > 0 {
			q = append(q, [2]string{"tti", strconv.Itoa(t.KCPTTI)})
		}
	}
	if n.FinalMaskJSON != "" {
		q = append(q, [2]string{"fm", n.FinalMaskJSON})
	}
	return q
}

func vmessExportJSON(n Node) map[string]any {
	t := n.Transport
	netName := normalizeNetwork(t.Network)
	scy := n.Method
	if scy == "" {
		scy = "auto"
	}
	o := map[string]any{
		"v":    "2",
		"ps":   n.Name,
		"add":  n.Address,
		"port": strconv.Itoa(n.Port),
		"id":   n.UUID,
		"aid":  "0",
		"scy":  scy,
		"net":  netName,
	}
	switch netName {
	case "grpc":
		if t.GRPCMultiMode {
			o["type"] = "multi"
		} else {
			o["type"] = "gun"
		}
		o["path"] = t.ServiceName
		o["host"] = t.Authority
	case "kcp":
		ht := t.HeaderType
		if ht == "" {
			ht = "none"
		}
		o["type"] = ht
		o["path"] = t.KCPSeed
		o["host"] = ""
	case "xhttp":
		xm := t.XHTTPMode
		if xm == "" {
			xm = "auto"
		}
		o["type"] = xm
		o["host"] = t.Host
		o["path"] = t.Path
		if t.XHTTPExtra != "" {
			o["extra"] = t.XHTTPExtra
		}
	default:
		ht := t.HeaderType
		if ht == "" {
			ht = "none"
		}
		o["type"] = ht
		o["host"] = t.Host
		o["path"] = t.Path
	}
	tlsVal := n.TLS.Security
	if tlsVal == "none" {
		tlsVal = ""
	}
	o["tls"] = tlsVal
	o["sni"] = n.TLS.SNI
	o["alpn"] = n.TLS.ALPN
	o["fp"] = n.TLS.Fingerprint
	if n.TLS.PinnedPeerCertSha256 != "" {
		o["pcs"] = n.TLS.PinnedPeerCertSha256
	}
	if n.TLS.AllowInsecure {
		o["allowInsecure"] = "1"
	}
	if n.TLS.ECHConfigList != "" {
		o["ech"] = n.TLS.ECHConfigList
	}
	if n.TLS.Security == "reality" {
		o["pbk"] = n.TLS.RealityPublicKey
		o["sid"] = n.TLS.RealityShortId
		o["spx"] = n.TLS.RealitySpiderX
	}
	return o
}
