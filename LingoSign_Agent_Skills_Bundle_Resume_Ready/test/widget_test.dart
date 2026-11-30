import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lingosign_ai/app/app.dart';
import 'package:lingosign_ai/app/router.dart';
import 'package:lingosign_ai/app/camera_gateway.dart';
import 'package:lingosign_ai/features/recognition/domain/entities/recognition_prediction.dart';
import 'package:lingosign_ai/app/local_data_providers.dart';
import 'package:lingosign_ai/features/history/domain/entities/recognition_record.dart';
import 'package:lingosign_ai/features/history/domain/repositories/recognition_history_repository.dart';

class FakeHistory implements RecognitionHistoryRepository {
  Uint8List? lastPhoto;
  final records = <RecognitionRecord>[];
  @override
  Future<void> saveConfirmed(
    RecognitionRecord record, {
    Uint8List? photo,
  }) async {
    lastPhoto = photo;
    records.add(record);
  }

  @override
  Stream<List<RecognitionRecord>> watchHistory({
    int? limit,
    RecognitionRecord? before,
    HistoryFilter filter = const HistoryFilter(),
  }) => Stream.value(
    records
        .where(
          (record) =>
              before == null || record.confirmedAt.isBefore(before.confirmedAt),
        )
        .take(limit ?? records.length)
        .toList(),
  );
  @override
  Future<void> delete(String id) async =>
      records.removeWhere((record) => record.id == id);
  @override
  Future<void> updateReview(
    String id, {
    bool? favorite,
    bool? incorrect,
    String? note,
  }) async {}
}

class FakeCameraGateway implements CameraGateway {
  FakeCameraGateway({this.nextResult = const CameraOpened()});

  CameraOpenResult nextResult;
  int opens = 0;
  int previewReads = 0;
  int closes = 0;
  int _generation = 0;
  Completer<void>? pendingOpen;
  final predictionEvents = StreamController<RecognitionPrediction>.broadcast();

  @override
  Stream<RecognitionPrediction> get predictions => predictionEvents.stream;

  @override
  Widget? get preview {
    previewReads++;
    return const ColoredBox(
      key: Key('fake-camera-preview'),
      color: Colors.black,
    );
  }

  @override
  Future<CameraOpenResult> open() async {
    opens++;
    final generation = _generation;
    await pendingOpen?.future;
    if (generation != _generation) {
      return const CameraOpenFailed(CameraOpenFailure.unavailable);
    }
    return nextResult;
  }

  @override
  Future<void> close() async {
    closes++;
    _generation++;
  }
}

class FakePhotoCamera extends FakeCameraGateway implements HistoryPhotoCamera {
  Completer<void>? photoGate;
  int captures = 0;

  @override
  Future<Uint8List?> captureHistoryPhoto() async {
    captures++;
    await photoGate?.future;
    return Uint8List.fromList([7, 8]);
  }
}

void main() {
  testWidgets(
    'manual confirmation corrects a frozen result, saves once and reads the phrase',
    (tester) async {
      final camera = FakeCameraGateway();
      final history = FakeHistory();
      String? spoken;
      const channel = MethodChannel('lingosign/device');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'speak') spoken = call.arguments as String;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            cameraGatewayProvider.overrideWithValue(camera),
            historyRepositoryProvider.overrideWithValue(history),
            supportedPracticeLabelsProvider.overrideWith(
              (ref) async => {'A', 'B', 'C'},
            ),
          ],
          child: const LingoSignApp(),
        ),
      );
      await tester.scrollUntilVisible(
        find.text('Tự lưu kết quả nhận diện'),
        300,
      );
      await tester.tap(find.text('Tự lưu kết quả nhận diện'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Bắt đầu camera'), -300);
      await tester.tap(find.text('Bắt đầu camera'));
      await tester.pumpAndSettle();

      Future<void> emit(String label) async {
        camera.predictionEvents.add(
          RecognitionPrediction(
            labelId: label,
            confidence: .9,
            timestamp: DateTime.utc(2026),
            isStable: false,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
      }

      await emit('A');
      await tester.scrollUntilVisible(find.text('Thử lại'), 250);
      await emit('B');
      await tester.scrollUntilVisible(find.textContaining('Kết quả: A'), -120);
      expect(find.textContaining('Kết quả: A'), findsOneWidget);
      expect(history.records, isEmpty);
      await tester.scrollUntilVisible(find.text('Thử lại'), 100);
      await tester.tap(find.text('Thử lại'));
      await tester.pump();
      expect(history.records, isEmpty);
      await emit('B');
      await tester.scrollUntilVisible(find.text('Sửa ký hiệu'), 150);
      await tester.tap(find.text('Sửa ký hiệu'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(OutlinedButton, 'C'));
      await tester.pumpAndSettle();
      expect(find.text('Chữ bạn chọn: C'), findsOneWidget);
      await tester.ensureVisible(find.text('Lưu kết quả'));
      await tester.tap(find.text('Lưu kết quả'));
      await tester.tap(find.text('Lưu kết quả'));
      await tester.pump();
      expect(history.records.single.label, 'C');
      expect(history.records.single.note, contains('AI dự đoán B'));
      expect(history.records.single.confidence, isNull);
      await tester.scrollUntilVisible(
        find.text('Đọc'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Đọc'));
      await tester.pumpAndSettle();
      expect(spoken, 'C');
      await tester.pumpWidget(const SizedBox());
      await camera.predictionEvents.close();
    },
  );

  testWidgets('progress, weak rejection and optional duplicate suppression', (
    tester,
  ) async {
    final camera = FakeCameraGateway();
    final history = FakeHistory();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          cameraGatewayProvider.overrideWithValue(camera),
          historyRepositoryProvider.overrideWithValue(history),
        ],
        child: const LingoSignApp(),
      ),
    );
    await tester.scrollUntilVisible(
      find.text('Tránh lưu ký hiệu trùng liên tiếp'),
      300,
    );
    await tester.ensureVisible(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Bắt đầu camera'), -300);
    await tester.tap(find.text('Bắt đầu camera'));
    await tester.pumpAndSettle();
    Future<void> emit(String? label, double confidence) async {
      camera.predictionEvents.add(
        RecognitionPrediction(
          labelId: label,
          confidence: confidence,
          timestamp: DateTime.utc(2026),
          isStable: false,
        ),
      );
      await tester.pump();
    }

    await tester.scrollUntilVisible(find.byType(LinearProgressIndicator), 300);
    await emit('A', .4);
    final previewReads = camera.previewReads;
    await emit('A', .35);
    await tester.pump(const Duration(milliseconds: 500));
    expect(camera.previewReads, previewReads);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      closeTo(.5, .1),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(history.records, isEmpty);
    expect(find.textContaining('Chưa nhận diện rõ'), findsOneWidget);
    await emit('A', .8);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(history.records.length, 1);
    await emit('A', .9);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(history.records.length, 1);
    await emit(null, 0);
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('Chưa thấy bàn tay'), findsOneWidget);
    await emit('A', .9);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(history.records.length, 2);
    expect(camera.closes, 0);
    await tester.pumpWidget(const SizedBox());
    await camera.predictionEvents.close();
  });
  testWidgets('opens history photo viewer and closes back to same page', (
    tester,
  ) async {
    final history = FakeHistory();
    history.records.add(
      RecognitionRecord(
        id: 'photo',
        signCode: 'A',
        label: 'A',
        confirmedAt: DateTime.utc(2026),
        imagePath: '/missing-history-photo.png',
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [historyRepositoryProvider.overrideWithValue(history)],
        child: const LingoSignApp(),
      ),
    );
    await tester.tap(find.text('Lịch sử').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Xem ảnh lớn'));
    await tester.pumpAndSettle();
    expect(find.text('Ảnh nhận diện: A'), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsOneWidget);
    await tester.tap(find.byTooltip('Đóng ảnh'));
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsNothing);
    expect(find.text('Trang 1'), findsOneWidget);
  });
  testWidgets('slow photo cannot pile up saves and camera resumes sampling', (
    tester,
  ) async {
    final gate = Completer<void>();
    final camera = FakePhotoCamera()..photoGate = gate;
    final history = FakeHistory();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          cameraGatewayProvider.overrideWithValue(camera),
          historyRepositoryProvider.overrideWithValue(history),
        ],
        child: const LingoSignApp(),
      ),
    );
    await tester.scrollUntilVisible(find.text('Bắt đầu camera'), 300);
    await tester.tap(find.text('Bắt đầu camera'));
    await tester.pumpAndSettle();
    Future<void> presentSign() async {
      camera.predictionEvents.add(
        RecognitionPrediction(
          labelId: 'A',
          confidence: 0.8,
          timestamp: DateTime.utc(2026),
          isStable: false,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
    }

    await presentSign();
    await presentSign();
    await presentSign();
    expect(camera.captures, 1);
    expect(history.records, isEmpty);
    gate.complete();
    await tester.pump();
    expect(history.records.length, 1);
    await presentSign();
    expect(camera.captures, 2);
    expect(history.records.length, 2);
    expect(history.lastPhoto, [7, 8]);
    expect(camera.closes, 0);
  });

  testWidgets('history has ten rows per page and supports previous/next', (
    tester,
  ) async {
    final history = FakeHistory();
    for (var i = 0; i < 12; i++) {
      history.records.add(
        RecognitionRecord(
          id: '$i',
          signCode: 'A',
          label: 'Row $i',
          confirmedAt: DateTime.utc(2026).subtract(Duration(seconds: i)),
        ),
      );
    }
    await tester.pumpWidget(
      ProviderScope(
        overrides: [historyRepositoryProvider.overrideWithValue(history)],
        child: const LingoSignApp(),
      ),
    );
    await tester.tap(find.text('Lịch sử').last);
    await tester.pumpAndSettle();
    expect(find.text('Trang 1'), findsOneWidget);
    await tester.tap(find.byTooltip('Trang sau'));
    await tester.pumpAndSettle();
    expect(find.text('Trang 2'), findsOneWidget);
    expect(find.text('Row 10'), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(
            find.byWidgetPredicate(
              (widget) => widget is IconButton && widget.tooltip == 'Trang sau',
            ),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(find.byTooltip('Trang trước'));
    await tester.pumpAndSettle();
    expect(find.text('Trang 1'), findsOneWidget);
  });
  testWidgets('shows honest recognition state and navigates between sections', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          historyRepositoryProvider.overrideWithValue(FakeHistory()),
          dictionaryProvider('').overrideWith((ref) async => []),
        ],
        child: const LingoSignApp(),
      ),
    );

    expect(find.text('Lấy mẫu 1 giây'), findsOneWidget);
    await tester.tap(find.text('Từ điển').last);
    await tester.pumpAndSettle();
    expect(
      find.text('Từ điển chưa có nội dung được xác minh.'),
      findsOneWidget,
    );

    await tester.tap(find.text('Lịch sử').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('Chưa có kết quả.'), findsOneWidget);
  });

  testWidgets('guest learning is locked and settings is the fifth tab', (
    tester,
  ) async {
    await tester.pumpWidget(const ProviderScope(child: LingoSignApp()));
    final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
    final learning = bar.destinations[3] as NavigationDestination;
    expect(learning.label, 'Học tập');
    expect(learning.enabled, isFalse);
    expect((bar.destinations[4] as NavigationDestination).label, 'Cài đặt');
    await tester.tap(find.text('Học tập'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      0,
    );

    final container = ProviderScope.containerOf(
      tester.element(find.byType(LingoSignApp)),
    );
    container.read(appRouterProvider).go('/practice?target=A');
    await tester.pumpAndSettle();
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      4,
    );
    expect(find.textContaining('Theo cách của bạn'), findsOneWidget);
  });

  testWidgets('switches Material theme to dark mode', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: LingoSignApp()));
    await tester.tap(find.text('Cài đặt').last);
    await tester.pumpAndSettle();

    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();

    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.dark,
    );
  });

  testWidgets('opens camera only on request and stops it', (tester) async {
    final camera = FakeCameraGateway();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [cameraGatewayProvider.overrideWithValue(camera)],
        child: const LingoSignApp(),
      ),
    );

    expect(camera.opens, 0);
    await tester.scrollUntilVisible(find.text('Bắt đầu camera'), 300);
    await tester.tap(find.text('Bắt đầu camera'));
    await tester.pumpAndSettle();
    expect(camera.opens, 1);
    expect(find.byKey(const Key('fake-camera-preview')), findsOneWidget);

    await tester.scrollUntilVisible(find.text('Dừng camera'), 300);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dừng camera'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(camera.closes, greaterThanOrEqualTo(1));
    await tester.scrollUntilVisible(find.text('Bắt đầu camera'), 300);
    expect(find.text('Bắt đầu camera'), findsOneWidget);
  });

  testWidgets('shows a permission denial and allows retry', (tester) async {
    final camera = FakeCameraGateway(
      nextResult: const CameraOpenFailed(CameraOpenFailure.denied),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [cameraGatewayProvider.overrideWithValue(camera)],
        child: const LingoSignApp(),
      ),
    );

    await tester.scrollUntilVisible(find.text('Bắt đầu camera'), 300);
    await tester.tap(find.text('Bắt đầu camera'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Chưa được cấp quyền camera'), findsOneWidget);
    expect(find.text('Bắt đầu camera'), findsOneWidget);
  });

  testWidgets('shows an explicitly experimental model prediction', (
    tester,
  ) async {
    final camera = FakeCameraGateway();
    final history = FakeHistory();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          cameraGatewayProvider.overrideWithValue(camera),
          historyRepositoryProvider.overrideWithValue(history),
        ],
        child: const LingoSignApp(),
      ),
    );
    await tester.scrollUntilVisible(find.text('Bắt đầu camera'), 300);
    await tester.tap(find.text('Bắt đầu camera'));
    await tester.pumpAndSettle();

    camera.predictionEvents.add(
      RecognitionPrediction(
        labelId: 'A',
        confidence: 0.75,
        timestamp: DateTime.utc(2026, 10, 17),
        isStable: false,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.scrollUntilVisible(find.text('Kết quả: A (75%)'), 300);
    expect(find.text('Kết quả: A (75%)'), findsOneWidget);
    expect(history.records.single.label, 'A');
    expect(camera.closes, 0);
  });

  testWidgets('closes camera in background and reopens on resume', (
    tester,
  ) async {
    final camera = FakeCameraGateway();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [cameraGatewayProvider.overrideWithValue(camera)],
        child: const LingoSignApp(),
      ),
    );
    await tester.scrollUntilVisible(find.text('Bắt đầu camera'), 300);
    await tester.tap(find.text('Bắt đầu camera'));
    await tester.pumpAndSettle();
    expect(camera.opens, 1);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpAndSettle();
    expect(camera.closes, greaterThanOrEqualTo(1));

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(camera.opens, 2);
    expect(find.byKey(const Key('fake-camera-preview')), findsOneWidget);
  });

  testWidgets('recovers when background interrupts camera initialization', (
    tester,
  ) async {
    final camera = FakeCameraGateway()..pendingOpen = Completer<void>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [cameraGatewayProvider.overrideWithValue(camera)],
        child: const LingoSignApp(),
      ),
    );
    await tester.scrollUntilVisible(find.text('Bắt đầu camera'), 300);
    await tester.tap(find.text('Bắt đầu camera'));
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    camera.pendingOpen!.complete();
    await tester.pumpAndSettle();

    expect(camera.opens, 2);
    expect(find.byKey(const Key('fake-camera-preview')), findsOneWidget);
  });
}
