import 'package:equatable/equatable.dart';

/// Registro de resposta de um aluno a uma questão específica.
class AnswerRecordEntity extends Equatable {
  final int id;
  final int sessionId;
  final int studentId;
  final String studentName;
  final int questionSlot;
  final String roundId;
  final Map<String, String> answerData;
  final bool isCorrect;

  /// Marks earned (question points times Moodle's fraction; decimals and
  /// negative values as in Moodle).
  final double score;
  final DateTime answeredAt;
  final bool pendingReview;

  const AnswerRecordEntity({
    required this.id,
    required this.sessionId,
    required this.studentId,
    required this.studentName,
    required this.questionSlot,
    required this.roundId,
    required this.answerData,
    required this.isCorrect,
    required this.score,
    required this.answeredAt,
    this.pendingReview = false,
  });

  @override
  List<Object?> get props => [id, sessionId, studentId, questionSlot, roundId];
}
