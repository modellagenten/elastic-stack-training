# Elastic Stack Schulungsumgebung

Eine vollständige Elastic-Stack-Umgebung für den eigenen Rechner, gestartet mit einem einzigen Befehl. Sie ist die Arbeitsgrundlage für das [Elastic Stack Training von modellagenten](https://www.modellagenten.de/trainings/elastic-stack-training). Sie eignet sich aber auch für alle, die Elasticsearch, Kibana, Logstash, Beats und Fleet praktisch ausprobieren möchten.

Nach dem Start stehen bereit:

- **Elasticsearch** als 1-Node-Cluster mit aktivierter Security und Trial-Lizenz (mit Profil `cluster` drei Nodes)
- **Kibana** mit vorkonfiguriertem Fleet
- **Fleet Server** inklusive APM-Endpunkt
- **Elastic Agent**, der Elasticsearch und Kibana per Integration überwacht (Logs und Metriken)
- **Log-Generator** `loggen`, der ständig Live-Daten (Apache, Nginx, Syslog, Auth, Firewall, Java) erzeugt, dazu Störungsszenarien per Skript
- **Lookup-Indizes** für ES|QL `LOOKUP JOIN` (IP-Standorte, HTTP-Status)
- **Beispieldaten** (Apache, Syslog, JBoss, Java-Stacktraces)
- Optional über Compose-Profile: ein **Übungs-Agent** (`uebung`, `trainer`) sowie **Filebeat** und **Logstash** für klassische Log-Pipelines (`legacy`)

## Voraussetzungen

- [Docker Desktop](https://docs.docker.com/get-docker/) oder Docker Engine mit Docker Compose v2 (`docker compose version`)
- Mindestens **8 GB RAM** für Docker (Elasticsearch ist standardmäßig auf 8 GB begrenzt, siehe `MEM_LIMIT`)
- Rund 10 GB freier Speicherplatz für Images und Daten
- Freie Ports: `9200`, `5601`, `8220`, `8200` (das Profil `legacy` belegt zusätzliche Ports, siehe [Profil `legacy`](#profil-legacy-filebeat-und-logstash))
- Unter Linux zusätzlich: `sudo sysctl -w vm.max_map_count=262144` ([Hintergrund](https://www.elastic.co/docs/deploy-manage/deploy/self-managed/install-elasticsearch-docker-prod#_set_vm_max_map_count_to_at_least_262144))

## Schnellstart

```bash
# 1. Konfiguration anlegen (falls noch keine .env existiert)
cp env.example .env

# 2. Umgebung starten
docker compose up -d

# 3. Fortschritt verfolgen
docker compose ps -a
```

Der erste Start dauert je nach Internetverbindung 5 bis 10 Minuten, weil alle Images geladen werden. Danach ist die Umgebung in etwa 2 Minuten oben.

Anschließend öffnen Sie Kibana unter [http://localhost:5601](http://localhost:5601) und melden sich mit `elastic` / `elastic1234` an.

## Zugänge

| Dienst | URL | Benutzer | Passwort |
|---|---|---|---|
| Kibana | http://localhost:5601 | `elastic` | `elastic1234` |
| Elasticsearch | http://localhost:9200 | `elastic` | `elastic1234` |
| Fleet Server | http://localhost:8220 | - | - |
| APM Server | http://localhost:8200 | - | - |

Logstash (Beats-Input und Monitoring API) gibt es nur mit dem Profil `legacy`, siehe [Profil `legacy`](#profil-legacy-filebeat-und-logstash).

Die Passwörter stammen aus der `.env`. Wenn Sie `KIBANA_PASSWORD` ändern, passen Sie auch `elasticsearch.password` in `configs/kibana/kibana.yml` an.

## Was beim Start passiert

Die Dienste starten in einer festen Reihenfolge. Einmalige Setup-Container erledigen die Konfiguration automatisch und beenden sich danach mit `Exited (0)`. Das ist so gewollt.

1. `setup` setzt das Passwort für den Benutzer `kibana_system`.
2. `es01` (Elasticsearch) und `kibana` starten.
3. `fleet-server-bootstrap` legt die Fleet-Server-Policy an.
4. `fleet-server` registriert sich bei Kibana.
5. `fleet-policy-setup` erstellt die Policy `elasticsearch-kibana` mit den Integrationen für Elasticsearch und Kibana.
6. `fleet-token-fetcher` holt den Enrollment-Token für diese Policy.
7. `elastic-agent-monitoring` registriert sich mit dem Token und sammelt Logs und Metriken von Elasticsearch und Kibana.
8. `update-component-template` passt das Component Template für das Stack Monitoring an.
9. `auth-log-setup` legt die Ingest Pipeline `logs-schulung.auth@custom` und die Integration `auth-eigenbau` an der Policy `elasticsearch-kibana` an. `elastic-agent-monitoring` liest damit `data/generated/auth.log` geparst nach `logs-schulung.auth-default` (Basis für Übung 7).
10. `lookup-setup` legt die Lookup-Indizes `lookup-ip-standorte` und `lookup-http-status` an (siehe [Lookup-Indizes](#lookup-indizes)).
11. `loggen` läuft von Anfang an und schreibt Live-Daten nach `data/generated/` (siehe [Log-Generator](#log-generator-für-live-daten)).

Die Dienste `agent-uebung`, `agent-uebung-auto`, `filebeat` und `logstash` starten nicht von selbst. Sie gehören zu Profilen (siehe [Compose-Profile](#compose-profile)).

Prüfen, ob alles läuft:

```bash
curl -u elastic:elastic1234 "http://localhost:9200/_cluster/health?pretty"
docker compose exec elastic-agent-monitoring elastic-agent status
```

In Kibana sehen Sie unter **Management > Fleet** zwei gesunde Agents, unter **Stack Monitoring** den Cluster und in **Discover** die Data Streams `logs-elasticsearch.server-default` und `logs-kibana.log-default`.

## Verzeichnisstruktur

```
.
├── docker-compose.yml            # Alle Dienste der Umgebung
├── docker-compose.airgapped.yml  # Ergänzung für Betrieb ohne Internet
├── env.example                   # Vorlage für die .env
├── configs/                      # Konfiguration für Elasticsearch, Kibana, Filebeat, Logstash
├── data/                         # Beispieldaten, in Filebeat, Logstash und Agent unter /var/log/data eingebunden
│   ├── generated/                # Live-Logs des Generators (im Übungs-Agent unter /var/log/schulung)
│   └── lookups/                  # Daten für die Lookup-Indizes (NDJSON)
├── fleet-packages/               # Integrationspakete für den Offline-Betrieb
├── generator/                    # Log-Generator (loggen)
└── scripts/                      # Setup-Skripte für Fleet und Demos
```

## Beispieldaten

Alle Dateien aus `data/` sind in Filebeat, Logstash (Profil `legacy`) und im Monitoring-Agent unter `/var/log/data` eingebunden (nur lesend). Neue Dateien, die Sie dort ablegen, sind sofort in den Containern sichtbar.

| Datei | Inhalt |
|---|---|
| `apache_logs` | ca. 10.000 Apache Access Logs |
| `syslog-sample.log`, `syslog.1`, `syslog.2` | Linux-Syslog |
| `jboss-standard.log`, `jboss-json.log` | JBoss-Logs, klassisch und als JSON |
| `java_exception.log` | Mehrzeilige Java-Stacktraces |
| `logstash-tutorial-dataset.log` | Datensatz aus dem Logstash-Tutorial |

## Compose-Profile

Der Standardstart (`docker compose up -d`) startet keine Dienste mit Profil. Profile schalten zusätzliche Dienste hinzu:

| Profil | Dienste | Zweck |
|---|---|---|
| (keins) | `setup`, `es01`, `kibana`, `fleet-server-bootstrap`, `fleet-server`, `update-component-template`, `fleet-policy-setup`, `auth-log-setup`, `fleet-token-fetcher`, `elastic-agent-monitoring`, `lookup-setup`, `loggen` | Standardumgebung |
| `uebung` | `agent-uebung` | Agent der Teilnehmenden für Übung 2 |
| `trainer` | `agent-uebung-auto` | Fallback: Agent holt sich den Token selbst |
| `legacy` | `filebeat`, `logstash` | klassische Pipeline, nicht Teil der Standard-Übungen |
| `cluster` | `es02`, `es03` | zwei zusätzliche Elasticsearch-Data-Nodes (Shard-Verteilung, Replikas, Ausfall) |

Ein Profil starten Sie mit `docker compose --profile <name> up -d <dienst>`.

## Log-Generator für Live-Daten

Für Alerting, Dashboards und ES|QL-Übungen braucht man Daten mit aktuellem Zeitstempel. Der Dienst `loggen` läuft im Standardstart und schreibt kontinuierlich Logs nach `data/generated/`. Der Übungs-Agent sieht das Verzeichnis unter `/var/log/schulung`.

| Datei | Inhalt |
|---|---|
| `apache-access.log` | Apache Access Log (Combined Format), ca. 10 Zeilen pro Sekunde |
| `nginx-access.json` | Nginx Access Log als JSON |
| `syslog.log` | Linux-Syslog |
| `auth.log` | SSH- und sudo-Anmeldungen |
| `firewall-kv.log` | Firewall-Ereignisse als `key=value` |
| `app-java.log` | Java-Anwendungslog mit mehrzeiligen Stacktraces |

Das Profil `schulung` (`generator/profiles/schulung.json`) legt Dateien, Mengenverhältnisse und die 400 simulierten Clients fest. Die Steuerung erfolgt über die `.env`:

| Variable | Standard | Bedeutung |
|---|---|---|
| `LOGGEN_PROFILE` | `schulung` | Profil aus `generator/profiles/*.json` |
| `LOGGEN_RATE` | `30` | Ereignisse pro Sekunde über alle Dateien, davon ca. ein Drittel Apache |
| `LOGGEN_SEED` | `42` | Startwert für reproduzierbare Client-IPs |

Rate ändern, zum Beispiel auf 60 Ereignisse pro Sekunde:

```bash
# in .env: LOGGEN_RATE=60
docker compose up -d loggen     # legt den Container mit der neuen Rate neu an
```

Hinweise:

- Beim **Anlegen** des Containers `loggen` werden alte Dateien in `data/generated/` geleert. Ein `docker restart loggen` leert nichts, ein `docker compose down` mit anschließendem `up` schon (und ebenso `up -d loggen` nach einer Änderung der `.env`).
- Die Lookup-Datei `data/lookups/ip-standorte.ndjson` passt zu **Seed 42 und 400 Clients**. Ändern Sie `LOGGEN_SEED` oder die Client-Zahl im Profil, passen die IP-Adressen nicht mehr zu den Lookup-Einträgen, und `LOOKUP JOIN` liefert `null`.

### Störungsszenarien

Mit `scripts/scenario.sh` spielen Sie ein Szenario in den laufenden Generator ein:

```bash
scripts/scenario.sh brute-force 5m     # viele fehlgeschlagene SSH-Logins von einer IP (auth.log)
scripts/scenario.sh error-wave 5m      # HTTP-5xx (apache-access.log) und Exceptions (app-java.log)
scripts/scenario.sh traffic-spike 3m   # ca. 10-fache Request-Rate (apache-access.log)
```

Die Dauer ist optional (Standard `5m`). Das Skript wartet bis zum Ende des Szenarios. Ohne oder mit ungültigem Argument zeigt es eine Hilfe und beendet sich mit Fehlercode 2. Weitere Szenarien des Generators (`error-spike`, `latency-degradation`, `host-silent`, `disk-full`, `oom`, `new-user-agent`, `rare-process`) starten Sie direkt:

```bash
docker compose exec loggen python loggen.py scenario --list        # alle Szenarien anzeigen
docker compose exec loggen python loggen.py scenario error-spike --duration 10m
docker compose exec loggen python loggen.py scenario --status
```

## Lookup-Indizes

Für ES|QL `LOOKUP JOIN` legt der Einmal-Container `lookup-setup` beim Start zwei Indizes mit `index.mode: lookup` an. Die Daten stammen aus `data/lookups/`. Der Container ist idempotent: Ein erneuter Lauf überschreibt die Dokumente und legt nichts doppelt an.

| Index | Join-Feld | Weitere Felder | Dokumente |
|---|---|---|---|
| `lookup-ip-standorte` | `source.ip` | `standort.name`, `standort.land`, `netz.typ` | 400 |
| `lookup-http-status` | `http.response.status_code` | `status.text`, `status.klasse` | 19 |

Prüfen:

```bash
curl -u elastic:elastic1234 "http://localhost:9200/lookup-http-status/_count?pretty"
```

## Übungs-Agent (Profil `uebung`)

In Übung 2 legen Teilnehmende in Kibana die Agent Policy `schulung-logs` an, kopieren deren Enrollment Token und starten damit einen eigenen Elastic Agent. Der Agent liest `data/generated/` unter `/var/log/schulung`.

1. Token der Policy `schulung-logs` in Kibana kopieren (**Management > Fleet > Enrollment tokens**).
2. Token in die `.env` eintragen: `FLEET_ENROLLMENT_TOKEN=<token>`
3. Agent starten:

```bash
docker compose --profile uebung up -d agent-uebung
```

In **Management > Fleet > Agents** erscheint der Agent `agent-uebung` nach wenigen Sekunden als `Healthy`. Der Agent speichert seinen Zustand im Volume `agent-uebung-data`.

## Fallback für den Trainer (Profil `trainer`)

Der Dienst `agent-uebung-auto` ersetzt die Schritte 1 bis 3, wenn Teilnehmende nicht weiterkommen oder die Übung übersprungen wird. Er holt sich den Enrollment Token der Policy `schulung-logs` selbst, ein Eintrag in der `.env` ist nicht nötig. Existiert die Policy noch nicht, versucht er es alle 10 Sekunden erneut (Meldung im Log, `docker compose logs agent-uebung-auto`) und startet den Agent, sobald die Policy angelegt ist. Die Policy muss also in Übung 2 oder vom Trainer angelegt werden.

```bash
docker compose --profile trainer up -d agent-uebung-auto
```

Starten Sie nicht `agent-uebung` und `agent-uebung-auto` gleichzeitig, beide registrieren sich unter dem Hostnamen `agent-uebung`.

## Profil `legacy` (Filebeat und Logstash)

Filebeat und Logstash gehören nicht mehr zu den Standard-Übungen und starten nur auf Anfrage. Ihre Konfiguration liegt weiter in `configs/filebeat` und `configs/logstash`.

```bash
docker compose --profile legacy up -d filebeat logstash
```

Nur mit diesem Profil sind folgende Ports belegt (anpassbar mit `LOGSTASH_PORT` und `LOGSTASH_MONITOR_PORT` in der `.env`):

| Dienst | Port | Zweck |
|---|---|---|
| `logstash` | 5044 | Beats-Input |
| `logstash` | 9600 | Monitoring API |

## Profil `cluster` (drei Elasticsearch-Nodes)

Das Profil `cluster` erweitert `es01` um die Nodes `es02` und `es03`. Damit lassen sich Shard-Verteilung, Replikas und der Ausfall eines Nodes zeigen.

```bash
docker compose --profile cluster up -d es02 es03
```

- `es01` bleibt der einzige Master-Node. `es02` und `es03` sind reine Data- und Ingest-Nodes (`node.roles=data,ingest`). Deshalb bleibt der Cluster auch dann funktionsfähig, wenn die beiden Nodes wieder gestoppt werden (`docker compose stop es02 es03`). Liegen dabei Shards ohne Replika auf `es02` oder `es03`, wird der Cluster rot, bis die Nodes wieder laufen.
- Die zusätzlichen Nodes haben keinen Port auf dem Host. Alle Anfragen laufen weiter über `es01` (Port 9200), z. B. `GET _cat/nodes?v` und `GET _cat/shards?v`.
- Speicher pro zusätzlichem Node: `ES_EXTRA_MEM_LIMIT` in der `.env` (Standard 2 GB).
- Die Nodes sprechen untereinander per TLS (Transport-Schicht). Die Zertifikate erzeugt der Dienst `setup` beim ersten Start im Volume `certs`. Die HTTP-Schnittstelle bleibt unverschlüsselt.

## Betrieb ohne Internet (Air-Gapped)

Kibana lädt Integrationen standardmäßig aus der Elastic Package Registry. In Schulungsräumen mit eingeschränktem Netz verwenden Sie die mitgelieferten Pakete aus `fleet-packages/`:

```bash
docker compose -f docker-compose.yml -f docker-compose.airgapped.yml up -d
```

Die Docker-Images müssen in diesem Fall vorab geladen sein (`docker compose pull`).

## Nützliche Befehle

```bash
docker compose logs -f kibana                   # Logs eines Dienstes verfolgen
docker compose restart kibana                   # Dienst nach Konfigurationsänderung neu starten
docker compose stop                             # Umgebung anhalten, Daten bleiben erhalten
docker compose up -d                            # Umgebung wieder starten
docker compose down -v                          # Alles entfernen, inklusive aller Daten (Neustart bei null)
```

## Fehlerbehebung

**Elasticsearch startet nicht oder beendet sich sofort**
Meist fehlt Arbeitsspeicher. Erhöhen Sie den Speicher in Docker Desktop oder reduzieren Sie `MEM_LIMIT` in der `.env` (zum Beispiel auf `4294967296` für 4 GB). Unter Linux prüfen Sie zusätzlich `vm.max_map_count`.

**Kibana zeigt "Kibana server is not ready yet"**
Kibana braucht nach Elasticsearch noch ein bis zwei Minuten. Prüfen Sie den Status mit `docker compose logs -f kibana`.

**Ein Setup-Container ist mit einem Fehler beendet**
Die Ausgabe zeigt die Ursache, zum Beispiel:

```bash
docker compose logs fleet-server-bootstrap fleet-policy-setup fleet-token-fetcher
```

Erscheint der Hinweis, dass ein Paket nicht abrufbar ist, fehlt der Zugriff auf `epr.elastic.co`. Nutzen Sie dann den [Air-Gapped-Modus](#betrieb-ohne-internet-air-gapped).

**Der Monitoring-Agent registriert sich nicht**
Nach einem `docker compose down` ohne `-v` kann ein veralteter Token oder Agent-Zustand übrig bleiben. Ein sauberer Neustart hilft:

```bash
docker compose down -v
docker compose up -d
```

**Port bereits belegt**
Passen Sie `ES_PORT`, `KIBANA_PORT` oder `FLEET_PORT` in der `.env` an (mit Profil `legacy` zusätzlich `LOGSTASH_PORT` und `LOGSTASH_MONITOR_PORT`).

## Hinweis zur Sicherheit

Diese Umgebung ist für Schulung und lokale Experimente gebaut: feste Passwörter, kein TLS, Single Node, keine Replikas. Für den produktiven Betrieb gelten andere Regeln. Genau darum geht es im Trainingsmodul "Best Practices für Produktion und Skalierung".

## Das Training zur Umgebung

Eine laufende Umgebung ist der erste Schritt. Richtig wertvoll wird sie, wenn Ihr Team weiß, wie man daraus ein verlässliches Logging- und Monitoring-System macht.

Im **[Elastic Stack Training von modellagenten](https://www.modellagenten.de/trainings/elastic-stack-training)** lernen Sie in drei Tagen praxisnah:

- Daten mit **Elastic Agent, Ingest Pipelines, Filebeat, Logstash und OpenTelemetry** zuverlässig einzulesen und zu transformieren
- **Fleet** für die zentrale Verwaltung von Agents und Integrationen einzusetzen
- Daten in **Kibana** mit Discover, ES|QL, Lens und Dashboards zu analysieren
- **Alerting**, Stack Monitoring und APM für proaktives Monitoring aufzusetzen
- Cluster **produktionsreif** zu betreiben: Security, Index Lifecycle, Hochverfügbarkeit und Performance

Was das Training auszeichnet:

- **Hands-on statt Folienschlacht:** Jede Einheit endet in einer Übung in genau dieser Umgebung.
- **Ihre Logs, Ihre Fragen:** Als In-House-Schulung passen wir die Inhalte an Ihre Datenquellen an, ob Syslog, Windows Events, Webserver, Datenbanken oder Container.
- **Erfahrung aus der Praxis:** Trainer Uli Zellbeck ist zertifizierter Elastic Engineer und baut seit über 10 Jahren Such-, Logging- und Monitoring-Lösungen mit Elasticsearch auf.
- **Flexibel:** vor Ort in Köln, bei Ihnen im Haus oder remote, für Einsteiger und Fortgeschrittene.

Termine für offene Schulungen und Konditionen für In-House-Trainings finden Sie auf der [Trainingsseite](https://www.modellagenten.de/trainings/elastic-stack-training). Für ein individuelles Angebot schreiben Sie an [training@modellagenten.de](mailto:info@modellagenten.de).

Sie arbeiten vor allem mit Dashboards und Visualisierungen? Dann passt die [Kibana-Schulung](https://www.modellagenten.de/trainings/kibana-training). Für Architektur- und Betriebsfragen gibt es die [Elasticsearch-Beratung](https://www.modellagenten.de/services/elasticsearch-beratung).
