part of 'agent_backends_api.dart';

enum AgentReviewAction { approve, reject, comment }

class AgentArtifact {
  AgentArtifact.fromJson(Object? value) : this._(asMapOrEmpty(value));

  AgentArtifact._(JsonMap json)
    : id = json['id'] as String,
      revision = json['revision'] as String,
      requested = json['requested'] == true,
      canDecide = json['canDecide'] == true,
      canComment = json['canComment'] == true,
      commentMessage = json['commentMessage'] == true,
      decision = asString(json['decision']),
      comments = asInt(json['comments']) ?? 0,
      text = asString(json['text']),
      summary = asString(json['summary']),
      path = asString(json['path']),
      image = json['image'] is String ? base64Decode(json['image'] as String) : null;

  final String id;
  final String revision;
  final bool requested;
  final bool canDecide;
  final bool canComment;
  final bool commentMessage;
  final String? decision;
  final int comments;
  final String? text;
  final String? summary;
  final String? path;
  final Uint8List? image;
}

class AgentReviewSession {
  AgentReviewSession(this._channel, this.key, JsonMap target)
    : _command = target['command'] as String,
      _instance = target['instanceId'] as String,
      number = asInt(target['number']);

  final AgentChannel _channel;
  final String key;
  final String _command;
  final String _instance;
  final int? number;

  Stream<void> get changes => _channel.pushes
      .where(
        (p) =>
            p is AgentEventsPush &&
            p.key == key &&
            (p.reset || p.events.any((e) => e['type'] == 'review.changed' || e['type'] == 'turn.end')),
      )
      .map((_) {});

  Future<JsonMap> _request(String action, {String? id, String? revision, String? comment}) async => asMapOrEmpty(
    await _channel.request('review', {
      'key': key,
      'instanceId': _instance,
      'command': _command,
      'action': action,
      'artifact': ?id,
      'revision': ?revision,
      'comment': ?comment,
    }),
  );

  Future<List<AgentArtifact>> list() async =>
      asListOrEmpty((await _request('list'))['items']).map(AgentArtifact.fromJson).toList();

  Future<AgentArtifact> read(String id) async => AgentArtifact.fromJson((await _request('read', id: id))['item']);

  Future<void> send(AgentArtifact item, AgentReviewAction action, String comment) async {
    final response = await _request(action.name, id: item.id, revision: item.revision, comment: comment.trim());
    if (response['accepted'] != true) {
      throw const DshRemoteException('review-refused', 'The Host did not accept this review.');
    }
  }
}
