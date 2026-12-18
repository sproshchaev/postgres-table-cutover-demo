#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"
export LC_ALL=C
export COMPOSE_PROJECT_NAME="pg-cutover-$$"
report=$(mktemp)

cleanup() {
  local status=$?
  if (( status != 0 )); then
    docker compose logs --tail=40 >&2 || true
  fi
  docker compose down --volumes >&2 || true
  rm -f -- "$report"
}
trap cleanup EXIT

psql_on() {
  local node=$1
  shift
  docker compose exec -T -e PGPASSWORD=lab-only "$node" \
    psql -X -h 127.0.0.1 -U postgres -d postgres \
    -v ON_ERROR_STOP=1 -v VERBOSITY=verbose -qAt "$@"
}

query() {
  psql_on "$1" -c "$2"
}

wait_for() {
  local service=$1 sql=$2 expected=$3 attempts=$4
  local observed=''
  for (( attempt=0; attempt < attempts; attempt++ )); do
    if observed=$(query "$service" "$sql") && [[ "$observed" == "$expected" ]]; then
      return 0
    fi
    sleep 1
  done
  printf 'Timed out on %s. Expected %s. Observed %s.\n' \
    "$service" "$expected" "$observed" >&2
  return 1
}

forbid_write() {
  local node=$1 output
  if output=$(query "$node" "SET ROLE app_writer;
      INSERT INTO items (label) VALUES ('must-be-rejected');" 2>&1); then
    printf 'Unexpected write success on %s\n' "$node" >&2
    return 1
  fi
  if [[ "$output" != *'42501:'* ]]; then
    printf '%s\n' "$output" >&2
    return 1
  fi
}

marker="SELECT count(*) FROM items WHERE label = 'cutover-marker'"
snapshot='SELECT id, label FROM items ORDER BY id'

cutover_ready() {
  local applied source_rows target_rows
  applied=$(query subscriber "$marker") || return 2
  if [[ "$applied" != 1 ]]; then
    return 3
  fi
  source_rows=$(query publisher "$snapshot") || return 2
  target_rows=$(query subscriber "$snapshot") || return 2
  [[ "$source_rows" == "$target_rows" ]]
}

pass() {
  printf 'PASS: %s\n' "$1" | tee -a "$report"
}

docker compose up -d >&2
for node in publisher subscriber; do
  wait_for "$node" "SHOW server_version_num" 190000 90
  psql_on "$node" <schema.sql
done

query publisher "GRANT INSERT, UPDATE, DELETE ON items TO app_writer;
  INSERT INTO items (label) VALUES ('first'), ('change-me'), ('delete-me');
  CREATE PUBLICATION items_pub FOR TABLE items;"
[[ $(query publisher 'SHOW effective_wal_level') == replica ]]
publisher_started=$(query publisher 'SELECT pg_postmaster_start_time()')

query subscriber "CREATE SUBSCRIPTION items_sub CONNECTION
  'host=publisher dbname=postgres user=postgres password=lab-only'
  PUBLICATION items_pub;"
wait_for subscriber "SELECT srsubstate FROM pg_subscription_rel
    WHERE srrelid = 'items'::regclass" r 60
[[ $(query subscriber 'SELECT count(*) FROM items') == 3 ]]
pass 'initial copy'
[[ $(query publisher 'SHOW effective_wal_level') == logical ]]
[[ $(query publisher 'SELECT pg_postmaster_start_time()') == "$publisher_started" ]]
pass 'logical WAL enabled without publisher restart'
forbid_write subscriber
pass 'writes blocked on subscriber before cutover'

query subscriber 'ALTER SUBSCRIPTION items_sub DISABLE'
wait_for subscriber 'SELECT count(*) FROM pg_stat_subscription WHERE pid IS NOT NULL' 0 30
query publisher "SET ROLE app_writer;
  INSERT INTO items (label) VALUES ('during-copy');
  UPDATE items SET label = 'changed' WHERE label = 'change-me';
  DELETE FROM items WHERE label = 'delete-me';"
psql_on publisher <fence.sql
forbid_write publisher
pass 'late write rejected on publisher'

if cutover_ready; then
  printf 'Cutover accepted before the control row arrived.\n' >&2
  exit 1
else
  [[ $? == 3 ]]
fi
forbid_write subscriber
pass 'delayed apply blocks cutover'

query subscriber 'ALTER SUBSCRIPTION items_sub ENABLE'
wait_for subscriber "$marker" 1 60
cutover_ready
source_rows=$(query publisher "$snapshot")
[[ "$source_rows" == $'1|first\n2|changed\n4|during-copy\n5|cutover-marker' ]]
printf 'Rows at cutover:\n%s\n' "$source_rows"
pass 'control row and table contents match'

# The publication carries rows only. Move the identity sequence explicitly.
last_id=$(query publisher 'SELECT last_value FROM items_id_seq')
query subscriber 'ALTER SUBSCRIPTION items_sub DISABLE'
wait_for subscriber 'SELECT count(*) FROM pg_stat_subscription WHERE pid IS NOT NULL' 0 30
query subscriber "SELECT setval('items_id_seq',
  GREATEST($last_id, (SELECT max(id) FROM items)), true);
  GRANT INSERT, UPDATE, DELETE ON items TO app_writer;" >/dev/null
new_id=$(query subscriber "SET ROLE app_writer;
  INSERT INTO items (label) VALUES ('after-cutover') RETURNING id;")
[[ "$new_id" -eq $((last_id + 1)) ]]
[[ $(query subscriber "SELECT count(*) FROM items WHERE label = 'after-cutover'") == 1 ]]
[[ $(query publisher "SELECT count(*) FROM items WHERE label = 'after-cutover'") == 0 ]]
forbid_write publisher
printf 'Publisher sequence at cutover: %s. First subscriber ID: %s.\n' "$last_id" "$new_id"
pass 'new identity continues above publisher sequence'

diff -u expected.txt "$report"
