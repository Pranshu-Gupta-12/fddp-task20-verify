#!/usr/bin/env bash
# online-e2e.sh <repo-dir> <out-dir> <use|backup> (Task 47)
#
# The online version on a clean computer with the free server's kind of processor (ARM): set up and run with
# the commands of infra/single-server/README.md, and used as visitors, a company and the operator would
# (online_e2e.py). Two parts, so that two computers can work at the same time:
#   use      settings, test e-mail, first start, sign-up and its limits, a company's first hour, the Health page and
#            its warnings, an update, a failed set-up, a stop, a restart of Docker, the clean-up, a deletion
#   backup   a backup while the site is used; back on the same server; then from another place on an empty one
# What such a computer does not have is made for the test: the names of the site, a certificate authority, a
# mail account and a storage place (online-e2e.parts.yml, online-e2e.trust.yml). The command `site` and its
# docker-compose.yml are used as they are.
# Needs Docker with Compose, Python 3, git, openssl and sudo. It changes the computer (/etc/hosts, a network
# route, the trusted authorities, a restart of Docker): not for one that is used for anything else.
# Every step runs even when an earlier one failed, but for the first start: without it nothing can be tried.
# Writes <out-dir>/steps.tsv, logs/ and logs/online-<part>.md.
set -uo pipefail
R=$(cd "${1:?repo-dir}" && pwd); mkdir -p "${2:?out-dir}"; O=$(cd "$2" && pwd); PART="${3:?use or backup}"
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
case "$PART" in use) P=online ;; backup) P=backup ;; *) echo "the part is use or backup" >&2; exit 2 ;; esac
W="$O/work/online"; T="$O/work/test-files"
mkdir -p "$W/bin" "$T" "$O/logs/containers"; : > "$O/steps.tsv"
(umask 077; : > "$W/.secrets")

NAME=feature-drift.test
PARTS=33                  # parts that keep running: 31 of the site and 2 of the test
SERVER="$W/server"        # what the server has: a copy of the repository
export ONLINE_FOLDER="$SERVER/infra/single-server" ONLINE_WORK="$W" ONLINE_TEST_FILES="$T"
export ONLINE_SITE="https://$NAME" ONLINE_SIGN_IN="https://auth.$NAME" ONLINE_MAIL=http://127.0.0.1:8025 ONLINE_CA="$T/ca.crt"
export ONLINE_MAIL_FROM="hello@$NAME" ONLINE_OPERATOR=operator@example.test ONLINE_VISITORS=198.18.0.0/16
ONLINE_SERVER=$(ip -4 route get 1.1.1.1 | sed -n 's/.* src \([0-9.]*\).*/\1/p'); export ONLINE_SERVER
ONLINE_DOCKER=$(command -v docker); export ONLINE_DOCKER ONLINE_PARTS="$HERE/online-e2e.parts.yml" ONLINE_TRUST="$HERE/online-e2e.trust.yml"
export ONLINE_BACKUP_KEY_ID=test-backups ONLINE_BACKUP_KEY; ONLINE_BACKUP_KEY=$(openssl rand -hex 20)
MAIL_PASSWORD="Te\$t#$(openssl rand -hex 8)\"\$1" # signs that a person's password may have, and .env must take as they are
printf '%s\n' "$ONLINE_BACKUP_KEY" "$MAIL_PASSWORD" >> "$W/.secrets"

# ---- the steps ----
report() {  # report <id> <exit code> <seconds>
  echo "::group::$1"; tail -n 25 "$O/logs/$1.log"; echo "== $1 exit=$2 ($3 seconds)"; echo "::endgroup::"
  printf '%s\t%s\n' "$1" "$2" >> "$O/steps.tsv"
  printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$W/times.tsv"
  [ "$2" = 0 ] || echo "::error title=$1::$(tail -n 6 "$O/logs/$1.log" | cut -c1-700 | sed 's/%/%25/g; s/\r//g' | awk '{printf "%s%s", (NR > 1 ? "%0A" : ""), $0}')"
}
logged() {  # logged <id> <command...>: exit code and seconds in $W/<id>.done
  local id="$1" t0=$SECONDS; shift
  SAID="$W/$id.said"
  ( set -o pipefail; "$@" ) > "$O/logs/$id.log" 2>&1
  echo "$? $((SECONDS - t0))" > "$W/$id.done"
}
finished() { local rc s; read -r rc s < "$W/$1.done"; report "$1" "$rc" "$s"; return "$rc"; }
step() { logged "$@"; finished "$1"; }
declare -A PID=(); BESIDE=()
begin() { logged "$@" & PID[$1]=$!; BESIDE+=("$1"); }  # beside the others, until `finish`
finish() { local id; for id in "${BESIDE[@]}"; do wait "${PID[$id]}"; finished "$id"; done; BESIDE=(); }

want() {  # want <exit code> <text> <command...>: ends the step when the command ends or speaks in another way
  local code="$1" text="$2" rc; shift 2
  "$@" 2>&1 | tee "$SAID"; rc=${PIPESTATUS[0]}
  [ "$rc" = "$code" ] || { echo "it ended with $rc, not $code"; exit 1; }
  [ -z "$text" ] || said "$text"
}
shown() { grep -qF -- "$1" "$SAID"; }  # by the last `want`
said() { shown "$1" || { echo "it did not say: $1"; exit 1; }; }
site() { ( cd "$ONLINE_FOLDER" && timeout "${LIMIT:-900}" ./site "$@" ); }

BESIDE_EACH_OTHER=(addresses pages signup other-browser half-way forgot trap refused bot nagging guesses codes closed training company operator)
visit() {  # visit <check>: from addresses of its own, so that no check uses up what the limits allow another
  local c n=1000
  for c in "${BESIDE_EACH_OTHER[@]}" busy; do [ "$c" != "$1" ] || break; n=$((n + 1000)); done
  ONLINE_VISITOR_FROM="$n" python3 -I "$HERE/online_e2e.py" "$1"
}

# ---- the computer ----
cat > "$W/bin/docker" <<'SH'
#!/usr/bin/env bash
# The real docker. Where `site` names its docker-compose.yml, the test's two files follow.
args=()
for a in "$@"; do
  args+=("$a")
  [ "$a" != docker-compose.yml ] || args+=(-f "$ONLINE_PARTS" -f "$ONLINE_TRUST")
done
exec "$ONLINE_DOCKER" "${args[@]}"
SH
chmod +x "$W/bin/docker"; export PATH="$W/bin:$PATH"
ours() { docker ps -a --filter label=com.docker.compose.project=feature-drift "$@"; }
full() { df --output=pcent / | tail -n 1 | tr -dc 0-9; }

certificates() {  # an authority, and with it the certificates of the mailbox and of the storage place
  local n
  printf '%s\n' '[req]' 'distinguished_name=dn' 'x509_extensions=v3' 'prompt=no' '[dn]' 'CN=Feature Drift test authority' '[v3]' \
    'basicConstraints=critical,CA:TRUE' 'keyUsage=critical,keyCertSign,cRLSign' 'subjectKeyIdentifier=hash' > "$T/ca.cnf"
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 30 -config "$T/ca.cnf" -keyout "$T/ca.key" -out "$T/ca.crt" || return 1
  for n in mail storage; do
    echo "subjectAltName=DNS:$n.$NAME" > "$T/$n.ext"
    openssl req -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -subj "/CN=$n.$NAME" -keyout "$T/$n.key" -out "$T/$n.csr" &&
    openssl x509 -req -in "$T/$n.csr" -CA "$T/ca.crt" -CAkey "$T/ca.key" -CAcreateserial -days 30 -extfile "$T/$n.ext" -out "$T/$n.crt" || return 1
  done
  openssl verify -CAfile "$T/ca.crt" "$T/mail.crt" "$T/storage.crt" || return 1
  printf 'robot@%s:%s\n' "$NAME" "$MAIL_PASSWORD" > "$T/mailbox-login"
  chmod 755 "$T"; chmod 644 "$T"/*  # the front door runs without the right to read other people's files
}

prepare() {  # the computer, the repository as on GitHub, the server's copy of it, the mailbox
  echo "$(uname -m), $(nproc) processors, $(free -m | awk '/^Mem/ {print $2}') MB memory, disk $(full) % full"
  if [ "${GITHUB_ACTIONS:-}" = true ] && [ "$(full)" -gt 40 ]; then  # room for the disk test: what GitHub puts on its computers
    sudo rm -rf /usr/share/dotnet /usr/share/swift /usr/local/lib/android /opt/ghc /usr/local/.ghcup /opt/hostedtoolcache/CodeQL /usr/local/share/powershell /usr/local/share/chromium
    "$ONLINE_DOCKER" image prune -af > /dev/null; echo "after making room the disk is $(full) % full"
  fi
  docker version --format 'Docker {{.Server.Version}} on {{.Server.Arch}}' && docker compose version || return 1
  echo "ports 80 and 443 before the site: $(sudo ss -Hltnp 'sport = :80 or sport = :443' | tr -s ' ' || true)"  # GitHub has a program there on some computers
  certificates || return 1
  sudo cp "$T/ca.crt" /usr/local/share/ca-certificates/feature-drift-test.crt && sudo update-ca-certificates || return 1
  sudo ip route add local "$ONLINE_VISITORS" dev lo || return 1  # the visitors' addresses are this computer's
  chmod +x "$R/infra/single-server/site" || return 1  # publishing sets it, too: the package holds no such marks
  git -C "$R" init -q -b main && git -C "$R" config user.name test && git -C "$R" config user.email test@example.test &&
  git -C "$R" add -A && git -C "$R" commit -qm "the version of this test" &&
  git clone -q "$R" "$SERVER" || return 1
  others mailbox
}
others() { docker compose -p feature-drift -f "$ONLINE_PARTS" up -d --wait "$@"; }  # what is at other companies, and does not depend on the server
known() { printf '%s %s auth.%s\n' "$ONLINE_SERVER" "$NAME" "$NAME" | sudo tee -a /etc/hosts; }

write() {  # write <NAME=value>...: into the settings file, as a person does it in an editor
  python3 -I - "$ONLINE_FOLDER/.env" "$@" <<'PY'
import re, sys
path, *settings = sys.argv[1:]
text = open(path, encoding="utf-8").read()
for name, value in (s.split("=", 1) for s in settings):
    text, n = re.subn(rf"(?m)^{name}=.*$", lambda _: f"{name}={value}", text)
    if n != 1:
        sys.exit(f"{name} is {n} times in the settings file")
open(path, "w", encoding="utf-8", newline="\n").write(text)
PY
}
fill_in() {
  write SITE_ADDRESS="$NAME" OPERATOR_EMAIL="$ONLINE_OPERATOR" CONTACT_EMAIL=privacy@example.test "SERVER_PLACE=Mumbai, India" MAIL_HOST="mail.$NAME" MAIL_PORT=587 \
    MAIL_USERNAME="robot@$NAME" MAIL_PASSWORD="$MAIL_PASSWORD" MAIL_FROM="$ONLINE_MAIL_FROM" MAILS_PER_DAY=200
}

ready() {  # the settings and the names, whatever became of the step that tries them out
  [ -e "$ONLINE_FOLDER/.env" ] || site check
  fill_in; grep -q " $NAME " /etc/hosts || known
} > /dev/null 2>&1

first_start() { LIMIT=3000 want 0 "Feature Drift is running: https://$NAME" site start; }

running() {  # every part runs, none fails again and again, and only the front door is open to other computers
  local bad open
  want 0 "$PARTS of $PARTS parts run." site status
  bad=$(ours -q | xargs docker inspect -f '{{.Name}} {{.RestartCount}} {{.State.OOMKilled}}' | awk '$2 > 3 || $3 == "true"')
  [ -z "$bad" ] || { echo "stopped again and again, or had too little memory: $bad"; return 1; }
  open=$(ours --format '{{.Ports}}' | tr ',' '\n' | sed 's/^ *//' | grep -e '->' | grep -v '^127\.0\.0\.1:' | sort -u | tr '\n' ' ')
  echo "open to other computers: $open"
  [ "$open" = "$ONLINE_SERVER:443->443/tcp $ONLINE_SERVER:80->80/tcp " ]
}

keep_logs() {  # keep_logs <when>: what the parts wrote, before they are replaced
  ours --format '{{.Names}}' | while read -r c; do docker logs "$c" > "$O/logs/containers/$PART-$1-${c#feature-drift-}.log" 2>&1; done
}

size() {  # what the site needs on such a computer
  local stats; stats=$(docker stats --no-stream --format '{{.Name}}\t{{.MemUsage}}' $(ours -q --filter status=running)) || return 1
  { echo; echo "Memory of the parts:"; echo; echo '```'
    awk -F'\t' '{split($2, u, " "); n = u[1] + 0; if (u[1] ~ /GiB/) n *= 1024; if (u[1] ~ /KiB/) n /= 1024; sum += n; printf "%7.0f MB  %s\n", n, $1} END {printf "%7.0f MB  together\n", sum}' <<< "$stats" | sort -rn
    echo '```'; echo; echo "Disk:"; echo; echo '```'; docker system df; df -h /; echo '```'; } | tee "$W/size.md"
}

all_secrets() {  # every password and key that the site or a check has made, for no_secrets and for sanitize-results.py
  { cat "$W/.secrets"; sed -n 's/^\(SECRET\|KEY\)_[A-Z0-9_]*=//p' "$ONLINE_FOLDER/secrets.env" "$W/kept/secrets.env"; } 2> /dev/null | sed '/^$/d' | sort -u > "$W/.all-secrets"
}

no_secrets() {  # none of them is in anything that the parts and the command wrote
  local n hits; all_secrets; n=$(wc -l < "$W/.all-secrets")
  [ "$n" -gt 10 ] || { echo "only $n secrets to look for"; return 1; }
  hits=$(grep -rlFf "$W/.all-secrets" "$O/logs")
  if [ -n "$hits" ]; then echo "a secret is in: $hits"; echo "$hits" | xargs rm -f; return 1; fi
  echo "$(find "$O/logs" -type f | wc -l) logs hold none of the $n passwords and keys"
}

the_end() {  # the result on one page; the exit code of everything
  all_secrets
  { echo "## Online version, part \"$PART\""; echo; echo "| Step | Result | Seconds |"; echo "|---|---|---|"
    awk -F'\t' '{printf "| %s | %s | %s |\n", $1, $2 == 0 ? "OK" : "**FAILED**", $3}' "$W/times.tsv"; cat "$W/size.md" 2>/dev/null; } > "$O/logs/online-$PART.md"
  ! awk -F'\t' '$2 != 0 {bad=1} END {exit !bad}' "$O/steps.tsv"
  exit
}

# ---- part "use" ----
settings() {  # the settings file, as somebody meets it who sets the site up for the first time
  want 1 "The settings file is new:" site check
  [ "$(stat -c %a "$ONLINE_FOLDER/.env")" = 600 ] || { echo "others can read the settings file"; exit 1; }
  want 1 "SITE_ADDRESS is empty." site check
  said "MAIL_PASSWORD is empty."
  fill_in && write MAIL_PORT=465 || exit 1
  want 1 "MAIL_PORT 465 does not work here." site check
  ! shown "$MAIL_PASSWORD" || { echo "it shows the password"; exit 1; }
  write MAIL_PORT=587 || exit 1
  want 1 "No address is set yet for:" site check
  known
  want 0 "The settings are fine." site check
  want 1 "There is no site here yet." site status
}
test_mail() { want 0 "" site test-mail; visit test-mail; }

update() {  # a newer version is on GitHub: another word on a page, and another line in the command itself
  sed -i 's#</body>#<!-- the newer version -->&#' "$R/infra/single-server/caddy/pages/message.html" && sed -i '2i # the newer version' "$R/infra/single-server/site" &&
  git -C "$R" commit -qam "a newer version" || return 1
  LIMIT=3000 want 0 "Feature Drift is running" site update
  [ -z "$(git -C "$SERVER" status --porcelain)" ] || { git -C "$SERVER" status --short; echo "the server's copy is changed"; return 1; }
  [ "$(git -C "$SERVER" rev-parse HEAD)" = "$(git -C "$R" rev-parse HEAD)" ] && curl -s "https://$NAME/not-there" | grep -q "the newer version" || { echo "it still shows the old page"; return 1; }
  echo "the newer page is shown, and nothing in the server's copy is changed"
}

failed_setup() {  # a wrong secret: the start says which part failed and why, and works again after the correction
  cp "$ONLINE_FOLDER/secrets.env" "$W/secrets.good" || return 1
  trap 'cat "$W/secrets.good" > "$ONLINE_FOLDER/secrets.env"' EXIT  # the next steps need them, also when this one fails
  sed -i 's/^KEY_ASSERTION=.*/KEY_ASSERTION=broken/' "$ONLINE_FOLDER/secrets.env" || return 1
  want 1 "setup-databases has not finished its work. Its last lines:" site start
  said "KEY_ASSERTION is missing or is not 32 bytes in base64"
  said "The site did not start. After correcting the cause, run ./site start again."
  cat "$W/secrets.good" > "$ONLINE_FOLDER/secrets.env"
  want 0 "Feature Drift is running" site start
}

stop_start() {
  want 0 "" site stop
  [ -z "$(ours -q --filter status=running)" ] || { echo "something still runs"; return 1; }
  want 1 "0 of $PARTS parts run." site status
  want 0 "Feature Drift is running" site start
}

restart() {  # the README: after a restart of the server the site starts by itself
  sudo systemctl restart docker || return 1
  local t0=$SECONDS good=0 back
  until [ "$good" = 3 ]; do  # like `site start`: a part that stops again and again also runs now and then
    if site status > "$W/status" 2>&1; then [ "$good" -gt 0 ] || back=$((SECONDS - t0)); good=$((good + 1)); else good=0; fi
    [ $((SECONDS - t0)) -lt 600 ] || { cat "$W/status"; echo "not back after 10 minutes"; return 1; }
    sleep 5
  done
  cat "$W/status"; echo "back after $back seconds, without a command"
}

crowd() {  # the front door counts in its memory: after a restart it begins again
  docker restart feature-drift-caddy-1 || return 1
  for _ in $(seq 1 60); do curl -sf -o /dev/null "https://$NAME/" && break; sleep 1; done
  visit crowd
}

part_use() {
  step online-prepare prepare
  step online-settings settings
  ready
  step online-test-mail test_mail
  step online-first-start first_start || { keep_logs end; the_end; }
  step online-running running
  for c in "${BESIDE_EACH_OTHER[@]}"; do begin "online-$c" visit "$c"; done
  finish
  step online-note visit note
  keep_logs first
  step online-update update
  step online-kept-after-update visit kept
  step online-failed-setup failed_setup
  step online-stop-start stop_start
  step online-kept-after-stop visit kept
  step online-restart restart
  step online-kept-after-restart visit kept
  step online-cleaning visit cleaning
  step online-delete-workspace visit delete-workspace
  step online-crowd crowd
  step online-size size
  keep_logs end
  step online-no-secrets no_secrets
}

# ---- part "backup" ----
own_tests() {  # the project's tests of this folder, with the real programs for this kind of processor
  local get="$W/get" arch sum; mkdir -p "$get"
  case "$(uname -m)" in
    aarch64) arch=arm64 sum=ce18179c25dc5f2e33e3c233ba1e580f9de1a4566d2977e8d9600210363ec209 ;;
    x86_64) arch=amd64 sum=98f6dd8bf5b59058d04bfd8dab58e196cc2a680666ccee90275a3b722374438e ;;
  esac
  sudo apt-get update -qq && sudo apt-get install -y -qq postgresql-16 python3-yaml shellcheck > /dev/null &&
  curl -fsSL --retry 3 -o "$get/restic.bz2" "https://github.com/restic/restic/releases/download/v0.18.0/restic_0.18.0_linux_$arch.bz2" &&
  echo "$sum  $get/restic.bz2" | sha256sum --check && bunzip2 "$get/restic.bz2" && chmod +x "$get/restic" &&
  docker cp "$(docker create feature-drift-caddy)":/usr/bin/caddy "$get/caddy" && git clone -q "$R" "$get/repo" && cd "$get/repo" || return 1
  POSTGRES_BIN=/usr/lib/postgresql/16/bin CADDY="$get/caddy" RESTIC="$get/restic" python3 -m unittest discover -s infra/single-server/tests || return 1
  shellcheck --severity=warning infra/single-server/site infra/single-server/backup/backup.sh infra/single-server/setup/databases.sh infra/single-server/envoy/auth-address.sh
}

make_backup() {  # make_backup <n>: while somebody uses the site
  date +%s > "$W/backup.started"
  want 0 "The backup is good:" site backup
  want 0 "" site restore
  grep -oE '^[0-9a-f]{8}' "$SAID" | tail -n 1 > "$W/backup.$1"  # the newest is the last one
  [ -s "$W/backup.$1" ] || { echo "the list shows no backup"; return 1; }
}

only_asks() {  # without yes nothing changes
  want 0 "This backup would replace everything on the site." site restore "$(< "$W/backup.1")"
  want 0 "$PARTS of $PARTS parts run." site status
  want 1 "There is no backup" site restore no-such-backup
}

bring_back() {  # bring_back <backup>
  LIMIT=2400 want 0 "It is as it was when the backup was made." site restore "$1" yes
  want 0 "$PARTS of $PARTS parts run." site status
}

elsewhere() {  # the backups get a place at another company
  write BACKUP_PLACE="https://storage.$NAME:9000/backups/site" BACKUP_KEY_ID="$ONLINE_BACKUP_KEY_ID" BACKUP_KEY="$ONLINE_BACKUP_KEY" || return 1
  want 0 "Feature Drift is running" site start
  ! shown "The backups are only on this server" || { echo "it still says that the backups are only here"; exit 1; }
}

new_server() {  # nothing is left but the copies of the two files, and what is at other companies
  mkdir -p "$W/kept" && cp "$ONLINE_FOLDER/.env" "$ONLINE_FOLDER/secrets.env" "$W/kept/" || return 1
  ours --format '{{.Names}}' | grep -vE '^feature-drift-(mailbox|elsewhere)-1$' | xargs docker rm -f || return 1
  docker volume ls -q --filter label=com.docker.compose.project=feature-drift | grep -vE '_(mailbox|elsewhere)-data$' | xargs docker volume rm || return 1
  rm -rf "$SERVER" && git clone -q "$R" "$SERVER" && cp "$W/kept/.env" "$W/kept/secrets.env" "$ONLINE_FOLDER/" || return 1
  others mailbox elsewhere || return 1
  echo "left:"; ours; docker volume ls
}

broken_off() {  # the connection to the server is lost in the middle of a restore
  local log="$W/broken-off" pid
  ( cd "$ONLINE_FOLDER" && exec setsid ./site restore latest yes ) > "$log" 2>&1 &
  pid=$!
  for _ in $(seq 1 6000); do
    grep -q "Bringing back the accounts and models" "$log" && break
    kill -0 "$pid" 2> /dev/null || { cat "$log"; echo "it ended before it brought anything back"; return 1; }
    sleep 0.1
  done
  kill -HUP -- "-$pid"; wait "$pid"
  cat "$log"
  others mailbox elsewhere || return 1  # `site restore` stops everything of the project, and these are in it for the test only
  want 1 "A restore was not finished, so the site is not complete." site start
  said "Run it again: ./site restore latest yes"
}

part_backup() {
  step backup-prepare prepare
  ready
  step backup-first-start first_start || { keep_logs end; the_end; }
  step backup-running running
  begin backup-own-tests own_tests
  begin backup-company visit company
  finish

  begin backup-busy visit busy  # sends until the backup is made
  step backup-note visit note
  sleep 100  # what is older than 90 seconds must be in the backup
  step backup-made make_backup 1
  : > "$W/enough"; finish
  step backup-later visit later
  step backup-only-asks only_asks
  keep_logs first
  step backup-restore bring_back "$(cat "$W/backup.1")"
  step backup-restored visit restored
  step backup-new-data visit new-data
  step backup-elsewhere elsewhere
  step backup-new-result visit new-result

  step backup-note-elsewhere visit note
  step backup-made-elsewhere make_backup 2
  keep_logs second
  step backup-new-server new_server
  step backup-broken-off broken_off
  step backup-restore-new-server bring_back latest
  step backup-restored-new-server visit restored
  step backup-new-data-new-server visit new-data
  step backup-well visit well
  keep_logs end
  step backup-no-secrets no_secrets
}

"part_$PART"
the_end
