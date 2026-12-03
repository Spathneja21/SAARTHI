import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../theme/palette.dart';

/// A day/night switch: a sun knob that springs across and becomes a moon.
///
/// Ported from the Uiverse "toggle-slot" design (by JkHuger). Every size is in
/// [em] units, as in the original, so the proportions hold at any scale; the
/// original's `font-size: 10px` corresponds to `em: 10`.
///
/// Light: white slot, the knob on the left as a sun (cream with an amber
/// ring), a small tilted sun on the right. Dark: slate slot, the knob on the
/// right as a moon (slate with a white ring), a moon icon on the left. The
/// knob and icons travel on the original's overshooting curves, so the switch
/// lands with a small bounce.
class ThemeToggle extends StatelessWidget {
  const ThemeToggle({
    super.key,
    required this.isDark,
    required this.onChanged,
    this.em = 8,
  });

  final bool isDark;
  final ValueChanged<bool> onChanged;

  /// The size unit; the slot is 7em × 3.5em.
  final double em;

  // Colours and motion taken from the original CSS.
  static const _slotLight = Colors.white;
  static const _slotDark = Color(0xFF2D3445); // Palette.nightSurface
  static const _sunFill = Palette.cream;
  static const _sunRing = Color(0xFFFFBB52);
  static const _moonFill = Color(0xFF485367);
  static const _moonRing = Colors.white;

  static const _colorDuration = Duration(milliseconds: 250);
  static const _moveDuration = Duration(milliseconds: 500);
  static const _fadeDuration = Duration(milliseconds: 150);

  /// `cubic-bezier(.26,2,.46,.71)` — overshoots, then settles.
  static const _springCurve = Cubic(0.26, 2, 0.46, 0.71);

  /// `cubic-bezier(.26,2.5,.46,.71)` — the moon's slightly bigger bounce.
  static const _moonCurve = Cubic(0.26, 2.5, 0.46, 0.71);

  @override
  Widget build(BuildContext context) {
    final slotW = 7 * em;
    final slotH = 3.5 * em;
    final knob = 3 * em;
    final icon = 1.7 * em;
    final iconTop = (slotH - icon) / 2;
    // The empty half of the slot, whichever side the knob is not on.
    final rightHalfIcon = slotW - 1.1 * em - icon;
    final leftHalfIcon = 1.1 * em;

    return Semantics(
      toggled: isDark,
      label: 'Dark mode',
      button: true,
      child: Tooltip(
        message: isDark ? 'Switch to light mode' : 'Switch to dark mode',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onChanged(!isDark),
          // Pads the 28pt-high slot up to a comfortable tap target.
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: em, horizontal: em * 0.5),
            child: AnimatedContainer(
              duration: _colorDuration,
              width: slotW,
              height: slotH,
              decoration: ShapeDecoration(
                color: isDark ? _slotDark : _slotLight,
                shape: const StadiumBorder(),
                shadows: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.08),
                    blurRadius: 6,
                    offset: const Offset(0, 1),
                  ),
                ],
              ),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  // Icons are clipped to the pill. Their overshooting curves
                  // (the moon's especially) would otherwise fling them well
                  // outside the slot mid-bounce; the knob stays unclipped,
                  // since its ~1pt overshoot is the spring the design wants.
                  ClipPath(
                    clipper: const ShapeBorderClipper(shape: StadiumBorder()),
                    child: SizedBox(
                      width: slotW,
                      height: slotH,
                      child: Stack(
                        children: [
                          // Sun: rests in the right half, drifts right and fades out
                          // as the slot turns dark.
                          AnimatedPositioned(
                            duration: _moveDuration,
                            curve: _springCurve,
                            left: isDark ? rightHalfIcon + em : rightHalfIcon,
                            top: iconTop,
                            child: AnimatedOpacity(
                              duration: _fadeDuration,
                              opacity: isDark ? 0 : 1,
                              child: AnimatedRotation(
                                duration: _moveDuration,
                                curve: _springCurve,
                                turns: isDark ? 0 : 15 / 360,
                                child: Icon(
                                  CupertinoIcons.sun_max,
                                  size: icon,
                                  color: _sunRing,
                                ),
                              ),
                            ),
                          ),
                          // Moon: waits off to the right, springs into the left half.
                          AnimatedPositioned(
                            duration: _moveDuration,
                            curve: _moonCurve,
                            left: isDark ? leftHalfIcon : leftHalfIcon + 9 * em,
                            top: iconTop,
                            child: AnimatedOpacity(
                              duration: _fadeDuration,
                              opacity: isDark ? 1 : 0,
                              child: AnimatedRotation(
                                duration: _moveDuration,
                                curve: _moonCurve,
                                turns: isDark ? -15 / 360 : 0,
                                child: Icon(
                                  CupertinoIcons.moon,
                                  size: icon,
                                  color: _moonRing,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  // The knob. The CSS draws its ring as an inset shadow; an
                  // inside-aligned border paints the same band.
                  AnimatedPositioned(
                    duration: _moveDuration,
                    curve: _springCurve,
                    left: isDark ? 3.65 * em : 0.3 * em,
                    top: 0.25 * em,
                    child: AnimatedContainer(
                      duration: _colorDuration,
                      width: knob,
                      height: knob,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isDark ? _moonFill : _sunFill,
                        border: Border.all(
                          color: isDark ? _moonRing : _sunRing,
                          width: 0.75 * em,
                          strokeAlign: BorderSide.strokeAlignInside,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
