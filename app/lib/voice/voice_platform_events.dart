import 'package:flutter/services.dart';

final voicePlatformEvents = const EventChannel('dsh/voice/events').receiveBroadcastStream();
