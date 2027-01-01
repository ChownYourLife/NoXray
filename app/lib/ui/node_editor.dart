// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../core/config_builder.dart';
import '../core/models.dart';
import '../core/share_link.dart';
import '../core/util.dart';
import '../l10n/l10n.dart';
import 'theme.dart';
import 'widgets.dart';

/// Opens the editor for [node] (a working copy; nothing changes until Save).
Future<void> showNodeEditor(BuildContext context, Node node) => showNxDialog<void>(
      context: context,
      builder: (context) => isCompact(context)
          ? Dialog.fullscreen(backgroundColor: NX.background, child: NodeEditor(node: node))
          : NxGlassDialog(
              insetPadding: const EdgeInsets.all(24),
              maxWidth: 680,
              maxHeight: 760,
              child: NodeEditor(node: node),
            ),
    );

class NodeEditor extends StatefulWidget {
  const NodeEditor({super.key, required this.node});
  final Node node;

  @override
  State<NodeEditor> createState() => _NodeEditorState();
}

class _NodeEditorState extends State<NodeEditor> {
  late Node node = widget.node;
  int _generation = 0; // bumps after "fill from link" so every field reloads
  String? _error;
  bool _fetchingPin = false;
  final TextEditingController _link = TextEditingController();

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  bool get _isNew => AppScope.read(context).store.node(node.id) == null;
  bool get _streamed =>
      node.proto == ProxyProtocol.vless || node.proto == ProxyProtocol.vmess || node.proto == ProxyProtocol.trojan;

  void _fillFromLink(String link) {
    try {
      final parsed = ProxyLink.parse(link);
      parsed
        ..id = node.id
        ..subscriptionID = node.subscriptionID
        ..createdAt = node.createdAt;
      setState(() {
        node = parsed;
        _generation++;
        _error = null;
      });
    } on Object catch (e) {
      setState(() => _error = '$e');
    }
  }

  void _save() {
    if (!const {ProxyProtocol.custom, ProxyProtocol.tailscale}.contains(node.proto) && node.address.trim().isEmpty) {
      setState(() => _error = tr('The server address is empty.'));
      return;
    }
    try {
      XrayConfigBuilder(AppStore()..nodes = [node])
          .buildMain(Target.node(node.id), packetTunnel: AppScope.read(context).usesPacketTunnel);
    } on NxError catch (e) {
      setState(() => _error = tr(e.message));
      return;
    }
    AppScope.read(context).saveNode(node);
    Navigator.pop(context);
  }

  Future<void> _fetchPin() async {
    setState(() => _fetchingPin = true);
    try {
      final pin = await AppScope.read(context).fetchCertificatePin(node);
      if (!mounted) return;
      setState(() {
        node.tls.pinnedPeerCertSha256 = pin;
        _generation++;
      });
    } on Object catch (e) {
      if (mounted) setState(() => _error = tr("Couldn't read the certificate: {0}", [e]));
    } finally {
      if (mounted) setState(() => _fetchingPin = false);
    }
  }

  // Field helpers (keys include the generation so "fill from link" reloads them).

  Widget _text(String label, String value, ValueChanged<String> onChanged,
      {String? hint, int maxLines = 1, bool mono = false, bool numeric = false, bool ltr = true}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextFormField(
        key: ValueKey('$label#$_generation'),
        initialValue: value,
        onChanged: onChanged,
        minLines: 1,
        maxLines: maxLines,
        keyboardType: numeric ? TextInputType.number : (maxLines > 1 ? TextInputType.multiline : null),
        // Config values (addresses, keys, paths) read left to right even in Persian.
        textDirection: ltr ? TextDirection.ltr : null,
        style: mono ? NX.mono.copyWith(fontSize: 12.5) : const TextStyle(fontSize: 13.5),
        decoration: InputDecoration(labelText: label, hintText: hint, hintTextDirection: ltr ? TextDirection.ltr : null),
      ),
    );
  }

  Widget _int(String label, int value, ValueChanged<int> onChanged, {String? hint}) =>
      _text(label, value == 0 ? '' : '$value', (v) => onChanged(int.tryParse(v.trim()) ?? 0), hint: hint, numeric: true);

  Widget _choice<T>(String label, T value, List<(T, String)> items, ValueChanged<T> onChanged) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(children: [
          SizedBox(width: 130, child: Text(label, style: const TextStyle(fontSize: 13, color: NX.secondaryText))),
          Expanded(child: NxDropdown<T>(value: value, items: items, onChanged: (v) => setState(() => onChanged(v)))),
        ]),
      );

  Widget _switch(String label, bool value, ValueChanged<bool> onChanged) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(children: [
          Expanded(child: Text(label, style: const TextStyle(fontSize: 13, color: NX.secondaryText))),
          nxSwitch(value: value, onChanged: (v) => setState(() => onChanged(v))),
        ]),
      );

  Widget _section(String title) => Padding(
        padding: const EdgeInsets.only(top: 14, bottom: 10),
        child: SectionLabel(title),
      );

  List<(String, String)> _plain(List<String> values) => [for (final v in values) (v, v.isEmpty ? tr('None') : v)];

  List<Widget> _credentials() {
    switch (node.proto) {
      case ProxyProtocol.vless:
        return [
          _text(tr('User ID (UUID)'), node.uuid, (v) => node.uuid = v.trim(), mono: true),
          _choice(tr('Flow'), node.flow, _plain(['', 'xtls-rprx-vision', 'xtls-rprx-vision-udp443']), (v) => node.flow = v),
          _text(tr('Encryption'), node.encryption, (v) => node.encryption = v.trim(), hint: 'none'),
        ];
      case ProxyProtocol.vmess:
        return [
          _text(tr('User ID (UUID)'), node.uuid, (v) => node.uuid = v.trim(), mono: true),
          _choice(tr('Security'), node.method.isEmpty ? 'auto' : node.method,
              _plain(['auto', 'aes-128-gcm', 'chacha20-poly1305', 'none', 'zero']), (v) => node.method = v),
        ];
      case ProxyProtocol.trojan:
        return [_text(tr('Password'), node.password, (v) => node.password = v)];
      case ProxyProtocol.shadowsocks:
        const ciphers = [
          'aes-128-gcm', 'aes-256-gcm', 'chacha20-ietf-poly1305', 'xchacha20-ietf-poly1305', //
          '2022-blake3-aes-128-gcm', '2022-blake3-aes-256-gcm', '2022-blake3-chacha20-poly1305',
        ];
        return [
          _choice(tr('Method'), node.method, _plain([...{...ciphers, if (node.method.isNotEmpty) node.method}]),
              (v) => node.method = v),
          _text(tr('Password'), node.password, (v) => node.password = v),
        ];
      case ProxyProtocol.socks || ProxyProtocol.http:
        return [
          _text(tr('User name (optional)'), node.username, (v) => node.username = v),
          _text(tr('Password (optional)'), node.password, (v) => node.password = v),
          _switch('TLS', node.tls.security == 'tls', (v) => node.tls.security = v ? 'tls' : 'none'),
        ];
      case ProxyProtocol.hysteria2:
        final h = node.hysteria;
        return [
          _text(tr('Password (auth)'), node.password, (v) => node.password = v),
          _text('SNI', node.tls.sni, (v) => node.tls.sni = v.trim()),
          _text('ALPN', node.tls.alpn, (v) => node.tls.alpn = v.trim(), hint: 'h3'),
          _choice(tr('Obfuscation'), h.obfsType, [('', tr('None')), ('salamander', 'salamander')], (v) => h.obfsType = v),
          if (h.obfsType == 'salamander') _text(tr('Obfuscation password'), h.obfsPassword, (v) => h.obfsPassword = v),
          _text(tr('Port hopping'), h.hopPorts, (v) => h.hopPorts = v.trim(), hint: '20000-50000'),
          _int(tr('Hop interval (s)'), h.hopInterval, (v) => h.hopInterval = v, hint: '30'),
          _int(tr('Upload Mbps (0 = BBR)'), h.upMbps, (v) => h.upMbps = v),
          _int(tr('Download Mbps (0 = BBR)'), h.downMbps, (v) => h.downMbps = v),
        ];
      case ProxyProtocol.wireguard:
        final w = node.wireguard;
        return [
          _text(tr('Private key'), w.secretKey, (v) => w.secretKey = v.trim(), mono: true),
          _text(tr('Peer public key'), w.publicKey, (v) => w.publicKey = v.trim(), mono: true),
          _text(tr('Pre-shared key (optional)'), w.preSharedKey, (v) => w.preSharedKey = v.trim(), mono: true),
          _text(tr('Addresses'), w.addresses, (v) => w.addresses = v, hint: '172.16.0.2/32, fd01::2/128'),
          _text(tr('Reserved'), w.reserved, (v) => w.reserved = v, hint: '12,34,56'),
          _int('MTU', w.mtu, (v) => w.mtu = v, hint: '1420'),
          _int(tr('Keep-alive (s)'), w.keepAlive, (v) => w.keepAlive = v),
        ];
      case ProxyProtocol.tailscale:
        return [
          _text(tr('Exit node (optional)'), node.address, (v) => node.address = v.trim(), hint: 'home-server'),
          _text(tr('Auth key (optional)'), node.password, (v) => node.password = v.trim(), hint: 'tskey-auth-…', mono: true),
          _text(tr('Control server (optional)'), node.controlURL, (v) => node.controlURL = v.trim(),
              hint: 'https://headscale.example.com'),
          Text(
            AppScope.read(context).supportsTailscale
                ? tr('Your browser opens to sign in after you save, unless you enter an auth key. As the selected server, internet traffic leaves through the exit node (the first one online if you leave it empty). Your Tailscale devices stay reachable with any server.')
                : tr('Tailscale is unavailable on iOS.'),
            style: const TextStyle(fontSize: 12.5, color: NX.secondaryText),
          ),
        ];
      case ProxyProtocol.custom:
        return [
          _text(tr('Xray JSON (outbound, outbounds or a full config)'), node.customJSON, (v) => node.customJSON = v,
              maxLines: 18, mono: true),
        ];
    }
  }

  List<Widget> _transport() {
    final t = node.transport;
    final network = TransportSettings.normalize(t.network);
    return [
      _section(tr('Transport')),
      _choice(tr('Network'), network,
          const [('tcp', 'RAW (tcp)'), ('ws', 'WebSocket'), ('grpc', 'gRPC'), ('httpupgrade', 'HTTPUpgrade'), ('xhttp', 'XHTTP'), ('kcp', 'mKCP')],
          (v) => t.network = v),
      if (network == 'tcp')
        _choice(tr('Header'), t.headerType, [('none', tr('None')), ('http', 'HTTP')], (v) => t.headerType = v),
      if (network == 'kcp')
        _choice(tr('Header'), t.headerType, _plain(['none', 'srtp', 'utp', 'wechat-video', 'dtls', 'wireguard', 'dns']),
            (v) => t.headerType = v),
      if (const ['ws', 'httpupgrade', 'xhttp'].contains(network) || (network == 'tcp' && t.headerType == 'http')) ...[
        _text(tr('Host'), t.host, (v) => t.host = v.trim()),
        _text(tr('Path'), t.path, (v) => t.path = v.trim(), hint: '/'),
      ],
      if (network == 'grpc') ...[
        _text(tr('Service name'), t.serviceName, (v) => t.serviceName = v.trim()),
        _text(tr('Authority (optional)'), t.authority, (v) => t.authority = v.trim()),
        _switch(tr('Multi mode'), t.grpcMultiMode, (v) => t.grpcMultiMode = v),
      ],
      if (network == 'xhttp') ...[
        _choice(tr('Mode'), t.xhttpMode, [('', tr('Auto')), ('packet-up', 'packet-up'), ('stream-up', 'stream-up'), ('stream-one', 'stream-one')],
            (v) => t.xhttpMode = v),
        _text(tr('Extra (JSON)'), t.xhttpExtra, (v) => t.xhttpExtra = v, maxLines: 6, mono: true),
      ],
      if (network == 'kcp') ...[
        _text('Seed', t.kcpSeed, (v) => t.kcpSeed = v),
        _int('MTU', t.kcpMTU, (v) => t.kcpMTU = v),
        _int('TTI', t.kcpTTI, (v) => t.kcpTTI = v),
      ],
    ];
  }

  List<Widget> _security() {
    final s = node.tls;
    final fingerprints = _plain(['chrome', 'firefox', 'safari', 'ios', 'android', 'edge', '360', 'qq', 'random', 'randomized']);
    return [
      _section(tr('Security')),
      _choice(tr('Security'), s.security, [('none', tr('None')), ('tls', 'TLS'), ('reality', 'REALITY')], (v) => s.security = v),
      if (s.security == 'tls' || s.security == 'reality') ...[
        _text(tr('SNI (server name)'), s.sni, (v) => s.sni = v.trim()),
        _choice(tr('Fingerprint'), s.fingerprint.isEmpty ? 'chrome' : s.fingerprint, fingerprints, (v) => s.fingerprint = v),
      ],
      if (s.security == 'tls') ...[
        _text('ALPN', s.alpn, (v) => s.alpn = v.trim(), hint: 'h2,http/1.1'),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: _text(tr('Pinned certificate SHA-256'), s.pinnedPeerCertSha256, (v) => s.pinnedPeerCertSha256 = v.trim(),
                mono: true),
          ),
          const SizedBox(width: 8),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: OutlinedButton(
              onPressed: _fetchingPin ? null : _fetchPin,
              child: Text(_fetchingPin ? tr('Reading…') : tr('Get')),
            ),
          ),
        ]),
        _text(tr('Verify certificate by name'), s.verifyPeerCertByName, (v) => s.verifyPeerCertByName = v.trim()),
        _text(tr('ECH config'), s.echConfigList, (v) => s.echConfigList = v.trim(), mono: true),
        _switch(tr('Link asked to skip certificate checks (pin the certificate above instead)'), s.allowInsecure,
            (v) => s.allowInsecure = v),
      ],
      if (s.security == 'reality') ...[
        _text(tr('Public key (pbk)'), s.realityPublicKey, (v) => s.realityPublicKey = v.trim(), mono: true),
        _text(tr('Short ID (sid)'), s.realityShortId, (v) => s.realityShortId = v.trim(), mono: true),
        _text('SpiderX (spx)', s.realitySpiderX, (v) => s.realitySpiderX = v),
        _text(tr('ML-DSA-65 verify (pqv)'), s.realityMldsa65Verify, (v) => s.realityMldsa65Verify = v.trim(), mono: true),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(20, 18, 12, 8),
        child: Row(children: [
          Expanded(child: Text(_isNew ? tr('Add server') : tr('Edit server'), style: NX.display(20))),
          IconButton(tooltip: tr('Close'), onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
        ]),
      ),
      Expanded(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
          children: [
            Row(children: [
              Expanded(
                child: TextField(
                  controller: _link,
                  textDirection: TextDirection.ltr,
                  style: NX.mono.copyWith(fontSize: 12.5),
                  decoration: InputDecoration(
                    hintText: tr('Paste a vless://, vmess://, trojan://, ss://, hy2:// … link'),
                    hintTextDirection: TextDirection.ltr,
                  ),
                  onSubmitted: _fillFromLink,
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(onPressed: () => _fillFromLink(_link.text), child: Text(tr('Fill'))),
            ]),
            _section(tr('Server')),
            _text(tr('Name'), node.name, (v) => node.name = v, ltr: false),
            _choice(
                tr('Protocol'),
                node.proto,
                [
                  for (final p in ProxyProtocol.values)
                    if (p != ProxyProtocol.tailscale || p == node.proto || AppScope.read(context).supportsTailscale)
                      (p, p == ProxyProtocol.custom ? tr('Custom') : p.displayName),
                ],
                (v) => node.proto = v),
            if (!const {ProxyProtocol.custom, ProxyProtocol.tailscale}.contains(node.proto))
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(flex: 3, child: _text(tr('Address'), node.address, (v) => node.address = v.trim())),
                const SizedBox(width: 10),
                Expanded(child: _int(tr('Port'), node.port, (v) => node.port = v)),
              ]),
            ..._credentials(),
            if (_streamed) ..._transport(),
            if (_streamed) ..._security(),
            if (!const {ProxyProtocol.custom, ProxyProtocol.wireguard, ProxyProtocol.tailscale}.contains(node.proto)) ...[
              _section(tr('Advanced')),
              _text('FinalMask (fm) JSON', node.finalmaskJSON, (v) => node.finalmaskJSON = v, maxLines: 6, mono: true),
            ],
          ],
        ),
      ),
      if (_error != null)
        Container(
          width: double.infinity,
          margin: const EdgeInsets.symmetric(horizontal: 20),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: NX.redTint, borderRadius: BorderRadius.circular(8)),
          child: Text(_error!, style: const TextStyle(fontSize: 12.5, color: NX.redTintText)),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
        child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
          const SizedBox(width: 8),
          FilledButton(onPressed: _save, child: Text(_isNew ? tr('Add') : tr('Save'))),
        ]),
      ),
    ]);
  }
}
