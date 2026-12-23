bool looksLikeBytes(String text) => text.contains('\u0000');

String typedBeforeBytes(String text) {
  final nul = text.indexOf('\u0000');
  var head = nul < 0 ? text : text.substring(0, nul);
  final undecodable = head.indexOf('\ufffd');
  if (undecodable >= 0) head = head.substring(0, undecodable);
  return head.replaceFirst(RegExp(r'[\x00-\x1f]+$'), '').trimRight();
}
