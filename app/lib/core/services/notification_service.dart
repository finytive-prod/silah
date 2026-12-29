import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter/services.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import '../network/api_service.dart';
import '../../firebase_options.dart';

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  // Notification payloads are displayed by Android/iOS while the app is in
  // the background. Only data-only messages need a local notification here,
  // otherwise users would see duplicate notifications.
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );

    // Android voice readout and native status bar notification run in
    // SilahFirebaseMessagingService for MASJID_NOTICE / BROADCAST.
    if (message.notification != null) return;
    final pushType = message.data['type']?.toString().trim().toUpperCase() ?? '';
    if (Platform.isAndroid &&
        (pushType == 'MASJID_NOTICE' || pushType == 'BROADCAST')) {
      return;
    }

    final title = message.data['title']?.toString();
    final body = message.data['body']?.toString();
    if ((title == null || title.isEmpty) && (body == null || body.isEmpty)) {
      return;
    }

    final notifications = FlutterLocalNotificationsPlugin();
    await notifications.initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings('ic_stat_silah'),
        iOS: DarwinInitializationSettings(),
      ),
    );
    const channel = AndroidNotificationChannel(
      NotificationService.announcementChannelId,
      'Masjid announcements',
      description: 'Announcements and important masjid updates',
      importance: Importance.high,
    );
    await notifications
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(channel);
    final notificationId =
        (message.messageId?.hashCode ?? DateTime.now().millisecondsSinceEpoch) &
            0x7fffffff;
    await notifications.show(
      notificationId,
      title,
      body,
      const NotificationDetails(
        android: AndroidNotificationDetails(
          NotificationService.announcementChannelId,
          'Masjid announcements',
          channelDescription: 'Announcements and important masjid updates',
          icon: 'ic_stat_silah',
          importance: Importance.high,
          priority: Priority.high,
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      ),
      payload: jsonEncode({
        ...message.data,
        'title': title,
        'body': body,
        'opened': true,
      }),
    );
  } catch (error) {
    debugPrint('Unable to process background notification: $error');
  }
}

class NotificationService {
  static final NotificationService instance = NotificationService._internal();
  factory NotificationService() => instance;
  NotificationService._internal();

  FirebaseMessaging get _fcm => FirebaseMessaging.instance;
  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();
  final StreamController<Map<String, dynamic>> _notificationEvents =
      StreamController.broadcast();
  static const _storage = FlutterSecureStorage();
  static const String _fcmKey = 'silah_cached_fcm_token';
  static const String _fcmUserKey = 'silah_cached_fcm_user_id';
  static const String _fcmProjectKey = 'silah_cached_fcm_project_id';
  static const String announcementChannelId = 'silah_announcements';
  static const String _prayerAlarmChannelId = 'silah_adhan_alarm_v2';
  static const String _prayerAlarmEnabledKey = 'silah_prayer_alarms_enabled';
  static const String _prayerAlarmSourceKey = 'silah_prayer_alarms_source';
  static const String _prayerAlarmSignatureKey =
      'silah_prayer_alarms_signature';
  // Temporary test toggle: set to true to fire one Adhan alarm 1 minute after enabling.
  static const bool isTestAlarmMode = false;
  static const Duration _testAlarmDelay = Duration(minutes: 1);
  static const MethodChannel _deviceChannel = MethodChannel('silah/device');
  static const MethodChannel _ttsChannel = MethodChannel('silah/tts');
  Future<void> _prayerAlarmQueue = Future.value();

  static Future<void> speakAnnouncement({String? title, String? body}) async {
    final cleanTitle = title?.trim() ?? '';
    final cleanBody = body?.trim() ?? '';
    if (cleanTitle.isEmpty && cleanBody.isEmpty) return;
    try {
      await _ttsChannel.invokeMethod('speak', {
        'title': cleanTitle,
        'body': cleanBody,
      });
    } catch (e) {
      debugPrint('[NotificationService] TTS error: $e');
    }
  }

  static Future<void> speakHeading(String text) =>
      speakAnnouncement(title: text);

  static Future<void> stopSpeech() async {
    try {
      await _ttsChannel.invokeMethod('stop');
    } catch (_) {}
  }
  static const Map<String, (int, String)> _prayers = {
    'fajrAdhan': (2101, 'Fajr'),
    'dhuhrAdhan': (2102, 'Dhuhr'),
    'asrAdhan': (2103, 'Asr'),
    'maghribAdhan': (2104, 'Maghrib'),
    'ishaAdhan': (2105, 'Isha'),
  };

  String? _cachedToken;
  String? _cachedUserId;
  Map<String, dynamic>? _pendingNotificationEvent;
  bool _isInitialized = false;
  Future<void>? _initFuture;
  bool _permissionCheckedThisRun = false;

  Stream<Map<String, dynamic>> get notificationEvents =>
      _notificationEvents.stream;

  Map<String, dynamic>? takePendingNotificationEvent() {
    final event = _pendingNotificationEvent;
    _pendingNotificationEvent = null;
    return event;
  }

  void _publishNotificationEvent(Map<String, dynamic> event) {
    if (_notificationEvents.hasListener) {
      _notificationEvents.add(event);
    } else {
      _pendingNotificationEvent = event;
    }
  }

  Map<String, dynamic> _messageEvent(RemoteMessage message,
          {required bool opened}) =>
      {
        ...message.data,
        'title': message.notification?.title ?? message.data['title'],
        'body': message.notification?.body ?? message.data['body'],
        'opened': opened,
      };

  Future<void> _showForegroundNotification(RemoteMessage message) async {
    final pushType = message.data['type']?.toString().trim().toUpperCase() ?? '';
    if (Platform.isAndroid &&
        message.notification == null &&
        (pushType == 'MASJID_NOTICE' || pushType == 'BROADCAST')) {
      return;
    }
    final title =
        message.notification?.title ?? message.data['title']?.toString();
    final body = message.notification?.body ?? message.data['body']?.toString();
    if (title == null && body == null) return;

    final notificationId =
        (message.messageId?.hashCode ?? DateTime.now().millisecondsSinceEpoch) &
            0x7fffffff;
    await _localNotifications.show(
      notificationId,
      title,
      body,
      const NotificationDetails(
        android: AndroidNotificationDetails(
          announcementChannelId,
          'Masjid announcements',
          channelDescription: 'Announcements and important masjid updates',
          icon: 'ic_stat_silah',
          importance: Importance.high,
          priority: Priority.high,
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      ),
      payload: jsonEncode(_messageEvent(message, opened: true)),
    );
  }

  Future<void> initialize() {
    if (_isInitialized) return Future.value();
    _initFuture ??= _performInitialize().whenComplete(() {
      if (!_isInitialized) _initFuture = null;
    });
    return _initFuture!;
  }

  Future<void> _performInitialize() async {
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp(
          options: DefaultFirebaseOptions.currentPlatform,
        ).timeout(const Duration(seconds: 5));
      }

      // 1. Initialize local notifications
      const androidInit = AndroidInitializationSettings('ic_stat_silah');
      const iosInit = DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      );
      const initSettings =
          InitializationSettings(android: androidInit, iOS: iosInit);

      await _localNotifications.initialize(
        initSettings,
        onDidReceiveNotificationResponse: (response) {
          final payload = response.payload;
          if (payload == null || payload.isEmpty) return;
          try {
            final event = jsonDecode(payload) as Map<String, dynamic>;
            _publishNotificationEvent({...event, 'opened': true});
          } catch (_) {
            debugPrint('Unable to open notification payload');
          }
        },
      );

      final launchDetails =
          await _localNotifications.getNotificationAppLaunchDetails();
      final launchPayload = launchDetails?.notificationResponse?.payload;
      if ((launchDetails?.didNotificationLaunchApp ?? false) &&
          launchPayload != null &&
          launchPayload.isNotEmpty) {
        try {
          final event = jsonDecode(launchPayload) as Map<String, dynamic>;
          _pendingNotificationEvent = {...event, 'opened': true};
        } catch (_) {
          debugPrint('Unable to open launched notification payload');
        }
      }

      // Keep this ID in sync with FirebaseService so remote and local notices
      // use the same Android notification channel.
      const channel = AndroidNotificationChannel(
        announcementChannelId,
        'Masjid announcements',
        description: 'Announcements and important masjid updates',
        importance: Importance.high,
      );

      await _localNotifications
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.createNotificationChannel(channel);

      const prayerChannel = AndroidNotificationChannel(
        _prayerAlarmChannelId,
        'Prayer Adhan alarms',
        description: 'Daily Adhan alarms for scheduled prayer times',
        importance: Importance.max,
        playSound: true,
        sound: RawResourceAndroidNotificationSound('azan1'),
        enableVibration: true,
        audioAttributesUsage: AudioAttributesUsage.alarm,
      );
      final androidPlugin = _localNotifications
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>();
      await androidPlugin?.deleteNotificationChannel('silah_adhan_alarm_v1');
      await androidPlugin?.createNotificationChannel(prayerChannel);

      // 2. Set background handler and native tap-launch bridge
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
      if (Platform.isAndroid) {
        _deviceChannel.setMethodCallHandler((call) async {
          if (call.method == 'onNotificationOpened') {
            final raw = call.arguments?.toString();
            if (raw != null && raw.isNotEmpty) {
              try {
                final event = jsonDecode(raw) as Map<String, dynamic>;
                _publishNotificationEvent({...event, 'opened': true});
              } catch (_) {}
            }
          }
        });
        try {
          final initialNativePayload = await _deviceChannel
              .invokeMethod<String>('takeInitialNotificationPayload');
          if (initialNativePayload != null && initialNativePayload.isNotEmpty) {
            final event =
                jsonDecode(initialNativePayload) as Map<String, dynamic>;
            _pendingNotificationEvent = {...event, 'opened': true};
          }
        } catch (_) {}
      }

      // 3. Foreground messages are surfaced locally and refresh DB-backed UI.
      FirebaseMessaging.onMessage.listen((message) async {
        final pushType =
            message.data['type']?.toString().trim().toUpperCase() ?? '';
        final isAnnouncement =
            pushType == 'MASJID_NOTICE' || pushType == 'BROADCAST';
        if (Platform.isIOS && isAnnouncement) {
          final title =
              message.notification?.title ?? message.data['title']?.toString();
          final body =
              message.notification?.body ?? message.data['body']?.toString();
          await speakAnnouncement(title: title, body: body);
        }
        _publishNotificationEvent(_messageEvent(message, opened: false));
        try {
          await _showForegroundNotification(message);
        } catch (e) {
          debugPrint('Unable to show foreground notification: $e');
        }
      });

      FirebaseMessaging.onMessageOpenedApp.listen((message) {
        _publishNotificationEvent(_messageEvent(message, opened: true));
      });

      final initialMessage = await _fcm
          .getInitialMessage()
          .timeout(const Duration(seconds: 3), onTimeout: () => null);
      if (initialMessage != null) {
        _pendingNotificationEvent = _messageEvent(initialMessage, opened: true);
      }

      // 4. Token refresh listener (only fires if Firebase rotates token automatically)
      _fcm.onTokenRefresh.listen((newToken) async {
        final currentUserId =
            ApiService.instance.currentUser?['id']?.toString();
        await _cacheAndRegisterToken(newToken, currentUserId);
      });

      _isInitialized = true;
    } catch (e) {
      debugPrint('NotificationService init error: $e');
    }
  }

  Future<void> _cacheAndRegisterToken(String token, String? userId) async {
    _cachedToken = token;
    final projectId = DefaultFirebaseOptions.currentPlatform.projectId;
    await _storage.write(key: _fcmKey, value: token);
    await _storage.write(key: _fcmProjectKey, value: projectId);
    if (userId == null || userId.isEmpty) {
      // A rotated token must be linked again after the next authenticated login.
      _cachedUserId = null;
      await _storage.delete(key: _fcmUserKey);
      return;
    }

    final platform = Platform.isIOS ? 'IOS' : 'ANDROID';
    final registered =
        await ApiService.instance.updateDeviceToken(token, platform: platform);
    if (registered) {
      _cachedUserId = userId;
      await _storage.write(key: _fcmUserKey, value: userId);
    } else {
      // Leave the token cached but retry backend registration on the next login.
      _cachedUserId = null;
      await _storage.delete(key: _fcmUserKey);
    }
  }

  Future<void> _requestNotificationPermission() async {
    if (_permissionCheckedThisRun) return;
    _permissionCheckedThisRun = true;
    final settings = await _fcm.requestPermission(
      alert: true,
      badge: true,
      sound: true,
      provisional: false,
    );
    debugPrint(
      'FCM notification authorization: ${settings.authorizationStatus}',
    );
    if (Platform.isAndroid) {
      final granted = await _localNotifications
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();
      debugPrint('Android notifications allowed: $granted');
    }
  }

  /// Reuses existing already-generated FCM token from memory or persistent storage.
  /// Does NOT regenerate every time. Only requests fresh token from Firebase if no token exists yet.
  Future<String?> configureAfterLogin() async {
    try {
      await initialize();

      final currentUserId = ApiService.instance.currentUser?['id']?.toString();

      if (currentUserId == null) return _cachedToken;
      // Ask/check permission even when an existing Firebase token is reused.
      // Cached-token users previously returned before reaching the permission flow.
      await _requestNotificationPermission();

      final activeProjectId = DefaultFirebaseOptions.currentPlatform.projectId;
      final storedProjectId = await _storage.read(key: _fcmProjectKey);
      final projectMatches = storedProjectId == activeProjectId;

      // 1. Reuse the in-memory token only after backend registration succeeded.
      if (projectMatches &&
          _cachedToken != null &&
          _cachedToken!.isNotEmpty &&
          _cachedUserId == currentUserId) {
        return _cachedToken;
      }

      // 2. Reuse the secure-storage token; only relink when the signed-in user changes.
      final storedToken = await _storage.read(key: _fcmKey);
      final storedUserId = await _storage.read(key: _fcmUserKey);

      if (projectMatches && storedToken != null && storedToken.isNotEmpty) {
        _cachedToken = storedToken;
        _cachedUserId = storedUserId;

        if (storedUserId == currentUserId) {
          return storedToken;
        }

        final platform = Platform.isIOS ? 'IOS' : 'ANDROID';
        final registered = await ApiService.instance
            .updateDeviceToken(storedToken, platform: platform);
        if (registered) {
          await _storage.write(key: _fcmUserKey, value: currentUserId);
          _cachedUserId = currentUserId;
        }
        return storedToken;
      }

      if (!projectMatches) {
        _cachedToken = null;
        _cachedUserId = null;
        await _storage.delete(key: _fcmKey);
        await _storage.delete(key: _fcmUserKey);
      }

      // 3. Ask permission and ask Firebase for its current token only when no
      // reusable device token is stored. getToken returns Firebase's current
      // token; it does not mint a new token on each sign-in.
      final token = await _fcm.getToken();
      if (token != null && token.isNotEmpty) {
        await _cacheAndRegisterToken(token, currentUserId);
        return token;
      }
    } catch (e) {
      debugPrint('FCM configuration error: $e');
    }
    return _cachedToken;
  }

  Future<void> _setLocalTimezone() async {
    tzdata.initializeTimeZones();
    // 1. Try to query the device platform channel for native timezone ID
    String? name;
    try {
      name = await _deviceChannel.invokeMethod<String>('localTimeZone');
      if (name != null && name.trim().isNotEmpty) {
        final trimmed = name.trim();
        if (tz.timeZoneDatabase.locations.containsKey(trimmed)) {
          tz.setLocalLocation(tz.getLocation(trimmed));
          return;
        }
      }
    } catch (_) {}

    // 2. Common aliases / mappings (e.g. IST, Asia/Calcutta -> Asia/Kolkata)
    if (name != null) {
      final upper = name.trim().toUpperCase();
      if (upper == 'IST' || upper == 'ASIA/CALCUTTA') {
        if (tz.timeZoneDatabase.locations.containsKey('Asia/Kolkata')) {
          tz.setLocalLocation(tz.getLocation('Asia/Kolkata'));
          return;
        }
      }
    }

    // 3. Fallback: match by current device offset against known IANA locations
    final now = DateTime.now();
    final deviceOffsetMs = now.timeZoneOffset.inMilliseconds;

    // Check for Indian Standard Time (+5:30)
    if (deviceOffsetMs == const Duration(hours: 5, minutes: 30).inMilliseconds) {
      if (tz.timeZoneDatabase.locations.containsKey('Asia/Kolkata')) {
        tz.setLocalLocation(tz.getLocation('Asia/Kolkata'));
        return;
      }
    }

    for (final loc in tz.timeZoneDatabase.locations.values) {
      final tzTime = tz.TZDateTime.from(now, loc);
      if (tzTime.timeZoneOffset.inMilliseconds == deviceOffsetMs) {
        tz.setLocalLocation(loc);
        return;
      }
    }

    // 4. Default to UTC if no offset matched (always valid on Android java.time.ZoneId)
    tz.setLocalLocation(tz.getLocation('UTC'));
  }

  Future<bool> prayerAlarmsEnabled() async =>
      await _storage.read(key: _prayerAlarmEnabledKey) == 'true';

  static const NotificationDetails _prayerNotificationDetails =
      NotificationDetails(
    android: AndroidNotificationDetails(
      _prayerAlarmChannelId,
      'Prayer Adhan alarms',
      channelDescription: 'Daily Adhan alarms for scheduled prayer times',
      icon: 'ic_stat_silah',
      importance: Importance.max,
      priority: Priority.max,
      playSound: true,
      sound: RawResourceAndroidNotificationSound('azan1'),
      enableVibration: true,
      audioAttributesUsage: AudioAttributesUsage.alarm,
      fullScreenIntent: true,
    ),
    iOS: DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
    ),
  );

  static String prayerTimesSignature(Map<String, dynamic>? prayerTimes) =>
      _prayers.keys
          .map((key) => prayerTimes?[key]?.toString().trim() ?? '')
          .join('|');

  Future<T> _runPrayerAlarmTask<T>(Future<T> Function() task) {
    final completer = Completer<T>();
    _prayerAlarmQueue = _prayerAlarmQueue.then((_) async {
      try {
        completer.complete(await task());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  Future<void> _cancelAllPrayerAlarms() async {
    final knownIds = _prayers.values.map((entry) => entry.$1).toSet();
    for (final id in knownIds) {
      await _localNotifications.cancel(id);
    }
    try {
      final pending = await _localNotifications.pendingNotificationRequests();
      for (final req in pending) {
        final title = req.title ?? '';
        final isPrayerAlarm =
            title.startsWith('Silah · ') && title.endsWith(' Adhan');
        if (knownIds.contains(req.id) || isPrayerAlarm) {
          await _localNotifications.cancel(req.id);
        }
      }
    } catch (_) {}
  }

  Future<void> setPrayerAlarmsEnabled({
    required bool enabled,
    required Map<String, dynamic>? prayerTimes,
    String? sourceKey,
    String? sourceLabel,
  }) =>
      _runPrayerAlarmTask(() => _applyPrayerAlarmsEnabled(
            enabled: enabled,
            prayerTimes: prayerTimes,
            sourceKey: sourceKey,
            sourceLabel: sourceLabel,
            requestPermission: true,
          ));

  /// Keeps scheduled Adhan alarms strictly matched to the single currently
  /// active source (masjid or local). Serialized with [setPrayerAlarmsEnabled]
  /// so overlapping updates cannot leave stale alarms armed.
  Future<void> syncPrayerAlarmsForActiveSource({
    required Map<String, dynamic>? prayerTimes,
    required String sourceKey,
    String? sourceLabel,
  }) =>
      _runPrayerAlarmTask(() async {
        await initialize();
        final enabled = await _storage.read(key: _prayerAlarmEnabledKey) == 'true';
        if (!enabled) return;

        final storedSource = await _storage.read(key: _prayerAlarmSourceKey);
        final storedSignature =
            await _storage.read(key: _prayerAlarmSignatureKey);

        if (prayerTimes == null) {
          // If the user switched to a different source whose schedule isn't
          // available yet, cancel the old source's alarms so an inactive
          // source (e.g. Local Prayer Times) can never ring. If the source
          // is unchanged (e.g. transient offline fetch), keep existing alarms.
          if (storedSource != null && storedSource != sourceKey) {
            await _cancelAllPrayerAlarms();
            await _storage.delete(key: _prayerAlarmSourceKey);
            await _storage.delete(key: _prayerAlarmSignatureKey);
          }
          return;
        }

        final signature = '$sourceKey|${prayerTimesSignature(prayerTimes)}';
        if (storedSource == sourceKey && storedSignature == signature) {
          return;
        }

        await _applyPrayerAlarmsEnabled(
          enabled: true,
          prayerTimes: prayerTimes,
          sourceKey: sourceKey,
          sourceLabel: sourceLabel,
          requestPermission: false,
        );
      });

  Future<void> _applyPrayerAlarmsEnabled({
    required bool enabled,
    required Map<String, dynamic>? prayerTimes,
    String? sourceKey,
    String? sourceLabel,
    required bool requestPermission,
  }) async {
    await initialize();
    final android = _localNotifications.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (!enabled) {
      await _cancelAllPrayerAlarms();
      await _storage.write(key: _prayerAlarmEnabledKey, value: 'false');
      await _storage.delete(key: _prayerAlarmSourceKey);
      await _storage.delete(key: _prayerAlarmSignatureKey);
      return;
    }

    if (requestPermission) {
      await _requestNotificationPermission();
    }
    var scheduleMode = AndroidScheduleMode.exactAllowWhileIdle;
    if (Platform.isAndroid && android != null) {
      var exactAllowed = await android.canScheduleExactNotifications();
      if (exactAllowed != true && requestPermission) {
        await android.requestExactAlarmsPermission();
        exactAllowed = await android.canScheduleExactNotifications();
      }
      if (exactAllowed != true) {
        // On Android 14+ Play Store builds, SCHEDULE_EXACT_ALARM may still be
        // pending user confirmation in Settings; fall back to inexact scheduling
        // so Adhan alarms still schedule instead of failing.
        scheduleMode = AndroidScheduleMode.inexactAllowWhileIdle;
      }
    }
    await _setLocalTimezone();

    final cleanLabel = sourceLabel?.trim() ?? '';
    final bodySuffix = cleanLabel.isNotEmpty ? ' ($cleanLabel)' : '';

    if (isTestAlarmMode) {
      await _cancelAllPrayerAlarms();
      final target = _nextTestPrayerTarget(prayerTimes);
      final scheduledAt = tz.TZDateTime.now(tz.local).add(_testAlarmDelay);
      final resolvedSourceKey = sourceKey?.trim().isNotEmpty == true
          ? sourceKey!.trim()
          : 'unknown';
      final signature =
          '$resolvedSourceKey|${prayerTimesSignature(prayerTimes)}';
      await _localNotifications.zonedSchedule(
        target.$1,
        'Silah · ${target.$2} Adhan',
        'It is time for ${target.$2} prayer$bodySuffix.',
        scheduledAt,
        _prayerNotificationDetails,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.wallClockTime,
        androidScheduleMode: scheduleMode,
      );
      await _storage.write(key: _prayerAlarmEnabledKey, value: 'true');
      await _storage.write(key: _prayerAlarmSourceKey, value: resolvedSourceKey);
      await _storage.write(key: _prayerAlarmSignatureKey, value: signature);
      try {
        final pending = await _localNotifications.pendingNotificationRequests();
        final prayerPending = pending
            .where((r) =>
                (r.title?.startsWith('Silah · ') ?? false) &&
                (r.title?.endsWith(' Adhan') ?? false))
            .map((r) => '${r.id}:${r.body}')
            .toList();
        debugPrint(
            '[NotificationService] Scheduled test ${target.$2} Adhan alarm for $scheduledAt | source=$resolvedSourceKey ($cleanLabel) | pending=$prayerPending');
      } catch (_) {
        debugPrint(
            '[NotificationService] Scheduled test ${target.$2} Adhan alarm for $scheduledAt | source=$resolvedSourceKey ($cleanLabel)');
      }
      return;
    }

    if (prayerTimes == null) {
      throw StateError('Prayer times are not available yet.');
    }

    final parsedPrayers = <({int id, String name, int hour, int minute})>[];
    for (final entry in _prayers.entries) {
      final raw = prayerTimes[entry.key]?.toString();
      final time = raw == null ? null : _parsePrayerTime(raw);
      if (time == null) continue;
      parsedPrayers.add((
        id: entry.value.$1,
        name: entry.value.$2,
        hour: time.$1,
        minute: time.$2,
      ));
    }
    if (parsedPrayers.isEmpty) {
      throw StateError('No valid prayer times are available to schedule.');
    }

    // Always cancel all previously scheduled prayer alarms first so only the
    // currently active source can ring (including when a prayer time is absent
    // in the new source or when replacing a legacy/previous schedule).
    await _cancelAllPrayerAlarms();

    final now = tz.TZDateTime.now(tz.local);
    for (final prayer in parsedPrayers) {
      var next = tz.TZDateTime(
          tz.local, now.year, now.month, now.day, prayer.hour, prayer.minute);
      if (!next.isAfter(now)) {
        next = tz.TZDateTime(tz.local, now.year, now.month, now.day + 1,
            prayer.hour, prayer.minute);
      }
      await _localNotifications.zonedSchedule(
        prayer.id,
        'Silah · ${prayer.name} Adhan',
        'It is time for ${prayer.name} prayer$bodySuffix.',
        next,
        _prayerNotificationDetails,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.wallClockTime,
        androidScheduleMode: scheduleMode,
        matchDateTimeComponents: DateTimeComponents.time,
      );
    }
    final resolvedSourceKey = sourceKey?.trim().isNotEmpty == true
        ? sourceKey!.trim()
        : 'unknown';
    final signature = '$resolvedSourceKey|${prayerTimesSignature(prayerTimes)}';
    await _storage.write(key: _prayerAlarmEnabledKey, value: 'true');
    await _storage.write(key: _prayerAlarmSourceKey, value: resolvedSourceKey);
    await _storage.write(key: _prayerAlarmSignatureKey, value: signature);
  }

  (int, String) _nextTestPrayerTarget(Map<String, dynamic>? prayerTimes) {
    if (prayerTimes == null) return _prayers.values.first;
    final now = tz.TZDateTime.now(tz.local);
    (int, String)? earliestFuture;
    tz.TZDateTime? earliestTime;

    for (final entry in _prayers.entries) {
      final raw = prayerTimes[entry.key]?.toString();
      final parsed = raw == null ? null : _parsePrayerTime(raw);
      if (parsed == null) continue;
      final candidate = tz.TZDateTime(
          tz.local, now.year, now.month, now.day, parsed.$1, parsed.$2);
      if (candidate.isAfter(now) &&
          (earliestTime == null || candidate.isBefore(earliestTime))) {
        earliestTime = candidate;
        earliestFuture = entry.value;
      }
    }
    return earliestFuture ?? _prayers.values.first;
  }

  (int, int)? _parsePrayerTime(String value) {
    final match = RegExp(r'(\d{1,2}):(\d{2})\s*(AM|PM)?', caseSensitive: false)
        .firstMatch(value);
    if (match == null) return null;
    var hour = int.parse(match.group(1)!);
    final minute = int.parse(match.group(2)!);
    final suffix = match.group(3)?.toUpperCase();
    if (minute > 59 || hour > 23) return null;
    if (suffix == 'AM') {
      if (hour == 12) hour = 0;
    } else if (suffix == 'PM') {
      if (hour < 12) hour += 12;
    }
    return (hour, minute);
  }
}
