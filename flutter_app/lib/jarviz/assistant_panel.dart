import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart';

import 'controller.dart';
import 'orb.dart';

const _cyan = Color(0xFF66E5FF);
const _pink = Color(0xFFFF88D2);
const _muted = Color(0xFFB7C4DB);
const _surface = Color(0xFF151D30);

class AssistantPanel extends StatefulWidget {
  const AssistantPanel({
    super.key,
    required this.controller,
    required this.onClose,
    required this.onMemory,
  });

  final JarvizController controller;
  final VoidCallback onClose;
  final VoidCallback onMemory;

  @override
  State<AssistantPanel> createState() => _AssistantPanelState();
}

/// The platform recognizer keeps its initial callbacks for the app's lifetime.
/// Forward events only to the current tap and release the view on cancellation.
class _Microphone {
  static final _speech = SpeechToText();
  static void Function(String, bool)? _receive;
  static int _session = 0;
  static Timer? _timeout;

  static Future<void> start(void Function(String, bool) receive) async {
    final session = ++_session;
    _receive = receive;
    try {
      final ready = await _speech.initialize();
      if (session != _session) return;
      if (!ready) {
        _receive?.call('', true);
        return;
      }
      // A different Mukke module may already have initialized this singleton.
      _speech.errorListener = (_) {
        if (session == _session) _receive?.call('', true);
      };
      _speech.statusListener = (status) {
        if (session == _session && status == SpeechToText.doneStatus) {
          _receive?.call('', true);
        }
      };
      _timeout = Timer(const Duration(seconds: 25), () {
        if (session == _session) _receive?.call('', true);
      });
      await _speech.listen(
        localeId: 'de_DE',
        listenFor: const Duration(seconds: 20),
        pauseFor: const Duration(seconds: 3),
        listenOptions: SpeechListenOptions(cancelOnError: true),
        onResult: (result) {
          if (session == _session) {
            _receive?.call(result.recognizedWords, result.finalResult);
          }
        },
      );
    } catch (_) {
      if (session == _session) _receive?.call('', true);
    }
  }

  static Future<void> cancel() async {
    ++_session;
    _receive = null;
    _timeout?.cancel();
    _speech.statusListener = null;
    _speech.errorListener = null;
    if (!_speech.isAvailable) return;
    try {
      await _speech.cancel();
    } catch (_) {
      // The OS may already have released the recognizer.
    }
  }
}

enum _Action { memory, laptop, reconnect, clear }

class _AssistantPanelState extends State<AssistantPanel>
    with WidgetsBindingObserver {
  final _draft = TextEditingController();
  final _scroll = ScrollController();
  FlutterTts? _tts;
  bool _readAloud = false;
  bool _listening = false;
  int _audioGeneration = 0;

  JarvizController get _chat => widget.controller;
  bool get _astra => _chat.persona == 'Astra';
  Color get _accent => _astra ? _pink : _cyan;
  bool get _active =>
      mounted &&
      ModalRoute.of(context)?.isCurrent == true &&
      (WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed) ==
          AppLifecycleState.resumed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_chat.refresh());
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.of(context)?.isCurrent == false) _silence();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) return;
    if (state == AppLifecycleState.inactive) {
      // The microphone permission sheet can temporarily interrupt focus.
      unawaited(_stopReading());
      return;
    }
    setState(_silence);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _silence();
    _draft.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _stopReading() async {
    ++_audioGeneration;
    try {
      await _tts?.stop();
    } catch (_) {
      // Text input is independent of installed voice services.
    }
  }

  void _silence() {
    if (_listening) {
      _listening = false;
      unawaited(_Microphone.cancel());
    }
    unawaited(_stopReading());
  }

  void _notice(String message) {
    if (!_active) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _listen() async {
    if (_listening) {
      setState(_silence);
      _draft.clear();
      return;
    }
    if (!_active || _chat.busy) return;
    FocusScope.of(context).unfocus();
    setState(() => _listening = true);
    await _stopReading();
    if (!mounted || !_listening) return;
    if (!_active) {
      setState(() => _listening = false);
      return;
    }
    await _Microphone.start((words, done) {
      if (!mounted || !_listening) return;
      if (words.isNotEmpty) {
        _draft.value = TextEditingValue(
          text: words,
          selection: TextSelection.collapsed(offset: words.length),
        );
      }
      if (!done) return;
      setState(() => _listening = false);
      unawaited(_Microphone.cancel());
      if (words.trim().isEmpty) {
        _notice('Keine Sprache erkannt. Prüfe das Mikrofon oder tippe deinen Auftrag.');
      } else if (_active) {
        unawaited(_send(words));
      }
    });
  }

  Future<void> _send(String text) async {
    final input = text.trim();
    if (input.isEmpty || _chat.busy || _listening || !_active) return;
    if (input.length > 4000) {
      _notice('Bitte kürze deinen Auftrag auf 4.000 Zeichen.');
      return;
    }
    FocusScope.of(context).unfocus();
    if (input == _draft.text.trim()) _draft.clear();
    if (_scroll.hasClients) _scroll.jumpTo(0);
    unawaited(_stopReading());
    final generation = _audioGeneration;
    final previous = _chat.lines.lastOrNull;
    try {
      await _chat.send(context, input);
    } catch (_) {
      if (mounted && _draft.text.isEmpty) _draft.text = input;
      _notice('Der Auftrag ist fehlgeschlagen. Versuche es noch einmal.');
      return;
    }
    if (!_active || !_readAloud || generation != _audioGeneration) return;
    final answer = _chat.lines.lastOrNull;
    if (answer == null || answer.fromUser || identical(answer, previous)) return;
    try {
      final voice = _tts ??= FlutterTts();
      await voice.setLanguage('de-DE');
      await voice.setPitch(_astra ? 1.12 : 0.94);
      if (_active && _readAloud && generation == _audioGeneration) {
        await voice.speak(answer.text);
      }
    } catch (_) {
      if (mounted) setState(() => _readAloud = false);
      _notice('Die Sprachausgabe ist gerade nicht verfügbar.');
    }
  }

  void _menu(_Action action) {
    switch (action) {
      case _Action.memory:
        widget.onMemory();
      case _Action.laptop:
        unawaited(_send('Laptop verbinden'));
      case _Action.reconnect:
        unawaited(_chat.refresh());
      case _Action.clear:
        _silence();
        _draft.clear();
        _chat.clearChat();
    }
  }

  @override
  Widget build(BuildContext context) => Theme(
        data: ThemeData.dark(useMaterial3: true),
        child: Scaffold(
          backgroundColor: const Color(0xFF080D19),
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: ListenableBuilder(
                  listenable: _chat,
                  builder: (context, _) => LayoutBuilder(
                    builder: (context, bounds) => Column(
                      children: [
                        _header(),
                        Expanded(
                          child: _chat.lines.isEmpty && !_chat.busy
                              ? _welcome(bounds.maxHeight)
                              : _transcript(),
                        ),
                        _composer(bounds.maxHeight < 360),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  Widget _header() => Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
        child: Row(
          children: [
            IconButton(
              tooltip: 'Minimieren',
              icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30),
              onPressed: widget.onClose,
            ),
            if (_chat.lines.isNotEmpty)
              JarvizOrb(size: 42, astra: _astra, active: _listening || _chat.busy),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _chat.persona.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 2,
                    ),
                  ),
                  Text(
                    _listening ? 'Ich höre zu' : _chat.status,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: _accent, fontSize: 14),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: _readAloud ? 'Vorlesen ausschalten' : 'Antworten vorlesen',
              icon: Icon(_readAloud ? Icons.volume_up_outlined : Icons.volume_off_outlined),
              color: _readAloud ? _accent : _muted,
              onPressed: () {
                setState(() => _readAloud = !_readAloud);
                if (!_readAloud) unawaited(_stopReading());
              },
            ),
            PopupMenuButton<_Action>(
              tooltip: 'Gedächtnis und weitere Optionen',
              enabled: !_listening,
              onSelected: _menu,
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: _Action.memory,
                  enabled: !_chat.busy,
                  child: const Text('Gedächtnis verwalten'),
                ),
                PopupMenuItem(
                  value: _Action.laptop,
                  enabled: !_chat.busy,
                  child: const Text('Laptop verbinden'),
                ),
                PopupMenuItem(
                  value: _Action.reconnect,
                  enabled: !_chat.busy,
                  child: const Text('Verbindung prüfen'),
                ),
                PopupMenuItem(
                  value: _Action.clear,
                  enabled: !_chat.busy && _chat.lines.isNotEmpty,
                  child: const Text('Chat leeren'),
                ),
              ],
            ),
          ],
        ),
      );

  Widget _welcome(double height) {
    final size = (height * 0.32).clamp(82.0, 248.0).toDouble();
    return LayoutBuilder(
      builder: (context, area) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: area.maxHeight),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                JarvizOrb(size: size, astra: _astra, active: _listening),
                Text(
                  _listening ? 'Ich höre zu …' : 'Was möchtest du tun?',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 25,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.5,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Schreib mir oder tippe aufs Mikrofon. '
                  'Gesprochene Aufträge werden direkt ausgeführt. Die Spracherkennung kann Internet nutzen.',
                  style: TextStyle(fontSize: 16, color: _muted),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    _example(Icons.graphic_eq_rounded, 'Öffne Musik'),
                    _example(Icons.laptop_outlined, 'Laptop verbinden'),
                    _example(Icons.grid_view_rounded, 'Zeig mir alle Bereiche'),
                    _example(
                      Icons.auto_awesome_outlined,
                      _astra ? 'Wechsle zu Jarviz' : 'Wechsle zu Astra',
                    ),
                    _example(Icons.bookmark_border, 'Merke dir, ich lerne Spanisch'),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _example(IconData icon, String command) => ActionChip(
        backgroundColor: _surface,
        side: const BorderSide(color: Color(0xFF283755)),
        avatar: Icon(icon, size: 18, color: _accent),
        label: Text(command),
        onPressed: _listening ? null : () => _send(command),
      );

  Widget _transcript() {
    final lines = _chat.lines;
    final pending = _chat.busy && (lines.isEmpty || lines.last.fromUser);
    return ListView.builder(
      controller: _scroll,
      reverse: true,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      itemCount: lines.length + (pending ? 1 : 0),
      itemBuilder: (context, index) {
        if (pending && index == 0) {
          return Padding(
            padding: const EdgeInsets.all(14),
            child: Align(
              alignment: Alignment.centerLeft,
              child: SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: _accent,
                  semanticsLabel: 'Antwort wird erstellt',
                ),
              ),
            ),
          );
        }
        final line = lines[lines.length - 1 - index + (pending ? 1 : 0)];
        final mine = line.fromUser;
        const round = Radius.circular(20);
        const corner = Radius.circular(5);
        return Padding(
          padding: EdgeInsets.only(
            bottom: 12,
            left: mine ? 40 : 0,
            right: mine ? 0 : 28,
          ),
          child: Align(
            alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: mine ? _accent.withAlpha(42) : _surface,
                borderRadius: BorderRadius.only(
                  topLeft: round,
                  topRight: round,
                  bottomRight: mine ? corner : round,
                  bottomLeft: mine ? round : corner,
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Semantics(
                  liveRegion: !mine && index == 0,
                  label: mine ? 'Du' : 'Antwort',
                  child: SelectableText(
                    line.text,
                    style: const TextStyle(fontSize: 16, height: 1.45),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _composer(bool compact) => Container(
        margin: const EdgeInsets.fromLTRB(12, 6, 12, 12),
        padding: const EdgeInsets.fromLTRB(16, 5, 6, 5),
        decoration: BoxDecoration(
          color: _surface,
          border: Border.all(color: _listening ? _accent : const Color(0xFF33435E)),
          borderRadius: BorderRadius.circular(26),
        ),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: _draft,
                readOnly: _listening,
                textInputAction: TextInputAction.send,
                onSubmitted: _send,
                minLines: 1,
                maxLines: compact ? 1 : 3,
                style: const TextStyle(fontSize: 16),
                cursorColor: _accent,
                decoration: InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  hintText: _listening ? 'Ich höre zu …' : 'Frag ${_chat.persona} …',
                  hintStyle: const TextStyle(color: _muted),
                ),
              ),
            ),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _draft,
              builder: (context, value, _) {
                final hasText = value.text.trim().isNotEmpty && !_listening;
                return IconButton.filled(
                  style: IconButton.styleFrom(
                    backgroundColor: _listening ? _pink : _accent,
                    foregroundColor: const Color(0xFF081322),
                    minimumSize: const Size.square(48),
                  ),
                  tooltip: _listening
                      ? 'Aufnahme abbrechen'
                      : hasText
                          ? 'Auftrag senden'
                          : 'Sprachbefehl aufnehmen und senden',
                  onPressed: _chat.busy
                      ? null
                      : hasText
                          ? () => _send(value.text)
                          : _listen,
                  icon: Icon(_listening
                      ? Icons.close_rounded
                      : hasText
                          ? Icons.send_rounded
                          : Icons.mic_rounded),
                );
              },
            ),
          ],
        ),
      );
}
