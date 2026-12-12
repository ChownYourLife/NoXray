import 'dart:convert';

import '../core/util.dart';
import 'core_manager.dart';
import 'system.dart';

/// Thin client for Xray-core's built-in gRPC API via `xray api <cmd>`.
class XrayApi {
  XrayApi(this.xrayPath, this.apiPort);

  final String xrayPath;
  final int apiPort;

  String get _server => '127.0.0.1:$apiPort';

  Future<String> _run(List<String> args, {String? input}) async {
    final result = await runCommand(
      CoreManager.runnable(xrayPath),
      ['api', ...args, '-s', _server],
      input: input,
      timeout: const Duration(seconds: 5),
    );
    if (!result.ok) {
      final detail = result.output.trim();
      throw NxError(detail.isEmpty ? 'Xray API ${args.first} failed (code ${result.code}).' : detail);
    }
    return result.stdout;
  }

  Future<void> addOutbounds(List<Json> outbounds) async {
    if (outbounds.isEmpty) return;
    await _run(['ado'], input: jsonEncode({'outbounds': outbounds}));
  }

  Future<void> removeOutbounds(List<String> tags) async {
    if (tags.isEmpty) return;
    await _run(['rmo', ...tags]);
  }

  Future<void> addInbounds(List<Json> inbounds) async {
    if (inbounds.isEmpty) return;
    await _run(['adi'], input: jsonEncode({'inbounds': inbounds}));
  }

  Future<void> replaceRules(Json routing) async {
    await _run(['adrules'], input: jsonEncode({'routing': routing}));
  }

  Future<String> listOutbounds() => _run(['lso']);

  Future<String> listRules() => _run(['lsrules']);
}
