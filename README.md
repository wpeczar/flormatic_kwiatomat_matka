## Skrypty

Numer w nazwie to kolejność użycia. Skrypty uruchamia się na kwiatomacie przez `sudo`.

| Skrypt | Gdzie i kiedy | Co robi |
|---|---|---|
| [`audyt/00-audyt.sh`](audyt/00-audyt.sh) | Na kwiatomacie, przed zmianami i po nich. | Audyt bezpieczeństwa **tylko do odczytu**: system, aktualizacje, sieć i otwarte porty, firewall, usługi, SSH i próby logowania, fail2ban, konta, USB, logi; na końcu wnioski. Zapisuje raport w bieżącym katalogu (raport jest poufny: adresy IP, konta). |
| [`03-zmiany-bezpieczenstwa.sh`](03-zmiany-bezpieczenstwa.sh) | Na matce i na działających automatach. | Utwardzenie na podstawie audytu: root bez dostępu przez SSH, utwardzony SSH (`AllowUsers kw4`, port 2254 bez zmian, reguła UFW dla LAN), fail2ban z wyjątkami dla LAN i VPN, wyłączenie zbędnych usług (CUPS, Bluetooth, Wi-Fi, SSSD, avahi i inne) i dźwięku, bez pustych haseł, utwardzenie jądra i Ctrl+Alt+Del, auditd, wyłączenie **wszystkich** automatycznych aktualizacji, naprawa `grubenv`. Blokada pendrive'ów tylko z `USB_STORAGE_OFF=1`. Nie rusza VPN, NoMachine ani aplikacji. Opis i cofanie: [readme-zmiany-bezpieczenstwo.md](readme-zmiany-bezpieczenstwo.md). |
| [`04-aktualizacja-reczna.sh`](04-aktualizacja-reczna.sh) | Ręcznie, np. raz w miesiącu, najpierw na jednym automacie; najlepiej z NoMachine albo przy monitorze. | Bezpieczna ręczna aktualizacja Ubuntu: kopia konfiguracji i listy pakietów, symulacja, instalacja po potwierdzeniu, kontrola ustawień, restart. Z `--po-restarcie` sprawdza automat po restarcie. Zachowuje pliki konfiguracyjne, bez `autoremove` i bez snapów. Opis: [readme-zmiany-bezpieczenstwo.md](readme-zmiany-bezpieczenstwo.md), rozdział 8. |
| [`05-ssh-klucze.sh`](05-ssh-klucze.sh) | Na matce przed klonowaniem; po zmianie kluczy także na działających automatach. | Logowanie SSH na `kw4` tylko kluczami adminów i kluczem awaryjnym z pliku `klucze/kw4`; wyłącza logowanie hasłem przez SSH. Z `--sprawdz` tylko sprawdza plik z kluczami (bez root). Opis niżej. |
| [`06-przygotuj-do-klonowania.sh`](06-przygotuj-do-klonowania.sh) | Na matce, tuż przed klonowaniem dysku. | Sprzątanie: historia poleceń, `~/.cache`, `known_hosts`, cache apt, `/tmp`, `/var/tmp`, logi. Nic innego nie zmienia i nie wyłącza komputera. Opis niżej. |
| [`07-po-klonowaniu.sh`](07-po-klonowaniu.sh) | Na każdym klonie, z `/home/kw4/scripts/` (też opcja 9 menu SSH). | Naprawia uszkodzony `/boot/grub/grubenv` (komunikat GRUB „błąd: błędny blok środowiska” przy starcie; poprawnego pliku nie zmienia) i **zawsze** zakłada blokadę pendrive'ów (bez pytania, działa też po restarcie). Opis niżej. |
| [`08-wdrozenie.sh`](08-wdrozenie.sh) | Na **laptopie**, przy wdrażaniu wersji (teraz K3.9) na automaty, które już pracują. | Przez SSH wgrywa skrypty do `/home/kw4/scripts/`, uruchamia 03 i 05 (z kontrolą logowania kluczem i automatycznym cofnięciem), podmienia menu SSH, zapisuje wersję w `/etc/kwiatomat/wersja`. Z `--sprawdz` tylko pokazuje stan automatów. Opis niżej. |

Pozostałe pliki:

| Plik | Co zawiera |
|---|---|
| [`klucze/kw4`](klucze/kw4) | Klucze publiczne SSH adminów i klucz awaryjny; z niego korzysta `05-ssh-klucze.sh`. |
| [`konsolka_09_12_2026/.bashrc-kwiatomat`](konsolka_09_12_2026/.bashrc-kwiatomat) | Menu wyświetlane po zalogowaniu przez SSH (monitorowanie, temperatury, restart, osuszanie, kopia logów, klucz API, naprawa po klonowaniu). Na automacie jako `/home/kw4/.bashrc`. |
| [`readme-zmiany-bezpieczenstwo.md`](readme-zmiany-bezpieczenstwo.md) | Wyniki audytu, opis zmian skryptu 03 i ich cofania, ręczna aktualizacja skryptem 04. |

## Logowanie SSH kluczami: `05-ssh-klucze.sh`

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
./05-ssh-klucze.sh --sprawdz
```
Skrypt odrzuca klucze prywatne, uszkodzone, zduplikowane, bez podpisu, RSA poniżej 3072 bitów
oraz plik bez klucza awaryjnego.

**3. Na komputerze matce** (przed sprzątaniem i klonowaniem):
```bash
sudo ./05-ssh-klucze.sh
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

Jeśli katalogu albo pliku nie ma, skrypt 05 nie był uruchomiony na tej maszynie (albo klon pochodzi ze starego obrazu).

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
(był uruchomiony z sesji zalogowanej hasłem): zaloguj się kluczem i uruchom `sudo ./05-ssh-klucze.sh` jeszcze raz.

**Sprawdzenie klucza awaryjnego.** Zrób je po pierwszym uruchomieniu skryptu 05 na matce, po każdej zmianie
klucza awaryjnego i okresowo (np. raz na kwartał). Używaj **kopii z sejfu**: test sprawdza wtedy jednocześnie,
że klucz działa i że kopia w sejfie jest kompletna (plik i passphrase).

Odcisk palca klucza awaryjnego (potrzebny w kroku 3) pokazuje na laptopie, przy linii oznaczonej `[AWARYJNY]`:
```bash
./05-ssh-klucze.sh --sprawdz
```

Na laptopie z Linuksem albo WSL:

1. Zapisz plik prywatny z menedżera haseł jako `~/.ssh/kwiatomat-awaryjny` i ogranicz do niego dostęp
   (bez tego ssh odrzuci klucz z komunikatem `UNPROTECTED PRIVATE KEY FILE`):
   ```bash
   chmod 600 ~/.ssh/kwiatomat-awaryjny
   ```
2. Zaloguj się **tylko** tym kluczem (`IdentitiesOnly=yes`: ssh nie spróbuje Twojego zwykłego klucza z agenta).
   Zapyta o passphrase klucza awaryjnego z menedżera haseł:
   ```bash
   ssh -i ~/.ssh/kwiatomat-awaryjny -o IdentitiesOnly=yes -p 2254 kw4@<adres>
   ```
3. W tej sesji sprawdź w dzienniku, którym kluczem nastąpiło logowanie (jeśli pojawi się menu SSH, wybierz
   `4) Wyjdź do zwykłej konsoli Linux`). Ostatnia linia musi kończyć się odciskiem palca klucza awaryjnego
   z `--sprawdz`, a nie Twojego klucza:
   ```bash
   sudo journalctl -t sshd -t sshd-session --since "-15min" | grep 'Accepted publickey'
   ```
4. Wyloguj się i usuń plik z dysku:
   ```bash
   rm ~/.ssh/kwiatomat-awaryjny
   ```

Na laptopie z Windows (PowerShell) kroki są te same. Zapisz plik jako `$HOME\.ssh\kwiatomat-awaryjny`:
w tym folderze Windows nadaje mu właściwe uprawnienia, a w innym ssh może odrzucić klucz jako źle zabezpieczony.
```powershell
ssh -i "$HOME\.ssh\kwiatomat-awaryjny" -o IdentitiesOnly=yes -p 2254 kw4@<adres>
```
Krok 3 wykonujesz w otwartej sesji na kwiatomacie (polecenie jak wyżej). Na koniec:
```powershell
Remove-Item "$HOME\.ssh\kwiatomat-awaryjny"
```

Jeśli logowanie się nie udaje: `Permission denied (publickey)` oznacza, że klucza nie ma na tej maszynie
(sprawdź `cat /etc/ssh/authorized_keys/kw4`) albo plik z sejfu jest inny niż klucz w `klucze/kw4`.
Odcisk pliku z sejfu (nie pyta o passphrase) porównaj z linią `[AWARYJNY]` z `--sprawdz`:
```bash
ssh-keygen -lf ~/.ssh/kwiatomat-awaryjny
```
Błędna passphrase oznacza niekompletny wpis w sejfie. W obu przypadkach popraw to od razu,
póki działają klucze adminów.

**W prawdziwej awarii** (żaden klucz admina nie działa) postępujesz tak samo jak przy teście: plik z sejfu,
logowanie, usunięcie pliku. Klucz awaryjny opuścił wtedy sejf, więc po awarii wygeneruj nowy, podmień go
w `klucze/kw4` i uruchom `05-ssh-klucze.sh` na matce i na wszystkich automatach.

Klony dostają klucze razem z obrazem dysku (06 ich nie usuwa).

**Zmiana kluczy** (nowy admin, odejście admina): popraw `klucze/kw4` i uruchom skrypt ponownie na matce
i na każdym działającym automacie. Skrypt pokazuje, które klucze dodano, a które usunięto.
Nie pozwoli usunąć klucza, którym zalogowana jest bieżąca sesja (chyba że `FORCE=1`).

**Cofnięcie** (hasło przez SSH wraca, klucze dalej działają):
```bash
sudo rm /etc/ssh/sshd_config.d/00-kwiatomat-klucze.conf && sudo systemctl reload ssh
```
Kopia poprzedniej konfiguracji i przebieg: `/root/kwiatomat-backup-klucze-<data>/`.

## Sprzątanie przed klonowaniem: `06-przygotuj-do-klonowania.sh`

Klonowanie dysku wykonuje osobne urządzenie. Przed nim uruchom na automacie:
```bash
sudo ./06-przygotuj-do-klonowania.sh
```
Skrypt robi tylko trzy rzeczy:
- u wszystkich użytkowników (i roota) usuwa historię poleceń, zawartość `~/.cache` i `known_hosts`,
- kasuje cache apt oraz zawartość `/tmp` i `/var/tmp` (bez plików ukrytych i prywatnych katalogów działających usług),
- czyści wszystkie logi w `/var/log` i dziennik systemowy.

Niczego innego nie zmienia (SSH, UFW, fail2ban, VPN, NoMachine, aplikacja, nazwa hosta, `machine-id`, klucze SSH)
i nie wyłącza komputera. Na końcu zamknij terminal poleceniem `history -c && exit`, wyłącz komputer i sklonuj dysk.

**Uwaga:** klony mają tę samą nazwę hosta, `machine-id`, klucze hosta SSH, identyfikator NoMachine i hasło `kw4`
co komputer matka. Trzeba je zmienić ręcznie na każdym klonie.

## Po sklonowaniu dysku: `07-po-klonowaniu.sh`

Jeśli na sklonowanym automacie przy starcie pojawia się komunikat GRUB
„błąd: błędny blok środowiska. Naciśnięcie dowolnego klawisza kontynuuje…”, plik `/boot/grub/grubenv`
jest uszkodzony (zwykle wyzerowany). Skrypt docelowo leży na automacie w `/home/kw4/scripts/07-po-klonowaniu.sh`.
Jeśli go tam nie ma (nie przyszedł z obrazem dysku), wgraj go z laptopa:
```bash
ssh -p 2254 kw4@<adres-klonu> 'mkdir -p /home/kw4/scripts'
```
```bash
scp -P 2254 /home/wpeczar/projects/kwiatomat_matka/07-po-klonowaniu.sh kw4@<adres-klonu>:/home/kw4/scripts/
```
Uruchom go z menu SSH (opcja „9) Wyczyść błędy po sklonowaniu” w `konsolka_09_12_2026/.bashrc-kwiatomat`) albo ręcznie:
```bash
cd /home/kw4/scripts && chmod +x 07-po-klonowaniu.sh && sudo ./07-po-klonowaniu.sh
```
Skrypt nie zadaje pytań. Poprawnego pliku nie zmienia. Uszkodzony zapisuje w `/root/kwiatomat-po-klonowaniu-<data>/`,
tworzy nowy i ponownie uruchamia `grub-common` i `grub-initrd-fallback`. Potem `sudo reboot` i sprawdź, czy komunikat zniknął.

**Blokada pendrive'ów.** Skrypt 07 zawsze, bez pytania, blokuje pendrive'y i dyski USB: zapisuje
`/etc/modprobe.d/kwiatomat-usb-storage.conf` (ten sam plik co 03 z `USB_STORAGE_OFF=1`) i aktualizuje initramfs,
żeby blokada działała od samego startu komputera, także z pendrive'em włożonym przy starcie. Jeśli żadna pamięć USB
nie jest podłączona, blokada działa od razu; jeśli jest, zadziała po restarcie. Porty USB działają dalej: ekran dotykowy,
klawiatura, RS-485/Modbus (FTDI) i klucz ESP32. Jeśli system startuje z dysku USB, skrypt blokady nie zakłada.
Sprawdzenie po restarcie (pusty wynik = sterownik pendrive'ów nie jest załadowany):
```bash
lsmod | grep -E '^(usb_storage|uas) '
```
Cofnięcie:
```bash
sudo rm /etc/modprobe.d/kwiatomat-usb-storage.conf && sudo update-initramfs -u -k all && sudo reboot
```

Jeśli komunikat pojawia się na **każdym** klonie, obraz dysku najpewniej pochodzi sprzed naprawy na komputerze matce.
Napraw plik na komputerze matce (skrypt 07 albo krok 11 skryptu 03) i zrób nowy obraz.

## Wdrożenie wersji K3.9 na pracujące automaty: `08-wdrozenie.sh`

Wersja K3.9 to stan gałęzi `version/K3.9`: skrypty 03, 04, 05, 07, klucze z `klucze/kw4` i menu SSH.
Automaty sklonowane z nowego obrazu matki mają ją od razu; pracujące automaty aktualizujesz z laptopa (Linux albo WSL):
```bash
git checkout version/K3.9
```
Najpierw sprawdź stan, niczego nie zmieniając (pyta o hasło `kw4` do sudo):
```bash
./08-wdrozenie.sh --sprawdz <adres>
```
Wdrożenie, **najpierw na jednym automacie**:
```bash
./08-wdrozenie.sh <adres>
```
Potem na pozostałych, z pliku z adresami (jeden adres w linii, `#` to komentarz):
```bash
./08-wdrozenie.sh -f automaty.txt
```

Na każdym automacie skrypt po kolei:
1. otwiera połączenie SSH, które zostaje otwarte do końca (zabezpieczenie przed odcięciem), i pyta o hasło `kw4`
   do sudo (raz na całą serię; ponownie tylko wtedy, gdy na danym automacie hasło jest inne),
2. wgrywa do `/home/kw4/scripts/` skrypty 03, 04, 05, 07, `klucze/kw4`, menu SSH i plik `WERSJA`,
3. uruchamia `03-zmiany-bezpieczenstwa.sh` i sprawdza, że serwer SSH przyjmuje nowe połączenia,
4. uruchamia `05-ssh-klucze.sh` (instaluje klucze), loguje się **nowym połączeniem samym kluczem**, uruchamia 05
   ponownie z tamtej sesji (dopiero wtedy wyłącza logowanie SSH hasłem) i sprawdza, że hasło jest odrzucane
   (`Permission denied (publickey).`). Jeśli logowanie kluczem nie działa, przez otwarte połączenie cofa zmianę z 05:
   hasło przez SSH wraca,
5. podmienia `~/.bashrc` na menu SSH z projektu (poprzednie zostaje jako `~/.bashrc.przed-K3.9-<data>`),
6. zapisuje `/etc/kwiatomat/wersja` (wersja, commit, data) i sprawdza stan: ustawienia SSH, zgodność kluczy
   z `klucze/kw4`, menu, wyłączone automatyczne aktualizacje, usługi `vending-app`, `flormatic-display-guard`,
   `ssh`, `fail2ban`.

Przy pierwszym problemie skrypt kończy pracę i nie rusza kolejnych automatów. Aplikacji nie zatrzymuje i nie restartuje komputera
(karta dźwiękowa zniknie po najbliższym restarcie). Blokadę pendrive'ów włączasz tak samo jak w 03:
`USB_STORAGE_OFF=1 ./08-wdrozenie.sh <adres>`.

Wymagania: Twój klucz jest w `klucze/kw4` i ssh go używa (agent, `~/.ssh/config` albo `SSH_KEY=~/.ssh/id_ed25519`).
Skrypt wdraża tylko zatwierdzoną wersję: przy niezatwierdzonych zmianach albo innym commicie niż `version/K3.9` odmawia.
Log przebiegu: `logi-wdrozen/` (poza gitem, bo zawiera adresy automatów).

Po wdrożeniu sprawdź ręcznie: sprzedaż testową, dotyk, Modbus, NoMachine. Wersję na automacie pokazuje:
```bash
cat /etc/kwiatomat/wersja
```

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
- Przy konfiguracji VPN: unikalne dane logowania dla każdego automatu, ruch automat → automat zablokowany na serwerze VPN.
