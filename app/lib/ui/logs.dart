import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../core/format.dart';
import '../l10n/l10n.dart';
import '../state/log_store.dart';
import 'theme.dart';
import 'widgets.dart';

class LogsPage extends StatefulWidget {
  const LogsPage({super.key});

  @override
  State<LogsPage> createState() => _LogsPageState();
}

class _LogsPageState extends State<LogsPage> {
  LogLevel _minimum = LogLevel.info;
  String _query = '';
  final ScrollController _scroll = ScrollController();

  /// Whether the list automatically stays pinned to the newest log line.
  bool _follow = true;

  /// Whether incoming log updates are paused from mutating the displayed view.
  bool _paused = false;

  /// Lines received while paused (matching or not) so the user can see live activity.
  int _queuedWhilePaused = 0;

  LogStore? _logs;
  final List<LogLine> _filtered = [];
  int _lastProcessedId = -1;
  int _lastSeenFirstId = -1;
  Timer? _updateThrottle;
  bool _dirty = false;
  bool _scrollScheduled = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final logs = AppScope.read(context).logs;
    if (!identical(_logs, logs)) {
      _logs?.removeListener(_onLogsNotified);
      _logs = logs;
      _logs!.addListener(_onLogsNotified);
      _rebuildFiltered();
    }
  }

  @override
  void dispose() {
    _updateThrottle?.cancel();
    _logs?.removeListener(_onLogsNotified);
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final atBottom = _scroll.position.pixels >= _scroll.position.maxScrollExtent - 40;
    if (!atBottom && _follow) {
      setState(() => _follow = false);
    } else if (atBottom && !_follow && !_paused) {
      setState(() => _follow = true);
    }
  }

  void _onLogsNotified() {
    if (_paused) {
      final source = _logs?.lines ?? const <LogLine>[];
      final queued = _countQueuedSinceLastProcessed(source);
      if (queued != _queuedWhilePaused) {
        _scheduleFlush();
      }
      return;
    }
    _scheduleFlush();
  }

  int _countQueuedSinceLastProcessed(List<LogLine> source) {
    if (source.isEmpty) return 0;
    if (_lastProcessedId < 0) return source.length;
    var count = 0;
    for (var i = source.length - 1; i >= 0; i--) {
      if (source[i].id <= _lastProcessedId) break;
      count++;
    }
    return count;
  }

  void _scheduleFlush() {
    _dirty = true;
    if (_updateThrottle != null) return;
    _updateThrottle = Timer(const Duration(milliseconds: 120), () {
      _updateThrottle = null;
      if (!mounted || !_dirty) return;
      _dirty = false;
      _applyIncrementalUpdate();
    });
  }

  bool _matches(LogLine line) =>
      line.level.index >= _minimum.index && (_query.isEmpty || line.text.toLowerCase().contains(_query));

  void _rebuildFiltered() {
    final source = _logs?.lines ?? const <LogLine>[];
    _filtered.clear();
    for (final line in source) {
      if (_matches(line)) _filtered.add(line);
    }
    _lastSeenFirstId = source.isEmpty ? -1 : source.first.id;
    _lastProcessedId = source.isEmpty ? -1 : source.last.id;
    _queuedWhilePaused = 0;
    if (_follow && !_paused) _scheduleScrollToBottom();
  }

  void _applyIncrementalUpdate() {
    final source = _logs?.lines ?? const <LogLine>[];
    if (_paused) {
      final queued = _countQueuedSinceLastProcessed(source);
      if (queued != _queuedWhilePaused) {
        setState(() => _queuedWhilePaused = queued);
      }
      return;
    }

    if (source.isEmpty) {
      if (_filtered.isNotEmpty || _lastProcessedId != -1) {
        setState(() {
          _filtered.clear();
          _lastProcessedId = -1;
          _lastSeenFirstId = -1;
        });
      }
      return;
    }

    final firstId = source.first.id;
    final lastId = source.last.id;
    var changed = false;

    // If the ring buffer was cleared/reset or wrapped past our last processed ID, rebuild once.
    if (_lastProcessedId < 0 || lastId < _lastProcessedId || firstId > _lastProcessedId + 1) {
      _rebuildFiltered();
      changed = true;
    } else {
      // Evict lines that fell off the front of LogStore's ring buffer.
      if (_lastSeenFirstId != firstId && _filtered.isNotEmpty) {
        var drop = 0;
        while (drop < _filtered.length && _filtered[drop].id < firstId) {
          drop++;
        }
        if (drop > 0) {
          _filtered.removeRange(0, drop);
          changed = true;
        }
        _lastSeenFirstId = firstId;
      }

      // Scan only the tail appended since _lastProcessedId.
      if (lastId > _lastProcessedId) {
        var start = source.length;
        while (start > 0 && source[start - 1].id > _lastProcessedId) {
          start--;
        }
        for (var i = start; i < source.length; i++) {
          final line = source[i];
          if (_matches(line)) {
            _filtered.add(line);
            changed = true;
          }
        }
        _lastProcessedId = lastId;
      }
    }

    if (changed) {
      setState(() {});
      if (_follow) _scheduleScrollToBottom();
    }
  }

  void _scheduleScrollToBottom() {
    if (_scrollScheduled) return;
    _scrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollScheduled = false;
      if (!mounted || !_follow || _paused || !_scroll.hasClients) return;
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  void _setQuery(String value) {
    final next = value.toLowerCase();
    if (_query == next) return;
    setState(() {
      _query = next;
      _rebuildFiltered();
    });
  }

  void _setMinimum(LogLevel level) {
    if (_minimum == level) return;
    setState(() {
      _minimum = level;
      _rebuildFiltered();
    });
  }

  void _togglePaused() {
    setState(() {
      _paused = !_paused;
      if (!_paused) {
        _rebuildFiltered();
      }
    });
  }

  void _toggleFollow() {
    setState(() {
      _follow = !_follow;
      if (_follow) {
        if (_paused) {
          _paused = false;
          _rebuildFiltered();
        } else {
          _scheduleScrollToBottom();
        }
      }
    });
  }

  Color _color(LogLevel level) => switch (level) {
        LogLevel.debug => NX.tertiaryText,
        LogLevel.info => NX.neutralTintText,
        LogLevel.warning => NX.orangeText,
        LogLevel.error => NX.alert,
      };

  @override
  Widget build(BuildContext context) {
    final state = AppScope.read(context);
    final logs = state.logs;
    final compact = isCompact(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(compact ? 16 : 28, compact ? 12 : 26, compact ? 16 : 28, 20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        PageHeader(title: tr('Logs'), subtitle: tr('Xray output and NoXray events'), actions: [
          OutlinedButton.icon(
            onPressed: _togglePaused,
            icon: Icon(_paused ? Icons.play_arrow_rounded : Icons.pause_rounded, size: 16),
            label: Text(_paused
                ? (_queuedWhilePaused > 0 ? tr('Resume ({0})', [_queuedWhilePaused]) : tr('Resume'))
                : tr('Pause')),
          ),
          OutlinedButton.icon(
            onPressed: _toggleFollow,
            icon: Icon(_follow ? Icons.vertical_align_bottom_rounded : Icons.lock_open_rounded, size: 16),
            label: Text(_follow ? tr('Following') : tr('Follow')),
          ),
          OutlinedButton(onPressed: () => copyText(context, logs.plainText, tr('Logs copied.')), child: Text(tr('Copy'))),
          OutlinedButton(onPressed: logs.clear, child: Text(tr('Clear'))),
        ]),
        // Filters sit with the content they filter; the toolbar keeps only actions.
        Row(children: [
          Expanded(
            child: TextField(
              onChanged: _setQuery,
              decoration:
                  InputDecoration(hintText: tr('Filter'), prefixIcon: const Icon(Icons.filter_list_rounded, size: 18)),
            ),
          ),
          const SizedBox(width: 10),
          NxDropdown<LogLevel>(
            width: 130,
            value: _minimum,
            items: [for (final l in LogLevel.values) (l, '${tr(l.title)}+')],
            onChanged: _setMinimum,
          ),
        ]),
        const SizedBox(height: 12),
        Expanded(
          child: NxCard(
            padding: EdgeInsets.zero,
            clip: true,
            child: _filtered.isEmpty
                ? Center(child: Text(tr('Nothing here yet.'), style: const TextStyle(color: NX.tertiaryText)))
                : SelectionArea(
                    child: ListView.builder(
                      controller: _scroll,
                      padding: const EdgeInsets.all(12),
                      itemCount: _filtered.length,
                      itemBuilder: (context, i) {
                        final line = _filtered[i];
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 1.5),
                          child: Text.rich(
                            TextSpan(children: [
                              TextSpan(
                                  text: '${Format.clock(line.date)}  ', style: const TextStyle(color: NX.tertiaryText)),
                              TextSpan(text: line.text, style: TextStyle(color: _color(line.level))),
                            ]),
                            style: NX.mono.copyWith(fontSize: 12, height: 1.4),
                            textDirection: TextDirection.ltr,
                          ),
                        );
                      },
                    ),
                  ),
          ),
        ),
      ]),
    );
  }
}
