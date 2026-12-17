#!/usr/bin/env bash
# Kwiatomat: audyt bezpieczeństwa. TYLKO ODCZYT: nie zmienia konfiguracji, usług ani kont.
# Zapisuje tylko raport w bieżącym katalogu (i odświeża listę pakietów apt, żeby wykryć brakujące poprawki).
#
# Uruchom na maszynie:  sudo ./00-audyt.sh
# Bez sprawdzania publicznego IP (bez zapytania do ifconfig.me):  sudo NO_PUBLIC_IP=1 ./00-audyt.sh
#
# Raport NIE zawiera haseł, hashy haseł ani konfiguracji/kluczy VPN.
# Zawiera jednak adresy IP, nazwy kont i usług, więc traktuj go jako poufny.

set -u
export LC_ALL=C.UTF-8 SYSTEMD_PAGER= PAGER=cat

[[ $EUID -eq 0 ]] || { echo "Uruchom przez sudo (bez roota część danych będzie niedostępna)." >&2; exit 1; }

HOST="$(hostname)"
REPORT="$PWD/audyt-${HOST}-$(date +%Y%m%d-%H%M).txt"
umask 077
exec > >(tee "$REPORT") 2>&1

declare -a FINDINGS=()
high() { FINDINGS+=("[WYSOKIE] $*"); }
med()  { FINDINGS+=("[ŚREDNIE] $*"); }
low()  { FINDINGS+=("[NISKIE]  $*"); }
ok()   { FINDINGS+=("[OK]      $*"); }
has()  { command -v "$1" &>/dev/null; }

section() { printf '\n\n######## %s ########\n' "$*"; }
run() {   # run "opis" polecenie...
  local title=$1; shift
  printf '\n--- %s\n$ %s\n' "$title" "$*"
  timeout 60 "$@" 2>&1 | head -n 400
}

echo "Audyt bezpieczeństwa Kwiatomatu"
echo "Host: $HOST   Data: $(date -Is)"

# ====================================================================== SYSTEM
section "SYSTEM"
run "Wersja systemu" cat /etc/os-release
run "Jądro" uname -a
run "Czas działania" uptime
has dmidecode && run "Sprzęt" bash -c 'dmidecode -s system-manufacturer; dmidecode -s system-product-name'
run "Wirtualizacja" systemd-detect-virt
run "Dyski i szyfrowanie" lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS
run "Montowania (opcje)" findmnt -rno TARGET,OPTIONS /tmp /var/tmp /dev/shm /home

if lsblk -rno TYPE | grep -q crypt; then ok "Dysk zaszyfrowany (LUKS)."
else high "Dysk NIE jest zaszyfrowany. Kradzież komputera z automatu = dostęp do haseł VPN i danych."; fi

if has mokutil; then
  SB="$(mokutil --sb-state 2>&1)"; echo "$SB"
  grep -qi 'enabled' <<<"$SB" && ok "Secure Boot włączony." || med "Secure Boot wyłączony lub nieobsługiwany."
fi
run "TPM" bash -c 'ls /dev/tpm* 2>/dev/null || echo "brak TPM"'

# ====================================================================== AKTUALIZACJE
section "AKTUALIZACJE"
run "Odświeżenie listy pakietów (tylko odczyt)" apt-get -qq update
UPG="$(apt list --upgradable 2>/dev/null | grep -v '^Listing' )"
SEC="$(grep -c -- '-security' <<<"$UPG" || true)"
echo "$UPG" | head -n 100
CNT="$(grep -c . <<<"$UPG" || true)"
echo "Do aktualizacji: $CNT (w tym bezpieczeństwa: $SEC)"
(( SEC > 0 )) && high "$SEC pakietów z poprawkami bezpieczeństwa czeka na instalację."
(( CNT > 0 && SEC == 0 )) && low "$CNT pakietów czeka na aktualizację."
[[ -f /var/run/reboot-required ]] && med "System wymaga restartu (zainstalowane poprawki jądra/bibliotek nie działają): $(cat /var/run/reboot-required.pkgs 2>/dev/null | tr '\n' ' ')"
run "Automatyczne aktualizacje" bash -c 'cat /etc/apt/apt.conf.d/20auto-upgrades 2>/dev/null; systemctl is-enabled unattended-upgrades 2>&1'
if grep -q 'Unattended-Upgrade "1"' /etc/apt/apt.conf.d/20auto-upgrades 2>/dev/null && systemctl is-enabled unattended-upgrades &>/dev/null; then
  ok "Automatyczne aktualizacje bezpieczeństwa włączone."
else
  med "Automatyczne aktualizacje wyłączone. Jeśli celowo: instaluj poprawki ręcznie i regularnie."
fi
run "Ostatnie instalacje" bash -c 'grep -h " install \| upgrade " /var/log/dpkg.log 2>/dev/null | tail -n 15'
run "Źródła pakietów" bash -c 'grep -rhv "^\s*#" /etc/apt/sources.list /etc/apt/sources.list.d/ 2>/dev/null | grep -v "^\s*$"'
has pro && run "Ubuntu Pro" pro status
has snap && run "Snapy" snap list

# ====================================================================== SIEĆ
section "SIEĆ"
run "Interfejsy" ip -br addr
run "Trasy" ip route
run "DNS" resolvectl status --no-pager
if [[ ${NO_PUBLIC_IP:-0} != 1 ]]; then
  PUB="$(timeout 10 curl -fsS https://ifconfig.me 2>/dev/null || true)"
  echo "Publiczny adres wyjściowy: ${PUB:-nieznany}"
  if [[ -n $PUB ]] && ip -br addr | grep -qw "$PUB"; then
    high "Interfejs ma PUBLICZNY adres IP ($PUB): każdy otwarty port jest widoczny z całego internetu."
  fi
fi

# ====================================================================== PORTY
section "OTWARTE PORTY"
run "Nasłuchujące gniazda TCP/UDP (z procesami)" ss -tulpnH
while read -r proto _state _rq _sq local _peer proc; do
  addr="${local%:*}"; port="${local##*:}"
  name="$(grep -o '"[^"]*"' <<<"$proc" | head -1 | tr -d '"')"
  case "$addr" in
    127.*|"[::1]"|*%lo) continue ;;   # tylko lokalnie: OK
  esac
  case "$proto:$port" in
    udp:68|udp:546|udp:5353|udp:323) continue ;;   # DHCP, mDNS, chrony (klient)
  esac
  if [[ $addr == "0.0.0.0" || $addr == "*" || $addr == "[::]" ]]; then
    med "Port $proto/$port ($name) nasłuchuje na WSZYSTKICH interfejsach."
  else
    low "Port $proto/$port ($name) nasłuchuje na $addr."
  fi
done < <(ss -tulpnH 2>/dev/null)

# ====================================================================== FIREWALL
section "FIREWALL"
has ufw && run "UFW" ufw status verbose
run "nftables" nft list ruleset
run "iptables" iptables-save
UFW_ACTIVE=0
has ufw && ufw status | grep -q 'Status: active' && UFW_ACTIVE=1
NFT_RULES="$(nft list ruleset 2>/dev/null | grep -cE 'drop|reject' || true)"
if (( UFW_ACTIVE == 0 && NFT_RULES == 0 )); then
  high "Brak aktywnego firewalla: wszystkie nasłuchujące porty są dostępne z każdej sieci."
else
  ok "Firewall aktywny."
  if has ufw && ufw status | grep -Eq '^(22|22/tcp|OpenSSH)(\s+\(v6\))?\s+(ALLOW|LIMIT)\s+(IN\s+)?Anywhere'; then
    high "Firewall dopuszcza SSH z DOWOLNEGO adresu. Ogranicz do interfejsu/podsieci VPN."
  fi
fi

# ====================================================================== USŁUGI
section "USŁUGI"
run "Działające usługi" systemctl list-units --type=service --state=running --no-legend --no-pager
run "Usługi włączone przy starcie" systemctl list-unit-files --type=service --state=enabled --no-legend --no-pager
run "Nasłuchujące sockety systemd" systemctl list-sockets --no-pager
run "Timery" systemctl list-timers --all --no-pager
run "Usługi z błędem" systemctl --failed --no-pager
FAILED="$(systemctl --failed --no-legend | wc -l)"
(( FAILED > 0 )) && low "$FAILED jednostek systemd w stanie błędu (sprawdź, czy to nie np. firewall lub fail2ban)."

for s in avahi-daemon cups cups-browsed bluetooth apport whoopsie kerneloops rpcbind nfs-server smbd nmbd vsftpd telnet.socket postfix exim4 apache2 nginx mysql mariadb postgresql docker containerd snapd; do
  systemctl is-active --quiet "$s" 2>/dev/null && low "Działa usługa '$s': wyłącz, jeśli automat jej nie potrzebuje."
done

# Zdalny pulpit / narzędzia zdalnego dostępu (częsta furtka w kioskach)
section "ZDALNY DOSTĘP POZA SSH"
RA="$(ps -eo comm= | grep -Eiw 'x11vnc|vino-server|Xvnc|vncserver|tigervnc|xrdp|teamviewerd|teamviewer|anydesk|rustdesk|gnome-remote-desktop|krfb|ngrok|cloudflared|tailscaled|zerotier-one' | sort -u)"
PKGRA="$(dpkg -l 2>/dev/null | awk '/^ii/{print $2}' | grep -Ei 'vnc|xrdp|teamviewer|anydesk|rustdesk|remote-desktop|ngrok|cloudflared|tailscale|zerotier' )"
echo "Procesy: ${RA:-brak}"; echo "Pakiety: ${PKGRA:-brak}"
[[ -n $RA ]] && high "Działa narzędzie zdalnego dostępu poza VPN/SSH: $(echo $RA). Każde takie narzędzie to osobne drzwi do maszyny."
[[ -z $RA && -n $PKGRA ]] && med "Zainstalowane narzędzia zdalnego dostępu: $(echo $PKGRA). Usuń, jeśli nieużywane."

# Autologowanie w środowisku graficznym
section "ŚRODOWISKO GRAFICZNE / KIOSK"
run "Menedżer logowania" bash -c 'cat /etc/X11/default-display-manager 2>/dev/null; systemctl status display-manager --no-pager 2>/dev/null | head -n 3'
AUTO="$(grep -hsiE '^\s*(AutomaticLogin|autologin-user|User)\s*=' /etc/gdm3/custom.conf /etc/lightdm/lightdm.conf /etc/lightdm/lightdm.conf.d/* /etc/sddm.conf /etc/sddm.conf.d/* 2>/dev/null)"
echo "Autologowanie: ${AUTO:-brak}"
GETTY_AUTO="$(grep -rhs -- '--autologin' /etc/systemd/system/getty@*.d/ /etc/systemd/system/*.service 2>/dev/null)"
echo "Autologowanie konsoli: ${GETTY_AUTO:-brak}"
if [[ -n $AUTO || -n $GETTY_AUTO ]]; then
  AU="$(sed -n 's/.*=\s*//p' <<<"$AUTO" | head -1)"
  [[ -z $AU ]] && AU="$(grep -o -- '--autologin [^ ]*' <<<"$GETTY_AUTO" | awk '{print $2}' | head -1)"
  if [[ -n $AU ]] && id -nG "$AU" 2>/dev/null | grep -qwE 'sudo|admin|wheel'; then
    high "Autologowane konto '$AU' ma uprawnienia sudo: kto dostanie się do ekranu/klawiatury, ma administratora."
  else
    low "Włączone autologowanie (konto: ${AU:-?}). OK dla kiosku, o ile konto nie ma sudo."
  fi
fi

# ====================================================================== SSH
section "SSH"
if has sshd; then
  SSHD_T="$(sshd -T 2>/dev/null)"
  grep -Ei '^(port|listenaddress|permitrootlogin|passwordauthentication|kbdinteractiveauthentication|pubkeyauthentication|permitemptypasswords|maxauthtries|logingracetime|allowusers|allowgroups|denyusers|x11forwarding|allowtcpforwarding|allowagentforwarding|permittunnel|clientaliveinterval|maxstartups|usepam|authenticationmethods|kexalgorithms|ciphers|macs) ' <<<"$SSHD_T"
  run "Pliki konfiguracyjne SSH" ls -la /etc/ssh/sshd_config.d/
  g() { awk -v k="$1" '$1==k{print $2; exit}' <<<"$SSHD_T"; }

  case "$(g permitrootlogin)" in
    yes) high "SSH: logowanie na roota dozwolone (PermitRootLogin yes)." ;;
    no) ok "SSH: logowanie na roota zablokowane." ;;
    *) low "SSH: PermitRootLogin = $(g permitrootlogin) (zalecane: no)." ;;
  esac
  [[ $(g permitemptypasswords) == yes ]] && high "SSH: dozwolone puste hasła!"
  if [[ $(g passwordauthentication) == yes || $(g kbdinteractiveauthentication) == yes ]]; then
    PWAUTH=1
    med "SSH: logowanie hasłem włączone (planowane na teraz). Konieczne: fail2ban, ograniczenie SSH do VPN, AllowUsers, unikalne silne hasło na każdym automacie; docelowo klucze."
  else
    PWAUTH=0; ok "SSH: logowanie hasłem wyłączone."
  fi
  [[ -z "$(g allowusers)$(g allowgroups)" ]] && med "SSH: brak AllowUsers/AllowGroups: zalogować może się każde konto z hasłem (także konto kiosku)."
  MAT="$(g maxauthtries)"; (( ${MAT:-6} > 3 )) && low "SSH: MaxAuthTries = $MAT (zalecane 3)."
  LGT="$(g logingracetime)"; (( ${LGT:-120} > 30 )) && low "SSH: LoginGraceTime = $LGT s (zalecane 20-30)."
  [[ $(g x11forwarding) == yes ]] && low "SSH: X11Forwarding włączony (zalecane: no)."
  [[ $(g allowtcpforwarding) != no ]] && low "SSH: AllowTcpForwarding = $(g allowtcpforwarding): przejęte konto może tunelować ruch dalej (zalecane: no)."
  [[ $(g allowagentforwarding) == yes ]] && low "SSH: AllowAgentForwarding włączony (zalecane: no)."
  LA="$(grep -i '^listenaddress' <<<"$SSHD_T" | awk '{print $2}' | tr '\n' ' ')"
  grep -Eq '0\.0\.0\.0|\[::\]|^::' <<<"$LA" && med "SSH nasłuchuje na wszystkich interfejsach (także sieci komórkowej). Ogranicz firewallem do interfejsu VPN."
  [[ $(g port) == 22 ]] && echo "(Port 22: zmiana portu nie jest zabezpieczeniem, tylko zmniejsza szum w logach.)"
else
  PWAUTH=0; echo "Serwer SSH nie jest zainstalowany."
fi

run "Odciski kluczy hosta SSH (porównaj między automatami: muszą być RÓŻNE)" bash -c 'for k in /etc/ssh/ssh_host_*_key.pub; do ssh-keygen -lf "$k"; done'
run "machine-id (musi być różne na każdym automacie)" cat /etc/machine-id

run "Pliki authorized_keys" bash -c 'for f in /root/.ssh/authorized_keys /home/*/.ssh/authorized_keys; do [[ -f $f ]] && echo "$f: $(grep -cvE "^\s*(#|$)" "$f") kluczy" && awk "{print \"   \", \$1, \$NF}" "$f"; done'

# Próby logowania
section "PRÓBY LOGOWANIA SSH (7 dni)"
JL="$(journalctl -q --since '7 days ago' -u ssh -u ssh.socket -u sshd --no-pager 2>/dev/null)"
[[ -z $JL ]] && JL="$(cat /var/log/auth.log /var/log/auth.log.1 2>/dev/null | grep sshd)"
FAILS="$(grep -cE 'Failed password|Invalid user|authentication failure' <<<"$JL" || true)"
echo "Nieudane próby: $FAILS"
echo "Top adresy z nieudanymi próbami:"
grep -oE '(Failed password|Invalid user).* from [0-9a-fA-F:.]+' <<<"$JL" | awk '{print $NF}' | sort | uniq -c | sort -rn | head -n 15
echo "Udane logowania:"
grep -E 'Accepted (password|publickey|keyboard-interactive)' <<<"$JL" | awk '{for(i=1;i<=NF;i++) if($i=="Accepted"){print $(i+1), $(i+3), $(i+5)}}' | sort | uniq -c | sort -rn | head -n 20
(( FAILS > 50 )) && high "SSH: $FAILS nieudanych prób logowania w 7 dni: ktoś aktywnie próbuje zgadywać hasła."
(( FAILS > 0 && FAILS <= 50 )) && low "SSH: $FAILS nieudanych prób logowania w 7 dni (sprawdź adresy powyżej)."
run "Ostatnie logowania" last -n 20 -a
run "Ostatnie nieudane logowania (lastb)" lastb -n 20 -a

# ====================================================================== FAIL2BAN
section "FAIL2BAN"
if has fail2ban-client && systemctl is-active --quiet fail2ban; then
  run "Status" fail2ban-client status
  run "Jail sshd" fail2ban-client status sshd
  fail2ban-client status 2>/dev/null | grep -q sshd && ok "fail2ban chroni SSH." || med "fail2ban działa, ale bez jaila sshd."
else
  if (( PWAUTH == 1 )); then high "Brak fail2ban przy logowaniu SSH hasłem: nic nie blokuje zgadywania haseł."
  else med "Brak fail2ban."; fi
fi

# ====================================================================== KONTA
section "KONTA"
run "Konta z powłoką logowania" bash -c "awk -F: '\$7 !~ /(nologin|false|sync|halt|shutdown)\$/ {print \$1, \"uid=\"\$3, \$6, \$7}' /etc/passwd"
run "Status haseł (bez hashy)" bash -c "for u in \$(awk -F: '\$7 !~ /(nologin|false|sync|halt|shutdown)\$/ {print \$1}' /etc/passwd); do passwd -S \"\$u\"; done"
run "Członkowie grup administracyjnych" bash -c 'getent group sudo admin wheel lxd docker adm'
run "Reguły sudo" bash -c 'grep -rhv "^\s*#" /etc/sudoers /etc/sudoers.d/ 2>/dev/null | grep -v "^\s*$"'

UID0="$(awk -F: '$3==0 && $1!="root"{print $1}' /etc/passwd)"
[[ -n $UID0 ]] && high "Dodatkowe konta z UID 0 (root): $UID0"
EMPTY="$(awk -F: '$2==""{print $1}' /etc/shadow)"
[[ -n $EMPTY ]] && high "Konta z PUSTYM hasłem: $EMPTY"
passwd -S root 2>/dev/null | awk '{print $2}' | grep -qE '^(L|LK|NP)$' && ok "Hasło roota zablokowane." || med "Konto root ma ustawione hasło (zalecane: passwd -l root, administracja przez sudo)."
NOPASS="$(grep -rhs 'NOPASSWD' /etc/sudoers /etc/sudoers.d/ | grep -v '^\s*#')"
[[ -n $NOPASS ]] && med "Sudo bez hasła (NOPASSWD): $(echo "$NOPASS" | tr '\n' ';')"
for grp in docker lxd; do
  M="$(getent group $grp | cut -d: -f4)"; [[ -n $M ]] && high "Członkowie grupy '$grp' ($M) mają w praktyce uprawnienia roota."
done
grep -q 'nullok' /etc/pam.d/common-auth 2>/dev/null && low "PAM dopuszcza puste hasła (nullok w common-auth)."
run "Polityka haseł" bash -c 'grep -E "^\s*(minlen|minclass|dcredit|ucredit|lcredit|ocredit)" /etc/security/pwquality.conf 2>/dev/null || echo "domyślna (brak pwquality)"; grep -E "^PASS_(MAX|MIN)_DAYS" /etc/login.defs'
run "Katalogi domowe (uprawnienia)" bash -c 'ls -ld /home/* /root'

# ====================================================================== VPN (tylko wykrycie, bez treści konfiguracji)
section "VPN (tylko wykrycie; konfiguracja NIE jest odczytywana)"
run "Interfejsy tunelowe" bash -c 'ip -br link | grep -Ei "tun|tap|wg|ppp|ipsec|vti|xfrm" || echo brak'
run "Usługi VPN" bash -c 'systemctl list-units --no-legend --no-pager | grep -Ei "openvpn|wg-quick|wireguard|strongswan|ipsec|charon|xl2tpd|pptp|softether|zerotier|tailscale" || echo brak'
has nmcli && run "Połączenia VPN w NetworkManager" bash -c 'nmcli -t -f NAME,TYPE,AUTOCONNECT con show | grep -Ei "vpn|wireguard" || echo brak'
run "Uprawnienia plików VPN" bash -c 'ls -la /etc/openvpn /etc/openvpn/client /etc/wireguard /etc/ipsec.d /etc/NetworkManager/system-connections 2>/dev/null'
# Tylko pliki mogące zawierać sekrety (pomija np. standardowy skrypt update-resolv-conf)
WR="$(find /etc/openvpn /etc/wireguard /etc/ipsec.secrets /etc/ipsec.d /etc/NetworkManager/system-connections -type f -perm /o+r \
      \( -name '*.conf' -o -name '*.ovpn' -o -name '*.key' -o -name '*.pem' -o -name '*.p12' -o -name '*auth*' -o -name '*pass*' -o -name '*.secrets' -o -name '*.nmconnection' \) 2>/dev/null)"
[[ -n $WR ]] && high "Pliki VPN czytelne dla wszystkich użytkowników (hasło VPN może wyciec): $(echo $WR)"

# ====================================================================== OCHRONA SYSTEMU
section "MECHANIZMY OCHRONY"
has aa-status && run "AppArmor" aa-status
has aa-status && { aa-status --enabled 2>/dev/null && ok "AppArmor włączony." || med "AppArmor wyłączony."; }
systemctl is-active --quiet auditd && ok "auditd działa." || low "Brak auditd (brak dziennika zmian w plikach systemowych)."
run "Parametry jądra" sysctl kernel.kptr_restrict kernel.dmesg_restrict kernel.unprivileged_bpf_disabled kernel.yama.ptrace_scope kernel.sysrq fs.suid_dumpable net.ipv4.ip_forward net.ipv4.conf.all.rp_filter net.ipv4.conf.all.accept_redirects net.ipv4.conf.all.send_redirects net.ipv4.conf.all.accept_source_route net.ipv4.tcp_syncookies
[[ $(sysctl -n net.ipv4.conf.all.accept_redirects 2>/dev/null) == 1 ]] && low "Jądro akceptuje przekierowania ICMP (accept_redirects=1)."
[[ $(sysctl -n kernel.sysrq 2>/dev/null) != 0 ]] && low "Włączone klawisze SysRq (kernel.sysrq=$(sysctl -n kernel.sysrq)): fizyczna klawiatura może np. zrestartować system."
[[ $(sysctl -n net.ipv4.ip_forward 2>/dev/null) == 1 ]] && low "Włączone przekazywanie pakietów (ip_forward=1): OK tylko jeśli VPN/router tego wymaga."
systemctl is-enabled ctrl-alt-del.target 2>/dev/null | grep -q masked || low "Ctrl+Alt+Del restartuje system (klawiatura podpięta do automatu)."

# ====================================================================== USB
section "USB"
run "Urządzenia USB" lsusb
lsmod | grep -q '^usb_storage' && echo "usb-storage załadowany"
if has usbguard && systemctl is-active --quiet usbguard; then ok "USBGuard aktywny."
else low "Brak blokady USB (USBGuard / usb-storage): podłączony pendrive lub „fałszywa klawiatura” zadziała."; fi

# ====================================================================== PLIKI
section "PLIKI I ZADANIA"
run "Pliki SUID/SGID" find / -xdev \( -perm -4000 -o -perm -2000 \) -type f -printf '%m %u %p\n'
WW="$(find /etc /usr /opt /var/lib -xdev -type f -perm -0002 2>/dev/null | head -n 30)"
echo "Pliki zapisywalne dla wszystkich: ${WW:-brak}"
[[ -n $WW ]] && high "Pliki systemowe zapisywalne dla każdego użytkownika: $(echo $WW | head -c 300)"
run "Cron systemowy" bash -c 'cat /etc/crontab; ls -la /etc/cron.d /etc/cron.hourly /etc/cron.daily 2>/dev/null'
run "Crony użytkowników" bash -c 'for f in /var/spool/cron/crontabs/*; do [[ -f $f ]] && { echo "== $f"; grep -v "^#" "$f"; }; done'
run "rc.local" bash -c 'cat /etc/rc.local 2>/dev/null || echo brak'
run "Autostart graficzny" bash -c 'ls -la /etc/xdg/autostart /home/*/.config/autostart 2>/dev/null'
run "Własne usługi systemd" bash -c 'ls -la /etc/systemd/system/*.service 2>/dev/null'
run "Zrzuty pamięci" bash -c 'ulimit -c; cat /proc/sys/kernel/core_pattern'

# ====================================================================== LOGI
section "LOGI"
run "Ustawienia journald" bash -c 'grep -hv "^#" /etc/systemd/journald.conf /etc/systemd/journald.conf.d/*.conf 2>/dev/null | grep -v "^\s*$\|^\[" ; journalctl --disk-usage'
[[ -d /var/log/journal ]] || low "Dziennik systemowy nie jest trwały (znika po restarcie)."
run "Błędy z ostatnich 24 h" journalctl -p err --since '24 hours ago' --no-pager -q

# ====================================================================== WNIOSKI
section "WNIOSKI"
for lvl in WYSOKIE ŚREDNIE NISKIE OK; do
  for f in "${FINDINGS[@]}"; do [[ $f == "[$lvl]"* ]] && echo "$f"; done
done
echo
echo "Raport zapisany: $REPORT"
echo "Zawiera adresy IP i nazwy kont: przekazuj go tylko zaufanym osobom."
