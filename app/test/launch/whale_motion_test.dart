import 'dart:ui';

import 'package:dsh_app/launch/brand_glyph.g.dart';
import 'package:dsh_app/launch/whale_motion.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const m = WhaleMotion.total;

  test('every part of the story ends by the total', () {
    final spans = [
      WhaleMotion.plate,
      WhaleMotion.gather,
      WhaleMotion.hop,
      WhaleMotion.water,
      WhaleMotion.under,
      WhaleMotion.wet,
      WhaleMotion.tuck,
      WhaleMotion.dorsalHide,
      WhaleMotion.flukeUnder,
      WhaleMotion.detailFade,
      WhaleMotion.curl,
      WhaleMotion.morph,
      WhaleMotion.morphCentre,
      WhaleMotion.become,
      WhaleMotion.bead,
      WhaleMotion.beadClear,
      WhaleMotion.waterNarrow,
      WhaleMotion.waterFade,
      WhaleMotion.settle,
      WhaleMotion.lineOut,
      WhaleMotion.sweep,
      WhaleMotion.sheen,
    ];
    for (final (a, b) in spans) {
      expect(a, lessThan(b));
      expect(b, lessThanOrEqualTo(m.inMilliseconds));
    }
    expect(WhaleMotion.letters + 5 * WhaleMotion.letterGap + 460, lessThan(m.inMilliseconds));
    expect(WhaleMotion.plop, lessThan(WhaleMotion.breach));
    expect(WhaleMotion.breach, lessThan(WhaleMotion.spout));
    expect(WhaleMotion.spout, lessThan(WhaleMotion.land));
    expect(WhaleMotion.land, lessThan(WhaleMotion.bead.$2));
    expect(WhaleMotion.tuck.$2, lessThanOrEqualTo(WhaleMotion.morph.$1));
    expect(WhaleMotion.morph.$2, WhaleMotion.land);
    expect(WhaleMotion.morphCentre.$2, WhaleMotion.land);
    expect(WhaleMotion.waterFade.$2, lessThanOrEqualTo(WhaleMotion.settle.$1 + 40));
  });

  test('a straight spine leaves the body as drawn', () {
    final spine = Spine(0, 0, 0);
    for (final (x, y) in [(150.0, 6.0), (-4.0, 3.0), (70.0, -30.0)]) {
      final p = spine.map(x, y);
      expect(p.dx, closeTo(x, 1e-6));
      expect(p.dy, closeTo(y, 1e-6));
    }
    expect(spine.angle(120), 0);
  });

  test('the leap: out of the water on the left, curled into the mark\'s pose where the mark is', () {
    final out = WhaleMotion.pose(WhaleMotion.breach - 60);
    expect(out.u, 0);
    expect(out.at, WhaleMotion.leapStart);
    expect(out.at.dy, greaterThan(WhaleMotion.waterY));
    expect(out.curl, 0);
    expect(out.tuck, 0);
    final landed = WhaleMotion.pose(WhaleMotion.land);
    expect(landed.curl, 1);
    expect(landed.tuck, 1);
    expect(landed.angle, closeTo(WhaleMotion.curlAngle, 1e-9));
    expect(landed.scale, closeTo(WhaleMotion.curlScale, 1e-9));
    final mark = WhaleMotion.markAt + const Offset(2, -4) + WhaleMotion.curlOffset;
    expect((landed.at - mark).distance, lessThan(0.01));
    final first = WhaleMotion.pose(WhaleMotion.breach - 40).at - out.at;
    final last = landed.at - WhaleMotion.pose(WhaleMotion.land - 20).at;
    expect(last.distance, lessThan(first.distance / 10));
    final top = WhaleMotion.pose(WhaleMotion.spout);
    expect(top.at.dy, lessThan(WhaleMotion.cy - WhaleMotion.icon));
    expect(WhaleMotion.spoutAt.at, top.blowhole().at);
  });

  test('the bead leaves the blowhole and lands on the prompt cursor', () {
    final blowhole = WhaleMotion.pose(WhaleMotion.bead.$1).blowhole();
    expect((WhaleMotion.beadAt(WhaleMotion.bead.$1) - blowhole.at).distance, lessThan(1e-6));
    expect((WhaleMotion.beadAt(WhaleMotion.bead.$2) - WhaleMotion.ballAt).distance, lessThan(1e-6));
    final cursor = BrandGlyph.primary.getBounds().center;
    expect(WhaleMotion.ballAt, WhaleMotion.grid(cursor.dx, cursor.dy));
    final mid = WhaleMotion.beadAt((WhaleMotion.bead.$1 + WhaleMotion.bead.$2) / 2);
    expect(mid.dy, lessThan((blowhole.at.dy + WhaleMotion.ballAt.dy) / 2));
    expect(WhaleMotion.beadVelocity(WhaleMotion.bead.$2).dy, greaterThan(0));
  });

  test('the mark settles, and only moves under the bead once it has landed', () {
    expect(WhaleMotion.landScale(WhaleMotion.rest), 1);
    expect(WhaleMotion.landScale(WhaleMotion.total.inMilliseconds.toDouble()), closeTo(1, 1e-4));
    for (final f in [WhaleMotion.impact, WhaleMotion.catchTilt]) {
      expect(f(WhaleMotion.bead.$2), 0);
      expect(f(WhaleMotion.bead.$2 + 100), isNot(0));
      expect(f(WhaleMotion.total.inMilliseconds.toDouble()).abs(), lessThan(1e-4));
    }
    expect(WhaleMotion.seal(WhaleMotion.become.$1), 0);
    expect(WhaleMotion.seal((WhaleMotion.become.$1 + WhaleMotion.become.$2) / 2), closeTo(1, 1e-9));
    expect(WhaleMotion.seal(WhaleMotion.become.$2), 0);
  });

  test('the morph: both outlines sampled to the same points, the mark\'s on the mark', () {
    expect(WhaleMotion.whaleLoop, hasLength(164));
    expect(WhaleMotion.glyphLoop, hasLength(164));
    for (final point in BrandGlyph.arrowPoints) {
      expect(WhaleMotion.glyphLoop, contains(WhaleMotion.grid(point.dx, point.dy)));
    }
    expect(WhaleMotion.whaleLoop.first, (true, const Offset(-14, 1)));
    final bounds = BrandGlyph.arrow.getBounds();
    final box = Rect.fromPoints(
      WhaleMotion.grid(bounds.left, bounds.top),
      WhaleMotion.grid(bounds.right, bounds.bottom),
    ).inflate(0.001);
    for (var i = 0; i < WhaleMotion.glyphLoop.length; i++) {
      final p = WhaleMotion.glyphLoop[i];
      expect(box.contains(p), isTrue);
      expect((p - WhaleMotion.glyphLoop[(i + 1) % 164]).distance, greaterThan(0.2));
    }
  });

  test('the water spreads under the icon, then closes into the wordmark\'s line', () {
    expect(WhaleMotion.waterAt(0).grow, 0);
    final open = WhaleMotion.waterAt(WhaleMotion.water.$2);
    expect(open.half, closeTo(1.32 * WhaleMotion.icon, 1e-9));
    expect(open.fill, 1);
    final closed = WhaleMotion.waterAt(WhaleMotion.waterNarrow.$2);
    expect(closed.half, closeTo(54, 1e-9));
    expect(closed.amp, 0);
    expect(closed.fill, 0);
    expect(WhaleMotion.surfaceY(100, 3000, closed.amp, 500), closeTo(500, 1e-9));
  });

  test('the surface line rises from the water to sit under the wordmark, and goes', () {
    final water = WhaleMotion.waterline(2000, WhaleMotion.waterAt(2000));
    expect(water.y, WhaleMotion.waterY);
    expect(water.alpha, 1);
    final t = WhaleMotion.settle.$2;
    final lifted = WhaleMotion.waterline(t, WhaleMotion.waterAt(t));
    const y = WhaleMotion.cy - WhaleMotion.rise + (WhaleMotion.baseline + 5 - WhaleMotion.cy) * WhaleMotion.lockScale;
    expect(lifted.y, closeTo(y, 1e-9));
    expect(lifted.half, closeTo(54 * WhaleMotion.lockScale, 1e-9));
    final gone = WhaleMotion.lineOut.$2;
    expect(WhaleMotion.waterline(gone, WhaleMotion.waterAt(gone)).alpha, 0);
  });

  test('the surface lifts where the whale breaks through, and only the water does', () {
    const x = WhaleMotion.leapX + 6;
    final calm = WhaleMotion.surfaceY(x, WhaleMotion.breach - 600, 0);
    final lifted = WhaleMotion.surfaceY(x, WhaleMotion.breach + 25, 0);
    expect(calm, closeTo(WhaleMotion.waterY, 0.01));
    expect(lifted, closeTo(WhaleMotion.waterY - 9.5, 1e-9));
    expect(WhaleMotion.surfaceY(x, WhaleMotion.breach + 25, 0, 300), 300);
  });

  test('the shadow under the water dives and turns up toward the breach', () {
    final start = WhaleMotion.shadowAt(WhaleMotion.under.$1);
    final end = WhaleMotion.shadowAt(WhaleMotion.under.$2);
    expect(start.at, WhaleMotion.underPath.first);
    expect(end.at, WhaleMotion.underPath.last);
    expect(start.angle, inExclusiveRange(1.5708, 3.1416));
    expect(end.angle, inExclusiveRange(-3.1416, -1.5708));
  });

  test('the same splash on every launch', () {
    expect(WhaleMotion.plopDrops, hasLength(12));
    expect(WhaleMotion.breachDrops, hasLength(16));
    expect(WhaleMotion.shedDrops, hasLength(14));
    expect(WhaleMotion.underBubbles, hasLength(11));
    expect(WhaleMotion.mist, hasLength(13));
    expect(WhaleMotion.spray, hasLength(10));
    for (final d in [...WhaleMotion.plopDrops, ...WhaleMotion.breachDrops]) {
      expect(d.vy, lessThan(0));
    }
    for (var i = 1; i < WhaleMotion.shedDrops.length; i++) {
      expect(WhaleMotion.shedDrops[i].at, greaterThan(WhaleMotion.shedDrops[i - 1].at));
    }
    expect(WhaleMotion.plopDrops.first.radius, closeTo(1.0 + 2.0 * _parkMiller(3, 3), 1e-12));
    expect(WhaleMotion.mist[1].angle, lessThan(0));
    expect(WhaleMotion.mist[2].angle, greaterThan(0));
  });
}

double _parkMiller(int seed, int n) {
  var s = seed;
  for (var i = 0; i < n; i++) {
    s = (s * 16807) % 2147483647;
  }
  return (s - 1) / 2147483646;
}
