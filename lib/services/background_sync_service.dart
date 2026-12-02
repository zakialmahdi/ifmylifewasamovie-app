import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:workmanager/workmanager.dart';

import '../supabase_config.dart';
import 'reminder_service.dart';

const String kBackgroundSyncUniqueName = 'imlwam_supabase_background_sync';
const String kBackgroundSyncTaskName = 'supabaseSocialAndReminderSync';

const List<String> _bgWeekdays = <String>[
  'Mon',
  'Tue',
  'Wed',
  'Thu',
  'Fri',
  'Sat',
  'Sun',
];

const List<String> _bgShortMonths = <String>[
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String _formatSceneDateLabel(String? isoDate) {
  if (isoDate == null || isoDate.isEmpty) return 'your scene';
  final parts = isoDate.split('-');
  if (parts.length != 3) return isoDate;
  final y = int.tryParse(parts[0]);
  final m = int.tryParse(parts[1]);
  final d = int.tryParse(parts[2]);
  if (y == null || m == null || d == null || m < 1 || m > 12) return isoDate;
  final dt = DateTime(y, m, d);
  return '${_bgWeekdays[dt.weekday - 1]}, ${_bgShortMonths[m - 1]} $d';
}

/// Top-level WorkManager entry point that wakes periodically on Android even
/// when the app has been closed for days or after device reboot.
/// Checks Supabase directly for new cheers, friend invites, accepted invites,
/// and refreshes the local daily reminder schedule.
@pragma('vm:entry-point')
void backgroundSyncDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    try {
      WidgetsFlutterBinding.ensureInitialized();
      DartPluginRegistrant.ensureInitialized();

      try {
        Supabase.instance.client;
      } catch (_) {
        await Supabase.initialize(
          url: kSupabaseUrl,
          publishableKey: kSupabasePublishableKey,
          authOptions: const FlutterAuthClientOptions(
            authFlowType: AuthFlowType.pkce,
          ),
        );
      }

      final sb = Supabase.instance.client;
      var session = sb.auth.currentSession;
      if (session == null) {
        return true;
      }

      if (session.isExpired) {
        try {
          final refreshed = await sb.auth.refreshSession();
          session = refreshed.session;
        } catch (e) {
          debugPrint('BackgroundSync: session refresh failed: $e');
          return true;
        }
      }

      final uid = sb.auth.currentUser?.id;
      if (uid == null) {
        return true;
      }

      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();

      final notifiedInviteIds = (prefs.getStringList('notified_invite_ids') ??
              const <String>[])
          .map(int.tryParse)
          .whereType<int>()
          .toSet();
      final notifiedAcceptedIds =
          (prefs.getStringList('notified_accepted_ids') ?? const <String>[])
              .map(int.tryParse)
              .whereType<int>()
              .toSet();
      final notifiedCheerKeys =
          (prefs.getStringList('notified_cheer_keys') ?? const <String>[])
              .toSet();

      final alreadySeeded = (prefs.getBool('bg_sync_seeded') ?? false) ||
          notifiedInviteIds.isNotEmpty ||
          notifiedAcceptedIds.isNotEmpty ||
          notifiedCheerKeys.isNotEmpty;

      // 1. Check friendships for new incoming requests & newly accepted invites
      final newPendingInvites = <({int id, String requesterId})>[];
      final newAcceptedInvites = <({int id, String addresseeId})>[];
      final lookupProfileIds = <String>{};

      try {
        final rels = await sb
            .from('friendships')
            .select('id, requester_id, addressee_id, status')
            .or('requester_id.eq.$uid,addressee_id.eq.$uid');

        for (final r in rels) {
          final relId = (r['id'] as num?)?.toInt();
          final reqId = r['requester_id'] as String?;
          final addId = r['addressee_id'] as String?;
          final status = r['status'] as String?;
          if (relId == null || reqId == null || addId == null) continue;

          if (status == 'pending' && addId == uid) {
            if (notifiedInviteIds.add(relId) && alreadySeeded) {
              newPendingInvites.add((id: relId, requesterId: reqId));
              lookupProfileIds.add(reqId);
            }
          } else if (status == 'accepted' && reqId == uid) {
            if (notifiedAcceptedIds.add(relId) && alreadySeeded) {
              newAcceptedInvites.add((id: relId, addresseeId: addId));
              lookupProfileIds.add(addId);
            }
          }
        }
      } catch (e) {
        debugPrint('BackgroundSync friendships error: $e');
      }

      // 2. Check user's recent scenes + incoming cheers
      final sceneDateById = <int, String>{};
      final todayNow = DateTime.now();
      final todayIso =
          '${todayNow.year}-${todayNow.month.toString().padLeft(2, '0')}-${todayNow.day.toString().padLeft(2, '0')}';
      var savedToday = false;

      try {
        final myScenes = await sb
            .from('scenes')
            .select('id, scene_date')
            .eq('user_id', uid)
            .order('scene_date', ascending: false)
            .limit(60);

        for (final s in myScenes) {
          final sid = (s['id'] as num?)?.toInt();
          final dateStr = s['scene_date'] as String?;
          if (sid != null && dateStr != null) {
            sceneDateById[sid] = dateStr;
            if (dateStr == todayIso) {
              savedToday = true;
            }
          }
        }
      } catch (e) {
        debugPrint('BackgroundSync scenes error: $e');
      }

      final newCheers = <({int sceneId, String cheererId})>[];
      if (sceneDateById.isNotEmpty) {
        try {
          final cheers = await sb
              .from('scene_cheers')
              .select('scene_id, user_id')
              .inFilter('scene_id', sceneDateById.keys.toList());

          for (final c in cheers) {
            final sid = (c['scene_id'] as num?)?.toInt();
            final cid = c['user_id'] as String?;
            if (sid == null || cid == null || cid == uid) continue;
            final key = '${sid}_$cid';
            if (notifiedCheerKeys.add(key) && alreadySeeded) {
              newCheers.add((sceneId: sid, cheererId: cid));
              lookupProfileIds.add(cid);
            }
          }
        } catch (e) {
          debugPrint('BackgroundSync scene_cheers error: $e');
        }
      }

      // 3. Batch-fetch profiles for any new notifications to display names/handles
      final profileById = <String, Map<String, dynamic>>{};
      if (lookupProfileIds.isNotEmpty) {
        try {
          final profs = await sb
              .from('profiles')
              .select('id, display_name, handle')
              .inFilter('id', lookupProfileIds.toList());
          for (final p in profs) {
            final pid = p['id'] as String?;
            if (pid != null) profileById[pid] = p;
          }
        } catch (e) {
          debugPrint('BackgroundSync profiles lookup error: $e');
        }
      }

      // 4. Dispatch local Android notifications
      for (final inv in newPendingInvites) {
        final p = profileById[inv.requesterId];
        final name = (p?['display_name'] as String?)?.trim();
        final handle = (p?['handle'] as String?)?.trim();
        await ReminderService.instance.showReelInviteNotification(
          inviterName: (name != null && name.isNotEmpty) ? name : 'co-star',
          inviterHandle: (handle != null && handle.isNotEmpty) ? handle : '@costar',
          inviteId: inv.id,
        );
      }

      for (final acc in newAcceptedInvites) {
        final p = profileById[acc.addresseeId];
        final name = (p?['display_name'] as String?)?.trim();
        final handle = (p?['handle'] as String?)?.trim();
        await ReminderService.instance.showReelAcceptedNotification(
          friendName: (name != null && name.isNotEmpty) ? name : 'co-star',
          friendHandle: (handle != null && handle.isNotEmpty) ? handle : '@costar',
        );
      }

      for (final ch in newCheers) {
        final p = profileById[ch.cheererId];
        final name = (p?['display_name'] as String?)?.trim();
        final handle = (p?['handle'] as String?)?.trim();
        await ReminderService.instance.showSceneCheerNotification(
          cheererName: (name != null && name.isNotEmpty) ? name : 'a co-star',
          cheererHandle: (handle != null && handle.isNotEmpty) ? handle : '',
          sceneDate: _formatSceneDateLabel(sceneDateById[ch.sceneId]),
          sceneId: ch.sceneId,
        );
      }

      // 5. Persist updated deduplication sets back to SharedPreferences
      await prefs.setStringList(
        'notified_invite_ids',
        notifiedInviteIds.map((e) => e.toString()).toList(),
      );
      await prefs.setStringList(
        'notified_accepted_ids',
        notifiedAcceptedIds.map((e) => e.toString()).toList(),
      );
      await prefs.setStringList(
        'notified_cheer_keys',
        notifiedCheerKeys.toList(),
      );
      await prefs.setBool('bg_sync_seeded', true);

      // 6. Keep the daily soundtrack AlarmManager schedule continuously topped up
      try {
        bool dailyReminder = true;
        int reminderHour = 21;
        int reminderMinute = 0;

        try {
          final docs = await getApplicationDocumentsDirectory();
          final file = File('${docs.path}/reminder.json');
          if (await file.exists()) {
            final decoded = jsonDecode(await file.readAsString());
            if (decoded is Map<String, dynamic>) {
              reminderHour =
                  ((decoded['hour'] as num?)?.toInt() ?? reminderHour).clamp(0, 23);
              reminderMinute =
                  ((decoded['minute'] as num?)?.toInt() ?? reminderMinute)
                      .clamp(0, 59);
              dailyReminder = (decoded['enabled'] as bool?) ?? dailyReminder;
            }
          }
        } catch (_) {}

        try {
          final prof = await sb
              .from('profiles')
              .select('daily_reminder, reminder_hour, reminder_minute')
              .eq('id', uid)
              .maybeSingle();
          if (prof != null) {
            dailyReminder = (prof['daily_reminder'] as bool?) ?? dailyReminder;
            reminderHour =
                ((prof['reminder_hour'] as num?)?.toInt() ?? reminderHour)
                    .clamp(0, 23);
            reminderMinute =
                ((prof['reminder_minute'] as num?)?.toInt() ?? reminderMinute)
                    .clamp(0, 59);
          }
        } catch (_) {}

        await ReminderService.instance.reschedule(
          enabled: dailyReminder,
          hour: reminderHour,
          minute: reminderMinute,
          skipToday: savedToday,
        );
      } catch (e) {
        debugPrint('BackgroundSync reminder reschedule error: $e');
      }

      return true;
    } catch (e) {
      debugPrint('BackgroundSync dispatcher error: $e');
      return true;
    }
  });
}

/// Manages periodic Supabase background sync via Android WorkManager so
/// cheers, friend invites, and daily reminders work even while the app is closed.
class BackgroundSyncService {
  BackgroundSyncService._();
  static final BackgroundSyncService instance = BackgroundSyncService._();

  bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  bool _initialized = false;

  Future<void> init() async {
    if (!isSupported || _initialized) return;
    try {
      await Workmanager().initialize(backgroundSyncDispatcher);
      _initialized = true;
    } catch (e) {
      debugPrint('BackgroundSyncService.init failed: $e');
    }
  }

  Future<void> registerPeriodicSync() async {
    if (!isSupported) return;
    await init();
    if (!_initialized) return;
    try {
      await Workmanager().registerPeriodicTask(
        kBackgroundSyncUniqueName,
        kBackgroundSyncTaskName,
        frequency: const Duration(minutes: 15),
        existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
        constraints: Constraints(
          networkType: NetworkType.connected,
        ),
      );
    } catch (e) {
      debugPrint('BackgroundSyncService.registerPeriodicSync failed: $e');
    }
  }

  Future<void> cancelSync() async {
    if (!isSupported || !_initialized) return;
    try {
      await Workmanager().cancelByUniqueName(kBackgroundSyncUniqueName);
    } catch (e) {
      debugPrint('BackgroundSyncService.cancelSync failed: $e');
    }
  }
}
