import 'json.dart';
import 'session_api.dart';

extension DshConversationContinuation on DshClient {
  Future<void> continueConversation(String sessionId) async {
    await rpc.call('session/prompt', {
      'request': {
        'requestId': uuidV4(),
        'sessionId': sessionId,
        'mode': PromptMode.queue.wire,
        'content': <Object?>[],
      },
    });
  }
}
