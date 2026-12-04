# ocenv testen und Testdaten einsammeln

Diese Anleitung beschreibt, wie Sie eine Vorabversion von `ocenv` auf einem
echten DB-Server prüfen und Testdaten für die automatisierte Testsuite
einsammeln, ohne das laufende System zu verändern.

## Lieferumfang

| Datei | Zweck |
| --- | --- |
| `ocenv` | zu testende Version (wird nur von den Skripten gesourct) |
| `ocenv_smoke.sh` | Smoke-Test: prüft `ocenv` gegen den echten Server |
| `collect_fixture.sh` | sammelt Konfiguration und Zustand als Testszenario ein |

## Was die Skripte verändern und was nicht

Beide Skripte sourcen `ocenv` in einer sauberen Bash mit einem temporären
HOME-Verzeichnis. Ihr echtes HOME bleibt unverändert, insbesondere
`~/.bashrc`, `~/.ocenvrc` und `~/.vimrc`.

Geschrieben wird ausschließlich:

- `sql/login.sql` im Verzeichnis, in dem die getestete `ocenv` liegt (wie im
  normalen Betrieb). Deshalb die Testdateien unbedingt in ein **eigenes,
  neues Verzeichnis** legen, nicht neben eine produktiv genutzte `ocenv`.
- ein temporäres Verzeichnis unter `${TMPDIR:-/tmp}`
  (`ocenv-smoke.XXXXXX` bzw. `ocenv-collect.XXXXXX`).
- das Ergebnisarchiv von `collect_fixture.sh` im aktuellen Verzeichnis.

Zugriffe auf das System sind rein lesend:

- Dateien wie `/etc/oratab`, `/etc/oraInst.loc`, `olr.loc`, Inventories,
- Prozessliste (`ps`), bei eigenen `smon`-Prozessen auch deren Variable
  `ORACLE_HOME` aus der Prozessumgebung,
- `crsctl stat res`, `lsnrctl status`,
- in der Datenbank nur `SELECT`-Abfragen, angemeldet per
  Betriebssystem-Authentifizierung als SYSDBA (`/ as sysdba`).

Hinweis: Die SYSDBA-Anmeldungen erscheinen, wie jede Anmeldung, im Audit
der Datenbank bzw. in den Audit-Dateien des Betriebssystems.

## Voraussetzungen

- Linux oder AIX, Bash ab Version 4
- GNU awk (`gawk`), auch auf AIX
- `tar` und `gzip`; für die Option `-b` zusätzlich `base64` (GNU) oder
  `openssl`
- Ausführung als Besitzer der Oracle-Software (z. B. `oracle`, bei
  getrennter Grid-Installation zusätzlich `grid`), nicht als `root`

## Vorbereitung

```bash
mkdir ~/ocenv_test
cd ~/ocenv_test
# ocenv, ocenv_smoke.sh und collect_fixture.sh hierher kopieren
```

Wurden die Dateien über Windows übertragen, dürfen sie keine
Windows-Zeilenenden (CRLF) enthalten. Prüfen mit:

```bash
grep -c $'\r' ocenv ocenv_smoke.sh collect_fixture.sh
```

Alle Zähler müssen `0` sein. Die Skripte werden mit `bash` aufgerufen, ein
`chmod +x` ist nicht nötig.

Wichtig: `ocenv` **nicht** direkt in der eigenen Shell sourcen
(`. ./ocenv`). Dabei würden `~/.ocenvrc`, der Alias in `~/.bashrc` und
`~/.vimrc` geändert. Wer `ocenv` interaktiv ausprobieren möchte, startet
dafür eine Shell mit temporärem HOME:

```bash
GV_TEST_DIR=~/ocenv_test HOME="$(mktemp -d)" bash --noprofile --norc
. "${GV_TEST_DIR}/ocenv"
```

In dieser Shell zeigt `~` auf das temporäre HOME. Mit `exit` verlassen.

## Schritt 1: Smoke-Test

```bash
cd ~/ocenv_test
bash ./ocenv_smoke.sh ./ocenv 2>&1 | tee "smoke_$(uname -n | cut -d. -f1)_$(id -un).txt"
```

Den Pfad zur `ocenv` immer angeben: Ohne Parameter sucht das Skript sie an
der Stelle im Git-Repository, die es im Test-Paket nicht gibt.

Geprüft werden unter anderem:

- Sourcen ohne TTY ohne jede Ausgabe, mit TTY ohne Fehlerausgabe
- gleicher Zustand nach wiederholtem Sourcen und `u`
- vollständige Alias-Liste
- für jede bekannte Instanz: Alias setzt `ORACLE_SID`, `ORACLE_HOME`
  existiert, bei laufenden Instanzen des eigenen Benutzers Statusabfrage
  und `SELECT ... FROM dual`
- Grid Infrastructure (falls vorhanden), `clroraenv`, Hilfe-Kommandos

Jede Zeile beginnt mit `PASS`, `FAIL`, `SKIP` oder `INFO`. Am Ende steht
`Failed checks: <Anzahl>`; die Anzahl ist auch der Exit-Code. `SKIP` ist kein
Fehler, z. B. bei gestoppten Instanzen oder Instanzen eines anderen
Benutzers. Diese bei Bedarf als jeweiliger Besitzer erneut testen.

Das temporäre Verzeichnis, dessen Pfad am Ende ausgegeben wird, bleibt für
eine Analyse erhalten und kann anschließend gelöscht werden.

## Schritt 2: Testdaten einsammeln

```bash
cd ~/ocenv_test
bash ./collect_fixture.sh -e ./ocenv -s
```

Ergebnis ist `<hostname>.tar.gz` im aktuellen Verzeichnis. Das
Arbeitsverzeichnis und das temporäre HOME entfernt das Skript selbst.

Optionen:

| Option | Bedeutung |
| --- | --- |
| `-e <ocenv>` | erzeugt die Referenzausgabe von `ocenv` (immer angeben) |
| `-s` | fragt zusätzlich alle laufenden Instanzen per `SELECT` ab |
| `-n <name>` | Name des Szenarios (Standard: kurzer Hostname) |
| `-o <verz.>` | Zielverzeichnis für das Archiv (Standard: aktuelles Verz.) |
| `-b` | Archiv BASE64-kodiert als `<name>.base64` statt `.tar.gz` |
| `-h` | Hilfe |

### Instanzen anderer Benutzer

Instanzen, die nicht abgefragt werden konnten (z. B. ASM unter `grid`),
listet das Skript am Ende als Warnung mit ihrem Prozessbesitzer auf. Dann
das Skript als dieser Benutzer mit eigenem Szenarionamen erneut ausführen:

```bash
bash ./collect_fixture.sh -e ./ocenv -s -n "$(uname -n | cut -d. -f1)_grid"
```

Der Benutzer braucht Lesezugriff auf das Testverzeichnis und
Schreibzugriff auf das aktuelle Verzeichnis (sonst `-o` verwenden). Da im
Verzeichnis der `ocenv` das Unterverzeichnis `sql/` angelegt wird, ist eine
eigene Kopie der Dateien für diesen Benutzer am einfachsten.

### Server ohne Dateiübertragung

Erlaubt der Server nur Kopieren von Text über die Zwischenablage, die
Option `-b` verwenden:

```bash
bash ./collect_fixture.sh -e ./ocenv -s -b
cat "$(uname -n | cut -d. -f1).base64"
```

Den gesamten Inhalt der Datei (Zeilen mit 64 Zeichen) kopieren und als
`<name>.base64` zurücksenden. Die Rückumwandlung erfolgt bei uns.

## Was zurückgesendet wird

- die Ausgabe des Smoke-Tests (`smoke_<host>_<user>.txt`)
- alle Archive (`<name>.tar.gz` bzw. `<name>.base64`)
- eine kurze Notiz zu Auffälligkeiten, z. B. falsche Angaben in der
  Übersicht beim Sourcen oder Fehlermeldungen

Die Archive enthalten Hostnamen, Pfade, Instanz- und Benutzernamen sowie
Auszüge aus `ps`, `crsctl` und `lsnrctl`, aber keine Passwörter und keine
Anwendungsdaten. Bitte nur über einen internen bzw. freigegebenen Kanal
senden. Die Anonymisierung vor der Aufnahme in das Repository übernehmen
wir.

## Aufräumen

Nach dem Test können entfernt werden:

- das Testverzeichnis (z. B. `~/ocenv_test`) inklusive `sql/login.sql`
- das vom Smoke-Test ausgegebene temporäre Verzeichnis
