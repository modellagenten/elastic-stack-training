# Spike Elastic Stack 9.5.5 (Task T0)

Stand: 15.11.2026 · getestet gegen `STACK_VERSION=9.5.5`, `LICENSE=trial` (Kibana `/api/status` = 9.5.5).
Gestartet wurden `es01`, `kibana`, `fleet-server` (+ Bootstrap). Alle Testobjekte wurden danach entfernt (siehe Punkt 10).

Hilfsmittel in den Befehlen: `kb` = `curl -s -u elastic:elastic1234 -H "kbn-xsrf: true" -H "Content-Type: application/json"`, `es` = `curl` gegen `localhost:9200`.

## Ergebnisse je Prüfpunkt

### 1. Umgebung starten
- ja, mit Einschränkungen:
  - `docker compose up -d es01 kibana fleet-server` funktioniert. Der erste Lauf von `fleet-server-bootstrap` brach mit `exit 2` ab (Kibana war "healthy", aber Fleet/Paketregistry noch nicht bereit); der zweite Lauf von `docker compose up -d fleet-server` war erfolgreich. Beleg: `docker compose logs fleet-server-bootstrap`. -> T1a: Bootstrap-Skript mit Retry/Wartelogik absichern.
  - Im Testlauf war Docker Hub nicht erreichbar (`docker pull python:3.13-alpine` -> Timeout), daher ließ sich `loggen` nicht als Container bauen. Der Generator wurde stattdessen auf dem Host gestartet: `cd generator && LOGGEN_OUT=../data/generated python3 -I loggen.py live --profile alerting --rate 10`. Der Container-Weg wurde NICHT getestet.
  - `ENV/.env` existierte bereits und ist identisch mit `env.example`.
  - Das Skript `bootstrap-fleet-server-policy.sh` läuft auf einem macOS-Host nur mit `bash`, nicht mit `sh` (dort interpretiert `echo` Backslash-Sequenzen und `jq` bricht ab). Im Alpine-Container kein Problem.
  - `data/generated/` enthielt noch Altdaten (Stand 08.10.2026, ca. 115 MB). Der Agent liest beim ersten Start die komplette Datei (64 000 Dokumente in Sekunden, Zeitstempel = Einlesezeit, da noch nicht geparst). -> T1a: `data/generated/` beim Start leeren oder Generator vorher laufen lassen.

### 2. Paket Custom Logs (Filestream) - ja
- Befehl: `kb "localhost:5601/api/fleet/epm/packages?prerelease=false"`
- Paketname `filestream`, Titel **Custom Logs (Filestream)**, Version **2.5.1** (Policy-Template `filestream`, Input `filestream`). Das ältere Paket `log` ("Custom Logs (Deprecated)", 2.4.4) NICHT verwenden.
- Installation: `kb -X POST localhost:5601/api/fleet/epm/packages/filestream/2.5.1 -d '{"force":true}'` (wird sonst beim Anlegen der Integration installiert).
- Variablen (Auswahl): `paths`, `data_stream.dataset` (Default `filestream.generic`), `pipeline`, `parsers`, `exclude_files`, `tags`, `processors`, `use_logs_stream` (Standard aus; "logs.ecs"/Wired Streams, in der Übung NICHT aktivieren).
- Anlegen per API (Stream-Schlüssel ist `filestream.filestream`, nicht `filestream.generic`):
  ```
  kb -X POST localhost:5601/api/fleet/package_policies -d '{"name":"...","namespace":"default",
    "policy_ids":["<policy-id>"],"package":{"name":"filestream","version":"2.5.1"},
    "inputs":{"filestream-filestream":{"enabled":true,"streams":{"filestream.filestream":{"enabled":true,
      "vars":{"paths":["/var/log/schulung/apache-access.log"],"data_stream.dataset":"schulung.apache"}}}}}}'
  ```
- **Data Stream bei dataset `schulung.apache`: `logs-schulung.apache-default`** (bestätigt: `GET _data_stream/logs-schulung.*`, Template `logs-schulung.apache`, ILM `logs@lifecycle`). Hinweis: in der gespeicherten Package Policy steht weiterhin `filestream.filestream`; wirksam ist der Wert der Variable (sichtbar in `GET /api/fleet/agent_policies/<id>/full`).
- Agent Policies bekommen per API eine UUID als ID, außer man gibt `"id"` mit (z. B. `"id":"schulung-logs"`; nicht getestet, Bootstrap-Skripte nutzen das bereits).

### 3. Ruft die Default-Pipeline `logs-schulung.apache@custom` auf? - **ja**
- Fleet legt die Pipeline `logs-schulung.apache-2.5.1` als `default_pipeline` an. Sie ruft nacheinander (alle `ignore_missing_pipeline: true`): `global@custom`, `logs@custom`, `logs-filestream.integration@custom`, **`logs-schulung.apache@custom`**. Beleg: `es /_ingest/pipeline/logs-schulung.apache-2.5.1`.
- Test: Pipeline `logs-schulung.apache@custom` (nur `set` -> `labels.spike`) per `PUT _ingest/pipeline` angelegt (nach dem Anlegen der Integration, vor den ersten Dokumenten); alle neuen Dokumente enthielten `labels.spike: custom-pipeline-called`. Die Pipeline wirkt sofort, kein Rollover nötig.
- Der Ausweichweg `index.final_pipeline` über Component Template ist nicht nötig. Das `@custom`-Component-Template (`logs-schulung.apache@custom`) wird von Fleet NICHT angelegt (steht aber in `ignore_missing_component_templates`); die Pipeline ist der Hook, nicht das Template.
- Zusätzlich verfügbar: `logs-filestream.integration@custom` (gilt für alle Filestream-Datasets).

### 4. Failure Store - ja
- **Standardmäßig aktiv für `logs-*-*`** über die Komponente `logs@settings` (`data_stream_options.failure_store.enabled: true`); Doku bestätigt dies ab 9.2. Beleg: `es /_data_stream/logs-schulung.apache-default/_options` -> `{"failure_store":{"enabled":true}}`. Der Cluster-Default `data_streams.failure_store.enabled` ist `[]`.
- Aktivierung pro Data Stream: `es /_data_stream/<name>/_options -XPUT -d '{"failure_store":{"enabled":true}}'` (ebenso `false`; getestet, danach schlägt ein Dokument mit Pipeline-Fehler direkt mit HTTP 400 fehl).
- Aktivierung per Template: `"template":{"data_stream_options":{"failure_store":{"enabled":true}}}` im Index Template (getestet mit `spike-fs-*`; Dokument mit Mapping-Fehler -> Antwort `"failure_store":"used"`).
- Abfrage `_search`: `GET <ds>::failures/_search` (Felder `error.type`, `error.message`, `error.pipeline`, `error.processor_type`, `document.id`, `document.index`, `document.source`). Parameter `?failure_store=only` gibt es NICHT. Frisch geschriebene Fehler erst nach `POST <ds>::failures/_refresh` oder kurzer Wartezeit sichtbar.
- Abfrage ES|QL: `POST _query` mit `FROM logs-spike.failtest-default::failures | KEEP error.type, error.pipeline | LIMIT 5` funktioniert. Einschränkungen: `document.source.*` ist nicht als Spalte ansprechbar (`Unknown column [document.source.message]`); Muster ohne Treffer (`FROM logs-schulung.*::failures | STATS ... BY error.type`) liefern `Unknown column [error.type]`, solange noch kein Fehler existiert. Das Originaldokument daher per `_search` zeigen.
- Pipeline-Fehler (Test: `grok` ohne Treffer) landet im Failure Store mit `error.pipeline: spike-fail`, `error.processor_type: grok`.

### 5. `reroute` in `@custom` - **ja**
- Pipeline `logs-schulung.apache@custom`: `{"reroute":{"if":"ctx.message != null && ctx.message.contains(\" 404 \")","dataset":"schulung.apache_errors"}}`.
- Ergebnis: Dokumente landeten in `logs-schulung.apache_errors-default` (86 Treffer nach 30 s, `data_stream.dataset: schulung.apache_errors`). Der Ziel-Data-Stream wurde automatisch aus dem Standard-Template `logs` (`logs-*-*`) angelegt; **kein eigenes Template und keine zusätzlichen Rechte nötig** (die API-Key-Rechte des Agents für dynamische Datasets reichen).
- Hinweis: Prozessoren nach `reroute` in derselben Pipeline laufen weiter (das `set` vor dem reroute war im Zieldokument vorhanden). Im Ziel-Stream gilt die Default-Pipeline des Ziel-Templates (hier keine Integration-Pipeline, also keine Apache-Parser). Der Ziel-Data-Stream hat das Failure Store ebenfalls aktiv.

### 6. ES|QL
- **LOOKUP JOIN mit `index.mode: lookup` - ja.** Testindex: `PUT spike-lookup-http-status {"settings":{"index.mode":"lookup"},"mappings":{...}}`, Abfrage:
  `FROM logs-schulung.apache_errors-default | EVAL http.response.status_code = 404 | LOOKUP JOIN spike-lookup-http-status ON http.response.status_code | STATS c=COUNT(*) BY status_text` -> `[[92,"Not Found"]]`. Join-Feld muss in beiden Indizes denselben Namen und kompatiblen Typ haben (links ggf. per `EVAL` erzeugen; `ip` gegen `ip` getestet mit `TO_IP(...)`).
- **ES|QL im Rule-Typ "Elasticsearch query" - ja.** Rule-Typ `.es-query` (Name "Elasticsearch query", `minimum_license_required: basic`), per Kibana API angelegt:
  `kb -X POST localhost:5601/api/alerting/rule -d '{"name":"...","rule_type_id":".es-query","consumer":"stackAlerts","schedule":{"interval":"1m"},"params":{"searchType":"esqlQuery","esqlQuery":{"esql":"FROM logs-schulung.apache-default | WHERE @timestamp > NOW() - 5 minutes | STATS c = COUNT(*) | WHERE c > 10"},"timeField":"@timestamp","size":100,"threshold":[0],"thresholdComparator":">","timeWindowSize":5,"timeWindowUnit":"m","excludeHitsFromPreviousRun":false,"aggType":"count","groupBy":"all","termSize":5},"actions":[]}'`
  Rule lief erfolgreich (`last_run.outcome: succeeded`). Hinweis: Eine ES|QL-Rule meldet pro Zeile des Ergebnisses; die Bedingung gehört per `WHERE` in die Abfrage.
- **ES|QL-Controls in Dashboards - nur teilweise belegt.** In der Kibana-9.5.5-Installation (Plugin `controls`) heißt das Element **"Variable control"**; ES|QL-Variablen (`?name`, `??feld`) werden über dieses Element in Dashboards und Discover genutzt. Nicht über die API geprüft, UI-Test offen (siehe T2d: im UI verifizieren).
- Zusätzlich im 9.5.5-Feature-Set sichtbar: `alerting_v2_rules` (neue Alerting-Variante, "Create ES|QL" in Discover). Für die Schulung nicht verwendet; Beobachtung für T2f.

### 7. UI-Namen in 9.5 (belegt über Kibana-Feature-Liste `GET /api/features` und die im Kibana-Image enthaltenen UI-Texte, nicht über die Oberfläche)
- **Discover Session** (nicht "Saved search"): Texte "Discover session", "Save Discover session", "Open Discover session", "Untitled Discover session". Feature-ID `discover_v2`.
- **Dashboard Sections**: im Dashboard-Plugin heißt das Element **"Collapsible section"** (Standardtitel "New collapsible section", Aktionen "Edit section title", "Delete section", "Move section"). In der Schulung "Abschnitt (Collapsible section)" verwenden.
- **Ingest-Pipeline-Editor**: Texte "Add documents", "Test pipeline", "Run the pipeline" (Stack Management > Ingest Pipelines).
- **Maintenance Windows**: Feature `maintenanceWindow`, UI-Text "Maintenance Windows" / "Create maintenance window"; API `GET /api/maintenance_window/_find` antwortet.
- **Cases**: Feature `generalCasesV3` ("Cases"); API `GET /api/cases/_find` antwortet.
- Kibana-Doku-Links: nur unter `https://www.elastic.co/docs/...` verwenden.

### 8. Elastic-Agent-Container ad hoc - ja, **ca. 25 Sekunden bis zu den ersten Dokumenten** (Ziel < 3 Min.)
- Befehl (Netzwerk des Compose-Projekts, Name `modellagenten_default`, Dienstname `fleet-server`):
  ```
  docker run -d --name spike-agent --network modellagenten_default \
    -e FLEET_ENROLL=1 -e FLEET_URL=http://fleet-server:8220 \
    -e FLEET_ENROLLMENT_TOKEN=<token> -e FLEET_INSECURE=true \
    -v $PWD/data/generated:/var/log/schulung:ro \
    docker.elastic.co/elastic-agent/elastic-agent:9.5.5
  ```
  Start 14:00:17 (lokale Zeit), erste Dokumente 14:00:41 (Image war bereits lokal vorhanden).
- Nötige Variablen: `FLEET_ENROLL=1`, `FLEET_URL`, `FLEET_ENROLLMENT_TOKEN`, `FLEET_INSECURE=true` (Fleet Server spricht HTTP bzw. ohne gültiges Zertifikat). Keine CA nötig, weil kein TLS verwendet wird. Der Container braucht kein `user: "0"` für das Lesen der Dateien (`:ro`-Mount genügte).
- Enrollment-Token der Policy: `kb localhost:5601/api/fleet/enrollment_api_keys` (`policy_id` filtern, `api_key` nehmen); Kibana legt für jede neue Policy automatisch einen Default-Token an.
- Der Agent meldet sich als `filebeat`-Typ (`agent.type: filebeat`), Hostname = Container-ID (`--hostname` setzen, wenn ein sprechender Name gewünscht ist).

### 9. Lizenzstufen
Die Subscription-Seite `https://www.elastic.co/subscriptions` ist per Textabruf nicht auswertbar (Haken-Spalten gehen verloren). Ausdrücklich belegt: "Alerting rules based on anomaly detection or SLOs are only available on Platinum and Enterprise tiers." Weitere Angaben stützen sich auf die API/Doku (siehe Tabelle) und sind mit `TODO prüfen` markiert, wo nur indirekt belegt. Der Test lief unter Trial-Lizenz, Basic wurde nicht eingestellt.

## Festgelegte Namen (nur Abweichungen/Ergänzungen zu Abschnitt 2)

| Thema | Festlegung |
|---|---|
| Paket | `filestream` v2.5.1, Titel "Custom Logs (Filestream)" (nicht `log`) |
| API-Schlüssel Package Policy | Input `filestream-filestream`, Stream `filestream.filestream`; Variablen `paths`, `data_stream.dataset` |
| Data Stream | `logs-schulung.apache-default` (wie Abschnitt 2, bestätigt) |
| Pipeline-Hook | `logs-schulung.apache@custom` wird direkt von Fleet aufgerufen (Abschnitt 2 bestätigt); Zusatz-Hook `logs-filestream.integration@custom` |
| Reroute-Ziel | `logs-schulung.apache_errors-default` über `reroute` mit `dataset: schulung.apache_errors`, kein Template nötig |
| Failure Store | für `logs-*-*` standardmäßig aktiv (kein Setup nötig); Abfrage `<ds>::failures` |
| Agent Policy | `schulung-logs` als **Policy-ID mitgeben** (`"id":"schulung-logs"`), sonst UUID |
| UI-Begriffe | "Discover session", "Collapsible section", "Variable control" (ES\|QL-Controls), "Add documents"/"Test pipeline" |
| Agent-Container (ad hoc) | Netzwerk `modellagenten_default` (Compose-Projektname `modellagenten`, Datei `docker-compose.yml`: `name: "modellagenten"`) |

Keine Änderung der Bezeichner aus Abschnitt 2, nur Ergänzungen.

## Auswirkungen auf Tasks

| Task | Was ist anders |
|---|---|
| T1a | Bootstrap: Fleet-Bereitschaft vor dem ersten Aufruf abwarten (erster Lauf scheiterte mit exit 2). `loggen` benötigt zur Bauzeit Docker Hub (`python:3.13-alpine`); für Air-gapped/VM Image vorab bereitstellen oder vorbauen (siehe T1c). `data/generated/` vor dem Kursstart leeren (Altdaten werden vom Agent komplett eingelesen). Policy mit `"id":"schulung-logs"` anlegen. Profil `schulung` fehlt noch (nur `alerting`, `columnar-demo`, `formats-showcase`). Filebeat/Logstash laufen aktuell im Standardstart mit (Profil `legacy` folgt). |
| T1c | Container-Image `python:3.13-alpine` und `alpine` werden beim Start gezogen (`apk add`) - für Offline-Betrieb relevant. Fleet-Paket `filestream` 2.5.1 muss in die mitgelieferten Pakete (`fleet-packages/`) aufgenommen werden, sonst fehlt die Integration ohne Registry-Zugang. |
| T2a | Paket `filestream`, Namen und Beispiel-API siehe Punkt 2/8. Erste Daten nach ca. 25 s. Daten sind in Ü02 noch ungeparst (nur `message`). Anmerkung: Altdaten im Log haben ältere Zeitstempel erst nach Ü04 (date-Prozessor). |
| T2b | `logs-schulung.apache@custom` wird direkt aufgerufen (kein `final_pipeline` nötig). `reroute` ohne Template-Anlage möglich. Failure Store ist Standard; `error.type`/`error.pipeline` per ES\|QL, Originaldokument per `_search`. Lizenz: siehe Tabelle. |
| T2c | `LOOKUP JOIN` funktioniert mit `index.mode: lookup`; Join-Feld in beiden Indizes gleich benennen (`source.ip`, `http.response.status_code`), links ggf. per `EVAL` setzen. Discover-Begriff "Discover session". |
| T2d | Dashboard-Abschnitt = "Collapsible section"; ES\|QL-Controls = "Variable control" (UI-Test nötig). |
| T2f | Rule-Typ `.es-query` mit `searchType: esqlQuery` per API getestet (Beispiel oben). Maintenance Windows und Cases verfügbar. |
| T2e | Fleet-Paket-Version `filestream` 2.5.1; Apache-Integration im Kibana-Katalog vorhanden (nicht getestet). |

## Lizenztabelle

| Funktion | Stufe | Beleg / Status |
|---|---|---|
| Elastic Agent, Fleet, Fleet Server | Basic | Paket `fleet_server` liefert `conditions.elastic.subscription: basic`; Paket `filestream` ohne Einschränkung. |
| Ingest Pipelines (inkl. `reroute`, `grok`, `geoip`) | Trial | Ingestion pipeline management
braucht die Trial Lizenz |
| Failure Store | Basic (kein Tier in der Doku genannt) | Doku-Seite nennt nur Privilegien `read_failure_store`/`manage_failure_store`; Test unter Trial. |
| ES\|QL, `LOOKUP JOIN` | Basic | Subscription-Seite führt "ES\|QL" und "ES\|QL Lookup Joins" auf. |
| Rule-Typ "Elasticsearch query" (auch ES\|QL) | Basic | Kibana API: `minimum_license_required: basic`. |
| Maintenance Windows, Cases | Trial |  |
| Machine Learning (Anomaly Detection), Alerting-Rules auf ML | **Platinum** (Enterprise), im Trial verfügbar | Subscription-Seite: "Alerting rules based on anomaly detection or SLOs are only available on Platinum and Enterprise tiers." |
| Trial-Lizenz | 30 Tage | `xpack.license.self_generated.type=trial` in `.env` |

## Punkt 10: Aufräumen
- Entfernt: Agent-Container `spike-agent`, Agent in Fleet, Package Policy, Agent Policy `spike-test`, Rule `spike-esql-rule`, Data Streams `logs-schulung.*`, `logs-spike.*`, `spike-fs-*`, Index Template `spike-fs`, Lookup-Indizes `spike-lookup-*`, Pipeline `spike-fail`, `logs-schulung.apache@custom`, die von Fleet angelegten Objekte `logs-schulung.apache` (Template), `logs-schulung.apache@package`, `logs-schulung.apache-2.5.1`.
- Bleibt: Fleet-Paket `filestream` 2.5.1 (installiert), laufender Stack (es01, kibana, fleet-server). Der lokale Generator-Prozess wurde beendet; `data/generated/` enthält jetzt zusätzlich Live-Daten (gitignored).
