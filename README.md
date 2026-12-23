# Mukke mit JARVIZ

Dieser Entwicklungszweig verbindet den Assistenten mit 15 Bereichen der Flutter-App. Öffne JARVIZ auf der Startseite. Danach kannst du schreiben oder das Mikrofon antippen. In den meisten Modulen bringt dich die leuchtende Kugel zurück zum Gespräch. Ziehe sie an den Bildschirmrand, wenn sie einen Knopf verdeckt.

**Erster Versuch nach der Anmeldung**  
Tippe auf **JARVIZ**. Sag „Zeig mir alle Bereiche“ und anschließend „Öffne den obersten“. Musik öffnet sich. Tippe auf die Kugel und sag „Wechsle zu Astra und öffne Musik im Fokusmodus“. Das Gespräch bleibt beim Wechsel erhalten. Mit „Geh mal wieder zurück“ wechselst du von Astra zu JARVIZ.

<p>
  <img src="docs/jarviz/jarviz.png" width="300" alt="JARVIZ mit Mikrofon, Eingabefeld und fünf Beispielbefehlen">
  <img src="docs/jarviz/astra.png" width="300" alt="Astra zeigt nach dem Wechsel die 15 Mukke-Bereiche">
</p>

*Beide Ansichten stammen aus dem Flutter-Test mit Beispieldaten. Schrift und Abstände können auf dem Gerät abweichen.*

## Was du ausprobieren kannst

| Deine Eingabe | Ergebnis |
| --- | --- |
| „Hilfe“ oder „Status“ | Zeigt Beispiele oder prüft die Verbindung zum lokalen Server. |
| „Zeig mir Business-Outfits“ | Öffnet die Modeansicht mit dem passenden Filter. |
| „Merke dir, mein Trainingsziel ist Ausdauer“ | Zeigt eine Rückfrage. Bestätige mit **Speichern**. |
| „Öffne mein Training“ | Wählt das gemerkte Ziel im Sportbereich aus. |
| „Merke dir, ich lerne Spanisch“ und danach „Öffne meinen Sprachkurs“ | Wählt Spanisch aus. |
| „Merke dir, mein Musikmodus ist Fokus“ und danach „Öffne meinen Musikmodus“ | Wählt den Fokusmodus aus. |
| „Was hast du dir gemerkt?“ | Öffnet die lokalen Erinnerungen zum Prüfen, Exportieren und Löschen. |
| „Übersetze auf Englisch, guten Morgen“ | Übersetzt deutschen Text mit Google ML Kit auf dem Gerät. Die App fragt vor dem ersten WLAN-Download der Sprachpakete. |
| „Öffne WhatsApp“ oder „Öffne Google Meet“ | Fragt am Handy vor dem Öffnen nach. Bei gekoppeltem Laptop erscheint dort ein Link zum Anklicken. |

JARVIZ und Astra sind zwei Gesprächsstile desselben Assistenten. Die lokale Steuerung erkennt bestimmte deutsche Formulierungen. „Der oberste“ bezieht sich nur auf die unmittelbar zuvor gezeigte Mukke-Liste. Für gespeicherte Einstellungen gelten die Satzmuster in der Tabelle. Die letzte passende Angabe gewinnt. Andere Notizen bleiben zum Nachlesen erhalten.

## Auf Android starten

Die Befehle sind für PowerShell in einer vorhandenen Arbeitskopie gedacht. Sichere eigene offene Änderungen vor dem Zweigwechsel. Verwende Flutter 3.35.7, JDK 17, das Android SDK und ein verbundenes Testgerät mit freigegebenem USB-Debugging.

```powershell
git fetch origin
git switch feature/jarviz-zentrale
```

Verwende die lokale `flutter_app/android/app/google-services.json` aus dem Mukke-Firebase-Projekt für `com.mukke_app.flutter_app`. Die Android-Anmeldung verwendet die daraus generierten Ressourcen. E-Mail/Passwort muss im Projekt eingerichtet sein. Die Datei bleibt außerhalb von Git. In `flutter_app/.env` gehören nur Einstellungen, die in der App sichtbar sein dürfen. Sie wird mit der App ausgeliefert. **Keinen API-Schlüssel dort eintragen.**

```powershell
Set-Location flutter_app
if (-not (Test-Path .env)) { Copy-Item .env.example .env }
flutter pub get
flutter run --debug
```

Melde dich in Mukke mit einem Testkonto an. Die Textbefehle brauchen keinen KI-Schlüssel und keinen Python-Server. Die Anmeldung und einzelne Module verwenden weiterhin Firebase. Für das Mikrofon tippe auf das Mikrofonsymbol. Der erkannte Auftrag wird direkt ausgeführt. Die Sprachdienste des Geräts können online arbeiten. Das Lautsprechersymbol schaltet das Vorlesen ein.

## Laptop koppeln

Öffne ein zweites PowerShell-Fenster im Stammverzeichnis des Projekts. Mit Python 3.12 und Android Platform Tools im Suchpfad kannst du die Verbindung per USB einrichten. Die ersten beiden Befehle sind nur zur Einrichtung nötig.

```powershell
py -3.12 -m venv .venv-jarviz
.\.venv-jarviz\Scripts\python.exe -m pip install -r server/requirements-jarviz.txt
adb reverse tcp:5000 tcp:5000
.\.venv-jarviz\Scripts\python.exe -m server.jarviz_v1
```

Verwende diesen Startbefehl. Das ältere `start_server.py` erzeugt Projektdateien neu und gehört nicht zu diesem Ablauf. Falls bereits eine `.env` existiert, prüfe darin `JARVIZ_BASE_URL=http://127.0.0.1:5000`. Nach einer Änderung die App neu starten.

1. Öffne am Laptop [die lokale Anzeige](http://127.0.0.1:5000/laptop). Klicke **Kopplungscode anzeigen** und lass den Tab offen.
2. Sage am Handy „Laptop verbinden“. Tippe den achtstelligen Einmalcode in das verdeckte Feld. Er gilt zwei Minuten für bis zu fünf Versuche.
3. Probiere „Mach dich kleiner“, „Wechsle zu Astra“ und „Öffne Google Meet“. Die Laptop-Seite erhält nur Anweisungen zur Anzeige. Die Eingabe bleibt auf dem Handy.
4. „Geh wieder zurück aufs Handy“ trennt die Anzeige. Nach 15 Minuten ohne Befehl endet die Sitzung von selbst. Bei geschlossenem oder angehaltenem Browser-Tab kann nach 20 Sekunden eine neue Kopplung nötig sein.

Zum Beenden drücke im Serverfenster Strg+C. Entferne anschließend die Weiterleitung mit `adb reverse --remove tcp:5000`.

## Optional freie Fragen und Outfit-Tipps

Für freie Fragen setze `OPENAI_API_KEY` nur im lokalen Serverprozess. Im zweiten Fenster kannst du den Schlüssel vor dem Serverstart verdeckt eingeben. Es können API-Kosten anfallen.

```powershell
$key = Read-Host "OpenAI API Key" -AsSecureString
$env:OPENAI_API_KEY = [System.Net.NetworkCredential]::new('', $key).Password
try {
    .\.venv-jarviz\Scripts\python.exe -m server.jarviz_v1
} finally {
    Remove-Item Env:OPENAI_API_KEY -ErrorAction SilentlyContinue
    Remove-Variable key
}
```

Das Standardmodell ist `gpt-5.4-mini`. Es lässt sich über `OPENAI_MODEL` wählen. „Status“ prüft die Konfiguration. Erst eine erfolgreiche Antwort bestätigt den Modellzugriff.

- Vor der ersten freien Frage fragt JARVIZ nach deiner Freigabe. Danach gehen freie Fragen und maximal acht vorherige Online-Beiträge über den lokalen Server an OpenAI. Navigationsvorschläge der KI erfordern eine Bestätigung. „Nur lokal“ beendet die Freigabe und leert den Online-Kontext. „Chat leeren“ entfernt zusätzlich den sichtbaren Verlauf.
- Im Avatar-Spiegel löst erst **Foto aufnehmen und senden** eine Aufnahme zur Online-Stilberatung aus. Für jedes Bild gibt es eine neue Rückfrage.
- Bestätigte Notizen liegen pro Konto im geschützten Gerätespeicher. Bis zu 50 Einträge mit jeweils 300 Zeichen sind möglich. Die Notizliste geht weder zum Laptop noch an die Online-KI. Ein JSON-Export enthält Klartext und kann eine Kopie im Gerätecache hinterlassen. Gib keine Passwörter oder Zugangsdaten im Chat ein.
- Der lokale Entwicklungsserver hört auf `127.0.0.1:5000`. Verwende ihn nur auf eigenen, vertrauenswürdigen Testgeräten. Lokale Programme mit Zugriff auf den Port können Modellanfragen auslösen. Der Kopplungscode schützt die Laptop-Anzeige. Die Server-API hat noch keine Firebase-Rollenprüfung. Den Port nicht ins Netz freigeben.

## Prüfungen und offene Arbeit

Im Projektstamm mit der eingerichteten Python-Umgebung ausführen.

```powershell
.\.venv-jarviz\Scripts\python.exe -m unittest -v server.test_jarviz_v1 server.test_companion
Set-Location flutter_app
flutter test --reporter expanded
flutter build bundle --debug
flutter analyze --no-fatal-infos --no-fatal-warnings
```

[Der Prüfablauf](.github/workflows/jarviz.yml) verwendet eine leere Beispielkonfiguration, simulierte Modellantworten und einen Test-Datenspeicher. Die Flutter-Tests erzeugen zwei Ansichten des Chats unter `flutter_app/build/jarviz-preview/`. Die Codeanalyse zeigt vorhandene Warnungen und Hinweise an. Der Bundle-Build prüft den Flutter-Code und die Ressourcen. Für eine Android-Freigabe fehlen der native Build mit lokaler Projektkonfiguration und Tests auf Hardware.

Bei einem Gerätetest bitte Anmeldung und Kontowechsel, Ablehnen von Mikrofon und Kamera, Löschen einer Erinnerung, USB-Trennung, Sprachpakete im Flugmodus und einen echten Modellaufruf überprüfen. Für iOS ist die Projektkonfiguration noch unvollständig.

**Umfang dieses Zweigs**  
Einige ältere Modulansichten enthalten weiterhin Beispieldaten, etwa die Musikerzeugung und das Training. Eine Kamera mit Bewegungsanalyse, automatisches Aufräumen von Dateien, Lesen fremder Chats, selbstständiges Senden, Besprechungsteilnahme und Zahlungs- oder Verwaltungsaktionen gehören nicht zum umgesetzten Umfang. Vor einer Veröffentlichung sind außerdem die Zugriffsregeln, der Kindermodus und das offizielle Übersetzungskennzeichen zu prüfen und zu vervollständigen.

[Projektvorgaben](flutter_app/jarviz_specs/) · [Lokale Befehle](flutter_app/lib/jarviz/commands.dart) · [Server](server/jarviz_v1.py) · [Powered by Google Translate](https://cloud.google.com/translate) · [Hinweise zur Kennzeichnung](https://cloud.google.com/translate/attribution)
