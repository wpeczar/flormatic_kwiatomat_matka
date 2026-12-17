#!/usr/bin/env bash
# Kwiatomat: pierwsze uruchomienie sklonowanego dysku.
# Generuje dane, które muszą być unikalne dla każdego automatu.
# Ustawień VPN nie zmienia.
# Uruchamiane raz przez kwiatomat-firstboot.service (flaga /etc/kwiatomat/firstboot-pending).
set -euo pipefail
umask 077

# shellcheck source=/dev/null
source /etc/kwiatomat/kwiatomat.conf
log() { echo "[kwiatomat-firstboot] $*"; }

# ---------------------------------------------------------------- nazwa hosta
SERIAL="$(dmidecode -s system-serial-number 2>/dev/null | tr -cd 'A-Za-z0-9' | tr 'a-z' 'A-Z' || true)"
case "$SERIAL" in
  ""|DEFAULTSTRING|TOBEFILLEDBYOEM|NONE|SYSTEMSERIALNUMBER|0*) SERIAL="$(head -c4 /dev/urandom | od -An -tx1 | tr -d ' \n' | tr 'a-f' 'A-F')" ;;
esac
NEW_HOST="${HOSTNAME_PREFIX}-${SERIAL:0:16}"
NEW_HOST="${NEW_HOST,,}"
hostnamectl set-hostname "$NEW_HOST" 2>/dev/null || echo "$NEW_HOST" > /etc/hostname
if grep -q '^127\.0\.1\.1' /etc/hosts; then
  sed -i "s/^127\.0\.1\.1.*/127.0.1.1\t$NEW_HOST/" /etc/hosts
else
  printf '127.0.1.1\t%s\n' "$NEW_HOST" >> /etc/hosts
fi
log "Nazwa hosta: $NEW_HOST"

# ---------------------------------------------------------------- machine-id
if [[ ! -s /etc/machine-id ]] || grep -q uninitialized /etc/machine-id; then
  systemd-machine-id-setup >/dev/null
fi
log "machine-id: $(cat /etc/machine-id)"

# ---------------------------------------------------------------- SSH
rm -f /etc/ssh/ssh_host_*
ssh-keygen -q -t ed25519 -N '' -C "$NEW_HOST" -f /etc/ssh/ssh_host_ed25519_key
SSH_FP="$(ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub | awk '{print $2}')"
log "Odcisk klucza SSH hosta: $SSH_FP"

# ---------------------------------------------------------------- USBGuard
if [[ ${ENABLE_USBGUARD:-0} == 1 ]] && command -v usbguard &>/dev/null; then
  usbguard generate-policy > /etc/usbguard/rules.conf
  chmod 600 /etc/usbguard/rules.conf
  systemctl enable usbguard.service
  log "USBGuard: dopuszczono $(grep -c '^allow' /etc/usbguard/rules.conf) urządzeń USB podłączonych teraz."
fi

# ---------------------------------------------------------------- informacja dla technika
cat > /etc/kwiatomat/tozsamosc.txt <<EOF
Nazwa hosta:            $NEW_HOST
Numer seryjny:          $SERIAL
machine-id:             $(cat /etc/machine-id)
SSH (odcisk ed25519):   $SSH_FP
Wygenerowano:           $(date -Is)
EOF
chmod 644 /etc/kwiatomat/tozsamosc.txt

install -d /etc/issue.d
cat > /etc/issue.d/kwiatomat.issue <<EOF

  KWIATOMAT  $NEW_HOST
  SSH:       $SSH_FP

EOF

rm -f /etc/kwiatomat/firstboot-pending
systemctl disable kwiatomat-firstboot.service >/dev/null 2>&1 || true
log "Gotowe. Dane zapisane w /etc/kwiatomat/tozsamosc.txt"
