import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mukke_app/jarviz/assistant_panel.dart';
import 'package:mukke_app/jarviz/controller.dart';
import 'package:mukke_app/jarviz/memory.dart';
import 'package:mukke_app/services/jarviz_service.dart';

Future<void> _preview(WidgetTester tester, GlobalKey key, String name) async {
  final view = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await view.toImage(pixelRatio: 2);
    try {
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      final output = File('build/jarviz-preview/$name.png');
      await output.create(recursive: true);
      await output.writeAsBytes(bytes.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

void main() {
  testWidgets('Phone layout and text input with short keyboard viewport', (tester) async {
    final api = JarvizService(client: MockClient((req) async => http.Response('', 503)));
    final chat = JarvizController(api, LocalMemory('preview'), () => true);
    final key = GlobalKey();
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      chat.dispose();
      api.dispose();
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    // Flutter tests normally render glyphs as squares. Use a bundled font
    // and the SDK icons for legible screenshots of this isolated widget.
    await tester.runAsync(() async {
      final font = FontLoader('Roboto')..addFont(rootBundle.load('assets/fonts/Montserrat-Regular.ttf'));
      await font.load();
      final sdk = Platform.environment['FLUTTER_ROOT'];
      if (sdk != null) {
        final icons = File('$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
        if (await icons.exists()) {
          await (FontLoader('MaterialIcons')
            ..addFont(icons.readAsBytes().then((data) => ByteData.sublistView(data)))).load();
        }
      }
    });
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      home: RepaintBoundary(
        key: key,
        child: AssistantPanel(controller: chat, onClose: () {}, onMemory: () {}),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.text('Was möchtest du tun?'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _preview(tester, key, 'jarviz');
    await tester.enterText(find.byType(TextField), 'Wechsle zu Astra');
    await tester.pump();
    await tester.tap(find.byTooltip('Auftrag senden'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('ASTRA'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Zeig mir alle Bereiche');
    await tester.pump();
    await tester.tap(find.byTooltip('Auftrag senden'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(chat.lines.last.text, contains('1. Musik'));
    await _preview(tester, key, 'astra');
    tester.view.physicalSize = const Size(320, 290);
    await tester.pump();
    expect(find.byType(TextField), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
