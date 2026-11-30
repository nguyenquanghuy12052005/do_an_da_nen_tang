import 'firebase_session.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/material.dart';

import '../features/learning/presentation/practice_page.dart';
import '../features/learning/presentation/learning_page.dart';
import '../features/admin/data/admin_providers.dart';
import '../features/admin/presentation/admin_page.dart';

import 'package:go_router/go_router.dart';
import 'package:lingosign_ai/app/shell.dart';
import 'package:lingosign_ai/features/home/presentation/home_page.dart';
import 'package:lingosign_ai/features/dictionary/presentation/dictionary_page.dart';
import 'package:lingosign_ai/features/history/presentation/history_page.dart';
import 'package:lingosign_ai/features/settings/presentation/settings_page.dart';

final appRouterProvider = Provider<GoRouter>((ref) {
  final locked = ref.watch(
    accountAccessProvider.select((access) => access.value?.locked ?? false),
  );
  final session = ref.watch(firebaseSessionProvider);
  final blocked = session?.user != null && locked;
  final canLearn = session?.user != null && !blocked;
  final router = GoRouter(
    initialLocation: '/',
    redirect: (context, state) {
      final path = state.uri.path;
      if (blocked) {
        return path == '/account-blocked' ? null : '/account-blocked';
      }
      if (path == '/account-blocked') return '/settings';
      return !canLearn && (path == '/learning' || path == '/practice')
          ? '/settings'
          : null;
    },
    routes: [
      GoRoute(
        path: '/account-blocked',
        builder: (context, state) => Scaffold(
          appBar: AppBar(title: const Text('Tài khoản bị khóa')),
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.lock_outline, size: 48),
                  const SizedBox(height: 16),
                  const Text(
                    'Tài khoản của bạn đang bị chặn truy cập. '
                    'Hãy liên hệ quản trị viên để được mở lại.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  OutlinedButton(
                    onPressed: () async {
                      try {
                        await session?.auth.signOut();
                      } catch (_) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Không đăng xuất được. Hãy thử lại.',
                              ),
                            ),
                          );
                        }
                      }
                    },
                    child: const Text('Đăng xuất'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      GoRoute(path: '/admin', builder: (context, state) => const AdminPage()),
      GoRoute(
        path: '/practice',
        builder: (context, state) => Scaffold(
          appBar: AppBar(title: const Text('Luyện tập')),
          body: SafeArea(
            child: PracticePage(
              target: state.uri.queryParameters['target'],
              lessonId: state.uri.queryParameters['lesson'],
              dailyReview: state.uri.queryParameters['review'] == 'daily',
            ),
          ),
        ),
      ),
      ShellRoute(
        builder: (context, state, child) => AppShell(
          location: state.uri.path,
          canLearn: canLearn,
          child: child,
        ),
        routes: [
          GoRoute(
            path: '/learning',
            builder: (context, state) => const LearningPage(),
          ),
          GoRoute(path: '/', builder: (context, state) => const HomePage()),
          GoRoute(
            path: '/dictionary',
            builder: (context, state) => const DictionaryPage(),
          ),
          GoRoute(
            path: '/history',
            builder: (context, state) => const HistoryPage(),
          ),
          GoRoute(
            path: '/settings',
            builder: (context, state) => const SettingsPage(),
          ),
        ],
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});
