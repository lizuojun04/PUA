import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/streaming_asr_model_state.dart';
import 'native_trial.dart';
import 'streaming_asr_model.dart';

Future<({StreamingAsrModel model, NativeTrial? trial})?> liveWordsModel(WidgetRef ref) async {
  final models = await ref.read(streamingAsrModelStoreProvider.future);
  final model = await models.installed();
  return model == null ? null : (model: model, trial: models.trial);
}
