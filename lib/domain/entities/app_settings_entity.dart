/// Configurações da aplicação persistidas no banco local.
///
/// Não há senha de professor: no modo local o professor é o próprio host
/// (Desktop/PowerPoint) e no modo remoto autentica-se pelo Moodle.
class AppSettingsEntity {
  final String studentPassword;
  final String quizTitle;
  final int defaultDurationSeconds;
  final List<int> durationOptions;

  const AppSettingsEntity({
    required this.studentPassword,
    this.quizTitle = 'Quiz Presencial',
    this.defaultDurationSeconds = 30,
    this.durationOptions = const [15, 20, 30, 45, 60, 90, 120],
  });

  /// Senha padrão de fábrica dos alunos.
  static const String defaultStudentPassword = '123456';

  /// Primeira execução: senhas ainda não foram personalizadas.
  bool get isFirstRun => studentPassword == defaultStudentPassword;

  AppSettingsEntity copyWith({
    String? studentPassword,
    String? quizTitle,
    int? defaultDurationSeconds,
    List<int>? durationOptions,
  }) {
    return AppSettingsEntity(
      studentPassword: studentPassword ?? this.studentPassword,
      quizTitle: quizTitle ?? this.quizTitle,
      defaultDurationSeconds:
          defaultDurationSeconds ?? this.defaultDurationSeconds,
      durationOptions: durationOptions ?? this.durationOptions,
    );
  }

  static AppSettingsEntity defaults() => const AppSettingsEntity(
        studentPassword: defaultStudentPassword,
      );
}
