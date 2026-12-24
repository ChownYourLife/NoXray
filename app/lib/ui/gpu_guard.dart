import 'dart:collection';

import 'package:flutter/scheduler.dart';

import '../state/app_state.dart';
import 'theme.dart';

/// Watches live raster frame times and switches to Plain look if the GPU sustains slow frames.
class GpuFrameGuard {
  GpuFrameGuard({
    this.warmupFrames = 10,
    this.windowSize = 24,
    this.slowThresholdMs = 32,
    this.slowTriggerCount = 16,
  });

  final int warmupFrames;
  final int windowSize;
  final int slowThresholdMs;
  final int slowTriggerCount;

  int _seenFrames = 0;
  final Queue<double> _recentRasterMs = Queue<double>();
  bool _triggered = false;

  /// Records one frame's raster duration in milliseconds; returns true once when sustained slowness triggers.
  bool recordRasterMs(double rasterMs) {
    if (_triggered) return false;
    _seenFrames++;
    if (_seenFrames <= warmupFrames) return false;
    _recentRasterMs.addLast(rasterMs);
    if (_recentRasterMs.length > windowSize) _recentRasterMs.removeFirst();
    if (_recentRasterMs.length < windowSize) return false;
    final slow = _recentRasterMs.where((ms) => ms > slowThresholdMs).length;
    if (slow >= slowTriggerCount) {
      _triggered = true;
      return true;
    }
    return false;
  }

  double get p90RasterMs {
    if (_recentRasterMs.isEmpty) return 0;
    final sorted = _recentRasterMs.toList()..sort();
    final idx = ((sorted.length - 1) * 0.9).round();
    return sorted[idx];
  }

  TimingsCallback? _callback;
  VoidCallback? _plainLookListener;
  AppState? _attachedState;

  /// Whether the scheduler timings callback is currently registered.
  bool get isAttached => _callback != null;

  void attach(AppState state) {
    if (const bool.fromEnvironment('DISABLE_GPU_GUARD') || !NX.glass || state.plainLookForced) return;
    if (state.plainLook.value || state.plainLookAutoDismissed) return;
    detach();
    _attachedState = state;
    void onPlainLookChanged() {
      if (state.plainLook.value || state.plainLookAutoDismissed) {
        detach();
      }
    }

    _plainLookListener = onPlainLookChanged;
    state.plainLook.addListener(onPlainLookChanged);

    void onTimings(List<FrameTiming> timings) {
      if (state.plainLook.value || state.plainLookAutoDismissed) {
        detach();
        return;
      }
      for (final t in timings) {
        final ms = t.rasterDuration.inMicroseconds / 1000.0;
        if (recordRasterMs(ms)) {
          detach();
          state.activateAutoPlainLook(p90RasterMs);
          break;
        }
      }
    }

    _callback = onTimings;
    SchedulerBinding.instance.addTimingsCallback(onTimings);
  }

  /// Unregisters the frame timings callback and any AppState listener.
  void detach() {
    final cb = _callback;
    if (cb != null) {
      _callback = null;
      SchedulerBinding.instance.removeTimingsCallback(cb);
    }
    final listener = _plainLookListener;
    final state = _attachedState;
    if (listener != null && state != null) {
      state.plainLook.removeListener(listener);
    }
    _plainLookListener = null;
    _attachedState = null;
  }
}
