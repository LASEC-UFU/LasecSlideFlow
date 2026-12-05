import '../../domain/entities/score_entity.dart';
import '../../domain/entities/student_entity.dart';

/// Grades of a local Quiz session as comma-separated values.
///
/// One row per student: everyone who answered, plus registered students who
/// did not answer (grade 0), in alphabetical order. "Nota" is the sum of the
/// points earned (each question's grade times the fraction it scored).
/// Starts with a UTF-8 byte order mark so spreadsheet programs keep accents.
String quizScoresCsv(List<ScoreEntity> scores, List<StudentEntity> students) {
  final rows = <({String name, double score, int correct, int answered})>[
    for (final s in scores)
      (
        name: s.studentName.trim(),
        score: s.score,
        correct: s.correctCount,
        answered: s.totalAnswered,
      ),
  ];
  final answeredIds = {for (final s in scores) s.studentId};
  final answeredNames = {
    for (final s in scores) s.studentName.trim().toLowerCase(),
  };
  for (final student in students) {
    final name = student.name.trim();
    if (name.isEmpty ||
        answeredIds.contains('${student.id}') ||
        answeredNames.contains(name.toLowerCase())) {
      continue;
    }
    rows.add((name: name, score: 0, correct: 0, answered: 0));
  }
  rows.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  final buffer = StringBuffer('﻿Nome,Nota,Acertos,Respondidas\r\n');
  for (final row in rows) {
    buffer
      ..write(_field(row.name))
      ..write(',${_number(row.score)},${row.correct},${row.answered}\r\n');
  }
  return buffer.toString();
}

/// Decimal point, as Moodle grade exports: the comma separates columns.
String _number(double value) {
  final text = ((value * 100).round() / 100).toStringAsFixed(2);
  final trimmed = text.replaceFirst(RegExp(r'\.?0+$'), '');
  return trimmed == '-0' ? '0' : trimmed;
}

String _field(String value) {
  // Quote fields with separators or quotes; neutralise spreadsheet formulas.
  var text = value;
  if (text.isNotEmpty && '=+-@'.contains(text[0])) text = "'$text";
  if (text.contains(RegExp(r'[",\r\n]'))) {
    return '"${text.replaceAll('"', '""')}"';
  }
  return text;
}
