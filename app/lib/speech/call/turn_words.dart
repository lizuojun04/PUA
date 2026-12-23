enum OverWords {
  backchannel,

  stop,

  speech,
}

const _backchannel = [
  '嗯哼', '嗯', '哦', '噢', '喔', '啊', '呃', '对', '是的', '是', '好的', '好', '行', '明白', '了解', '可以', '没错',
  'mhm', 'mmhmm', 'uhhuh', 'okay', 'ok', 'yeah', 'yes', 'yep', 'right', 'sure', 'got it', 'gotit', 'i see', 'isee',
];

const _stop = [
  '停', '停下', '停一下', '先停', '先停一下', '等一下', '等等', '等会', '等会儿', '别说了', '不用说了', '打住', '好了好了',
  'stop', 'wait', 'hold on', 'holdon',
];

final _noise = RegExp(r'[^\p{L}\p{N} ]', unicode: true);

OverWords overWords(String text) {
  final plain = text.toLowerCase().replaceAll(_noise, '').trim();
  if (plain.isEmpty) return OverWords.backchannel;
  final tight = plain.replaceAll(' ', '');
  if (_stop.contains(tight) || _stop.contains(plain)) return OverWords.stop;
  var rest = tight;
  while (rest.isNotEmpty) {
    final word = _backchannel.map((w) => w.replaceAll(' ', '')).where(rest.startsWith).firstOrNull;
    if (word == null) return OverWords.speech;
    rest = rest.substring(word.length);
  }
  return OverWords.backchannel;
}
