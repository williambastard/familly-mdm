import 'package:material_ui/material_ui.dart';

import 'palette.dart';

/// The sky and the character are decorative. Text stays in a separate,
/// unconstrained column so that larger type can increase the height.
class KidSky extends StatelessWidget {
  const KidSky({
    super.key,
    required this.child,
    this.footer,
    this.sleepy = false,
  });

  final Widget child;
  final Widget? footer;
  final bool sleepy;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(28),
    child: ColoredBox(
      color: const Color(0xfff8fcff),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, box) {
              final width = (box.maxWidth * .32).clamp(84.0, 144.0);
              final room = box.maxWidth - width - 44;
              final stacked =
                  room < MediaQuery.textScalerOf(context).scale(16) * 9;
              final fox = FoxMascot(size: stacked ? 80 : width, sleepy: sleepy);
              return DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: sleepy
                        ? const [Color(0xffebe6ff), Color(0xffb5c5ff)]
                        : const [Color(0xffd5f3ff), Color(0xff8ad9ff)],
                  ),
                ),
                child: CustomPaint(
                  painter: const _Clouds(),
                  child: Stack(
                    alignment: Alignment.centerRight,
                    children: [
                      ConstrainedBox(
                        constraints: BoxConstraints(minHeight: width + 24),
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(
                            20,
                            stacked ? 12 : 20,
                            stacked ? 20 : width + 24,
                            24,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (stacked) ...[
                                Center(child: fox),
                                const SizedBox(height: 8),
                              ],
                              child,
                            ],
                          ),
                        ),
                      ),
                      if (!stacked)
                        Positioned(right: 12, bottom: 12, child: fox),
                    ],
                  ),
                ),
              );
            },
          ),
          if (footer != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
              child: footer,
            ),
        ],
      ),
    ),
  );
}

class _Clouds extends CustomPainter {
  const _Clouds();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = const Color(0x66ffffff);
    final w = size.width;
    final h = size.height;
    canvas.drawCircle(Offset(w, 6), 48, paint);
    canvas.drawCircle(Offset(w - 43, -9), 28, paint);
    canvas.drawCircle(Offset(w - 70, -12), 21, paint);
    canvas.drawCircle(Offset(-6, h), 29, paint);
    canvas.drawCircle(Offset(23, h), 15, paint);
    paint.color = const Color(0xfff8fcff);
    canvas.drawPath(
      Path()
        ..moveTo(0, h)
        ..quadraticBezierTo(w * .13, h - 10, w * .37, h - 4)
        ..quadraticBezierTo(w * .6, h + 1, w * .72, h - 10)
        ..quadraticBezierTo(w - 80, h - 17, w - 62, h - 10)
        ..quadraticBezierTo(w - 43, h - 32, w - 22, h - 18)
        ..quadraticBezierTo(w - 12, h - 39, w, h - 35)
        ..lineTo(w, h)
        ..close(),
      paint,
    );
  }

  @override
  bool shouldRepaint(_Clouds oldDelegate) => false;
}

class FoxMascot extends StatelessWidget {
  const FoxMascot({super.key, this.size = 100, this.sleepy = false});
  final double size;
  final bool sleepy;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(size: Size.square(size), painter: _FoxPainter(sleepy)),
  );
}

/// Draw the fox in a fixed 160-unit square, independently of screen density.
class _FoxPainter extends CustomPainter {
  const _FoxPainter(this.sleepy);
  final bool sleepy;

  @override
  void paint(Canvas canvas, Size size) {
    const cream = Color(0xfffff7df);
    const fur = Color(0xffff8c39);
    const shade = Color(0xffe96932);
    const dark = Color(0xff392c46);
    final paint = Paint();
    void fill(Path path, Color color) =>
        canvas.drawPath(path, paint..color = color);
    void oval(double x, double y, double rx, double ry, Color color) =>
        canvas.drawOval(
          Rect.fromCenter(center: Offset(x, y), width: rx * 2, height: ry * 2),
          paint..color = color,
        );
    void line(Path path, Color color, double width) => canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..strokeWidth = width
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    void sparkle(double x, double y, double radius, Color color) {
      final r = radius;
      fill(
        Path()
          ..moveTo(x, y - r)
          ..quadraticBezierTo(x + r * .18, y - r * .16, x + r * .85, y)
          ..quadraticBezierTo(x + r * .18, y + r * .16, x, y + r)
          ..quadraticBezierTo(x - r * .18, y + r * .16, x - r * .85, y)
          ..quadraticBezierTo(x - r * .18, y - r * .16, x, y - r),
        color,
      );
    }

    void mirrored(void Function() draw) {
      draw();
      canvas.save();
      canvas.translate(148, 0);
      canvas.scale(-1, 1);
      draw();
      canvas.restore();
    }

    canvas.save();
    canvas.scale(size.width / 160);
    oval(83, 147, 63, 8, const Color(0x244350a2));

    // The white tip of the tail curls up behind the scarf.
    fill(
      Path()
        ..moveTo(90, 141)
        ..cubicTo(143, 161, 162, 112, 144, 88)
        ..cubicTo(133, 111, 102, 97, 90, 141),
      shade,
    );
    fill(
      Path()
        ..moveTo(98, 135)
        ..cubicTo(131, 146, 159, 115, 144, 88)
        ..cubicTo(133, 111, 102, 97, 98, 135),
      fur,
    );
    fill(
      Path()
        ..moveTo(125, 103)
        ..quadraticBezierTo(139, 100, 144, 88)
        ..quadraticBezierTo(154, 101, 147, 118)
        ..lineTo(141, 112)
        ..lineTo(137, 116)
        ..lineTo(134, 109)
        ..lineTo(130, 112)
        ..close(),
      cream,
    );
    oval(74, 119, 38, 30, shade);
    oval(74, 119, 34, 29, fur);
    oval(74, 128, 22, 19, cream);
    mirrored(() {
      oval(49, 141, 16, 9, shade);
      oval(49, 139, 15, 8, fur);
      oval(47, 141, 10, 6, cream);
    });
    fill(
      Path()
        ..moveTo(86, 103)
        ..quadraticBezierTo(110, 106, 119, 129)
        ..lineTo(102, 132)
        ..quadraticBezierTo(98, 119, 83, 115)
        ..close(),
      indigo,
    );
    line(
      Path()
        ..moveTo(103, 125)
        ..lineTo(114, 122),
      const Color(0xffffda61),
      4,
    );
    oval(74, 107, 34, 11, indigo);
    oval(74, 103, 34, 10, const Color(0xff7367e7));
    oval(74, 112, 6, 6, kidGold);
    oval(72, 110, 2, 2, cream);
    // Ears, face and the three little tufts on the forehead.
    canvas.save();
    canvas.translate(74, 70);
    canvas.rotate(sleepy ? .105 : -.075);
    canvas.translate(-74, -70);
    mirrored(() {
      fill(
        Path()
          ..moveTo(23, 59)
          ..quadraticBezierTo(12, 21, 24, 9)
          ..quadraticBezierTo(43, 11, 57, 38)
          ..close(),
        shade,
      );
      fill(
        Path()
          ..moveTo(23, 54)
          ..quadraticBezierTo(15, 21, 24, 9)
          ..quadraticBezierTo(45, 11, 57, 37)
          ..close(),
        fur,
      );
      fill(
        Path()
          ..moveTo(28, 48)
          ..quadraticBezierTo(23, 27, 27, 21)
          ..quadraticBezierTo(40, 26, 45, 38)
          ..close(),
        const Color(0xffb94545),
      );
      fill(
        Path()
          ..moveTo(29, 48)
          ..lineTo(29, 36)
          ..lineTo(34, 40)
          ..lineTo(34, 32)
          ..lineTo(43, 39)
          ..close(),
        const Color(0xffffb29d),
      );
    });
    fill(
      Path()
        ..moveTo(16, 71)
        ..cubicTo(17, 47, 38, 25, 66, 26)
        ..lineTo(61, 20)
        ..quadraticBezierTo(70, 18, 75, 24)
        ..lineTo(75, 16)
        ..quadraticBezierTo(83, 17, 88, 26)
        ..cubicTo(117, 31, 130, 50, 132, 71)
        ..lineTo(138, 78)
        ..quadraticBezierTo(126, 110, 74, 110)
        ..quadraticBezierTo(22, 110, 10, 78)
        ..close(),
      fur,
    );
    fill(
      Path()
        ..moveTo(10, 78)
        ..quadraticBezierTo(21, 62, 43, 69)
        ..cubicTo(61, 75, 65, 84, 74, 82)
        ..cubicTo(83, 84, 87, 75, 105, 69)
        ..quadraticBezierTo(127, 62, 138, 78)
        ..quadraticBezierTo(125, 110, 74, 110)
        ..quadraticBezierTo(23, 110, 10, 78),
      cream,
    );
    mirrored(() {
      oval(34, 84, 8, 4, const Color(0xffffab92));
      if (sleepy) {
        line(
          Path()
            ..moveTo(39, 70)
            ..quadraticBezierTo(47, 80, 55, 70),
          dark,
          4,
        );
      } else {
        oval(48, 68, 7.3, 9.3, dark);
        oval(46, 65, 2.7, 2.7, Colors.white);
        oval(50, 72, 1.3, 1.3, Colors.white);
        line(
          Path()
            ..moveTo(44, 51)
            ..quadraticBezierTo(47, 48, 51, 49),
          cream,
          3.8,
        );
      }
    });
    if (!sleepy) {
      fill(
        Path()
          ..moveTo(64, 87)
          ..quadraticBezierTo(75, 91, 84, 87)
          ..cubicTo(83, 103, 66, 104, 64, 87),
        dark,
      );
      oval(74, 96, 5, 2.6, const Color(0xffff8290));
    }
    line(
      Path()
        ..moveTo(63, 86)
        ..quadraticBezierTo(67, 92, 74, 85)
        ..quadraticBezierTo(81, 92, 85, 86),
      dark,
      2.8,
    );
    fill(
      Path()
        ..moveTo(66, 79)
        ..cubicTo(67, 75, 81, 75, 82, 79)
        ..quadraticBezierTo(82, 84, 74, 86)
        ..quadraticBezierTo(66, 84, 66, 79),
      dark,
    );
    canvas.restore();
    if (sleepy) {
      oval(34, 126, 12, 10, fur);
      oval(29, 133, 11, 7, cream);
      for (final (x, y, r) in [(116.0, 18.0, 5.0), (136.0, 8.0, 7.0)]) {
        line(
          Path()
            ..moveTo(x - r, y - r)
            ..lineTo(x + r, y - r)
            ..lineTo(x - r, y + r)
            ..lineTo(x + r, y + r),
          indigo,
          3,
        );
      }
    } else {
      line(
        Path()
          ..moveTo(44, 122)
          ..quadraticBezierTo(24, 125, 18, 104),
        fur,
        16,
      );
      oval(17, 104, 10, 10, cream);
      oval(17, 106, 4, 3.8, const Color(0xffef956d));
      sparkle(11, 39, 9, Colors.white);
      sparkle(144, 26, 12, kidGold);
    }
    sparkle(141, 55, 6, Colors.white);
    sparkle(28, 12, 4, Colors.white);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_FoxPainter oldDelegate) => sleepy != oldDelegate.sleepy;
}

/// A child without an Android timer gets the same character and a short
/// explanation of what this phone can do, with no fictitious time allowance.
class KidWelcome extends StatelessWidget {
  const KidWelcome({
    super.key,
    required this.ios,
    required this.managedPlay,
    required this.online,
  });

  final bool ios;
  final bool managedPlay;
  final bool online;

  @override
  Widget build(BuildContext context) => KidSky(
    footer: Row(
      children: [
        const Icon(Icons.info_outline_rounded, color: indigo, size: 18),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            managedPlay ? 'Managed Google Play' : 'Mode limité',
            style: const TextStyle(color: ink, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Une nouvelle appli ?',
          style: TextStyle(
            fontWeight: FontWeight.w900,
            fontSize: 21,
            height: 1.15,
            color: ink,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          managedPlay
              ? online
                    ? 'Quand ton parent dit oui, touche « Installer » dans le Play Store.'
                    : 'Demande à ton parent de relier ce téléphone au relais familial.'
              : ios
              ? 'Envoie le lien à ton parent. Sa réponse arrivera ici.'
              : 'Demande l’avis de ton parent. Ce mode ne bloque pas les installations.',
          style: const TextStyle(
            color: ink,
            height: 1.35,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    ),
  );
}

enum KidTileColor {
  honey(Color(0xffffefbf), Color(0xffffd260), Color(0xff823e11)),
  lagoon(Color(0xffd5f7ea), Color(0xff79e0bc), Color(0xff135548)),
  violet(kidLilac, Color(0xffc4b8ff), Color(0xff463696)),
  peach(Color(0xffffe5db), Color(0xffffad93), Color(0xff872e28));

  const KidTileColor(this.surface, this.sticker, this.icon);
  final Color surface;
  final Color sticker;
  final Color icon;
}

class KidTile extends StatelessWidget {
  const KidTile({
    super.key,
    required this.title,
    required this.detail,
    required this.icon,
    required this.onTap,
    required this.color,
    this.unread,
  });

  final String title;
  final String detail;
  final IconData icon;
  final VoidCallback onTap;
  final KidTileColor color;
  final int? unread;

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 360;
    final scaled = MediaQuery.textScalerOf(context).scale(16) > 20;
    final radius = BorderRadius.circular(23);
    final sticker = Badge.count(
      count: unread ?? 0,
      isLabelVisible: (unread ?? 0) > 0,
      backgroundColor: const Color(0xffb62548),
      child: Transform.rotate(
        angle: color.index.isOdd ? .08 : -.08,
        child: Container(
          width: compact ? 40 : 48,
          height: compact ? 40 : 48,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            color: color.sticker,
            border: Border.all(color: Colors.white, width: 2),
            boxShadow: [
              BoxShadow(
                color: color.icon.withValues(alpha: .13),
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Icon(icon, size: 26, color: color.icon),
        ),
      ),
    );
    final caption = Text(
      detail,
      maxLines: unread == null ? null : 2,
      overflow: unread == null ? null : TextOverflow.ellipsis,
      style: const TextStyle(
        fontSize: 14,
        height: 1.35,
        color: Color(0xff394968),
        fontWeight: FontWeight.w600,
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: color.surface,
        borderRadius: radius,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: Padding(
            padding: EdgeInsets.fromLTRB(compact ? 12 : 16, 16, 12, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    sticker,
                    SizedBox(width: compact ? 12 : 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: const TextStyle(
                              color: ink,
                              fontWeight: FontWeight.w900,
                              fontSize: 16.5,
                              letterSpacing: -.3,
                              height: 1.2,
                            ),
                          ),
                          if (!scaled) ...[const SizedBox(height: 6), caption],
                        ],
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: color.icon,
                      size: 22,
                    ),
                  ],
                ),
                if (scaled) ...[const SizedBox(height: 12), caption],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
