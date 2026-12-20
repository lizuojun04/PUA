import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../remote/ssh/agent_host_package.dart';
import 'app_info.dart';

final agentHostPackageProvider = FutureProvider<AgentHostPackage>(
  (ref) => AgentHostPackage.load(rootBundle, id: AppInfo.version),
);
