# AGENTS.md — правила работы над Samurai Sword Online

Этот файл обязателен к прочтению каждому агенту (человеку или ИИ), работающему с репозиторием.

## 1. Что это за проект

Онлайн-версия настольной карточной игры **Samurai Sword** (Emiliano Sciarra, dV Giochi) для одной компании друзей:
- **Клиент**: Godot 4.8 (GDScript, 2D UI), Windows x64.
- **Сервер**: отдельный headless-процесс Godot 4.8 на Linux VPS (1 vCPU, 1 GB RAM), ENet/UDP, authoritative.
- **Одна комната, одна активная партия.** Никаких комнат-коллекций, матчмейкинга, БД, Node.js, Redis, REST API.
- **Docker — не runtime-зависимость и не часть архитектуры:** только опциональная упаковка готового серверного экспорта (`deployment/docker/**`, `.dockerignore`) для альтернативы systemd, внутри — тот же один headless-процесс. Сервер не требует Docker для запуска.

Документация (читать до любых изменений):
- `docs/game-rules.md` — правила и допущения (единственный источник истины по механике).
- `docs/architecture.md` — модули, границы, контракты, политика отключений.
- `docs/network-protocol.md` — формат сообщений, view-модели, коды ошибок, поведение при сбоях.
- `docs/development-guide.md` — как запускать, тестировать, экспортировать.
- `docs/decisions/` — принятые архитектурные решения.

## 2. Жёсткие правила

1. **Не выдумывать правила.** Всё, чего нет в `docs/game-rules.md`, сначала фиксируется там (с пометкой `[И]`), затем реализуется. Новые числа/эффекты — в `scripts/game/core/card_catalog.gd`, не в коде правил.
2. **Сервер — единственный источник истины.** Клиент не изменяет игровое состояние; UI не управляет правилами; клиент никогда не присылает своё состояние.
3. **Приватность.** Сервер не отправляет клиентам колоду, чужие руки, тайные роли (до конца партии), чужие resume-токены. Скрытие данных — только на сервере (`PlayerViewBuilder`), не в UI.
4. **Протокол.** Любое сетевое сообщение — только через `NetworkProtocol` и `Net` (`scripts/network/network_manager.gd`). Только сериализуемые Dictionary/Array/примитивы. Никаких Node/Resource/PackedScene в RPC. Изменение протокола = одновременное обновление `network_protocol.gd`, `docs/network-protocol.md` и обеих сторон (клиент/сервер).
5. **Зоны ответственности** (см. §3). Не редактировать чужие файлы без согласования с главным агентом. Общие файлы (`project.godot`, `network_protocol.gd`, `docs/*`, `export_presets.cfg`) меняет только главный агент (или по его явному поручению).
6. **Никаких `class_name`** в GDScript: глобальные классы не регистрируются в headless-тестах без кэша импорта. Подключение — `const X = preload("res://...")`.
7. **GDScript 4.8**, статическая типизация где возможно, без C#. Не использовать `await` там, где нужен детерминизм. Никаких `OS.delay_*`/`sleep` в игровом коде (в тестах — допустимо в минимальном объёме).
8. **Без внешних зависимостей.** Только встроенные средства Godot и стандартная библиотека Python для тестовых скриптов.
9. **Безопасность и секреты.** Пароль сервера — только из env/файла (не в коде/Git/логах). Не логировать руки, колоду, пароли, токены. Не выполнять `rm -rf`, `git reset --hard`, force push, массовое удаление. Не трогать реальный VPS/firewall.
10. **Godot не установлен глобально**: используйте локальный портативный бинарник (см. `docs/development-guide.md`, раздел «Инструменты»). Не запускайте глобальные установки.
11. **Язык**: документация и пользовательские тексты — русский; идентификаторы кода — английские; комментарии — кратко, по делу (английский или русский).

## 3. Зоны ответственности агентов

| Агент | Зона (файлы) | Не трогает |
|---|---|---|
| **Agent 0 — Architect / Integrator** (главный) | `project.godot`, `export_presets.cfg`, `scenes/app/**`, `scripts/app/**`, `scripts/settings/**`, `scripts/network/network_protocol.gd`, `scripts/network/network_manager.gd`, `scripts/network/enet_transport.gd`, `scripts/shared/**`, `docs/**`, `AGENTS.md`, `README.md`, `deployment/**`, `tools/**`, `export/**` | — (интегрирует всех) |
| **Agent 1 — Game Core Developer** | `scripts/game/**`, `resources/cards/**`, `resources/characters/**`, `tests/unit/**` | сеть, UI, сервер |
| **Agent 2 — Server / Networking Developer** | `scripts/server/**`, `scripts/network/connection_manager.gd`, `scripts/client/**`, `scenes/server/**`, `tests/network/**` | `scripts/game/**`, `scripts/ui/**`, `scenes/client/**`, `assets/**` |
| **Agent 3 — Godot UI Developer** | `scenes/client/**`, `scripts/ui/**`, `assets/**`, `resources/themes/**`, `resources/fonts/**`, `tools/ui_preview*` | сеть, сервер, `scripts/game/**`, `scripts/client/**` |
| **Agent 4 — QA / Architecture Reviewer** | `tests/integration/**`, `docs/audit-*.md` (новые файлы), отчёты | не переписывает чужие модули без согласования; исправления — через главного агента |

Правила параллельной работы:
- Агенты работают только в своих зонах; пересечения решаются через главного агента.
- Контракты (сигналы/методы `Client`, формат view, типы сообщений) фиксируются в `docs/architecture.md` и `docs/network-protocol.md`. Если контракт нужно изменить — сначала сообщите главному агенту, затем обновите docs и обе стороны.
- Каждый агент обязан запускать релевантные тесты (`tools/run_unit_tests.ps1`, `tools/run_network_tests.ps1`, `tools/run_all_tests.ps1`) и сообщать результат.

## 4. Структура репозитория (кратко)

```
project.godot                export_presets.cfg
scenes/app/boot.tscn         — main scene (выбор режима клиент/сервер)
scenes/client/**             — UI-сцены клиента
scenes/server/server_main.tscn
scripts/app/app_manager.gd   — Boot
scripts/network/**           — протокол, Net (autoload), транспорт, connection manager
scripts/server/**            — ServerSession, SessionController, PlayerRegistry, LobbyController, GameServerController, PlayerViewBuilder, bootstrap
scripts/client/**            — ClientController, ClientGameReplica
scripts/game/**              — GameCore (правила)
scripts/shared/**            — enum'ы, события, общие модели (view-хелперы)
scripts/ui/**                — UIManager и экраны/компоненты
scripts/settings/**          — Settings (autoload)
resources/**                 — каталог карт/персонажей, темы, шрифты
assets/**                    — оригинальная графика/звук
tests/unit|network|integration
deployment/**                — systemd unit, скрипты сборки/запуска/обновления
deployment/docker/**         — опциональный Docker/Compose-образ серверного экспорта
tools/**                     — локальные dev-скрипты (запуск тестов, предпросмотр UI)
docs/**                      — документация
```

## 5. Определение готовности изменения

- Код запускается в headless-режиме без ошибок парсинга (`godot --headless --path . --import` → без ошибок).
- Новые правила покрыты unit-тестами; сетевые изменения — сетевыми тестами; UI проверен в `--ui-mock` режиме и (при возможности) скриншотом.
- Документация обновлена (правила/протокол/архитектура), если изменение их затрагивает.
- Нет секретов, отладочных `print` в горячем коде UI, закомментированных блоков.
- **Всегда пересобирать клиентский exe** после изменений в клиентском коде/ресурсах (даже если менялись только скрипты или UI): `export/client/SamuraiSwordOnline.exe` + `export/client/SamuraiSwordOnline-windows-x64.zip`. При изменении серверной части — также `export/server` (`build_server.ps1`).
- **Всегда поднимать версию игры при изменениях**: `project.godot` → `application/config/version` (UI читает её оттуда) и `export_presets.cfg` → `application/file_version` / `application/product_version`. Новые возможности/заметные изменения — минорная (0.3.0 → 0.4.0), исправления — патч (0.3.0 → 0.3.1).
- **Публиковать GitHub Release после изменения версии**: внутриигровое автообновление сверяет `application/config/version` с `releases/latest` и скачивает ассет `SamuraiSwordOnline.exe`. После пересборки exe + zip и пуша выполните `python tools/publish_release.py --notes "..."` (создаёт/обновляет релиз `v<version>` с exe и zip). Без релиза новая версия не будет предложена игрокам.

## 6. Быстрые команды

См. `docs/development-guide.md`. Кратко (PowerShell, из корня репозитория):

```powershell
$godot = "D:\tools\godot-4.8-stable\Godot_v4.8-stable_win64_console.exe"
& $godot --headless --path . --import
& $godot --headless --path . --script res://tests/unit/run_unit_tests.gd
python tools/run_network_tests.py
python tools/publish_release.py --notes "Что нового"
```
