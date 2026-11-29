# AmneziaWG for Asuswrt-Merlin

![2026-03-25 12 34 03](https://github.com/user-attachments/assets/0ecdf3bc-f58e-4628-8a92-5f2af5cbd2ce)


[[русский]](README.md) [[english]](README_EN.md)

VPN-клиент с обходом DPI-блокировок на базе [AmneziaWG](https://github.com/amnezia-vpn/amneziawg-go) с веб-интерфейсом для роутеров ASUS на прошивке [Asuswrt-Merlin](https://www.asuswrt-merlin.net/). Маршрутизация по устройствам и выборочная маршрутизация через GeoIP/GeoSite.

Полностью userspace-реализация -- не требует kernel module, работает на любой версии ядра.

<details>
    <summary>Поддерживаемые устройства</summary>

Роутеры ARM64 и ARM32 с Asuswrt-Merlin (`384.15` и новее, `3006.x`) и установленным Entware, например:

- GT-AX11000
- GT-AXE11000
- GT-AX6000
- RT-AX86U
- RT-AX86U Pro
- RT-AX88U
- RT-AX88U Pro
- RT-AX58U
- RT-AX56U
- TUF-AX5400

- RT-AC68U, RT-AC66U (ARM32)

Другие ARM-роутеры с Merlin тоже должны работать.

</details>

<img width="768" height="817" alt="AmneziaWG" src="https://github.com/user-attachments/assets/12297a4f-938b-40c8-88a6-b3219940007e" />


## Возможности

- **Протокол AmneziaWG 2.0** -- WireGuard с обфускацией DPI (Jc, Jmin, Jmax, S1-S4, H1-H4, I1-I5)
- **Протокол AmneziaWG 3.0** -- header protection, content padding, случайные тайминги хендшейка (HeaderProtectionKey, ContentPaddingAddition, RekeyAfterTime и др.), опционально -- задаётся только если сервер их поддерживает
- **Протокол AmneziaWG 3.1** -- RandomTrailers и DisableCookies, тоже опционально
- **Userspace-демон** -- на базе [amneziawg-go](https://github.com/amnezia-vpn/amneziawg-go), без kernel module
- **Веб-интерфейс** -- страница-аддон в стиле ROG, встроенная в панель роутера (VPN > AmneziaWG)
- **Импорт конфига** -- загрузка `.conf` файла из клиента Amnezia VPN (2.0, 3.0 и 3.1, включая MTU)
- **Маршрутизация по устройствам** -- политика VPN для каждого устройства: `VPN All`, `VPN Geo`, `Direct`
- **GeoIP по сервисам** -- IP-диапазоны Telegram, Discord, Meta, Cloudflare и др. через [itdoginfo/allow-domains](https://github.com/itdoginfo/allow-domains)
- **GeoSite по доменам** -- списки доменов через [itdoginfo/allow-domains](https://github.com/itdoginfo/allow-domains) + dnsmasq ipset
- **Свои домены и IP** -- ручное добавление доменов и CIDR-подсетей
- **Перехват DNS** -- принудительный DNS через dnsmasq, блокировка DoH/DoT для надёжной гео-маршрутизации
- **DNS через HTTPS (DoH) для всей сети** -- DNS роутера и всех устройств уходит по HTTPS (в прошивке есть только DoT), с запасным сервером и откатом на обычный DNS, если DoH недоступен
- **MSS clamping** -- автоматическое исправление TCP MSS для туннельного трафика
- **Автообновление** -- ежедневное обновление гео-списков по cron
- **Защита от утечек IPv6** -- IPv6 не обходит туннель для устройств с политикой VPN
- **Watchdog** -- перезапуск при отсутствии рукопожатия, не по одному потерянному ping
- **Проверенная установка** -- одна команда `curl | sh`, проверка SHA-256 пакета

## Требования

- [Прошивка Asuswrt-Merlin](https://www.asuswrt-merlin.net/download) (`384.15` и новее, `3006.x`)
- Установленный [Entware](https://github.com/Entware/Entware/wiki/Install-on-Asus-stock-firmware) (ставится через [amtm](https://diversion.ch/amtm.html))
- SSH-доступ к роутеру
- AmneziaWG-сервер (self-hosted) -- для быстрой установки сервера: [amneziawg-installer](https://github.com/bivlked/amneziawg-installer)

## Установка

### Быстрая установка (одна команда)

Подключитесь к роутеру по SSH и выполните:

```shell
curl -fsSL https://raw.githubusercontent.com/stxlvn/asuswrt-merlin-amneziawg/main/install.sh | sh
```

Установщик:
- проверит, что это Asuswrt-Merlin с поддержкой аддонов и установленным Entware;
- включит «JFFS custom scripts and configs», если они выключены (без них не работают кнопки веб-интерфейса);
- определит архитектуру роутера и скачает пакет из последнего релиза;
- **сверит SHA-256** пакета с тем, что опубликован в релизе, и только потом передаст его в `opkg`;
- при обновлении остановит туннель и запустит его снова после установки.

Дополнительные параметры (после `sh -s --`):

```shell
# конкретная версия
curl -fsSL https://raw.githubusercontent.com/stxlvn/asuswrt-merlin-amneziawg/main/install.sh | sh -s -- --version 2.0.0
# переустановить ту же версию
curl -fsSL https://raw.githubusercontent.com/stxlvn/asuswrt-merlin-amneziawg/main/install.sh | sh -s -- --force
# установить скачанный вручную пакет
sh install.sh --ipk /tmp/amneziawg_2.0.0-1_aarch64-3.10.ipk
```

Старая ссылка на `install-online.sh` продолжает работать и вызывает `install.sh`.

### Обновление

Кнопка **«Обновить до vX.Y.Z»** в веб-интерфейсе (появляется, когда вышла новая версия) или та же команда установки.
Настройки, скачанные гео-списки и состояние туннеля сохраняются.

### Из .ipk пакета вручную

```shell
scp amneziawg_2.0.0-1_aarch64-3.10.ipk admin@<ip-роутера>:/tmp/
ssh admin@<ip-роутера>
opkg install /tmp/amneziawg_2.0.0-1_aarch64-3.10.ipk
```

Какой пакет нужен:

| Пакет | Роутеры |
|-------|---------|
| `aarch64-3.10` | GT-AX11000, GT-AX6000, RT-AX86U, RT-AX88U и другие ARM64 |
| `armv7-3.2` | RT-AX56U, RT-AX58U и другие ARM32 HND |
| `armv7-2.6` | RT-AC68U, RT-AC66U и другие старые ARM32 |

### После установки

1. Выйдите и войдите заново в веб-интерфейс роутера
2. Перейдите в **VPN > AmneziaWG**
3. Нажмите **«Импорт конфига»** и загрузите `.conf` файл из клиента Amnezia VPN
4. Нажмите **«Применить»**, затем **«Запустить»**

## Использование

### Быстрый старт

1. Экспортируйте конфиг из клиента Amnezia VPN (файл `.conf`)
2. В интерфейсе роутера: **VPN > AmneziaWG > Импорт конфига** -- загрузите файл
3. Нажмите **«Применить»**, затем **«Запустить»**. Если туннель уже запущен и изменились ключи, адрес или параметры обфускации, «Применить» перезапустит его сам
4. Добавьте устройства в разделе **«Правила устройств»** с нужной политикой

Туннель считается рабочим, когда есть свежее рукопожатие с сервером. Если при ручном запуске его нет 60 секунд,
туннель останавливается, чтобы устройства с политикой «VPN (всё)» не остались без интернета.
При загрузке роутера туннель поднимается в фоне после появления WAN (отключается галочкой «Автозапуск»).
Watchdog раз в 5 минут перезапускает туннель, только если рукопожатия нет больше 3 минут или процесс упал.

### Политики маршрутизации

| Политика | Описание |
|----------|----------|
| **VPN (всё)** | Весь трафик устройства через VPN |
| **VPN (гео)** | Только трафик к выбранным GeoIP/GeoSite-адресам через VPN |
| **Напрямую** | Устройство обходит VPN |

Правило устройства всегда главнее политики по умолчанию. Устройства из списка DHCP привязываются по MAC,
поэтому правило не теряется при смене IP. Для устройств с MAC правило действует и для IPv6 (см. ниже).

### Списки GeoIP

Имена сервисов, IP-диапазоны которых идут через VPN (список: [itdoginfo/allow-domains/Subnets/IPv4](https://github.com/itdoginfo/allow-domains/tree/main/Subnets/IPv4)):

```
cloudflare,cloudfront,digitalocean,discord,google_meet,hetzner,meta,ovh,roblox,telegram,twitter
```

Работают по IP -- не зависят от DNS, идеальны для Telegram и других приложений, которые подключаются напрямую по IP.
Используются **только выбранные** сервисы (до 2.0.0 применялись все скачанные списки, независимо от выбора).

### Списки GeoSite

Имена для маршрутизации по доменам через dnsmasq. Помимо сервисов ([itdoginfo/allow-domains/Services](https://github.com/itdoginfo/allow-domains/tree/main/Services)) доступны категории ([Categories](https://github.com/itdoginfo/allow-domains/tree/main/Categories)) и страновые наборы:

```
cloudflare,cloudfront,digitalocean,discord,google_ai,google_meet,google_play,hdrezka,hetzner,meta,ovh,roblox,telegram,tiktok,twitter,youtube
```

Категории:

```
anime,block,geoblock,hodca,news,porn
```

Страны (готовые списки от itdoginfo — [Russia](https://github.com/itdoginfo/allow-domains/tree/main/Russia)/[Ukraine](https://github.com/itdoginfo/allow-domains/tree/main/Ukraine)):

| Имя | Описание |
|-----|----------|
| `ru_inside` | Ресурсы, блокируемые в России (для пользователей в РФ) |
| `ru_outside` | Российские ресурсы, недоступные за границей (для тех, кто вне РФ) |
| `ua_inside` | Список заблокированных в Украине ресурсов |

Скачиваются только выбранные списки; недостающие докачиваются автоматически после «Применить».
Требует, чтобы устройства использовали роутер как DNS-сервер. Для iPhone: **Настройки > Wi-Fi > (i) > DNS > Вручную > только IP роутера**.

### Свои записи

- **Свои домены** -- например `example.com`, поддомены включаются автоматически
- **Свои IP / подсети** -- например `8.8.8.8` или `1.1.1.0/24`

### DNS через HTTPS (DoH)

Флажок **DoH** шифрует DNS всей сети, а не только туннеля: dnsmasq продолжает обслуживать устройства (и
маршрутизацию по доменам), но вышестоящими серверами становятся локальные `https-dns-proxy`, по одному на
каждый DoH-сервер (основной и запасной). Пакет ставится из Entware при первом включении.

- Переключение делает хук `/jffs/scripts/dnsmasq.postconf`: он заменяет `servers-file=` на файл аддона, поэтому
  ни DNS провайдера, ни стоковый DoT (stubby, `127.0.1.1`) не используются, даже если DoT включить в GUI.
  Нужна опция «Enable JFFS custom scripts and configs».
- DNS переключается только после синхронизации времени (NTP): до неё TLS не проверить.
- Каждые 2 минуты аддон делает настоящий DoH-запрос к серверам (их имя резолвится через bootstrap DNS, а не через
  сам dnsmasq). Два промаха подряд -- временный возврат на обычный DNS, при восстановлении DoH включается снова.
- Устройства, которым DNS Director или VPN-клиент роутера назначают свой DNS, идут мимо dnsmasq и мимо DoH.

### Режим шифрованного DNS и DoT

Протокол на выбор: **DoH** (через `https-dns-proxy`) или **DoT** (свой экземпляр stubby на 127.0.0.1:5153: из прошивки
или из Entware; сервер задаётся как `IP#имя` или просто имя). Без галочки «Применить и для сети вне VPN» шифруется
только VPN-часть: домены VPN-списков получают локальный прокси как свой сервер, а устройства «VPN (всё)» --
отдельный dnsmasq на порту 5355 поверх прокси (их DNS-запросы перенаправляются туда, пока туннель запущен).

### Перехват DNS

Пока туннель запущен (а с шифрованным DNS для всей сети -- всегда), обычный DNS всех устройств перенаправляется на
роутер, DoT/DoQ и DNS по IPv6 отклоняются,
известным DoH-серверам, Firefox и iCloud Private Relay роутер отвечает NXDOMAIN, так что настраивать DNS на
устройствах не нужно. Исключение -- браузер, в котором вручную включён «Безопасный DNS» с малоизвестным сервером.

### Проверка связи

«Подключено» показывается, только если есть свежее рукопожатие и через туннель реально проходят данные (HTTP-запрос
при запуске и раз в 5 минут, счётчик принятых байт раз в минуту). «Рукопожатие есть, трафик не идёт» обычно значит,
что S3/S4 или H3/H4 не совпадают с сервером или на сервере другая версия AmneziaWG; версия, на которую рассчитан
конфиг, видна в статусе.

### IPv6

Туннель только IPv4. Чтобы IPv6 не уводил трафик мимо VPN, при включённом IPv6 на роутере роутер отклоняет
IPv6-соединения там, где по IPv4 трафик пошёл бы в туннель (политика «VPN (всё)» по умолчанию или по MAC,
и адреса из GeoSite-доменов для «VPN (гео)»). Устройство автоматически переходит на IPv4 и идёт через VPN.

## Сборка из исходников

Нужен только Docker (с BuildKit) и GNU tar (`brew install gnu-tar` на macOS):

```shell
./build.sh
```

Собирает в Docker `amneziawg-go` (aarch64, armv7, armv5) и статический `awg` (aarch64, arm на musl),
затем пакует `output/amneziawg_<версия>-1_<arch>.ipk` и `output/SHA256SUMS`.
Версии AmneziaWG закреплены в `Dockerfile` (тег + хеш коммита), тулчейны musl (github.com/cross-tools/musl-cross) проверяются по SHA-256.
Ядро и исходники прошивки не нужны.

Версия пакета берётся из `AWG_VERSION` в `addon/amneziawg.sh`. Релиз: тег `vX.Y.Z` → GitHub Actions
собирает пакеты и создаёт черновик релиза с `SHA256SUMS`.

### Тесты

```shell
python3 tests/test_backend.py     # бэкенд против симулятора iptables/ipset/ip/awg
python3 tests/test_installer.py   # установщик против заглушек opkg/curl/nvram
python3 tests/check_page.py       # синтаксис JavaScript страницы
node tests/page_logic.js          # импорт конфига, сохранение и миграция настроек на странице
python3 tests/webui/server.py     # страница в браузере: http://127.0.0.1:8088/ (симулятор httpd + роутера)
```

`tests/webui/server.py` отдаёт настоящую страницу так, как это делает httpd Merlin, принимает её формы
(`start_apply.htm`, `amng_custom`) и запускает настоящий бэкенд на том же симуляторе роутера, что и тесты, вместе
с cron. Сценарии переключаются через `POST /__sim/env` (например `SIM_HS_AGE=500` -- сервер перестал отвечать).

CI гоняет тесты под `dash` и под `busybox sh` с busybox-утилитами (как на роутере), плюс `shellcheck`.

## Управление через CLI

```shell
/jffs/addons/amneziawg/amneziawg.sh start      # запуск
/jffs/addons/amneziawg/amneziawg.sh stop       # остановка
/jffs/addons/amneziawg/amneziawg.sh restart    # перезапуск
/jffs/addons/amneziawg/amneziawg.sh status     # статус (JSON)
/jffs/addons/amneziawg/amneziawg.sh update_geo # перекачать выбранные гео-списки
/jffs/addons/amneziawg/amneziawg.sh update     # обновиться до последнего релиза
awg show                                       # состояние туннеля
cat /tmp/amneziawg/amneziawg.log               # журнал аддона
```

## Удаление

```shell
curl -fsSL https://raw.githubusercontent.com/stxlvn/asuswrt-merlin-amneziawg/main/install.sh | sh -s -- uninstall
```

Настройки (`awg_*` в `custom_settings.txt`) сохраняются для повторной установки. Удалить и их: `... | sh -s -- uninstall --purge`.

## Архитектура

```
Интернет <-- awg0 (туннель) <-- mangle-цепочка AWG (-i br+) <-- устройства LAN
                                     |   исключения: роутер, все подключённые подсети, мультикаст, DHCP/NTP, сервер VPN
                                     |   правила устройств (MAC/IP) -> RETURN
                                     |   политика по умолчанию
                                     |
                            AWG_GEO: ipset awg_geo (GeoIP + свои IP) / awg_dns (ответы dnsmasq)
                                     |
                            fwmark 0x100/0x100 -> таблица 300 -> awg0
```

Все правила живут в собственных цепочках (`AWG`, `AWG_GEO`, `AWG_MSS`, `AWG_IN`, `AWG_FWD`, `AWG_NAT`, `AWG_DNS`, `AWG6`),
поэтому остановка убирает их целиком. Со стороны туннеля нельзя открыть новое соединение к роутеру или в LAN.

| Компонент | Назначение |
|-----------|-----------|
| **amneziawg-go** | Userspace WireGuard-демон с расширениями AmneziaWG |
| **awg** | CLI-утилита для управления туннелем |
| **amneziawg.sh** | Backend: жизненный цикл, firewall, маршрутизация, гео-списки, перехват DNS, watchdog |
| **amneziawg_page.asp** | Веб-интерфейс (аддон для Merlin) |
| **install.sh** | Установка, обновление и удаление |

## FAQ

**В: Telegram не работает через VPN?**

О: Добавьте `telegram` в списки GeoIP. Telegram подключается по IP напрямую -- доменных списков недостаточно.

**В: Сайты не открываются на iPhone с политикой «VPN (гео)»?**

О: iPhone использует зашифрованный DNS (DoH), который обходит dnsmasq роутера. Настройте DNS вручную: Настройки > Wi-Fi > (i) > DNS > Вручную > только IP роутера.

**В: Статус «Нет связи с сервером»?**

О: Интерфейс поднят, но рукопожатия с сервером нет больше 3 минут. Проверьте адрес сервера, ключи и параметры обфускации (они должны совпадать с сервером), а также журнал. Watchdog будет пробовать переподключаться.

**В: Как добавить свой сервис по IP?**

О: Добавьте CIDR-диапазоны в поле «Свои IP / подсети», например `149.154.160.0/20,91.108.4.0/22` для Telegram.

**В: Поддерживается ли ARM32 (RT-AC68U)?**

О: Да, пакеты `armv7-2.6` и `armv7-3.2`.

## Автор

**Vadim Paramonov ([r0otx](https://github.com/r0otx))** -- оригинальный автор и разработчик проекта.

Этот репозиторий -- форк/продолжение, поддерживается [stxlvn](https://github.com/stxlvn) (AmneziaWG 3.0, смена источника гео-списков и другие доработки).

## Благодарности

- [AmneziaWG](https://github.com/amnezia-vpn) -- протокол и реализации
- [itdoginfo/allow-domains](https://github.com/itdoginfo/allow-domains) -- списки доменов и IP-диапазонов сервисов
- [Asuswrt-Merlin](https://www.asuswrt-merlin.net/) -- прошивка роутера
- [DanielLavrushin/asuswrt-merlin-xrayui](https://github.com/DanielLavrushin/asuswrt-merlin-xrayui) -- референс архитектуры маршрутизации

## Дисклеймер

Данный проект является техническим инструментом для обеспечения сетевой безопасности и приватности. Использование VPN в Российской Федерации не запрещено (по состоянию на март 2026). Автор не несёт ответственности за использование ПО в целях, противоречащих законодательству РФ или иных юрисдикций. Пользователь самостоятельно несёт ответственность за соблюдение применимого законодательства.

## Лицензия

MIT License
