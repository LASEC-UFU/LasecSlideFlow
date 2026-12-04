/// A simulação do LasecSimul (Core e processos do Calculus Lab, pacotes no
/// modo `lasecsimul-core`) está suspensa nesta versão do LasecSlideFlow.
///
/// O trabalho está preservado na ramificação
/// `feature/lasecsimul-powerpoint-simulation`. Enquanto [enabled] for falso:
/// - pacotes de simulação não podem ser importados;
/// - decks que já os contêm abrem normalmente e mostram só a prévia;
/// - nenhum processo do Core é procurado ou iniciado (Desktop e PowerPoint).
/// Pacotes web (`offline-interactive`: HTML/JS/CSS e Flutter WASM) não são
/// afetados.
abstract final class LasecSimulSimulationGate {
  static const bool enabled = false;

  static const String message =
      'A simulação do LasecSimul está desativada nesta versão do '
      'LasecSlideFlow. O slide mostra apenas a prévia.';

  static bool blocksMode(String mode) =>
      !enabled && mode == 'lasecsimul-core';
}
