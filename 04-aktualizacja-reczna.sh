#!/usr/bin/env bash
# Kwiatomat: bezpieczna RĘCZNA aktualizacja Ubuntu 24.04.
# Automatyczne aktualizacje są wyłączone (03-zmiany-bezpieczenstwa.sh), więc poprawki instaluje się tym skryptem.
#
# Użycie (najlepiej z terminala w NoMachine albo przy monitorze, NIE przez samo SSH):
#   sudo ./04-aktualizacja-reczna.sh                 aktualizacja: kopia, symulacja, zgoda, instalacja, restart
#   sudo ./04-aktualizacja-reczna.sh --po-restarcie  sprawdzenie automatu po restarcie
#
# Opcjonalnie: pakiety, których NIE aktualizować (np. Python używany przez aplikację):
#   sudo HOLD="python3.12 python3.12-venv" ./04-aktualizacja-reczna.sh
#
# Skrypt: zachowuje Wasze pliki konfiguracyjne (np. sshd_config), nie usuwa pakietów przez autoremove,
# nie rusza snapów, nie włącza automatycznych aktualizacji.

set -uo pipefail
export LC_ALL=C.UTF-8
c_g=$'\033[1;32m'; c_y=$'\033[1;33m'; c_r=$'\033[1;31m'; c_b=$'\033[1;36m'; c_0=$'\033[0m'
step() { printf '\n%s======== %s ========%s\n' "$c_b" "$*" "$c_0"; }
say()  { printf '  %s\n' "$*"; }
okm()  { printf '  %s✔ %s%s\n' "$c_g" "$*" "$c_0"; }
warn() { printf '  %s! %s%s\n' "$c_y" "$*" "$c_0"; }
bad()  { printf '  %s✘ %s%s\n' "$c_r" "$*" "$c_0"; }
die()  { printf '%sBŁĄD: %s%s\n' "$c_r" "$*" "$c_0" >&2; exit 1; }
# yes_no "pytanie" "T/n" -> domyślnie tak; "t/N" -> domyślnie nie (domyślna jest WIELKA litera)
yes_no() { local a def; def="$(grep -o '[TN]' <<<"$2" | head -n1)"; read -r -p "  ? $1 [$2]: " a </dev/tty; a="${a:-$def}"; [[ $a =~ ^[TtYy] ]]; }

[[ $EUID -eq 0 ]] || die "Uruchom przez sudo: sudo ./04-aktualizacja-reczna.sh"

APP_SERVICES="vending-app flormatic-display-guard"
CHECK_SERVICES="vending-app flormatic-display-guard ssh fail2ban ufw nxserver"
STATE_DIR=/root/kwiatomat-aktualizacje

# =============================================================================
# TRYB: sprawdzenie po restarcie
# =============================================================================
if [[ ${1:-} == --po-restarcie ]]; then
  LAST="$(ls -1d "$STATE_DIR"/20* 2>/dev/null | tail -n1)"
  ERR=0
  step "Sprawdzenie po aktualizacji ($(hostname))"

  if [[ -n $LAST && -f $LAST/jadro.txt ]]; then
    OLDK="$(cat "$LAST/jadro.txt")"; NEWK="$(uname -r)"
    [[ $OLDK != "$NEWK" ]] && okm "Jądro: $OLDK -> $NEWK" || say "Jądro bez zmian: $NEWK"
  fi
  [[ -f /var/run/reboot-required ]] && { bad "System nadal wymaga restartu."; ERR=1; } || okm "Restart nie jest już wymagany."

  for s in $CHECK_SERVICES; do
    if systemctl list-unit-files --no-legend "$s.service" 2>/dev/null | grep -q .; then
      systemctl is-active --quiet "$s" && okm "Usługa $s działa." || { bad "Usługa $s NIE działa (journalctl -u $s -b)."; ERR=1; }
    fi
  done

  F="$(systemctl --failed --no-legend --plain | awk '{print $1}' | tr '\n' ' ')"
  [[ -n $F ]] && warn "Jednostki w stanie błędu: $F (przed aktualizacją: grub-common, grub-initrd-fallback, snapd)." || okm "Brak jednostek w stanie błędu."

  SSHT="$(sshd -T 2>/dev/null)"
  [[ $(awk '$1=="permitrootlogin"{print $2}' <<<"$SSHT") == no ]] && okm "SSH: root zablokowany." || { bad "SSH: PermitRootLogin nie jest 'no'!"; ERR=1; }
  say "SSH: $(grep -E '^(port|passwordauthentication|allowusers) ' <<<"$SSHT" | tr '\n' ' ')"
  if fail2ban-client ping >/dev/null 2>&1; then
    say "fail2ban wyjątki: $(fail2ban-client get sshd ignoreip 2>/dev/null | grep -oE '[0-9a-f.:]+/[0-9]+' | tr '\n' ' ')"
  fi

  if aplay -l 2>&1 | grep -qiE 'no soundcards|nie znaleziono'; then okm "Dźwięk nadal wyłączony."; else warn "Wykryto kartę dźwiękową (aplay -l)."; fi
  P="$(apt-config dump 2>/dev/null | awk -F'"' '/APT::Periodic::(Update-Package-Lists|Unattended-Upgrade) /{print $2}' | sort -u | tr '\n' ' ')"
  [[ $P == "0 " ]] && okm "Automatyczne aktualizacje nadal wyłączone." || { bad "Automatyczne aktualizacje: APT::Periodic = $P (powinno być 0)."; ERR=1; }

  grep -qiE 'Name=".*(ILITEK|Touch)' /proc/bus/input/devices && okm "Ekran dotykowy wykryty." || { bad "Nie wykryto ekranu dotykowego."; ERR=1; }
  ls /dev/ttyUSB* >/dev/null 2>&1 && okm "Port RS-485 (Modbus): $(ls /dev/ttyUSB* | tr '\n' ' ')" || warn "Brak /dev/ttyUSB* (konwerter RS-485 niepodłączony?)."

  echo
  ((ERR)) && bad "Są problemy: sprawdź pozycje oznaczone ✘." || okm "Kontrola automatyczna OK."
  say "Sprawdź jeszcze RĘCZNIE: dotyk w aplikacji, sprzedaż testową, komunikację Modbus, NoMachine."
  exit "$ERR"
fi

# =============================================================================
# TRYB: aktualizacja
# =============================================================================
TS="$(date +%Y%m%d-%H%M%S)"
BK="$STATE_DIR/$TS"
install -d -m 0700 "$BK"
exec > >(tee -a "$BK/przebieg.log") 2>&1
APT=(apt-get -o DPkg::Lock::Timeout=600)

step "Kwiatomat: ręczna aktualizacja ($(hostname), $(date '+%Y-%m-%d %H:%M'))"
say "Kopia i log: $BK"
if [[ -n ${SSH_CONNECTION:-} && -z ${TMUX:-} && -z ${STY:-} ]]; then
  warn "Jesteś połączony przez SSH bez tmux/screen. Zerwanie połączenia może przerwać instalację."
  warn "Zalecane: uruchom ten skrypt z terminala w NoMachine (albo w 'tmux new -s aktualizacja')."
  yes_no "Kontynuować mimo to?" "t/N" || die "Przerwano."
fi

# ----------------------------------------------------------------- 1. kontrole
step "1/7 Kontrole przed aktualizacją"
dpkg --audit >"$BK/dpkg-audit.txt" 2>&1
[[ -s $BK/dpkg-audit.txt ]] && { cat "$BK/dpkg-audit.txt"; die "Baza pakietów ma niedokończone operacje. Najpierw: sudo dpkg --configure -a"; }
okm "Baza pakietów spójna."
FREE_ROOT=$(df -Pm / | awk 'NR==2{print $4}')
FREE_EFI=$(df -Pm /boot/efi 2>/dev/null | awk 'NR==2{print $4}')
(( FREE_ROOT < 3000 )) && die "Za mało miejsca na / : ${FREE_ROOT} MB (potrzeba min. 3 GB)."
okm "Wolne miejsce: / ${FREE_ROOT} MB${FREE_EFI:+, /boot/efi ${FREE_EFI} MB}"

# ----------------------------------------------------------------- 2. kopia
step "2/7 Kopia konfiguracji i listy pakietów"
uname -r > "$BK/jadro.txt"
dpkg --get-selections > "$BK/pakiety.txt"
dpkg-query -W -f='${Package}\t${Version}\n' > "$BK/wersje-przed.txt"
apt-mark showmanual > "$BK/reczne.txt"
apt-mark showhold > "$BK/wstrzymane-przed.txt"
tar czf "$BK/etc.tgz" /etc 2>/dev/null
okm "Zapisano: jądro $(cat "$BK/jadro.txt"), $(wc -l <"$BK/wersje-przed.txt") pakietów, kopia /etc ($(du -h "$BK/etc.tgz" | cut -f1))."
say "Pełne zabezpieczenie to kopia całego dysku (np. Clonezilla), wykonana przed tym skryptem."

# ----------------------------------------------------------------- 3. listy
step "3/7 Pobranie list pakietów"
"${APT[@]}" update || die "apt-get update nie powiódł się (sieć? DNS?)."

if [[ -n ${HOLD:-} ]]; then
  for p in $HOLD; do apt-mark hold "$p" >/dev/null 2>&1 && okm "Wstrzymano aktualizację: $p" || warn "Nie ma pakietu $p"; done
fi

# ----------------------------------------------------------------- 4. symulacja
step "4/7 Symulacja (nic nie jest instalowane)"
"${APT[@]}" -s -o Dpkg::Options::=--force-confold full-upgrade > "$BK/symulacja.txt" 2>&1
N_INST=$(grep -c '^Inst' "$BK/symulacja.txt"); N_REMV=$(grep -c '^Remv' "$BK/symulacja.txt")
N_SEC=$(grep '^Inst' "$BK/symulacja.txt" | grep -c -- '-security')
N_NEW=$(grep '^Inst' "$BK/symulacja.txt" | grep -vc '\[')
say "Do zainstalowania/aktualizacji: $N_INST (w tym z poprawkami bezpieczeństwa: $N_SEC, nowych pakietów: $N_NEW)"
grep -q 'deferred due to phasing' "$BK/symulacja.txt" && say "Część pakietów odroczona przez Ubuntu (phasing): to normalne, przyjdą później."
K="$(grep '^Inst linux-image' "$BK/symulacja.txt" | awk '{print $2}' | tr '\n' ' ')"
[[ -n $K ]] && warn "Nowe jądro: $K (po restarcie; stare zostaje do wyboru w menu GRUB)."
if (( N_REMV > 0 )); then
  echo
  warn "PAKIETY DO USUNIĘCIA ($N_REMV):"
  grep '^Remv' "$BK/symulacja.txt" | awk '{print "      - " $2}'
  warn "Sprawdź, czy aplikacja nie korzysta z żadnego z nich!"
fi
if (( N_INST == 0 && N_REMV == 0 )); then okm "System jest aktualny. Nic do zrobienia."; exit 0; fi
say "Pełna lista: $BK/symulacja.txt"

echo
read -r -p "  ? Wpisz AKTUALIZUJ, aby zainstalować aktualizacje: " ans </dev/tty
[[ $ans == AKTUALIZUJ ]] || { say "Przerwano, nic nie zainstalowano."; exit 0; }

# ----------------------------------------------------------------- 5. aktualizacja
step "5/7 Instalacja aktualizacji"
STOPPED=""
if yes_no "Zatrzymać aplikację na czas aktualizacji ($APP_SERVICES)? Zalecane." "T/n"; then
  for s in $APP_SERVICES; do systemctl is-active --quiet "$s" && systemctl stop "$s" && STOPPED+="$s " && say "zatrzymano: $s"; done
fi

# confold/confdef: Wasze zmienione pliki konfiguracyjne zostają, nowe wersje lądują obok jako .dpkg-dist
# NEEDRESTART_MODE=l: needrestart tylko wypisuje usługi do restartu (i tak będzie restart komputera)
if DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l "${APT[@]}" -y \
     -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold full-upgrade; then
  okm "Aktualizacja zakończona."
  UPG_OK=1
else
  bad "Aktualizacja zakończyła się błędem: sprawdź $BK/przebieg.log"
  say "Spróbuj dokończyć: sudo dpkg --configure -a && sudo apt-get -f install"
  UPG_OK=0
fi
dpkg-query -W -f='${Package}\t${Version}\n' > "$BK/wersje-po.txt"

# ----------------------------------------------------------------- 6. kontrola
step "6/7 Kontrola ustawień po aktualizacji"
DIST="$(find /etc -newer "$BK/jadro.txt" \( -name '*.dpkg-dist' -o -name '*.dpkg-new' -o -name '*.ucf-dist' \) 2>/dev/null)"
if [[ -n $DIST ]]; then
  warn "Nowe wersje plików konfiguracyjnych zapisane OBOK Waszych (Wasze obowiązują):"
  sed 's/^/      /' <<<"$DIST"
else
  okm "Żaden plik konfiguracyjny nie został podmieniony."
fi
sshd -t 2>/dev/null && okm "Konfiguracja SSH poprawna." || bad "sshd -t zgłasza błąd konfiguracji SSH!"
P="$(apt-config dump 2>/dev/null | awk -F'"' '/APT::Periodic::(Update-Package-Lists|Unattended-Upgrade) /{print $2}' | sort -u | tr '\n' ' ')"
[[ $P == "0 " ]] && okm "Automatyczne aktualizacje nadal wyłączone." || warn "APT::Periodic = $P (powinno być 0)."
for t in apt-daily.timer apt-daily-upgrade.timer unattended-upgrades.service; do
  st="$(systemctl is-enabled "$t" 2>/dev/null)"
  [[ $st == masked || $st == disabled || -z $st ]] || warn "$t jest '$st' (powinno być masked)."
done
if [[ -n ${HOLD:-} ]]; then for p in $HOLD; do apt-mark unhold "$p" >/dev/null 2>&1; done; say "Zwolniono wstrzymanie: $HOLD"; fi
say "Nieużywane pakiety (NIE usunięto): $("${APT[@]}" -s autoremove 2>/dev/null | grep -c '^Remv'). Usuwaj ręcznie po kilku dniach: apt autoremove"

# ----------------------------------------------------------------- 7. restart
step "7/7 Restart"
if [[ -f /var/run/reboot-required ]] || (( UPG_OK )); then
  [[ -f /var/run/reboot-required ]] && warn "Wymagany restart: $(sort -u /var/run/reboot-required.pkgs 2>/dev/null | tr '\n' ' ')"
  cat <<EOF

  Po restarcie uruchom sprawdzenie:
      sudo $(readlink -f "$0") --po-restarcie
  Jeśli system nie wstanie poprawnie: przy starcie przytrzymaj Shift / naciskaj Esc,
  wybierz "Advanced options for Ubuntu" i poprzednie jądro: $(cat "$BK/jadro.txt")
EOF
  if yes_no "Zrestartować komputer teraz?" "T/n"; then
    sync; say "Restart za 5 s..."; sleep 5; systemctl reboot
    exit 0
  fi
fi
if [[ -n $STOPPED ]]; then
  for s in $STOPPED; do systemctl start "$s" && say "uruchomiono ponownie: $s"; done
fi
warn "Bez restartu część poprawek (libc, dbus, jądro) nie działa. Zrestartuj komputer, gdy tylko będzie to możliwe."
