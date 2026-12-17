#!/usr/bin/env bash
# Kwiatomat: logowanie SSH na konto kw4 tylko kluczami (bez hasła).
#
# Klucze adminów i klucz awaryjny są w pliku klucze/kw4 (obok skryptu). Skrypt instaluje go jako
# /etc/ssh/authorized_keys/kw4 z właścicielem root, więc konto kw4 nie dopisze sobie klucza samo.
# Plik ~/.ssh/authorized_keys przestaje być używany.
#
# Użycie:
#   ./06-ssh-klucze.sh --sprawdz [plik]   tylko sprawdza plik z kluczami (bez root, niczego nie zmienia)
#   sudo ./06-ssh-klucze.sh [plik]        instaluje klucze i wyłącza logowanie SSH hasłem
#
# Skrypt nie zadaje pytań. Zabezpieczenie przed odcięciem: hasło jest wyłączane tylko wtedy, gdy
#   - skrypt działa lokalnie (monitor albo NoMachine), albo
#   - bieżąca sesja SSH zalogowała się kluczem, który jest w instalowanym pliku.
# Jeśli jesteś zalogowany przez SSH HASŁEM, skrypt tylko instaluje klucze, a hasło dalej działa.
# Wtedy zaloguj się kluczem w nowym oknie i uruchom skrypt jeszcze raz z tamtej sesji.
# Wymuszenie (np. gdy nie da się ustalić sposobu logowania):   sudo FORCE=1 ./06-ssh-klucze.sh
#
# Zmiana kluczy (nowy admin, odejście admina): popraw klucze/kw4 i uruchom skrypt ponownie.
# Hasło kw4 zostaje: jest potrzebne do sudo, logowania przy monitorze i do NoMachine.
# Opis i sposób cofnięcia: README.md, sekcja "Logowanie SSH kluczami".

set -uo pipefail
export LC_ALL=C.UTF-8

SSH_USER="${SSH_USER:-kw4}"                    # konto, na które logują się admini
FORCE="${FORCE:-0}"                            # 1 = wyłącz hasło bez sprawdzania sesji
REQUIRE_AWARYJNY="${REQUIRE_AWARYJNY:-1}"      # 1 = plik musi zawierać klucz awaryjny
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
AK_DIR=/etc/ssh/authorized_keys
AK="$AK_DIR/$SSH_USER"
# Prefiks 00-: sshd bierze PIERWSZĄ wartość, więc ten plik wygrywa np. z 50-cloud-init.conf.
CONF=/etc/ssh/sshd_config.d/00-kwiatomat-klucze.conf
TS="$(date +%Y%m%d-%H%M%S)"

c_g=$'\033[1;32m'; c_y=$'\033[1;33m'; c_r=$'\033[1;31m'; c_b=$'\033[1;36m'; c_0=$'\033[0m'
step() { printf '\n%s======== %s ========%s\n' "$c_b" "$*" "$c_0"; }
say()  { printf '  %s\n' "$*"; }
okm()  { printf '  %s✔ %s%s\n' "$c_g" "$*" "$c_0"; }
warn() { printf '  %s! %s%s\n' "$c_y" "$*" "$c_0"; }
bad()  { printf '  %s✘ %s%s\n' "$c_r" "$*" "$c_0"; }
die()  { printf '%sBŁĄD: %s%s\n' "$c_r" "$*" "$c_0" >&2; exit 1; }

MODE=instaluj
case ${1:-} in
  -h|--help) sed -n '2,21p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
  --sprawdz) MODE=sprawdz; shift ;;
  -*) die "Nieznana opcja: $1 (pomoc: $0 --help)" ;;
esac
SRC="${1:-$DIR/klucze/$SSH_USER}"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

# ---------------------------------------------------------------------------
# Sprawdza plik z kluczami. Wynik: $TMP/klucze (czyste linie), $TMP/odciski ("SHA256:... podpis").
check_keys() {
  [[ -f $SRC ]] || die "Brak pliku z kluczami: $SRC"
  grep -q 'PRIVATE KEY' "$SRC" && die "W $SRC jest klucz PRYWATNY! Wklejamy tylko klucze publiczne (pliki *.pub)."
  : > "$TMP/klucze"; : > "$TMP/odciski"
  local line type blob comment info bits fp nr=0 n=0 errs=0 emerg=0
  local -A seen_blob=() seen_comment=()
  local re_type='^(ssh-ed25519|sk-ssh-ed25519@openssh\.com|ecdsa-sha2-nistp(256|384|521)|sk-ecdsa-sha2-nistp256@openssh\.com|ssh-rsa)$'
  while IFS= read -r line || [[ -n $line ]]; do
    nr=$((nr+1))
    line="${line//$'\r'/}"                                         # pliki z Windows (CRLF)
    line="$(sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//' <<<"$line")"
    [[ -z $line || $line == \#* ]] && continue
    read -r type blob comment <<<"$line"
    if [[ ! $type =~ $re_type ]]; then
      bad "linia $nr: nieobsługiwany typ klucza albo opcje przed kluczem: '${type:0:40}'"; errs=$((errs+1)); continue
    fi
    if [[ -z ${comment:-} ]]; then
      bad "linia $nr: brak podpisu na końcu linii (np. jan.kowalski albo AWARYJNY-sejf)"; errs=$((errs+1)); continue
    fi
    printf '%s %s %s\n' "$type" "$blob" "$comment" > "$TMP/1.pub"
    if ! info="$(ssh-keygen -l -f "$TMP/1.pub" 2>/dev/null)"; then
      bad "linia $nr ($comment): uszkodzony klucz (niepełne kopiowanie?)"; errs=$((errs+1)); continue
    fi
    bits="${info%% *}"; fp="$(awk '{print $2}' <<<"$info")"
    if [[ $type == ssh-rsa && $bits -lt 3072 ]]; then
      bad "linia $nr ($comment): klucz RSA $bits bitów jest za słaby (minimum 3072, zalecany ed25519)"; errs=$((errs+1)); continue
    fi
    if [[ -n ${seen_blob[$blob]:-} ]]; then
      bad "linia $nr ($comment): ten sam klucz już jest w linii ${seen_blob[$blob]}"; errs=$((errs+1)); continue
    fi
    if [[ -n ${seen_comment[$comment]:-} ]]; then
      bad "linia $nr: podpis '$comment' już jest w linii ${seen_comment[$comment]} (każdy admin ma własny klucz)"; errs=$((errs+1)); continue
    fi
    seen_blob[$blob]=$nr; seen_comment[$comment]=$nr
    printf '%s %s %s\n' "$type" "$blob" "$comment" >> "$TMP/klucze"
    printf '%s %s\n' "$fp" "$comment" >> "$TMP/odciski"
    n=$((n+1))
    if [[ ${comment,,} == *awaryjn* ]]; then
      emerg=$((emerg+1)); okm "$comment  [AWARYJNY]  $fp"
    else
      okm "$comment  $fp"
    fi
  done < "$SRC"

  (( errs == 0 )) || die "Plik $SRC ma błędy ($errs). Popraw go; niczego nie zmieniono."
  (( n > 0 ))     || die "W $SRC nie ma żadnego klucza (same komentarze?). Niczego nie zmieniono."
  if (( emerg == 0 )); then
    [[ $REQUIRE_AWARYJNY == 1 ]] && die "Brak klucza awaryjnego (słowo AWARYJNY w podpisie). Bez niego zgubione klucze = wyjazd do automatu."
    warn "Brak klucza awaryjnego (REQUIRE_AWARYJNY=0)."
  fi
  (( emerg > 1 )) && warn "Kluczy awaryjnych jest $emerg (zwykle wystarcza jeden)."
  (( n - emerg > 0 )) || die "W pliku są tylko klucze awaryjne. Dodaj klucze adminów."
  say "Kluczy: $n (adminów: $((n-emerg)), awaryjnych: $emerg)."
}

# SSH_CONNECTION bieżącej sesji ("ip port ip port"). sudo go usuwa, więc szukamy w procesach nadrzędnych.
find_ssh_connection() {
  local pid=$$ v
  [[ -n ${SSH_CONNECTION:-} ]] && { echo "$SSH_CONNECTION"; return; }
  while [[ -n $pid && $pid -gt 1 ]]; do
    v="$(tr '\0' '\n' 2>/dev/null < "/proc/$pid/environ" | sed -n 's/^SSH_CONNECTION=//p' | head -n1)"
    [[ -n $v ]] && { echo "$v"; return; }
    pid="$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ')"
  done
}

# Ustala, jak zalogowała się bieżąca sesja: SESSION=lokalna|klucz|haslo|nieznana, SESSION_FP=odcisk klucza.
detect_session() {
  SESSION=lokalna; SESSION_FP=""; SESSION_FROM=""
  local conn ip port line
  conn="$(find_ssh_connection)"
  [[ -z $conn ]] && return
  read -r ip port _ <<<"$conn"
  SESSION_FROM="$ip"
  line="$( { journalctl --no-pager -o cat -t sshd -t sshd-session 2>/dev/null; cat /var/log/auth.log 2>/dev/null; } \
           | grep -F " from $ip port $port " | grep 'Accepted ' | sed 's/.*Accepted /Accepted /' | tail -n1)"
  case $(awk '{print $2}' <<<"$line") in
    publickey) SESSION=klucz; SESSION_FP="$(grep -o 'SHA256:[A-Za-z0-9+/=]*' <<<"$line" | head -n1)" ;;
    password|keyboard-interactive*) SESSION=haslo ;;
    *) SESSION=nieznana ;;
  esac
}

# ===========================================================================
if [[ $MODE == sprawdz ]]; then
  step "Sprawdzenie pliku z kluczami: $SRC"
  check_keys
  okm "Plik jest poprawny."
  exit 0
fi

[[ $EUID -eq 0 ]] || die "Uruchom przez sudo: sudo ./06-ssh-klucze.sh   (samo sprawdzenie pliku: ./06-ssh-klucze.sh --sprawdz)"
SSHD="$(command -v sshd || echo /usr/sbin/sshd)"
[[ -x $SSHD ]] || die "Nie znaleziono sshd (czy jest zainstalowany openssh-server?)."
id "$SSH_USER" &>/dev/null || die "Konto '$SSH_USER' nie istnieje."

BK="/root/kwiatomat-backup-klucze-$TS"
install -d -m 0700 "$BK"
exec > >(tee -a "$BK/przebieg.log") 2>&1

step "Kwiatomat: logowanie SSH kluczami ($(hostname), konto $SSH_USER)"

# ---------------------------------------------------------------------------
step "1/5 Sprawdzenie pliku z kluczami: $SRC"
check_keys

# ---------------------------------------------------------------------------
step "2/5 Jak zalogowana jest ta sesja"
detect_session
DISABLE_PW=0
case $SESSION in
  lokalna)
    okm "Sesja lokalna (monitor albo NoMachine): logowanie SSH hasłem zostanie wyłączone."
    DISABLE_PW=1 ;;
  klucz)
    SESSION_KEY="$(awk -v f="$SESSION_FP" '$1==f {$1=""; sub(/^ /,""); print; exit}' "$TMP/odciski")"
    if [[ -n $SESSION_FP && -n $SESSION_KEY ]]; then
      okm "Sesja SSH z $SESSION_FROM zalogowana kluczem '$SESSION_KEY', który jest w pliku."
      okm "Logowanie SSH hasłem zostanie wyłączone."
      DISABLE_PW=1
    elif [[ $FORCE == 1 ]]; then
      warn "Ta sesja używa klucza $SESSION_FP, którego NIE ma w pliku (FORCE=1: kontynuuję)."
      DISABLE_PW=1
    else
      die "Ta sesja używa klucza $SESSION_FP, którego NIE ma w $SRC. Po zmianie straciłbyś nim dostęp.
Dopisz go do pliku albo uruchom skrypt z sesji z innym kluczem z pliku (wymuszenie: FORCE=1). Niczego nie zmieniono."
    fi ;;
  haslo)
    if [[ $FORCE == 1 ]]; then
      warn "Sesja SSH z $SESSION_FROM zalogowana HASŁEM (FORCE=1: wyłączam hasło mimo to)."; DISABLE_PW=1
    else
      warn "Sesja SSH z $SESSION_FROM zalogowana HASŁEM: logowanie kluczem nie jest jeszcze sprawdzone."
      warn "Teraz tylko instaluję klucze. Hasło DALEJ DZIAŁA."
    fi ;;
  nieznana)
    if [[ $FORCE == 1 ]]; then
      warn "Nie udało się ustalić sposobu logowania sesji z $SESSION_FROM (FORCE=1: wyłączam hasło)."; DISABLE_PW=1
    else
      warn "Nie udało się ustalić, jak zalogowała się sesja SSH z $SESSION_FROM (brak wpisu w dzienniku)."
      warn "Teraz tylko instaluję klucze. Hasło DALEJ DZIAŁA."
    fi ;;
esac

# ---------------------------------------------------------------------------
step "3/5 Instalacja kluczy w $AK"
cp -a /etc/ssh/sshd_config /etc/ssh/sshd_config.d "$BK/"
[[ -d $AK_DIR ]] && cp -a "$AK_DIR" "$BK/authorized_keys"
okm "Kopia konfiguracji SSH: $BK"

restore() {
  cp -a "$BK/sshd_config" /etc/ssh/sshd_config
  rm -rf /etc/ssh/sshd_config.d && cp -a "$BK/sshd_config.d" /etc/ssh/sshd_config.d
  rm -rf "$AK_DIR"; [[ -d $BK/authorized_keys ]] && cp -a "$BK/authorized_keys" "$AK_DIR"
  warn "Przywrócono konfigurację SSH z $BK."
}

if [[ -f $AK ]]; then   # co się zmienia względem poprzedniej wersji
  grep -Ev '^\s*(#|$)' "$AK" | awk '{$1=$2=""; sub(/^  /,""); print}' | sort > "$TMP/stare"
  awk '{$1=$2=""; sub(/^  /,""); print}' "$TMP/klucze" | sort > "$TMP/nowe"
  comm -13 "$TMP/stare" "$TMP/nowe" | sed 's/^/    + dodany:  /'
  comm -23 "$TMP/stare" "$TMP/nowe" | sed 's/^/    - usunięty: /'
  cmp -s <(grep -Ev '^\s*(#|$)' "$AK") "$TMP/klucze" && say "Klucze bez zmian względem zainstalowanych."
fi
install -d -m 0755 -o root -g root "$AK_DIR"
{ echo "# Zarządzane przez 06-ssh-klucze.sh ($TS). Nie edytuj tutaj: zmień klucze/$SSH_USER i uruchom skrypt."
  cat "$TMP/klucze"; } > "$TMP/ak"
install -m 0644 -o root -g root "$TMP/ak" "$AK"
okm "Zainstalowano $AK (root:root, 644)."

HOME_AK="$(getent passwd "$SSH_USER" | cut -d: -f6)/.ssh/authorized_keys"
if [[ -f $HOME_AK ]] && grep -Eqv '^\s*(#|$)' "$HOME_AK"; then
  warn "W $HOME_AK są klucze, które PRZESTANĄ działać (plik nie jest już używany):"
  grep -Ev '^\s*(#|$)' "$HOME_AK" | awk '{print "      ", $NF}'
  warn "Jeśli mają działać dalej, dopisz je do $SRC. Plik zostaje nietknięty."
fi

# ---------------------------------------------------------------------------
step "4/5 Konfiguracja serwera SSH ($CONF)"
{
  echo "# Kwiatomat: logowanie SSH kluczami (06-ssh-klucze.sh, $TS)."
  echo "# Klucze: $AK_DIR/<konto>, właściciel root. Plik ~/.ssh/authorized_keys NIE jest używany."
  echo "AuthorizedKeysFile $AK_DIR/%u"
  echo "PubkeyAuthentication yes"
  if [[ $DISABLE_PW == 1 ]]; then
    echo "# Tylko klucze: hasło przez SSH wyłączone (hasło konta działa dalej dla sudo, monitora i NoMachine)."
    echo "PasswordAuthentication no"
    echo "KbdInteractiveAuthentication no"
    echo "AuthenticationMethods publickey"
  else
    echo "# Etap przejściowy: hasło przez SSH jeszcze działa. Uruchom skrypt ponownie z sesji zalogowanej kluczem."
  fi
} > "$CONF"
chmod 0644 "$CONF"

if ! "$SSHD" -t 2>"$TMP/sshd-t.err"; then
  cat "$TMP/sshd-t.err"; restore
  die "Błąd składni konfiguracji SSH: przywrócono kopię, nic nie przeładowano."
fi
# Sprawdzenie, co sshd NAPRAWDĘ zastosuje dla konta kw4 (wykrywa nadpisanie przez inne pliki lub bloki Match)
"$SSHD" -T -C "user=$SSH_USER,host=kwiatomat-test,addr=192.168.46.200" 2>/dev/null > "$TMP/sshd-T"
val() { awk -v k="$1" '$1==k {$1=""; sub(/^ /,""); print; exit}' "$TMP/sshd-T"; }
ERR=0
expect() { local v; v="$(val "$1")"; [[ $v == "$2" ]] || { bad "$1 = '$v' (oczekiwano '$2')"; ERR=1; }; }
expect authorizedkeysfile "$AK_DIR/%u"
expect pubkeyauthentication yes
if [[ $DISABLE_PW == 1 ]]; then
  expect passwordauthentication no
  expect kbdinteractiveauthentication no
  expect authenticationmethods publickey
fi
if [[ $ERR == 1 ]]; then
  say "Inny plik konfiguracji albo blok Match nadpisuje te ustawienia:"
  grep -rnEi '^\s*(AuthorizedKeysFile|PasswordAuthentication|KbdInteractiveAuthentication|AuthenticationMethods|PubkeyAuthentication|Match)\b' \
    /etc/ssh/sshd_config /etc/ssh/sshd_config.d/ | sed 's/^/      /'
  restore
  die "Konfiguracja SSH nie działa zgodnie z oczekiwaniem: przywrócono kopię, nic nie przeładowano."
fi
okm "Składnia poprawna, ustawienia dla konta $SSH_USER sprawdzone (sshd -T)."

systemctl reload ssh 2>/dev/null || systemctl restart ssh
okm "SSH przeładowany. Bieżąca sesja nie zostanie przerwana."

# ---------------------------------------------------------------------------
step "5/5 Podsumowanie"
SSH_PORT="$(val port)"; SSH_PORT="${SSH_PORT:-22}"
say "SSH:   $(grep -E '^(port|allowusers|passwordauthentication|authenticationmethods|authorizedkeysfile) ' "$TMP/sshd-T" | tr '\n' ' ')"
say "Klucze: $AK"
say "Kopia:  $BK"

if [[ $DISABLE_PW == 1 ]]; then
  cat <<EOF

${c_y}================ TERAZ SPRAWDŹ (tej sesji NIE zamykaj) ================${c_0}
W NOWYM oknie na laptopie:
1. Logowanie kluczem działa:
     ssh -p $SSH_PORT $SSH_USER@<adres-kwiatomatu>
2. Hasło jest odrzucane (oczekiwane: "Permission denied (publickey)."):
     ssh -p $SSH_PORT -o PubkeyAuthentication=no $SSH_USER@<adres-kwiatomatu>

Jeśli logowanie kluczem NIE działa, cofnij w TEJ sesji (hasło wróci):
     sudo rm $CONF && sudo systemctl reload ssh
EOF
else
  cat <<EOF

${c_y}================ KLUCZE ZAINSTALOWANE, HASŁO NADAL DZIAŁA ================${c_0}
1. Tej sesji NIE zamykaj. W NOWYM oknie zaloguj się kluczem (bez możliwości użycia hasła):
     ssh -p $SSH_PORT -o PasswordAuthentication=no $SSH_USER@<adres-kwiatomatu>
2. W tamtej sesji uruchom skrypt jeszcze raz: wtedy wyłączy logowanie hasłem.
     cd $DIR && sudo ./06-ssh-klucze.sh
EOF
fi
echo
