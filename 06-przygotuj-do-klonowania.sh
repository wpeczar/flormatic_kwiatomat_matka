#!/usr/bin/env bash
# Kwiatomat: sprzątanie dysku przed klonowaniem (klonowanie wykonuje osobne urządzenie).
#
# Skrypt robi TYLKO trzy rzeczy:
#   1. u wszystkich użytkowników (i roota) usuwa historię poleceń, ~/.cache/* i known_hosts,
#   2. kasuje cache apt oraz zawartość /tmp i /var/tmp,
#   3. czyści wszystkie logi w /var/log i dziennik systemowy (journald).
#
# Niczego poza tym nie zmienia: SSH, UFW, fail2ban, VPN, NoMachine, aplikacja, nazwa hosta,
# machine-id i klucze SSH zostają bez zmian. Komputer NIE jest wyłączany.
#
# Uruchom jako root:   sudo ./06-przygotuj-do-klonowania.sh

set -uo pipefail
export LC_ALL=C.UTF-8
c_g=$'\033[1;32m'; c_y=$'\033[1;33m'; c_b=$'\033[1;36m'; c_r=$'\033[1;31m'; c_0=$'\033[0m'
step() { printf '\n%s======== %s ========%s\n' "$c_b" "$*" "$c_0"; }
say()  { printf '  %s\n' "$*"; }
okm()  { printf '  %s✔ %s%s\n' "$c_g" "$*" "$c_0"; }
warn() { printf '  %s! %s%s\n' "$c_y" "$*" "$c_0"; }
die()  { printf '%sBŁĄD: %s%s\n' "$c_r" "$*" "$c_0" >&2; exit 1; }

[[ $EUID -eq 0 ]] || die "Uruchom przez sudo: sudo ./06-przygotuj-do-klonowania.sh"

step "Kwiatomat: sprzątanie przed klonowaniem ($(hostname))"
say "Zajęte miejsce przed: $(df -h --output=used / | tail -n1 | xargs)"

# ----------------------------------------------------------------------------
step "1/3 Historia poleceń, ~/.cache i known_hosts"
HIST_FILES=(.bash_history .zsh_history .python_history .lesshst .viminfo .wget-hsts .mysql_history .psql_history .sqlite_history .node_repl_history)
for h in /root /home/*; do
  [[ -d $h ]] || continue
  for f in "${HIST_FILES[@]}"; do rm -f "$h/$f"; done
  if [[ -d $h/.cache ]]; then
    find "$h/.cache" -mindepth 1 -maxdepth 1 -exec rm -rf {} + 2>/dev/null
  fi
  rm -f "$h/.ssh/known_hosts" "$h/.ssh/known_hosts.old"
  okm "$h"
done

# ----------------------------------------------------------------------------
step "2/3 Cache apt, /tmp, /var/tmp"
apt-get clean && okm "Wyczyszczono cache apt."
# Pomijane: pliki ukryte (np. gniazda X11 i NoMachine w /tmp/.X11-unix) oraz prywatne katalogi
# działających usług (systemd-private-*, snap-private-tmp) - ich usunięcie psuje uruchomione programy.
for d in /tmp /var/tmp; do
  find "$d" -mindepth 1 -maxdepth 1 ! -name '.*' ! -name 'systemd-private-*' ! -name 'snap-private-tmp' \
       -exec rm -rf {} + 2>/dev/null
  okm "Wyczyszczono $d"
done

# ----------------------------------------------------------------------------
step "3/3 Logi (/var/log i dziennik systemowy)"
journalctl --rotate >/dev/null 2>&1
journalctl --vacuum-time=1s >/dev/null 2>&1
okm "Wyczyszczono dziennik systemowy (journald)."
# Stare, spakowane i rotowane logi - usuń
find /var/log -type f \( -name '*.gz' -o -name '*.xz' -o -name '*.[0-9]' -o -name '*.old' \) -delete
# Bieżące logi - wyzeruj (pliki zostają, żeby usługi mogły dalej do nich pisać)
find /var/log -type f ! -path '/var/log/journal/*' -exec truncate -s 0 {} +
okm "Wyczyszczono logi w /var/log."

# ----------------------------------------------------------------------------
step "Gotowe"
say "Zajęte miejsce po: $(df -h --output=used / | tail -n1 | xargs)"
cat <<EOF

  Historia BIEŻĄCEJ sesji terminala zapisze się przy jej zamknięciu. Aby jej nie zapisać,
  zakończ sesję poleceniami:
      history -c && exit
  (w sesji roota, a potem tak samo w sesji kw4)

  Teraz możesz wyłączyć komputer i sklonować dysk.
EOF
