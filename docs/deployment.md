# Развёртывание сервера Samurai Sword Online

Целевая площадка — один Linux VPS (1 vCPU, 1 ГБ RAM) с systemd, например
Ubuntu 22.04/24.04 LTS или Debian 12. Сервер — один headless-процесс Godot 4.8
без БД, Node.js и внешних зависимостей. Клиент — Windows x64
(`export/client/SamuraiSwordOnline.exe`).

Основной вариант развёртывания — нативный systemd-сервис (§1–§11). Для тех,
кому удобнее контейнер, есть опциональная упаковка того же готового экспорта в
Docker/Compose (§12): Docker не является зависимостью кода и не меняет
архитектуру — внутри контейнера запускается тот же один процесс.

> Раздел описывает **процедуру**. Реальное развёртывание на конкретном VPS,
> открытие портов и изменение firewall выполняются только с разрешения
> владельца сервера.

## 1. Что нужно на VPS

- root/sudo;
- systemd (unit ставится в `/etc/systemd/system/samurai-sword.service`);
- входящий **UDP**-порт (по умолчанию `24500`);
- около 100 МБ на диске под бинарник, PCK и пару релизов;
- исходящий доступ не требуется.

Установка на VPS не требует Godot: сервер собирается заранее (Windows или
Linux) и копируется готовыми файлами `SamuraiSwordServer.x86_64` +
`SamuraiSwordServer.pck`.

## 2. Сборка серверного экспорта

Пресет экспорта — `Linux Dedicated Server` в `export_presets.cfg`
(`custom_features="dedicated_server"`, `embed_pck=false`, в PCK не попадают
UI, клиент, `assets/`, `resources/`, тесты, документация, `deployment/`,
`tools/`). Для сборки нужны установленные Linux export templates от Godot 4.8.

Windows (PowerShell, из корня репозитория):

```powershell
.\deployment\scripts\build_server.ps1
```

Linux/macOS:

```bash
GODOT_BIN=/path/to/godot ./deployment/scripts/build_server.sh
```

Результат:

```
export/server/SamuraiSwordServer.x86_64   # ~76 МБ, Linux x86_64
export/server/SamuraiSwordServer.pck      # ~160 КБ, только серверные скрипты
```

Проверка PCK без Linux (Windows-бинарём Godot 4.8):

```powershell
& $godot --headless --main-pack export/server/SamuraiSwordServer.pck -- --port=24501
```

В логе должны появиться `[server] Samurai Sword Online — сервер запущен` и
строка `Конфигурация: port=24501, invite_password=not_set, ...`. Feature
`dedicated_server` зашит в PCK, поэтому флаг `--server` не обязателен.

## 3. Копирование на VPS

Создайте на VPS каталог релиза и скопируйте туда **оба** файла (удобно через
`scp`/`sftp`; сохраняйте имена):

```bash
ssh user@VPS 'mkdir -p ~/ss-release'
scp export/server/SamuraiSwordServer.x86_64 export/server/SamuraiSwordServer.pck user@VPS:~/ss-release/
```

Также на VPS нужен каталог `deployment/` из репозитория (скрипты и unit-файлы),
например `scp -r deployment user@VPS:~/ss-deploy/`. Скрипт
`install_server.sh` ожидает рядом с собой `update_server.sh` и каталог
`../systemd/` (то есть структуру `deployment/` целиком). Если `deployment/`
лежит в `~/ss-deploy/deployment`, то:

```bash
cd ~/ss-deploy
sudo ./deployment/scripts/install_server.sh --from ~/ss-release
```

## 4. Первичная установка: `install_server.sh`

```bash
sudo ./deployment/scripts/install_server.sh [--from DIR] [--port 24500]
                                            [--no-password] [--no-start]
                                            [--env-dir DIR] [--app-dir DIR]
```

Что делает скрипт (идемпотентно для пользователя/каталогов/файлов):

1. Создаёт системную группу и пользователя `samurai` (`nologin`, home
   `/var/lib/samurai-sword`).
2. Создаёт каталоги:
   - `/opt/samurai-sword/{bin,releases}` (root:root 0755);
   - `/etc/samurai-sword` (root:samurai 0750);
   - `/var/lib/samurai-sword` (samurai:samurai 0750).
3. Копирует `run_server.sh` в `/opt/samurai-sword/bin/run_server.sh`.
4. Если `/etc/samurai-sword/server.env` ещё нет — создаёт его (root:samurai 0640)
   с `SS_PORT=<port>` и `SS_GRACE_SECONDS=120`. Если не указан `--no-password`,
   генерирует 48-символьный hex-пароль (`openssl rand -hex 24` или `/dev/urandom`)
   в `/etc/samurai-sword/invite_password` (root:samurai 0640) и прописывает
   `SS_INVITE_PASSWORD_FILE=/etc/samurai-sword/invite_password`. **Пароль не
   печатается.** Существующий `server.env` не перезаписывается.
5. Устанавливает `/etc/systemd/system/samurai-sword.service` (при нестандартных
   `--app-dir`/`--env-dir` пути подставляются в unit) и
   `/etc/systemd/journald.conf.d/10-samurai-sword.conf`; выполняет
   `systemctl daemon-reload`, `systemctl enable samurai-sword.service`,
   перезапускает `systemd-journald`.
6. Если не указан `--no-start`, вызывает `update_server.sh --from <DIR>`:
   копирует релиз в `/opt/samurai-sword/releases/<timestamp>/`, включает
   симлинк `current`, запускает сервис и проверяет, что он активен.

Если `--from` не передан, используется `<repo>/export/server` (рядом с
`deployment/`).

Проверка после установки:

```bash
systemctl status samurai-sword --no-pager
journalctl -u samurai-sword -n 30 --no-pager
ss -lunp | grep 24500        # должен слушаться UDP 24500
```

Ожидаемые строки в журнале:

```
[server] Samurai Sword Online — сервер запущен
[server] Конфигурация: port=24500, invite_password=set, admin_password=not_set, grace_seconds=120.0, seed=random, join_rate=5/60.0с, join_timeout=10.0с, verbose=false
```

Пароли сами по себе в лог не пишутся (только `set`/`not_set`).

## 5. Firewall и сеть

Скрипты **не изменяют** firewall и правила VPS-панели. Открытие порта —
отдельное осознанное действие администратора. Примеры:

```bash
# ufw (если используется)
sudo ufw allow 24500/udp
# или только для доверенных адресов
sudo ufw allow from 203.0.113.10 to any port 24500 proto udp
```

В облачной панели (security group / firewall) нужно аналогично разрешить
входящий **UDP** на выбранный порт. Исходящие порты не требуются.

Клиент в окне подключения указывает адрес VPS и этот UDP-порт. Сервер слушает
`0.0.0.0` (все интерфейсы) на одном порту `SS_PORT`; административных портов,
HTTP/REST и веб-интерфейса нет.

## 6. Конфигурация сервера

Файл `/etc/samurai-sword/server.env` (формат `KEY=VALUE`, читается systemd
`EnvironmentFile` и `run_server.sh`; пример — `deployment/systemd/server.env.example`):

| Переменная | Аргумент (после `--`) | По умолчанию | Смысл |
|---|---|---|---|
| `SS_PORT` | `--port=N` | `24500` | UDP-порт |
| `SS_INVITE_PASSWORD` | — | пусто | пригласительный пароль (пусто = без пароля) |
| `SS_INVITE_PASSWORD_FILE` | `--password-file=PATH` | — | файл с паролем (первая строка; приоритет над `SS_INVITE_PASSWORD`) |
| `SS_ADMIN_PASSWORD` | — | пусто | пароль входа администратора (пусто = админ-вход отключён, `ADMIN_DISABLED`) |
| `SS_ADMIN_PASSWORD_FILE` | `--admin-password-file=PATH` | — | файл с паролем администратора (первая строка; приоритет над `SS_ADMIN_PASSWORD`) |
| `SS_GRACE_SECONDS` | `--grace=N` | `120` | таймаут переподключения игрока в идущей партии |
| `SS_SEED` | `--seed=N` | случайный | зерно RNG (для воспроизводимости) |
| `SS_VERBOSE` | `--verbose` | `0` | подробные логи |
| `SS_JOIN_RATE_MAX` | `--join-rate-max=N` | `5` | попыток `JOIN_REQUEST` с одного IP за окно |
| `SS_JOIN_RATE_WINDOW` | `--join-rate-window=SEC` | `60` | окно рейт-лимита, с |
| `SS_JOIN_TIMEOUT` | `--join-timeout=SEC` | `10` | ожидание `JOIN_REQUEST` после подключения peer'а, с |

Аргументы командной строки (передаются `run_server.sh ... -- --port=...`)
перекрывают значения env. После правки `server.env`:

```bash
sudo systemctl restart samurai-sword
```

Смена порта: изменить `SS_PORT`, при необходимости поправить unit/`run_server.sh`
не нужно, открыть новый UDP-порт в firewall, перезапустить сервис.

Пароль: чтобы задать свой, впишите `SS_INVITE_PASSWORD=...` (или укажите
`SS_INVITE_PASSWORD_FILE` на файл) и перезапустите сервис. Файл
`/etc/samurai-sword/invite_password` создан с правами root:samurai 0640;
прочитать его для сообщения друзьям можно, например:
`sudo cat /etc/samurai-sword/invite_password` — не публикуйте его в открытых
чатах и не коммитьте.

Пароль администратора (личный, для владельца сервера): задайте
`SS_ADMIN_PASSWORD=...` в `server.env` (или укажите `SS_ADMIN_PASSWORD_FILE` на
отдельный файл, например `/etc/samurai-sword/admin_password` с правами
root:samurai 0640) и перезапустите сервис. В лог попадает только
`admin_password=set|not_set`; сам пароль и поле `JOIN_REQUEST.payload.admin_password`
не логируются. Пустой `SS_ADMIN_PASSWORD` отключает админ-вход. В клиенте вход
выполняется неприметной кнопкой «Войти как админ» внизу экрана подключения:
администратор получает владение лобби, может исключать игроков (в т. ч. во время
партии) и запускать тестовую партию с 1–7 игроками без готовности. Подробности
протокола — `docs/network-protocol.md` §3.1/§8, правила тестовых партий —
`docs/game-rules.md` §11.1.

## 7. Обновление, откат, хранение релизов

```bash
sudo /path/to/deployment/scripts/update_server.sh --from /tmp/ss-release \
    [--release NAME] [--keep N] [--no-restart]
sudo /path/to/deployment/scripts/update_server.sh --rollback [--no-restart]
```

- `--from DIR`: каталог с `SamuraiSwordServer.x86_64` и `SamuraiSwordServer.pck`.
- `--release NAME`: имя релиза (по умолчанию UTC-метка `YYYYMMDD-HHMMSS`;
  допустимы `A-Za-z0-9._-`; существующее имя отклоняется).
- `--keep N`: сколько последних релизов хранить (по умолчанию 5, минимум 2;
  `current` и `previous` не удаляются).
- `--rollback`: меняет местами `current` и `previous` (повторный вызов
  возвращает обратно). Без `previous` завершается ошибкой.
- `--no-restart`: только разложить файлы и переключить симлинки, не трогая
  сервис.

Порядок при обновлении:

1. новый каталог `/opt/samurai-sword/releases/<name>/` с бинарником (0755),
   PCK (0644) и `release.txt` (`release`, `deployed_at`, `source`);
2. `previous` ← старый `current`, `current` ← новый релиз (`ln -sfn`, замена
   симлинка без разрыва пути);
3. `systemctl daemon-reload && systemctl restart samurai-sword`;
4. ожидание `systemctl is-active` до 15 с;
5. при неудаче — автоматический возврат `current` на предыдущий релиз и
   перезапуск; скрипт выходит с кодом 1 и подсказывает `journalctl`;
6. удаление старых релизов сверх `--keep`.

Во время перезапуска партия не сохраняется (сервер живёт в памяти): обновляйте
сервер, когда комната пуста или между партиями. Клиенты при потере сервера
возвращаются на экран подключения.

## 8. Журнал, мониторинг, ресурсы

```bash
journalctl -u samurai-sword -f                 # живой лог
journalctl -u samurai-sword -n 200 --no-pager  # последние строки
journalctl -u samurai-sword --since today
systemctl show samurai-sword -p ActiveState,SubState,MemoryCurrent,MainPID,TasksCurrent
```

- Журнал ограничен drop-in-файлом `/etc/systemd/journald.conf.d/10-samurai-sword.conf`:
  `SystemMaxUse=200M`, `RuntimeMaxUse=64M`, `SystemMaxFileSize=20M`,
  `MaxRetentionSec=14day`, `RateLimitBurst=200` за 30 с.
- Сервер логирует запуск/остановку, конфигурацию (без пароля), подключения и
  отключения (peer_id, имя, IP), отказы JOIN (код), старт/конец партии,
  отклонённые действия. **Не** логируются пароли, карты в руках, колода и
  resume-токены.
- Ограничения unit-файла: `MemoryHigh=384M`, `MemoryMax=512M`, `TasksMax=64`,
  `LimitNOFILE=1024` — рассчитаны на VPS 1 ГБ RAM и 3–7 игроков.
- `Restart=on-failure`, `RestartSec=3`, `StartLimitBurst=5` за 60 с: при падении
  сервис поднимается автоматически; частые падения останавливают автоперезапуск
  (смотрите журнал).
- `KillSignal=SIGTERM`, `TimeoutStopSec=15` — systemd корректно завершает Godot.
- `run_server.sh` запускает бинарник через `stdbuf -oL -eL` (если утилита
  доступна): под systemd stdout — это pipe, без построчной буферизации строки
  `[server] ...` задерживались бы в буфере и не сразу попадали в `journalctl`.
  То же самое сделано в Docker-образе (`deployment/docker/Dockerfile`).

## 9. Безопасность

- **Шифрования нет.** ENet/UDP не шифрует трафик. Пригласительный пароль
  передаётся в `JOIN_REQUEST` открытым текстом и проверяется сервером; это
  простая проверка доступа, а не защита от прослушивания. Не используйте важные
  пароли. Если нужна защита канала — VPN (WireGuard) или отдельный туннель.
- **Пароль** хранится только в `/etc/samurai-sword/server.env`/`invite_password`
  (0640, root:samurai) или в переменных окружения; не попадает в Git, unit-файл,
  логи и сообщения скриптов.
- **Изоляция сервиса**: `User=samurai`, `NoNewPrivileges=true`,
  `CapabilityBoundingSet=` (пусто), `ProtectSystem=strict`, `ProtectHome=true`,
  `PrivateTmp=true`, `ProtectKernelTunables/Modules`, `ProtectControlGroups`,
  `LockPersonality=true`, `RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX`.
- **Сетевой контур** (см. `docs/network-protocol.md` §9): лимит размера
  сообщения 32 КБ до разбора, проверка типов/глубины/числа узлов; лимит частоты
  `JOIN_REQUEST` по IP; отключение после 3 нарушений формата; таймаут JOIN 10 с;
  `max_clients = 9` (7 игроков + 2 запаса) на уровне ENet; сервер не принимает
  от клиента состояние игры; колода, чужие руки и тайные роли не отправляются.
- **Файлы релизов** принадлежат root и только читаются пользователем `samurai`;
  каталоги `/opt/samurai-sword` и `/var/lib/samurai-sword` не доступны на запись
  серверу.

## 10. Диагностика

| Симптом | Что проверить |
|---|---|
| `systemctl status` — `failed` | `journalctl -u samurai-sword -n 100`; чаще всего: бинарник не для x86_64/glibc, нет `SamuraiSwordServer.pck` рядом или порт занят (`address already in use`) |
| Сервис активен, клиент не подключается | открыт ли **UDP**-порт в ufw/облачной панели; верный ли адрес/порт; `ss -lunp \| grep <port>`; на клиенте — таймаут 10 с и экран ошибки подключения |
| `JOIN_REJECTED` `INVALID_PASSWORD` | пароль из `/etc/samurai-sword/invite_password` (или `SS_INVITE_PASSWORD`); после правки env — `systemctl restart` |
| `ROOM_FULL` / `GAME_IN_PROGRESS` | в комнате уже 7 игроков или идёт партия; новая партия — только через лобби после завершения/отмены текущей |
| `RATE_LIMITED` / `TOO_MANY_VIOLATIONS` | слишком частые попытки входа с одного IP или нарушения формата; подождите окно рейт-лимита |
| Обновление вернуло старую версию | сработал авто-rollback — смотрите `journalctl -u samurai-sword -n 100`, исправьте причину и повторите `update_server.sh` |
| `run_server.sh: server binary not found` | нет `/opt/samurai-sword/current/SamuraiSwordServer.x86_64` — выполните `update_server.sh --from DIR` |
| Нужно проверить без systemd | `sudo -u samurai SS_ENV_FILE=/etc/samurai-sword/server.env /opt/samurai-sword/bin/run_server.sh --port=24500` (в логе — понятная причина) |

## 11. Что проверено, а что нет

- Экспорт пресета `Linux Dedicated Server` выполнен, PCK проверен под Windows
  Godot 4.8 (`--main-pack`): сервер стартует и печатает конфигурацию с
  `dedicated_server` feature и без флага `--server`.
- Linux-бинарник `SamuraiSwordServer.x86_64` проверен в Docker
  (`debian:bookworm-slim`, см. §12): образ собирается и запускается, полный
  матч 3 headless-ботов через проброшенный UDP-порт дошёл до `finished`
  (`victory_of_honor`) у всех клиентов без нарушений приватности; потребление
  в покое — около 55 МБ RSS; логи видны в `docker logs` без задержки;
  `docker compose stop` завершает контейнер по `SIGTERM` (код 143 — штатно).
- systemd-скрипты: синтаксис проверен `bash -n`, логика `update_server.sh`
  проверена на песочнице с эмуляцией systemctl/симлинков; на реальном VPS
  systemd-путь ещё не запускался.
- Реальное развёртывание на VPS, открытие UDP-порта и настройка firewall —
  задача администратора; выполнять их нужно по инструкции выше (или по §12 для
  Docker) и только с разрешения владельца сервера. После первого деплоя
  проверьте журнал и потребление памяти под реальной нагрузкой (3–7 клиентов).

## 12. Docker / Docker Compose (опционально)

Альтернатива systemd: готовый серверный экспорт упаковывается в минимальный
образ `debian:bookworm-slim`. Внутри контейнера — тот же один headless-процесс
`SamuraiSwordServer.x86_64 --headless`; Godot на машине с Docker не требуется.
Docker не нужен для работы сервера и не является зависимостью кода — это лишь
способ доставки и запуска.

Файлы:

| Файл | Назначение |
|---|---|
| `deployment/docker/Dockerfile` | образ: пользователь `samurai`, `/app` только для чтения, `stdbuf -oL -eL` для построчного лога, `EXPOSE 24500/udp`, entrypoint |
| `deployment/docker/docker-compose.yml` | сервис `server`: сборка, публикация `${SS_HOST_PORT:-24500}:24500/udp`, env, hardening, лимиты, ротация логов |
| `deployment/docker/.env.example` | шаблон `deployment/docker/.env` (хост-порт, тег образа, пароль, тайм-аут, seed, рейт-лимит) |
| `.dockerignore` (корень) | allowlist: в контекст сборки попадают только `export/server/SamuraiSwordServer.x86_64` и `.pck` |

### 12.1. Сборка и запуск

1. Собрать серверный экспорт (§2) — нужны `export/server/SamuraiSwordServer.x86_64`
   и `export/server/SamuraiSwordServer.pck`.

2. Создать `.env` рядом с `docker-compose.yml` (файл не коммитить):

   ```bash
   cp deployment/docker/.env.example deployment/docker/.env
   # отредактировать: SS_INVITE_PASSWORD, SS_ADMIN_PASSWORD, при необходимости SS_HOST_PORT, SS_IMAGE_TAG
   ```

3. Запустить (из корня репозитория):

   ```bash
   docker compose -f deployment/docker/docker-compose.yml up -d --build
   docker compose -f deployment/docker/docker-compose.yml ps
   docker compose -f deployment/docker/docker-compose.yml logs -f
   ```

   Либо без compose:

   ```bash
   docker build -f deployment/docker/Dockerfile -t samurai-sword-server:latest .
   docker run -d --name samurai-sword-server --restart unless-stopped \
     --read-only --tmpfs /tmp:rw,noexec,nosuid,size=32m --cap-drop ALL \
     --security-opt no-new-privileges:true --pids-limit 64 --memory 512m --cpus 1 \
     -p 24500:24500/udp -e SS_PORT=24500 -e SS_INVITE_PASSWORD='...' \
     -e SS_ADMIN_PASSWORD='...' \
     samurai-sword-server:latest
   ```

4. Открыть на VPS выбранный **UDP**-порт (`SS_HOST_PORT`, по умолчанию 24500) в
   firewall/облачной панели — вручную, как в §5. Внутри контейнера порт всегда
   `24500` (`SS_PORT=24500`); наружу он публикуется через `SS_HOST_PORT`
   (`"${SS_HOST_PORT:-24500}:24500/udp"`). Клиент указывает адрес VPS и
   хостовый порт.

5. Проверить лог:

   ```bash
   docker logs samurai-sword-server
   ```

   Ожидаемые строки: `Godot Engine v4.8...`, `[server] Samurai Sword Online —
   сервер запущен`, `[server] Конфигурация: port=24500, invite_password=set, admin_password=set|not_set, ...`.
   Пароли в лог не пишутся (только `set`/`not_set`).

### 12.2. Переменные `.env`

| Переменная | По умолчанию | Смысл |
|---|---|---|
| `SS_HOST_PORT` | `24500` | UDP-порт на хосте, пробрасывается на `24500/udp` контейнера |
| `SS_IMAGE_TAG` | `latest` | тег локального образа `samurai-sword-server` (удобно для обновления/отката) |
| `SS_INVITE_PASSWORD` | пусто | пригласительный пароль (пусто = вход без пароля) |
| `SS_ADMIN_PASSWORD` | пусто | пароль входа администратора (пусто = админ-вход отключён) |
| `SS_GRACE_SECONDS` | `120` | тайм-аут переподключения игрока в идущей партии |
| `SS_SEED` | пусто (случайный) | зерно RNG партии |
| `SS_VERBOSE` | `0` | подробные логи (`1` — вкл.) |
| `SS_JOIN_RATE_MAX` | `5` | попыток `JOIN_REQUEST` с одного IP за окно |
| `SS_JOIN_RATE_WINDOW` | `60` | окно рейт-лимита, с |
| `SS_JOIN_TIMEOUT` | `10` | ожидание `JOIN_REQUEST` после подключения peer'а, с |

Файл с паролем (`SS_INVITE_PASSWORD_FILE`) в compose-варианте не используется;
если нужен именно файл — смонтируйте его и используйте прямое `docker run`/
systemd-вариант. После правки `.env`:

```bash
docker compose -f deployment/docker/docker-compose.yml up -d --force-recreate
```

### 12.3. Обновление и откат

```bash
# 1. Пересобрать export/server/ (build_server.ps1/.sh), затем новый образ с новым тегом:
docker build -f deployment/docker/Dockerfile -t samurai-sword-server:2026-12-24 .

# 2. В deployment/docker/.env указать SS_IMAGE_TAG=2026-12-24 и пересоздать контейнер:
docker compose -f deployment/docker/docker-compose.yml up -d --force-recreate

# 3. Откат — вернуть предыдущий тег в SS_IMAGE_TAG и снова up -d --force-recreate.
#    (Если образ собирался без тега, старый образ перезаписан; храните теги.)
```

Во время пересоздания контейнера партия не сохраняется (состояние в памяти):
обновляйте сервер, когда комната пуста или между партиями. Клиенты при потере
сервера возвращаются на экран подключения.

### 12.4. Безопасность и ресурсы

- **Без volumes:** состояние партии хранится только в памяти, persistent-данных
  нет. Поэтому контейнер можно запускать с `read_only: true`; запись разрешена
  только в `tmpfs /tmp` (32 МБ, `noexec,nosuid`) — там же `HOME=/tmp`.
- **Пользователь:** non-root `samurai` (создан в образе, `nologin`), файлы
  `/app` принадлежат root и только читаются.
- **Hardening (compose):** `cap_drop: ALL`, `no-new-privileges:true`,
  `pids_limit: 64`, `mem_limit`/`memswap_limit` 512 МБ, `cpus: 1.0`,
  `init: true`, `stop_grace_period: 15s`, ротация json-file логов (10 МБ × 3).
- **Порт:** только один UDP-порт; административных/HTTP-портов нет.
- **Шифрования нет:** ENet/UDP не шифрует трафик; пригласительный пароль и пароль
  администратора передаются в `JOIN_REQUEST` в открытом виде и являются проверкой
  доступа. Для недоверенных сетей — VPN. Пароль администратора храните только в
  `server.env`/файле (не в Git и не в логах).
- **Лог:** `stdbuf -oL -eL` включён в entrypoint намеренно — без него glibc
  буферизует stdout в pipe, и `docker logs` остаётся пустым до остановки
  контейнера. Пароли, руки, колода, resume-токены в лог не пишутся.
- **Замер:** в покое контейнер потребляет около 55 МБ RAM (лимит 512 МБ) и
  практически не использует CPU; запас для 1 ГБ VPS есть.

### 12.5. Использование без исходников на VPS

На VPS с Docker не нужны Godot и репозиторий целиком: достаточно скопировать
`deployment/docker/`, `.dockerignore` и `export/server/` либо передать уже
собранный образ:

```bash
docker save samurai-sword-server:2026-12-24 | gzip > samurai-sword-server.tar.gz
# на VPS:
gunzip -c samurai-sword-server.tar.gz | docker load
```

При сборке на VPS из `docker-compose.yml` с `build:` контекст — корень
репозитория; если исходников нет, уберите `build:` или используйте
`docker run`/`docker compose up` с заранее загруженным образом.
