import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../avatar/saarthi_avatar.dart';

/// Where Enzo stands during onboarding.
enum EnzoSpot {
  /// Just past the right edge, out of sight: where he waits to peek in from.
  offstage,

  /// Half his head in from the right edge, tilted, watching the page.
  peek,

  /// Fully in, centred above the page's text, introducing himself.
  centre,

  /// Small in the top-right corner, keeping an eye on things.
  corner,
}

/// One Enzo for the whole onboarding flow, laid over the pages.
///
/// A single instance rather than one per page, so he carries across the flow
/// (peeks in on the name page, hops to the centre to introduce himself, then
/// settles in the corner) instead of popping in and out with each page. The
/// face comes from [controller]; this widget only places, sizes and tilts him.
class EnzoStage extends StatefulWidget {
  const EnzoStage({
    super.key,
    required this.spot,
    required this.controller,
    this.heroTag,
  });

  final EnzoSpot spot;
  final AvatarController controller;

  /// Lets him fly into the next screen (the "All set" screen) rather than
  /// disappear with this one.
  final Object? heroTag;

  /// Fraction of the stage's height where the text below a centred Enzo
  /// starts. Pages that show him centred lay their text out from here.
  static const double textTopFraction = 0.5;

  @override
  State<EnzoStage> createState() => _EnzoStageState();
}

class _EnzoStageState extends State<EnzoStage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _move = AnimationController(vsync: this);
  late EnzoSpot _from = widget.spot;
  Curve _curve = Curves.easeInOutCubic;

  @override
  void didUpdateWidget(covariant EnzoStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.spot == widget.spot) return;
    _from = oldWidget.spot;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final hop = widget.spot == EnzoSpot.centre;
    _curve = hop ? Curves.easeOutBack : Curves.easeInOutCubic;
    _move.duration = reduce
        ? Duration.zero
        : Duration(milliseconds: hop ? 360 : 420);
    _move.forward(from: 0);
  }

  @override
  void dispose() {
    _move.dispose();
    super.dispose();
  }

  _Pose _poseFor(EnzoSpot spot, Size area) {
    switch (spot) {
      case EnzoSpot.offstage:
        const size = 112.0;
        return _Pose(left: area.width + 12, top: area.height * 0.2, size: size);
      case EnzoSpot.peek:
        const size = 112.0;
        // A little under half of him shows, leaning in from the edge.
        return _Pose(
          left: area.width - size * 0.48,
          top: area.height * 0.2,
          size: size,
          roll: -0.21,
        );
      case EnzoSpot.centre:
        const size = 132.0;
        final height = SaarthiAvatar.heightFor(size);
        return _Pose(
          left: (area.width - size) / 2,
          top: area.height * EnzoStage.textTopFraction - height - 12,
          size: size,
        );
      case EnzoSpot.corner:
        const size = 56.0;
        return _Pose(left: area.width - size - 16, top: 2, size: size);
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final area = constraints.biggest;
        return AnimatedBuilder(
          animation: _move,
          builder: (context, _) {
            final from = _poseFor(_from, area);
            final to = _poseFor(widget.spot, area);
            // Before the first move (and once it ends) this is simply `to`.
            final t = _move.isAnimating ? _curve.transform(_move.value) : 1.0;
            final pose = _Pose.lerp(from, to, t);
            Widget enzo = SaarthiAvatar(
              size: pose.size,
              controller: widget.controller,
              semanticLabel: 'Enzo',
            );
            if (widget.heroTag != null) {
              enzo = Hero(tag: widget.heroTag!, child: enzo);
            }
            return Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: pose.left,
                  top: pose.top,
                  child: IgnorePointer(
                    child: Transform.rotate(angle: pose.roll, child: enzo),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _Pose {
  const _Pose({
    required this.left,
    required this.top,
    required this.size,
    this.roll = 0,
  });

  final double left, top, size, roll;

  static _Pose lerp(_Pose a, _Pose b, double t) => _Pose(
    left: _l(a.left, b.left, t),
    top: _l(a.top, b.top, t),
    // easeOutBack overshoots past 1; never let the size dip below a sliver.
    size: math.max(8, _l(a.size, b.size, t)),
    roll: _l(a.roll, b.roll, t),
  );

  static double _l(double a, double b, double t) => a + (b - a) * t;
}
