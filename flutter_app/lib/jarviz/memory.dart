import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:share_plus/share_plus.dart';

Future<bool> confirmAction(BuildContext context, String title, String detail,
    {String yes = 'Bestätigen'}) async {
  if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) return false;
  return await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(child: Text(detail)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Abbrechen')),
        FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(yes)),
      ],
    ),
  ) ?? false;
}

/// One encrypted value per Firebase account. No plaintext fallback.
class LocalMemory {
  LocalMemory(String uid, {FlutterSecureStorage? store})
      : assert(uid.isNotEmpty),
        _key = 'jarviz.v1.${sha256.convert(utf8.encode(uid))}',
        _store = store ?? const FlutterSecureStorage(
          iOptions: IOSOptions(accessibility: KeychainAccessibility.unlocked_this_device),
        );

  final String _key;
  final FlutterSecureStorage _store;

  Future<List<String>> read() async {
    final raw = await _store.read(key: _key);
    if (raw == null) return [];
    return List<String>.from(jsonDecode(raw) as List);
  }

  Future<void> add(String text, {required bool confirmed}) async {
    if (!confirmed || text.trim().isEmpty) return;
    final items = await read();
    // Confirming an earlier choice again should make it the latest one.
    items.remove(text.trim());
    if (items.length >= 50 || text.length > 300) throw StateError('Speichergrenze');
    items.add(text.trim());
    await _store.write(key: _key, value: jsonEncode(items));
  }

  Future<void> remove(String? text) async {
    if (text == null) return _store.delete(key: _key);
    final items = (await read())..remove(text);
    if (items.isEmpty) return _store.delete(key: _key);
    await _store.write(key: _key, value: jsonEncode(items));
  }
}

class MemoryPage extends StatefulWidget {
  const MemoryPage({super.key, required this.memory, required this.isCurrent});
  final LocalMemory memory;
  final bool Function() isCurrent;
  @override
  State<MemoryPage> createState() => _MemoryPageState();
}

class _MemoryPageState extends State<MemoryPage> {
  late Future<List<String>> _items = widget.memory.read();
  bool _busy = false;

  Future<void> _act(Future<void> Function() task) async {
    if (_busy || !widget.isCurrent()) return;
    setState(() => _busy = true);
    try {
      await task();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Vorgang fehlgeschlagen. Bitte versuche es erneut.')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _remove(String? item) => _act(() async {
    final yes = await confirmAction(context,
        item == null ? 'Alle Erinnerungen löschen?' : 'Erinnerung löschen?',
        item ?? 'Die gespeicherten Einträge dieses Kontos werden von diesem Gerät entfernt.',
        yes: 'Löschen');
    if (!mounted || !yes || !widget.isCurrent()) return;
    await widget.memory.remove(item);
    if (mounted) setState(() => _items = widget.memory.read());
  });

  void _export(List<String> items) => _act(() async {
    final yes = await confirmAction(context, 'Als JSON teilen?',
        'Die Datei enthält deine Erinnerungen im Klartext. Beim Teilen kann eine Kopie im Gerätecache bleiben. Wähle den Empfänger im nächsten Schritt.',
        yes: 'Weiter');
    if (!mounted || !yes || !widget.isCurrent()) return;
    final box = context.findRenderObject() as RenderBox;
    final data = utf8.encode(jsonEncode({'version': 1, 'items': items}));
    await SharePlus.instance.share(ShareParams(
      files: [XFile.fromData(data, mimeType: 'application/json')],
      fileNameOverrides: const ['jarviz-erinnerungen.json'],
      sharePositionOrigin: box.localToGlobal(Offset.zero) & box.size,
    ));
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Gedächtnis')),
    body: SafeArea(child: FutureBuilder<List<String>>(
      future: _items,
      builder: (context, snap) {
        if (!widget.isCurrent()) return const Center(child: Text('Sitzung beendet.'));
        if (snap.hasError) {
          return Center(child: TextButton(
            onPressed: () => setState(() => _items = widget.memory.read()),
            child: const Text('Speicher gesperrt. Erneut versuchen'),
          ));
        }
        if (!snap.hasData) return const Center(child: CircularProgressIndicator());
        final items = snap.requireData;
        return ListView(padding: const EdgeInsets.all(20), children: [
          const Text('Nur auf diesem Gerät', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 22)),
          const SizedBox(height: 8),
          const Text('Hier stehen nur bestätigte Einträge. Sie gehen nicht an die Online-KI. '
              'Mit „Öffne mein Training“, „Öffne meinen Sprachkurs“ oder „Öffne meinen Musikmodus“ '
              'nutzt du die letzte passende Angabe. Den Chat leerst du separat.'),
          const SizedBox(height: 24),
          if (items.isEmpty)
            const Text('Noch nichts gespeichert. Sag zum Beispiel „Merke dir, ich lerne Spanisch“.'),
          for (final item in items)
            ListTile(
              contentPadding: EdgeInsets.zero, title: Text(item),
              trailing: IconButton(
                tooltip: 'Eintrag löschen', icon: const Icon(Icons.delete_outline),
                onPressed: _busy ? null : () => _remove(item),
              ),
            ),
          if (items.isNotEmpty) ...[
            const Divider(),
            Wrap(spacing: 8, children: [
              TextButton.icon(onPressed: _busy ? null : () => _export(items),
                  label: const Text('Exportieren'), icon: const Icon(Icons.ios_share)),
              TextButton(onPressed: _busy ? null : () => _remove(null),
                  child: const Text('Alle löschen')),
            ]),
          ],
        ]);
      },
    )),
  );
}
