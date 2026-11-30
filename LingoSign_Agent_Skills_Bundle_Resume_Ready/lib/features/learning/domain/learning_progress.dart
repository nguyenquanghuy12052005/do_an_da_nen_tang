import 'practice_session.dart';

class DayProgress {
  int graded = 0;
  int correct = 0;
  double get rate => graded == 0 ? 0 : correct / graded;
}

class LearningProgress {
  LearningProgress(List<PracticeSession> sessions)
    : sessionCount = sessions.length {
    completed = sessions.where((session) => session.complete).length;
    for (final session in sessions) {
      for (final answer in session.answers) {
        final local = answer.at.toLocal();
        final date = DateTime(local.year, local.month, local.day);
        activeDays.add(date);
        if (answer.skipped) {
          skipped++;
          continue;
        }
        final last = _lastPracticed[answer.target];
        if (last == null || answer.at.isAfter(last)) {
          _lastPracticed[answer.target] = answer.at;
        }
        graded++;
        final day = days.putIfAbsent(date, DayProgress.new);
        day.graded++;
        if (answer.correct) {
          correct++;
          day.correct++;
        } else {
          mistakes.update(
            answer.target,
            (count) => count + 1,
            ifAbsent: () => 1,
          );
        }
      }
    }
  }
  final int sessionCount;
  late final int completed;
  int graded = 0, correct = 0, skipped = 0;
  final activeDays = <DateTime>{};
  final days = <DateTime, DayProgress>{};
  final mistakes = <String, int>{};
  final _lastPracticed = <String, DateTime>{};

  List<String> reviewTargets(Set<String> supported) {
    final oldest = DateTime.fromMillisecondsSinceEpoch(0);
    final labels = supported.toList()
      ..sort((a, b) {
        final byMistakes = (mistakes[b] ?? 0).compareTo(mistakes[a] ?? 0);
        if (byMistakes != 0) return byMistakes;
        final byAge = (_lastPracticed[a] ?? oldest).compareTo(
          _lastPracticed[b] ?? oldest,
        );
        return byAge == 0 ? a.compareTo(b) : byAge;
      });
    return labels.take(5).toList();
  }

  double get rate => graded == 0 ? 0 : correct / graded;
}
