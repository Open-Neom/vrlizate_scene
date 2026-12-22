import 'dart:async';
import 'dart:developer' show Timeline;
import 'dart:ui' show FramePhase;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'quality_preset.dart';

/// Keeps the host/user preference separate from a temporary frame or thermal
/// limit. A settings notification alone cannot undo a pressure reduction.
class VrAdaptiveQuality {
  VrAdaptiveQuality(VrQualityPreset preferred)
    : _preferred = preferred,
      _current = preferred;

  VrQualityPreset _preferred;
  VrQualityPreset _current;
  VrQualityTier? _limit;

  VrQualityPreset get current => _current;

  /// The caller resolves the user override and 1D boost before calling this.
  /// Only explicit fixed-quality mode removes a limit without cool evidence.
  void updatePreference(
    VrQualityPreset preferred, {
    required bool dynamicScaling,
  }) {
    if (preferred == _preferred && (dynamicScaling || _limit == null)) return;
    _preferred = preferred;
    if (!dynamicScaling) _limit = null;
    _applyLimit();
  }

  void reduce() {
    // Even at the floor, pressure must block a subsequent 1D boost or a
    // preference change from silently increasing the workload.
    _current = _current.stepDown;
    _limit = _current.tier;
  }

  void recover() {
    final limit = _limit;
    if (limit == null) return;
    final next = limit.index + 1;
    _limit = next >= _preferred.tier.index ? null : VrQualityTier.values[next];
    _applyLimit();
  }

  void _applyLimit() {
    // Descend from the original requested object so a custom scale, AA and
    // shadow budget survive intermediate levels and full recovery.
    var next = _preferred;
    final limit = _limit;
    if (limit != null) {
      while (next.tier.index > limit.index) {
        next = next.stepDown;
      }
    }
    _current = next;
  }
}

/// Sustained pressure in Flutter's build/raster stages, not GPU completion or
/// display presentation. The stages are pipelined, so each is compared with the
/// budget independently; their durations must not be added together.
class VrFrameQualityPolicy {
  VrFrameQualityPolicy({
    double targetRefreshRateHz = 60,
    this.warmupFrames = 30,
    this.windowFrames = 45,
    this.requiredSlowWindows = 2,
    this.slowFrameFraction = 0.2,
  }) : _targetRefreshRateHz = _validateRate(targetRefreshRateHz) {
    if (!warmupFrames.isFinite ||
        !windowFrames.isFinite ||
        !requiredSlowWindows.isFinite ||
        warmupFrames < 0 ||
        windowFrames < 1 ||
        requiredSlowWindows < 1) {
      throw ArgumentError(
        'Frame counts must be finite and positive (warmup may be zero).',
      );
    }
    if (!slowFrameFraction.isFinite ||
        slowFrameFraction <= 0 ||
        slowFrameFraction > 1) {
      throw ArgumentError.value(slowFrameFraction, 'slowFrameFraction');
    }
  }

  final int warmupFrames;
  final int windowFrames;
  final int requiredSlowWindows;
  final double slowFrameFraction;
  double _targetRefreshRateHz;
  int _warmupSamples = 0;
  int _samples = 0;
  int _slowSamples = 0;
  int _slowWindows = 0;

  double get targetRefreshRateHz => _targetRefreshRateHz;
  double get frameBudgetMicroseconds => 1000000 / _targetRefreshRateHz;

  set targetRefreshRateHz(double value) {
    value = _validateRate(value);
    if (_targetRefreshRateHz == value) return;
    _targetRefreshRateHz = value;
    reset();
  }

  static double _validateRate(double value) {
    if (!value.isFinite || value <= 0) {
      throw ArgumentError.value(value, 'targetRefreshRateHz');
    }
    return value;
  }

  /// Starts a fresh warmup after visibility, scene, refresh-rate or quality
  /// changes. Delayed timing batches and allocation/shader warmup should not
  /// immediately reduce the newly active scene's quality.
  void reset() {
    _warmupSamples = 0;
    _samples = 0;
    _slowSamples = 0;
    _slowWindows = 0;
  }

  /// True once sustained overload warrants one quality step down. Long frames
  /// are retained, including raster durations above 50 ms; invalid negative
  /// durations are the only discarded samples.
  bool record({
    required int buildMicroseconds,
    required int rasterMicroseconds,
  }) {
    if (!buildMicroseconds.isFinite ||
        !rasterMicroseconds.isFinite ||
        buildMicroseconds < 0 ||
        rasterMicroseconds < 0) {
      return false;
    }
    if (_warmupSamples < warmupFrames) {
      _warmupSamples++;
      return false;
    }
    _samples++;
    if (buildMicroseconds > frameBudgetMicroseconds ||
        rasterMicroseconds > frameBudgetMicroseconds) {
      _slowSamples++;
    }
    if (_samples < windowFrames) return false;
    final slow = _slowSamples / _samples >= slowFrameFraction;
    _slowWindows = slow ? _slowWindows + 1 : 0;
    _samples = 0;
    _slowSamples = 0;
    if (_slowWindows < requiredSlowWindows) return false;
    reset();
    return true;
  }
}

/// Owns one engine timing subscription while its scene is active and the app
/// resumed. Call [setActive] with TickerMode/scene visibility and [dispose] when
/// the scene leaves the tree. An optional thermal reader is polled only while
/// that subscription is active.
class VrFrameQualityMonitor with WidgetsBindingObserver {
  VrFrameQualityMonitor({
    required this.policy,
    required this.onPressure,
    Future<int?> Function()? readThermalStatus,
    Future<double?> Function()? readThermalHeadroom,
    void Function(int targetBudgetUs)? onPerformanceHintTarget,
    void Function(int actualWorkUs)? onPerformanceHintWork,
    this.onRecovery,
    WidgetsBinding? binding,
    int Function()? clockMicroseconds,
  }) : _binding = binding ?? WidgetsBinding.instance,
       // ignore: prefer_initializing_formals
       _readThermalStatus = readThermalStatus,
       // ignore: prefer_initializing_formals
       _readThermalHeadroom = readThermalHeadroom,
       // ignore: prefer_initializing_formals
       _onPerformanceHintTarget = onPerformanceHintTarget,
       // ignore: prefer_initializing_formals
       _onPerformanceHintWork = onPerformanceHintWork,
       // ignore: prefer_initializing_formals
       _clockMicroseconds = clockMicroseconds {
    _binding.addObserver(this);
  }

  final VrFrameQualityPolicy policy;
  final VoidCallback onPressure;
  final VoidCallback? onRecovery;
  final WidgetsBinding _binding;
  final int Function()? _clockMicroseconds;
  bool _active = false;
  bool _listening = false;
  bool _disposed = false;
  AppLifecycleState? _lifecycle;
  late final TimingsCallback _callback = _recordTimings;

  static const _thermalPollInterval = 10 * Duration.microsecondsPerSecond;
  static const _coolReadingMaxGap = 15 * Duration.microsecondsPerSecond;
  static const _coolPeriod = 30 * Duration.microsecondsPerSecond;
  // ADPF predictive headroom allows faster, accurate recovery (15 s) when
  // `thermalHeadroom <= 0.78`, avoiding getting trapped at `low` on flagships
  // reporting benign `THERMAL_STATUS_LIGHT` (status 1).
  static const _adpfCoolPeriod = 15 * Duration.microsecondsPerSecond;
  static const _adpfRecoveryHeadroomMax = 0.78;
  static const _adpfPressureHeadroomMin = 0.95;
  static const _frameTimingMaxAge = 3 * Duration.microsecondsPerSecond;

  Future<int?> Function()? _readThermalStatus;
  Future<double?> Function()? _readThermalHeadroom;
  void Function(int targetBudgetUs)? _onPerformanceHintTarget;
  void Function(int actualWorkUs)? _onPerformanceHintWork;
  int? _lastHintTargetUs;
  int _lastHintReportUs = 0;
  Timer? _thermalPollTimer;
  bool _thermalPollInFlight = false;
  int _thermalGeneration = 0;
  int? _lastPollStart;
  int? _coolSince;
  int? _lastCoolReading;
  int? _lastFrameTiming;
  int? _recoveryFramesStart;
  int _healthyFrames = 0;

  bool get isListening => _listening;

  // Flutter's native engine uses the Dart timeline clock for frame phases.
  int _nowMicroseconds() => _clockMicroseconds?.call() ?? Timeline.now;

  /// Changes the source of fresh Android-style thermal severity samples.
  /// Status 0 can support recovery, 3 or higher requests a reduction, and
  /// other or unavailable readings leave the frame-based policy in control.
  void setThermalStatusReader(Future<int?> Function()? reader) {
    if (_disposed || _readThermalStatus == reader) return;
    _readThermalStatus = reader;
    resetThermalEvidence();
    _cancelThermalPollTimer();
    _scheduleThermalPoll();
  }

  /// Changes the source of Android ADPF predictive thermal headroom (`0.0..1.0+`).
  /// When provided, `<= 0.78` unlocks recovery even under benign `LIGHT`
  /// thermal status (`1`) and `>= 0.95` steps down proactively before OS throttling.
  void setThermalHeadroomReader(Future<double?> Function()? reader) {
    if (_disposed || _readThermalHeadroom == reader) return;
    _readThermalHeadroom = reader;
    resetThermalEvidence();
    _cancelThermalPollTimer();
    _scheduleThermalPoll();
  }

  /// Connects optional Android ADPF `PerformanceHintManager` callbacks.
  void setPerformanceHintCallbacks({
    void Function(int targetBudgetUs)? onTarget,
    void Function(int actualWorkUs)? onWork,
  }) {
    if (_disposed) return;
    _onPerformanceHintTarget = onTarget;
    _onPerformanceHintWork = onWork;
    _lastHintTargetUs = null;
    if (_listening) _syncPerformanceHintTarget();
  }

  void _syncPerformanceHintTarget() {
    final cb = _onPerformanceHintTarget;
    if (cb == null) return;
    final desired = _listening ? policy.frameBudgetMicroseconds.round() : 0;
    if (_lastHintTargetUs == desired) return;
    _lastHintTargetUs = desired;
    cb(desired);
  }

  bool get _hasThermalReader =>
      _readThermalStatus != null || _readThermalHeadroom != null;

  /// Clears recovery evidence for a scene, quality, or refresh-rate change.
  /// An outstanding result becomes obsolete, but retains its polling slot
  /// until completion and still counts toward the minimum poll interval.
  void resetThermalEvidence() {
    _thermalGeneration++;
    _coolSince = null;
    _lastCoolReading = null;
    _lastFrameTiming = null;
    _recoveryFramesStart =
        _listening && _hasThermalReader && onRecovery != null
        ? _nowMicroseconds()
        : null;
    _healthyFrames = 0;
  }

  /// Resolves the scene's route and ticker visibility together. Non-opaque
  /// routes (dialogs, sheets) can leave the underlying route's ticker enabled;
  /// their timing pressure must not degrade the covered scene's quality.
  /// Call from didChangeDependencies so route changes refresh the subscription.
  void setActiveForContext(BuildContext context, {required bool enabled}) {
    setActive(
      enabled &&
          TickerMode.valuesOf(context).enabled &&
          (ModalRoute.isCurrentOf(context) ?? true),
    );
  }

  void setActive(bool active) {
    if (_disposed) return;
    _active = active;
    _syncSubscription();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycle = state;
    _syncSubscription();
  }

  void _syncSubscription() {
    final state = _lifecycle ?? _binding.lifecycleState;
    final listen =
        _active && (state == null || state == AppLifecycleState.resumed);
    if (listen == _listening) return;
    _listening = listen;
    policy.reset();
    resetThermalEvidence();
    if (listen) {
      _binding.addTimingsCallback(_callback);
      _syncPerformanceHintTarget();
      _scheduleThermalPoll();
    } else {
      _binding.removeTimingsCallback(_callback);
      _syncPerformanceHintTarget();
      _cancelThermalPollTimer();
    }
  }

  void _cancelThermalPollTimer() {
    _thermalPollTimer?.cancel();
    _thermalPollTimer = null;
  }

  void _scheduleThermalPoll() {
    if (!_listening ||
        _disposed ||
        !_hasThermalReader ||
        _thermalPollInFlight ||
        _thermalPollTimer != null) {
      return;
    }
    final lastStart = _lastPollStart;
    final remaining = lastStart == null
        ? 0
        : lastStart + _thermalPollInterval - _nowMicroseconds();
    _thermalPollTimer = Timer(
      remaining > 0 ? Duration(microseconds: remaining) : Duration.zero,
      () => unawaited(_pollThermalStatus()),
    );
  }

  Future<void> _pollThermalStatus() async {
    _thermalPollTimer = null;
    final statusReader = _readThermalStatus;
    final headroomReader = _readThermalHeadroom;
    if (!_listening ||
        _disposed ||
        (statusReader == null && headroomReader == null) ||
        _thermalPollInFlight)
      return;
    final generation = _thermalGeneration;
    final startedAt = _nowMicroseconds();
    _lastPollStart = startedAt;
    _thermalPollInFlight = true;
    try {
      int? status;
      double? headroom;
      if (statusReader != null) {
        try {
          status = await statusReader();
        } catch (_) {
          // A failing or unavailable platform source supplies no cool evidence.
        }
      }
      if (headroomReader != null) {
        try {
          headroom = await headroomReader();
        } catch (_) {}
      }
      if (!_listening || _disposed || generation != _thermalGeneration) return;
      final now = _nowMicroseconds();
      if (now - startedAt > _thermalPollInterval) {
        status = null;
        headroom = null;
      } else {
        if (status != null && (status < 0 || status > 6)) status = null;
        if (headroom != null && (!headroom.isFinite || headroom < 0.0)) {
          headroom = null;
        }
      }
      _applyThermalStatus(status, now, headroom: headroom);
    } finally {
      _thermalPollInFlight = false;
      _scheduleThermalPoll();
    }
  }

  void _applyThermalStatus(int? status, int now, {double? headroom}) {
    final severeStatus = status != null && status >= 3;
    final criticalHeadroom =
        headroom != null && headroom >= _adpfPressureHeadroomMin;
    if (severeStatus || criticalHeadroom) {
      _coolSince = null;
      _lastCoolReading = null;
      resetThermalEvidence();
      policy.reset();
      onPressure();
      return;
    }
    final adpfCool =
        headroom != null &&
        headroom <= _adpfRecoveryHeadroomMax &&
        (status == null || status <= 1);
    final statusCool = headroom == null && status == 0;
    if (!adpfCool && !statusCool) {
      _coolSince = null;
      _lastCoolReading = null;
      return;
    }
    final recover = onRecovery;
    if (recover == null) return;
    final lastCool = _lastCoolReading;
    if (lastCool == null || now - lastCool > _coolReadingMaxGap) {
      _coolSince = now;
    }
    _lastCoolReading = now;
    final requiredCoolPeriod = adpfCool ? _adpfCoolPeriod : _coolPeriod;
    final lastFrame = _lastFrameTiming;
    if (now - _coolSince! >= requiredCoolPeriod &&
        lastFrame != null &&
        now - lastFrame <= _frameTimingMaxAge &&
        _healthyFrames >= policy.windowFrames) {
      resetThermalEvidence();
      policy.reset();
      recover();
    }
  }

  void _recordTimings(List<FrameTiming> timings) {
    if (!_listening || _disposed) return;
    final recoveryStart = _recoveryFramesStart;
    final trackRecovery = recoveryStart != null;
    final now = trackRecovery ? _nowMicroseconds() : 0;
    final lastFrame = _lastFrameTiming;
    if (trackRecovery &&
        (lastFrame == null || now - lastFrame > _frameTimingMaxAge)) {
      _healthyFrames = 0;
    }
    final recoveryBudget = trackRecovery
        ? policy.frameBudgetMicroseconds * .7
        : 0.0;
    final hintWorkCb = _onPerformanceHintWork;
    int maxStageWorkUs = 0;
    for (final timing in timings) {
      final build = timing.buildDuration.inMicroseconds;
      final raster = timing.rasterDuration.inMicroseconds;
      final stageMax = build > raster ? build : raster;
      if (stageMax > maxStageWorkUs) maxStageWorkUs = stageMax;
      if (recoveryStart != null) {
        _recordRecoveryFrame(
          timing,
          build: build,
          raster: raster,
          budget: recoveryBudget,
          now: now,
          recoveryStart: recoveryStart,
        );
      }
      if (policy.record(buildMicroseconds: build, rasterMicroseconds: raster)) {
        resetThermalEvidence();
        onPressure();
        // A batch describes the previous quality. Never take multiple steps
        // from that batch before a newly rendered tier can be measured.
        return;
      }
    }
    // Report peak UI/raster stage work to Android ADPF PerformanceHintManager
    // at most every ~250 ms so the OS scheduler pins big cores without channel spam.
    if (hintWorkCb != null && maxStageWorkUs > 0) {
      final reportNow = _nowMicroseconds();
      if (reportNow - _lastHintReportUs >= 250000) {
        _lastHintReportUs = reportNow;
        _syncPerformanceHintTarget();
        hintWorkCb(maxStageWorkUs);
      }
    }
  }

  void _recordRecoveryFrame(
    FrameTiming timing, {
    required int build,
    required int raster,
    required double budget,
    required int now,
    required int recoveryStart,
  }) {
    final buildStart = timing.timestampInMicroseconds(FramePhase.buildStart);
    final rasterFinish = timing.timestampInMicroseconds(
      FramePhase.rasterFinish,
    );
    final previous = _lastFrameTiming;
    // Engine batches may arrive after a transition or in a later frame window.
    if (buildStart <= 0 ||
        buildStart < recoveryStart ||
        rasterFinish < buildStart ||
        rasterFinish > now ||
        now - rasterFinish > _frameTimingMaxAge ||
        (previous != null && rasterFinish <= previous)) {
      return;
    }

    if (previous != null && rasterFinish - previous > _frameTimingMaxAge) {
      _healthyFrames = 0;
    }
    _lastFrameTiming = rasterFinish;
    if (build >= 0 && raster >= 0 && build < budget && raster < budget) {
      if (_healthyFrames < policy.windowFrames) _healthyFrames++;
    } else {
      _healthyFrames = 0;
    }
  }

  void dispose() {
    if (_disposed) return;
    setActive(false);
    _disposed = true;
    _binding.removeObserver(this);
  }
}
