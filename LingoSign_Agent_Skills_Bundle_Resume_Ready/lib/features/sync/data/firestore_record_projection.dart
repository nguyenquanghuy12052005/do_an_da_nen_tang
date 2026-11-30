import '../../learning/domain/practice_session.dart';

/// A readable view of the latest snapshot of a synchronized entity.
/// The journal still carries the original payload for incremental sync.
class FirestoreRecordProjection {
  const FirestoreRecordProjection(this.collection, this.id, this.fields);

  static const practiceCollection = 'practiceSessions';
  static const historyCollection = 'recognitionHistory';

  final String collection;
  final String id;
  final Map<String, Object?> fields;

  factory FirestoreRecordProjection.fromRecord(Map<String, Object?> record) {
    final id = record['id'] as String;
    if (record['learning'] case final Map learning) {
      final session = PracticeSession.fromJson(
        learning.cast<String, dynamic>(),
      );
      if (session.id != id) throw const FormatException('Invalid session ID');
      final answers = session.answers;
      return FirestoreRecordProjection(practiceCollection, id, {
        'startedAt': session.startedAt.millisecondsSinceEpoch,
        'targets': session.targets,
        'questionCount': session.targets.length,
        'answeredCount': answers.length,
        'correctCount': session.correctCount,
        'gradedCount': session.gradedCount,
        'complete': session.complete,
        'answers': [
          for (final (index, answer) in answers.indexed)
            {
              'number': index + 1,
              'target': answer.target,
              'recognized': answer.predicted,
              'result': answer.skipped
                  ? 'Bỏ qua'
                  : (answer.correct ? 'Đúng' : 'Sai'),
              'confidence': answer.confidence,
              'answeredAt': answer.at.toUtc(),
            },
        ],
      });
    }
    return FirestoreRecordProjection(historyCollection, id, {
      'confirmedAt': record['confirmedAt'] as int,
      'signCode': record['signCode'] as String,
      'label': record['label'] as String,
      'deletedAt': record['deletedAt'] as int?,
    });
  }

  bool supersedes(Map<String, dynamic>? current) {
    if (current == null) return true;
    if (collection == practiceCollection) {
      return (fields['answeredCount'] as int) >
          (current['answeredCount'] as int);
    }
    final deletedAt = fields['deletedAt'] as int?;
    final previous = current['deletedAt'] as int?;
    return deletedAt != null && (previous == null || deletedAt > previous);
  }

  Map<String, Object?> get firestoreFields => {
    ...fields,
    for (final field in ['startedAt', 'confirmedAt', 'deletedAt'])
      if (fields[field] case final int value)
        field: DateTime.fromMillisecondsSinceEpoch(value, isUtc: true),
  };
}
