import 'package:flutter/material.dart';

/// Explicit commit supports multiline editing without rebuilding on each key.
class EditorTextField extends StatefulWidget {
  final String value, label;
  final bool enabled;
  final ValueChanged<String> onApply;
  const EditorTextField({
    super.key,
    required this.value,
    required this.label,
    required this.onApply,
    this.enabled = true,
  });
  @override
  State<EditorTextField> createState() => _EditorTextFieldState();
}

class _EditorTextFieldState extends State<EditorTextField> {
  late final _controller = TextEditingController(text: widget.value);
  bool _dirty = false;
  @override
  void didUpdateWidget(EditorTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) {
      _controller.text = widget.value;
      _dirty = false;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          TextField(
            controller: _controller,
            enabled: widget.enabled,
            minLines: 2,
            maxLines: 8,
            keyboardType: TextInputType.multiline,
            decoration: InputDecoration(labelText: widget.label),
            onChanged: (text) => setState(() => _dirty = text != widget.value),
          ),
          TextButton(
            onPressed: widget.enabled && _dirty
                ? () {
                    widget.onApply(_controller.text);
                  }
                : null,
            child: const Text('Aplicar texto'),
          ),
        ],
      );
}
