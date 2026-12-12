// Best-effort attribution of Connections entries to the local macOS app owning the socket.
// shortcut: macOS-only libproc socket scan; add Windows (iphlpapi) and Linux (/proc/net) scanners if needed.

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../core/access_log.dart';
import '../core/config_builder.dart';

typedef _ProcListAllPidsNative = Int32 Function(Pointer<Void> buffer, Int32 buffersize);
typedef _ProcListAllPidsDart = int Function(Pointer<Void> buffer, int buffersize);

typedef _ProcPidInfoNative = Int32 Function(
    Int32 pid, Int32 flavor, Uint64 arg, Pointer<Void> buffer, Int32 buffersize);
typedef _ProcPidInfoDart = int Function(int pid, int flavor, int arg, Pointer<Void> buffer, int buffersize);

typedef _ProcPidFdInfoNative = Int32 Function(
    Int32 pid, Int32 fd, Int32 flavor, Pointer<Void> buffer, Int32 buffersize);
typedef _ProcPidFdInfoDart = int Function(int pid, int fd, int flavor, Pointer<Void> buffer, int buffersize);

typedef _ProcPidPathNative = Int32 Function(Int32 pid, Pointer<Void> buffer, Uint32 buffersize);
typedef _ProcPidPathDart = int Function(int pid, Pointer<Void> buffer, int buffersize);

class _SocketSnapshot {
  const _SocketSnapshot(this.byLocalPort, this.byRemote);

  static const empty = _SocketSnapshot({}, {});

  /// Key: `<network>:<localPort>`.
  final Map<String, String> byLocalPort;

  /// Key: `<network>|<canonicalRemoteIp>|<remotePort>`.
  final Map<String, String> byRemote;
}

/// Scans active OS TCP/UDP sockets on macOS via libproc.dylib without requiring root.
class ProcessLookup {
  ProcessLookup({this.minRefreshInterval = const Duration(milliseconds: 250)});

  final Duration minRefreshInterval;

  _SocketSnapshot _snapshot = _SocketSnapshot.empty;
  DateTime? _lastScan;
  Future<bool>? _inFlight;

  bool get isSupported => Platform.isMacOS;

  /// Extracts a human-readable app name from an executable path, returning null for Xray core /
  /// helper processes so proxy hops never mask the originating app.
  static String? appNameFromPath(String path) {
    final trimmed = path.trim();
    if (trimmed.isEmpty) return null;
    final norm = trimmed.replaceAll('\\', '/');
    final slash = norm.lastIndexOf('/');
    final base = slash >= 0 ? norm.substring(slash + 1) : norm;
    if (base.isEmpty) return null;
    final lowerBase = base.toLowerCase();
    if (lowerBase == 'xray' ||
        lowerBase == 'xray.exe' ||
        lowerBase == 'wxray.exe' ||
        lowerBase == 'noxrayhelper' ||
        lowerBase == 'noxrayhelper.exe' ||
        lowerBase == 'io.github.chownyourlife.noxray.helper') {
      return null;
    }

    // Outer `.app/` wins over nested helper bundles (e.g. `Claude.app/Contents/.../Claude Helper.app`).
    final lowerNorm = norm.toLowerCase();
    final dotApp = lowerNorm.indexOf('.app/');
    if (dotApp > 0) {
      final bundleSlash = norm.lastIndexOf('/', dotApp);
      final appName = norm.substring(bundleSlash + 1, dotApp);
      if (appName.isNotEmpty) return appName;
    }
    return base;
  }

  /// Synchronously looks up [entry] against the latest socket snapshot.
  String? lookup(ConnectionEntry entry, {Iterable<String> dnsIps = const []}) {
    if (!isSupported) return null;
    final net = entry.network.toLowerCase();
    if (entry.inbound != XrayConfigBuilder.tunInboundTag && entry.sourcePort != null) {
      final app = _snapshot.byLocalPort['$net:${entry.sourcePort}'];
      if (app != null) return app;
    }

    final directIp = entry.rawIp ?? canonicalIp(entry.host);
    if (directIp != null) {
      final canon = canonicalIp(directIp) ?? directIp;
      final app = _snapshot.byRemote['$net|$canon|${entry.port}'];
      if (app != null) return app;
    }

    for (final ip in dnsIps) {
      final canon = canonicalIp(ip) ?? ip;
      final app = _snapshot.byRemote['$net|$canon|${entry.port}'];
      if (app != null) return app;
    }
    return null;
  }

  /// Refreshes the socket table in a background isolate at most once per [minRefreshInterval].
  Future<bool> refreshIfStale() async {
    if (!isSupported) return false;
    final pending = _inFlight;
    if (pending != null) return pending;

    final last = _lastScan;
    if (last != null && DateTime.now().difference(last) < minRefreshInterval) {
      return false;
    }

    final task = Isolate.run(_scanMacOsSockets).then((snap) {
      _snapshot = snap;
      _lastScan = DateTime.now();
      return true;
    }).whenComplete(() {
      _inFlight = null;
    });
    _inFlight = task;
    return task;
  }

  // Verified on macOS arm64 / x86_64 LP64 headers (<sys/proc_info.h>).
  static const _procPidListFds = 1;
  static const _procPidFdSocketInfo = 3;
  static const _proxFdTypeSocket = 2;
  static const _procFdInfoSize = 8;
  static const _socketFdInfoSize = 792;
  static const _maxPathSize = 4096;
  static const _ipProtoTcp = 6;
  static const _ipProtoUdp = 17;
  static const _sockInfoIn = 1;
  static const _sockInfoTcp = 2;
  static const _iniIpv4 = 0x1;
  static const _iniIpv6 = 0x2;

  static _SocketSnapshot _scanMacOsSockets() {
    final DynamicLibrary libproc;
    try {
      libproc = DynamicLibrary.open('/usr/lib/libproc.dylib');
    } on Object {
      return _SocketSnapshot.empty;
    }

    final procListAllPids = libproc.lookupFunction<_ProcListAllPidsNative, _ProcListAllPidsDart>('proc_listallpids');
    final procPidInfo = libproc.lookupFunction<_ProcPidInfoNative, _ProcPidInfoDart>('proc_pidinfo');
    final procPidFdInfo = libproc.lookupFunction<_ProcPidFdInfoNative, _ProcPidFdInfoDart>('proc_pidfdinfo');
    final procPidPath = libproc.lookupFunction<_ProcPidPathNative, _ProcPidPathDart>('proc_pidpath');

    final estimatedPids = procListAllPids(nullptr, 0);
    if (estimatedPids <= 0) return _SocketSnapshot.empty;

    final pidCap = estimatedPids + 128;
    final pidsBuf = calloc<Int32>(pidCap);
    final pathBuf = calloc<Uint8>(_maxPathSize);
    final sockBuf = calloc<Uint8>(_socketFdInfoSize);
    var fdCapBytes = 4096;
    var fdBuf = calloc<Uint8>(fdCapBytes);

    final byLocalPort = <String, String>{};
    final byRemote = <String, String>{};

    try {
      final pidCount = procListAllPids(pidsBuf.cast<Void>(), pidCap * sizeOf<Int32>());
      if (pidCount <= 0) return _SocketSnapshot.empty;
      final nPids = pidCount < pidCap ? pidCount : pidCap;
      final sockBytes = sockBuf.asTypedList(_socketFdInfoSize);
      final sockByteData = ByteData.sublistView(sockBytes);
      final pathBytes = pathBuf.asTypedList(_maxPathSize);

      for (var i = 0; i < nPids; i++) {
        final pid = pidsBuf[i];
        if (pid <= 0) continue;

        final needBytes = procPidInfo(pid, _procPidListFds, 0, nullptr, 0);
        if (needBytes <= 0) continue;
        if (needBytes > fdCapBytes) {
          calloc.free(fdBuf);
          fdCapBytes = needBytes + 1024;
          fdBuf = calloc<Uint8>(fdCapBytes);
        }

        final gotBytes = procPidInfo(pid, _procPidListFds, 0, fdBuf.cast<Void>(), fdCapBytes);
        if (gotBytes < _procFdInfoSize) continue;

        final fdTyped = fdBuf.asTypedList(gotBytes);
        final fdData = ByteData.sublistView(fdTyped);
        String? appName;
        var pathResolved = false;

        for (var off = 0; off + _procFdInfoSize <= gotBytes; off += _procFdInfoSize) {
          final fdType = fdData.getUint32(off + 4, Endian.host);
          if (fdType != _proxFdTypeSocket) continue;
          final fd = fdData.getInt32(off, Endian.host);

          final infoBytes = procPidFdInfo(pid, fd, _procPidFdSocketInfo, sockBuf.cast<Void>(), _socketFdInfoSize);
          if (infoBytes < 328) continue;

          final proto = sockByteData.getInt32(180, Endian.host);
          if (proto != _ipProtoTcp && proto != _ipProtoUdp) continue;
          final kind = sockByteData.getInt32(256, Endian.host);
          if (kind != _sockInfoIn && kind != _sockInfoTcp) continue;

          final fport = (sockBytes[264] << 8) | sockBytes[265];
          final lport = (sockBytes[268] << 8) | sockBytes[269];
          if (lport == 0 && fport == 0) continue;

          if (!pathResolved) {
            pathResolved = true;
            final pathLen = procPidPath(pid, pathBuf.cast<Void>(), _maxPathSize);
            if (pathLen > 0) {
              final end = pathLen <= _maxPathSize ? pathLen : _maxPathSize;
              appName = appNameFromPath(utf8.decode(pathBytes.sublist(0, end), allowMalformed: true));
            }
            if (appName == null) break;
          }

          final net = proto == _ipProtoTcp ? 'tcp' : 'udp';
          if (lport > 0) {
            final key = '$net:$lport';
            if (fport > 0) {
              byLocalPort[key] = appName!;
            } else {
              byLocalPort.putIfAbsent(key, () => appName!);
            }
          }

          if (fport > 0) {
            final vflag = sockBytes[288];
            String? remoteIp;
            if ((vflag & _iniIpv4) != 0) {
              remoteIp = '${sockBytes[308]}.${sockBytes[309]}.${sockBytes[310]}.${sockBytes[311]}';
            } else if ((vflag & _iniIpv6) != 0) {
              remoteIp = InternetAddress.fromRawAddress(
                Uint8List.sublistView(sockBytes, 296, 312),
                type: InternetAddressType.IPv6,
              ).address;
            }
            if (remoteIp != null) {
              byRemote.putIfAbsent('$net|$remoteIp|$fport', () => appName!);
            }
          }
        }
      }
    } finally {
      calloc.free(pidsBuf);
      calloc.free(pathBuf);
      calloc.free(sockBuf);
      calloc.free(fdBuf);
    }

    return _SocketSnapshot(byLocalPort, byRemote);
  }
}
