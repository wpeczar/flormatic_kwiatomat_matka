#!/usr/bin/env bash
# Kwiatomat: wdrożenie wersji K3.9 na automaty, które już pracują. Uruchamiasz na LAPTOPIE (Linux/WSL),
# z katalogu projektu; skrypt łączy się z automatami przez SSH (port 2254, konto kw4).
#
# Użycie:
#   ./08-wdrozenie.sh <adres> [<adres>...]           wdrożenie na podane automaty (po kolei)
#   ./08-wdrozenie.sh -f automaty.txt                adresy z pliku (jeden w linii, # = komentarz)
#   ./08-wdrozenie.sh --sprawdz <adres>...           tylko sprawdza stan automatów, niczego nie zmienia
#
# Co robi na każdym automacie:
#   1. wgrywa skrypty 03, 04, 05, 07 i plik kluczy do /home/kw4/scripts/,
#   2. uruchamia 03-zmiany-bezpieczenstwa.sh (bez pytań; blokada pendrive'ów tylko z USB_STORAGE_OFF=1),
#   3. uruchamia 05-ssh-klucze.sh, sprawdza nowe logowanie kluczem, uruchamia 05 ponownie z sesji
#      zalogowanej kluczem (wtedy wyłącza logowanie SSH hasłem) i sprawdza, że hasło jest odrzucane,
#   4. podmienia menu SSH (~/.bashrc, poprzednie zostaje jako kopia),
#   5. zapisuje wersję w /etc/kwiatomat/wersja i pokazuje stan automatu.
#
# Zabezpieczenie przed odcięciem: przez cały czas jest otwarte pierwsze połączenie SSH (ControlMaster).
# Jeśli nowe logowanie kluczem nie działa, skrypt przez nie cofa zmianę z 05 (hasło przez SSH wraca).
# Przy pierwszym błędzie skrypt kończy pracę i nie przechodzi do kolejnych automatów.
#
# Hasło kw4 (do sudo) skrypt pyta raz i przekazuje do sudo przez SSH (nie trafia na dysk ani do logu).
# Twój klucz SSH musi być w klucze/kw4 i dostępny dla ssh (agent albo ~/.ssh/config); inny plik:
#   SSH_KEY=~/.ssh/id_ed25519 ./08-wdrozenie.sh <adres>
# Log przebiegu: logi-wdrozen/ (poza gitem: zawiera adresy automatów).

set -uo pipefail
export LC_ALL=C.UTF-8

WERSJA="K3.9"
PORT="${PORT:-2254}"
U="${SSH_USER:-kw4}"
REMOTE_DIR="/home/$U/scripts"
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"

c_g=$'\033[1;32m'; c_y=$'\033[1;33m'; c_r=$'\033[1;31m'; c_b=$'\033[1;36m'; c_0=$'\033[0m'
head1() { printf '\n%s################ %s ################%s\n' "$c_b" "$*" "$c_0"; }
step()  { printf '\n%s======== %s ========%s\n' "$c_b" "$*" "$c_0"; }
say()   { printf '  %s\n' "$*"; }
okm()   { printf '  %s✔ %s%s\n' "$c_g" "$*" "$c_0"; }
warn()  { printf '  %s! %s%s\n' "$c_y" "$*" "$c_0"; }
bad()   { printf '  %s✘ %s%s\n' "$c_r" "$*" "$c_0"; }
die()   { printf '%sBŁĄD: %s%s\n' "$c_r" "$*" "$c_0" >&2; exit 1; }

# ---------------------------------------------------------------------------- argumenty
MODE=wdroz; HOSTS=()
while (( $# )); do
  case $1 in
    -h|--help) sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    --sprawdz) MODE=sprawdz ;;
    -f) [[ -f ${2:-} ]] || die "Brak pliku z adresami: ${2:-}"
        while read -r a _; do [[ -z $a || $a == \#* ]] || HOSTS+=("$a"); done < <(tr -d '\r' < "$2")
        shift ;;
    -*) die "Nieznana opcja: $1 (pomoc: $0 --help)" ;;
    *)  HOSTS+=("$1") ;;
  esac
  shift
done
(( ${#HOSTS[@]} )) || die "Podaj adres automatu (pomoc: $0 --help)."

for f in 03-zmiany-bezpieczenstwa.sh 04-aktualizacja-reczna.sh 05-ssh-klucze.sh 07-po-klonowaniu.sh \
         klucze/kw4 konsolka_09_12_2026/.bashrc-kwiatomat; do
  [[ -f $DIR/$f ]] || die "Brak pliku $f w $DIR."
done

SSH=(ssh -p "$PORT" -o StrictHostKeyChecking=accept-new -o ConnectTimeout=20
     -o ServerAliveInterval=15 -o ServerAliveCountMax=4 -o LogLevel=ERROR)
[[ -n ${SSH_KEY:-} ]] && SSH+=(-i "$SSH_KEY" -o IdentitiesOnly=yes)
# Nowe połączenie tylko kluczem (bez hasła, bez wspólnego połączenia ControlMaster)
KEYONLY=(-o ControlPath=none -o PasswordAuthentication=no -o KbdInteractiveAuthentication=no)

TMP="$(mktemp -d)"
CTL="$TMP/ctl-%C"
cleanup() {
  for h in "${HOSTS[@]}"; do "${SSH[@]}" -o ControlPath="$CTL" -O exit "$U@$h" >/dev/null 2>&1; done
  rm -rf "$TMP"
}
trap cleanup EXIT

install -d -m 0700 "$DIR/logi-wdrozen"
LOG="$DIR/logi-wdrozen/$MODE-$WERSJA-$TS.log"
exec > >(tee -a "$LOG") 2>&1

# ---------------------------------------------------------------------------- wersja w projekcie
COMMIT="$(git -C "$DIR" rev-parse --short HEAD 2>/dev/null || echo brak-gita)"
if [[ $MODE == wdroz ]]; then
  if [[ -n $(git -C "$DIR" status --porcelain -- . ':!logi-wdrozen' 2>/dev/null) ]]; then
    [[ ${ALLOW_DIRTY:-0} == 1 ]] || die "W projekcie są niezatwierdzone zmiany: wdrażamy tylko zatwierdzoną wersję (git status). Wymuszenie: ALLOW_DIRTY=1."
    warn "Niezatwierdzone zmiany w projekcie (ALLOW_DIRTY=1)."; COMMIT="$COMMIT-zmienione"
  fi
  TAG_COMMIT="$(git -C "$DIR" rev-parse --short "version/$WERSJA" 2>/dev/null || true)"
  if [[ -z $TAG_COMMIT ]]; then
    warn "Brak gałęzi version/$WERSJA w repozytorium."
  elif [[ $TAG_COMMIT != "${COMMIT%-zmienione}" ]]; then
    warn "Bieżący commit ($COMMIT) różni się od version/$WERSJA ($TAG_COMMIT)."
    [[ ${ALLOW_OTHER_COMMIT:-0} == 1 ]] || die "Przełącz się na wersję: git checkout version/$WERSJA (wymuszenie: ALLOW_OTHER_COMMIT=1)."
  fi
fi

# ---------------------------------------------------------------------------- pomocnicze
# r <opcje ssh...> -- <polecenie>: polecenie na automacie bez sudo
r() { local o=(); while [[ $1 != -- ]]; do o+=("$1"); shift; done; shift; "${SSH[@]}" "${o[@]}" "$U@$H" "$@"; }
# rs <opcje ssh...> -- <polecenie>: polecenie jako root (hasło do sudo przez stdin, nie przez wiersz poleceń)
rs() { local o=(); while [[ $1 != -- ]]; do o+=("$1"); shift; done; shift
       printf '%s\n' "$PW" | "${SSH[@]}" "${o[@]}" "$U@$H" "sudo -S -p '' $*"; }
# rss <opcje ssh...>: skrypt ze stdin wykonany jako root (sudo czyta hasło z pierwszej linii, bash resztę)
rss() { { printf '%s\n' "$PW"; cat; } | "${SSH[@]}" "$@" "$U@$H" "sudo -S -p '' bash -s"; }
M=(-o ControlPath="$CTL")   # przez otwarte pierwsze połączenie

keys_hash_local() { tr -d '\r' < "$DIR/klucze/kw4" | grep -Ev '^\s*(#|$)' | awk '{print $1, $2}' | sort | sha256sum | cut -c1-16; }
KEYS_LOCAL="$(keys_hash_local)"
BASHRC_LOCAL="$(sha256sum < "$DIR/konsolka_09_12_2026/.bashrc-kwiatomat" | cut -c1-16)"

# Stan automatu (tylko odczyt). Wynik 0 = wszystko zgodne z K3.9.
stan() {
  local out err=0
  out="$(rss "${M[@]}" <<'EOF' 2>/dev/null
echo "wersja=$(head -n1 /etc/kwiatomat/wersja 2>/dev/null || echo brak)"
sshd -T 2>/dev/null | awk '$1~/^(passwordauthentication|authenticationmethods|authorizedkeysfile|permitrootlogin|allowusers)$/ {print $1"="$2}'
echo "klucze=$( [ -f /etc/ssh/authorized_keys/kw4 ] && grep -Ev '^\s*(#|$)' /etc/ssh/authorized_keys/kw4 | awk '{print $1, $2}' | sort | sha256sum | cut -c1-16 || echo brak)"
echo "bashrc=$(sha256sum < /home/kw4/.bashrc | cut -c1-16)"
echo "skrypt07=$( [ -x /home/kw4/scripts/07-po-klonowaniu.sh ] && echo jest || echo brak)"
for s in vending-app flormatic-display-guard ssh fail2ban; do echo "usluga_$s=$(systemctl is-active $s)"; done
echo "auto_aktualizacje=$( [ -f /etc/apt/apt.conf.d/99-kwiatomat-bez-auto-aktualizacji ] && echo wylaczone || echo WLACZONE)"
EOF
)" || { bad "Nie udało się odczytać stanu (sudo?)."; return 1; }
  v() { sed -n "s/^$1=//p" <<<"$out" | head -n1; }
  chk() { if [[ $(v "$1") == "$2" ]]; then okm "$3: $(v "$1")"; else bad "$3: $(v "$1") (oczekiwano: $2)"; err=1; fi; }
  say "Wersja:              $(v wersja)"
  chk passwordauthentication no "SSH hasłem"
  chk authenticationmethods publickey "SSH metody"
  chk authorizedkeysfile "/etc/ssh/authorized_keys/%u" "SSH plik kluczy"
  chk permitrootlogin no "SSH root"
  chk klucze "$KEYS_LOCAL" "Klucze zgodne z klucze/kw4"
  chk bashrc "$BASHRC_LOCAL" "Menu SSH (.bashrc) zgodne z projektem"
  chk skrypt07 jest "Skrypt 07 w $REMOTE_DIR"
  chk auto_aktualizacje wylaczone "Automatyczne aktualizacje"
  for s in vending-app flormatic-display-guard ssh fail2ban; do chk "usluga_$s" active "Usługa $s"; done
  return $err
}

# Cofnięcie zmiany z 05 przez otwarte pierwsze połączenie: logowanie hasłem przez SSH wraca.
cofnij_05() {
  warn "Cofam wyłączenie hasła (05) przez otwarte połączenie..."
  if rs "${M[@]}" -- sh -c "'rm -f /etc/ssh/sshd_config.d/00-kwiatomat-klucze.conf && systemctl reload ssh'"; then
    warn "Cofnięto: logowanie SSH hasłem działa jak przed 05. Klucze w /etc/ssh/authorized_keys/kw4 zostały."
  else
    bad "Nie udało się cofnąć! Zaloguj się przez NoMachine albo przy monitorze i wykonaj:"
    bad "  sudo rm /etc/ssh/sshd_config.d/00-kwiatomat-klucze.conf && sudo systemctl reload ssh"
  fi
}

# Hasło do sudo: pytamy raz; jeśli na danym automacie nie pasuje, pytamy o nie ponownie.
PW=""
sprawdz_sudo() {
  local i
  for i in 0 1 2 3; do
    if [[ -n $PW ]] && rs "${M[@]}" -- true </dev/null >/dev/null 2>&1; then return 0; fi
    [[ -n $PW ]] && warn "Hasło nie pasuje do sudo na $H."
    (( i < 3 )) || break
    read -rsp "  Hasło konta $U (sudo) na $H: " PW </dev/tty; echo
  done
  return 1
}

# ---------------------------------------------------------------------------- jeden automat
wdroz() {
  local out
  step "1/6 Połączenie z $H (port $PORT)"
  "${SSH[@]}" -o ControlMaster=yes -o ControlPath="$CTL" -o ControlPersist=yes -fN "$U@$H" \
    || { bad "Nie można połączyć się z $H."; return 1; }
  okm "Połączono. To połączenie zostaje otwarte do końca (zabezpieczenie przed odcięciem)."
  sprawdz_sudo || { bad "Brak poprawnego hasła do sudo."; return 1; }
  say "Host: $(r "${M[@]}" -- hostname)   Wersja przed: $(r "${M[@]}" -- 'head -n1 /etc/kwiatomat/wersja 2>/dev/null || echo brak')"

  step "2/6 Wgrywanie plików do $REMOTE_DIR"
  local st="$TMP/pakiet"; rm -rf "$st"; install -d "$st/klucze"
  cp "$DIR"/0{3,4,5,7}-*.sh "$st/"
  cp "$DIR/klucze/kw4" "$st/klucze/kw4"
  cp "$DIR/konsolka_09_12_2026/.bashrc-kwiatomat" "$st/bashrc-kwiatomat"
  echo "$WERSJA $COMMIT $TS" > "$st/WERSJA"
  # Katalog scripts: polecenia idą jako kw4 (bez sudo), więc nowy katalog od razu należy do kw4.
  out="$(r "${M[@]}" -- "d=$REMOTE_DIR
    if [ -d \"\$d\" ]; then
      if [ -w \"\$d\" ] && [ \"\$(stat -c %U \"\$d\")\" = $U ]; then echo jest; else echo \"zly \$(stat -c '%U:%G %A' \"\$d\")\"; fi
    elif [ -e \"\$d\" ]; then echo nie-katalog
    else mkdir -m 755 \"\$d\" && echo utworzony; fi")" || { bad "Nie udało się sprawdzić katalogu $REMOTE_DIR."; return 1; }
  case $out in
    jest)       okm "Katalog $REMOTE_DIR jest (właściciel $U)." ;;
    utworzony)  okm "Katalogu $REMOTE_DIR nie było: utworzono go jako $U ($(r "${M[@]}" -- "stat -c '%U:%G %A' $REMOTE_DIR"))." ;;
    nie-katalog) bad "$REMOTE_DIR istnieje, ale nie jest katalogiem. Usuń go albo zmień nazwę i uruchom ponownie."; return 1 ;;
    zly*)       bad "Katalog $REMOTE_DIR należy do innego konta albo kw4 nie może do niego pisać (${out#zly })."
                bad "Popraw na automacie: sudo chown -R $U:$U $REMOTE_DIR"; return 1 ;;
    *)          bad "Nieoczekiwany wynik sprawdzenia $REMOTE_DIR: $out"; return 1 ;;
  esac
  tar -C "$st" -cf - . | r "${M[@]}" -- "tar --no-overwrite-dir -xf - -C $REMOTE_DIR && chmod 755 $REMOTE_DIR/0*.sh" \
    || { bad "Nie udało się wgrać plików."; return 1; }
  okm "Wgrano: $(cd "$st" && ls -A | tr '\n' ' ')"

  step "3/6 Zmiany bezpieczeństwa (03)"
  rs "${M[@]}" -- env USB_STORAGE_OFF="${USB_STORAGE_OFF:-0}" bash "$REMOTE_DIR/03-zmiany-bezpieczenstwa.sh" \
    | sed 's/^/    │ /'
  (( PIPESTATUS[0] == 0 )) || { bad "Skrypt 03 zakończył się błędem (log wyżej; kopia w /root/kwiatomat-backup-*)."; return 1; }
  if ! r -o ControlPath=none -o BatchMode=yes -- true 2>"$TMP/err" && ! grep -q 'Permission denied' "$TMP/err"; then
    bad "Po 03 serwer SSH nie przyjmuje nowych połączeń: $(cat "$TMP/err")"
    bad "Przywróć konfigurację SSH z /root/kwiatomat-backup-* (instrukcja na końcu wyniku 03)."
    return 1
  fi
  okm "Skrypt 03 zakończony, serwer SSH przyjmuje nowe połączenia."

  step "4/6 Logowanie SSH kluczami (05)"
  rs "${M[@]}" -- bash "$REMOTE_DIR/05-ssh-klucze.sh" | sed 's/^/    │ /'
  (( PIPESTATUS[0] == 0 )) || { bad "Skrypt 05 zakończył się błędem (log wyżej)."; return 1; }
  say "Nowe logowanie samym kluczem..."
  if ! r "${KEYONLY[@]}" -- true 2>"$TMP/err"; then
    bad "Logowanie kluczem NIE działa: $(cat "$TMP/err")"
    say "Czy Twój klucz jest w klucze/kw4 i w agencie ssh (ssh-add -l)? Inny plik: SSH_KEY=..."
    cofnij_05; return 1
  fi
  okm "Logowanie kluczem działa."
  say "Ponownie 05, z sesji zalogowanej kluczem (wyłącza logowanie SSH hasłem)..."
  rs "${KEYONLY[@]}" -- bash "$REMOTE_DIR/05-ssh-klucze.sh" | sed 's/^/    │ /'
  (( PIPESTATUS[0] == 0 )) || { bad "Drugie uruchomienie 05 zakończyło się błędem."; cofnij_05; return 1; }
  if ! r "${KEYONLY[@]}" -- true 2>"$TMP/err"; then
    bad "Po wyłączeniu hasła logowanie kluczem NIE działa: $(cat "$TMP/err")"; cofnij_05; return 1
  fi
  okm "Logowanie kluczem działa po wyłączeniu hasła."
  r -o ControlPath=none -o BatchMode=yes -o PubkeyAuthentication=no -- true 2>"$TMP/err"
  if grep -q 'Permission denied (publickey)' "$TMP/err"; then
    okm "Logowanie hasłem odrzucane: $(tr -d '\r' < "$TMP/err" | tail -n1)"
  else
    bad "Hasło nie jest odrzucane tak, jak powinno: $(cat "$TMP/err")"; return 1
  fi

  step "5/6 Menu SSH (~/.bashrc)"
  out="$(r "${M[@]}" -- "set -e; cd ~; if ! cmp -s .bashrc $REMOTE_DIR/bashrc-kwiatomat; then
            cp -a .bashrc .bashrc.przed-$WERSJA-$TS; install -m 644 $REMOTE_DIR/bashrc-kwiatomat .bashrc
            echo podmienione; else echo bez-zmian; fi")" || { bad "Nie udało się podmienić ~/.bashrc."; return 1; }
  if [[ $out == podmienione ]]; then okm "Menu podmienione (poprzednie: ~/.bashrc.przed-$WERSJA-$TS)."
  else okm "Menu już było aktualne."; fi

  step "6/6 Zapis wersji i stan automatu"
  rs "${M[@]}" -- sh -c "'install -d -m 755 /etc/kwiatomat && printf \"%s\n\" \"$WERSJA $COMMIT $TS\" > /etc/kwiatomat/wersja'" \
    && okm "Zapisano /etc/kwiatomat/wersja: $WERSJA $COMMIT $TS" || warn "Nie udało się zapisać wersji."
  stan || { bad "Zmiany wykonane, ale stan automatu nie zgadza się z $WERSJA (pozycje ✘ wyżej)."; return 1; }
}

# ---------------------------------------------------------------------------- główna pętla
head1 "Kwiatomat $WERSJA ($COMMIT): $( [[ $MODE == wdroz ]] && echo wdrożenie || echo sprawdzenie) na ${#HOSTS[@]} automat(ach)"
say "Automaty: ${HOSTS[*]}"
say "Blokada pendrive'ów: $( [[ ${USB_STORAGE_OFF:-0} == 1 ]] && echo TAK || echo nie)   Log: $LOG"

OK=(); FAIL=()
for H in "${HOSTS[@]}"; do
  head1 "$H"
  if [[ $MODE == sprawdz ]]; then
    if ! "${SSH[@]}" -o ControlMaster=yes -o ControlPath="$CTL" -o ControlPersist=yes -fN "$U@$H"; then
      bad "Nie można połączyć się z $H."; FAIL+=("$H"); continue
    fi
    sprawdz_sudo && stan && OK+=("$H") || FAIL+=("$H")
  else
    if wdroz; then
      OK+=("$H"); okm "$H: wdrożono $WERSJA."
    else
      FAIL+=("$H"); bad "$H: problem przy wdrożeniu. Kolejnych automatów nie ruszam."
      break
    fi
  fi
  "${SSH[@]}" -o ControlPath="$CTL" -O exit "$U@$H" >/dev/null 2>&1
done

head1 "Podsumowanie"
(( ${#OK[@]} ))   && okm "Zgodne z $WERSJA: ${OK[*]}"
(( ${#FAIL[@]} )) && bad "Problem: ${FAIL[*]}"
for h in "${HOSTS[@]}"; do [[ " ${OK[*]} ${FAIL[*]} " == *" $h "* ]] || warn "Pominięte: $h"; done
if [[ $MODE == wdroz && ${#OK[@]} -gt 0 ]]; then
  say "Na automatach sprawdź jeszcze ręcznie: sprzedaż testową, dotyk, Modbus, NoMachine."
  say "Karta dźwiękowa zniknie dopiero po restarcie (sudo reboot w dogodnym momencie)."
fi
say "Log: $LOG"
(( ${#FAIL[@]} == 0 ))
