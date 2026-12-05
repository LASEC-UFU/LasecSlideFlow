import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/core/utils/quiz_scores_csv.dart';
import 'package:lasec_slide_flow/domain/entities/score_entity.dart';
import 'package:lasec_slide_flow/domain/entities/student_entity.dart';

void main() {
  test('one row per student with name and grade, absent students get 0', () {
    final csv = quizScoresCsv(const [
      ScoreEntity(
          studentId: '2',
          studentName: 'Bruna Souza',
          correctCount: 3,
          totalAnswered: 4,
          score: 7,
          rank: 1),
      ScoreEntity(
          studentId: '1',
          studentName: 'Ana Lima',
          correctCount: 1,
          totalAnswered: 4,
          score: 2,
          rank: 2),
    ], const [
      StudentEntity(id: 1, name: 'Ana Lima'),
      StudentEntity(id: 2, name: 'Bruna Souza'),
      StudentEntity(id: 3, name: 'Carlos, o Faltante'),
    ]);
    expect(
        csv,
        '﻿Nome,Nota,Acertos,Respondidas\r\n'
        'Ana Lima,2,1,4\r\n'
        'Bruna Souza,7,3,4\r\n'
        '"Carlos, o Faltante",0,0,0\r\n');
  });

  test('quotes and formula-looking names are safe in a spreadsheet', () {
    final csv = quizScoresCsv(const [
      ScoreEntity(
          studentId: 'x',
          studentName: '=HYPERLINK("a")',
          correctCount: 0,
          totalAnswered: 1,
          score: 0,
          rank: 1),
    ], const []);
    expect(csv.split('\r\n')[1], '"\'=HYPERLINK(""a"")",0,0,1');
  });
}
