# Samurai Sword Online

Онлайн-версия настольной карточной игры **Samurai Sword** (Emiliano Sciarra,
dV Giochi) для одной компании друзей: **3–7 игроков**, одна комната и одна
активная партия.

- **Клиент**: Godot 4.8 (GDScript), Windows x64, тёмная японская эстетика
  (красный/золотой), экраны Main Menu → Connection → Lobby → Game Table →
  Game Result.
- **Сервер**: отдельный headless-процесс Godot 4.8 на Linux VPS
  (1 vCPU / 1 ГБ RAM), ENet/UDP, authoritative, без БД, Node.js, Redis,
  REST и внешних зависимостей. Docker не требуется; для желающих есть
  опциональная упаковка готового серверного экспорта в `deployment/docker/`
  (Docker Compose).
- **Приватность**: сервер — единственный источник истины; клиент получает
  только персональный `PlayerGameView` (своя рука, публичный сброс и счётчики;
  колода, чужие руки, тайные роли и чужие resume-токены не отправляются).

## Документация

| Документ | Содержание |
|---|---|
| [`docs/game-rules.md`](docs/game-rules.md) | правила и допущения (единственный источник истины по механике) |
| [`docs/architecture.md`](docs/architecture.md) | модули, границы, контракты, отключения, ресурсы, тестирование |
| [`docs/network-protocol.md`](docs/network-protocol.md) | формат сообщений, view-модели, коды ошибок, безопасность |
| [`docs/development-guide.md`](docs/development-guide.md) | инструменты, запуск, UI preview, тесты, экспорт, отладка |
| [`docs/deployment.md`](docs/deployment.md) | развёртывание на VPS, обновление/откат, firewall, логи, безопасность |
| [`docs/roadmap.md`](docs/roadmap.md) | статус MVP, ограничения и возможные следующие шаги |
| [`docs/decisions/`](docs/decisions/) | принятые архитектурные решения (ADR 0001–0007) |
| [`AGENTS.md`](AGENTS.md) | правила работы агентов, зоны ответственности |

## Структура репозитория

```
project.godot, export_presets.cfg
scenes/app/boot.tscn            main scene: выбор режима клиент/сервер
scenes/client/**, scripts/ui/** UI-экраны, компоненты, тема, mock-клиент
scenes/server/**, scripts/server/** сервер: сессия, лобби, реестр, view, контроллер партии
scripts/game/**                 GameCore: правила, карты, эффекты, победа
scripts/client/**               ClientController и клиентская реплика view
scripts/network/**              протокол, Net (autoload), ENet-транспорт, соединение
scripts/shared/**               общие перечисления и события
scripts/settings/**             локальные настройки клиента (autoload Settings)
assets/**, resources/**         графика карт/персонажей, звуки, шрифты
tests/unit|network|integration  unit-, сетевые и интеграционные тесты
tools/**                        раннеры тестов, UI preview, обёртки PowerShell/Python
deployment/**                   systemd unit, скрипты сборки/установки/обновления
deployment/docker/**, .dockerignore  опциональный Docker/Compose-образ сервера
docs/**                         документация и ADR
export/**                       результаты экспорта (в .gitignore)
```

## Быстрый старт

Требования: локальный Godot 4.8 Stable (`console`-бинарник), Python 3.10+,
Windows PowerShell. Примеры используют путь
`D:\tools\godot-4.8-stable\Godot_v4.8-stable_win64_console.exe`; свой бинарник
можно указать через `$env:GODOT_BIN`.

```powershell
$godot = "D:\tools\godot-4.8-stable\Godot_v4.8-stable_win64_console.exe"

# 1. Кэш импорта
& $godot --headless --path . --import

# 2. Сервер (headless, UDP 24500, без пароля)
& $godot --headless --path . -- --server

# 3. Клиент (в отдельном терминале; можно запустить 3 экземпляра)
& $godot --path .
```

В клиенте: «Играть» → адрес `127.0.0.1`, порт `24500`, имя → «Подключиться» →
все нажимают «Готов» → владелец запускает партию (3–7 игроков).

Настройка сервера — переменные окружения (`SS_PORT`, `SS_INVITE_PASSWORD`,
`SS_INVITE_PASSWORD_FILE`, `SS_ADMIN_PASSWORD`, `SS_ADMIN_PASSWORD_FILE`,
`SS_GRACE_SECONDS`, ...) или аргументы после `--`
(`--port=`, `--seed=`, `--grace=`, `--verbose`, `--admin-password-file=`); полная
таблица — в `docs/architecture.md` §2 и `docs/development-guide.md`.

**Режим администратора (личный).** Если на сервере задан `SS_ADMIN_PASSWORD`,
внизу экрана подключения клиента появляется неприметная кнопка «Войти как
админ» (пароль администратора заменяет пригласительный). Администратор
автоматически становится владельцем лобби, может исключать игроков (в лобби,
после партии и во время партии — с её отменой и возвратом в лобби) и запускать
тестовую партию с 1–7 игроками без готовности остальных. Пустой
`SS_ADMIN_PASSWORD` полностью отключает админ-вход. Подробности —
`docs/network-protocol.md` (§8), `docs/game-rules.md` (§11.1),
`docs/deployment.md` (§6).

## Тесты

```powershell
python tools/run_all_tests.py              # unit + network + integration + ui (все шаги)
python tools/run_all_tests.py --only=unit  # только unit (~1 с)
python tools/run_all_tests.py --only=ui    # headless-проверка всех mock-экранов
python tools/run_network_tests.py --list   # 17 сетевых сценариев
python tools/run_integration_tests.py --list # 4 интеграционных сценария
.\tools\run_all_tests.ps1                  # то же в PowerShell
```

Ожидаемые сводки: `UNIT TESTS: 12 suites, ... 0 failures`, `NETWORK TESTS: 17/17 passed`,
`INTEGRATION TESTS: 4/4 passed`, `UI MOCK SMOKE: 19/19 screens passed`.

Предпросмотр UI без сервера:

```powershell
python tools/ui_preview.py --screen table --state discard
python tools/ui_preview.py --screen pending --pending battle_cry
python tools/ui_preview.py --screen result --state swordmaster
python tools/ui_preview.py --screen menu --state rules
python tools/ui_preview.py --screen menu --state reference
```

Перегенерация оригинальной графики и звуков (детерминированно, stdlib Python;
после этого — `--import`):

```powershell
python tools/generate_ui_art.py         # арт карт, портреты персонажей, логотип WINLINE
python tools/generate_sound_effects.py  # 14 WAV-эффектов в assets/audio/sfx
```

## Сборка и деплой

```powershell
# Клиент Windows (один файл: PCK встроен в exe)
& $godot --headless --path . --export-release "Windows Client" "export/client/SamuraiSwordOnline.exe"

# Сервер Linux (или .\deployment\scripts\build_server.ps1)
& $godot --headless --path . --export-release "Linux Dedicated Server" "export/server/SamuraiSwordServer.x86_64"
```

Клиент `export/client/SamuraiSwordOnline.exe` самодостаточен (PCK встроен):
его можно передать друзьям одним файлом. Для удобства передачи рядом можно
упаковать его в zip (`Compress-Archive`).

**Автообновление.** Клиент при запуске (и по кнопке «Проверить обновления» в
меню) сверяет свою версию с последним GitHub Release и после согласия
пользователя скачивает новый `SamuraiSwordOnline.exe`, заменяет им себя и
перезапускается. Чтобы выложить новую версию, поднимите версию в
`project.godot`/`export_presets.cfg`, пересоберите exe + zip и опубликуйте
релиз:

```powershell
python tools/publish_release.py --notes "Что нового"
```

Токен берётся из `GITHUB_TOKEN`/`GH_TOKEN` или `git credential fill`
(`github.com`); `--dry-run` показывает план без публикации. Подробности —
[`docs/development-guide.md`](docs/development-guide.md) §7.1.

Установка на VPS (Ubuntu/Debian, systemd, root):

```bash
sudo ./deployment/scripts/install_server.sh --from /path/to/export/server
# обновление:  sudo ./deployment/scripts/update_server.sh --from /path/to/new-release
# откат:       sudo ./deployment/scripts/update_server.sh --rollback
```

Скрипты не меняют firewall: UDP-порт (по умолчанию 24500) открывается
администратором вручную. Подробности — [`deployment/README.md`](deployment/README.md)
и [`docs/deployment.md`](docs/deployment.md).

Альтернатива без systemd — **Docker Compose** (нужен только Docker Engine +
Compose и готовый экспорт `export/server/`; Godot на VPS не требуется):

```bash
cp deployment/docker/.env.example deployment/docker/.env   # пароль, SS_HOST_PORT, тег
docker compose -f deployment/docker/docker-compose.yml up -d --build
docker compose -f deployment/docker/docker-compose.yml logs -f
```

Образ `samurai-sword-server` работает от непривилегированного пользователя,
с read-only rootfs, `cap_drop: ALL`, лимитом 512 МБ RAM и без volumes
(состояние партии — в памяти, как и в systemd-варианте). Внутри контейнера
сервер всегда слушает UDP 24500; наружу порт публикуется через `SS_HOST_PORT`.

## Безопасность (важно)

- **ENet/UDP не шифрует трафик.** Пригласительный пароль и пароль администратора
  передаются открытым текстом и являются простой проверкой доступа, а не
  криптографической защитой. Не используйте важные пароли; для игры через
  недоверенные сети применяйте VPN (например, WireGuard).
- Пароли сервера хранятся только в env/файле (`/etc/samurai-sword/server.env`,
  `invite_password`/`admin_password` с правами 0640 или env Docker), не в Git и
  не в логах (в лог пишется лишь `invite_password=set|not_set` и
  `admin_password=set|not_set`).
- Сервер не принимает от клиента состояние игры; лимиты размера/структуры
  сообщений, рейт-лимит JOIN и отключение нарушителей описаны в
  `docs/network-protocol.md` §9.
