import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

/// Top-level background handler registered with Firebase Messaging.
/// Must remain a top-level function annotated with `@pragma('vm:entry-point')`
/// so Android's background isolate can execute it when the app is terminated.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    await Firebase.initializeApp();
  } catch (_) {}
}

/// Manages Firebase Cloud Messaging (FCM) initialization, device token lifecycle,
/// and foreground/tap routing while keeping all data and triggers in Supabase.
class PushNotificationService {
  PushNotificationService._();
  static final PushNotificationService instance = PushNotificationService._();

  bool get isSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  bool _initialized = false;
  bool _tokenRegistered = false;
  String? _currentToken;
  Map<String, dynamic>? _pendingInitialData;

  StreamSubscription<RemoteMessage>? _fgSub;
  StreamSubscription<RemoteMessage>? _openSub;
  StreamSubscription<String>? _tokenSub;

  bool get isInitialized => _initialized;
  bool get isTokenRegistered => _tokenRegistered;
  String? get currentToken => _currentToken;

  void Function(RemoteMessage message)? onForegroundMessage;
  void Function(Map<String, dynamic> data)? onNotificationOpened;
  Future<void> Function(String token, String platform)? onTokenChanged;

  String get platformName =>
      defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android';

  /// Initializes Firebase Core and FCM listeners on supported mobile targets.
  /// Fails gracefully if `google-services.json` is not yet configured.
  Future<void> init() async {
    if (!isSupported || _initialized) return;
    try {
      await Firebase.initializeApp();
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);

      await _fgSub?.cancel();
      _fgSub = FirebaseMessaging.onMessage.listen((msg) {
        onForegroundMessage?.call(msg);
      });

      await _openSub?.cancel();
      _openSub = FirebaseMessaging.onMessageOpenedApp.listen((msg) {
        onNotificationOpened?.call(msg.data);
      });

      await _tokenSub?.cancel();
      // Keep FCM registration token flow until backend migrates to FID opt-in.
      // ignore: deprecated_member_use
      _tokenSub = FirebaseMessaging.instance.onTokenRefresh.listen((token) {
        _currentToken = token;
        if (onTokenChanged != null) {
          unawaited(onTokenChanged!(token, platformName));
        }
      });

      final initial = await FirebaseMessaging.instance.getInitialMessage();
      if (initial != null) {
        _pendingInitialData = Map<String, dynamic>.from(initial.data);
      }

      _initialized = true;
    } catch (e) {
      debugPrint('PushNotificationService.init skipped/failed: $e');
    }
  }

  /// Returns and clears the notification data payload if the app was cold-launched
  /// by tapping an FCM push notification.
  Map<String, dynamic>? consumeInitialLaunchData() {
    final data = _pendingInitialData;
    _pendingInitialData = null;
    return data;
  }

  /// Requests OS notification permission, retrieves the FCM registration token,
  /// and persists it via [saveFn].
  Future<String?> registerDeviceToken(
    Future<void> Function(String token, String platform) saveFn,
  ) async {
    if (!isSupported) return null;
    await init();
    if (!_initialized) return null;
    try {
      await FirebaseMessaging.instance.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      // ignore: deprecated_member_use
      final token = await FirebaseMessaging.instance.getToken();
      if (token == null || token.trim().isEmpty) return null;
      await saveFn(token, platformName);
      _currentToken = token;
      _tokenRegistered = true;
      return token;
    } catch (e) {
      debugPrint('PushNotificationService.registerDeviceToken failed: $e');
      return null;
    }
  }

  /// Clears cached token flags synchronously when signing out locally/in demo mode.
  void clearLocalTokenState() {
    _tokenRegistered = false;
    _currentToken = null;
  }

  /// Removes the current device's FCM token from Supabase via [deleteFn]
  /// (used on sign-out or account deletion).
  Future<void> unregisterDeviceToken(
    Future<void> Function(String token) deleteFn,
  ) async {
    final tok = _currentToken;
    clearLocalTokenState();
    if (tok == null || tok.isEmpty) return;
    try {
      await deleteFn(tok);
    } catch (e) {
      debugPrint('PushNotificationService.unregisterDeviceToken failed: $e');
    }
  }
}
