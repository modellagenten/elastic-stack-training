# Bereitstellung der Schulungs-VMs

Diese Anleitung richtet sich an Schulungsanbieter, die VMs für die Teilnehmenden des Elastic Stack Trainings bereitstellen.

## Worum es geht

Die Schulungsumgebung besteht aus mehreren Docker-Images (Elasticsearch, Kibana, Elastic Agent, der Log-Generator, Logstash und Filebeat (beide nur im Profil `legacy`) und einige Hilfs-Images) mit zusammen **mehreren Gigabyte**. Laden alle VMs diese Images gleichzeitig über eine gemeinsame Internetleitung, dauert der Start der Umgebung sehr lange und blockiert die Leitung für alle.

Die Lösung: Die Images werden **einmal** heruntergeladen und dann lokal auf alle VMs verteilt. Dafür gibt es zwei Wege:

| Weg | Wann geeignet | Aufwand pro VM |
|---|---|---|
| **A: Vorlage-VM (Golden Image)** | Die VMs werden aus einer Vorlage geklont | keiner |
| **B: Offline-Paket** | Die VMs werden einzeln installiert | Paket kopieren und einen Befehl ausführen |

Wenn Ihre Infrastruktur das Klonen von VMs unterstützt, empfehlen wir **Weg A**.

## Voraussetzungen auf jeder VM

- Docker Engine mit Docker Compose v2 (Linux) oder Docker Desktop (Windows/macOS). Prüfen mit `docker compose version`.
- Mindestens **8 GB RAM** für Docker, besser 12 bis 16 GB für die gesamte VM
- Mindestens **20 GB** freier Speicherplatz
- Unter Linux: `vm.max_map_count` dauerhaft auf `262144` setzen (sonst startet Elasticsearch nicht):

  ```bash
  echo "vm.max_map_count=262144" | sudo tee /etc/sysctl.d/99-elasticsearch.conf
  sudo sysctl --system
  ```

## Weg A: Vorlage-VM (Golden Image)

Alle Schritte erfolgen **einmal** auf der Vorlage-VM, bevor sie geklont wird.

**1. Schulungsumgebung herunterladen**

```bash
git clone https://github.com/modellagenten/elastic-stack-training.git elastic-stack-training
cd elastic-stack-training
cp env.example .env
```

Ohne Git: Das Repository als ZIP von GitHub laden (**Code > Download ZIP**) und entpacken.

**2. Alle Images vorab laden und den Log-Generator bauen**

Der Platzhalter `'*'` schließt alle Compose-Profile ein (`uebung`, `trainer`, `legacy`), damit auch die Images für Übungs-Agent, Fallback-Agent sowie Filebeat und Logstash vorhanden sind.

```bash
docker compose --profile '*' pull --ignore-buildable
docker compose --profile '*' build loggen
```

**3. Prüfen, dass alle Images vorhanden sind**

```bash
docker compose --profile '*' config --images | sort -u
docker image ls
```

Alle Images aus der ersten Liste müssen in der zweiten auftauchen.

**4. Optional: Probelauf**

Der Standardstart enthält den Log-Generator `loggen`, die Lookup-Indizes und den Monitoring-Agent. Dienste der Profile `uebung`, `trainer` und `legacy` starten dabei nicht.

```bash
docker compose up -d
docker compose ps -a     # nach ca. 3-5 Minuten: alle Dienste "running"/"healthy" oder "Exited (0)"
```

Kibana ist dann unter http://localhost:5601 erreichbar (Benutzer `elastic`, Passwort `elastic1234`).

**Wichtig:** Nach dem Probelauf die Umgebung vollständig zurücksetzen, damit jede geklonte VM sauber startet:

```bash
docker compose down -v
```

Dieser Befehl löscht nur die Daten der Umgebung, die heruntergeladenen Images bleiben erhalten.

**5. VM herunterfahren und als Vorlage verwenden**

Die geklonten VMs müssen beim Start der Umgebung nichts Großes mehr herunterladen.

## Weg B: Offline-Paket

### Paket einmalig erstellen

Auf einem beliebigen Rechner mit Docker und guter Internetverbindung:

```bash
git clone https://github.com/modellagenten/elastic-stack-training.git elastic-stack-training
cd elastic-stack-training
cp env.example .env

docker compose --profile '*' pull --ignore-buildable
docker compose --profile '*' build loggen

docker save -o ../elastic-training-images.tar $(docker compose --profile '*' config --images | sort -u)
```

Unter Windows (PowerShell) lautet die letzte Zeile:

```powershell
docker save -o ..\elastic-training-images.tar (docker compose --profile '*' config --images | Sort-Object -Unique)
```

Anschließend den Ordner `elastic-stack-training` zusätzlich als ZIP packen. Sie haben dann zwei Dateien:

- `elastic-training-images.tar` (die Docker-Images, mehrere GB)
- `elastic-stack-training.zip` (die Schulungsumgebung selbst)

Legen Sie beide auf einem internen Dateiserver, einer Netzwerkfreigabe oder einem USB-Laufwerk ab, also an einem Ort, den die VMs **ohne** die Internetleitung erreichen.

### Paket auf jeder VM einspielen

```bash
# 1. Schulungsumgebung entpacken (z. B. ins Home-Verzeichnis)
unzip elastic-stack-training.zip

# 2. Images laden
docker load -i elastic-training-images.tar

# 3. Kontrolle
cd elastic-stack-training
docker image ls
```

Unter Windows funktionieren dieselben Docker-Befehle in PowerShell. Die ZIP-Datei können Sie mit dem Explorer entpacken.

Die Umgebung nicht starten. Das übernehmen die Teilnehmenden in der Schulung. Wenn Sie zur Kontrolle doch starten, setzen Sie sie danach mit `docker compose down -v` zurück.

## Netzwerkzugriff während der Schulung

Auch mit vorab geladenen Images greift die Umgebung beim Start noch in geringem Umfang auf das Internet zu:

| Ziel | Wozu | Umfang |
|---|---|---|
| `dl-cdn.alpinelinux.org` | Hilfsprogramme (curl, jq) für die Setup-Container | wenige MB pro VM |
| `epr.elastic.co` | Integrationspakete für Fleet | wenige MB pro VM |

Diese Adressen sollten von den VMs erreichbar sein. Ein Proxy oder eine Firewall darf sie nicht blockieren.

## Checkliste

- [ ] Docker und Docker Compose v2 installiert
- [ ] Mindestens 8 GB RAM für Docker, 20 GB freier Speicher
- [ ] Linux: `vm.max_map_count=262144` dauerhaft gesetzt
- [ ] Ordner `elastic-stack-training` mit `.env` auf der VM vorhanden
- [ ] Alle Images lokal vorhanden (`docker image ls`)
- [ ] Nach einem Probelauf: `docker compose down -v` ausgeführt
- [ ] `dl-cdn.alpinelinux.org` und `epr.elastic.co` erreichbar

## Bei Fragen

Bei Fragen zur Umgebung wenden Sie sich an den Trainer: training@modellagenten.de
