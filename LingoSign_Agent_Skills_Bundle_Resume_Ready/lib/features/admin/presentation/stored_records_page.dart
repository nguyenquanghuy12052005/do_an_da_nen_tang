import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/firebase_session.dart';
import '../../../app/local_data_providers.dart';
import '../../sync/data/firestore_record_projection.dart';
import '../data/admin_providers.dart';
import '../domain/account_access.dart';

class StoredRecordsPage extends ConsumerStatefulWidget {
  const StoredRecordsPage({
    super.key,
    required this.local,
    this.userId,
    this.userLabel,
  });
  final bool local;
  final String? userId;
  final String? userLabel;
  @override
  ConsumerState<StoredRecordsPage> createState() => _StoredRecordsPageState();
}

class _StoredRecordsPageState extends ConsumerState<StoredRecordsPage> {
  final _uid = TextEditingController();
  String? _selectedUid;
  String? _error;
  bool _busy = false;
  String? _type;
  bool _showPractice = true;
  bool get _organized => !widget.local && widget.userId != null;
  List<Map<String, dynamic>> _items = [];
  DocumentSnapshot<Map<String, dynamic>>? _cursor;

  @override
  void initState() {
    super.initState();
    _selectedUid =
        widget.userId ?? ref.read(firebaseSessionProvider)?.user?.uid;
    _uid.text = _selectedUid ?? '';
    final access = ref.read(accountAccessProvider).value;
    if (access?.isStaff == true &&
        (widget.local || access?.role == AccountRole.admin)) {
      _load();
    }
  }

  @override
  void dispose() {
    _uid.dispose();
    super.dispose();
  }

  Future<void> _load({bool more = false}) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final items = <Map<String, dynamic>>[];
      if (widget.local) {
        final repository = ref.read(historyRepositoryProvider);
        final records = await repository.watchHistory().first;
        for (final record in records) {
          items.add({
            'id': record.id,
            'summary': record.label,
            'note': record.note,
            'at': record.confirmedAt.toLocal().toString(),
          });
        }
      } else {
        final session = ref.read(firebaseSessionProvider);
        if (session == null) throw const FormatException();
        final uid = _selectedUid;
        if (uid == null || uid.isEmpty || uid.contains('/')) {
          throw const FormatException('UID');
        }
        Query<Map<String, dynamic>> query = session.firestore
            .collection('users')
            .doc(uid)
            .collection(
              !_organized
                  ? 'syncEvents'
                  : _showPractice
                  ? FirestoreRecordProjection.practiceCollection
                  : FirestoreRecordProjection.historyCollection,
            )
            .orderBy(
              !_organized
                  ? 'committedAt'
                  : _showPractice
                  ? 'startedAt'
                  : 'confirmedAt',
              descending: true,
            )
            .limit(30);
        if (more && _cursor != null) query = query.startAfterDocument(_cursor!);
        final page = await query.get(const GetOptions(source: Source.server));
        _cursor = page.size == 30 ? page.docs.last : null;
        for (final doc in page.docs) {
          final data = doc.data();
          final date =
              data['startedAt'] ??
              data['confirmedAt'] ??
              data['occurredAt'] ??
              data['committedAt'];
          items.add({
            ...data,
            'id': doc.id,
            if (_organized)
              'summary': _showPractice
                  ? 'Bài luyện · ${data['answeredCount']}/${data['questionCount']} câu · ${data['correctCount']} đúng'
                  : (data['deletedAt'] == null
                        ? 'Ký hiệu ${data['label']}'
                        : 'Đã xóa · ${data['label']}'),
            'at': date is Timestamp ? date.toDate().toLocal() : date,
          });
        }
      }
      if (mounted) setState(() => _items = [if (more) ..._items, ...items]);
    } on Exception {
      if (mounted) {
        setState(
          () => _error = 'Không đọc được lịch sử. Kiểm tra UID, mạng và quyền.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _practiceAnswer(int index, Object? target, List<dynamic> answers) {
    final rawAnswer = index < answers.length ? answers[index] : null;
    final answer = rawAnswer is Map ? rawAnswer : null;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text('Câu ${index + 1} · $target'),
      subtitle: Text(
        answer == null
            ? 'Chưa trả lời'
            : '${answer['recognized'] ?? '—'} · ${answer['result']}',
      ),
    );
  }

  Future<void> _edit(Map<String, dynamic> item) async {
    final controller = TextEditingController(
      text: widget.local ? item['note'] as String? : item['summary'] as String?,
    );
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(widget.local ? 'Ghi chú đánh giá' : 'Sửa mô tả sự kiện'),
        content: TextField(controller: controller, maxLength: 256),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Lưu'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (result == null) return;
    await _change(() async {
      if (widget.local) {
        await ref
            .read(historyRepositoryProvider)
            .updateReview(item['id'] as String, note: result);
      } else {
        await ref
            .read(firebaseSessionProvider)!
            .firestore
            .collection('users')
            .doc(_selectedUid)
            .collection('syncEvents')
            .doc(item['id'] as String)
            .update({'summary': result});
      }
    });
  }

  Future<void> _delete(Map<String, dynamic> item) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Xóa bản ghi này?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Xóa'),
          ),
        ],
      ),
    );
    if (yes != true) return;
    await _change(() async {
      if (widget.local) {
        await ref.read(historyRepositoryProvider).delete(item['id'] as String);
      } else {
        await ref
            .read(firebaseSessionProvider)!
            .firestore
            .collection('users')
            .doc(_selectedUid)
            .collection('syncEvents')
            .doc(item['id'] as String)
            .delete();
      }
    });
  }

  Future<void> _change(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
      await _load();
    } on Exception {
      if (mounted) setState(() => _error = 'Không lưu được thay đổi.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final access = ref.watch(accountAccessProvider).value;
    final allowed =
        access?.isStaff == true &&
        (widget.local || access?.role == AccountRole.admin);
    final visibleItems = _items.where((item) {
      final id = item['id'] as String;
      final type =
          item['type'] ??
          (id.startsWith('learning:')
              ? 'Bài luyện'
              : id.contains('delete:')
              ? 'Xóa lịch sử'
              : 'Nhận diện');
      return _type == null || _type == type;
    }).toList();
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.local ? 'Lịch sử SQLite' : 'Hoạt động đồng bộ'),
      ),
      body: !allowed
          ? const Center(child: Text('Không đủ quyền.'))
          : ListView(
              padding: const EdgeInsets.all(20),
              children: [
                if (widget.userId != null)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      widget.userLabel?.isNotEmpty == true
                          ? widget.userLabel!
                          : widget.userId!,
                    ),
                    subtitle: const Text(
                      'Sự kiện mới nhất theo thời điểm đồng bộ',
                    ),
                  ),
                if (!widget.local && widget.userId == null)
                  TextField(
                    controller: _uid,
                    decoration: InputDecoration(
                      labelText: 'UID người dùng',
                      suffixIcon: IconButton(
                        icon: const Icon(Icons.search),
                        onPressed: _busy
                            ? null
                            : () {
                                setState(() {
                                  _selectedUid = _uid.text.trim();
                                  _cursor = null;
                                  _items = [];
                                });
                                _load();
                              },
                      ),
                    ),
                  ),
                if (_organized)
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final practice in [true, false])
                        ChoiceChip(
                          label: Text(practice ? 'Bài luyện' : 'Nhận diện'),
                          selected: _showPractice == practice,
                          onSelected: _busy
                              ? null
                              : (_) {
                                  if (_showPractice == practice) return;
                                  setState(() {
                                    _showPractice = practice;
                                    _cursor = null;
                                    _items = [];
                                  });
                                  _load();
                                },
                        ),
                    ],
                  ),
                if (!widget.local && !_organized)
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final type in [
                        null,
                        'Nhận diện',
                        'Bài luyện',
                        'Xóa lịch sử',
                      ])
                        ChoiceChip(
                          label: Text(type ?? 'Tất cả'),
                          selected: _type == type,
                          onSelected: (_) => setState(() => _type = type),
                        ),
                    ],
                  ),
                if (_busy) const LinearProgressIndicator(),
                if (_error != null) Text(_error!),
                if (!_busy && _error == null && _items.isEmpty)
                  Text(
                    widget.local
                        ? 'Chưa có bản ghi trên thiết bị.'
                        : 'Tài khoản này chưa có hoạt động được đồng bộ.',
                  ),
                if (!_busy &&
                    _error == null &&
                    _items.isNotEmpty &&
                    visibleItems.isEmpty)
                  const Text(
                    'Không có sự kiện loại này trong các trang đã tải.',
                  ),
                for (final item in visibleItems)
                  Card(
                    child: ListTile(
                      title: Text(
                        item['summary'] as String? ?? item['id'] as String,
                      ),
                      subtitle: Text(
                        item['at'] is DateTime
                            ? '${MaterialLocalizations.of(context).formatShortDate(item['at'] as DateTime)} · '
                                  '${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(item['at'] as DateTime))}'
                            : '${item['at'] ?? ''}',
                      ),
                      onTap: () => showDialog<void>(
                        context: context,
                        builder: (context) => AlertDialog(
                          title: const Text('Chi tiết'),
                          scrollable: true,
                          content: _organized && _showPractice
                              ? Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    for (final (index, target)
                                        in (item['targets'] as List).indexed)
                                      _practiceAnswer(
                                        index,
                                        target,
                                        item['answers'] as List,
                                      ),
                                  ],
                                )
                              : SelectableText(item.toString()),
                        ),
                      ),
                      trailing: widget.userId != null
                          ? null
                          : Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.edit_outlined),
                                  onPressed: _busy ? null : () => _edit(item),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.delete_outline),
                                  onPressed: _busy ? null : () => _delete(item),
                                ),
                              ],
                            ),
                    ),
                  ),
                if (!widget.local && _cursor != null)
                  TextButton(
                    onPressed: _busy ? null : () => _load(more: true),
                    child: const Text('Tải thêm'),
                  ),
              ],
            ),
    );
  }
}
