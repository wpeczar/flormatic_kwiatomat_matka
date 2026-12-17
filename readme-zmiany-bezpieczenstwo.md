# Kwiatomat kw4: analiza bezpieczeństwa i zmiany

Na podstawie audytu `audyt/audyt-kw4-Wyse-5070-Thin-Client-20261214-1101.txt` (2026-12-14, Dell Wyse 5070, Ubuntu 24.04.5).
Skrypt wprowadzający zmiany: [`03-zmiany-bezpieczenstwa.sh`](03-zmiany-bezpieczenstwa.sh).

---

## 1. Jak wygląda maszyna (z raportu)

| Element | Stan |
|---|---|
| Sieć | Kabel `enp1s0`, adres `192.168.46.150/24`, brama `192.168.46.1` (router). **Komputer nie ma publicznego IP**; publiczny adres `178.219.16.64` należy do routera. |
| VPN | Działa **na routerze** (RMS VPN `192.168.255.0/24` i OpenVPN `10.8.46.0/24`). Na komputerze brak tuneli; `openvpn.service` włączony, ale bez konfiguracji. **Nie ruszamy.** |
| Firewall UFW | **Aktywny**, domyślnie blokuje ruch przychodzący. SSH (2254) i NoMachine (4012) dopuszczone tylko z LAN `192.168.46.0/24` i z obu podsieci VPN. Vending App: UDP 5002/5012 z LAN. |
| SSH | Port 2254, logowanie hasłem, root zablokowany (ręczna zmiana z dzisiaj działa). |
| Zdalny pulpit | NoMachine (nxd, port 4012). Zainstalowany też `gnome-remote-desktop` (nie działa). |
| Konto | Jedno konto `kw4`: **autologowanie w GDM + sudo + SSH + aplikacja kiosku.** |
| Aplikacja | `vending-app.service` (Kwiatomat V12.10.30), `flormatic-display-guard.service`. |
| Dysk | **Bez szyfrowania**, Secure Boot **wyłączony**, TPM jest (`/dev/tpm0`). |

## 2. Wyniki analizy

### Wysokie ryzyko

| # | Problem | Co z tym robimy |
|---|---|---|
| W1 | **134 poprawek bezpieczeństwa nie zainstalowano** (libc, dbus, cups, expat, gstreamer...). Automatyczne aktualizacje były włączone, ale timer `apt-daily-upgrade` **nigdy się nie wykonał**. | **Decyzja: brak automatycznych aktualizacji.** Skrypt (krok 10) wyłącza je całkowicie. Aktualizacje tylko ręcznie, w zaplanowanym oknie serwisowym (rozdział 5). |
| W2 | **Logowanie SSH hasłem bez fail2ban**: nic nie blokuje zgadywania haseł (w 7 dni 11 nieudanych prób, wszystkie z biura). | Skrypt: krok 4, fail2ban. |
| W3 | **Autologowane konto `kw4` ma sudo** i jest tym samym kontem, przez które loguje się SSH i NoMachine. Kto ma dostęp do ekranu/klawiatury automatu albo przejmie aplikację kiosku, ma od razu administratora. | **Ręcznie, etap 2** (rozdział 5): osobne konto kiosku bez sudo. |
| W4 | **Dysk nieszyfrowany**: kradzież komputera z automatu = dostęp do wszystkich danych i haseł. | **Ręcznie, etap 2**: LUKS + TPM przy następnej instalacji/klonowaniu. |

### Średnie ryzyko

| # | Problem | Co z tym robimy |
|---|---|---|
| S1 | SSH: brak `AllowUsers`, `MaxAuthTries 6`, `LoginGraceTime 120`, włączone przekierowania X11/portów/agenta, stare algorytmy (hmac-sha1, umac-64, nistp). | Skrypt: krok 3. |
| S2 | Usługi zbędne w automacie: `cups-browsed`, bluetooth (karta Intel 9560 jest w komputerze), `kerneloops`, `snapd.autoimport`, `gnome-remote-desktop`, `motd-news`, cloud-init, avahi (rozgłasza się w sieci na UDP 5353). | Skrypt: krok 5 (Twoja lista + avahi). |
| S3 | Secure Boot wyłączony, brak hasła BIOS (do sprawdzenia). | **Ręcznie**: BIOS (rozdział 5). |
| S4 | Repozytorium spoza Ubuntu: PPA `deadsnakes` (Python). | Zostaw, jeśli aplikacja go potrzebuje; inaczej usuń. |

### Niskie ryzyko

| # | Problem | Co z tym robimy |
|---|---|---|
| N1 | PAM dopuszcza puste hasła (`nullok`). | Skrypt: krok 6. |
| N2 | Klawisze SysRq włączone (176), Ctrl+Alt+Del restartuje system. Ktoś z klawiaturą podpiętą do automatu może go zrestartować. | Skrypt: krok 7. |
| N3 | `send_redirects = 1`, `kptr_restrict = 1`. | Skrypt: krok 7. |
| N4 | Pendrive'y działają (każdy może podłączyć pamięć USB). | Skrypt: krok 8 (opcjonalnie, `USB_STORAGE_OFF=1`). |
| N5 | Brak auditd (brak śladu zmian w plikach systemowych). | Skrypt: krok 9. |
| N6 | Usługi w stanie błędu: `snapd`, `grub-common`, `grub-initrd-fallback`. Nie są problemem bezpieczeństwa, ale snapd nie działa, więc snap Firefox się nie aktualizuje. | Do sprawdzenia osobno. |

### Fałszywe alarmy w raporcie

- **„Pliki VPN czytelne dla wszystkich: `/etc/openvpn/update-resolv-conf`”**: to standardowy skrypt z pakietu OpenVPN, bez haseł. Poprawiłem `audyt/00-audyt.sh`, żeby go nie zgłaszał.
- **„Port nasłuchuje na WSZYSTKICH interfejsach” (SSH 2254, NoMachine 4012, avahi)**: ryzyko ogranicza UFW i to, że komputer stoi za routerem bez publicznego IP. Avahi i tak wyłączamy.
- **„SSH nasłuchuje także na sieci komórkowej”**: modem LTE jest w routerze, nie w komputerze. Komputer ma tylko kabel do routera.

### Co jest dobrze (bez zmian)

- UFW aktywny z sensownymi regułami: SSH i NoMachine tylko z LAN i VPN.
- Root: SSH zablokowany, hasło zablokowane (`root L`).
- AppArmor włączony, zrzuty pamięci wyłączone, `/home/kw4` niedostępny dla innych kont.
- CUPS i glances nasłuchują tylko lokalnie (127.0.0.1).
- Brak kont z UID 0 poza rootem, brak pustych haseł, brak plików zapisywalnych dla wszystkich.

---

## 3. Co robi skrypt, krok po kroku

Skrypt **nie rusza**: VPN (router, openvpn), istniejących reguł UFW (dodaje tylko regułę SSH z LAN, jeśli jej brakuje), portu SSH 2254, logowania SSH hasłem, NoMachine, aplikacji vending-app.
**Skrypt niczego nie aktualizuje** i wyłącza wszystkie automatyczne aktualizacje.
Skrypt nie zadaje żadnych pytań: wykonuje wszystkie kroki od początku do końca bez przerw.

| Krok | Co się dzieje | Dlaczego |
|---|---|---|
| **1. Kopia zapasowa** | Kopiuje `/etc/ssh`, `common-auth`, `sysctl.d`, fail2ban, listę włączonych usług, stan UFW i radia do `/root/kwiatomat-backup-<data>/`. Cały przebieg zapisuje w `przebieg.log`. | Każdą zmianę da się cofnąć. |
| **2. Root bez pytania o hasło** | `PermitRootLogin no` w `/etc/ssh/sshd_config.d/00-disable-root-login.conf` oraz blok `Match User root` z `PasswordAuthentication no` i `KbdInteractiveAuthentication no` na końcu `/etc/ssh/sshd_config` (tylko jeśli go tam nie ma; na kw4 już jest). Dodatkowo `passwd -l root`. | Bez bloku `Match` SSH zadaje pytanie o hasło roota, choć i tak odmówi. Z blokiem od razu odpowiada `Permission denied (publickey)`. |
| **3. Utwardzenie SSH** | Plik `/etc/ssh/sshd_config.d/01-kwiatomat-hardening.conf`: `AllowUsers kw4`, `MaxAuthTries 3`, `LoginGraceTime 30`, rozłączanie martwych sesji po 10 min, bez przekierowań X11/portów/agenta, nowoczesne szyfry. **Gwarantuje dostęp SSH z sieci lokalnej `192.168.46.0/24`**: jeśli w UFW nie ma reguły dla portu 2254 z tej sieci, dodaje ją (zmienna `SSH_LAN`, istniejących reguł nie zmienia). Sprawdza składnię (`sshd -t`); przy błędzie przywraca kopię. Zmiany są stosowane od razu, bez automatycznego cofania (przetestowane na kilku automatach). | Mniej prób na połączenie, przejęte konto nie może tunelować ruchu dalej. Logowanie hasłem zostaje (wyłącza je dopiero `05-ssh-klucze.sh`, opis w README.md). |
| **4. fail2ban** | Instaluje fail2ban, jail `sshd` na porcie 2254. **Sieci serwisowe nigdy nie są blokowane** (`ignoreip`): zawsze sieć lokalna `192.168.46.0/24`, a dodatkowo skrypt odczytuje z UFW podsieci, z których dozwolony jest SSH (na kw4: `192.168.46.0/24`, `10.8.46.0/24`, `192.168.255.0/24`). Można je podać ręcznie: `F2B_IGNORE="..."`. Usuwa dotychczasowe blokady. Pozostałe adresy: 5 błędnych haseł w 10 min = blokada 30 min, kolejne dłuższe (do 1 doby). | Logowanie z LAN i VPN zawsze działa. Uwaga: UFW wpuszcza SSH tylko z tych sieci, więc w praktyce fail2ban tylko rejestruje próby; ochronę zapewniają UFW, VPN i silne hasło. |
| **5. Zbędne usługi** | Usuwa `cups-browsed`; wyłącza `bluetooth` (i radio przez rfkill), `kerneloops`, `snapd.autoimport`, `gnome-remote-desktop` (dodatkowo zamaskowany), `motd-news.timer`; wyłącza cloud-init (`/etc/cloud/cloud-init.disabled`). **Wyłącza kartę dźwiękową** (blokada sterowników `snd_*`, `soundcore`, `pcspkr` w `/etc/modprobe.d/kwiatomat-bez-dzwieku.conf`, działa po restarcie) **i dźwięki systemowe GNOME** (dconf, zablokowane dla wszystkich kont). Wyłącza też **SSSD, avahi, CUPS** (drukowanie) i **Wi-Fi**. | Mniej działających programów to mniej miejsc do ataku. |
| **6. Puste hasła** | Usuwa `nullok` z `/etc/pam.d/common-auth`. | Konto z pustym hasłem nie zaloguje się nigdzie. |
| **7. Jądro i klawiatura** | `/etc/sysctl.d/99-kwiatomat.conf`: SysRq wyłączony, brak przekierowań ICMP, ukryte adresy jądra. Maskuje `ctrl-alt-del.target`. | Klawiatura podpięta do automatu nie zrestartuje systemu. |
| **8. Pendrive'y** (opcja) | **Tylko po uruchomieniu z `USB_STORAGE_OFF=1`** (domyślnie pomijane, pendrive'y działają). Blokuje moduły `usb-storage` i `uas` (plik `/etc/modprobe.d/kwiatomat-usb-storage.conf`) i od razu je wyładowuje, jeśli nic nie jest zamontowane. Nie zakłada blokady, gdyby system startował z dysku USB. Porty USB, klawiatura, ekran dotykowy i konwerter RS-485 (FTDI) działają dalej. | Nikt nie wgra ani nie wyniesie plików pendrive'em. |
| **9. auditd** | Rejestruje zmiany kont, sudo, SSH, UFW, usług, crona i polecenia wykonywane jako root. | Ślad po każdej zmianie w systemie. |
| **10. Wyłączenie automatycznych aktualizacji** | Plik `/etc/apt/apt.conf.d/99-kwiatomat-bez-auto-aktualizacji` (wszystkie `APT::Periodic` = 0, ma pierwszeństwo przed innymi plikami). Wyłącza i maskuje `apt-daily.timer`, `apt-daily-upgrade.timer`, `unattended-upgrades.service`, `update-notifier-download.timer`. Wstrzymuje odświeżanie snapów (`snap refresh --hold`), jeśli snapd działa. Usuwa `update-notifier` (`apt-get purge`; razem z nim znikają `update-manager`, `ubuntu-release-upgrader-gtk` i metapakiet `ubuntu-desktop-minimal`). | Nic nie zmieni się w systemie bez Waszej decyzji, a na ekranie aplikacji nie wyskakują okienka o aktualizacjach. |
| **11. GRUB: naprawa `grubenv`** | Sprawdza, czy `/boot/grub/grubenv` ma poprawny nagłówek `# GRUB Environment Block`. Jeśli plik jest uszkodzony (np. wyzerowany po zaniku prądu), zapisuje go w kopii, tworzy nowy (`grub-editenv … create`) i ponownie uruchamia `grub-common` i `grub-initrd-fallback`. Poprawnego pliku nie zmienia. | Znika komunikat „błąd: błędny blok środowiska” przy starcie (na kw4 naprawione 2026-12-15). |
| **12. Podsumowanie** | Pokazuje wyłączone usługi, stan SSH i fail2ban, **podłączone urządzenia USB** (lista `lsusb` bez wewnętrznych hubów, sterownik każdego urządzenia, porty `/dev/ttyUSB*` dla RS-485, ekran dotykowy, podłączone pamięci USB, stan blokady pendrive'ów) oraz instrukcję testu logowania. | Od razu widać, czy ekran i konwerter RS-485 są widoczne po zmianach. |

### Bez pytań

Skrypt nie zadaje pytań. CUPS, Wi-Fi, SSSD i avahi są **zawsze wyłączane**, a auditd **zawsze instalowany**.

Blokada pendrive'ów jest **opcjonalna** i domyślnie wyłączona. Włącza się ją bez pytania, zmienną przy uruchomieniu:
```bash
USB_STORAGE_OFF=1 ./03-zmiany-bezpieczenstwa.sh
```
Uruchomienie bez tej zmiennej nie zdejmuje blokady założonej wcześniej (cofnięcie: rozdział 6).

---

## 4. Jak uruchomić

**Na laptopie** (terminal WSL), kopiowanie skryptu:
```bash
scp -P 2254 /home/wpeczar/projects/kwiatomat_matka/03-zmiany-bezpieczenstwa.sh kw4@192.168.46.150:~/wiktor/
```

**Na kwiatomacie:**
```bash
ssh -p 2254 kw4@192.168.46.150
```
```bash
sudo -i
```
```bash
cd /home/kw4/wiktor && chmod +x 03-zmiany-bezpieczenstwa.sh
```
Wybierz jeden wariant:

| Pendrive'y | W sesji roota (po `sudo -i`) | Z konta `kw4` przez sudo |
|---|---|---|
| **NIE blokowane** (domyślnie) | `./03-zmiany-bezpieczenstwa.sh` | `sudo ./03-zmiany-bezpieczenstwa.sh` |
| **Blokowane** | `USB_STORAGE_OFF=1 ./03-zmiany-bezpieczenstwa.sh` | `sudo USB_STORAGE_OFF=1 ./03-zmiany-bezpieczenstwa.sh` |

- Przy `sudo` zmienna musi stać **po** `sudo`. W zapisie `USB_STORAGE_OFF=1 sudo ./…` sudo jej nie przekaże i blokada się nie włączy.
- Na starcie skrypt pokazuje `Blokada pendrive'ów USB: TAK` albo `nie`, a w podsumowaniu `AKTYWNA` albo `NIEAKTYWNA`.
- Uruchomienie bez blokady **nie zdejmuje** blokady założonej wcześniej. Usunięcie: `sudo rm /etc/modprobe.d/kwiatomat-usb-storage.conf && sudo reboot`.

**Po zakończeniu, NIE zamykając tej sesji**, w nowym oknie na laptopie:
1. Sprawdź logowanie:
   ```bash
   ssh -p 2254 kw4@192.168.46.150
   ```
   Jeśli nie działa, w otwartej sesji roota przywróć konfigurację SSH z kopii (polecenie wypisuje skrypt na końcu, patrz też rozdział 6).
2. Sprawdź, że root jest odrzucany bez pytania o hasło:
   ```bash
   ssh -p 2254 root@192.168.46.150
   ```
   Oczekiwany wynik: `root@192.168.46.150: Permission denied (publickey).`
4. Sprawdź NoMachine i działanie aplikacji (ekran, sprzedaż testowa, komunikacja Modbus po RS-485).
5. Zrestartuj komputer (`reboot`), gdy automat nie obsługuje klienta: dopiero wtedy karta dźwiękowa zniknie. Po restarcie `aplay -l` powinno pokazać, że nie ma kart dźwiękowych. Sprawdź ponownie aplikację i Modbus.

---

## 5. Czego skrypt nie robi (do zrobienia ręcznie)

0. **Ręczne aktualizacje bezpieczeństwa.** Automatyczne aktualizacje są wyłączone, więc poprawki trzeba instalować samodzielnie, np. raz w miesiącu w oknie serwisowym, najpierw na jednym automacie testowym. Na kw4 czeka 134 poprawek bezpieczeństwa. Służy do tego skrypt `04-aktualizacja-reczna.sh` (rozdział 8). Instalacja fail2ban i auditd przez skrypt 03 pobiera tylko te pakiety i ich ewentualne zależności.
1. **BIOS Dell Wyse 5070** (F2 przy starcie), na każdym automacie: hasło administratora BIOS, wyłączony boot z USB i PXE, włączony Secure Boot (Ubuntu działa z Secure Boot; sprawdź po włączeniu, czy system startuje).
2. **Osobne konto kiosku bez sudo** (problem W3). Docelowo: konto `kiosk` (autologowanie, aplikacja, bez sudo i bez SSH) i konto `kw4` tylko do administracji (SSH, sudo, bez autologowania). Wymaga przeniesienia `vending-app.service`, `vending_machine.desktop` i uprawnień do urządzeń (port szeregowy, ekran). Zrobimy to osobno, z testem na jednym automacie.
3. **Szyfrowanie dysku** (problem W4): przy następnej instalacji lub klonowaniu (LUKS + TPM).
4. **Unikalne hasło `kw4` na każdym automacie.** Jeśli dyski były klonowane, hasło jest prawdopodobnie wszędzie takie samo; to samo dotyczy kluczy hosta SSH. Porównaj odciski z raportów kilku automatów; muszą być różne.
5. **Klucze SSH zamiast haseł**: skrypt `05-ssh-klucze.sh` (opis w README.md) instaluje klucze adminów i ustawia `PasswordAuthentication no`.
6. **Reguła UFW `2254/tcp ALLOW IN 192.168.46.0/24`** (SSH z sieci lokalnej automatu): **zostaje celowo**, dostęp SSH z LAN ma działać zawsze. Skrypt dodaje ją, jeśli jej brakuje.
7. **NoMachine** loguje tym samym hasłem `kw4`, a fail2ban go nie chroni. Trzymaj NoMachine zaktualizowane i dostępne tylko z VPN (UFW już to ogranicza do LAN i VPN).
8. **ModemManager** działa, choć komputer nie ma modemu (LTE jest w routerze); można go wyłączyć: `systemctl disable --now ModemManager`.

---

## 6. Jak cofnąć zmiany

Kopia zapasowa: `/root/kwiatomat-backup-<data>/`.

| Zmiana | Cofnięcie |
|---|---|
| SSH (krok 3) | `rm /etc/ssh/sshd_config.d/01-kwiatomat-hardening.conf && systemctl reload ssh` |
| Cała konfiguracja SSH | `cp -a /root/kwiatomat-backup-<data>/ssh/sshd_config /etc/ssh/ && rm -rf /etc/ssh/sshd_config.d && cp -a /root/kwiatomat-backup-<data>/ssh/sshd_config.d /etc/ssh/ && systemctl reload ssh` |
| fail2ban | `systemctl disable --now fail2ban`; odblokowanie adresu: `fail2ban-client set sshd unbanip <adres>` |
| Usługa wyłączona | `systemctl enable --now <usługa>`; zamaskowana: najpierw `systemctl unmask <usługa>` |
| cups-browsed | `apt install cups-browsed` |
| cloud-init | `rm /etc/cloud/cloud-init.disabled` |
| Wi-Fi | `nmcli radio wifi on` |
| Bluetooth | `rfkill unblock bluetooth && systemctl enable --now bluetooth` |
| Karta dźwiękowa | `rm /etc/modprobe.d/kwiatomat-bez-dzwieku.conf`, potem restart |
| Dźwięki systemowe GNOME | `rm /etc/dconf/db/local.d/00-kwiatomat-dzwiek /etc/dconf/db/local.d/locks/00-kwiatomat-dzwiek && dconf update` |
| Puste hasła (nullok) | `cp /root/kwiatomat-backup-<data>/common-auth /etc/pam.d/common-auth` |
| Jądro | `rm /etc/sysctl.d/99-kwiatomat.conf && sysctl --system` |
| Ctrl+Alt+Del | `systemctl unmask ctrl-alt-del.target` |
| grubenv | Nie trzeba cofać (nowy plik jest poprawny). Uszkodzony oryginał: `/root/kwiatomat-backup-<data>/grubenv.uszkodzony`. |
| Pendrive'y | `rm /etc/modprobe.d/kwiatomat-usb-storage.conf` i restart |
| auditd | `systemctl disable --now auditd` |
| Automatyczne aktualizacje (ponowne włączenie) | `rm /etc/apt/apt.conf.d/99-kwiatomat-bez-auto-aktualizacji && systemctl unmask apt-daily.timer apt-daily-upgrade.timer unattended-upgrades.service update-notifier-download.timer && systemctl enable --now apt-daily.timer apt-daily-upgrade.timer` |

## 7. Weryfikacja

Po zmianach uruchom ponownie audyt i porównaj sekcję WNIOSKI:
```bash
cd /home/kw4/wiktor && ./00-audyt.sh
```
Szybkie sprawdzenie:
```bash
sshd -T | grep -E '^(permitrootlogin|passwordauthentication|allowusers|maxauthtries|x11forwarding|allowtcpforwarding) '
```
```bash
fail2ban-client status sshd
```
```bash
systemctl list-units --type=service --state=running --no-pager
```

---

## 8. Ręczna aktualizacja: `04-aktualizacja-reczna.sh`

Automatyczne aktualizacje są wyłączone, więc poprawki instaluje się tym skryptem, w terminie serwisowym, najpierw na jednym automacie.

**Przed:** najlepiej zrób kopię całego dysku (np. Clonezilla). Cofanie pojedynczych pakietów w Ubuntu jest trudne, a kopia dysku przywraca dokładnie poprzedni stan.

**Wgranie (z laptopa, przez SSH):**
```bash
scp -P 2254 /home/wpeczar/projects/kwiatomat_matka/04-aktualizacja-reczna.sh kw4@192.168.46.150:/home/kw4/wiktor/
```

**Uruchomienie: z terminala w NoMachine** (albo przy monitorze), nie przez samo SSH. Zerwanie połączenia SSH w trakcie instalacji pakietów mogłoby zostawić system w złym stanie. Terminal w NoMachine działa na samym automacie.
```bash
cd /home/kw4/wiktor && chmod +x 04-aktualizacja-reczna.sh && sudo ./04-aktualizacja-reczna.sh
```

**Co robi:**

| Krok | Działanie |
|---|---|
| 1. Kontrole | Spójność bazy pakietów (`dpkg --audit`), min. 3 GB wolnego miejsca. Ostrzega, jeśli uruchomiony przez SSH bez tmux. |
| 2. Kopia | Do `/root/kwiatomat-aktualizacje/<data>/`: wersja jądra, lista i wersje pakietów, kopia całego `/etc`, log przebiegu. |
| 3. Listy | `apt-get update`. Opcjonalnie wstrzymuje wybrane pakiety: `sudo HOLD="pakiet1 pakiet2" ./04-aktualizacja-reczna.sh`. |
| 4. Symulacja | Pokazuje, ile pakietów się zaktualizuje (w tym poprawek bezpieczeństwa), czy przyjdzie nowe jądro i **listę pakietów do usunięcia**. Nic nie instaluje. Dalej tylko po wpisaniu `AKTUALIZUJ`. |
| 5. Instalacja | Pyta o zatrzymanie aplikacji (`vending-app`, `flormatic-display-guard`). `apt-get full-upgrade` **zachowuje Wasze pliki konfiguracyjne** (np. `sshd_config` z blokadą roota); nowe wersje zapisuje obok jako `.dpkg-dist`. Usługi nie są restartowane w trakcie (needrestart tylko je wypisuje). |
| 6. Kontrola | Lista nowych plików `.dpkg-dist`, poprawność konfiguracji SSH, czy automatyczne aktualizacje są nadal wyłączone. **Nie robi `autoremove`**, tylko pokazuje, ile pakietów można usunąć. |
| 7. Restart | Pyta o restart. Bez restartu uruchamia aplikację z powrotem. |

**Po restarcie** (też z NoMachine albo przez SSH):
```bash
sudo /home/kw4/wiktor/04-aktualizacja-reczna.sh --po-restarcie
```
Sprawdza: nowe jądro, czy restart nie jest już wymagany, usługi (`vending-app`, `flormatic-display-guard`, `ssh`, `fail2ban`, `ufw`, `nxserver`), blokadę roota w SSH, wyjątki fail2ban, brak karty dźwiękowej, wyłączone automatyczne aktualizacje, obecność ekranu dotykowego i portu RS-485 (`/dev/ttyUSB*`). Potem sprawdź ręcznie: dotyk w aplikacji, sprzedaż testową, Modbus, NoMachine.

**Gdy system nie wstanie poprawnie:** przy starcie przytrzymaj **Shift** albo naciskaj **Esc**, wybierz **Advanced options for Ubuntu** i poprzednie jądro (zapisane w `jadro.txt` w katalogu kopii). W ostateczności odtwórz kopię dysku.
