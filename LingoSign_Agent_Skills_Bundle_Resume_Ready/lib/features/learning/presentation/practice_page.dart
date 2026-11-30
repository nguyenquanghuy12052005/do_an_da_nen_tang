import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/camera_gateway.dart';
import '../../../app/local_data_providers.dart';
import '../../../app/design_components.dart';
import '../../dictionary/presentation/sign_image_zoom.dart';
import '../../recognition/domain/entities/recognition_prediction.dart';
import '../../recognition/domain/usecases/select_window_prediction.dart';
import '../domain/practice_session.dart';
import 'practice_mascot.dart';

class PracticePage extends ConsumerStatefulWidget {
  const PracticePage({
    super.key,
    this.target,
    this.lessonId,
    this.dailyReview = false,
  });
  final String? target;
  final String? lessonId;
  final bool dailyReview;
  @override
  ConsumerState<PracticePage> createState() => _PracticePageState();
}

class _PracticePageState extends ConsumerState<PracticePage>
    with WidgetsBindingObserver {
  PracticeSession? _session;
  CameraGateway? _camera;
  StreamSubscription<RecognitionPrediction>? _subscription;
  Timer? _timer;
  final _window = SelectWindowPrediction();
  final _feedbackAnchor = GlobalKey();
  bool _active = false, _busy = false, _feedback = false, _disposed = false;
  String? _message;
  Future<void> _saves = Future.value();
  bool _foreground = true;
  int _generation = 0;
  bool _openingCamera = false;
  String? _selectedTarget;
  @override
  void initState() {
    super.initState();
    _selectedTarget = widget.target;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (state != AppLifecycleState.resumed) unawaited(_close());
  }

  Future<void> _close() async {
    _generation++;
    _active = false;
    _timer?.cancel();
    _timer = null;
    _window.take();
    await _subscription?.cancel();
    _subscription = null;
    await _camera?.close();
    if (mounted && !_disposed) setState(() => _active = false);
  }

  Future<void> _start(int count, {List<String>? review}) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final labels = (await ref.read(
        supportedPracticeLabelsProvider.future,
      )).toList()..shuffle(Random.secure());
      if (_selectedTarget != null && !labels.contains(_selectedTarget)) {
        throw StateError('Unsupported target');
      }
      if (review != null &&
          (review.isEmpty || !review.every(labels.contains))) {
        throw StateError('Unsupported practice sequence');
      }
      final now = DateTime.now();
      final session = PracticeSession(
        id: '${now.microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 30)}',
        startedAt: now,
        targets:
            review ??
            (_selectedTarget == null
                ? labels.take(count).toList()
                : List.filled(count, _selectedTarget!)),
      );
      await ref.read(learningRepositoryProvider).save(session);
      if (!mounted) return;
      setState(() {
        _session = session;
        _feedback = false;
      });
      await _open();
    } catch (_) {
      if (mounted) {
        setState(() => _message = 'Không bắt đầu được bài luyện. Hãy thử lại.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open() async {
    if (_openingCamera || _active || !_foreground) return;
    _openingCamera = true;
    try {
      final generation = ++_generation;
      final camera = ref.read(cameraGatewayProvider);
      _camera = camera;
      final result = await camera.open();
      if (!mounted || _disposed || !_foreground || generation != _generation) {
        await camera.close();
        return;
      }
      if (result is! CameraOpened) {
        setState(
          () => _message =
              'Không mở được camera. Kiểm tra quyền camera rồi thử lại.',
        );
        return;
      }
      _subscription = camera.predictions.listen(_collect);
      setState(() {
        _active = true;
        _message = null;
      });
    } on Exception {
      if (mounted && !_disposed) {
        setState(
          () => _message = 'Camera gặp lỗi. Kiểm tra quyền và thử mở lại.',
        );
      }
    } finally {
      _openingCamera = false;
    }
  }

  void _collect(RecognitionPrediction prediction) {
    if (!_active || _feedback || _busy || _session?.complete != false) return;
    _window.add(prediction);
    if (prediction.isUnknown || _timer != null) return;
    setState(() => _message = 'Đang lấy mẫu trong 1 giây…');
    _timer = Timer(const Duration(seconds: 1), () {
      _timer = null;
      final best = _window.take();
      if (!mounted || best == null) return;
      if (!_session!.answer(best, DateTime.now())) {
        setState(
          () => _message =
              'Chưa chắc chắn. Giữ tay rõ trong khung hình và thử lại.',
        );
        return;
      }
      _showFeedback();
      _persist();
    });
  }

  void _showFeedback() {
    setState(() {
      _feedback = true;
      _message = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final anchor = _feedbackAnchor.currentContext;
      if (!_feedback || anchor == null || !anchor.mounted) return;
      unawaited(
        Scrollable.ensureVisible(
          anchor,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
          duration: MediaQuery.disableAnimationsOf(anchor)
              ? Duration.zero
              : const Duration(milliseconds: 250),
        ),
      );
    });
  }

  void _persist() {
    // Snapshot before later UI actions can mutate the session.
    final snapshot = PracticeSession.fromJson(_session!.toJson());
    final repository = ref.read(learningRepositoryProvider);
    setState(() => _busy = true);
    _saves = _saves.then((_) async {
      try {
        await repository.save(snapshot);
      } catch (_) {
        if (mounted) {
          setState(() => _message = 'Chưa lưu được kết quả. Bấm lưu lại.');
        }
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    final answers = session?.answers ?? const <PracticeAnswer>[];
    final answer = _feedback ? answers.last : null;
    final streak = answers.reversed.takeWhile((item) => item.correct).length;
    final review = answers
        .where((item) => !item.correct)
        .map((item) => item.target)
        .toSet()
        .toList();
    final labels =
        ref.watch(supportedPracticeLabelsProvider).asData?.value.toList() ??
        <String>[];
    labels.sort();
    final lessons = widget.lessonId == null
        ? null
        : ref.watch(publishedLessonsProvider);
    final lesson = lessons?.value
        ?.where((item) => item['id'] == widget.lessonId)
        .firstOrNull;
    final reviewProgress = widget.dailyReview && session == null
        ? ref.watch(learningProgressProvider)
        : null;
    final reviewTargets = reviewProgress?.value?.reviewTargets(labels.toSet());
    final lessonTargets = (lesson?['targets'] as List?)?.cast<String>();
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const SectionHeading(
          title: 'Luyện ký hiệu',
          accent: Color(0xFF6159BC),
          icon: Icons.flag_outlined,
          subtitle: 'Thực hiện ký hiệu trên màn hình.',
        ),
        if (session == null && widget.dailyReview) ...[
          const PanelHeading('Ôn ký hiệu hôm nay'),
          const Text(
            'Ưu tiên ký hiệu hay sai, sau đó đến ký hiệu chưa luyện hoặc đã lâu chưa ôn.',
          ),
          if (reviewProgress?.hasError == true ||
              ref.watch(supportedPracticeLabelsProvider).hasError)
            const Text('Không tải được danh sách ôn tập.')
          else if (reviewTargets == null ||
              ref.watch(supportedPracticeLabelsProvider).isLoading)
            const LinearProgressIndicator()
          else if (reviewTargets.isEmpty)
            const Text('Chưa có ký hiệu hỗ trợ luyện tập.')
          else ...[
            Text(reviewTargets.join(' · ')),
            FilledButton(
              onPressed: _busy
                  ? null
                  : () => _start(reviewTargets.length, review: reviewTargets),
              child: Text('Bắt đầu ôn ${reviewTargets.length} ký hiệu'),
            ),
          ],
        ] else if (session == null && widget.lessonId != null) ...[
          if (lessons?.isLoading == true)
            const LinearProgressIndicator()
          else if (lessonTargets == null)
            const EmptyPanel(
              icon: Icons.school_outlined,
              message: 'Bộ bài hiện không khả dụng.',
            )
          else ...[
            Text(
              lesson!['label'] as String,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            if ((lesson['description'] as String?)?.isNotEmpty == true)
              Text(lesson['description'] as String),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _busy
                  ? null
                  : () => _start(lessonTargets.length, review: lessonTargets),
              child: Text('Bắt đầu ${lessonTargets.length} câu'),
            ),
          ],
        ] else if (session == null) ...[
          const PracticeMascotCard(
            mood: MascotMood.welcome,
            title: 'Cùng luyện với mình nhé!',
            message: 'Chọn một ký hiệu hoặc thử một bài ngẫu nhiên.',
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            initialValue: _selectedTarget ?? '',
            decoration: const InputDecoration(
              labelText: 'Chọn ký hiệu để luyện',
            ),
            items: [
              const DropdownMenuItem(value: '', child: Text('Ngẫu nhiên')),
              for (final label in {...labels, ?_selectedTarget})
                DropdownMenuItem(value: label, child: Text(label)),
            ],
            onChanged: _busy
                ? null
                : (value) => setState(
                    () => _selectedTarget = value == '' ? null : value,
                  ),
          ),
          const SizedBox(height: 16),
          OutlinedButton(
            onPressed: _busy ? null : () => _start(1),
            child: const Text('Luyện nhanh 1 ký hiệu'),
          ),
          for (final count in [5, 10])
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: FilledButton(
                onPressed: _busy ? null : () => _start(count),
                child: Text('Bắt đầu $count câu'),
              ),
            ),
        ] else ...[
          PracticeProgress(
            total: session.targets.length,
            answers: answers,
            current: _feedback
                ? answers.length - 1
                : session.complete
                ? null
                : answers.length,
          ),
          const SizedBox(height: 16),
          if (!session.complete || _feedback) ...[
            Text(
              'Câu ${_feedback ? session.answers.length : session.answers.length + 1}/${session.targets.length}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  children: [
                    const Text('Thực hiện ký hiệu'),
                    Text(
                      _feedback ? session.answers.last.target : session.target!,
                      style: Theme.of(context).textTheme.displayLarge,
                    ),
                    if (!_feedback)
                      SignImageZoom(
                        asset: 'assets/dictionary/signs/${session.target!}.png',
                        label: session.target!,
                        child: Image.asset(
                          'assets/dictionary/signs/${session.target!}.png',
                          height: 84,
                          fit: BoxFit.contain,
                          semanticLabel: 'Ký hiệu mẫu ${session.target!}',
                          errorBuilder: (_, _, _) =>
                              const Text('Chưa có ảnh mẫu.'),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            if (_active)
              AspectRatio(
                aspectRatio: 1,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(24),
                  child:
                      _camera!.preview ??
                      const Center(child: Icon(Icons.videocam_outlined)),
                ),
              ),
            if (!_active)
              FilledButton(
                onPressed: _busy ? null : _open,
                child: const Text('Mở lại camera'),
              ),
            if (_feedback) ...[
              const SizedBox(height: 16),
              PracticeMascotCard(
                key: _feedbackAnchor,
                mood: answer!.correct ? MascotMood.correct : MascotMood.retry,
                title: answer.correct
                    ? 'Đúng rồi! Giỏi lắm!'
                    : answer.skipped
                    ? 'Đã bỏ qua'
                    : 'Gần được rồi!',
                message: answer.skipped
                    ? 'Mình cùng luyện câu tiếp theo nhé!'
                    : 'Đáp án đúng: ${answer.target}.',
              ),
              if (answer.correct && streak >= 3)
                Text('$streak câu đúng liên tiếp!'),
              if (answer.confidence case final confidence?)
                Text('Độ tin cậy model: ${(confidence * 100).round()}%'),
              if (!answer.correct && !answer.skipped)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Image.asset(
                    'assets/dictionary/signs/${answer.target}.png',
                    width: 76,
                    height: 76,
                    semanticLabel: 'Ký hiệu mẫu ${answer.target}',
                  ),
                ),
              FilledButton(
                onPressed: _busy || _message != null
                    ? null
                    : () {
                        setState(() => _feedback = false);
                        if (session.complete) unawaited(_close());
                      },
                child: Text(
                  session.complete ? 'Xem tổng kết' : 'Câu tiếp theo',
                ),
              ),
            ] else if (!session.complete)
              OutlinedButton(
                onPressed: _busy
                    ? null
                    : () {
                        _timer?.cancel();
                        _timer = null;
                        _window.take();
                        session.skip(DateTime.now());
                        _showFeedback();
                        _persist();
                      },
                child: const Text('Bỏ qua câu này'),
              ),
          ] else ...[
            PracticeMascotCard(
              mood: MascotMood.complete,
              title: 'Hoàn thành bài luyện',
              message: session.correctCount == session.targets.length
                  ? 'Xuất sắc! Bạn đã làm đúng tất cả các câu.'
                  : 'Bạn đã hoàn thành buổi luyện. Mình cùng ôn tiếp nhé!',
            ),
            Text(
              '${session.correctCount}/${session.gradedCount} câu đã chấm trả lời đúng · ${session.answers.where((a) => a.skipped).length} bỏ qua',
            ),
            Text(
              'Thời gian: ${session.answers.last.at.difference(session.startedAt).inSeconds} giây',
            ),
            for (final answer in session.answers.where((a) => !a.correct))
              ListTile(
                leading: const Icon(Icons.replay),
                title: Text('Cần luyện lại: ${answer.target}'),
                subtitle: Text(
                  answer.skipped
                      ? 'Đã bỏ qua'
                      : 'Model nhận ${answer.predicted}',
                ),
              ),
            if (review.isNotEmpty)
              FilledButton.tonal(
                onPressed: _busy
                    ? null
                    : () => _start(review.length, review: review),
                child: const Text('Luyện lại các ký hiệu này'),
              ),
            FilledButton(
              onPressed: _busy
                  ? null
                  : () => setState(() {
                      _session = null;
                      _message = null;
                    }),
              child: const Text('Bài luyện mới'),
            ),
          ],
        ],
        if (_busy)
          const Padding(
            padding: EdgeInsets.all(16),
            child: LinearProgressIndicator(),
          ),
        if (_message != null)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              _message!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (_message?.startsWith('Chưa lưu') == true)
          TextButton(
            onPressed: _busy
                ? null
                : () {
                    setState(() => _message = null);
                    _persist();
                  },
            child: const Text('Lưu lại'),
          ),
      ],
    );
  }
}
