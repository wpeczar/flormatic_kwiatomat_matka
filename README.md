# Kwiatomat: komputer matka (złoty obraz)

Skrypty do utwardzenia komputera matki (Ubuntu 24.04) i przygotowania jego dysku
do klonowania na automaty z kwiatami.

> **Ustawienia VPN są na razie poza zakresem.** Skrypty nie instalują, nie zmieniają
> i nie usuwają pakietów, plików konfiguracyjnych, usług ani kluczy VPN.
> Firewall blokuje tylko ruch przychodzący (wychodzący, w tym tunel VPN, jest dozwolony),
> nie usuwa istniejących reguł UFW i nie zmienia przekazywania pakietów (`ip_forward`).

| Plik | Co robi |
|---|---|
| `kwiatomat.conf` | Ustawienia: konto admina, adresy dopuszczone do SSH, opcje USB. **Uzupełnij najpierw.** |
| `01-utwardzanie.sh` | Utwardza system: SSH, firewall, fail2ban, jądro, audyt, aktualizacje. |
| `02-przygotuj-do-klonowania.sh` | Sprzątanie przed klonowaniem: historia poleceń, `~/.cache`, `known_hosts`, cache apt, `/tmp`, `/var/tmp`, logi. Nic poza tym nie zmienia. |
| `05-po-klonowaniu.sh` | Uruchamiany na sklonowanym automacie: naprawia uszkodzony `/boot/grub/grubenv` (komunikat GRUB „błąd: błędny blok środowiska” przy starcie). |
| `06-ssh-klucze.sh` + `klucze/kw4` | Logowanie SSH na `kw4` tylko kluczami adminów (plus klucz awaryjny), bez hasła. Ten sam skrypt zmienia listę kluczy. |
| `firstboot/` | NIEUŻYWANE (dawna usługa pierwszego startu klonu; skrypt 02 jej już nie instaluje). |

## Zanim zaczniesz: BIOS/UEFI i router

1. **BIOS/UEFI** komputera matki (powtórz na każdym automacie, bo ustawienia BIOS-u nie klonują się z dyskiem):
   - hasło administratora BIOS,
   - wyłączony boot z USB, z sieci (PXE) i z napędów zewnętrznych; jedyne urządzenie startowe to dysk,
   - włączony Secure Boot i TPM 2.0,
   - opcjonalnie: wyłączone nieużywane porty i interfejsy (Bluetooth, Wi-Fi, jeśli nie są potrzebne).
2. **Router w biurze**: upewnij się, że **nie ma przekierowania portu 22** (ani DMZ) na komputer matkę.
   Komputer ma być dostępny wyłącznie z sieci lokalnej.

## Krok 1: konto administratora i klucz SSH

Na komputerze matce (lokalnie):
```bash
sudo adduser serwis && sudo usermod -aG sudo serwis
```
Na swoim laptopie wygeneruj klucz (najlepiej sprzętowy na YubiKey: `-t ed25519-sk`):
```bash
ssh-keygen -t ed25519 -C "serwis-kwiatomat"
```
```bash
ssh-copy-id serwis@<ip-komputera-matki>
```
Sprawdź, czy logowanie kluczem działa, **zanim** cokolwiek zablokujesz.

## Krok 2: utwardzanie

Skopiuj ten katalog na komputer matkę, uzupełnij `kwiatomat.conf` (`ADMIN_USER`, `SSH_ALLOW_TEMP`, a gdy adresacja VPN będzie znana: `SSH_ALLOW_PERMANENT`) i uruchom:
```bash
chmod +x *.sh firstboot/*.sh && sudo ./01-utwardzanie.sh
```
Skrypt sam się zabezpiecza przed odcięciem Cię od komputera:
- Odmówi działania, jeśli konto admina nie ma klucza w `authorized_keys`.
- Za 10 minut **sam wyłączy firewall**, chyba że to anulujesz. Po sprawdzeniu logowania w **nowym** oknie wykonaj:
  ```bash
  sudo systemctl stop kwiatomat-ufw-rollback.timer
  ```

Potem zrestartuj komputer (`sudo reboot`) i zainstaluj swoją aplikację kiosku.

### Co zostało ustawione

- **SSH**: tylko klucze, bez roota, tylko grupa `sshadmins`, nowoczesna kryptografia,
  bez przekierowań portów i agenta. Plik `00-kwiatomat.conf` ma pierwszeństwo przed `50-cloud-init.conf`.
- **Firewall UFW**: wszystko przychodzące zablokowane, poza SSH z podsieci z `SSH_ALLOW_PERMANENT`
  (na stałe) i `SSH_ALLOW_TEMP` (tymczasowo, np. biuro). Istniejące reguły UFW zostają nietknięte;
  skrypt ostrzega, jeśli któraś dopuszcza SSH z dowolnego adresu.
- **fail2ban**: banuje po 3 nieudanych próbach, z coraz dłuższymi banami (do tygodnia).
- **Jądro**: utwardzone parametry sieci i jądra (`rp_filter` w trybie luźnym, żeby nie psuć tuneli VPN), zablokowane nieużywane protokoły,
  zablokowane pendrive'y (`BLOCK_USB_STORAGE`).
- **Konta**: zablokowane hasło roota, sudo z pełnym logiem sesji (`/var/log/sudo.log`, `/var/log/sudo-io`),
  bez pustych haseł, silne hasła, brak zrzutów pamięci.
- **Audyt** (`auditd`): zmiany kont, sudo, SSH, firewalla, crona, ładowanie modułów jądra,
  polecenia wykonywane jako root. Podgląd: `sudo ausearch -k root_cmd -i`.
- **Aktualizacje bezpieczeństwa** instalowane automatycznie, z restartem w nocy, jeśli jest wymagany.
- **Wyłączone usługi**: avahi, cups, bluetooth, apport, Ctrl+Alt+Del. ModemManager zostaje, jeśli wykryto modem.

## Logowanie SSH kluczami: `06-ssh-klucze.sh`

Wszyscy admini logują się na konto `kw4`, każdy **własnym** kluczem. Jest też jeden klucz awaryjny.
Klucze leżą w `/etc/ssh/authorized_keys/kw4` (właściciel root), więc `kw4` nie dopisze sobie klucza samo;
`~/.ssh/authorized_keys` nie jest używany. Hasło `kw4` zostaje do `sudo`, monitora i NoMachine.

**1. Klucze adminów.** Każdy admin u siebie (z hasłem do klucza):
```bash
ssh-keygen -t ed25519 -C "jan.kowalski"
```
i przysyła tylko plik `~/.ssh/id_ed25519.pub`. Klucz awaryjny generujesz raz, z podpisem zawierającym
słowo `AWARYJNY` (np. `-C "AWARYJNY-sejf"`). Plik prywatny i jego hasło trzymaj tylko w sejfie lub menedżerze haseł.

Na laptopie admina warto dodać do `~/.ssh/config` (serwer pozwala na 3 próby, a agent z wieloma kluczami
potrafi je wyczerpać, zanim dojdzie do właściwego):
```
Host kw*
    Port 2254
    User kw4
    IdentityFile ~/.ssh/id_ed25519
    IdentitiesOnly yes
```

**2. Plik `klucze/kw4`.** Jedna linia na klucz, podpis (imię.nazwisko) na końcu. Sprawdzenie bez zmian w systemie:
```bash
./06-ssh-klucze.sh --sprawdz
```
Skrypt odrzuca klucze prywatne, uszkodzone, zduplikowane, bez podpisu, RSA poniżej 3072 bitów
oraz plik bez klucza awaryjnego.

**3. Na komputerze matce** (przed sprzątaniem i klonowaniem):
```bash
sudo ./06-ssh-klucze.sh
```
Skrypt nie zadaje pytań. Hasło przez SSH wyłącza **tylko**, gdy działa lokalnie (monitor, NoMachine)
albo gdy bieżąca sesja SSH zalogowała się kluczem z pliku. Jeśli jesteś zalogowany przez SSH hasłem,
skrypt tylko instaluje klucze: zaloguj się wtedy kluczem w nowym oknie i uruchom skrypt ponownie z tamtej sesji.
Przed przeładowaniem SSH skrypt sprawdza (`sshd -t`, `sshd -T`), że ustawienia naprawdę obowiązują dla `kw4`;
jeśli nie, przywraca kopię i niczego nie przeładowuje.

Po skrypcie, w nowym oknie (pierwszej sesji nie zamykaj):
```bash
ssh -p 2254 kw4@<adres>
```
```bash
ssh -p 2254 -o PubkeyAuthentication=no kw4@<adres>
```
Pierwsze ma się zalogować, drugie ma skończyć się `Permission denied (publickey).`

**Sprawdzenie na kwiatomacie** (w sesji zalogowanej kluczem, na matce i na każdym klonie).

Czy klucze są na miejscu i kto może je zmienić:
```bash
ls -la /etc/ssh/authorized_keys/ && cat /etc/ssh/authorized_keys/kw4
```
Oczekiwany wynik:
- katalog `/etc/ssh/authorized_keys/` ma właściciela `root root` i uprawnienia `drwxr-xr-x`,
- plik `kw4` ma właściciela `root root` i uprawnienia `-rw-r--r--`, więc `kw4` może go czytać, ale nie zmienić,
- w pliku jest linia komentarza z datą instalacji, pod nią po jednej linii na klucz: klucze adminów
  i klucz `AWARYJNY-sejf`, tak samo jak w `klucze/kw4` w projekcie.

Jeśli katalogu albo pliku nie ma, skrypt 06 nie był uruchomiony na tej maszynie (albo klon pochodzi ze starego obrazu).

Czy serwer SSH naprawdę używa tych kluczy i odrzuca hasło:
```bash
sudo sshd -T | grep -E '^(authorizedkeysfile|passwordauthentication|authenticationmethods) '
```
`sshd -T` pokazuje ustawienia, które serwer faktycznie stosuje po złożeniu wszystkich plików konfiguracji.
Oczekiwany wynik (kolejność linii może być inna):
```
passwordauthentication no
authorizedkeysfile /etc/ssh/authorized_keys/%u
authenticationmethods publickey
```
- `authorizedkeysfile /etc/ssh/authorized_keys/%u`: klucze są brane z pliku roota, `~/.ssh/authorized_keys` jest pomijany,
- `passwordauthentication no`: logowanie hasłem przez SSH wyłączone,
- `authenticationmethods publickey`: jedyną metodą logowania jest klucz.

Jeśli jest `passwordauthentication yes` albo `authenticationmethods any`, skrypt zatrzymał się na etapie przejściowym
(był uruchomiony z sesji zalogowanej hasłem): zaloguj się kluczem i uruchom `sudo ./06-ssh-klucze.sh` jeszcze raz.

Klony dostają klucze razem z obrazem dysku (02 ich nie usuwa).

**Zmiana kluczy** (nowy admin, odejście admina): popraw `klucze/kw4` i uruchom skrypt ponownie na matce
i na każdym działającym automacie. Skrypt pokazuje, które klucze dodano, a które usunięto.
Nie pozwoli usunąć klucza, którym zalogowana jest bieżąca sesja (chyba że `FORCE=1`).

**Cofnięcie** (hasło przez SSH wraca, klucze dalej działają):
```bash
sudo rm /etc/ssh/sshd_config.d/00-kwiatomat-klucze.conf && sudo systemctl reload ssh
```
Kopia poprzedniej konfiguracji i przebieg: `/root/kwiatomat-backup-klucze-<data>/`.

## Krok 3: sprzątanie przed klonowaniem

Klonowanie dysku wykonuje osobne urządzenie. Przed nim uruchom na automacie:
```bash
sudo ./02-przygotuj-do-klonowania.sh
```
Skrypt robi tylko trzy rzeczy:
- u wszystkich użytkowników (i roota) usuwa historię poleceń, zawartość `~/.cache` i `known_hosts`,
- kasuje cache apt oraz zawartość `/tmp` i `/var/tmp` (bez plików ukrytych i prywatnych katalogów działających usług),
- czyści wszystkie logi w `/var/log` i dziennik systemowy.

Niczego innego nie zmienia (SSH, UFW, fail2ban, VPN, NoMachine, aplikacja, nazwa hosta, `machine-id`, klucze SSH)
i nie wyłącza komputera. Na końcu zamknij terminal poleceniem `history -c && exit`, wyłącz komputer i sklonuj dysk.

**Uwaga:** klony mają tę samą nazwę hosta, `machine-id`, klucze hosta SSH, identyfikator NoMachine i hasło `kw4`
co komputer matka. Trzeba je zmienić ręcznie na każdym klonie.

## Krok 4: po sklonowaniu dysku

Jeśli na sklonowanym automacie przy starcie pojawia się komunikat GRUB
„błąd: błędny blok środowiska. Naciśnięcie dowolnego klawisza kontynuuje…”, plik `/boot/grub/grubenv`
jest uszkodzony (zwykle wyzerowany). Wgraj i uruchom na klonie:
```bash
scp -P 2254 /home/wpeczar/projects/kwiatomat_matka/05-po-klonowaniu.sh kw4@<adres-klonu>:/home/kw4/wiktor/
```
```bash
cd /home/kw4/wiktor && chmod +x 05-po-klonowaniu.sh && sudo ./05-po-klonowaniu.sh
```
Skrypt nie zadaje pytań. Poprawnego pliku nie zmienia. Uszkodzony zapisuje w `/root/kwiatomat-po-klonowaniu-<data>/`,
tworzy nowy i ponownie uruchamia `grub-common` i `grub-initrd-fallback`. Potem `sudo reboot` i sprawdź, czy komunikat zniknął.

Jeśli komunikat pojawia się na **każdym** klonie, obraz dysku najpewniej pochodzi sprzed naprawy na komputerze matce.
Napraw plik na komputerze matce (skrypt 05 albo krok 11 skryptu 03) i zrób nowy obraz.

## Szyfrowanie dysku (LUKS + TPM): ważne przy klonowaniu

Automat stoi w miejscu publicznym, więc szyfrowanie dysku chroni dane (np. klucze dostępowe) po kradzieży komputera.
**Uwaga:** sklonowany dysk LUKS ma **ten sam klucz główny** na wszystkich automatach.
Dlatego na każdym automacie, po klonowaniu:
```bash
sudo cryptsetup reencrypt /dev/<partycja-luks>
```
Ta komenda działa online, ale trwa długo. Potem przypnij odblokowanie do TPM tego konkretnego komputera
i ustaw unikalny klucz awaryjny:
```bash
sudo systemd-cryptenroll /dev/<partycja-luks> --tpm2-device=auto --tpm2-pcrs=7 --wipe-slot=tpm2
```
```bash
sudo systemd-cryptenroll /dev/<partycja-luks> --recovery-key
```
Klucz awaryjny zapisz w bezpiecznym miejscu (menedżer haseł), osobno dla każdego automatu.

## Dalsze kroki (zalecane)

- **Hasło sudo** jest takie samo na wszystkich klonach. Rozważ zmianę hasła na każdym automacie
  albo certyfikaty SSH z krótką ważnością (własne CA).
- **Centralne logi** przez VPN (rsyslog/journald) i **powiadomienie o każdym logowaniu SSH**.
- **Ubuntu Pro** (Livepatch, ESM): darmowe dla 5 maszyn.
- **Terminal płatniczy** w osobnym segmencie sieci niż komputer z Ubuntu (PCI DSS).
- Przy konfiguracji VPN: unikalne dane logowania dla każdego automatu, ruch automat → automat zablokowany na serwerze VPN,
  a potem uzupełnienie `SSH_ALLOW_PERMANENT` i ponowne uruchomienie `01-utwardzanie.sh`.
