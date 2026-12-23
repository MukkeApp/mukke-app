import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_ml_kit/google_ml_kit.dart';

const translationCredit = '\n\nPowered by Google Translate';

/// Shared by the assistant and the scanner. No image, text or API key is
/// sent to the JARVIZ server. ML Kit caches its models on this device.
Future<String> translateGerman(
  BuildContext context,
  String input,
  String targetCode,
) async {
  final text = input.trim();
  if (text.isEmpty) return 'Gib zuerst einen deutschen Text ein.';
  if (text.length > 4000) return 'Bitte übersetze höchstens 4.000 Zeichen auf einmal.';
  final code = targetCode.trim().toLowerCase();
  final target = TranslateLanguage.values.where((l) => l.bcpCode == code).firstOrNull;
  if (target == null || target == TranslateLanguage.german) {
    return 'Bitte wähle eine andere Zielsprache, zum Beispiel Englisch.';
  }

  const aborted = 'Übersetzung abgebrochen.';
  const downloadError = 'Das Sprachpaket ist noch nicht verfügbar. '
      'Prüfe WLAN und Speicherplatz und versuche es erneut.';
  final manager = OnDeviceTranslatorModelManager();
  final missing = <String>[];
  try {
    for (final language in [TranslateLanguage.german, target]) {
      // English is built into ML Kit and cannot be downloaded separately.
      if (language == TranslateLanguage.english) continue;
      if (!await manager.isModelDownloaded(language.bcpCode)
          .timeout(const Duration(seconds: 8))) {
        missing.add(language.bcpCode);
      }
    }
    if (!context.mounted || ModalRoute.of(context)?.isCurrent == false) return aborted;
    if (missing.isNotEmpty) {
      final names = missing.map((c) => c.toUpperCase()).join(', ');
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('Sprachpakete laden?'),
          content: Text(
            'Für die Übersetzung mit Google fehlen Sprachpakete ($names). '
            'Der Download benötigt WLAN und etwa 30 MB pro Sprache. '
            'Danach kannst du auf diesem Gerät auch offline übersetzen.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Abbrechen'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Im WLAN laden'),
            ),
          ],
        ),
      );
      if (confirmed != true) return aborted;
      for (final tag in missing) {
        if (!context.mounted || ModalRoute.of(context)?.isCurrent == false) return aborted;
        final ok = await manager.downloadModel(tag, isWifiRequired: true)
            .timeout(const Duration(seconds: 90));
        if (!ok) return downloadError;
      }
    }
  } on TimeoutException {
    return downloadError;
  } catch (_) {
    return missing.isEmpty
        ? 'Die Übersetzung auf diesem Gerät ist gerade nicht verfügbar.'
        : downloadError;
  }

  if (!context.mounted || ModalRoute.of(context)?.isCurrent == false) return aborted;
  final translator = OnDeviceTranslator(
    sourceLanguage: TranslateLanguage.german,
    targetLanguage: target,
  );
  try {
    final result = (await translator.translateText(text)
        .timeout(const Duration(seconds: 25))).trim();
    if (result.isNotEmpty) return '$result$translationCredit';
  } catch (_) {
    // Surface a localized failure without exposing the original input in logs.
  } finally {
    try {
      await translator.close();
    } catch (_) {
      // The platform may already have released its translator.
    }
  }
  return 'Die Übersetzung ist fehlgeschlagen. Versuche es mit einem kürzeren Text.';
}
