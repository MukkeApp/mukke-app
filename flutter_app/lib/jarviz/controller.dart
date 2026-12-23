import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/jarviz_service.dart';
import 'commands.dart';
import 'memory.dart';
import 'translate.dart';

class JarvizLine {
  const JarvizLine(this.text, {this.fromUser = false});
  final String text;
  final bool fromUser;
}

class JarvizController extends ChangeNotifier {
  JarvizController(this.api, this.memory, this.isCurrent);
  final JarvizService api;
  final LocalMemory memory;
  final bool Function() isCurrent;
  final List<JarvizLine> _lines = [];
  final List<Map<String, String>> _history = [];
  List<String> _listed = const [];
  String? _last, _token;
  bool _disposed = false;
  bool? _hasModel;
  bool _consent = false;
  bool busy = false;
  String persona = 'Jarviz';
  List<JarvizLine> get lines => List.unmodifiable(_lines);
  String get status => _token != null ? 'Mit Laptop'
      : _hasModel == true ? (_consent ? 'Online-KI an' : 'KI eingerichtet') : 'Lokal';

  bool get _valid => !_disposed && isCurrent();
  bool _here(BuildContext context) => _valid && context.mounted &&
      ModalRoute.of(context)?.isCurrent == true;

  Future<void> refresh() async {
    final available = await api.modelAvailable();
    if (!_valid) return;
    _hasModel = available;
    if (available != true) _forgetConsent();
    notifyListeners();
  }

  void _forgetConsent() {
    _history.clear();
    _consent = false;
  }

  void clearChat() {
    if (busy || !_valid) return;
    _forgetConsent();
    _lines.clear();
    _listed = const [];
    _last = null;
    notifyListeners();
  }

  void manageMemory(BuildContext context) {
    if (!context.mounted || !_here(context)) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => MemoryPage(memory: memory, isCurrent: isCurrent),
    ));
  }

  @override
  void dispose() {
    _disposed = true;
    final token = _token;
    if (token != null) unawaited(_endSession(token));
    _lines.clear();
    _forgetConsent();
    _token = null;
    super.dispose();
  }

  Future<void> _endSession(String token) async {
    try {
      await api.laptop(token, 'home', persona);
    } catch (_) {
      // Unreachable displays also expire on the server.
    }
  }

  Future<void> send(BuildContext context, String input) async {
    final text = input.trim();
    if (!context.mounted || !_here(context) || busy || text.isEmpty || text.length > 4000) return;
    final plans = interpret(text, listed: _listed, last: _last,
        paired: _token != null, persona: persona);
    _listed = const [];
    busy = true;
    final privateInput = plans.first.kind == JarvizIntent.remember ||
        plans.first.kind == JarvizIntent.private;
    _lines.add(JarvizLine(privateInput ? 'Private Eingabe' : text, fromUser: true));
    notifyListeners();
    final answers = <String>[];
    try {
      for (final plan in plans) {
        if (!context.mounted || !_here(context)) break;
        final answer = await _act(context, plan, text);
        if (answer.isNotEmpty) answers.add(answer);
      }
    } catch (_) {
      answers.add('Das hat nicht geklappt. Mit „Hilfe“ siehst du die verfügbaren Befehle.');
    } finally {
      if (_valid) {
        _lines.add(JarvizLine(answers.isEmpty ? 'Vorgang beendet.' : answers.join('\n')));
        if (_lines.length > 80) _lines.removeRange(0, _lines.length - 80);
        busy = false;
        notifyListeners();
      }
    }
  }

  Future<String> _act(BuildContext context, Plan plan, String text) async {
    switch (plan.kind) {
      case JarvizIntent.private:
      case JarvizIntent.answer:
        return plan.value;
      case JarvizIntent.help:
        return 'Sag „Zeig mir alle Bereiche“ und dann „Öffne den zweiten“. '
            'Du kannst auch „Wechsle zu Astra und öffne Musik im Fokusmodus“, '
            '„Zeig mir Business-Outfits“, „Sport für Ausdauer“ oder „Ich will Spanisch lernen“ sagen.\n\n'
            '„Übersetze auf Englisch: Guten Morgen“ nutzt Sprachpakete. '
            '„Merke dir, mein Trainingsziel ist Ausdauer“ speichert erst nach deiner Bestätigung. '
            'Sag danach „Öffne mein Training“. '
            '„Laptop verbinden“ startet die Kopplung. „Nur lokal“ beendet die Online-KI.';
      case JarvizIntent.status:
        await refresh();
        return switch (_hasModel) {
          null => 'Lokale Befehle funktionieren. Der JARVIZ-Server ist nicht erreichbar.',
          false => 'Der Server ist erreichbar. Ein KI-Schlüssel ist noch nicht eingerichtet.',
          true => _consent ? 'Online-KI für freie Fragen aktiviert. Mit „Nur lokal“ wieder ausschalten.'
              : 'Der Server ist eingerichtet. Vor der ersten freien Frage bitte ich um Erlaubnis.',
        };
      case JarvizIntent.local:
        _forgetConsent();
        return 'Online-KI aus. Der bisherige Online-Kontext wurde geleert. Nutze zum Offline-Arbeiten die Tastatur.';
      case JarvizIntent.list:
        _listed = destinations.keys.toList();
        final entries = [
          for (var i = 0; i < _listed.length; i++) '${i + 1}. ${destinations[_listed[i]]}',
        ];
        return 'Sag zum Beispiel „Öffne den zweiten“.\n${entries.join('\n')}';
      case JarvizIntent.persona:
        persona = plan.value;
        final greeting = persona == 'Astra' ? 'Hier ist Astra. Was hast du vor?' : 'Jarviz ist wieder da.';
        if (_token != null) return '$greeting ${await _laptop(context, 'show')}';
        return greeting;
      case JarvizIntent.remember:
        if (plan.value.isEmpty || plan.value.length > 300) {
          return 'Sag „Merke dir“ und danach einen Satz mit bis zu 300 Zeichen.';
        }
        final yes = await confirmAction(context, 'Soll ich mir das merken?',
            '${plan.value}\n\nNur für dein Konto auf diesem Gerät.', yes: 'Speichern');
        if (!yes || !context.mounted || !_here(context)) return 'Ich habe nichts gespeichert.';
        try {
          await memory.add(plan.value, confirmed: true);
          return 'Auf diesem Gerät gemerkt. Du findest den Eintrag im Gedächtnis.';
        } catch (_) {
          return 'Speichern fehlgeschlagen. Prüfe den sicheren Speicher und die Grenze von 50 Einträgen.';
        }
      case JarvizIntent.preference:
        final selected = savedOption(plan.value, await memory.read());
        if (!context.mounted || !_here(context)) return 'Abgebrochen.';
        if (selected == null) {
          return 'Dafür fehlt noch eine passende Erinnerung. Sag zum Beispiel '
              '„Merke dir, ${plan.option}“.';
        }
        return _open(context, Plan(JarvizIntent.navigate, plan.value, selected));
      case JarvizIntent.recall:
      case JarvizIntent.memories:
        // Never echo private memories into TTS, the transcript or model context.
        manageMemory(context);
        return 'Du kannst deine gespeicherten Einträge im Gedächtnis ansehen, teilen und löschen.';
      case JarvizIntent.translate:
        for (final entry in languages.entries) {
          if (plan.option == entry.key.toLowerCase()) {
            return translateGerman(context, plan.value, entry.value);
          }
        }
        return 'Diese Zielsprache ist noch nicht eingerichtet. Möglich sind ${languages.keys.join(', ')}.';
      case JarvizIntent.navigate:
        return _open(context, plan);
      case JarvizIntent.laptop:
        return _laptop(context, plan.value);
      case JarvizIntent.external:
        if (_token != null) return _laptop(context, plan.value);
        final whatsApp = plan.value == 'whatsapp';
        final name = whatsApp ? 'WhatsApp' : 'Google Meet';
        if (!await confirmAction(context, '$name öffnen?',
            'Du verlässt Mukke. Ich sende keine Nachricht und trete keinem Gespräch bei.', yes: 'Öffnen')
            || !context.mounted || !_here(context)) {
          return 'Abgebrochen.';
        }
        try {
          final ok = await launchUrl(Uri.parse(whatsApp ? 'whatsapp://send' : 'https://meet.google.com/'),
              mode: LaunchMode.externalApplication);
          if (ok) return 'Öffnen von $name angefordert.';
        } catch (_) {
          // No silent launch of another app or web fallback.
        }
        return '$name konnte auf diesem Gerät nicht geöffnet werden.';
      case JarvizIntent.home:
        Navigator.of(context).popUntil((route) => route.isFirst);
        return 'Zurück zum Start.';
      case JarvizIntent.back:
      case JarvizIntent.minimize:
        Navigator.of(context).pop();
        return 'Du kannst hier weitermachen.';
      case JarvizIntent.unknown:
        return _ask(context, text);
    }
  }

  String _open(BuildContext context, Plan plan) {
    final name = destinations[plan.value];
    if (name == null || !context.mounted || !_here(context)) return 'Dieser Bereich ist nicht verfügbar.';
    _last = plan.value;
    Navigator.of(context).pushReplacementNamed(plan.value, arguments: plan.option);
    return 'Ich öffne $name.';
  }

  Future<String> _ask(BuildContext context, String text) async {
    await refresh();
    if (!context.mounted || !_here(context)) return 'Frage abgebrochen.';
    if (_hasModel != true) {
      return 'Für freie Fragen fehlt ${_hasModel == null ? 'die Verbindung zum Server' : 'der KI-Schlüssel am Server'}. '
          'Sag „Hilfe“ oder „Öffne Musik“.';
    }
    if (!_consent) {
      final consent = await confirmAction(context, 'Online-KI für diesen Chat nutzen?',
          'Ab jetzt gehen freie Fragen und bis zu acht vorherige Online-Beiträge über '
          'deinen lokalen Server an OpenAI. Gespeicherte Erinnerungen werden nicht mitgeschickt. '
          'Das kann API-Kosten verursachen. „Nur lokal“ oder „Chat leeren“ beendet die Freigabe.',
          yes: 'Zulassen');
      if (!context.mounted || !_here(context) || !consent) return 'Deine Frage wurde nicht gesendet.';
      _consent = true;
    }
    try {
      final reply = await api.ask(text, language: Localizations.localeOf(context).languageCode,
          persona: persona, history: List.of(_history), allowModel: _consent);
      if (!context.mounted || !_here(context)) return 'Die Antwort wurde nach dem Schließen verworfen.';
      if (reply.usedModel) {
        _history.addAll([
          {'role': 'user', 'content': text},
          {'role': 'assistant', 'content': reply.text},
        ]);
        if (_history.length > 8) _history.removeRange(0, _history.length - 8);
      }
      final route = reply.route;
      if (route == null) return reply.text;
      final ok = await confirmAction(context, '${destinations[route]} öffnen?',
          'Die KI schlägt vor, diesen Bereich in Mukke zu öffnen.', yes: 'Öffnen');
      if (!ok || !context.mounted || !_here(context)) return 'Ich habe keinen Bereich geöffnet.';
      return _open(context, Plan(JarvizIntent.navigate, route));
    } catch (_) {
      _hasModel = null;
      _forgetConsent();
      return 'Die Online-KI antwortet gerade nicht. Lokale Befehle funktionieren weiter.';
    }
  }

  Future<String> _laptop(BuildContext context, String command) async {
    try {
      if (_token == null) {
        if (command != 'show') return 'Verbinde zuerst deinen Laptop.';
        if (await api.modelAvailable() == null) {
          return 'Starte den lokalen JARVIZ-Server am Laptop und verbinde dein Android-Gerät per USB wie in der Anleitung.';
        }
        if (!context.mounted || !_here(context)) return 'Verbindung abgebrochen.';
        final code = await _pairingDialog(context);
        if (!context.mounted || !_here(context) || code == null) return 'Verbindung abgebrochen.';
        final token = await api.pair(code);
        if (!context.mounted || !_here(context)) {
          await _endSession(token);
          return 'Verbindung abgebrochen.';
        }
        _token = token;
      }
      await api.laptop(_token!, command, persona);
      if (command == 'home') {
        _token = null;
        return 'Die Laptop-Verbindung wurde getrennt.';
      }
      return switch (command) {
        'small' => 'Kleine Ansicht angefordert.',
        'large' => 'Große Ansicht angefordert.',
        'meet' => 'Öffne Google Meet über den Link am Laptop.',
        'whatsapp' => 'Öffne WhatsApp Web über den Link am Laptop.',
        _ => 'Die Anzeige für $persona ist mit deinem Laptop verbunden.',
      };
    } catch (_) {
      _token = null;
      return 'Laptop nicht erreichbar oder Code abgelaufen. Fordere am Laptop einen neuen Code an.';
    }
  }
}

Future<String?> _pairingDialog(BuildContext context) {
  String code = '';
  return showDialog<String>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (d, update) => AlertDialog(
        title: const Text('Laptop verbinden'),
        scrollable: true,
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Öffne am gekoppelten Rechner http://127.0.0.1:5000/laptop. '
              'Fordere dort den Einmalcode an. Nur diese Anzeige wird gesteuert.'),
          const SizedBox(height: 16),
          TextField(
            autofocus: true, obscureText: true, keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(8)],
            onChanged: (value) => update(() => code = value),
            decoration: const InputDecoration(labelText: 'Achtstelliger Code'),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Abbrechen')),
          FilledButton(onPressed: code.length == 8 ? () => Navigator.pop(dialog, code) : null,
              child: const Text('Verbinden')),
        ],
      ),
    ),
  );
}
