import 'dart:async';
import 'dart:convert';

import 'analytics_ingestion_service.dart';
import 'http_analytics_ingestion_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'analytics_screen_catalog.dart';
import 'analytics_event_queue.dart';
import 'shared_preferences_analytics_event_queue.dart';
import 'package:uuid/uuid.dart';

import '../models/plan_creation_context.dart';

class AnalyticsFacade {
  AnalyticsFacade({
    AnalyticsEventQueue? eventQueue,
    AnalyticsIngestionService? ingestionService,
  }) : _ingestionService = ingestionService ?? HttpAnalyticsIngestionService(),
       _eventQueue = eventQueue ?? SharedPreferencesAnalyticsEventQueue(),
       _uuid = const Uuid();

  static final instance = AnalyticsFacade();

  final AnalyticsIngestionService _ingestionService;
  final Uuid _uuid;
  final AnalyticsEventQueue _eventQueue;
  bool _isInitialized = false;

  String? _userId;
  String? _currentScreen;
  String _currentDashboardTab = AnalyticsScreenCatalog.home;
  String get currentDashboardTab => _currentDashboardTab;
  String _sessionId = '';
  bool _isFlushing = false;

  Future<void> initialize() async {
    await _eventQueue.initialize();

    _sessionId = _uuid.v4();
    _isInitialized = true;

    final pendingCrashes = await _eventQueue.readPendingCrashes();

    for (final crash in pendingCrashes) {
      await _trackEvent('crash', crash);
    }

    await _eventQueue.clearPendingCrashes();
  }

  void setUserId(String? userId) {
    _userId = userId;
    if (userId != null) unawaited(flush());
  }

  // Funciones te tracking relacionadas a las BQ trackeamos screen, features y loading times
  Future<void> trackScreenView({required String screen}) async {
    _currentScreen = screen;

    if (AnalyticsScreenCatalog.dashboardTabs.contains(screen)) {
      _currentDashboardTab = screen;
    }

    await _trackEvent('screen_view', {'screen': screen});
  }

  Future<void> trackFeatureUsed({
    required String feature,
    String? action,
    String? screen,
  }) {
    return _trackEvent('feature_used', {
      'feature': feature,
      'action': ?action,
      'screen': ?screen,
    });
  }

  Future<void> trackPlanCreationAttempted({
    required String attemptId,
    required PlanCreationContext context,
  }) {
    return _trackEvent('plan_creation_attempted', {
      'attemptId': attemptId,
      ...context.toMap(),
    });
  }

  Future<void> trackAppLoadingTime({
    required String loadType,
    required Duration duration,
    String? screen,
    String? networkQuality,
  }) {
    return _trackEvent('app_loading_time', {
      'loadType': loadType,
      'durationMs': duration.inMilliseconds,
      'screen': ?screen,
      'networkQuality': ?networkQuality,
    });
  }

  Future<void> _trackEvent(
    String eventType, [
    Map<String, dynamic> fields = const {},
  ]) async {
    if (!_isInitialized) return;

    // Se agregan campos comunes a todos los eventos mas los adicionales especificos
    final event = <String, dynamic>{
      'eventType': eventType,
      'eventId': _uuid.v4(),
      'sessionId': _sessionId,
      'timestamp': DateTime.now().toUtc().toIso8601String(),
      ...fields,
    };

    final appVersion = _env('APP_VERSION') ?? '1.0.0';
    event['appVersion'] = appVersion;

    if (kDebugMode && eventType == 'feature_used') {
      debugPrint(
        '[BQ8][CREATE] '
        'eventId=${event['eventId']} '
        'feature=${event['feature']} '
        'action=${event['action']} '
        'screen=${event['screen']} '
        'userId=$_userId',
      );
    }
    await _eventQueue.enqueueEvent(event);

    if (kDebugMode && eventType == 'feature_used') {
      debugPrint(
        '[BQ8][QUEUE] Event enqueued successfully: '
        '${event['eventId']}',
      );
    }
  }

  Future<void> recordCrash({String? component, required Object error}) async {
    if (!_isInitialized) return;

    await _eventQueue.enqueuePendingCrash({
      'screen': _currentScreen ?? 'Unknown',
      'component': ?component,
      'exceptionType': error.runtimeType.toString(),
    });
  }

  Future<void> flush() async {
    final userId = _userId;

    if (_isFlushing || !_isInitialized || userId == null) {
      if (kDebugMode) {
        debugPrint(
          '[BQ8][FLUSH-SKIP] '
          'isFlushing=$_isFlushing '
          'isInitialized=$_isInitialized '
          'hasUserId=${userId != null}',
        );
      }
      return;
    }

    _isFlushing = true;

    try {
      final events = await _eventQueue.readBatch(limit: 200);

      if (events.isEmpty) return;
  
      final featureEvents = events
          .where((event) => event['eventType'] == 'feature_used')
          .toList();

      if (kDebugMode) {
        debugPrint(
          '[BQ8][FLUSH] '
          'totalEvents=${events.length} '
          'featureEvents=${featureEvents.length}',
        );

        for (final event in featureEvents) {
          debugPrint(
            '[BQ8][FLUSH-EVENT] '
            'eventId=${event['eventId']} '
            'feature=${event['feature']} '
            'action=${event['action']}',
          );
        }
      }

      final result = await _ingestionService.sendBatch(
        events: events,
        userId: userId,
      );

      if (kDebugMode) {
        debugPrint('[BQ8][FLUSH-RESULT] result=$result');
      }

      if (result == AnalyticsIngestionResult.accepted ||
          result == AnalyticsIngestionResult.discarded) {
        final eventIds = events
            .map((event) => event['eventId'])
            .whereType<String>()
            .toSet();

        await _eventQueue.removeEventsById(eventIds);
      }
    } finally {
      _isFlushing = false;
    }
  }

  String? decodeUserId(String accessToken) {
    final parts = accessToken.split('.');
    if (parts.length != 3) return null;
    try {
      final normalized = base64Url.normalize(parts[1]);
      final payload = jsonDecode(utf8.decode(base64Url.decode(normalized)));
      final subject = payload is Map<String, dynamic>
          ? payload['sub'] ?? payload['userId'] ?? payload['id']
          : null;
      return subject is String && subject.isNotEmpty ? subject : null;
    } on FormatException {
      return null;
    } on JsonUnsupportedObjectError {
      return null;
    }
  }

  static String? _env(String key) {
    if (!dotenv.isInitialized) return null;
    return dotenv.env[key];
  }

  static void installErrorHandlers() {
    final previousFlutterError = FlutterError.onError;
    FlutterError.onError = (details) {
      previousFlutterError?.call(details);
      unawaited(
        instance.recordCrash(
          component: 'FlutterError',
          error: details.exception,
        ),
      );
    };

    final previousPlatformError = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (error, stack) {
      final handled = previousPlatformError?.call(error, stack) ?? false;
      unawaited(instance.recordCrash(error: error));
      return handled;
    };
  }
}
