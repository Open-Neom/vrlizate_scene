import 'dart:async';
import 'package:flutter/widgets.dart';

import '../src/vr_hand_laser.dart';
import 'package:vrlizate_commons/vrlizate_commons.dart' show VrSintReactiveMixin;

typedef _Cursor = ({Offset? first, Offset? second, bool down});

/// A dialog can be a sibling of the scene's navigator route. Associate its
/// display-only cursor with that Flutter view until the dialog is removed.
class VrHandMenuCursors extends ChangeNotifier with VrSintReactiveMixin {
  Route<dynamic>? sourceRoute;
  bool accepts(Route<dynamic>? route) =>
      sourceRoute == null || identical(sourceRoute, route);

  static final _views = <int, VrHandMenuCursors>{};
  static VrHandMenuCursors? forView(int viewId) => _views[viewId];

  final _panelKeys = [GlobalKey(), GlobalKey()];

  final _hands = List<_Cursor?>.filled(2, null);
  final _stamps = List<int?>.filled(2, null);
  final _expiry = List<Timer?>.filled(2, null);

  bool update(
    bool right,
    int stamp,
    Offset? first,
    Offset? second,
    double strength,
  ) {
    final i = right ? 1 : 0;
    if (stamp < (_stamps[i] ?? -1)) return false;
    if (stamp < 0 || (first == null && second == null)) {
      clear(right);
      return false;
    }
    if (_stamps[i] != stamp) {
      _stamps[i] = stamp;
      _expiry[i]?.cancel();
      _expiry[i] = Timer(const Duration(milliseconds: 250), () => clear(right));
    } else if (_hands[i] == null) {
      return false; // A frozen capture cannot revive an expired cursor.
    }
    // The two HUD panels already apply optical inset and depth disparity.
    // Transfer a single panel-local target through their actual transforms.
    // The same locations are used for hit testing and both painted reticles.
    if (first != null && second != null) {
      final left = _panelKeys[0].currentContext?.findRenderObject();
      final rightPanel = _panelKeys[1].currentContext?.findRenderObject();
      if (left is RenderBox &&
          left.hasSize &&
          !left.size.isEmpty &&
          rightPanel is RenderBox &&
          rightPanel.hasSize &&
          !rightPanel.size.isEmpty) {
        final p = left.globalToLocal(first);
        second = rightPanel.localToGlobal(
          Offset(
            p.dx * rightPanel.size.width / left.size.width,
            p.dy * rightPanel.size.height / left.size.height,
          ),
        );
      }
    }
    final down =
        strength >=
        (_hands[i]?.down == true
            ? VrHandLaserAim.openStrength
            : VrHandLaserAim.closeStrength);
    final next = (first: first, second: second, down: down);
    if (next != _hands[i]) {
      _hands[i] = next;
      notifyListeners();
    }
    return down;
  }

  List<Offset?> positions(bool right) {
    final hand = _hands[right ? 1 : 0];
    return [hand?.first, hand?.second];
  }

  void clear(bool right) {
    final i = right ? 1 : 0;
    _expiry[i]?.cancel();
    if (_hands[i] == null) return;
    _hands[i] = null;
    notifyListeners();
  }

  @override
  void dispose() {
    for (final timer in _expiry) {
      timer?.cancel();
    }
    super.dispose();
  }
}

class VrHandMenuCursorOverlay extends StatefulWidget {
  const VrHandMenuCursorOverlay({
    super.key,
    required this.child,
    this.sourceRoute,
  });
  final Widget child;
  final Route<dynamic>? sourceRoute;

  /// Attach to each rendered copy of a stereo menu's panel surface.
  static Key? eyeKey(BuildContext context, int eye) => context
      .dependOnInheritedWidgetOfExactType<_MenuCursorScope>()
      ?.cursors
      ._panelKeys[eye];

  @override
  State<VrHandMenuCursorOverlay> createState() =>
      _VrHandMenuCursorOverlayState();
}

class _MenuCursorScope extends InheritedWidget {
  const _MenuCursorScope({required this.cursors, required super.child});
  final VrHandMenuCursors cursors;
  @override
  bool updateShouldNotify(_MenuCursorScope oldWidget) =>
      cursors != oldWidget.cursors;
}

class _VrHandMenuCursorOverlayState extends State<VrHandMenuCursorOverlay> {
  final cursors = VrHandMenuCursors();
  final _canvasKey = GlobalKey();
  int? _viewId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final id = View.of(context).viewId;
    if (_viewId == id) return;
    _unregister();
    _viewId = id;
    cursors.sourceRoute = widget.sourceRoute;
    VrHandMenuCursors._views[id] = cursors;
  }

  void _unregister() {
    if (VrHandMenuCursors._views[_viewId] == cursors) {
      VrHandMenuCursors._views.remove(_viewId);
    }
  }

  @override
  void dispose() {
    _unregister();
    cursors.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    key: const ValueKey('vrl_hand_menu_cursor_overlay'),
    fit: StackFit.expand,
    children: [
      _MenuCursorScope(cursors: cursors, child: widget.child),
      IgnorePointer(
        child: RepaintBoundary(
          key: const ValueKey('vrl_hand_menu_cursor_canvas'),
          child: CustomPaint(
            key: _canvasKey,
            painter: _MenuCursorPainter(cursors, _canvasKey),
          ),
        ),
      ),
    ],
  );
}

class _MenuCursorPainter extends CustomPainter {
  _MenuCursorPainter(this.cursors, this.canvasKey) : super(repaint: cursors);
  final VrHandMenuCursors cursors;
  final GlobalKey canvasKey;

  @override
  void paint(Canvas canvas, Size size) {
    final box = canvasKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    for (final hand in cursors._hands.nonNulls) {
      final paint = Paint()..style = PaintingStyle.stroke;
      for (final global in [hand.first, hand.second].nonNulls) {
        final point = box.globalToLocal(global);
        if (!(Offset.zero & size).contains(point)) continue;
        final radius = hand.down ? 7.0 : 9.0;
        canvas.drawCircle(
          point,
          radius,
          paint
            ..strokeWidth = 3.5
            ..color = const Color(0xBB071218),
        );
        canvas.drawCircle(
          point,
          radius,
          paint
            ..strokeWidth = 1.8
            ..color = hand.down
                ? const Color(0xFFFFFFFF)
                : const Color(0xFF8BEFFF),
        );
        canvas.drawCircle(point, 2, Paint()..color = const Color(0xFFFFFFFF));
      }
    }
  }

  @override
  bool shouldRepaint(_MenuCursorPainter old) =>
      old.cursors != cursors || old.canvasKey != canvasKey;
}
