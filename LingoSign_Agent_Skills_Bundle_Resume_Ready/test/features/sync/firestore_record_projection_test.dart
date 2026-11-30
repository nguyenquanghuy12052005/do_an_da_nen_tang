import 'package:flutter_test/flutter_test.dart';
import 'package:lingosign_ai/features/sync/data/firestore_record_projection.dart';

void main() {
  FirestoreRecordProjection session(String id, int count) {
    return FirestoreRecordProjection.fromRecord({
      'id': id,
      'learning': {
        'id': id,
        'startedAt': 1000,
        'targets': ['A', 'B'],
        'answers': [
          {'target': 'A', 'predicted': 'A', 'confidence': .9, 'at': 2000},
          if (count > 1) {'target': 'B', 'at': 3000},
        ],
      },
    });
  }

  test('each practice has a stable ID and ordered responses', () {
    final partial = session('first', 1);
    final complete = session('first', 2);
    final another = session('second', 2);
    expect(complete.collection, 'practiceSessions');
    expect(complete.id, partial.id);
    expect(another.id, isNot(complete.id));
    expect(complete.fields['complete'], isTrue);
    expect(complete.fields['correctCount'], 1);
    final answers = complete.fields['answers'] as List<Map<String, Object?>>;
    expect(answers.map((answer) => answer['number']), [1, 2]);
    expect(answers.map((answer) => answer['result']), ['Đúng', 'Bỏ qua']);
    expect(
      answers.last['answeredAt'],
      DateTime.fromMillisecondsSinceEpoch(3000, isUtc: true),
    );
    expect(complete.supersedes(partial.fields), isTrue);
    expect(partial.supersedes(complete.fields), isFalse);
    expect(complete.supersedes(complete.fields), isFalse);
  });

  test('recognition uses a single record and respects deletion order', () {
    FirestoreRecordProjection recognition(int? deletedAt) =>
        FirestoreRecordProjection.fromRecord({
          'id': 'record',
          'label': 'B',
          'signCode': 'B',
          'confirmedAt': 1000,
          'deletedAt': deletedAt,
        });
    final original = recognition(null);
    final deleted = recognition(2000);
    expect(deleted.collection, 'recognitionHistory');
    expect(deleted.id, original.id);
    expect(deleted.supersedes(original.fields), isTrue);
    expect(original.supersedes(deleted.fields), isFalse);
    expect(recognition(1500).supersedes(deleted.fields), isFalse);
    expect(
      deleted.firestoreFields['deletedAt'],
      DateTime.fromMillisecondsSinceEpoch(2000, isUtc: true),
    );
  });
}
