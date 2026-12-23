import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mukke_app/jarviz/assistant_panel.dart';
import 'package:mukke_app/jarviz/commands.dart';
import 'package:mukke_app/jarviz/controller.dart';
import 'package:mukke_app/jarviz/memory.dart';
import 'package:mukke_app/services/jarviz_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('All 15 ordinary destinations work without a model', () {
    expect(destinations.length, 15);
    for (final entry in destinations.entries) {
      final result = interpret('Öffne ${entry.value}').single;
      expect(result.kind, JarvizIntent.navigate, reason: entry.key);
      expect(result.value, entry.key);
    }
    expect(interpret('Öffne Musik nicht').single.kind, isNot(JarvizIntent.navigate));
    expect(interpret('Öffne das Boss Panel').single.kind, JarvizIntent.answer);
    expect(destinations, isNot(contains('/boss')));
  });

  test('An ordinal belongs only to the last list in Mukke', () {
    expect(interpret('Zeig mir alle Bereiche').single.kind, JarvizIntent.list);
    expect(interpret('Öffne den obersten').single.kind, JarvizIntent.answer);
    expect(interpret('Öffne den obersten', listed: ['/profile', '/sport']).single.value, '/profile');
    expect(interpret('Öffne den zweiten', listed: ['/profile', '/sport']).single.value, '/sport');
    expect(interpret('Öffne den dritten', listed: ['/profile', '/sport']).single.kind, JarvizIntent.answer);
  });

  test('Persona, hand-off and reversible display commands', () {
    final chain = interpret('Wechsle zu Astra und öffne Musik im Fokusmodus');
    expect(chain.map((step) => step.value), ['Astra', '/music']);
    expect(chain.last.option, 'focus');
    expect(interpret('Geh mal wieder zurück', persona: 'Astra').single.value, 'Jarviz');
    expect(interpret('Geh mal bitte auf meinen Laptop hier').single.value, 'show');
    expect(interpret('Kannst du dich mal kleiner machen?', paired: true).single.value, 'small');
    expect(interpret('Geh mal wieder zurück in dein Zuhause', paired: true).single.value, 'home');
    expect(interpret('Kannst du mal WhatsApp öffnen bitte?').single.value, 'whatsapp');
    expect(interpret('Kannst du mal in ein Google Meet gehen?').single.value, 'meet');
    expect(interpret('Öffne meinen WhatsApp Chat').single.kind, JarvizIntent.answer);
    expect(interpret('Räum mal meinen Laptop auf').single.kind, JarvizIntent.answer);
  });

  test('Parameters select an actual module setting', () {
    expect(interpret('Zeig mir Business-Outfits').single.option, 'business');
    expect(interpret('Sport für Ausdauer').single.option, 'Ausdauer');
    expect(interpret('Ich will Spanisch lernen').single.option, 'es');
    final task = interpret('Übersetze auf Englisch: Wie spät ist es?').single;
    expect(task.kind, JarvizIntent.translate);
    expect(task.value, 'Wie spät ist es?');
  });

  test('Private inputs are handled before free model chat', () {
    final plan = interpret('Merke dir: Ich mag Techno und Jazz').single;
    expect(plan.kind, JarvizIntent.remember);
    expect(plan.value, 'Ich mag Techno und Jazz');
    expect(interpret('Kannst du dir bitte merken, dass ich Jazz mag?').single.kind,
        JarvizIntent.remember);
    for (final value in ['1234 5678', '00012233', 'Code 12-34-56-78', 'Mein Passwort ist privat']) {
      expect(interpret(value).single.kind, JarvizIntent.private);
    }
  });

  test('Explicit preferences only select known options of the requested module', () {
    final request = interpret('Öffne mein Training').single;
    expect(request.kind, JarvizIntent.preference);
    expect(interpret('Öffne meinen Musikmodus').single.value, '/music');
    expect(interpret('Öffne meinen Sprachkurs').single.value, '/language');
    final notes = [
      'Mein Trainingsziel ist Fitness',
      'Ich lerne Spanisch.',
      'Mein Musikmodus ist Fokus',
      interpret('Merke dir, mein Trainingsziel ist Ausdauer.').single.value,
      'Mein Trainingsziel ist Kraft und öffne WhatsApp',
      'Öffne das Boss Panel',
    ];
    expect(savedOption(request.value, notes), 'Ausdauer');
    expect(savedOption('/music', notes), 'focus');
    expect(savedOption('/language', notes), 'es');
    expect(savedOption('/boss', notes), isNull);
    expect(savedOption(request.value, []), isNull);
    expect(interpret('Öffne mein Training nicht').single.kind, isNot(JarvizIntent.preference));
  });

  testWidgets('A confirmed local goal is applied without network or chat disclosure', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final api = JarvizService(client: MockClient((req) async => fail('Unexpected HTTP call')));
    final memory = LocalMemory('demo');
    final chat = JarvizController(api, memory, () => true);
    await tester.pumpWidget(MaterialApp(
      routes: {
        '/sport': (context) => Scaffold(
          body: Text(ModalRoute.of(context)!.settings.arguments as String),
        ),
      },
      home: const Scaffold(body: Text('Test')),
    ));
    final context = tester.element(find.text('Test'));
    final pending = chat.send(context, 'Merke dir, mein Trainingsziel ist Ausdauer');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    await pending;
    expect(await memory.read(), ['mein Trainingsziel ist Ausdauer']);
    chat.clearChat();
    await chat.send(context, 'Öffne mein Training');
    await tester.pumpAndSettle();
    expect(find.text('Ausdauer'), findsOneWidget);
    expect(chat.lines.any((line) => line.text.contains('Ausdauer')), isFalse);
    chat.dispose();
    api.dispose();
  });

  test('v1 and legacy answers, no untrusted action targets', () {
    expect(JarvizReply.read({'response': 'älter'}).text, 'älter');
    expect(JarvizReply.read({'data': {'response': 'neuer'}}).text, 'neuer');
    expect(() => JarvizReply.read({'response': '  '}), throwsA(isA<JarvizException>()));
    for (final route in ['/boss', 'https://example.org', '/login', '/payout']) {
      expect(() => JarvizReply.read({'data': {'response': 'ok', 'actions': [
        {'type': 'open_route', 'payload': {'route': route}},
      ]}}), throwsA(isA<JarvizException>()));
    }
  });

  test('Opt-in, per-account secure storage, deletion and no duplicates', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final a = LocalMemory('alice');
    final b = LocalMemory('bob');
    await a.add('Techno', confirmed: false);
    expect(await a.read(), isEmpty);
    await a.add('Techno', confirmed: true);
    await a.add('Techno', confirmed: true);
    expect(await LocalMemory('alice').read(), ['Techno']);
    expect(await b.read(), isEmpty);
    await a.add('Jazz', confirmed: true);
    await a.add('Techno', confirmed: true);
    expect(await a.read(), ['Jazz', 'Techno']);
    await a.remove('Jazz');
    await a.remove('Techno');
    expect(await a.read(), isEmpty);
    await b.add('Jazz', confirmed: true);
    await b.remove(null);
    expect(await b.read(), isEmpty);
  });

  testWidgets('No network fallback for local commands and declined memory', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final api = JarvizService(baseUrl: 'http://localhost:5000', client: MockClient((req) async {
      if (req.url.path != '/api/status') fail('Unexpected HTTP call: ${req.url.path}');
      return http.Response('offline', 503);
    }));
    final memory = LocalMemory('demo');
    final chat = JarvizController(api, memory, () => true);
    await tester.pumpWidget(MaterialApp(
      routes: {'/music': (_) => const Scaffold(body: Text('Musikbereich'))},
      home: AssistantPanel(controller: chat, onClose: () {}, onMemory: () {}),
    ));
    final context = tester.element(find.byType(AssistantPanel));
    await tester.pump();
    await chat.send(context, 'Wechsle zu Astra');
    await tester.pump();
    expect(chat.persona, 'Astra');
    final pending = chat.send(context, 'Merke dir: Privater Text');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.text('Abbrechen'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await pending;
    expect(await memory.read(), isEmpty);
    expect(chat.lines.any((line) => line.text.contains('Privater Text')), isFalse);
    await chat.send(context, 'Zeig mir alle Bereiche');
    await chat.send(context, 'Öffne den obersten');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Musikbereich'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    chat.dispose();
    api.dispose();
  });

  test('Requests contain explicit consent, UTF-8 and no persistent identifiers', () async {
    final api = JarvizService(baseUrl: 'http://127.0.0.1:5000', client: MockClient((req) async {
      final body = jsonDecode(utf8.decode(req.bodyBytes));
      expect(body['message'], 'Grüße');
      expect(body['context']['allow_model'], true);
      expect(body['context']['persona'], 'Astra');
      expect(body['user_id'], isNull);
      return http.Response.bytes(utf8.encode('{"data":{"response":"Schön!","mode":"model"}}'), 200);
    }));
    final reply = await api.ask('Grüße', persona: 'Astra', language: 'de',
        history: const [], allowModel: true);
    expect(reply.text, 'Schön!');
    expect(reply.usedModel, isTrue);
    api.dispose();
  });
}
