#!/usr/bin/env bash
# Kwiatomat: naprawa po sklonowaniu dysku.
#
# Usuwa komunikat GRUB przy starcie:
#   "błąd: błędny blok środowiska. Naciśnięcie dowolnego klawisza kontynuuje..."
# Przyczyna: uszkodzony (zwykle wyzerowany) plik /boot/grub/grubenv, w którym GRUB zapisuje
# między uruchomieniami, czy poprzedni start się udał. Przez to kończą się też błędem usługi
# grub-common i grub-initrd-fallback.
#
# Uruchom na sklonowanym automacie jako root (bez pytań; poprawnego pliku nie zmienia):
#   sudo ./07-po-klonowaniu.sh
# Potem zrestartuj komputer i sprawdź, czy komunikat zniknął.

set -uo pipefail
export LC_ALL=C.UTF-8
c_g=$'\033[1;32m'; c_y=$'\033[1;33m'; c_b=$'\033[1;36m'; c_r=$'\033[1;31m'; c_0=$'\033[0m'
step() { printf '\n%s======== %s ========%s\n' "$c_b" "$*" "$c_0"; }
say()  { printf '  %s\n' "$*"; }
okm()  { printf '  %s✔ %s%s\n' "$c_g" "$*" "$c_0"; }
warn() { printf '  %s! %s%s\n' "$c_y" "$*" "$c_0"; }
die()  { printf '%sBŁĄD: %s%s\n' "$c_r" "$*" "$c_0" >&2; exit 1; }

[[ $EUID -eq 0 ]] || die "Uruchom przez sudo: sudo ./07-po-klonowaniu.sh"

GE=/boot/grub/grubenv
HDR='# GRUB Environment Block'
BK="/root/kwiatomat-po-klonowaniu-$(date +%Y%m%d-%H%M%S)"
ERR=0

step "Kwiatomat: naprawa po klonowaniu ($(hostname))"

# ----------------------------------------------------------------------------
step "1/3 Sprawdzenie pliku $GE"
command -v grub-editenv >/dev/null || die "Brak programu grub-editenv (czy system używa GRUB?)."
[[ -d /boot/grub ]] || die "Brak katalogu /boot/grub."

if [[ -f $GE ]]; then
  say "Rozmiar: $(stat -c %s "$GE") B (poprawnie: 1024), zmieniony: $(stat -c %y "$GE" | cut -d. -f1)"
  NZ=$(tr -d '\0' < "$GE" | wc -c)
  (( NZ == 0 )) && warn "Plik zawiera same zera (wyzerowany)."
fi

if [[ -f $GE && $(head -c 24 "$GE" 2>/dev/null | tr -d '\0') == "$HDR" && $(stat -c %s "$GE") -eq 1024 ]]; then
  okm "Plik jest poprawny - nie wymaga naprawy."
  FIXED=0
else
  # ------------------------------------------------------------------------
  step "2/3 Odtworzenie pliku $GE"
  install -d -m 0700 "$BK"
  [[ -f $GE ]] && cp -a "$GE" "$BK/grubenv.uszkodzony" && say "Kopia uszkodzonego pliku: $BK/grubenv.uszkodzony"
  rm -f "$GE"
  if grub-editenv "$GE" create && [[ $(head -c 24 "$GE") == "$HDR" ]]; then
    okm "Utworzono nowy $GE ($(stat -c %s "$GE") B)."
    FIXED=1
  else
    warn "Nie udało się utworzyć $GE."
    ERR=1; FIXED=0
  fi
fi

# ----------------------------------------------------------------------------
step "3/3 Usługi GRUB (grub-common, grub-initrd-fallback)"
for u in grub-common.service grub-initrd-fallback.service; do
  systemctl list-unit-files --no-legend "$u" 2>/dev/null | grep -q . || { say "$u: brak - pomijam."; continue; }
  if (( FIXED )) || [[ $(systemctl show -p Result --value "$u") != success ]]; then
    systemctl reset-failed "$u" >/dev/null 2>&1
    systemctl restart "$u" >/dev/null 2>&1
  fi
  # Te usługi uruchamiają się raz i kończą pracę: stan "inactive" jest normalny, liczy się Result=success.
  if [[ $(systemctl show -p Result --value "$u") == success ]]; then
    okm "$u: zakończona poprawnie."
  else
    warn "$u: błąd (journalctl -u $u -b)."; ERR=1
  fi
done
say "Zawartość grubenv: $(grub-editenv "$GE" list 2>/dev/null | tr '\n' ' ')"

# ----------------------------------------------------------------------------
step "Gotowe"
if (( ERR )); then
  warn "Są problemy: sprawdź pozycje oznaczone '!'."
else
  okm "Plik GRUB jest poprawny."
  say "Zrestartuj komputer (sudo reboot) i sprawdź, czy komunikat"
  say "\"błąd: błędny blok środowiska\" już się nie pojawia."
fi
exit "$ERR"
