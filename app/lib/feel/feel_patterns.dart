
import 'package:flutter/foundation.dart';

@immutable
class Beat {
  const Beat(this.at, this.intensity, this.sharpness) : swell = 0;

  const Beat.swell(this.at, this.swell, this.intensity, this.sharpness);

  final int at;

  final double intensity;

  final double sharpness;

  final int swell;

  List<num> get wire => [at, intensity, sharpness, swell];
}

enum Haptic {

  tick([Beat(0, .40, .80)]),

  tap([Beat(0, .55, .60)]),

  press([Beat(0, .75, .45)]),

  thud([Beat(0, .95, .20)]),

  detent([Beat(0, .30, .95)]),

  threshold([Beat(0, .60, .70)]),

  on([Beat(0, .62, .85)]),
  off([Beat(0, .45, .25)]),

  send([Beat.swell(0, 40, .30, .50), Beat(45, .62, .70)]),


  stream([Beat(0, .26, .35)]),

  streamBreak([Beat(0, .42, .50)]),

  streamCode([Beat(0, .22, .90)]),

  toolStart([Beat(0, .45, .85)]),

  toolDone([Beat(0, .30, .70), Beat(55, .42, .80)]),

  toolFail([Beat(0, .55, .25)]),


  settle([Beat(0, .35, .30)]),

  success([Beat(0, .45, .40), Beat(110, .85, .55)]),

  approval([Beat(0, .70, .60), Beat(150, .70, .60)]),

  question([Beat(0, .52, .35), Beat(150, .64, .80)]),

  error([Beat(0, 1, .35), Beat(85, .75, .30), Beat(170, .50, .25)]),

  stopped([Beat(0, .50, .15)]),


  launch([
    Beat(430, .32, .30),
    Beat.swell(760, 240, .20, .25),
    Beat(1000, .50, .35),
    Beat.swell(1620, 290, .22, .20),
    Beat(1930, .62, .30),
    Beat(2250, .30, .85),
  ]),


  micOn([Beat(0, .40, .70), Beat(65, .55, .90)]),
  micOff([Beat(0, .55, .90), Beat(65, .40, .70)]);

  const Haptic(this.beats);
  final List<Beat> beats;

  bool get isTexture => switch (this) {
    stream || streamBreak || streamCode || toolStart || toolDone || toolFail => true,
    _ => false,
  };

  bool get isFine => isTexture || this == detent;
}
