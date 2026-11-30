import '../../../app/silent_moon_art.dart';
import '../../../app/theme/app_theme.dart';
import '../../../app/design_components.dart';
import '../../../app/firebase_session.dart';

import 'dart:async';

import 'package:go_router/go_router.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lingosign_ai/app/camera_gateway.dart';
import 'package:lingosign_ai/app/local_data_providers.dart';
import 'package:lingosign_ai/features/history/domain/entities/recognition_record.dart';
import 'package:lingosign_ai/features/recognition/domain/usecases/select_window_prediction.dart';
import 'package:lingosign_ai/features/recognition/domain/usecases/recognition_save_policy.dart';
import 'package:lingosign_ai/features/recognition/domain/entities/recognition_prediction.dart';

class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage>
    with WidgetsBindingObserver {
  bool _opening = false;
  bool _active = false;
  bool _resumeWhenForeground = false;
  bool _foreground = true;
  bool _interruptedByBackground = false;
  String? _message;
  CameraGateway? _gateway;
  StreamSubscription<RecognitionPrediction>? _predictionSubscription;
  RecognitionPrediction? _latestPrediction;
  final _window = SelectWindowPrediction();
  Timer? _windowTimer;
  bool _saveInProgress = false;
  int _recordSequence = 0;
  final _savePolicy = RecognitionSavePolicy();
  bool _avoidDuplicates = false;
  bool _autoSave = true;
  RecognitionPrediction? _pendingConfirmation;
  String? _correctedLabel;
  String _phrase = '';

  Future<void> _correctPrediction(RecognitionPrediction prediction) async {
    final supported = await ref
        .read(supportedPracticeLabelsProvider.future)
        .catchError((Object _) => <String>{});
    if (!mounted || !identical(_pendingConfirmation, prediction)) return;
    if (supported.isEmpty) {
      setState(
        () => _recognitionStatus = 'Không tải được danh sách ký hiệu để sửa.',
      );
      return;
    }
    final labels = supported.toList()..sort();
    final selected = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Chọn ký hiệu đúng'),
        scrollable: true,
        content: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final label in labels)
              OutlinedButton(
                onPressed: () => Navigator.pop(dialogContext, label),
                child: Text(label),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Hủy'),
          ),
        ],
      ),
    );
    if (!mounted ||
        selected == null ||
        !identical(_pendingConfirmation, prediction)) {
      return;
    }
    setState(() => _correctedLabel = selected);
  }

  Future<void> _readPhrase() async {
    try {
      await const MethodChannel('lingosign/device')
          .invokeMethod<void>('speak', _phrase.trim());
    } on PlatformException {
      if (mounted) _speechUnavailable();
    } on MissingPluginException {
      if (mounted) _speechUnavailable();
    }
  }

  void _speechUnavailable() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Thiết bị chưa có giọng tiếng Việt ngoại tuyến.'),
      ),
    );
  }

  bool _noHand = true;
  String? _recognitionStatus;
  final _progress = ValueNotifier<double>(0);
  Timer? _progressTimer;
  Timer? _absenceTimer;

  void _collectPrediction(RecognitionPrediction prediction) {
    if (!mounted || !_active || _pendingConfirmation != null) return;
    if (_noHand != prediction.isUnknown) {
      setState(() => _noHand = prediction.isUnknown);
    }
    if (prediction.isUnknown) {
      _absenceTimer ??= Timer(const Duration(seconds: 1), () {
        _absenceTimer = null;
        _savePolicy.reset();
        _resetWindow();
        if (mounted) setState(() => _recognitionStatus = null);
      });
    } else {
      _absenceTimer?.cancel();
      _absenceTimer = null;
    }
    if (_saveInProgress) return;
    _window.add(prediction);
    if (!prediction.isUnknown && _windowTimer == null) {
      _progress.value = 0;
      setState(() {
        _recognitionStatus = 'Đang lấy mẫu trong 1 giây…';
      });
      _progressTimer = Timer.periodic(const Duration(milliseconds: 50), (
        timer,
      ) {
        if (mounted) _progress.value = (timer.tick / 20).clamp(0, 1);
      });
      _windowTimer = Timer(const Duration(seconds: 1), _finishWindow);
    }
  }

  void _finishWindow() {
    _windowTimer = null;
    _progressTimer?.cancel();
    _progressTimer = null;
    final best = _window.take();
    if (!mounted || !_active || best == null) return;
    _progress.value = 1;
    setState(() {
      _latestPrediction = best;
    });
    if (!_savePolicy.isConfident(best)) {
      setState(() => _recognitionStatus = 'Chưa nhận diện rõ. Hãy thử lại.');
      return;
    }
    if (_avoidDuplicates && _savePolicy.isDuplicate(best)) {
      setState(
        () => _recognitionStatus =
            'Đã lưu ký hiệu này. Đổi ký hiệu hoặc rút tay 1 giây.',
      );
      return;
    }
    if (!_autoSave) {
      _absenceTimer?.cancel();
      _absenceTimer = null;
      setState(() {
        _pendingConfirmation = best;
        _recognitionStatus = 'Kiểm tra ký hiệu rồi lưu hoặc thử lại.';
      });
      return;
    }
    _savePrediction(best);
  }

  void _discardConfirmation() {
    _resetWindow();
    setState(() {
      _pendingConfirmation = null;
      _correctedLabel = null;
      _latestPrediction = null;
      _recognitionStatus = null;
    });
  }

  void _savePrediction(RecognitionPrediction best) {
    if (!_active ||
        _saveInProgress ||
        (!_autoSave && !identical(_pendingConfirmation, best))) {
      return;
    }
    final manual = !_autoSave;
    final label = _correctedLabel ?? best.labelId!;
    final corrected = label != best.labelId;
    _saveInProgress = true;
    setState(() {
      _pendingConfirmation = null;
      _recognitionStatus = 'Đang lưu kết quả…';
    });
    _savePolicy.saved(best);
    final now = DateTime.now();
    final record = RecognitionRecord(
      id: '${now.microsecondsSinceEpoch}-${_recordSequence++}',
      signCode: label,
      label: label,
      confirmedAt: now,
      confidence: corrected ? null : best.confidence,
      incorrect: corrected,
      note: corrected
          ? 'AI dự đoán ${best.labelId} (${(best.confidence * 100).round()}%).'
          : null,
    );
    final repository = ref.read(historyRepositoryProvider);
    final camera = _gateway;
    final photo = _autoSave && camera is HistoryPhotoCamera
        ? (camera as HistoryPhotoCamera).captureHistoryPhoto()
        : null;
    unawaited(() async {
      try {
        final bytes = await photo;
        await repository.saveConfirmed(record, photo: bytes);
        if (mounted && _active && identical(_latestPrediction, best)) {
          setState(() {
            _correctedLabel = null;
            if (manual && RegExp(r'^[A-Z]$').hasMatch(label)) _phrase += label;
            _recognitionStatus = 'Đã lưu kết quả vào lịch sử.';
          });
        }
        if (photo != null && bytes == null && mounted) {
          setState(
            () => _message = 'Đã lưu kết quả nhưng không chụp được ảnh.',
          );
        }
      } catch (_) {
        if (mounted && _active && identical(_latestPrediction, best)) {
          _savePolicy.reset();
          setState(() {
            if (!_autoSave) _pendingConfirmation = best;
            _recognitionStatus = 'Không lưu được lịch sử. Hãy thử lại.';
          });
        }
      } finally {
        _saveInProgress = false;
      }
    }());
  }

  void _resetWindow() {
    _windowTimer?.cancel();
    _windowTimer = null;
    _progressTimer?.cancel();
    _progressTimer = null;
    _progress.value = 0;
    _window.take();
  }

  Future<void>? _openingTask;
  Future<void> _backgroundClose = Future<void>.value();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      if (!_foreground) return;
      _foreground = false;
      _interruptedByBackground = true;
      _backgroundClose = _closeForBackground();
      unawaited(_backgroundClose);
    } else if (state == AppLifecycleState.resumed) {
      _foreground = true;
      if (_resumeWhenForeground) unawaited(_resumeCamera());
    }
  }

  void _startCamera() {
    if (_opening || _active) return;
    _resumeWhenForeground = true;
    _openingTask = _openCamera();
    unawaited(_openingTask);
  }

  Future<void> _resumeCamera() async {
    await _backgroundClose;
    await _openingTask;
    if (!mounted || !_foreground || !_resumeWhenForeground || _active) return;
    _interruptedByBackground = false;
    _startCamera();
  }

  Future<void> _openCamera() async {
    setState(() {
      _opening = true;
      _message = null;
      _latestPrediction = null;
      _pendingConfirmation = null;
      _correctedLabel = null;
      _noHand = true;
      _recognitionStatus = null;
      _savePolicy.reset();
    });
    CameraOpenResult result;
    try {
      final CameraGateway gateway = ref.read(cameraGatewayProvider);
      _gateway = gateway;
      result = await gateway.open();
    } on Exception {
      result = const CameraOpenFailed(CameraOpenFailure.unavailable);
    }
    if (!mounted) return;
    if (!_resumeWhenForeground) {
      setState(() => _opening = false);
      return;
    }
    if (!_foreground && result is CameraOpened) {
      try {
        await _gateway?.close();
      } on Exception catch (error, stack) {
        debugPrint('Camera cleanup after background failed: $error\n$stack');
      }
      if (!mounted) return;
      result = const CameraOpenFailed(CameraOpenFailure.unavailable);
    }
    if (result is CameraOpened) {
      _predictionSubscription = _gateway!.predictions.listen(
        _collectPrediction,
      );
    }
    setState(() {
      _opening = false;
      _active = result is CameraOpened;
      if (result case CameraOpenFailed(:final reason)) {
        if (!_interruptedByBackground) _resumeWhenForeground = false;
        _message = switch (reason) {
          CameraOpenFailure.denied => 'Chưa được cấp quyền camera. Bạn có thể bật quyền trong Cài đặt thiết bị rồi thử lại.',
          CameraOpenFailure.restricted =>
            'Quyền camera đang bị giới hạn trên thiết bị này.',
          CameraOpenFailure.noCamera => 'Thiết bị không có camera khả dụng.',
          CameraOpenFailure.unavailable =>
            'Không thể mở camera lúc này. Vui lòng thử lại.',
        };
      }
    });
  }

  void _stopCamera() {
    _resumeWhenForeground = false;
    unawaited(_closeCamera());
  }

  Future<void> _closeCamera() async {
    _resetWindow();
    _absenceTimer?.cancel();
    _absenceTimer = null;
    _savePolicy.reset();
    if (mounted) {
      setState(() {
        _active = false;
        _pendingConfirmation = null;
        _correctedLabel = null;
        _latestPrediction = null;
      });
    }
    final closeTask = _gateway?.close();
    final subscription = _predictionSubscription;
    _predictionSubscription = null;
    if (subscription != null) unawaited(subscription.cancel());
    try {
      await closeTask;
    } on Exception {
      if (mounted) setState(() => _message = 'Không thể đóng camera an toàn.');
    }
  }

  Future<void> _closeForBackground() async {
    if (!_active && !_opening) return;
    if (mounted) setState(() => _active = false);
    await _closeCamera();
  }

  @override
  void dispose() {
    _absenceTimer?.cancel();
    _resetWindow();
    _progress.dispose();
    WidgetsBinding.instance.removeObserver(this);
    final subscription = _predictionSubscription;
    if (subscription != null) unawaited(subscription.cancel());
    final gateway = _gateway;
    if (gateway != null) {
      unawaited(
        gateway.close().catchError((Object error) {
          debugPrint('Camera close failed on dispose: $error');
        }),
      );
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final preview = _active ? _gateway?.preview : null;
    final canLearn = ref.watch(firebaseSessionProvider)?.user != null;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const SectionHeading(
          title: 'Nhận diện ký hiệu',
          subtitle: 'Giữ bàn tay trong khung hình, ở nơi đủ sáng.',
          icon: Icons.sign_language_outlined,
          margin: EdgeInsets.zero,
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: const [
            Chip(
              avatar: Icon(Icons.shield_outlined, size: 18),
              label: Text('Xử lý trên thiết bị'),
            ),
            Chip(
              avatar: Icon(Icons.timer_outlined, size: 18),
              label: Text('Lấy mẫu 1 giây'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (_message != null) ...[
          Text(
            _message!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          const SizedBox(height: 8),
        ],
        FilledButton.icon(
          onPressed: _opening ? null : (_active ? _stopCamera : _startCamera),
          icon: Icon(_active ? Icons.stop : Icons.videocam),
          label: Text(_active ? 'Dừng camera' : 'Bắt đầu camera'),
        ),
        const SizedBox(height: 16),
        AspectRatio(
          aspectRatio: preview == null
              ? 1 / MediaQuery.textScalerOf(context).scale(1)
              : 1,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(28),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Theme.of(context).brightness == Brightness.dark
                    ? AppTheme.midnight
                    : AppAccents.tint(context, AppAccents.colors[0]),
              ),
              child:
                  preview ??
                  Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 24),
                          child: SizedBox(height: 132, child: SilentMoonArt()),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'Sẵn sàng nhận diện',
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Đưa tay vào khung hình',
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        if (_active) ...[
          Semantics(
            liveRegion: true,
            child: Text(
              _noHand && _pendingConfirmation == null
                  ? 'Chưa thấy bàn tay — đưa toàn bộ bàn tay vào khung hình'
                  : _latestPrediction == null
                  ? 'Giữ tay trong khung hình'
                  : _latestPrediction!.isUnknown
                  ? 'Chưa thấy bàn tay'
                  : 'Kết quả: ${_latestPrediction!.labelId} '
                        '(${(_latestPrediction!.confidence * 100).toStringAsFixed(0)}%)',
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          const SizedBox(height: 8),
          ValueListenableBuilder<double>(
            valueListenable: _progress,
            builder: (context, progress, _) => LinearProgressIndicator(
              value: progress,
              semanticsLabel: 'Tiến trình lấy mẫu 1 giây',
            ),
          ),
          if (_recognitionStatus != null) Text(_recognitionStatus!),
          if (_correctedLabel case final label?) Text('Chữ bạn chọn: $label'),
          if (_pendingConfirmation case final prediction?)
            Wrap(
              spacing: 8,
              children: [
                FilledButton(
                  onPressed: () => _savePrediction(prediction),
                  child: const Text('Lưu kết quả'),
                ),
                OutlinedButton(
                  onPressed: () => _correctPrediction(prediction),
                  child: const Text('Sửa ký hiệu'),
                ),
                OutlinedButton(
                  onPressed: _discardConfirmation,
                  child: const Text('Thử lại'),
                ),
              ],
            ),
          const SizedBox(height: 16),
        ],
        if (!_autoSave || _phrase.isNotEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Ghép chữ',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  if (_phrase.isEmpty)
                    const Text('Lưu một chữ đã xác nhận để bắt đầu.')
                  else
                    SelectableText(
                      _phrase,
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                  Wrap(
                    spacing: 8,
                    children: [
                      TextButton(
                        onPressed: _phrase.isEmpty || _phrase.endsWith(' ')
                            ? null
                            : () => setState(() => _phrase += ' '),
                        child: const Text('Thêm khoảng trắng'),
                      ),
                      TextButton(
                        onPressed: _phrase.isEmpty
                            ? null
                            : () => setState(
                                () => _phrase = _phrase.substring(
                                  0,
                                  _phrase.length - 1,
                                ),
                              ),
                        child: const Text('Xóa ký tự cuối'),
                      ),
                      FilledButton.icon(
                        onPressed: _phrase.trim().isEmpty ? null : _readPhrase,
                        icon: const Icon(Icons.volume_up_outlined),
                        label: const Text('Đọc'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        Card(
          color: AppAccents.tint(context, AppAccents.colors[1]),
          child: ListTile(
            leading: AccentIcon(
              Icons.school_outlined,
              accent: AppAccents.colors[1],
            ),
            title: Text(
              canLearn ? 'Luyện tập và kiểm tra' : 'Đăng nhập để luyện tập',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () {
              if (_active || _opening) _stopCamera();
              if (canLearn) {
                context.push('/practice');
              } else {
                context.go('/settings');
              }
            },
          ),
        ),
        const SizedBox(height: 12),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Tự lưu kết quả nhận diện'),
          subtitle: const Text('Bỏ chọn để xác nhận trước khi lưu.'),
          value: _autoSave,
          onChanged: (value) {
            if (_pendingConfirmation != null) _discardConfirmation();
            setState(() => _autoSave = value ?? true);
          },
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Tránh lưu ký hiệu trùng liên tiếp'),
          subtitle: const Text('Đổi ký hiệu hoặc rút tay 1 giây để lưu lại.'),
          value: _avoidDuplicates,
          onChanged: (value) => setState(() {
            _avoidDuplicates = value;
            _savePolicy.reset();
          }),
        ),
        if (_opening) const Center(child: CircularProgressIndicator()),
      ],
    );
  }
}
