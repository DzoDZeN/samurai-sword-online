# Деплой сервера Samurai Sword Online

Каталог содержит всё, что нужно для установки выделенного сервера на Linux VPS
(1 vCPU / 1 ГБ RAM): основной вариант — systemd, опционально — Docker Compose.
Подробное руководство с пояснениями и политикой безопасности — в
[`docs/deployment.md`](../docs/deployment.md).

## Состав

| Файл | Назначение |
|---|---|
| `systemd/samurai-sword.service` | unit-файл сервиса (`User=samurai`, `MemoryMax=512M`, `ProtectSystem=strict`, `Restart=on-failure`) |
| `systemd/server.env.example` | пример `/etc/samurai-sword/server.env` |
| `systemd/journald-samurai-sword.conf` | ограничение размера/срока хранения журнала journald |
| `scripts/build_server.sh` | сборка экспорта `Linux Dedicated Server` на Linux/macOS (`GODOT_BIN=...`) |
| `scripts/build_server.ps1` | то же на Windows (локальный Godot 4.8 + Linux export templates) |
| `scripts/install_server.sh` | первичная установка на VPS (root): пользователь, каталоги, env, unit, первый релиз |
| `scripts/update_server.sh` | доставка нового релиза, атомарное переключение `current`, rollback, авто-rollback |
| `scripts/run_server.sh` | запуск сервера из `/opt/samurai-sword/current` (используется systemd) |
| `docker/Dockerfile` | опциональный образ `debian:bookworm-slim` с готовым серверным экспортом |
| `docker/docker-compose.yml` | compose-сервис: порт `${SS_HOST_PORT:-24500}:24500/udp`, env, hardening, лимиты |
| `docker/.env.example` | шаблон `docker/.env` (хост-порт, тег образа, пароль, тайм-аут, seed, рейт-лимит) |
| `../.dockerignore` | allowlist контекста сборки: только `export/server/SamuraiSwordServer.x86_64` и `.pck` |

## Быстрый старт

1. Собрать серверный экспорт (Windows):

   ```powershell
   .\deployment\scripts\build_server.ps1
   # результат: export\server\SamuraiSwordServer.x86_64 + SamuraiSwordServer.pck
   ```

   или на Linux:

   ```bash
   GODOT_BIN=/path/to/godot ./deployment/scripts/build_server.sh
   ```

2. Скопировать репозиторий (или как минимум каталоги `deployment/` и `export/server/`)
   на VPS и выполнить под root:

   ```bash
   sudo ./deployment/scripts/install_server.sh --from /opt/ss-release
   ```

   Без `--from` берётся `<repo>/export/server`. При установке создаётся
   `/etc/samurai-sword/server.env` и случайный пригласительный пароль в
   `/etc/samurai-sword/invite_password` (в консоль не печатается).

3. Открыть UDP-порт (по умолчанию 24500) в firewall/VPS-панели — **вручную**,
   скрипты firewall не трогают. Пример для ufw:

   ```bash
   sudo ufw allow 24500/udp
   ```

4. Проверить:

   ```bash
   systemctl status samurai-sword
   journalctl -u samurai-sword -n 50 --no-pager
   ```

## Обновление и откат

```bash
# новый релиз (файлы SamuraiSwordServer.x86_64 + .pck в /tmp/ss-release)
sudo ./deployment/scripts/update_server.sh --from /tmp/ss-release --release 2026-12-24

# откат на предыдущий релиз (повторный rollback возвращает обратно)
sudo ./deployment/scripts/update_server.sh --rollback
```

Раскладка на диске:

```
/opt/samurai-sword/
  bin/run_server.sh
  releases/<release>/SamuraiSwordServer.x86_64, .pck, release.txt
  current  -> releases/<release>   (активный)
  previous -> releases/<old>       (для rollback)
/etc/samurai-sword/
  server.env          (root:samurai 0640)
  invite_password     (root:samurai 0640, если сгенерирован)
/var/lib/samurai-sword/  (StateDirectory, HOME сервиса)
```

`update_server.sh` копирует релиз в новый каталог, переключает симлинк `current`,
перезапускает сервис и до 15 секунд проверяет `systemctl is-active`. Если сервис
не поднялся — автоматически возвращает `current` на предыдущий релиз и
перезапускает его (код выхода 1). Старые релизы (сверх `--keep`, по умолчанию 5)
удаляются, `current` и `previous` не удаляются никогда.

### Альтернатива: Docker Compose (без systemd)

Если на VPS уже есть Docker Engine + Compose, Godot там не нужен — достаточно
готового экспорта `export/server/` и каталога `deployment/docker/`:

```bash
cp deployment/docker/.env.example deployment/docker/.env   # задайте SS_INVITE_PASSWORD, SS_ADMIN_PASSWORD и SS_HOST_PORT
docker compose -f deployment/docker/docker-compose.yml up -d --build
docker compose -f deployment/docker/docker-compose.yml logs -f
```

Внутри контейнера сервер всегда слушает UDP 24500; хостовый порт — `SS_HOST_PORT`.
Обновление: пересобрать экспорт, собрать образ с новым `SS_IMAGE_TAG`, сменить тег в
`.env` и выполнить `up -d --force-recreate`; откат — вернуть предыдущий тег. Подробности,
переменные, ограничения и проверка — в [`docs/deployment.md`](../docs/deployment.md) §12.

## Безопасность

- ENet/UDP **не шифрует** трафик; пригласительный пароль и пароль администратора —
  проверка доступа, а не криптографическая защита. Для игры через интернет при
  необходимости используйте VPN (например, WireGuard).
- Пароли хранятся только в `/etc/samurai-sword/*` (0640), переменных окружения
  systemd или env Docker-контейнера; в Git, логи и сообщения скриптов они не
  попадают. Пустой `SS_ADMIN_PASSWORD` отключает админ-вход.
- Сервис работает не от root, с пустым набором capabilities и `ProtectSystem=strict`.
- Сервер слушает один UDP-порт; административных портов и HTTP/REST нет.

Полное руководство: [`docs/deployment.md`](../docs/deployment.md).
