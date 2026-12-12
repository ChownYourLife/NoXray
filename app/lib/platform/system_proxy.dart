import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../core/util.dart';
import 'mac_helper.dart';
import 'system.dart';

/// The operating system's proxy settings (HTTP, HTTPS and, where supported, SOCKS).
abstract class SystemProxy {
  static SystemProxy? create() {
    if (Platform.isMacOS) return MacSystemProxy();
    if (Platform.isWindows) return WindowsSystemProxy();
    if (Platform.isLinux) return LinuxSystemProxy();
    return null;
  }

  Future<void> apply({required int httpPort, int? socksPort, required List<String> bypass, required bool helperAvailable});

  Future<void> clear({required bool helperAvailable});

  /// Changes when network services come and go (macOS re-applies the proxy then).
  Future<String> networkSignature() async => '';
}

typedef ProxyCommandRunner = Future<RunResult> Function(String executable, List<String> arguments,
    {Duration timeout});
typedef HelperRunner = Future<String> Function(List<String> arguments, {Duration timeout});

/// macOS: one helper call when available, or parallel networksetup commands with lock-safe fallback.
class MacSystemProxy extends SystemProxy {
  MacSystemProxy({@visibleForTesting ProxyCommandRunner? runner, @visibleForTesting HelperRunner? helperRunner})
      : _run = runner ?? _defaultRun,
        _helperRun = helperRunner ?? MacHelper.run;

  static const _networksetup = '/usr/sbin/networksetup';

  final ProxyCommandRunner _run;
  final HelperRunner _helperRun;
  List<String>? _cachedServices;

  static Future<RunResult> _defaultRun(String executable, List<String> arguments,
          {Duration timeout = const Duration(seconds: 15)}) =>
      runCommand(executable, arguments, timeout: timeout);

  Future<List<String>> services({bool refresh = true}) async {
    if (!refresh && _cachedServices != null) return _cachedServices!;
    final result = await _run(_networksetup, ['-listallnetworkservices'], timeout: const Duration(seconds: 15));
    final list = result.stdout
        .split('\n')
        .where((line) => line.isNotEmpty && !line.startsWith('*') && !line.startsWith('An asterisk'))
        .toList();
    _cachedServices = list;
    return list;
  }

  @override
  Future<String> networkSignature() async => (await services(refresh: true)).join('|');

  Future<bool> _runCommands(List<List<String>> commands) async {
    final results = await Future.wait(
      commands.map((cmd) => _run(_networksetup, cmd, timeout: const Duration(seconds: 15))),
    );
    final failed = <List<String>>[];
    for (var i = 0; i < commands.length; i++) {
      final r = results[i];
      if (!r.ok || r.output.contains('Error')) failed.add(commands[i]);
    }
    if (failed.isEmpty) return true;
    // SCPreferencesLock contention can fail parallel networksetup writes; retry only failed commands once sequentially.
    for (final cmd in failed) {
      final r = await _run(_networksetup, cmd, timeout: const Duration(seconds: 15));
      if (!r.ok || r.output.contains('Error')) return false;
    }
    return true;
  }

  @override
  Future<void> apply({required int httpPort, int? socksPort, required List<String> bypass, required bool helperAvailable}) async {
    const host = '127.0.0.1';
    if (helperAvailable) {
      await _helperRun([
        'proxy-set', '--http', '$httpPort', '--host', host, //
        if (socksPort != null) ...['--socks', '$socksPort'],
        if (bypass.isNotEmpty) ...['--bypass', bypass.join(',')],
      ], timeout: const Duration(seconds: 60));
      return;
    }
    final commands = <List<String>>[
      for (final service in await services()) ...[
        ['-setwebproxy', service, host, '$httpPort'],
        ['-setsecurewebproxy', service, host, '$httpPort'],
        if (socksPort != null)
          ['-setsocksfirewallproxy', service, host, '$socksPort']
        else
          ['-setsocksfirewallproxystate', service, 'off'],
        ['-setproxybypassdomains', service, ...(bypass.isEmpty ? ['Empty'] : bypass)],
      ],
    ];
    if (commands.isEmpty || await _runCommands(commands)) return;
    throw NxError('macOS refused to change the proxy settings. Install the helper (Settings › Kill switch) and try again.');
  }

  @override
  Future<void> clear({required bool helperAvailable}) async {
    if (helperAvailable) {
      await _helperRun(['proxy-clear'], timeout: const Duration(seconds: 60));
      return;
    }
    final commands = <List<String>>[
      for (final service in await services())
        for (final state in ['-setwebproxystate', '-setsecurewebproxystate', '-setsocksfirewallproxystate'])
          [state, service, 'off'],
    ];
    if (commands.isEmpty || await _runCommands(commands)) return;
    throw NxError('Couldn\'t turn the system proxy off.');
  }
}

/// Windows: the per-user WinINet settings (what Edge, Chrome and most apps follow), written
/// through the registry API and announced with InternetSetOption. No console windows.
class WindowsSystemProxy extends SystemProxy {
  static const _key = r'Software\Microsoft\Windows\CurrentVersion\Internet Settings';

  @override
  Future<void> apply({required int httpPort, int? socksPort, required List<String> bypass, required bool helperAvailable}) async {
    final exceptions = <String>{for (final entry in bypass) ..._windowsBypass(entry), '<local>'};
    _Registry.setDword(_key, 'ProxyEnable', 1);
    _Registry.setString(_key, 'ProxyServer', '127.0.0.1:$httpPort');
    _Registry.setString(_key, 'ProxyOverride', exceptions.join(';'));
    _Registry.refreshInternetSettings();
  }

  @override
  Future<void> clear({required bool helperAvailable}) async {
    _Registry.setDword(_key, 'ProxyEnable', 0);
    _Registry.refreshInternetSettings();
  }

  /// WinINet understands wildcards ("10.*"), not CIDR blocks.
  static List<String> _windowsBypass(String entry) {
    final value = entry.trim();
    if (value.isEmpty || value.contains(':')) return const []; // IPv6 isn't expressible here
    final slash = value.indexOf('/');
    if (slash < 0) return [value];
    final octets = value.substring(0, slash).split('.');
    final prefix = int.tryParse(value.substring(slash + 1)) ?? 32;
    if (octets.length == 2 && prefix == 16) return ['${octets[0]}.${octets[1]}.*'];
    if (octets.length != 4) return const [];
    if (prefix == 8) return ['${octets[0]}.*'];
    if (prefix == 16) return ['${octets[0]}.${octets[1]}.*'];
    if (prefix == 24) return ['${octets[0]}.${octets[1]}.${octets[2]}.*'];
    if (prefix == 12 && octets[0] == '172' && octets[1] == '16') {
      return [for (var i = 16; i < 32; i++) '172.$i.*'];
    }
    return const [];
  }
}

/// Linux: GNOME (gsettings) and KDE (kioslaverc), whichever is present.
class LinuxSystemProxy extends SystemProxy {
  @override
  Future<void> apply({required int httpPort, int? socksPort, required List<String> bypass, required bool helperAvailable}) async {
    var applied = false;
    final ignore = bypass.map((b) => "'${b.replaceAll("'", '')}'").join(', ');
    final gnome = [
      ['org.gnome.system.proxy', 'mode', 'manual'],
      ['org.gnome.system.proxy.http', 'host', '127.0.0.1'],
      ['org.gnome.system.proxy.http', 'port', '$httpPort'],
      ['org.gnome.system.proxy.https', 'host', '127.0.0.1'],
      ['org.gnome.system.proxy.https', 'port', '$httpPort'],
      if (socksPort != null) ...[
        ['org.gnome.system.proxy.socks', 'host', '127.0.0.1'],
        ['org.gnome.system.proxy.socks', 'port', '$socksPort'],
      ],
      ['org.gnome.system.proxy', 'ignore-hosts', '[$ignore]'],
    ];
    if ((await runCommand('gsettings', ['--version'])).ok) {
      for (final setting in gnome) {
        await runCommand('gsettings', ['set', ...setting]);
      }
      applied = true;
    }
    final kde = await _kwriteconfig();
    if (kde != null) {
      final values = {
        'ProxyType': '1',
        'httpProxy': 'http://127.0.0.1 $httpPort',
        'httpsProxy': 'http://127.0.0.1 $httpPort',
        if (socksPort != null) 'socksProxy': 'socks://127.0.0.1 $socksPort',
        'NoProxyFor': bypass.join(','),
      };
      for (final entry in values.entries) {
        await runCommand(kde, ['--file', 'kioslaverc', '--group', 'Proxy Settings', '--key', entry.key, entry.value]);
      }
      await _notifyKde();
      applied = true;
    }
    if (!applied) {
      throw NxError('Couldn\'t find GNOME or KDE proxy settings. Point your apps at the local ports instead (Manual mode).');
    }
  }

  @override
  Future<void> clear({required bool helperAvailable}) async {
    await runCommand('gsettings', ['set', 'org.gnome.system.proxy', 'mode', 'none']);
    final kde = await _kwriteconfig();
    if (kde != null) {
      await runCommand(kde, ['--file', 'kioslaverc', '--group', 'Proxy Settings', '--key', 'ProxyType', '0']);
      await _notifyKde();
    }
  }

  static Future<String?> _kwriteconfig() async {
    for (final tool in ['kwriteconfig6', 'kwriteconfig5']) {
      if ((await runCommand(tool, ['--help'], timeout: const Duration(seconds: 5))).code != -1) return tool;
    }
    return null;
  }

  static Future<void> _notifyKde() => runCommand('dbus-send', [
        '--type=signal', '/KIO/Scheduler', 'org.kde.KIO.Scheduler.reparseSlaveConfiguration', 'string:', //
      ]);
}

// Windows API through FFI (advapi32 + wininet).

typedef _RegSetKeyValueNative = Int32 Function(
    IntPtr key, Pointer<Utf16> subKey, Pointer<Utf16> valueName, Uint32 type, Pointer<Void> data, Uint32 size);
typedef _RegSetKeyValueDart = int Function(
    int key, Pointer<Utf16> subKey, Pointer<Utf16> valueName, int type, Pointer<Void> data, int size);
typedef _RegDeleteKeyValueNative = Int32 Function(IntPtr key, Pointer<Utf16> subKey, Pointer<Utf16> valueName);
typedef _RegDeleteKeyValueDart = int Function(int key, Pointer<Utf16> subKey, Pointer<Utf16> valueName);
typedef _RegGetValueNative = Int32 Function(IntPtr key, Pointer<Utf16> subKey, Pointer<Utf16> valueName, Uint32 flags,
    Pointer<Uint32> type, Pointer<Void> data, Pointer<Uint32> size);
typedef _RegGetValueDart = int Function(int key, Pointer<Utf16> subKey, Pointer<Utf16> valueName, int flags,
    Pointer<Uint32> type, Pointer<Void> data, Pointer<Uint32> size);
typedef _InternetSetOptionNative = Int32 Function(Pointer<Void> handle, Uint32 option, Pointer<Void> buffer, Uint32 length);
typedef _InternetSetOptionDart = int Function(Pointer<Void> handle, int option, Pointer<Void> buffer, int length);

class _Registry {
  /// HKEY_CURRENT_USER, sign-extended like the Windows headers do.
  static const _currentUser = -2147483647;
  static const _regSz = 1;
  static const _regDword = 4;
  static const _anyType = 0x0000ffff; // RRF_RT_ANY

  static final _advapi = DynamicLibrary.open('advapi32.dll');
  static final _setKeyValue = _advapi.lookupFunction<_RegSetKeyValueNative, _RegSetKeyValueDart>('RegSetKeyValueW');
  static final _deleteKeyValue =
      _advapi.lookupFunction<_RegDeleteKeyValueNative, _RegDeleteKeyValueDart>('RegDeleteKeyValueW');
  static final _getValue = _advapi.lookupFunction<_RegGetValueNative, _RegGetValueDart>('RegGetValueW');

  static void setDword(String key, String name, int value) {
    final subKey = key.toNativeUtf16();
    final valueName = name.toNativeUtf16();
    final data = calloc<Uint32>()..value = value;
    try {
      final status = _setKeyValue(_currentUser, subKey, valueName, _regDword, data.cast(), 4);
      if (status != 0) throw NxError('Windows refused to change $name (error $status).');
    } finally {
      malloc.free(subKey);
      malloc.free(valueName);
      calloc.free(data);
    }
  }

  static void setString(String key, String name, String value) {
    final subKey = key.toNativeUtf16();
    final valueName = name.toNativeUtf16();
    final data = value.toNativeUtf16();
    try {
      final status = _setKeyValue(_currentUser, subKey, valueName, _regSz, data.cast(), (value.length + 1) * 2);
      if (status != 0) throw NxError('Windows refused to change $name (error $status).');
    } finally {
      malloc.free(subKey);
      malloc.free(valueName);
      malloc.free(data);
    }
  }

  static void delete(String key, String name) {
    final subKey = key.toNativeUtf16();
    final valueName = name.toNativeUtf16();
    try {
      _deleteKeyValue(_currentUser, subKey, valueName);
    } finally {
      malloc.free(subKey);
      malloc.free(valueName);
    }
  }

  static bool exists(String key, String name) {
    final subKey = key.toNativeUtf16();
    final valueName = name.toNativeUtf16();
    try {
      return _getValue(_currentUser, subKey, valueName, _anyType, nullptr, nullptr, nullptr) == 0;
    } finally {
      malloc.free(subKey);
      malloc.free(valueName);
    }
  }

  /// INTERNET_OPTION_SETTINGS_CHANGED, then INTERNET_OPTION_REFRESH.
  static void refreshInternetSettings() {
    final wininet = DynamicLibrary.open('wininet.dll');
    final setOption = wininet.lookupFunction<_InternetSetOptionNative, _InternetSetOptionDart>('InternetSetOptionW');
    setOption(nullptr, 39, nullptr, 0);
    setOption(nullptr, 37, nullptr, 0);
  }
}

/// Registry access for other Windows features (launch at login).
class WindowsRegistry {
  static void setString(String key, String name, String value) => _Registry.setString(key, name, value);
  static void delete(String key, String name) => _Registry.delete(key, name);
  static bool exists(String key, String name) => _Registry.exists(key, name);
}

typedef _OpenProcessNative = IntPtr Function(Uint32 access, Int32 inherit, Uint32 pid);
typedef _OpenProcessDart = int Function(int access, int inherit, int pid);
typedef _QueryImageNative = Int32 Function(IntPtr process, Uint32 flags, Pointer<Utf16> name, Pointer<Uint32> size);
typedef _QueryImageDart = int Function(int process, int flags, Pointer<Utf16> name, Pointer<Uint32> size);
typedef _CloseHandleNative = Int32 Function(IntPtr handle);
typedef _CloseHandleDart = int Function(int handle);

/// Which program a Windows process id belongs to (so a stale pid file never kills a stranger).
class WindowsProcesses {
  static final _kernel = DynamicLibrary.open('kernel32.dll');
  static final _open = _kernel.lookupFunction<_OpenProcessNative, _OpenProcessDart>('OpenProcess');
  static final _query = _kernel.lookupFunction<_QueryImageNative, _QueryImageDart>('QueryFullProcessImageNameW');
  static final _close = _kernel.lookupFunction<_CloseHandleNative, _CloseHandleDart>('CloseHandle');

  static String? imagePath(int pid) {
    final handle = _open(0x1000, 0, pid); // PROCESS_QUERY_LIMITED_INFORMATION
    if (handle == 0) return null;
    final buffer = calloc<Uint16>(1024).cast<Utf16>();
    final size = calloc<Uint32>()..value = 1024;
    try {
      if (_query(handle, 0, buffer, size) == 0) return null;
      return buffer.toDartString(length: size.value);
    } finally {
      calloc.free(buffer);
      calloc.free(size);
      _close(handle);
    }
  }
}
