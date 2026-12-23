/// The centred sign-in screens (owner 2026-12-22): one big picture, one step
/// at a time, and number buttons for the PIN instead of a text field.
library;

import 'package:flutter/services.dart';

import 'desk.dart' show DeskCard;
import 'tr.dart';
import 'profile_pages.dart' show StaffPhoto;
import 'style.dart';

/// The person's own photo, or the Nohut logo on cream (the logo is dark green
/// and disappears on the dark background).
class SignInPicture extends StatelessWidget {
  const SignInPicture({super.key, this.photo, this.name = '', this.size = 112, this.letter = false});
  /// Without a photo: the first letter instead of the logo.
  final bool letter;
  final String? photo;
  final String name;
  final double size;
  @override
  Widget build(BuildContext context) => Center(child: Container(
    width: size, height: size,
    padding: const EdgeInsets.all(4),
    decoration: BoxDecoration(shape: BoxShape.circle, color: NohutStyle.cream,
        border: Border.all(color: NohutStyle.gold, width: 2.5),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .18), blurRadius: 24, offset: const Offset(0, 8))]),
    child: letter || (photo ?? '').isNotEmpty
        ? StaffPhoto(url: photo, name: name, radius: size / 2 - 6)
        : ClipOval(child: Image.asset('assets/nohut-logo.webp', fit: BoxFit.cover,
            errorBuilder: (_, _, _) => const Icon(Icons.restaurant, color: NohutStyle.gold, size: 48)))));
}

/// Everything in the middle of the screen; scrolls only when it must.
class SignInFrame extends StatelessWidget {
  const SignInFrame({super.key, required this.children, this.onBack});
  final List<Widget> children;
  final VoidCallback? onBack;
  @override
  Widget build(BuildContext context) => DeskCard(child: Scaffold(body: SafeArea(child: Stack(children: [
    LayoutBuilder(builder: (context, box) => SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: box.maxHeight > 40 ? box.maxHeight - 40 : 0),
        child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 400),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: children)))))),
    if (onBack != null) PositionedDirectional(start: 8, top: 8, child: IconButton(key: const ValueKey('sign-in-back'),
        tooltip: 'Geri', onPressed: onBack, icon: const Icon(Icons.arrow_back))),
  ]))));
}

class PinPad extends StatefulWidget {
  const PinPad({super.key, required this.controller, required this.onDone, this.busy = false, this.onFace, this.visible = false});
  final TextEditingController controller;
  /// Called by itself after the fifth digit.
  final VoidCallback onDone;
  final bool busy;
  /// Face / fingerprint button; null: not switched on.
  final VoidCallback? onFace;
  /// Shows the digits (choosing a new PIN).
  final bool visible;
  @override
  State<PinPad> createState() => _PinPadState();
}

class _PinPadState extends State<PinPad> {
  static const length = 5;
  final _focus = FocusNode();
  TextEditingController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    c.addListener(_changed);
  }

  @override
  void didUpdateWidget(PinPad old) {
    super.didUpdateWidget(old);
    if (old.controller != c) {
      old.controller.removeListener(_changed);
      c.addListener(_changed);
    }
  }

  @override
  void dispose() {
    c.removeListener(_changed);
    _focus.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _digit(String d) {
    if (widget.busy || c.text.length >= length) return;
    HapticFeedback.selectionClick();
    c.text += d;
    if (c.text.length == length) widget.onDone();
  }

  void _delete() {
    if (!widget.busy && c.text.isNotEmpty) c.text = c.text.substring(0, c.text.length - 1);
  }

  /// A computer's own keyboard works too.
  KeyEventResult _key(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    if (e.logicalKey == LogicalKeyboardKey.backspace) {
      _delete();
      return KeyEventResult.handled;
    }
    final ch = e.character ?? '';
    if (!RegExp(r'^[0-9]$').hasMatch(ch)) return KeyEventResult.ignored;
    _digit(ch);
    return KeyEventResult.handled;
  }

  Widget _button(String key, {String? text, IconData? icon, String? label, VoidCallback? onTap}) {
    final nc = context.nohut;
    return SizedBox(width: 74, height: 74, child: onTap == null ? null : Material(
      color: text == null ? Colors.transparent : nc.heading.withValues(alpha: .09),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(key: ValueKey(key), onTap: widget.busy ? null : onTap,
        child: Center(child: text != null
            ? Text(text, style: TextStyle(fontSize: 29, fontWeight: FontWeight.w600, color: nc.heading))
            : Icon(icon, size: 30, color: nc.heading, semanticLabel: label)))));
  }

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut, n = c.text.length;
    Widget line(List<Widget> buttons) => Padding(padding: const EdgeInsets.only(top: 12),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: buttons));
    Widget digit(String d) => _button('pin-$d', text: d, onTap: () => _digit(d));
    return Focus(focusNode: _focus, autofocus: true, onKeyEvent: _key, child: Center(child: SizedBox(width: 300, child: Directionality(textDirection: TextDirection.ltr, child: Column(
      mainAxisSize: MainAxisSize.min, children: [
        Semantics(label: tr('PIN: $n / $length hane'), child: SizedBox(height: 30, child: Row(
          key: const ValueKey('pin-dots'), mainAxisAlignment: MainAxisAlignment.center, children: [
            for (var i = 0; i < length; i++)
              if (widget.visible && i < n)
                SizedBox(width: 32, child: Text(c.text[i], textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: nc.heading)))
              else
                AnimatedContainer(duration: const Duration(milliseconds: 120), width: 16, height: 16,
                  margin: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(shape: BoxShape.circle, color: i < n ? NohutStyle.gold : Colors.transparent,
                      border: Border.all(color: i < n ? NohutStyle.gold : nc.muted, width: 2))),
          ]))),
        SizedBox(height: 14, child: widget.busy ? const Center(child: LinearProgressIndicator()) : null),
        line([digit('1'), digit('2'), digit('3')]),
        line([digit('4'), digit('5'), digit('6')]),
        line([digit('7'), digit('8'), digit('9')]),
        line([
          _button('unlock-face', icon: Icons.fingerprint, label: 'Yüz veya parmak izi', onTap: widget.onFace),
          digit('0'),
          _button('pin-delete', icon: Icons.backspace_outlined, label: 'Sil', onTap: n == 0 ? null : _delete),
        ]),
      ])))));
  }
}

/// One PIN question. [check] sees every PIN chosen so far; it throws a
/// FormatException to ask the same step again.
class PinStep {
  const PinStep(this.label, {this.check});
  final String label;
  final Future<void> Function(List<String> chosen)? check;
}

/// PINs are chosen on the number buttons, one step after the other. Returns
/// what [save] returned, or null when closed.
Future<String?> choosePin(BuildContext context, String title, List<PinStep> steps,
        Future<String> Function(List<String> chosen) save) =>
    showModalBottomSheet<String>(context: context, isScrollControlled: true, showDragHandle: true,
        builder: (_) => _ChoosePin(title: title, steps: steps, save: save));

class _ChoosePin extends StatefulWidget {
  const _ChoosePin({required this.title, required this.steps, required this.save});
  final String title;
  final List<PinStep> steps;
  final Future<String> Function(List<String>) save;
  @override
  State<_ChoosePin> createState() => _ChoosePinState();
}

class _ChoosePinState extends State<_ChoosePin> {
  final _pin = TextEditingController();
  final _chosen = <String>[];
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  Future<void> _next() async {
    _chosen.add(_pin.text);
    setState(() { _busy = true; _error = null; });
    try {
      await widget.steps[_chosen.length - 1].check?.call(_chosen);
      if (_chosen.length == widget.steps.length) {
        final done = await widget.save(_chosen);
        if (mounted) Navigator.pop(context, done);
        return;
      }
    } on FormatException catch (e) {
      HapticFeedback.heavyImpact();
      _error = e.message;
      _chosen.removeLast();
    } catch (_) {
      _error = 'Sunucuya ulaşılamadı. Tekrar deneyin.';
      _chosen.removeLast();
    }
    if (!mounted) return;
    _pin.clear();
    setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final step = widget.steps[_chosen.length.clamp(0, widget.steps.length - 1)];
    return SafeArea(child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 24), child: Column(
      mainAxisSize: MainAxisSize.min, children: [
        Text(widget.title, textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 6),
        Text(step.label, key: const ValueKey('pin-step'), textAlign: TextAlign.center,
            style: TextStyle(color: context.nohut.muted, fontSize: 16)),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, key: const ValueKey('pin-error'),
            textAlign: TextAlign.center, style: TextStyle(color: context.nohut.danger, fontWeight: FontWeight.w700))),
        const SizedBox(height: 18),
        PinPad(controller: _pin, busy: _busy, onDone: _next),
      ])));
  }
}
