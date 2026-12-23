import '../l10n/l10n.dart';
import '../update/update_config.dart' show updateRepo;

abstract final class AppInfo {
  static const version = String.fromEnvironment('DSH_APP_VERSION', defaultValue: '2.1.0+1');

  static String get displayVersion {
    final parts = version.split('+');
    return parts.length == 2 ? '${parts[0]} (${parts[1]})' : version;
  }

  static const name = String.fromEnvironment('DSH_APP_NAME', defaultValue: 'PUA');

  static const wordmark = String.fromEnvironment('DSH_APP_WORDMARK', defaultValue: 'PUA');

  static String get disclaimer => appL10n.stateAppDisclaimer;

  static String get slogan => appL10n.appSlogan;

  static const officialRepo = updateRepo;
  static const officialRepoHost = 'github.com/$officialRepo';
  static const officialRepoUrl = 'https://github.com/$officialRepo';
  static const officialWebsiteHost = '$officialRepoHost/releases';
  static const officialWebsiteUrl = '$officialRepoUrl/releases';

  static const author = 'ccch1mneyyy';
  static const authorWebsiteHost = 'chimneys.ai';
  static const authorWebsiteUrl = 'https://chimneys.ai';
  static const authorBilibiliName = 'ccchimneyyy';
  static const authorBilibiliUrl = 'https://b23.tv/9WBns6Y';
  static const authorXHandle = '@cccch1mneyyyy';
  static const authorXUrl = 'https://x.com/cccch1mneyyyy';
  static const authorGithubUrl = 'https://github.com/ccch1mneyyy';

  static const deepseekPlatform = 'https://platform.deepseek.com/api_keys';
  static const remoteConsole = 'https://dsh.r2049.cn/app';

  static const remoteProject = 'liguobao/ds-harness-remote';
  static const remoteProjectUrl = 'https://github.com/$remoteProject';
}
