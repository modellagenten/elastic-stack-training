#!/bin/sh
# Legt die Lookup-Indizes für ES|QL LOOKUP JOIN an und lädt die Daten aus /lookups.
# Idempotent: vorhandene Indizes bleiben bestehen, Dokumente werden per _id überschrieben.
set -e

ES="${ES_URL:-http://es01:9200}"
AUTH="elastic:${ELASTIC_PASSWORD}"

es() {
  curl -s -u "$AUTH" -H "Content-Type: application/json" "$@"
}

echo "=== Lookup-Indizes anlegen ==="
until es "${ES}/_cluster/health?wait_for_status=yellow&timeout=10s" | grep -q '"status"'; do
  echo "Warte auf Elasticsearch ..."
  sleep 5
done

# create_lookup <index> <mappings-json> <ndjson-datei> <jq-ausdruck für die _id>
create_lookup() {
  index="$1"; mappings="$2"; file="$3"; idexpr="$4"
  code=$(curl -s -o /dev/null -w '%{http_code}' -u "$AUTH" -I "${ES}/${index}")
  if [ "$code" = "200" ]; then
    echo "${index} existiert bereits"
  else
    echo "Lege ${index} an (index.mode: lookup)"
    es -X PUT "${ES}/${index}" -d "{\"settings\":{\"index.mode\":\"lookup\"},\"mappings\":${mappings}}" | grep -q '"acknowledged":true' \
      || { echo "ERROR: ${index} konnte nicht angelegt werden"; exit 1; }
  fi
  jq -c "{index:{_id:(${idexpr})}}, ." "$file" > /tmp/bulk.ndjson
  result=$(curl -s -u "$AUTH" -H "Content-Type: application/x-ndjson" -X POST "${ES}/${index}/_bulk?refresh=wait_for" --data-binary @/tmp/bulk.ndjson)
  if [ "$(echo "$result" | jq -r '.errors')" != "false" ]; then
    echo "ERROR: Bulk-Import in ${index} fehlgeschlagen: $result"
    exit 1
  fi
  echo "${index}: $(es "${ES}/${index}/_count" | jq -r '.count') Dokumente"
}

create_lookup "lookup-ip-standorte" \
  '{"properties":{"source":{"properties":{"ip":{"type":"ip"}}},"standort":{"properties":{"name":{"type":"keyword"},"land":{"type":"keyword"}}},"netz":{"properties":{"typ":{"type":"keyword"}}}}}' \
  /lookups/ip-standorte.ndjson '.source.ip'

create_lookup "lookup-http-status" \
  '{"properties":{"http":{"properties":{"response":{"properties":{"status_code":{"type":"integer"}}}}},"status":{"properties":{"text":{"type":"keyword"},"klasse":{"type":"keyword"}}}}}' \
  /lookups/http-status.ndjson '.http.response.status_code | tostring'

echo "=== Lookup-Indizes fertig ==="
