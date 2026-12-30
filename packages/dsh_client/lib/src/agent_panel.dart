part of 'agent_backends_api.dart';

class AgentPanelSession {
  AgentPanelSession(this._channel, this.key, this._target) : _ticket = _target['ticket'] as String;

  final AgentChannel _channel;
  final String key;
  final JsonMap _target;
  String _ticket;
  bool _closed = false;

  Future<JsonMap> request({String? action, JsonMap? values}) async {
    final response = asMapOrEmpty(
      await _channel.request('panel', {
        ..._target,
        'key': key,
        'ticket': _ticket,
        'action': ?action,
        'values': ?values,
      }),
    );
    _closed = response['closed'] == true;
    if (!_closed) _ticket = response['ticket'] as String;
    return response;
  }

  Future<JsonMap> audio(String data) async {
    if (_closed) throw StateError('Panel is closed');
    return asMapOrEmpty(await _channel.request('panel', {..._target, 'key': key, 'ticket': _ticket, 'voice': data}));
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await _channel.request('panel', {..._target, 'key': key, 'ticket': _ticket, 'close': true});
    } on Exception {
      // The session may already be gone when its panel is dismissed.
      return;
    }
  }
}
