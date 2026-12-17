# Kwiatomat: skrypty dla komputera matki i automatów

Skrypty bash do utwardzania, klonowania i wdrażania wersji na kwiatomatach (automaty z kwiatami).
Sprzęt: Dell Wyse 5070, Ubuntu 24.04, konto `kw4`, SSH na porcie 2254, aplikacja `vending-app.service`
i `flormatic-display-guard.service`. Opis skryptów dla ludzi: [README.md](README.md); audyt i zmiany 03:
[readme-zmiany-bezpieczenstwo.md](readme-zmiany-bezpieczenstwo.md).

## Język i styl

- Rozmowa, komunikaty skryptów, komentarze w skryptach i dokumentacja: **po polsku**.
- Komunikaty commitów: po angielsku, krótki tytuł w trybie rozkazującym (jak w historii gita).
- Skrypty używają wspólnych funkcji wypisywania: `step`, `say`, `okm` (✔), `warn` (!), `bad` (✘), `die`.
  Nowy skrypt: ten sam zestaw i ten sam wygląd.
- `set -uo pipefail`, `export LC_ALL=C.UTF-8`, nagłówek z opisem i sposobem użycia (wyświetlany przez `--help`).

## Numeracja skryptów

Numer = kolejność użycia: `audyt/00-audyt.sh`, `03` utwardzanie, `04` ręczna aktualizacja, `05` klucze SSH,
`06` sprzątanie przed klonowaniem, `07` po klonowaniu, `08` wdrożenie z laptopa. Nowe skrypty: dalej `09-...`.
Po dodaniu skryptu uzupełnij tabelę w README.md i rozdział z opisem.

## Zasady, których nie wolno łamać

- **Żadnych automatycznych aktualizacji** (apt, unattended-upgrades, snapy). Aktualizacje tylko ręcznie (04).
- **VPN nietykalny** (działa na routerze). Nie zmieniaj portu SSH 2254 ani istniejących reguł UFW.
- SSH ma zawsze działać z LAN `192.168.46.0/24` i z podsieci VPN (`10.8.46.0/24`, `192.168.255.0/24`):
  UFW i wyjątki `ignoreip` w fail2ban.
- **Porty USB muszą działać**: ekran dotykowy, klawiatura, RS-485/Modbus (FTDI, `/dev/ttyUSB*`),
  klucz ESP32 (`/dev/ttyACM*`). Blokujemy wyłącznie pamięci USB (`usb-storage`, `uas`), nigdy USB jako całość.
  W 03 blokada pendrive'ów jest opcjonalna (`USB_STORAGE_OFF=1`), w 07 zawsze.
- 03 i 07 **nie zadają pytań**. 04 pyta celowo (aktualizacja, restart).
- Bez komunikatów systemowych na ekranie aplikacji (update-notifier usunięty).
- SSH: jedno konto `kw4`, logowanie tylko kluczami z `klucze/kw4` (05). Hasło `kw4` zostaje do sudo,
  monitora i NoMachine. Każda zmiana SSH: kopia, `sshd -t` / `sshd -T`, przywrócenie kopii przy błędzie.
- `08-wdrozenie.sh` uruchamia na automatach **tylko 03 i 05**. 04 i 07 tylko wgrywa, 06 nie wgrywa
  (czyści `/var/log`, w tym logi aplikacji). Nie proponuj uruchamiania 04/06 z 08.
- Nie proponuj ponownie odrzuconych pomysłów: blokady sterownika `btusb`, zmiany `GRUB_RECORDFAIL_TIMEOUT`,
  osobnych kont SSH dla adminów.

## Wersje i wdrażanie

- Wersja = gałąź `version/K<nr>` (teraz `version/K3.9`). Po zmianie, która ma wejść do wersji:
  commit na `master`, `git branch -f version/K3.9 master`, push obu gałęzi (tylko na prośbę użytkownika).
- `08-wdrozenie.sh` odmawia wdrożenia przy niezatwierdzonych zmianach albo innym commicie niż `version/<WERSJA>`.
  Wersja jest w zmiennej `WERSJA` w 08; zapis na automacie: `/etc/kwiatomat/wersja`.
- Zmiana `konsolka_09_12_2026/.bashrc-kwiatomat` zmienia jego sumę kontrolną: `08 --sprawdz` pokaże menu
  jako niezgodne na automatach, które już je mają. Uprzedź o tym przed zmianą menu.
- `logi-wdrozen/` i raporty z `audyt/` zawierają adresy IP: nie wklejaj ich na zewnątrz.

## Sprawdzanie zmian

Nie ma tu automatu ani roota, więc przed oddaniem skryptu:
- `bash -n <skrypt>` (shellcheck nie jest zainstalowany),
- test na sucho z atrapami poleceń w katalogu tymczasowym (np. podstawione `ssh`, `lsblk`, `modprobe`,
  `update-initramfs` na początku `PATH`), z przypadkami: pierwsze uruchomienie, ponowne, błąd,
- jasno mów, co sprawdzono tylko na sucho, a co na prawdziwym automacie.
