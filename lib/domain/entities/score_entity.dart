import 'package:equatable/equatable.dart';

/// Pontuação de um estudante no quiz.
class ScoreEntity extends Equatable {
  final String studentId;
  final String studentName;
  final int correctCount;
  final int totalAnswered;

  /// Sum of the marks earned, with decimals (partial credit).
  final double score;
  final int rank;
  final List<int> answeredPages;
  final Map<int, String> answeredPageRounds;
  final int? previousRank; // para animar mudança de posição

  const ScoreEntity({
    required this.studentId,
    required this.studentName,
    required this.correctCount,
    required this.totalAnswered,
    required this.score,
    required this.rank,
    this.answeredPages = const [],
    this.answeredPageRounds = const {},
    this.previousRank,
  });

  /// Marks as Moodle shows them: up to two decimals, decimal comma.
  String get scoreLabel => formatMarks(score);

  /// Indica se subiu no ranking em relação à rodada anterior.
  bool get movedUp => previousRank != null && rank < previousRank!;

  bool get movedDown => previousRank != null && rank > previousRank!;

  String get initials {
    final parts = studentName.trim().split(' ');
    if (parts.length == 1) return parts[0][0].toUpperCase();
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }

  @override
  List<Object?> get props => [studentId, rank, score];
}

/// "2", "0,5", "2,33": marks with at most two decimals and a decimal comma.
String formatMarks(double value) {
  final rounded = (value * 100).round() / 100;
  var text = rounded.toStringAsFixed(2);
  text = text.replaceFirst(RegExp(r'\.?0+$'), '');
  if (text == '-0') text = '0';
  return text.replaceAll('.', ',');
}
