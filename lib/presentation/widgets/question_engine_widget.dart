import 'package:flutter/material.dart';
import 'package:flutter_widget_from_html/flutter_widget_from_html.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/moodle_html_parser.dart'
    show
        DdMarkerChoice,
        DdMarkerData,
        GapInputData,
        MoodleAnswerControl,
        MoodleHtmlParser,
        ParsedChoice;
import '../../core/utils/responsive.dart';
import '../../domain/entities/question_entity.dart';
import 'dd_image_question.dart';
import 'drag_drop_common.dart';
import 'moodle_html_renderer.dart';
import 'option_button.dart';
import 'timer_widget.dart';

enum QuestionEngineMode { answer, preview, reveal }

enum _PromptQuality { empty, markersOnly, visibleText }

class QuestionEngineWidget extends StatelessWidget {
  final QuestionEntity question;
  final QuestionEngineMode mode;
  final DateTime? endsAt;
  final Map<String, String> selectedAnswers;
  final bool hasAnswered;
  final bool isSubmitting;
  final bool showCorrect;
  final bool compact;
  final void Function(String inputName, String value)? onSelectAnswer;
  final VoidCallback? onSubmit;

  final bool showTypeHeader;
  final double? baseFontSize; // null = usa padrão automático
  final double choiceSpacing; // espaço abaixo de cada alternativa
  final bool
      showPrompt; // false = omite o card de enunciado (mostra só alternativas)

  const QuestionEngineWidget({
    super.key,
    required this.question,
    required this.mode,
    this.endsAt,
    this.selectedAnswers = const {},
    this.hasAnswered = false,
    this.isSubmitting = false,
    this.showCorrect = false,
    this.compact = false,
    this.showTypeHeader = true,
    this.baseFontSize,
    this.choiceSpacing = 10,
    this.showPrompt = true,
    this.onSelectAnswer,
    this.onSubmit,
  });

  bool get _isAnswerMode => mode == QuestionEngineMode.answer;
  // Controles interativos sempre que um callback de seleção foi fornecido,
  // exceto no modo reveal ou quando já respondido.
  bool get _controlsDisabled =>
      mode == QuestionEngineMode.reveal ||
      hasAnswered ||
      onSelectAnswer == null;

  static const _letters = ['A', 'B', 'C', 'D', 'E', 'F', 'G', 'H'];

  @override
  Widget build(BuildContext context) {
    final isMobile = Responsive.isMobile(context);
    final spec = _uiSpec;
    final textStyle = GoogleFonts.nunito(
      fontSize: baseFontSize ?? (compact ? 14 : (isMobile ? 16 : 18)),
      fontWeight: FontWeight.w600,
      color: context.appColors.textPrimary,
      height: 1.5,
    );

    final colors = context.appColors;
    final children = <Widget>[
      if (_isAnswerMode) ...[
        _buildTimer(colors),
        SizedBox(height: compact ? 10 : 16),
      ],
      if (showTypeHeader) ...[
        _buildQuestionTypeHeader(spec, colors),
        SizedBox(height: compact ? 8 : 12),
      ],
      if (showPrompt) ...[
        _buildQuestionPrompt(textStyle, colors),
        SizedBox(height: compact ? 10 : 16),
      ],
      ..._buildAnswerSurface(textStyle, colors),
      // Moodle "description" is text only: nothing to answer or submit.
      if (_isAnswerMode && question.type != 'description') ...[
        SizedBox(height: compact ? 12 : 20),
        _buildSubmitButton(_hasAnswer),
      ],
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }

  Widget _buildQuestionTypeHeader(_QuestionUiSpec spec, AppColors colors) {
    final titleStyle = TextStyle(
      color: colors.textPrimary,
      fontSize: compact ? 12 : 13,
      fontWeight: FontWeight.w800,
      letterSpacing: 0.2,
    );

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 10 : 12,
        vertical: compact ? 8 : 10,
      ),
      decoration: BoxDecoration(
        color: spec.color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: spec.color.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(spec.icon, color: spec.color, size: compact ? 16 : 18),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(spec.title, style: titleStyle),
                const SizedBox(height: 3),
                Text(
                  spec.instruction,
                  style: TextStyle(
                    color: colors.textSecondary,
                    fontSize: compact ? 11 : 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTimer(AppColors colors) {
    if (endsAt != null) return TimerWidget(endsAt: endsAt!);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: colors.cardDecoration(),
      child: Row(
        children: [
          const Icon(Icons.hourglass_top_rounded,
              color: AppTheme.warning, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'O cronometro vai comecar quando a primeira resposta for enviada.',
              style: TextStyle(
                color: colors.textSecondary,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuestionPrompt(TextStyle textStyle, AppColors colors) {
    final html = _promptHtml;
    final content = (question.isGapSelect || question.isDdwtos) &&
            question.gapInputData != null
        ? _buildGapInlinePrompt(textStyle)
        : question.isCloze && _clozeInlineNames.isNotEmpty
            ? _buildClozeInlinePrompt(html, textStyle, colors)
            : html.isNotEmpty
                ? MoodleHtmlRenderer(html: html, textStyle: textStyle)
                : Text(question.text, style: textStyle);

    if (compact) return content;

    return Container(
      padding: EdgeInsets.fromLTRB(20, showTypeHeader ? 20 : 8, 20, 20),
      decoration: colors.cardDecoration(glowing: _isAnswerMode),
      child: content,
    );
  }

  String get _promptHtml {
    if (question.isMultiChoice && question.choices.isNotEmpty) {
      return question.htmlText;
    }
    if (question.isDdImage && question.ddMarkerData != null) {
      return question.htmlText;
    }
    if (question.isMatch && question.matchData != null) {
      return question.htmlText.isNotEmpty ? question.htmlText : question.text;
    }
    if (question.isOrdering) {
      return question.htmlText.isNotEmpty ? question.htmlText : question.text;
    }
    if ((question.isGapSelect || question.isDdwtos) &&
        question.gapInputData != null) {
      return _gapPromptHtml;
    }
    return question.displayHtml.isNotEmpty
        ? question.displayHtml
        : question.htmlText;
  }

  String get _gapPromptHtml {
    String? markerOnlyPrompt;
    final sources = <String>[
      question.htmlText,
      question.displayHtml,
    ].where((source) => source.trim().isNotEmpty);

    for (final source in sources) {
      final prompt = MoodleHtmlParser.extractTextWithGapMarkers(source, '', '');
      final quality = _promptQuality(prompt);
      if (quality == _PromptQuality.visibleText) return prompt;
      if (quality == _PromptQuality.markersOnly && markerOnlyPrompt == null) {
        markerOnlyPrompt = prompt;
      }
    }

    if (question.text.trim().isNotEmpty) return question.text;
    return markerOnlyPrompt ?? '';
  }

  static _PromptQuality _promptQuality(String html) {
    final text = html
        .replaceAll(
            RegExp(r'<script\b[^>]*>.*?</script>',
                caseSensitive: false, dotAll: true),
            ' ')
        .replaceAll(
            RegExp(r'<style\b[^>]*>.*?</style>',
                caseSensitive: false, dotAll: true),
            ' ')
        .replaceAll(RegExp(r'<[^>]+>'), ' ')
        .replaceAll(RegExp(r'&(?:nbsp|#160);'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    if (text.isEmpty) return _PromptQuality.empty;

    final signal = text
        .replaceAll(RegExp(r'\[\d+\]'), '')
        .replaceAll(RegExp(r'[.,;:()\[\]\s]+'), '')
        .trim();
    if (signal.isNotEmpty) return _PromptQuality.visibleText;
    return RegExp(r'\[\d+\]').hasMatch(text)
        ? _PromptQuality.markersOnly
        : _PromptQuality.empty;
  }

  List<Widget> _buildAnswerSurface(TextStyle textStyle, AppColors colors) {
    final surface = <Widget>[];

    if (question.isOrdering && _orderingControls.isNotEmpty) {
      surface.add(_buildOrderingInputs(textStyle));
    } else if (question.isMultiChoice && question.choices.isNotEmpty) {
      surface.addAll(_buildChoiceInputs());
    } else if (question.isCloze) {
      final inline = showPrompt ? _clozeInlineNames : const <String>{};
      final checkboxControls = _answerableControls
          .where((c) => c.isMultipleChoice && !inline.contains(c.name))
          .toList(growable: false);
      if (checkboxControls.isNotEmpty) {
        surface.add(_buildCheckboxInputs(checkboxControls, colors));
      }
      final genericControls =
          _genericControls.where((c) => !inline.contains(c.name)).toList();
      if (genericControls.isNotEmpty) {
        surface.add(_buildGenericControls(genericControls, colors));
      }
    } else if (question.display['dd'] is Map) {
      surface.add(DdImageQuestion(
        dd: Map<String, dynamic>.from(question.display['dd'] as Map),
        selectedAnswers: _displaySelectedAnswers,
        disabled: _controlsDisabled,
        compact: compact,
        onChanged: (name, value) => onSelectAnswer?.call(name, value),
      ));
    } else {
      if (question.isMatch && question.matchData != null) {
        surface.add(_buildMatchInputs(textStyle, colors));
      } else if (question.isDdImage && question.ddMarkerData != null) {
        surface.add(_buildDdMarkerInputs());
      } else if ((question.isGapSelect || question.isDdwtos) &&
          question.gapInputData != null) {
        if (!_gapPromptHasInlineTargets) {
          surface.add(_buildGapInputs(colors));
        }
      } else {
        final checkboxControls = _answerableControls
            .where((c) => c.isMultipleChoice)
            .toList(growable: false);
        if (checkboxControls.isNotEmpty) {
          surface.add(_buildCheckboxInputs(checkboxControls, colors));
        } else {
          final genericControls = _genericControls;
          if (genericControls.isNotEmpty) {
            surface.add(_buildGenericControls(genericControls, colors));
          }
        }
      }
    }

    if (surface.isNotEmpty) {
      return surface;
    }

    if (_isAnswerMode) {
      final gap = question.gapInputData;
      if ((question.isGapSelect || question.isDdwtos) &&
          gap != null &&
          _gapPromptHasInlineTargets) {
        return const [];
      }
      return [
        _buildInfoBanner(
          icon: Icons.info_outline_rounded,
          color: AppTheme.warning,
          message:
              'Este tipo de questao nao expos campos de resposta pela API. O enunciado foi aberto neste app, mas nao ha campos para envio.',
        ),
      ];
    }

    return const [];
  }

  List<MoodleAnswerControl> get _answerableControls =>
      question.answerControls.where((c) => c.isAnswerable).toList();

  List<MoodleAnswerControl> get _orderingControls => _answerableControls
      .where((c) => c.isSelect && c.options.isNotEmpty)
      .toList();

  Map<String, String> get _displaySelectedAnswers {
    if (_isAnswerMode || !showCorrect || question.rightAnswerHtml.isEmpty) {
      return selectedAnswers;
    }
    return {
      ...selectedAnswers,
      ..._correctAnswersFromRightAnswer(),
    };
  }

  List<MoodleAnswerControl> get _genericControls {
    final controls = _answerableControls.where((c) {
      if (c.isMultipleChoice) return false;
      if (question.isMatch && question.matchData != null) {
        return !question.matchData!.subQuestions
            .any((s) => s.inputName == c.name);
      }
      final gap = question.gapInputData;
      if (gap != null && c.name.startsWith(gap.inputNamePrefix)) {
        return false;
      }
      if (question.isMultiChoice && question.choices.isNotEmpty) return false;
      return true;
    }).toList();

    if (controls.isEmpty &&
        (question.isNumerical || question.isShortAnswer) &&
        question.answerInputName != null) {
      return [
        MoodleAnswerControl(
          name: question.answerInputName!,
          type: question.isNumerical ? 'number' : 'text',
        ),
      ];
    }

    return controls;
  }

  bool get _hasAnswer {
    final dd = question.display['dd'];
    if (dd is Map) {
      // Moodle: every drop zone filled; at least one marker.
      if (dd['kind'] == 'image') {
        return (dd['drops'] as List? ?? const []).every(
            (d) => (selectedAnswers['${(d as Map)['name']}'] ?? '').isNotEmpty);
      }
      return (dd['markers'] as List? ?? const []).any(
          (m) => (selectedAnswers['${(m as Map)['name']}'] ?? '').isNotEmpty);
    }
    final units = question.display['units'];
    if (units is Map && (selectedAnswers['${units['name']}'] ?? '').isEmpty) {
      return false;
    }
    if (question.isCloze) {
      final parts = (question.grading['clozeParts'] as List? ?? const [])
          .whereType<Map>()
          .toList(growable: false);
      if (parts.isEmpty) {
        // Student clients receive answer controls but never the host grading
        // key. Validate completion from the public control metadata only.
        final controls = _answerableControls;
        final checkboxControls =
            controls.where((control) => control.isMultipleChoice).toList();
        final textControls =
            controls.where((control) => !control.isMultipleChoice).toList();
        return controls.isNotEmpty &&
            textControls.every((control) =>
                (selectedAnswers[control.name] ?? '').trim().isNotEmpty) &&
            (checkboxControls.isEmpty ||
                checkboxControls.any((control) =>
                    selectedAnswers[control.name] == control.value));
      }
      return parts.every((part) {
        final names = (part['names'] as List? ?? const [])
            .map((name) => '$name')
            .toList();
        if (part['kind'] == 'checkbox') {
          return names.any((name) => selectedAnswers[name] == '1');
        }
        return names.isNotEmpty &&
            (selectedAnswers[names.first] ?? '').trim().isNotEmpty;
      });
    }

    if (question.isOrdering && _orderingControls.isNotEmpty) {
      return _orderingControls.every(
        (c) => (selectedAnswers[c.name] ?? '').trim().isNotEmpty,
      );
    }

    if (question.isMultiChoice && question.choices.isNotEmpty) {
      return (selectedAnswers[question.inputBaseName] ?? '').isNotEmpty;
    }

    if (question.isMatch && question.matchData != null) {
      return question.matchData!.subQuestions.every(
        (s) => (selectedAnswers[s.inputName] ?? '').isNotEmpty,
      );
    }

    final checkboxControls = _answerableControls
        .where((c) => c.isMultipleChoice)
        .toList(growable: false);
    if (checkboxControls.isNotEmpty) {
      return checkboxControls.any(
        (c) => (selectedAnswers[c.name] ?? '').isNotEmpty,
      );
    }

    final gap = question.gapInputData;
    if ((question.isGapSelect || question.isDdwtos) && gap != null) {
      return List.generate(gap.gapCount, (i) => gap.inputName(i + 1)).every(
        (name) => (selectedAnswers[name] ?? '').isNotEmpty,
      );
    }

    final ddMarker = question.ddMarkerData;
    if (question.isDdImage && ddMarker != null) {
      return ddMarker.choices.any(
        (choice) => (selectedAnswers[choice.inputName] ?? '').isNotEmpty,
      );
    }

    final controls = _genericControls;
    if (controls.isNotEmpty) {
      return controls.where((c) => !c.isMultipleChoice).every(
            (c) => (selectedAnswers[c.name] ?? '').trim().isNotEmpty,
          );
    }

    return selectedAnswers.values.any((v) => v.trim().isNotEmpty);
  }

  List<Widget> _buildChoiceInputs() {
    final selected = selectedAnswers[question.inputBaseName];
    final widgets = <Widget>[
      ...question.choices.asMap().entries.map((entry) {
        final index = entry.key;
        final choice = entry.value;
        final letter =
            index < _letters.length ? _letters[index] : '${index + 1}';
        final selectedByUser = selected == choice.value;
        final isCorrectState = showCorrect && choice.isCorrect;
        final isIncorrectState =
            showCorrect && selectedByUser && !choice.isCorrect;
        return Padding(
          padding: EdgeInsets.only(bottom: choiceSpacing),
          child: OptionButton(
            label: letter,
            text: choice.text,
            htmlText: choice.htmlText,
            isSelected: selectedByUser || isCorrectState,
            isCorrectState: isCorrectState,
            isIncorrectState: isIncorrectState,
            isDisabled: _controlsDisabled,
            fontSize: baseFontSize ?? 15,
            onTap: () =>
                onSelectAnswer?.call(question.inputBaseName, choice.value),
          ),
        );
      }),
    ];

    // No Moodle Mobile, questões de escolha única permitem limpar seleção.
    if (!_controlsDisabled && selected != null && selected.isNotEmpty) {
      widgets.add(
        Align(
          alignment: Alignment.centerRight,
          child: OutlinedButton.icon(
            onPressed: () => onSelectAnswer?.call(question.inputBaseName, ''),
            icon: const Icon(Icons.clear_rounded, size: 16),
            label: const Text('Limpar minha escolha'),
          ),
        ),
      );
    }

    return widgets;
  }

  Widget _badge(String text, bool correct, AppColors colors) {
    final size = compact ? 26.0 : 34.0;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: correct ? AppTheme.success : colors.bgSurface,
        borderRadius: BorderRadius.circular(8),
      ),
      alignment: Alignment.center,
      child: Text(
        text,
        style: TextStyle(
          color: correct ? Colors.white : colors.textSecondary,
          fontWeight: FontWeight.w800,
          fontSize: compact ? 12 : 15,
        ),
      ),
    );
  }

  Widget _buildCheckboxInputs(
      List<MoodleAnswerControl> controls, AppColors colors) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: colors.cardDecoration(),
      // ListTile paints ink on the nearest Material; keep it above the card.
      child: Material(
          type: MaterialType.transparency,
          child: Column(
            children: controls.map((control) {
              final selected = selectedAnswers[control.name] == control.value;
              return CheckboxListTile(
                value: selected,
                onChanged: _controlsDisabled
                    ? null
                    : (next) => onSelectAnswer?.call(
                          control.name,
                          next == true ? control.value : '',
                        ),
                controlAffinity: ListTileControlAffinity.leading,
                activeColor: AppTheme.primary,
                title: _controlLabel(control, colors),
              );
            }).toList(),
          )),
    );
  }

  Widget _buildMatchInputs(TextStyle textStyle, AppColors colors) {
    final matchData = question.matchData!;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: colors.cardDecoration(),
      child: Column(
        children: matchData.subQuestions.asMap().entries.map((entry) {
          final index = entry.key;
          final sub = entry.value;
          final selected = selectedAnswers[sub.inputName] ??
              (!_isAnswerMode && showCorrect ? sub.correctValue : null);
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                _badge('${index + 1}', false, colors),
                const SizedBox(width: 10),
                Expanded(
                  flex: 5,
                  child: sub.htmlText.isNotEmpty
                      ? MoodleHtmlRenderer(
                          html: sub.htmlText,
                          textStyle: textStyle.copyWith(fontSize: 15),
                        )
                      : Text(sub.text, style: textStyle),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 4,
                  child: _dropdown(
                    value: selected,
                    options: matchData.options,
                    hint: 'Escolha uma opcao...',
                    colors: colors,
                    onChanged: (value) => onSelectAnswer?.call(
                      sub.inputName,
                      value ?? '',
                    ),
                  ),
                ),
              ],
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildGapInputs(AppColors colors) {
    final gap = question.gapInputData!;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: colors.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: List.generate(gap.gapCount, (index) {
          final gapNum = index + 1;
          final inputName = gap.inputName(gapNum);
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              children: [
                _badge('[$gapNum]', false, colors),
                const SizedBox(width: 10),
                Expanded(
                  child: _dropdown(
                    value: _displaySelectedAnswers[inputName],
                    options: gap.optionsForGap(gapNum),
                    hint: 'Preencha a lacuna [$gapNum]...',
                    colors: colors,
                    onChanged: (value) => onSelectAnswer?.call(
                      inputName,
                      value ?? '',
                    ),
                  ),
                ),
              ],
            ),
          );
        }),
      ),
    );
  }

  bool get _gapPromptHasInlineTargets {
    final gap = question.gapInputData;
    if (gap == null) return false;
    final html = _gapInlineHtml;
    return RegExp(r'\[\d+\]').hasMatch(html) ||
        RegExp(r'<select\b', caseSensitive: false).hasMatch(html);
  }

  String get _gapInlineHtml {
    final markerHtml = _gapPromptHtml;
    if (_promptQuality(markerHtml) == _PromptQuality.visibleText) {
      return markerHtml;
    }
    if (question.displayHtml.trim().isNotEmpty) return question.displayHtml;
    return markerHtml;
  }

  Widget _buildGapInlinePrompt(TextStyle textStyle) {
    final gap = question.gapInputData!;
    final html = MoodleHtmlRenderer.prepareHtml(_gapInlineHtml);
    if (html.trim().isEmpty) return Text(question.text, style: textStyle);
    if (!question.isDdwtos) {
      return _gapHtmlWidget(gap, html, textStyle, null, null);
    }
    // Moodle "drag and drop into text", as in the Moodle app: the items sit
    // in a box under the text; tap one to select it, then tap a gap to drop
    // it there. Dragging works too.
    return _SelectionScope<_DdwtosDrag>(
      builder: (context, selected, select) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!_controlsDisabled) ...[
            const TapToDropHint(),
            const SizedBox(height: 10),
          ],
          _gapHtmlWidget(gap, html, textStyle, selected, select),
          const SizedBox(height: 14),
          _ddwtosPool(gap, selected, select),
        ],
      ),
    );
  }

  Widget _gapHtmlWidget(GapInputData gap, String html, TextStyle textStyle,
      _DdwtosDrag? selected, ValueChanged<_DdwtosDrag?>? select) {
    return HtmlWidget(
      html,
      textStyle: textStyle,
      // HtmlWidget keeps the built gaps until a trigger changes: without the
      // answers here a filled gap would keep showing its old content.
      rebuildTriggers: [
        _controlsDisabled,
        mode,
        selected?.value,
        selected?.fromInput,
        for (var i = 1; i <= gap.gapCount; i++)
          _displaySelectedAnswers[gap.inputName(i)],
      ],
      customWidgetBuilder: (element) {
        final math = MoodleHtmlRenderer.buildMathWidgetForElement(
          element,
          textStyle,
        );
        if (math != null) return math;

        final gapNum = _gapNumberFromElement(element);
        if (gapNum == null || gapNum < 1 || gapNum > gap.gapCount) {
          return null;
        }
        final inputName = gap.inputName(gapNum);
        if (question.isDdwtos) {
          return InlineCustomWidget(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: _ddwtosGap(gap, gapNum, selected, select!),
            ),
          );
        }
        return InlineCustomWidget(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            child: _inlineDropdown(
              value: _displaySelectedAnswers[inputName],
              options: gap.optionsForGap(gapNum),
              hint: '[$gapNum]',
              onChanged: (value) => onSelectAnswer?.call(
                inputName,
                value ?? '',
              ),
            ),
          ),
        );
      },
      customStylesBuilder: _tableStyles,
    );
  }

  static Map<String, String>? _tableStyles(dynamic element) {
    if (element.localName == 'table') {
      return {
        'border-collapse': 'collapse',
        'width': 'auto',
        'max-width': '100%',
      };
    }
    if (element.localName == 'td' || element.localName == 'th') {
      return {'border': '1px solid #555', 'padding': '4px 8px'};
    }
    return null;
  }

  // ---- ddwtos (drag and drop into text) ----

  /// Drag item metadata (text, group, infinite): shown to students, so it
  /// comes from `display`; older saved questions only had it in `grading`.
  Map<String, dynamic>? _ddwtosChoice(String? value) {
    final choices = _ddwtosItems;
    if (value == null || choices == null) return null;
    final choice = choices[value];
    return choice is Map ? Map<String, dynamic>.from(choice) : null;
  }

  Map? get _ddwtosItems {
    final items =
        question.display['dragItems'] ?? question.grading['gapChoices'];
    return items is Map ? items : null;
  }

  int _ddwtosGroup(String value) =>
      (_ddwtosChoice(value)?['group'] as num?)?.toInt() ?? 1;

  Color _ddwtosColor(String value) => dragGroupColor(_ddwtosGroup(value));

  /// Like Moodle, an item leaves the box once every copy of it is placed,
  /// unless it is "infinite". Copies are drag items with the same text in
  /// the same group. Questions read from a Moodle server page carry no
  /// copy information: each item is one copy, Moodle's default.
  bool _ddwtosAvailable(ParsedChoice option) {
    final choices = _ddwtosItems;
    final me = _ddwtosChoice(option.value);
    final gap = question.gapInputData!;
    if (choices == null || me == null) {
      return !List.generate(gap.gapCount, (i) => gap.inputName(i + 1))
          .any((name) => _displaySelectedAnswers[name] == option.value);
    }
    bool same(dynamic c) =>
        c is Map && c['text'] == me['text'] && c['group'] == me['group'];
    final copies = choices.values.where(same).toList();
    if (copies.any((c) => c['infinite'] == true)) return true;
    var used = 0;
    for (var i = 1; i <= gap.gapCount; i++) {
      if (same(choices[_displaySelectedAnswers[gap.inputName(i)]])) used++;
    }
    return used < copies.length;
  }

  ParsedChoice? _ddwtosSelected(GapInputData gap, int gapNum) {
    final value = _displaySelectedAnswers[gap.inputName(gapNum)];
    if (value == null || value.isEmpty || value == '0') return null;
    return gap.optionsForGap(gapNum).where((o) => o.value == value).firstOrNull;
  }

  Widget _ddwtosChip(ParsedChoice option, {bool selected = false}) {
    final color = _ddwtosColor(option.value);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      padding: EdgeInsets.symmetric(horizontal: 10, vertical: compact ? 4 : 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: selected ? 0.55 : 0.18),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color, width: selected ? 3 : 1.5),
        boxShadow: selected
            ? [BoxShadow(color: color.withValues(alpha: 0.6), blurRadius: 8)]
            : null,
      ),
      child: Text(
        option.text,
        style: TextStyle(
          color: AppColors.dark.textPrimary,
          fontWeight: FontWeight.w700,
          fontSize: compact ? 13 : 15,
        ),
      ),
    );
  }

  /// A drag item: tap selects it (tap again to deselect), or drag it.
  Widget _ddwtosItem(ParsedChoice option, String? fromInput,
      _DdwtosDrag? selected, ValueChanged<_DdwtosDrag?> select) {
    final isSelected = selected != null &&
        selected.value == option.value &&
        selected.fromInput == fromInput;
    final chip = _ddwtosChip(option, selected: isSelected);
    if (_controlsDisabled || onSelectAnswer == null) return chip;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () =>
            select(isSelected ? null : _DdwtosDrag(option.value, fromInput)),
        child: Draggable<_DdwtosDrag>(
          data: _DdwtosDrag(option.value, fromInput),
          onDragStarted: () => select(null),
          feedback: Material(color: Colors.transparent, child: chip),
          childWhenDragging: Opacity(opacity: 0.35, child: chip),
          child: chip,
        ),
      ),
    );
  }

  Widget _ddwtosGap(GapInputData gap, int gapNum, _DdwtosDrag? selected,
      ValueChanged<_DdwtosDrag?> select) {
    final inputName = gap.inputName(gapNum);
    final options = gap.optionsForGap(gapNum);
    final current = _ddwtosSelected(gap, gapNum);
    final groupColor =
        options.isEmpty ? AppTheme.primary : _ddwtosColor(options.first.value);
    final enabled = !_controlsDisabled && onSelectAnswer != null;
    final accepts = enabled &&
        selected != null &&
        selected.fromInput != inputName &&
        options.any((o) => o.value == selected.value);

    void place(_DdwtosDrag item) {
      final from = item.fromInput;
      if (from != null && from != inputName) onSelectAnswer!(from, '');
      onSelectAnswer!(inputName, item.value);
    }

    return DragTarget<_DdwtosDrag>(
      key: ValueKey('ddwtos-gap-$gapNum'),
      onWillAcceptWithDetails: (details) =>
          enabled && options.any((o) => o.value == details.data.value),
      onAcceptWithDetails: (details) => place(details.data),
      builder: (context, candidates, rejected) {
        final highlight = candidates.isNotEmpty || accepts;
        if (current != null) {
          final item = _ddwtosItem(current, inputName, selected, select);
          if (!accepts) return item;
          // Another item is selected: tapping here puts it in this gap.
          return GestureDetector(
            onTap: () {
              place(selected);
              select(null);
            },
            child: AbsorbPointer(child: item),
          );
        }
        final box = Container(
          constraints: BoxConstraints(
            minWidth: compact ? 64 : 84,
            minHeight: compact ? 28 : 34,
          ),
          decoration: BoxDecoration(
            color: groupColor.withValues(alpha: highlight ? 0.25 : 0.06),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: groupColor.withValues(alpha: highlight ? 1 : 0.6),
              width: highlight ? 2.5 : 1.5,
            ),
          ),
        );
        if (!accepts) return box;
        return MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: () {
              place(selected);
              select(null);
            },
            child: box,
          ),
        );
      },
    );
  }

  Widget _ddwtosPool(GapInputData gap, _DdwtosDrag? selected,
      ValueChanged<_DdwtosDrag?> select) {
    final seen = <String>{};
    final items = <ParsedChoice>[
      for (var i = 1; i <= gap.gapCount; i++)
        for (final option in gap.optionsForGap(i))
          if (option.value.isNotEmpty &&
              option.value != '0' &&
              seen.add(option.value))
            option,
    ];
    final available = items.where(_ddwtosAvailable).toList();
    final enabled = !_controlsDisabled && onSelectAnswer != null;
    final colors = AppColors.dark;
    final returning = enabled && selected?.fromInput != null;

    // A placed item goes back to the box when dropped or tapped here.
    return DragTarget<_DdwtosDrag>(
      onWillAcceptWithDetails: (details) =>
          enabled && details.data.fromInput != null,
      onAcceptWithDetails: (details) =>
          onSelectAnswer!(details.data.fromInput!, ''),
      builder: (context, candidates, rejected) => GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: returning
            ? () {
                onSelectAnswer!(selected!.fromInput!, '');
                select(null);
              }
            : null,
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: colors.bgSurface.withValues(
                alpha: candidates.isNotEmpty || returning ? 0.9 : 0.5),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
                color: returning ? AppTheme.primary : colors.bgCardAlt),
          ),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final option in available)
                _ddwtosItem(option, null, selected, select),
              if (available.isEmpty)
                Text(
                  'Todas as palavras foram usadas.',
                  style: TextStyle(color: colors.textSecondary, fontSize: 12),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // ---- cloze (embedded answers) ----

  /// Like Moodle, each embedded answer is a field inside the sentence:
  /// menu, radio buttons (MULTICHOICE_V/_H), check boxes (MULTIRESPONSE)
  /// or a text box.
  Widget _buildClozeInlinePrompt(
      String source, TextStyle textStyle, AppColors colors) {
    final html = MoodleHtmlRenderer.prepareHtml(source.replaceAll(
        RegExp(r'<span class="prompt">\s*Lacuna[^<]*</span>'), ''));
    final controls = {for (final c in question.answerControls) c.name: c};
    return HtmlWidget(
      html,
      textStyle: textStyle,
      // Typed text keeps its own state; only choices rebuild the fields.
      rebuildTriggers: [
        _controlsDisabled,
        mode,
        for (final c in controls.values)
          if (c.type != 'text' && c.type != 'number') selectedAnswers[c.name],
      ],
      customStylesBuilder: _tableStyles,
      customWidgetBuilder: (element) {
        final math =
            MoodleHtmlRenderer.buildMathWidgetForElement(element, textStyle);
        if (math != null) return math;
        final tag = element.localName ?? '';
        if (tag == 'span' && element.classes.contains('cloze-multi')) {
          final boxes = <({String name, String label})>[
            for (final answer in element.querySelectorAll('.cloze-answer'))
              if (answer.querySelector('input')?.attributes['name']
                  case final String name)
                (
                  name: name,
                  label: answer
                          .querySelector('[data-region="answer-label"]')
                          ?.text ??
                      '',
                ),
          ];
          if (boxes.isEmpty) return null;
          return InlineCustomWidget(
            alignment: PlaceholderAlignment.middle,
            child: _clozeCheckboxes(boxes, colors,
                horizontal: _clozeLayout(boxes.first.name) == 'horizontal'),
          );
        }
        final name = element.attributes['name'];
        final control = controls[name];
        if (name == null || control == null) return null;
        if (tag == 'select') {
          final layout = _clozeLayout(name);
          if (layout == 'vertical' || layout == 'horizontal') {
            return InlineCustomWidget(
              alignment: PlaceholderAlignment.middle,
              child: _clozeRadios(control, colors,
                  horizontal: layout == 'horizontal'),
            );
          }
          return InlineCustomWidget(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: _inlineDropdown(
                value: selectedAnswers[name],
                options: control.options
                    .where((o) => o.value.isNotEmpty && o.value != '0')
                    .toList(),
                hint: '',
                onChanged: (value) => onSelectAnswer?.call(name, value ?? ''),
              ),
            ),
          );
        }
        if (tag == 'input') {
          return InlineCustomWidget(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: _InlineTextField(
                key: ValueKey(name),
                initialValue: selectedAnswers[name] ?? '',
                numeric: control.type == 'number',
                enabled: !_controlsDisabled && onSelectAnswer != null,
                compact: compact,
                onChanged: (value) => onSelectAnswer?.call(name, value.trim()),
              ),
            ),
          );
        }
        return null;
      },
    );
  }

  /// Field names placed inside the cloze text (not repeated below it).
  Set<String> get _clozeInlineNames => {
        for (final m in RegExp(r'name="([^"]+)"').allMatches(_promptHtml))
          if (!m.group(1)!.endsWith('sequencecheck')) m.group(1)!,
      };

  String? _clozeLayout(String name) {
    final layouts = question.display['clozeLayouts'];
    if (layouts is Map && layouts[name] != null) return '${layouts[name]}';
    final parts = question.grading['clozeParts'];
    if (parts is! List) return null;
    for (final part in parts) {
      if (part is Map && (part['names'] as List?)?.contains(name) == true) {
        return part['layout']?.toString();
      }
    }
    return null;
  }

  Widget _clozeCheckboxes(
      List<({String name, String label})> boxes, AppColors colors,
      {required bool horizontal}) {
    final enabled = !_controlsDisabled && onSelectAnswer != null;
    final tiles = [
      for (final box in boxes)
        InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: enabled
              ? () => onSelectAnswer!(
                  box.name, selectedAnswers[box.name] == '1' ? '' : '1')
              : null,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.all(6),
                child: Icon(
                  selectedAnswers[box.name] == '1'
                      ? Icons.check_box_rounded
                      : Icons.check_box_outline_blank_rounded,
                  size: 20,
                  color: selectedAnswers[box.name] == '1'
                      ? AppTheme.primary
                      : colors.textSecondary,
                ),
              ),
              Flexible(
                  child: Text(box.label,
                      style: TextStyle(color: colors.textPrimary))),
              const SizedBox(width: 10),
            ],
          ),
        ),
    ];
    return horizontal
        ? Wrap(children: tiles)
        : Column(crossAxisAlignment: CrossAxisAlignment.start, children: tiles);
  }

  int? _gapNumberFromElement(dynamic element) {
    final localName = element.localName?.toString().toLowerCase() ?? '';
    if (localName != 'select' &&
        localName != 'span' &&
        localName != 'input' &&
        localName != 'textarea') {
      return null;
    }
    final name = element.attributes['name']?.toString() ?? '';
    final fromName = RegExp(r'(?:_p|gap|blank)(\d+)$', caseSensitive: false)
        .firstMatch(name)
        ?.group(1);
    if (fromName != null) return int.tryParse(fromName);

    final text = element.text?.toString() ?? '';
    final fromText = RegExp(r'\[(\d+)\]').firstMatch(text)?.group(1);
    if (fromText != null) return int.tryParse(fromText);
    return null;
  }

  Widget _buildDdMarkerInputs() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildInfoBanner(
          icon: Icons.touch_app_rounded,
          color: AppTheme.accent,
          message:
              'Selecione um marcador e toque na imagem para posicionar. Toque em um marcador existente para remover.',
        ),
        const SizedBox(height: 10),
        _DdMarkerInput(
          data: question.ddMarkerData!,
          selectedAnswers: selectedAnswers,
          disabled: _controlsDisabled,
          compact: compact,
          onChanged: (inputName, value) =>
              onSelectAnswer?.call(inputName, value),
        ),
      ],
    );
  }

  Widget _buildOrderingInputs(TextStyle textStyle) {
    final ordering = question.display['ordering'];
    return _OrderingInput(
      numbering:
          ordering is Map ? '${ordering['numbering'] ?? 'none'}' : 'none',
      controls: _orderingControls,
      selectedAnswers: _displaySelectedAnswers,
      disabled: _controlsDisabled,
      compact: compact,
      textStyle: textStyle,
      onChanged: (inputName, value) => onSelectAnswer?.call(inputName, value),
    );
  }

  Map<String, String> _correctAnswersFromRightAnswer() {
    final html = question.rightAnswerHtml;
    if (html.trim().isEmpty) return const {};

    final result = <String, String>{};
    final plain = _normalizeAnswerText(_plainHtml(html));
    final gap = question.gapInputData;
    if ((question.isGapSelect || question.isDdwtos) && gap != null) {
      for (var i = 1; i <= gap.gapCount; i++) {
        final options = gap.optionsForGap(i);
        final value = _valueWhoseTextAppearsIn(plain, options);
        if (value != null) result[gap.inputName(i)] = value;
      }
    }

    if (question.isOrdering) {
      for (final control in _orderingControls) {
        final label = _normalizeAnswerText(
          control.label.isNotEmpty
              ? control.label
              : _plainHtml(control.htmlLabel),
        );
        if (label.isEmpty) continue;

        final rank = _rankBeforeLabel(plain, label);
        if (rank == null) continue;
        final value = _valueForRank(control, rank);
        if (value.isNotEmpty) result[control.name] = value;
      }
    }

    return result;
  }

  String? _valueWhoseTextAppearsIn(
    String plainRightAnswer,
    List<ParsedChoice> options,
  ) {
    final sorted = [...options]
      ..sort((a, b) => b.text.length.compareTo(a.text.length));
    for (final option in sorted) {
      final text = _normalizeAnswerText(option.text);
      if (text.isNotEmpty && plainRightAnswer.contains(text)) {
        return option.value;
      }
    }
    return null;
  }

  int? _rankBeforeLabel(String plainRightAnswer, String normalizedLabel) {
    final escaped = RegExp.escape(normalizedLabel);
    final match =
        RegExp(r'(?:^|\s)(\d+)\.?\s+' + escaped).firstMatch(plainRightAnswer);
    return match == null ? null : int.tryParse(match.group(1) ?? '');
  }

  String _valueForRank(MoodleAnswerControl control, int rank) {
    for (final option in control.options) {
      if (option.value.trim() == '$rank' || option.text.trim() == '$rank') {
        return option.value;
      }
    }
    final index = rank - 1;
    if (index >= 0 && index < control.options.length) {
      return control.options[index].value;
    }
    return '';
  }

  static String _plainHtml(String html) {
    return html
        .replaceAll(
            RegExp(r'<script\b[^>]*>.*?</script>',
                caseSensitive: false, dotAll: true),
            ' ')
        .replaceAll(
            RegExp(r'<style\b[^>]*>.*?</style>',
                caseSensitive: false, dotAll: true),
            ' ')
        .replaceAll(RegExp(r'<[^>]+>'), ' ')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&#160;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static String _normalizeAnswerText(String value) {
    return value
        .toLowerCase()
        .replaceAll(RegExp(r'[^\p{L}\p{N}%]+', unicode: true), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  Widget _buildGenericControls(
      List<MoodleAnswerControl> controls, AppColors colors) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: colors.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: controls.map((control) {
          final radios = question.isCloze ? _clozeLayout(control.name) : null;
          if ((radios == 'vertical' || radios == 'horizontal') &&
              control.isSelect) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _labeledField(
                control,
                colors,
                _clozeRadios(control, colors,
                    horizontal: radios == 'horizontal'),
              ),
            );
          }
          if (control.isSelect || control.isSingleChoice) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _labeledField(
                control,
                colors,
                _dropdown(
                  value: selectedAnswers[control.name],
                  options: control.options,
                  hint: 'Escolha uma opcao...',
                  colors: colors,
                  onChanged: (value) => onSelectAnswer?.call(
                    control.name,
                    value ?? '',
                  ),
                ),
              ),
            );
          }

          // As in the Moodle app: "Resposta:" over the box, "Resposta" in it.
          final main = control.name == question.answerInputName ||
              (question.isEssay && control.isLongText);
          final field = TextFormField(
            initialValue: selectedAnswers[control.name] ?? control.value,
            enabled: !_controlsDisabled,
            minLines: control.isLongText ? 4 : 1,
            maxLines: control.isLongText ? 8 : 1,
            keyboardType: control.type == 'number'
                ? const TextInputType.numberWithOptions(
                    decimal: true, signed: true)
                : null,
            style: TextStyle(color: colors.textPrimary),
            decoration: InputDecoration(
              labelText: main && !control.isLongText ? 'Resposta:' : null,
              hintText: main
                  ? 'Resposta'
                  : control.type == 'number'
                      ? 'Digite um valor numerico...'
                      : 'Digite sua resposta...',
            ),
            onChanged: (value) => onSelectAnswer?.call(
              control.name,
              value.trim(),
            ),
          );
          return Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _labeledField(
              control,
              colors,
              control.name == question.answerInputName
                  ? _withUnits(field, colors)
                  : field,
            ),
          );
        }).toList(),
      ),
    );
  }

  /// Numerical units chosen apart from the number, as in Moodle: radio
  /// buttons or a menu, before or after the box ("unitsleft").
  Widget _withUnits(Widget field, AppColors colors) {
    final units = question.display['units'];
    if (units is! Map) return field;
    final name = '${units['name']}';
    final left = units['left'] == true;
    final options = [for (final o in units['options'] as List? ?? []) '$o'];
    final selected = selectedAnswers[name];
    if (units['style'] == 'select') {
      final menu = SizedBox(
        width: compact ? 120 : 150,
        child: _dropdown(
          value: selected,
          options: [for (final o in options) ParsedChoice(value: o, text: o)],
          hint: 'Unidade',
          colors: colors,
          onChanged: (value) => onSelectAnswer?.call(name, value ?? ''),
        ),
      );
      return Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: left
            ? [menu, const SizedBox(width: 8), Expanded(child: field)]
            : [Expanded(child: field), const SizedBox(width: 8), menu],
      );
    }
    final radios = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final option in options)
          InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: _controlsDisabled
                ? null
                : () => onSelectAnswer?.call(name, option),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Icon(
                    selected == option
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_unchecked_rounded,
                    size: 20,
                    color: selected == option
                        ? AppTheme.primary
                        : colors.textSecondary,
                  ),
                ),
                Text(option, style: TextStyle(color: colors.textPrimary)),
              ],
            ),
          ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: left
          ? [radios, const SizedBox(height: 8), field]
          : [field, const SizedBox(height: 8), radios],
    );
  }

  Widget _clozeRadios(MoodleAnswerControl control, AppColors colors,
      {required bool horizontal}) {
    final selected = selectedAnswers[control.name];
    final options = control.options
        .where((o) => o.value.isNotEmpty && o.value != '0')
        .toList();
    final tiles = [
      for (final option in options)
        InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: _controlsDisabled
              ? null
              : () => onSelectAnswer?.call(control.name, option.value),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.all(8),
                child: Icon(
                  selected == option.value
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_unchecked_rounded,
                  size: 20,
                  color: selected == option.value
                      ? AppTheme.primary
                      : colors.textSecondary,
                ),
              ),
              Flexible(
                child: Text(option.text,
                    style: TextStyle(color: colors.textPrimary)),
              ),
              const SizedBox(width: 12),
            ],
          ),
        ),
    ];
    return horizontal
        ? Wrap(spacing: 4, runSpacing: 4, children: tiles)
        : Column(crossAxisAlignment: CrossAxisAlignment.start, children: tiles);
  }

  Widget _labeledField(
      MoodleAnswerControl control, AppColors colors, Widget field) {
    final hasLabel = control.label.isNotEmpty || control.htmlLabel.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (hasLabel) ...[
          DefaultTextStyle(
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: compact ? 12 : 13,
              fontWeight: FontWeight.w700,
            ),
            child: _controlLabel(control, colors),
          ),
          const SizedBox(height: 8),
        ],
        field,
      ],
    );
  }

  Widget _controlLabel(MoodleAnswerControl control, AppColors colors) {
    if (control.htmlLabel.isNotEmpty) {
      return MoodleHtmlRenderer(
        html: control.htmlLabel,
        textStyle: TextStyle(
          color: colors.textPrimary,
          fontSize: compact ? 13 : 15,
          fontWeight: FontWeight.w600,
        ),
      );
    }
    return Text(
      control.label.isNotEmpty ? control.label : 'Resposta',
      style: TextStyle(
        color: colors.textPrimary,
        fontSize: compact ? 13 : 15,
        fontWeight: FontWeight.w600,
      ),
    );
  }

  Widget _dropdown({
    required String? value,
    required List<ParsedChoice> options,
    required String hint,
    required ValueChanged<String?> onChanged,
    AppColors? colors,
  }) {
    final effectiveColors = colors ?? AppColors.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      decoration: BoxDecoration(
        color: effectiveColors.bgSurface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: effectiveColors.bgCardAlt),
      ),
      child: _AnswerDropdown(
        value: value,
        options: options,
        hint: hint,
        compact: false,
        isExpanded: true,
        disabled: _controlsDisabled,
        onChanged: onChanged,
      ),
    );
  }

  Widget _inlineDropdown({
    required String? value,
    required List<ParsedChoice> options,
    required String hint,
    required ValueChanged<String?> onChanged,
    AppColors? colors,
  }) {
    final colors2 = colors ?? AppColors.dark;
    final selected = _AnswerDropdown.selectedValue(value, options);
    return ConstrainedBox(
      constraints: BoxConstraints(
        minWidth: compact ? 96 : 118,
        maxWidth: compact ? 160 : 220,
        minHeight: compact ? 34 : 38,
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: _controlsDisabled ? colors2.bgCard : colors2.bgSurface,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: selected == null ? colors2.bgCardAlt : AppTheme.primary,
            width: selected == null ? 1 : 1.5,
          ),
        ),
        child: DropdownButtonHideUnderline(
          child: _AnswerDropdown(
            value: selected,
            options: options,
            hint: hint,
            compact: true,
            isExpanded: true,
            disabled: _controlsDisabled,
            onChanged: onChanged,
          ),
        ),
      ),
    );
  }

  Widget _buildSubmitButton(bool hasAnswer) {
    if (hasAnswered) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppTheme.success.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppTheme.success.withValues(alpha: 0.4)),
        ),
        child: const Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.check_circle, color: AppTheme.success),
            SizedBox(width: 8),
            Text(
              'Resposta enviada! Aguardando resultado...',
              style: TextStyle(
                color: AppTheme.success,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      );
    }

    return ElevatedButton.icon(
      onPressed: (hasAnswer && !isSubmitting) ? onSubmit : null,
      icon: isSubmitting
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                color: Colors.white,
                strokeWidth: 2,
              ),
            )
          : const Icon(Icons.send_rounded),
      label: Text(isSubmitting ? 'Enviando...' : 'Confirmar resposta'),
      style: ElevatedButton.styleFrom(
        backgroundColor: hasAnswer
            ? AppTheme.success
            : AppTheme.primary.withValues(alpha: 0.5),
        minimumSize: const Size(double.infinity, 52),
      ),
    );
  }

  _QuestionUiSpec get _uiSpec {
    if (question.type == 'description') {
      return const _QuestionUiSpec(
        title: 'Informação',
        instruction: 'Texto para leitura; não há resposta.',
        icon: Icons.info_outline_rounded,
        color: AppTheme.accent,
      );
    }
    if (question.isDdImage) {
      return const _QuestionUiSpec(
        title: 'Marcacao em imagem',
        instruction: 'Toque para posicionar marcadores visuais na figura.',
        icon: Icons.add_location_alt_rounded,
        color: AppTheme.warning,
      );
    }
    if (question.isMatch) {
      return const _QuestionUiSpec(
        title: 'Associacao',
        instruction: 'Selecione uma opcao para cada item da coluna.',
        icon: Icons.alt_route_rounded,
        color: AppTheme.accent,
      );
    }
    if (question.isDdwtos) {
      return const _QuestionUiSpec(
        title: 'Arrastar para o texto',
        instruction:
            'Arraste as palavras para as lacunas (ou toque na lacuna).',
        icon: Icons.drag_indicator_rounded,
        color: AppTheme.primary,
      );
    }
    if (question.isGapSelect || question.isDdwtos) {
      return const _QuestionUiSpec(
        title: 'Preencher lacunas',
        instruction: 'Cada lacuna deve receber uma unica opcao valida.',
        icon: Icons.segment_rounded,
        color: AppTheme.primary,
      );
    }
    if (question.isMultiChoice && question.choices.isNotEmpty) {
      return const _QuestionUiSpec(
        title: 'Escolha unica',
        instruction: 'Selecione uma alternativa. Voce pode limpar a escolha.',
        icon: Icons.radio_button_checked_rounded,
        color: AppTheme.success,
      );
    }
    if (_answerableControls.any((c) => c.isMultipleChoice)) {
      return const _QuestionUiSpec(
        title: 'Multipla selecao',
        instruction: 'Marque uma ou mais opcoes conforme o enunciado.',
        icon: Icons.check_box_rounded,
        color: AppTheme.success,
      );
    }
    if (question.isNumerical) {
      return const _QuestionUiSpec(
        title: 'Resposta numerica',
        instruction: 'Informe um valor numerico no campo de resposta.',
        icon: Icons.calculate_rounded,
        color: AppTheme.warning,
      );
    }
    if (question.isOrdering) {
      return const _QuestionUiSpec(
        title: 'Ordenacao',
        instruction: 'Organize os itens na sequencia esperada.',
        icon: Icons.reorder_rounded,
        color: AppTheme.accent,
      );
    }
    if (question.isCloze) {
      return const _QuestionUiSpec(
        title: 'Preencha as lacunas',
        instruction: 'Responda a cada campo no enunciado.',
        icon: Icons.edit_note_rounded,
        color: AppTheme.primary,
      );
    }
    if (question.isShortAnswer || question.isEssay) {
      return const _QuestionUiSpec(
        title: 'Resposta textual',
        instruction: 'Digite a resposta no campo indicado.',
        icon: Icons.short_text_rounded,
        color: AppTheme.primary,
      );
    }

    return const _QuestionUiSpec(
      title: 'Questao',
      instruction: 'Interaja com os campos de resposta antes de confirmar.',
      icon: Icons.quiz_rounded,
      color: AppTheme.primary,
    );
  }

  static Widget _buildInfoBanner({
    required IconData icon,
    required Color color,
    required String message,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(icon, color: color, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DdMarkerInput extends StatefulWidget {
  final DdMarkerData data;
  final Map<String, String> selectedAnswers;
  final bool disabled;
  final bool compact;
  final void Function(String inputName, String value) onChanged;

  const _DdMarkerInput({
    required this.data,
    required this.selectedAnswers,
    required this.disabled,
    required this.compact,
    required this.onChanged,
  });

  @override
  State<_DdMarkerInput> createState() => _DdMarkerInputState();
}

class _DdMarkerInputState extends State<_DdMarkerInput> {
  int _activeChoiceIndex = 0;
  ImageInfo? _imageInfo;
  ImageStream? _imageStream;
  ImageStreamListener? _imageListener;
  String? _resolvedImageUrl;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolveImage();
  }

  @override
  void didUpdateWidget(covariant _DdMarkerInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data.backgroundImageUrl != widget.data.backgroundImageUrl) {
      _imageInfo = null;
      _resolveImage(force: true);
    }
    if (_activeChoiceIndex >= widget.data.choices.length) {
      _activeChoiceIndex = 0;
    }
  }

  @override
  void dispose() {
    _removeImageListener();
    super.dispose();
  }

  void _resolveImage({bool force = false}) {
    final url = widget.data.backgroundImageUrl;
    if (!force && _resolvedImageUrl == url && _imageInfo != null) return;

    _removeImageListener();
    _resolvedImageUrl = url;
    final provider = NetworkImage(url);
    final stream = provider.resolve(createLocalImageConfiguration(context));
    final listener = ImageStreamListener((info, _) {
      if (!mounted) return;
      setState(() => _imageInfo = info);
    });
    _imageStream = stream;
    _imageListener = listener;
    stream.addListener(listener);
  }

  void _removeImageListener() {
    final listener = _imageListener;
    final stream = _imageStream;
    if (listener != null && stream != null) {
      stream.removeListener(listener);
    }
    _imageListener = null;
    _imageStream = null;
  }

  @override
  Widget build(BuildContext context) {
    final choices = widget.data.choices;
    if (choices.isEmpty || widget.data.backgroundImageUrl.isEmpty) {
      return const SizedBox.shrink();
    }

    final activeChoice = choices[_activeChoiceIndex];
    final naturalWidth = _imageInfo?.image.width.toDouble();
    final naturalHeight = _imageInfo?.image.height.toDouble();
    final aspectRatio = naturalWidth != null &&
            naturalHeight != null &&
            naturalWidth > 0 &&
            naturalHeight > 0
        ? naturalWidth / naturalHeight
        : 16 / 9;

    return Container(
      padding: EdgeInsets.all(widget.compact ? 10 : 14),
      decoration: context.appColors.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildMarkerToolbar(choices),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final height = width / aspectRatio;
              return GestureDetector(
                onTapUp: widget.disabled || naturalWidth == null
                    ? null
                    : (details) => _addMarker(
                          activeChoice,
                          details.localPosition,
                          Size(width, height),
                        ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    width: width,
                    height: height,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Image.network(
                          widget.data.backgroundImageUrl,
                          fit: BoxFit.fill,
                          gaplessPlayback: true,
                          errorBuilder: (context, __, ___) {
                            final c = context.appColors;
                            return Container(
                              color: c.bgSurface,
                              alignment: Alignment.center,
                              child: Icon(
                                Icons.broken_image_rounded,
                                color: c.textSecondary,
                              ),
                            );
                          },
                        ),
                        if (naturalWidth != null)
                          ..._buildPlacedMarkers(
                            choices,
                            Size(width, height),
                            naturalWidth,
                          ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildMarkerToolbar(List<DdMarkerChoice> choices) {
    final colors = context.appColors;
    return Row(
      children: [
        Expanded(
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: choices.asMap().entries.map((entry) {
              final index = entry.key;
              final choice = entry.value;
              final count = _pointsFor(choice).length;
              return ChoiceChip(
                label:
                    Text(count > 0 ? '${choice.text} ($count)' : choice.text),
                selected: index == _activeChoiceIndex,
                onSelected: widget.disabled
                    ? null
                    : (_) => setState(() => _activeChoiceIndex = index),
                selectedColor: AppTheme.primary,
                backgroundColor: colors.bgSurface,
                labelStyle: TextStyle(
                  color: colors.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
                side: BorderSide(color: colors.bgCardAlt),
              );
            }).toList(),
          ),
        ),
        Tooltip(
          message: 'Limpar marcadores',
          child: IconButton(
            onPressed: widget.disabled ? null : _clearMarkers,
            icon: const Icon(Icons.clear_all_rounded),
            color: colors.textSecondary,
          ),
        ),
      ],
    );
  }

  List<Widget> _buildPlacedMarkers(
    List<DdMarkerChoice> choices,
    Size displaySize,
    double naturalWidth,
  ) {
    final scale = displaySize.width / naturalWidth;
    final markers = <Widget>[];

    for (final choice in choices) {
      final points = _pointsFor(choice);
      for (var i = 0; i < points.length; i++) {
        final point = points[i];
        markers.add(Positioned(
          left: point.x * scale,
          top: point.y * scale,
          child: GestureDetector(
            onTap: widget.disabled ? null : () => _removeMarker(choice, i),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: AppTheme.warning.withValues(alpha: 0.95),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: Colors.black54, width: 1.5),
                boxShadow: const [
                  BoxShadow(
                    color: Colors.black45,
                    blurRadius: 6,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.my_location_rounded,
                    size: 12,
                    color: Colors.black87,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    choice.text,
                    style: const TextStyle(
                      color: Colors.black87,
                      fontSize: 11,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ));
      }
    }

    return markers;
  }

  void _addMarker(DdMarkerChoice choice, Offset localPosition, Size size) {
    final naturalWidth = _imageInfo?.image.width.toDouble();
    if (naturalWidth == null || naturalWidth <= 0) return;

    final scale = size.width / naturalWidth;
    final x = (localPosition.dx / scale).round().clamp(0, naturalWidth.round());
    final naturalHeight = _imageInfo?.image.height.toDouble() ?? size.height;
    final y =
        (localPosition.dy / scale).round().clamp(0, naturalHeight.round());
    final points = [
      ..._pointsFor(choice),
      _MarkerPoint(x.toDouble(), y.toDouble())
    ];
    widget.onChanged(choice.inputName, _formatPoints(points));
  }

  void _removeMarker(DdMarkerChoice choice, int index) {
    final points = [..._pointsFor(choice)];
    if (index < 0 || index >= points.length) return;
    points.removeAt(index);
    widget.onChanged(choice.inputName, _formatPoints(points));
  }

  void _clearMarkers() {
    for (final choice in widget.data.choices) {
      widget.onChanged(choice.inputName, '');
    }
  }

  List<_MarkerPoint> _pointsFor(DdMarkerChoice choice) {
    final raw = widget.selectedAnswers[choice.inputName] ?? '';
    if (raw.trim().isEmpty) return const [];
    final points = <_MarkerPoint>[];
    for (final item in raw.split(';')) {
      final parts = item.split(',');
      if (parts.length != 2) continue;
      final x = double.tryParse(parts[0].trim());
      final y = double.tryParse(parts[1].trim());
      if (x == null || y == null) continue;
      points.add(_MarkerPoint(x, y));
    }
    return points;
  }

  String _formatPoints(List<_MarkerPoint> points) {
    return points
        .map((point) => '${point.x.round()},${point.y.round()}')
        .join(';');
  }
}

class _MarkerPoint {
  final double x;
  final double y;

  const _MarkerPoint(this.x, this.y);
}

class _AnswerDropdown extends StatefulWidget {
  final String? value;
  final List<ParsedChoice> options;
  final String hint;
  final bool compact;
  final bool isExpanded;
  final bool disabled;
  final ValueChanged<String?> onChanged;

  const _AnswerDropdown({
    required this.value,
    required this.options,
    required this.hint,
    required this.compact,
    required this.isExpanded,
    required this.disabled,
    required this.onChanged,
  });

  static String? selectedValue(String? value, List<ParsedChoice> options) {
    final normalized = value?.trim();
    if (normalized == null || normalized.isEmpty) return null;
    for (final option in options) {
      if (option.value.trim() == normalized) return option.value;
    }
    return null;
  }

  @override
  State<_AnswerDropdown> createState() => _AnswerDropdownState();
}

class _AnswerDropdownState extends State<_AnswerDropdown> {
  String? _selected;

  @override
  void initState() {
    super.initState();
    _selected = _AnswerDropdown.selectedValue(widget.value, widget.options);
  }

  @override
  void didUpdateWidget(covariant _AnswerDropdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = _AnswerDropdown.selectedValue(widget.value, widget.options);
    if (next != _selected) _selected = next;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return DropdownButton<String>(
      value: _selected,
      isExpanded: widget.isExpanded,
      isDense: widget.compact,
      underline: const SizedBox.shrink(),
      dropdownColor: colors.bgCard,
      hint: Text(
        widget.hint,
        style: TextStyle(
          color: colors.textSecondary,
          fontSize: 13,
          fontWeight: widget.compact ? FontWeight.w700 : FontWeight.w400,
        ),
      ),
      selectedItemBuilder: (context) => widget.options
          .map(
            (option) => Align(
              alignment: Alignment.centerLeft,
              child: Text(
                option.text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: colors.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          )
          .toList(),
      items: widget.options
          .map(
            (option) => DropdownMenuItem<String>(
              value: option.value,
              child: Text(
                option.text,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: colors.textPrimary),
              ),
            ),
          )
          .toList(),
      onChanged: widget.disabled
          ? null
          : (value) {
              setState(() => _selected =
                  _AnswerDropdown.selectedValue(value, widget.options));
              widget.onChanged(value);
            },
    );
  }
}

class _QuestionUiSpec {
  final String title;
  final String instruction;
  final IconData icon;
  final Color color;

  const _QuestionUiSpec({
    required this.title,
    required this.instruction,
    required this.icon,
    required this.color,
  });
}

class _OrderingInput extends StatefulWidget {
  final List<MoodleAnswerControl> controls;
  final Map<String, String> selectedAnswers;
  final bool disabled;
  final bool compact;
  final TextStyle textStyle;
  final void Function(String inputName, String value) onChanged;

  /// Moodle's "numberingstyle": none, abc, ABCD, 123, iii, IIII.
  final String numbering;

  const _OrderingInput({
    this.numbering = 'none',
    required this.controls,
    required this.selectedAnswers,
    required this.disabled,
    required this.compact,
    required this.textStyle,
    required this.onChanged,
  });

  @override
  State<_OrderingInput> createState() => _OrderingInputState();
}

class _OrderingInputState extends State<_OrderingInput> {
  late List<MoodleAnswerControl> _ordered;

  @override
  void initState() {
    super.initState();
    _ordered = _buildOrderedControls();
    // Like Moodle, the order on screen is the response: submitting without
    // moving anything sends this order, not an empty answer.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.disabled) return;
      final answered = widget.controls
          .any((c) => (widget.selectedAnswers[c.name] ?? '').isNotEmpty);
      if (!answered) _publish();
    });
  }

  void _publish() {
    for (var i = 0; i < _ordered.length; i++) {
      final control = _ordered[i];
      widget.onChanged(control.name, _valueForRank(control, i + 1));
    }
  }

  void _reorder(int oldIndex, int newIndex) {
    if (widget.disabled || oldIndex == newIndex) return;
    setState(() => _ordered.insert(newIndex, _ordered.removeAt(oldIndex)));
    _publish();
  }

  @override
  void didUpdateWidget(covariant _OrderingInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controls != widget.controls ||
        oldWidget.selectedAnswers != widget.selectedAnswers) {
      _ordered = _buildOrderedControls();
    }
  }

  List<MoodleAnswerControl> _buildOrderedControls() {
    final entries = widget.controls.asMap().entries.map((entry) {
      final index = entry.key;
      final control = entry.value;
      return MapEntry(
        control,
        _rankForControl(control) ?? (index + 1),
      );
    }).toList();

    entries.sort((a, b) {
      final byRank = a.value.compareTo(b.value);
      if (byRank != 0) return byRank;
      return widget.controls
          .indexOf(a.key)
          .compareTo(widget.controls.indexOf(b.key));
    });
    return entries.map((entry) => entry.key).toList(growable: true);
  }

  int? _rankForValue(String value, List<ParsedChoice> options) {
    if (value.trim().isEmpty) return null;

    for (final option in options) {
      if (option.value == value) {
        final numericFromText = int.tryParse(option.text.trim());
        if (numericFromText != null && numericFromText > 0) {
          return numericFromText;
        }
        final numericFromValue = int.tryParse(option.value.trim());
        if (numericFromValue != null && numericFromValue > 0) {
          return numericFromValue;
        }
      }
    }

    final numeric = int.tryParse(value.trim());
    return (numeric != null && numeric > 0) ? numeric : null;
  }

  String _valueForRank(MoodleAnswerControl control, int rank) {
    for (final option in control.options) {
      if (option.value.trim() == '$rank' || option.text.trim() == '$rank') {
        return option.value;
      }
    }

    final index = rank - 1;
    if (index >= 0 && index < control.options.length) {
      return control.options[index].value;
    }

    return control.options.isNotEmpty ? control.options.first.value : '';
  }

  int? _rankForControl(MoodleAnswerControl control) {
    return _rankForValue(
        widget.selectedAnswers[control.name] ?? '', control.options);
  }

  void _move(int index, int delta) {
    if (widget.disabled) return;
    final nextIndex = index + delta;
    if (nextIndex < 0 || nextIndex >= _ordered.length) return;

    _reorder(index, nextIndex);
  }

  @override
  Widget build(BuildContext context) {
    if (_ordered.isEmpty) return const SizedBox.shrink();
    final colors = context.appColors;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: colors.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Arraste os itens (ou use as setas) para colocá-los na ordem.',
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: widget.compact ? 11 : 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            itemCount: _ordered.length,
            onReorderItem: _reorder,
            itemBuilder: (context, index) => Padding(
              key: ValueKey(_ordered[index].name),
              padding: const EdgeInsets.only(bottom: 8),
              child: _orderingTile(index),
            ),
          ),
        ],
      ),
    );
  }

  Widget _orderingTile(int index) {
    final colors = context.appColors;
    final control = _ordered[index];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: colors.bgSurface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.bgCardAlt),
      ),
      child: Row(
        children: [
          ReorderableDragStartListener(
            index: index,
            enabled: !widget.disabled,
            child: MouseRegion(
              cursor: widget.disabled
                  ? SystemMouseCursors.basic
                  : SystemMouseCursors.grab,
              child: Icon(
                Icons.drag_handle_rounded,
                color: colors.textSecondary.withValues(alpha: 0.8),
              ),
            ),
          ),
          const SizedBox(width: 10),
          if (orderingNumber(widget.numbering, index) case final number?)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Text(number,
                  style:
                      widget.textStyle.copyWith(fontWeight: FontWeight.w800)),
            ),
          Expanded(child: _orderingLabel(control, null)),
          const SizedBox(width: 8),
          Tooltip(
            message: 'Subir',
            child: IconButton(
              onPressed:
                  widget.disabled || index == 0 ? null : () => _move(index, -1),
              icon: const Icon(Icons.keyboard_arrow_up_rounded),
              color: colors.textPrimary,
              disabledColor: colors.textSecondary.withValues(alpha: 0.35),
              constraints: const BoxConstraints.tightFor(width: 36, height: 36),
              padding: EdgeInsets.zero,
            ),
          ),
          Tooltip(
            message: 'Descer',
            child: IconButton(
              onPressed: widget.disabled || index == _ordered.length - 1
                  ? null
                  : () => _move(index, 1),
              icon: const Icon(Icons.keyboard_arrow_down_rounded),
              color: colors.textPrimary,
              disabledColor: colors.textSecondary.withValues(alpha: 0.35),
              constraints: const BoxConstraints.tightFor(width: 36, height: 36),
              padding: EdgeInsets.zero,
            ),
          ),
        ],
      ),
    );
  }

  Widget _orderingLabel(MoodleAnswerControl control, Color? color) {
    final colors = context.appColors;
    if (control.htmlLabel.isNotEmpty) {
      return MoodleHtmlRenderer(
        html: control.htmlLabel,
        textStyle: widget.textStyle.copyWith(
          fontSize: 15,
          color: color ?? colors.textPrimary,
        ),
      );
    }
    return Text(
      control.label.isNotEmpty ? control.label : 'Item',
      overflow: TextOverflow.ellipsis,
      style: widget.textStyle.copyWith(
        fontSize: 15,
        color: color ?? colors.textPrimary,
      ),
    );
  }
}

/// An item being dragged in a ddwtos question; [fromInput] is the gap it
/// leaves, null when it comes from the box.
class _DdwtosDrag {
  const _DdwtosDrag(this.value, this.fromInput);

  final String value;
  final String? fromInput;
}

/// Label of position [index] in Moodle's ordering numbering styles.
String? orderingNumber(String style, int index) {
  const letters = 'abcdefghijklmnopqrstuvwxyz';
  String roman(int n) {
    const values = [1000, 900, 500, 400, 100, 90, 50, 40, 10, 9, 5, 4, 1];
    const symbols = [
      'm',
      'cm',
      'd',
      'cd',
      'c',
      'xc',
      'l',
      'xl',
      'x',
      'ix',
      'v',
      'iv',
      'i'
    ];
    final buffer = StringBuffer();
    for (var i = 0; i < values.length; i++) {
      while (n >= values[i]) {
        buffer.write(symbols[i]);
        n -= values[i];
      }
    }
    return buffer.toString();
  }

  final n = index + 1;
  return switch (style) {
    'abc' => '${letters[index % 26]}.',
    'ABCD' => '${letters[index % 26].toUpperCase()}.',
    '123' => '$n.',
    'iii' => '${roman(n)}.',
    'IIII' => '${roman(n).toUpperCase()}.',
    _ => null,
  };
}

/// Holds which item is selected in a tap-to-select, tap-to-drop question.
class _SelectionScope<T> extends StatefulWidget {
  const _SelectionScope({required this.builder});

  final Widget Function(
      BuildContext context, T? selected, ValueChanged<T?> select) builder;

  @override
  State<_SelectionScope<T>> createState() => _SelectionScopeState<T>();
}

class _SelectionScopeState<T> extends State<_SelectionScope<T>> {
  T? _selected;

  @override
  Widget build(BuildContext context) => widget.builder(
      context, _selected, (value) => setState(() => _selected = value));
}

/// Text box inside a sentence (cloze); keeps its text across rebuilds.
class _InlineTextField extends StatefulWidget {
  const _InlineTextField({
    super.key,
    required this.initialValue,
    required this.numeric,
    required this.enabled,
    required this.compact,
    required this.onChanged,
  });

  final String initialValue;
  final bool numeric;
  final bool enabled;
  final bool compact;
  final ValueChanged<String> onChanged;

  @override
  State<_InlineTextField> createState() => _InlineTextFieldState();
}

class _InlineTextFieldState extends State<_InlineTextField> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialValue);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.dark;
    return SizedBox(
      width: widget.compact ? 120 : 150,
      child: TextField(
        controller: _controller,
        enabled: widget.enabled,
        keyboardType: widget.numeric
            ? const TextInputType.numberWithOptions(decimal: true, signed: true)
            : null,
        style: TextStyle(color: colors.textPrimary, fontSize: 15),
        decoration: const InputDecoration(
          isDense: true,
          contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        ),
        onChanged: widget.onChanged,
      ),
    );
  }
}
