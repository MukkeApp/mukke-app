/// Local commands are deliberately bounded. Only exact destinations from this
/// table can become navigation requests. There is no admin or payment route.
const destinations = <String, String>{
  '/music': 'Musik',
  '/music/ki': 'KI-Musik',
  '/sport': 'Sport',
  '/language': 'Sprachen',
  '/fashion': 'Mode',
  '/games': 'Spiele',
  '/avatar': 'Avatar',
  '/challenges': 'Challenges',
  '/live': 'Live',
  '/profile': 'Profil',
  '/feedback': 'Feedback',
  '/dating': 'Dating',
  '/tracking': 'Tracking',
  '/account-linking': 'Konten verknüpfen',
  '/agb': 'AGB',
};

const musicModes = {
  'chill': 'Chill', 'party': 'Party', 'focus': 'Fokus',
  'workout': 'Workout', 'relax': 'Relax',
};
const languages = {
  'Englisch': 'en', 'Spanisch': 'es', 'Französisch': 'fr',
  'Italienisch': 'it', 'Portugiesisch': 'pt', 'Niederländisch': 'nl',
  'Russisch': 'ru', 'Japanisch': 'ja', 'Koreanisch': 'ko', 'Chinesisch': 'zh',
};
const sportGoals = ['Fitness', 'Muskelaufbau', 'Ausdauer', 'Kraft', 'Beweglichkeit'];
const categories = ['Casual', 'Business', 'Party', 'Sport'];

enum JarvizIntent {
  answer, navigate, remember, memories, recall, preference, persona, external, laptop,
  translate, help, status, list, local, minimize, back, home, private, unknown,
}

class Plan {
  const Plan(this.kind, [this.value = '', this.option]);
  final JarvizIntent kind;
  final String value;
  final String? option;
}

String normalize(String text) => text.toLowerCase()
    .replaceAll('oeffne', 'öffne')
    .replaceAll(RegExp(r'[-.,!?;:\s]+'), ' ').trim();

const _aliases = {
  'musik ki': '/music/ki', 'music': '/music', 'musikstudio': '/music/ki',
  'sprache': '/language', 'sprachkurs': '/language', 'dolmetscher': '/language',
  'fitness': '/sport', 'training': '/sport', 'motion sport': '/sport',
  'challenge': '/challenges', 'real challenge': '/challenges',
  'games': '/games', 'gaming': '/games', 'livestream': '/live',
  'fashion': '/fashion', 'verbesserungsvorschläge': '/feedback',
  'konten': '/account-linking', 'meine konten': '/account-linking',
};

const _ordinals = [
  'erst', 'zweit', 'dritt', 'viert', 'fünft', 'sechst', 'siebt', 'acht',
  'neunt', 'zehnt', 'elft', 'zwölft', 'dreizehnt', 'vierzehnt', 'fünfzehnt',
];

/// An explicit request selects a module. A saved sentence can only provide
/// one of that module's known values. Never run a note as a command.
String? savedOption(String route, List<String> notes) {
  for (final note in notes.reversed) {
    final s = normalize(note).replaceFirst(RegExp(r'^dass '), '');
    if (route == '/sport') {
      for (final goal in sportGoals) {
        final value = goal.toLowerCase();
        if (s == 'mein trainingsziel ist $value' || s == 'mein trainingsziel $value ist') {
          return goal;
        }
      }
    } else if (route == '/music') {
      for (final mode in musicModes.entries) {
        if (s == 'mein musikmodus ist ${mode.value.toLowerCase()}' ||
            s == 'mein musikmodus ist ${mode.key}') {
          return mode.key;
        }
      }
    } else if (route == '/language') {
      for (final language in languages.entries) {
        if (s == 'ich lerne ${language.key.toLowerCase()}' ||
            s == 'ich ${language.key.toLowerCase()} lerne') {
          return language.value;
        }
      }
    }
  }
  return null;
}

/// Only an explicitly displayed list or a recent module can resolve a pronoun.
List<Plan> interpret(String input, {List<String> listed = const [],
    String? last, bool paired = false, String persona = 'Jarviz'}) {
  final raw = input.trim().replaceFirst(RegExp(
    r'^(?:hey\s+)?(?:jarviz|jarvis|astra)[,!\s]+', caseSensitive: false), '');
  if (RegExp(r'(?:^|[^\d])(?:\d[\s.-]*){8}(?:$|[^\d])').hasMatch(raw)) {
    return const [Plan(JarvizIntent.private, 'Gib den Code nur im Dialog „Laptop verbinden“ ein.')];
  }
  final memo = RegExp(r'^(?:(?:kannst|könntest) du (?:dir )?(?:bitte )?)?(?:bitte\s+)?(?:merke? dir|merken|speichere? als erinnerung)\b[\s:,]*(?:bitte )?(.*)$',
      caseSensitive: false, dotAll: true).firstMatch(raw);
  if (memo != null) return [Plan(JarvizIntent.remember, memo[1]!.trim())];
  if (RegExp(r'\b(?:merken|merke|merk|kopplungscode|einmalcode|passwort|zugangscode|pin)\b',
      caseSensitive: false).hasMatch(raw)) {
    return const [Plan(JarvizIntent.private, 'Diese Eingabe bleibt lokal. Sag „Merke dir“ und danach einen Satz. Bitte gib keine Passwörter ein.')];
  }
  final translation = RegExp(
    r'^(?:bitte\s+)?(?:übersetze?|uebersetze?)\s+(?:mir\s+)?(?:auf|ins|in)\s+(\w+|[a-zäöüß]+)[\s:,]+(.+)$',
    caseSensitive: false, dotAll: true).firstMatch(raw);
  if (translation != null) {
    return [Plan(JarvizIntent.translate, translation[2]!.trim(), translation[1]!.toLowerCase())];
  }
  final parts = raw.split(RegExp(r'\s+und (?:dann )?', caseSensitive: false));
  if (parts.length == 2) {
    final a = _one(parts.first, listed, last, paired, persona);
    final b = _one(parts.last, listed, last, paired, persona);
    if (a.kind == JarvizIntent.persona && b.kind == JarvizIntent.navigate) return [a, b];
  }
  return [_one(raw, listed, last, paired, persona)];
}

Plan _one(String raw, List<String> listed, String? last, bool paired, String persona) {
  final s = normalize(raw)
      .replaceFirst(RegExp(r'^(?:kannst du |könntest du )?(?:bitte |mal |mir )*'), '')
      .replaceFirst(RegExp(r' (?:bitte|für mich)$'), '');
  bool isOne(String pattern) => RegExp('^(?:$pattern)' r'$').hasMatch(s);
  if (isOne('was kannst du|hilfe|befehle|was kann ich sagen')) return const Plan(JarvizIntent.help);
  if (isOne('hallo|hi|hey|wer bist du|guten morgen|guten abend')) {
    return Plan(JarvizIntent.answer, persona == 'Astra'
        ? 'Hallo, Astra ist da! Was möchtest du heute ausprobieren?'
        : 'Ich bin Jarviz. Welchen Bereich soll ich für dich öffnen?');
  }
  if (isOne('status|bist du online|verbindung prüfen')) return const Plan(JarvizIntent.status);
  if (isOne('nur lokal|ki aus|offline modus|online ki ausschalten')) return const Plan(JarvizIntent.local);
  if (isOne('(?:zeig[e]? (?:mir )?|liste )?(?:alle |die )?(?:bereiche|module|funktionen)(?: anzeigen)?')) {
    return const Plan(JarvizIntent.list);
  }
  if (isOne('(?:was )?(?:weißt du über mich|hast du dir gemerkt|hast du gespeichert)|lies meine erinnerungen vor')) {
    return const Plan(JarvizIntent.recall);
  }
  if (isOne('.*(?:erinnerungen|gedächtnis|memory|merkzettel).*|vergiss alles')) {
    return const Plan(JarvizIntent.memories);
  }
  if (isOne('(?:wechsel[e]?|wechsle|geh[e]?|schalte) (?:mal )?(?:zurück )?zu (?:astra|jarviz|jarvis)|hol[e]? (?:mir )?astra|astra|jarviz|jarvis')) {
    return Plan(JarvizIntent.persona, s.endsWith('astra') ? 'Astra' : 'Jarviz');
  }
  if (isOne('(?:geh[e]? (?:mal )?)?(?:wieder )?zurück')) {
    if (persona == 'Astra') return const Plan(JarvizIntent.persona, 'Jarviz');
    return const Plan(JarvizIntent.back);
  }
  if (isOne('(?:geh[e]? (?:mal )?)?(?:wieder )?(?:zurück )?(?:nach hause|in dein zuhause|aufs handy|zum handy)|laptop trennen')) {
    return paired ? const Plan(JarvizIntent.laptop, 'home') : const Plan(JarvizIntent.home);
  }
  if (isOne('(?:öffne |verbinde |geh[e]? (?:mal )?(?:bitte )?auf |wechsle (?:auf |zu ))?(?:meinen |den |mein |dem )?(?:laptop|computer|pc)(?: verbinden| hier)?')) {
    return const Plan(JarvizIntent.laptop, 'show');
  }
  if (isOne('(?:dich (?:mal )?)?(?:mach[e]? (?:mal )?(?:dich )?)?(?:kleiner|größer)(?: machen)?(?: du bist hier so groß)?|minimieren')) {
    return paired ? Plan(JarvizIntent.laptop, s.contains('größer') ? 'large' : 'small')
        : const Plan(JarvizIntent.minimize);
  }
  if (isOne('(?:schließ[e]? (?:dich|den chat)|chat schließen|minimiere dich)')) {
    return const Plan(JarvizIntent.minimize);
  }
  if (isOne('.*(?:aufräumen|räum[e]? .*auf|dateien löschen|überweise[n]?|bezahlen|auszahlung|boss panel|admin bereich).*')) {
    return const Plan(JarvizIntent.answer, 'Ich kann hier weder Dateien oder Geld bewegen noch Verwaltungsrechte erteilen.');
  }

  if (isOne('(?:geh[e]? )?(?:mal )?(?:bitte )?(?:in )?(?:ein )?google meet(?: gehen)?')) {
    return const Plan(JarvizIntent.external, 'meet');
  }
  if (isOne('(?:öffne|zeige?|starte) (?:mal |bitte |mir )*mein training')) {
    return const Plan(JarvizIntent.preference, '/sport', 'Mein Trainingsziel ist Ausdauer');
  }
  if (isOne('(?:öffne|zeige?|starte) (?:mal |bitte |mir )*mein(?:en)? musikmodus')) {
    return const Plan(JarvizIntent.preference, '/music', 'Mein Musikmodus ist Fokus');
  }
  if (isOne('(?:öffne|zeige?|starte) (?:mal |bitte |mir )*mein(?:en)? sprachkurs')) {
    return const Plan(JarvizIntent.preference, '/language', 'Ich lerne Spanisch');
  }
  final target = s.replaceFirst(RegExp(
      r'^(?:öffne|öffnen|zeig[e]?|starte|geh[e]? (?:zu|in)|wechsle zu|wechsle in|wechsel zu|ruf[e]?|ich möchte|ich will) +'), '')
      .replaceFirst(RegExp(r'^(?:bitte |mal |mir |meine?n? |die |das |den |zu |mukke )*'), '')
      .replaceFirst(RegExp(r' (?:öffnen|anzeigen|starten|auf|lernen)$'), '');
  if (target == 'whatsapp' || target == 'whats app') return const Plan(JarvizIntent.external, 'whatsapp');
  if (target == 'meet' || target == 'google meet') return const Plan(JarvizIntent.external, 'meet');
  if (isOne('.*(?:whats ?app|google meet|chat vorlesen|nachricht senden).*')) {
    return const Plan(JarvizIntent.answer, 'Ich kann WhatsApp oder Google Meet öffnen. Deine Chats lese ich nicht. Nachrichten und Anrufe bleiben bei dir.');
  }
  if (target == 'noch mal' || target == 'nochmal' || target == 'es' || target == 'das nochmal') {
    if (last != null && destinations.containsKey(last)) return Plan(JarvizIntent.navigate, last);
  }
  final index = target == 'obersten' || target == 'oberste' ? 0
      : _ordinals.indexWhere((word) => target == '${word}en' || target == '${word}e');
  if (index >= 0 || target == 'letzten' || target == 'letzte') {
    if (listed.isEmpty || index >= listed.length) {
      return const Plan(JarvizIntent.answer, 'Welche Liste meinst du? Sag „Zeig mir alle Bereiche“. Ich kann nur Einträge aus dieser Mukke-Liste öffnen.');
    }
    return Plan(JarvizIntent.navigate, index < 0 ? listed.last : listed[index]);
  }
  for (final entry in musicModes.entries) {
    for (final mode in {entry.key, entry.value.toLowerCase()}) {
      if (RegExp('^(?:musik (?:im |auf )?)?$mode(?: ?modus| musik|musik)?' r'$').hasMatch(target)
          && target != 'workout') {
        return Plan(JarvizIntent.navigate, '/music', entry.key);
      }
    }
  }
  for (final entry in languages.entries) {
    final name = entry.key.toLowerCase();
    if (target == name || target == '$name lernen' || target == 'sprachkurs $name') {
      return Plan(JarvizIntent.navigate, '/language', entry.value);
    }
  }
  for (final goal in sportGoals) {
    final name = goal.toLowerCase();
    if (target == 'sport für $name' || target == 'training für $name' ||
        target == 'sport mit ziel $name' || target == 'trainingsziel $name') {
      return Plan(JarvizIntent.navigate, '/sport', goal);
    }
  }
  for (final category in categories) {
    final name = category.toLowerCase();
    if (target == '$name outfits' || target == 'mode $name' || target == '$name mode') {
      return Plan(JarvizIntent.navigate, '/fashion', name);
    }
  }
  final route = _aliases[target];
  if (route != null) return Plan(JarvizIntent.navigate, route);
  for (final entry in destinations.entries) {
    if (target == normalize(entry.value)) return Plan(JarvizIntent.navigate, entry.key);
  }
  return const Plan(JarvizIntent.unknown);
}
