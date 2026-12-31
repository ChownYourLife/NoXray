import 'dart:io';

import 'package:file_selector/file_selector.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:window_manager/window_manager.dart';

import '../core/models.dart';
import '../core/util.dart' show NxError;
import '../l10n/l10n.dart';
import '../platform/mobile_qr.dart';
import '../platform/system.dart';
import 'node_editor.dart';
import 'theme.dart';
import 'widgets.dart';

enum _Import { clipboard, file, url, qr, photo, tailscale }

/// The Import button's menu: clipboard, a file, a web address, a QR code (the screen on
/// desktop, the camera on phones), or a Tailscale sign-in. [anchor] is the button, in global coordinates.
Future<void> showImportMenu(BuildContext context, Rect anchor) async {
  final state = AppScope.read(context);
  final picked = await showNxMenu<_Import>(context: context, anchor: anchor, items: [
    NxMenuAction(value: _Import.clipboard, icon: Icons.content_paste_rounded, label: tr('Paste from clipboard')),
    NxMenuAction(value: _Import.file, icon: Icons.file_open_outlined, label: tr('From a file…')),
    NxMenuAction(value: _Import.url, icon: Icons.link_rounded, label: tr('From a web address…')),
    if (isMobile)
      NxMenuAction(value: _Import.photo, icon: Icons.photo_library_outlined, label: tr('Choose QR code from photos')),
    NxMenuAction(
        value: _Import.qr,
        icon: Icons.qr_code_scanner_rounded,
        label: isDesktop ? tr('Scan a QR code on the screen') : tr('Scan a QR code')),
    NxMenuAction(value: _Import.tailscale, icon: Icons.devices_rounded, label: tr('Sign in to Tailscale…')),
  ]);
  if (picked == null || !context.mounted) return;
  switch (picked) {
    case _Import.tailscale:
      await showNodeEditor(context, Node()..proto = ProxyProtocol.tailscale);
    case _Import.clipboard:
      await state.importFromClipboard();
    case _Import.file:
      final file = await openFile(acceptedTypeGroups: [
        XTypeGroup(
          label: tr('Share links, configs and QR pictures'),
          extensions: const ['txt', 'json', 'conf', 'png', 'jpg', 'jpeg', 'gif', 'bmp', 'webp'],
          uniformTypeIdentifiers: const ['public.plain-text', 'public.json', 'public.image'],
          mimeTypes: const ['text/*', 'application/json', 'image/*'],
        ),
        XTypeGroup(label: tr('All files')),
      ]);
      if (file != null) state.importFile(await file.readAsBytes());
    case _Import.url:
      final url = await showNxDialog<String>(context: context, builder: (_) => const _UrlDialog());
      if (url != null) await state.importFromUrl(url);
    case _Import.photo:
      try {
        final text = await MobileQr.pickPhoto();
        if (context.mounted && text != null) state.importScanned(text);
      } on NxError catch (error) {
        if (context.mounted) state.show(error.message, error: true);
      }
    case _Import.qr:
      if (isDesktop) {
        // Out of the way, so it doesn't cover the code.
        await windowManager.hide();
        await Future<void>.delayed(const Duration(milliseconds: 350));
        try {
          await state.importFromScreen();
        } finally {
          await windowManager.show();
        }
      } else {
        final text = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const QrScanPage()));
        if (text != null) state.importScanned(text);
      }
  }
}

class _UrlDialog extends StatefulWidget {
  const _UrlDialog();

  @override
  State<_UrlDialog> createState() => _UrlDialogState();
}

class _UrlDialogState extends State<_UrlDialog> {
  final _url = TextEditingController();

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => NxGlassDialog(
        maxWidth: 520,
        title: Text(tr('Import from a web address'), style: NX.display(19)),
        content: SizedBox(
          width: 480,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            TextField(
              controller: _url,
              autofocus: true,
              keyboardType: TextInputType.url,
              textDirection: TextDirection.ltr,
              onSubmitted: (v) => Navigator.pop(context, v),
              decoration: const InputDecoration(hintText: 'https://…', hintTextDirection: TextDirection.ltr),
            ),
            const SizedBox(height: 8),
            Text(
              tr('Downloads it once: share links, an Xray config or a QR picture. To keep a list up to date, add it as a subscription instead.'),
              style: const TextStyle(fontSize: 12, color: NX.tertiaryText, height: 1.4),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(context, _url.text), child: Text(tr('Import'))),
        ],
      );
}

/// Full-screen camera that returns the first QR code it reads (phones).
class QrScanPage extends StatefulWidget {
  const QrScanPage({super.key});

  @override
  State<QrScanPage> createState() => _QrScanPageState();
}

class _QrScanPageState extends State<QrScanPage> {
  final _controller = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  bool _done = false;
  bool _picking = false;

  void _finish(String? text) {
    if (!mounted || text == null || _done || ModalRoute.of(context)?.isCurrent != true) return;
    _done = true;
    Navigator.pop(context, text);
  }

  Future<void> _pickPhoto() async {
    if (_done || _picking) return;
    setState(() => _picking = true);
    try {
      _finish(await MobileQr.pickPhoto());
    } on NxError catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.message)));
    } finally {
      if (mounted && !_done) setState(() => _picking = false);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          title: Text(tr('Scan a QR code')),
          actions: [
            IconButton(
              tooltip: tr('Choose QR code from photos'),
              icon: const Icon(Icons.photo_library_outlined),
              onPressed: _picking ? null : _pickPhoto,
            ),
          ],
        ),
        body: Stack(children: [
          MobileScanner(
            controller: _controller,
            onDetect: (capture) {
              if (!_picking) _finish(MobileQr.textOf(capture));
            },
            errorBuilder: (context, error) => Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  error.errorCode == MobileScannerErrorCode.permissionDenied
                      ? tr('NoXray needs the camera to scan. Allow it in the system settings.')
                      : tr('The camera didn\'t start: {0}', [error.errorDetails?.message ?? error.errorCode.name]),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white),
                ),
              ),
            ),
          ),
          Center(
            child: Container(
              width: 240,
              height: 240,
              decoration: BoxDecoration(
                border: Border.all(color: Colors.white70, width: 2),
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ),
          if (Platform.isAndroid || Platform.isIOS)
            Positioned(
              left: 0,
              right: 0,
              bottom: 32,
              child: Text(tr('Point the camera at the code.'),
                  textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
            ),
        ]),
      );
}
