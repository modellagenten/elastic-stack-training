#!/bin/sh
# Übung 7: Auth-Logs (auth.log des Generators) fertig eingelesen und geparst bereitstellen.
#
# 1. Ingest Pipeline logs-schulung.auth@custom (parst sshd/sudo-Zeilen)
# 2. Integration "auth-eigenbau" (Custom Logs (Filestream)) an der Policy
#    elasticsearch-kibana-policy. Der Agent elastic-agent-monitoring liest
#    /var/log/data/generated/auth.log -> Data Stream logs-schulung.auth-default
#
# Idempotent: Pipeline wird überschrieben, die Integration nur angelegt, wenn sie fehlt.
set -e

ES="http://es01:9200"
KB="http://kibana:5601"
AUTH="elastic:${ELASTIC_PASSWORD}"
POLICY_ID="elasticsearch-kibana-policy"
PP_NAME="auth-eigenbau"

echo "=== Auth-Logs Setup (Übung 7) ==="

until curl -s -u "$AUTH" "$ES/_cluster/health" | grep -q '"status":"\(green\|yellow\)"'; do
  echo "Warte auf Elasticsearch ..."; sleep 5
done

# --- 1. Ingest Pipeline (vor der Integration, damit schon die ersten Zeilen geparst werden)
echo "Lege Ingest Pipeline logs-schulung.auth@custom an ..."
curl -s -f -X PUT "$ES/_ingest/pipeline/logs-schulung.auth@custom" \
  -u "$AUTH" -H "Content-Type: application/json" -d @- <<'JSON'
{
  "description": "Schulung: auth.log (sshd, sudo) parsen",
  "processors": [
    { "grok": { "field": "message",
      "patterns": ["%{SYSLOGTIMESTAMP:_ts} %{HOSTNAME:log.syslog.hostname} %{DATA:process.name}(?:\\[%{POSINT:process.pid}\\])?: %{GREEDYDATA:_msg}"] } },
    { "date": { "field": "_ts", "formats": ["MMM  d HH:mm:ss", "MMM d HH:mm:ss"],
      "timezone": "UTC", "target_field": "@timestamp" } },
    { "grok": { "if": "ctx._msg.startsWith(\"Failed password\")", "field": "_msg",
      "patterns": ["Failed password for (?:invalid user )?%{USER:user.name} from %{IP:source.ip} port %{INT:source.port} ssh2"] } },
    { "grok": { "if": "ctx._msg.startsWith(\"Accepted\")", "field": "_msg",
      "patterns": ["Accepted %{WORD:_method} for %{USER:user.name} from %{IP:source.ip} port %{INT:source.port} ssh2.*"] } },
    { "set": { "if": "ctx._msg.startsWith(\"Failed password\")", "field": "event.outcome", "value": "failure" } },
    { "set": { "if": "ctx._msg.startsWith(\"Accepted\")", "field": "event.outcome", "value": "success" } },
    { "set": { "if": "ctx.event?.outcome != null", "field": "event.action", "value": "ssh_login" } },
    { "set": { "if": "ctx.event?.outcome != null", "field": "event.category", "value": ["authentication"] } },
    { "convert": { "field": "source.port", "type": "long", "ignore_missing": true } },
    { "convert": { "field": "process.pid", "type": "long", "ignore_missing": true } },
    { "remove": { "field": ["_ts", "_msg", "_method"], "ignore_missing": true } }
  ],
  "on_failure": [
    { "set": { "field": "error.message", "value": "{{{ _ingest.on_failure_message }}}" } },
    { "append": { "field": "tags", "value": "_parse_failure" } }
  ]
}
JSON
echo

# --- 2. Integration an der Monitoring-Policy
until curl -s -u "$AUTH" "$KB/api/fleet/agent_policies/$POLICY_ID" | grep -q "\"id\":\"$POLICY_ID\""; do
  echo "Warte auf Agent Policy $POLICY_ID ..."; sleep 5
done

EXISTING=$(curl -s -u "$AUTH" "$KB/api/fleet/package_policies?perPage=1000" \
  | jq -r --arg n "$PP_NAME" '[.items[] | select(.name == $n)] | length')
if [ "$EXISTING" != "0" ]; then
  echo "Integration $PP_NAME existiert bereits, nichts zu tun."
  echo "=== Auth-Logs Setup fertig ==="
  exit 0
fi

# filestream-Paket installieren, falls nötig (offline aus ./fleet-packages vorinstalliert)
FS_VERSION=$(curl -s -u "$AUTH" "$KB/api/fleet/epm/packages/filestream" \
  | jq -r '.item.installationInfo.version // empty')
if [ -z "$FS_VERSION" ]; then
  echo "Installiere Paket filestream ..."
  curl -s -X POST "$KB/api/fleet/epm/packages/filestream" -u "$AUTH" -H "kbn-xsrf: true" > /dev/null
  FS_VERSION=$(curl -s -u "$AUTH" "$KB/api/fleet/epm/packages/filestream" \
    | jq -r '.item.installationInfo.version // .item.version')
fi
echo "filestream-Version: $FS_VERSION"

echo "Lege Integration $PP_NAME an ..."
RESPONSE=$(curl -s -X POST "$KB/api/fleet/package_policies" \
  -u "$AUTH" -H "kbn-xsrf: true" -H "Content-Type: application/json" \
  -d "{
    \"policy_ids\": [\"$POLICY_ID\"],
    \"package\": { \"name\": \"filestream\", \"version\": \"$FS_VERSION\" },
    \"name\": \"$PP_NAME\",
    \"description\": \"Übung 7: SSH-/Auth-Logs des Generators\",
    \"namespace\": \"default\",
    \"inputs\": {
      \"filestream-filestream\": {
        \"enabled\": true,
        \"streams\": {
          \"filestream.filestream\": {
            \"enabled\": true,
            \"vars\": {
              \"paths\": [\"/var/log/data/generated/auth.log\"],
              \"data_stream.dataset\": \"schulung.auth\"
            }
          }
        }
      }
    }
  }")

if echo "$RESPONSE" | jq -e '.item.id' > /dev/null 2>&1; then
  echo "Integration $PP_NAME angelegt (Data Stream logs-schulung.auth-default)."
else
  echo "FEHLER beim Anlegen der Integration: $RESPONSE"
  exit 1
fi

echo "=== Auth-Logs Setup fertig ==="
