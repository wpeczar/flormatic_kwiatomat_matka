#!/usr/bin/env bash
# Kwiatomat: zmiany bezpieczeństwa na podstawie audytu z 2026-12-14 (kw4, Dell Wyse 5070).
# Opis każdej zmiany i sposób jej cofnięcia: readme-zmiany-bezpieczenstwo.md
#
# Uruchom na kwiatomacie jako root:   ./03-zmiany-bezpieczenstwa.sh
#
# Czego skrypt NIE rusza: ustawień VPN (router, openvpn), istniejących reguł UFW, portu SSH (2254),
# logowania SSH hasłem (zostaje włączone; wyłącza je 05-ssh-klucze.sh), NoMachine, aplikacji vending-app.
# Skrypt NIE aktualizuje systemu i WYŁĄCZA wszystkie automatyczne aktualizacje.
#
# Skrypt NIE zadaje pytań: działa od początku do końca bez udziału użytkownika.
# Blokada pendrive'ów i dysków USB jest OPCJONALNA (domyślnie wyłączona). Włączenie:
#   USB_STORAGE_OFF=1 ./03-zmiany-bezpieczenstwa.sh
# (porty USB, ekran dotykowy, klawiatura i RS-485/Modbus działają dalej).

set -uo pipefail
export LC_ALL=C.UTF-8 DEBIAN_FRONTEND=noninteractive
APT="apt-get -o DPkg::Lock::Timeout=600"   # czeka, jeśli akurat działa automatyczna aktualizacja

SSH_ALLOW_USERS="${SSH_ALLOW_USERS:-kw4}"     # konta, które mogą logować się przez SSH
SSH_LAN="${SSH_LAN:-192.168.46.0/24}"         # sieć lokalna, z której SSH ma ZAWSZE działać (UFW + wyjątek fail2ban)
TS="$(date +%Y%m%d-%H%M%S)"
BK="/root/kwiatomat-backup-$TS"
LOG="$BK/przebieg.log"
STEP=0; STEPS=12

c_g=$'\033[1;32m'; c_y=$'\033[1;33m'; c_r=$'\033[1;31m'; c_b=$'\033[1;36m'; c_0=$'\033[0m'
step() { STEP=$((STEP+1)); printf '\n%s======== KROK %d/%d: %s ========%s\n' "$c_b" "$STEP" "$STEPS" "$*" "$c_0"; }
say()  { printf '  %s\n' "$*"; }
okm()  { printf '  %s✔ %s%s\n' "$c_g" "$*" "$c_0"; }
warn() { printf '  %s! %s%s\n' "$c_y" "$*" "$c_0"; }
die()  { printf '%sBŁĄD: %s%s\n' "$c_r" "$*" "$c_0" >&2; exit 1; }

# Przywraca TYLKO konfigurację serwera SSH (klucze hosta zostają nietknięte)
restore_ssh() {
  cp -a "$BK/ssh/sshd_config" /etc/ssh/sshd_config
  rm -rf /etc/ssh/sshd_config.d && cp -a "$BK/ssh/sshd_config.d" /etc/ssh/sshd_config.d
}
unit_exists() { systemctl list-unit-files --no-legend "$1" 2>/dev/null | grep -q "^$1"; }
disable_unit() {   # disable_unit nazwa [mask]
  if unit_exists "$1"; then
    systemctl disable --now "$1" >/dev/null 2>&1 && okm "wyłączono: $1" || warn "nie udało się wyłączyć: $1"
    [[ ${2:-} == mask ]] && systemctl mask "$1" >/dev/null 2>&1 && say "  (zamaskowano $1: nie uruchomi się też jako zależność)"
  else
    say "brak jednostki $1: pomijam"
  fi
}

# ---------------------------------------------------------------------------
[[ $EUID -eq 0 ]] || die "Uruchom jako root (sudo -i albo sudo ./03-zmiany-bezpieczenstwa.sh)."
. /etc/os-release
[[ $VERSION_ID == 24.04 ]] || warn "Skrypt przygotowany dla Ubuntu 24.04 (wykryto: $PRETTY_NAME)."
install -d -m 0700 "$BK"
exec > >(tee -a "$LOG") 2>&1

SSH_PORT="$(sshd -T 2>/dev/null | awk '$1=="port"{print $2; exit}')"
SSH_PORT="${SSH_PORT:-22}"

cat <<EOF

${c_b}Kwiatomat: zmiany bezpieczeństwa${c_0}
Host: $(hostname)   Port SSH: $SSH_PORT   Konta SSH: $SSH_ALLOW_USERS
Kopia zapasowa i log: $BK

Skrypt wyłączy CUPS, Wi-Fi, SSSD i avahi oraz zainstaluje auditd.
Blokada pendrive'ów USB: $( [[ ${USB_STORAGE_OFF:-0} == 1 ]] && echo 'TAK (USB_STORAGE_OFF=1)' || echo 'nie (włączenie: USB_STORAGE_OFF=1)')
Skrypt nie zadaje pytań.
Skrypt nie aktualizuje systemu i wyłącza automatyczne aktualizacje.
Zmiany SSH zostaną zastosowane od razu (bez automatycznego cofania).
EOF
for u in $SSH_ALLOW_USERS; do id "$u" &>/dev/null || die "Konto '$u' z SSH_ALLOW_USERS nie istnieje."; done

# Stałe decyzje (bez pytań): wyłącz CUPS, Wi-Fi, SSSD, avahi; zainstaluj auditd
CUPS_OFF=1; WIFI_OFF=1; SSSD_OFF=1; AVAHI_OFF=1; AUDITD=1
# Opcja: blokada pendrive'ów tylko po uruchomieniu z USB_STORAGE_OFF=1 (domyślnie 0 = pendrive'y działają)
[[ ${USB_STORAGE_OFF:-0} == 1 ]] && USB_STORAGE_OFF=1 || USB_STORAGE_OFF=0
[[ -s /etc/sssd/sssd.conf ]] && warn "Jest /etc/sssd/sssd.conf, a SSSD zostanie wyłączony (logowanie domenowe przestanie działać)."
nmcli -t -f TYPE,STATE dev 2>/dev/null | grep -q '^wifi:connected' && warn "Wi-Fi jest teraz POŁĄCZONE, a zostanie wyłączone."

# ===========================================================================
step "Kopia zapasowa konfiguracji"
cp -a /etc/ssh "$BK/ssh"
cp -a /etc/pam.d/common-auth "$BK/common-auth"
cp -a /etc/sysctl.d "$BK/sysctl.d"
cp -a /etc/apt/apt.conf.d "$BK/apt.conf.d"
[[ -d /etc/fail2ban ]] && cp -a /etc/fail2ban "$BK/fail2ban"
systemctl list-unit-files --state=enabled --no-legend > "$BK/uslugi-wlaczone-przed.txt"
ufw status verbose > "$BK/ufw-przed.txt" 2>&1
nmcli radio > "$BK/radio-przed.txt" 2>&1
okm "Kopia w $BK"

# ===========================================================================
step "Blokada logowania roota przez SSH bez pytania o hasło"
say "PermitRootLogin no: root nie zaloguje się przez SSH."
say "Match User root + PasswordAuthentication no: SSH nie pyta roota o hasło, od razu odmawia."
printf '%s\n' 'PermitRootLogin no' > /etc/ssh/sshd_config.d/00-disable-root-login.conf
if grep -Fxq 'Match User root' /etc/ssh/sshd_config; then
  okm "Blok 'Match User root' już jest w /etc/ssh/sshd_config (ustawiony wcześniej ręcznie)."
else
  cat >> /etc/ssh/sshd_config <<'EOF'

Match User root
    PasswordAuthentication no
    KbdInteractiveAuthentication no
EOF
  okm "Dopisano blok 'Match User root' na końcu /etc/ssh/sshd_config."
fi
passwd -l root >/dev/null 2>&1 && okm "Hasło roota zablokowane (passwd -l root): su - nie zadziała, administracja przez sudo."

# ===========================================================================
step "Utwardzenie SSH (logowanie hasłem ZOSTAJE włączone)"
cat > /etc/ssh/sshd_config.d/01-kwiatomat-hardening.conf <<EOF
# Kwiatomat: utwardzenie SSH ($TS). Port i logowanie hasłem bez zmian.
AllowUsers $SSH_ALLOW_USERS
MaxAuthTries 3
LoginGraceTime 30
MaxStartups 10:30:60
MaxSessions 4
ClientAliveInterval 300
ClientAliveCountMax 2
PermitEmptyPasswords no
KbdInteractiveAuthentication no
X11Forwarding no
AllowTcpForwarding no
AllowAgentForwarding no
AllowStreamLocalForwarding no
GatewayPorts no
PermitUserEnvironment no
LogLevel VERBOSE
KexAlgorithms sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org,diffie-hellman-group16-sha512,diffie-hellman-group18-sha512
Ciphers chacha20-poly1305@openssh.com,aes256-gcm@openssh.com,aes128-gcm@openssh.com,aes256-ctr,aes128-ctr
MACs hmac-sha2-512-etm@openssh.com,hmac-sha2-256-etm@openssh.com,umac-128-etm@openssh.com
EOF
say "AllowUsers $SSH_ALLOW_USERS, MaxAuthTries 3, LoginGraceTime 30 s, rozłączanie martwych sesji,"
say "bez przekierowań X11/portów/agenta, tylko nowoczesne szyfry."

if sshd -t 2>"$BK/sshd-t.err"; then
  okm "Składnia konfiguracji SSH poprawna."
else
  cat "$BK/sshd-t.err"
  restore_ssh
  die "Błąd konfiguracji SSH: przywrócono kopię, nic nie przeładowano."
fi

# Usuń ewentualny bezpiecznik ze starszej wersji skryptu, żeby nie cofnął zmian SSH
systemctl stop kwiatomat-ssh-rollback.timer >/dev/null 2>&1 || true
systemctl reset-failed kwiatomat-ssh-rollback.timer kwiatomat-ssh-rollback.service >/dev/null 2>&1 || true
systemctl reload ssh 2>/dev/null || systemctl restart ssh
okm "SSH przeładowany, zmiany zastosowane od razu."
say "Aktualna sesja nie zostanie przerwana."

# Dostęp SSH z sieci lokalnej: dodaj regułę UFW, jeśli jej nie ma (istniejących reguł nie zmienia)
if command -v ufw >/dev/null; then
  if ufw status | awk -v p="$SSH_PORT/tcp" -v n="$SSH_LAN" '$1==p && ($2=="ALLOW" || $2=="LIMIT") && $3==n {f=1} END {exit !f}'; then
    okm "Firewall: SSH (port $SSH_PORT) z sieci lokalnej $SSH_LAN jest już dozwolony."
  else
    ufw allow from "$SSH_LAN" to any port "$SSH_PORT" proto tcp comment 'SSH z LAN' >/dev/null \
      && okm "Firewall: dodano regułę SSH (port $SSH_PORT) z sieci lokalnej $SSH_LAN." \
      || warn "Nie udało się dodać reguły UFW dla $SSH_LAN."
  fi
  ufw status | grep -q 'Status: active' || warn "UFW jest wyłączony: reguła zacznie działać po włączeniu firewalla (skrypt go nie włącza)."
fi

# ===========================================================================
step "fail2ban: blokowanie zgadywania haseł SSH (z wyjątkiem sieci serwisowych)"
$APT -qq update
$APT -y -qq install fail2ban python3-systemd >/dev/null && okm "Zainstalowano fail2ban." || warn "Instalacja fail2ban nie powiodła się."

# Sieci, z których firewall (UFW) wpuszcza SSH, czyli LAN automatu i podsieci VPN.
# fail2ban NIGDY ich nie blokuje, żeby logowanie na port SSH zawsze działało z sieci serwisowych.
# Można podać ręcznie: F2B_IGNORE="192.168.46.0/24 10.8.46.0/24 192.168.255.0/24" ./03-zmiany-bezpieczenstwa.sh
if [[ -z ${F2B_IGNORE:-} ]]; then
  F2B_IGNORE="$(ufw status 2>/dev/null | awk -v p="$SSH_PORT/tcp" '$1==p && ($2=="ALLOW" || $2=="LIMIT") {print $3}' \
                | grep -E '^[0-9]{1,3}(\.[0-9]{1,3}){3}(/[0-9]{1,2})?$' | sort -u | tr '\n' ' ')"
fi
# Sieć lokalna jest wyjątkiem zawsze, niezależnie od odczytu z UFW:
F2B_IGNORE="$(printf '%s\n' $SSH_LAN $F2B_IGNORE | sort -u | tr '\n' ' ')"
F2B_IGNORE="$(echo $F2B_IGNORE)"   # usuwa zbędne spacje
if [[ -n $F2B_IGNORE ]]; then
  say "Wyjątki fail2ban (sieci z dostępem SSH w UFW): $F2B_IGNORE"
else
  warn "Nie znaleziono w UFW reguł SSH dla portu $SSH_PORT: fail2ban nie ma wyjątków poza localhost."
fi

cat > /etc/fail2ban/jail.d/kwiatomat.local <<EOF
[DEFAULT]
# Sieci serwisowe (LAN automatu i VPN) nigdy nie są blokowane.
ignoreip = 127.0.0.1/8 ::1 $F2B_IGNORE
bantime = 30m
bantime.increment = true
bantime.maxtime = 1d
findtime = 10m
maxretry = 5

[sshd]
enabled = true
port = $SSH_PORT
backend = systemd
EOF
systemctl enable fail2ban >/dev/null 2>&1
systemctl restart fail2ban
# Czekaj, aż fail2ban faktycznie wystartuje (na Wyse 5070 trwa to kilka sekund), najwyżej 30 s.
for _ in $(seq 1 30); do fail2ban-client ping >/dev/null 2>&1 && break; sleep 1; done
# Zdejmij blokady przywrócone z bazy (np. z wcześniejszych testów), żeby SSH od razu działał.
fail2ban-client unban --all >/dev/null 2>&1 && okm "Usunięto wszystkie dotychczasowe blokady fail2ban."
if fail2ban-client status sshd >/dev/null 2>&1; then
  okm "fail2ban działa na porcie $SSH_PORT. Sieci serwisowe nie są blokowane."
  say "Pozostałe adresy: 5 błędnych haseł w 10 min = blokada 30 min (kolejne dłuższe, do 1 doby)."
  say "Odblokowanie adresu: fail2ban-client set sshd unbanip <adres>"
else
  warn "fail2ban nie uruchomił jaila sshd: sprawdź 'journalctl -u fail2ban'."
fi

# ===========================================================================
step "Usługi zbędne w automacie"
say "Usuwam cups-browsed (wyszukiwanie drukarek w sieci; drukowanie lokalne działa dalej)."
if dpkg -s cups-browsed &>/dev/null; then
  $APT -y -qq purge cups-browsed >/dev/null && okm "usunięto pakiet cups-browsed"
else
  say "cups-browsed nie jest zainstalowany"
fi
for u in bluetooth.service kerneloops.service snapd.autoimport.service motd-news.timer; do disable_unit "$u"; done
disable_unit gnome-remote-desktop.service mask
rfkill block bluetooth 2>/dev/null && okm "radio Bluetooth wyłączone (rfkill)"

if (( SSSD_OFF )); then
  for u in sssd.service sssd-autofs.socket sssd-nss.socket sssd-pac.socket sssd-pam-priv.socket sssd-pam.socket sssd-ssh.socket sssd-sudo.socket; do disable_unit "$u"; done
fi

if [[ -d /etc/cloud ]]; then
  touch /etc/cloud/cloud-init.disabled && okm "cloud-init wyłączony (/etc/cloud/cloud-init.disabled)"
fi

if (( AVAHI_OFF )); then disable_unit avahi-daemon.socket; disable_unit avahi-daemon.service
fi

if (( CUPS_OFF )); then for u in cups.service cups.socket cups.path; do disable_unit "$u"; done
fi

if (( WIFI_OFF )); then nmcli radio wifi off && okm "Wi-Fi wyłączone (cofnięcie: nmcli radio wifi on)"
fi

say "Wyłączam kartę dźwiękową i dźwięki systemowe (automat nie odtwarza dźwięku)."
# Sterowniki dźwięku: nie załadują się od następnego uruchomienia komputera.
# Dotyczy tylko modułów dźwięku (snd_*, soundcore, pcspkr); USB, RS-485/FTDI i ekran działają dalej.
{
  echo "# Kwiatomat: dźwięk wyłączony. Cofnięcie: rm /etc/modprobe.d/kwiatomat-bez-dzwieku.conf i restart."
  for m in soundcore snd snd_hda_intel snd_hda_codec_hdmi snd_hda_codec_realtek snd_hda_codec_generic \
           snd_sof_pci_intel_apl snd_sof_pci_intel_cnl snd_soc_skl snd_soc_avs snd_usb_audio snd_pcsp pcspkr; do
    echo "blacklist $m"
    echo "install $m /bin/false"
  done
} > /etc/modprobe.d/kwiatomat-bez-dzwieku.conf
okm "Sterowniki dźwięku zablokowane (/etc/modprobe.d/kwiatomat-bez-dzwieku.conf): karta zniknie po restarcie."
# Głośniczek systemowy (piszczenie) można wyładować od razu:
modprobe -r pcspkr 2>/dev/null || true

# Dźwięki zdarzeń GNOME (powiadomienia, kliknięcia) wyłączone i zablokowane dla wszystkich kont.
if command -v dconf >/dev/null; then
  install -d /etc/dconf/profile /etc/dconf/db/local.d/locks
  if [[ ! -f /etc/dconf/profile/user ]]; then
    printf 'user-db:user\nsystem-db:local\n' > /etc/dconf/profile/user
  elif ! grep -qx 'system-db:local' /etc/dconf/profile/user; then
    echo 'system-db:local' >> /etc/dconf/profile/user
  fi
  cat > /etc/dconf/db/local.d/00-kwiatomat-dzwiek <<'EOF'
[org/gnome/desktop/sound]
event-sounds=false
input-feedback-sounds=false
EOF
  cat > /etc/dconf/db/local.d/locks/00-kwiatomat-dzwiek <<'EOF'
/org/gnome/desktop/sound/event-sounds
/org/gnome/desktop/sound/input-feedback-sounds
EOF
  dconf update && okm "Dźwięki systemowe GNOME wyłączone i zablokowane (działa od następnego logowania/restartu)."
else
  say "Brak dconf: pomijam ustawienia dźwięków GNOME."
fi

# ===========================================================================
step "Logowanie: bez pustych haseł"
if grep -q 'nullok' /etc/pam.d/common-auth; then
  sed -i 's/\s\+nullok\b//g' /etc/pam.d/common-auth
  okm "Usunięto 'nullok' z /etc/pam.d/common-auth: konto z pustym hasłem nie zaloguje się nigdzie."
else
  say "nullok już usunięte"
fi

# ===========================================================================
step "Jądro i klawiatura (fizyczny dostęp do automatu)"
cat > /etc/sysctl.d/99-kwiatomat.conf <<'EOF'
# Kwiatomat: utwardzenie jądra
kernel.sysrq = 0
kernel.kptr_restrict = 2
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.default.send_redirects = 0
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.default.accept_redirects = 0
net.ipv6.conf.all.accept_redirects = 0
net.ipv6.conf.default.accept_redirects = 0
net.ipv4.conf.all.log_martians = 1
net.ipv4.icmp_ignore_bogus_error_responses = 1
fs.protected_fifos = 2
fs.protected_regular = 2
EOF
sysctl -q --system && okm "Wyłączone klawisze SysRq, przekierowania ICMP; ukryte adresy jądra."
systemctl mask ctrl-alt-del.target >/dev/null 2>&1 && okm "Ctrl+Alt+Del nie restartuje już systemu."

# ===========================================================================
step "Blokada pendrive'ów USB"
# Zabezpieczenie: jeśli system startuje z dysku USB, blokada uniemożliwiłaby start, więc jej nie zakładamy
ROOT_DISK="$(lsblk -no PKNAME "$(findmnt -no SOURCE /)" 2>/dev/null | head -n1)"
if [[ -n $ROOT_DISK && $(lsblk -dno TRAN "/dev/$ROOT_DISK" 2>/dev/null) == usb ]]; then
  warn "System startuje z dysku USB (/dev/$ROOT_DISK): blokady pendrive'ów NIE założono."
elif (( USB_STORAGE_OFF )); then
  printf '%s\n' '# Kwiatomat: blokada pamięci USB (pendrive, dyski). Porty USB, HID i FTDI/RS-485 działają.' 'install usb-storage /bin/false' 'blacklist usb-storage' 'install uas /bin/false' 'blacklist uas' > /etc/modprobe.d/kwiatomat-usb-storage.conf
  # Jeśli nic z USB nie jest zamontowane, wyładuj sterowniki od razu (inaczej zadziała po odłączeniu/restarcie)
  modprobe -r uas usb_storage >/dev/null 2>&1 || true
  okm "Pendrive'y i dyski USB zablokowane (cofnięcie: rm /etc/modprobe.d/kwiatomat-usb-storage.conf i restart)."
  say "Ekran dotykowy, klawiatura i konwerter RS-485 (FTDI) działają dalej."
else
  say "Pominięto (opcja). Pendrive'y bez zmian. Włączenie blokady: USB_STORAGE_OFF=1 ./03-zmiany-bezpieczenstwa.sh"
fi

# ===========================================================================
step "Dziennik audytu (auditd)"
if (( AUDITD )); then
  $APT -y -qq install auditd >/dev/null && okm "Zainstalowano auditd."
  cat > /etc/audit/rules.d/kwiatomat.rules <<'EOF'
-w /etc/passwd -p wa -k konta
-w /etc/shadow -p wa -k konta
-w /etc/group -p wa -k konta
-w /etc/sudoers -p wa -k sudo
-w /etc/sudoers.d/ -p wa -k sudo
-w /etc/ssh/ -p wa -k ssh
-w /etc/ufw/ -p wa -k firewall
-w /etc/systemd/system/ -p wa -k uslugi
-w /etc/cron.d/ -p wa -k cron
-w /var/spool/cron/ -p wa -k cron
-a always,exit -F arch=b64 -S execve -F euid=0 -F auid>=1000 -F auid!=unset -k polecenia_root
EOF
  augenrules --load >/dev/null 2>&1
  systemctl enable --now auditd >/dev/null 2>&1 && okm "Reguły audytu wczytane (podgląd: ausearch -k polecenia_root -i)."
else
  say "Pominięto."
fi

# ===========================================================================
step "Wyłączenie WSZYSTKICH automatycznych aktualizacji"
say "Nic nie będzie się aktualizować samo: ani pakiety, ani listy pakietów, ani snapy."
say "Aktualizacje wyłącznie ręcznie: apt list --upgradable, potem apt full-upgrade."
# Plik 99-... jest czytany jako ostatni, więc ma pierwszeństwo przed 10periodic i 20auto-upgrades.
cat > /etc/apt/apt.conf.d/99-kwiatomat-bez-auto-aktualizacji <<'EOF'
// Kwiatomat: automatyczne aktualizacje WYŁĄCZONE celowo. Aktualizacje tylko ręcznie.
APT::Periodic::Enable "0";
APT::Periodic::Update-Package-Lists "0";
APT::Periodic::Download-Upgradeable-Packages "0";
APT::Periodic::Unattended-Upgrade "0";
APT::Periodic::AutocleanInterval "0";
EOF
okm "APT: automatyczne pobieranie i instalowanie wyłączone (/etc/apt/apt.conf.d/99-kwiatomat-bez-auto-aktualizacji)."
for u in apt-daily.timer apt-daily-upgrade.timer unattended-upgrades.service update-notifier-download.timer; do
  disable_unit "$u" mask
done
if command -v snap >/dev/null && snap refresh --hold >/dev/null 2>&1; then
  okm "Snapy: automatyczne odświeżanie wstrzymane (snap refresh --hold)."
else
  say "Snapy: snapd nie działa (był w stanie błędu w audycie), więc i tak niczego nie aktualizuje."
fi
# update-notifier startuje z sesją GNOME i pokazuje okienka ("Wymagany restart", "Dostępne aktualizacje")
# na ekranie aplikacji. Razem z nim apt usuwa update-manager, ubuntu-release-upgrader-gtk
# i metapakiet ubuntu-desktop-minimal - to nie rusza pulpitu, GDM ani ręcznego apt.
if dpkg -s update-notifier >/dev/null 2>&1; then
  if $APT -y purge update-notifier >/dev/null 2>&1; then
    okm "update-notifier usunięty (brak okienek o aktualizacjach na ekranie)."
  else
    warn "Nie udało się usunąć update-notifier - sprawdź ręcznie: sudo apt-get purge update-notifier"
  fi
else
  say "update-notifier nie jest zainstalowany - pomijam."
fi

# ===========================================================================
step "GRUB: naprawa uszkodzonego pliku grubenv"
# Po zaniku prądu w trakcie zapisu /boot/grub/grubenv bywa wyzerowany. GRUB pokazuje wtedy przy starcie
# "błąd: błędny blok środowiska" i czeka na klawisz, a usługi grub-common i grub-initrd-fallback kończą się błędem.
GE=/boot/grub/grubenv
if ! command -v grub-editenv >/dev/null || [[ ! -d /boot/grub ]]; then
  say "Brak GRUB w /boot/grub - pomijam."
elif [[ -f $GE ]] && [[ $(head -c 24 "$GE" 2>/dev/null | tr -d '\0') == '# GRUB Environment Block' ]]; then
  okm "Plik $GE jest poprawny."
else
  [[ -f $GE ]] && cp -a "$GE" "$BK/grubenv.uszkodzony"
  rm -f "$GE"
  if grub-editenv "$GE" create && [[ $(head -c 24 "$GE") == '# GRUB Environment Block' ]]; then
    okm "Odtworzono $GE (uszkodzony zapisano w $BK/grubenv.uszkodzony). Komunikat GRUB przy starcie zniknie."
    for u in grub-common.service grub-initrd-fallback.service; do
      unit_exists "$u" || continue
      systemctl reset-failed "$u" >/dev/null 2>&1
      systemctl restart "$u" >/dev/null 2>&1
      [[ $(systemctl show -p Result --value "$u") == success ]] && okm "$u: zakończona poprawnie." || warn "$u: błąd (journalctl -u $u -b)."
    done
  else
    warn "Nie udało się odtworzyć $GE: sprawdź ręcznie (grub-editenv $GE create)."
  fi
fi

# ===========================================================================
step "Podsumowanie"
systemctl list-unit-files --state=enabled --no-legend > "$BK/uslugi-wlaczone-po.txt"
say "Wyłączone usługi (różnica przed/po):"
diff <(awk '{print $1}' "$BK/uslugi-wlaczone-przed.txt") <(awk '{print $1}' "$BK/uslugi-wlaczone-po.txt") | grep '^<' | sed 's/^< /    - /'
echo
say "SSH:      $(sshd -T 2>/dev/null | grep -E '^(permitrootlogin|passwordauthentication|maxauthtries|allowusers) ' | tr '\n' ' ')"
say "fail2ban: $(fail2ban-client status sshd 2>/dev/null | grep -E 'Currently banned' | xargs)"
echo
say "Urządzenia USB podłączone teraz (bez wewnętrznych hubów):"
if command -v lsusb >/dev/null; then
  lsusb | grep -v ' 1d6b:' | sed 's/^/    /'
else
  for d in /sys/bus/usb/devices/*; do
    [[ -f $d/idVendor && $(cat "$d/idVendor") != 1d6b ]] || continue
    printf '    %s:%s %s %s\n' "$(cat "$d/idVendor")" "$(cat "$d/idProduct")" "$(cat "$d/manufacturer" 2>/dev/null)" "$(cat "$d/product" 2>/dev/null)"
  done
fi
say "Sterowniki urządzeń USB:"
for i in /sys/bus/usb/devices/*:*; do
  [[ -L $i/driver ]] || continue
  dev="${i%:*}"; [[ -f $dev/idVendor && $(cat "$dev/idVendor") != 1d6b ]] || continue
  printf '    %-10s %s:%s  %-14s %s\n' "$(basename "$dev")" "$(cat "$dev/idVendor")" "$(cat "$dev/idProduct")" "$(basename "$(readlink "$i/driver")")" "$(cat "$dev/product" 2>/dev/null)"
done | sort -u
# Porty szeregowe USB: każdy w osobnej linii, z nazwą urządzenia (producent, model, ID, sterownik, gniazdo USB)
TTYS="$(ls /dev/ttyUSB* /dev/ttyACM* 2>/dev/null)"
if [[ -n $TTYS ]]; then
  okm "Porty szeregowe USB (RS-485/Modbus i inne):"
  for t in $TTYS; do
    n="$(basename "$t")"; d="$(readlink -f "/sys/class/tty/$n/device" 2>/dev/null)"
    drv=""; [[ -L $d/driver ]] && drv="$(basename "$(readlink -f "$d/driver")")"
    while [[ -n $d && $d != / && ! -f $d/idVendor ]]; do d="$(dirname "$d")"; done
    if [[ -f $d/idVendor ]]; then
      nm="$(echo "$(cat "$d/manufacturer" 2>/dev/null) $(cat "$d/product" 2>/dev/null)" | xargs)"
      printf '      %-14s %s  (%s:%s, %s, gniazdo %s)\n' "$t" "${nm:-?}" \
        "$(cat "$d/idVendor")" "$(cat "$d/idProduct")" "${drv:-?}" "$(basename "$d")"
    else
      printf '      %s\n' "$t"
    fi
  done
else
  warn "Brak portów /dev/ttyUSB* /dev/ttyACM* (konwerter RS-485 niepodłączony?)."
fi
grep -qiE 'Name=".*(ILITEK|Touch)' /proc/bus/input/devices && okm "Ekran dotykowy widoczny: $(grep -iE 'Name=".*(ILITEK|Touch)' /proc/bus/input/devices | head -n1 | cut -d'"' -f2)" || warn "Nie wykryto ekranu dotykowego."
USBDISKS="$(lsblk -dno NAME,TRAN,SIZE,MODEL 2>/dev/null | awk '$2=="usb"')"
[[ -n $USBDISKS ]] && warn "Podłączone pamięci USB (zablokowane od następnego podłączenia/restartu): $USBDISKS" || okm "Brak podłączonych pamięci USB."
[[ -f /etc/modprobe.d/kwiatomat-usb-storage.conf ]] && say "Blokada pendrive'ów: AKTYWNA." || warn "Blokada pendrive'ów: NIEAKTYWNA."
echo
say "Kopia zapasowa: $BK"

cat <<EOF

${c_y}================ TERAZ KONIECZNIE ================${c_0}
1. NIE zamykaj tej sesji. W NOWYM oknie sprawdź logowanie:
     ssh -p $SSH_PORT kw4@<adres-kwiatomatu>
   Jeśli NIE działa, przywróć SSH z kopii w tej sesji:
     cp -a $BK/ssh/sshd_config /etc/ssh/sshd_config && rm -rf /etc/ssh/sshd_config.d && cp -a $BK/ssh/sshd_config.d /etc/ssh/ && systemctl reload ssh
2. Sprawdź, że root jest odrzucany BEZ pytania o hasło:
     ssh -p $SSH_PORT root@<adres-kwiatomatu>     -> "Permission denied (publickey)."
EOF
echo
