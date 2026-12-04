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
  bool _follow = true;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (!_scroll.hasClients) return;
      _follow = _scroll.position.pixels >= _scroll.position.maxScrollExtent - 40;
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Color _color(LogLevel level) => switch (level) {
        LogLevel.debug => NX.tertiaryText,
        LogLevel.info => NX.neutralTintText,
        LogLevel.warning => NX.orangeText,
        LogLevel.error => NX.alert,
      };

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final logs = state.logs;
    final compact = isCompact(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(compact ? 16 : 28, compact ? 12 : 26, compact ? 16 : 28, 20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        PageHeader(title: tr('Logs'), subtitle: tr('Xray output and NoXray events'), actions: [
          OutlinedButton(onPressed: () => copyText(context, logs.plainText, tr('Logs copied.')), child: Text(tr('Copy'))),
          OutlinedButton(onPressed: logs.clear, child: Text(tr('Clear'))),
        ]),
        // Filters sit with the content they filter; the toolbar keeps only actions.
        Row(children: [
          Expanded(
            child: TextField(
              onChanged: (v) => setState(() => _query = v.toLowerCase()),
              decoration:
                  InputDecoration(hintText: tr('Filter'), prefixIcon: const Icon(Icons.filter_list_rounded, size: 18)),
            ),
          ),
          const SizedBox(width: 10),
          NxDropdown<LogLevel>(
            width: 130,
            value: _minimum,
            items: [for (final l in LogLevel.values) (l, '${tr(l.title)}+')],
            onChanged: (v) => setState(() => _minimum = v),
          ),
        ]),
        const SizedBox(height: 12),
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              color: NX.sidebar,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: NX.line),
            ),
            child: ListenableBuilder(
              listenable: logs,
              builder: (context, _) {
                final lines = logs.lines
                    .where((l) => l.level.index >= _minimum.index)
                    .where((l) => _query.isEmpty || l.text.toLowerCase().contains(_query))
                    .toList();
                if (_follow) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
                  });
                }
                if (lines.isEmpty) {
                  return Center(child: Text(tr('Nothing here yet.'), style: const TextStyle(color: NX.tertiaryText)));
                }
                return SelectionArea(
                  child: ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.all(12),
                    itemCount: lines.length,
                    itemBuilder: (context, i) {
                      final line = lines[i];
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 1.5),
                        child: Text.rich(
                          TextSpan(children: [
                            TextSpan(text: '${Format.clock(line.date)}  ', style: const TextStyle(color: NX.tertiaryText)),
                            TextSpan(text: line.text, style: TextStyle(color: _color(line.level))),
                          ]),
                          style: NX.mono.copyWith(fontSize: 12, height: 1.4),
                          textDirection: TextDirection.ltr,
                        ),
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ),
      ]),
    );
  }
}
