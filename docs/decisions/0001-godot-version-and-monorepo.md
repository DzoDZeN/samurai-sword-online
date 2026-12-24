# ADR 0001 — Godot 4.8, GDScript и единый монорепозиторий

- Статус: принято
- Дата: 2026-12-24
- Контекст: онлайн-версия настольной игры Samurai Sword для одной компании друзей (3–7 игроков).

## Контекст

Нужны две роли одного проекта: desktop-клиент под Windows x64 и отдельный
headless-сервер под Linux VPS (1 vCPU, 1 ГБ RAM). Команда — несколько агентов,
работающих параллельно; внешние зависимости и тяжёлая инфраструктура (БД, Docker,
Node.js, Redis, REST) запрещены.

## Решение

1. **Движок — Godot 4.8 Stable**, язык — **GDScript 4.8** (без C#).
2. **Один монорепозиторий**, одна main scene `res://scenes/app/boot.tscn`
   (`scripts/app/app_manager.gd`). Режим выбирается в `_ready()`:
   - feature-тег `dedicated_server` (экспортированная серверная сборка) или
     аргумент `--server` → загружается `scenes/server/server_main.tscn`;
   - иначе → создаются узлы `Client` (`scripts/client/client_controller.gd`) и
     `UI` (`scripts/ui/ui_manager.gd`).
3. **Два экспорт-пресета** в `export_presets.cfg`:
   - `Windows Client` — Windows Desktop, `export/client/SamuraiSwordOnline.exe`;
   - `Linux Dedicated Server` — Linux x86_64, `custom_features="dedicated_server"`,
     `export/server/SamuraiSwordServer.x86_64`.
   Серверная сборка исключает `scenes/client/*`, `scripts/client/*`,
   `scripts/ui/*`, `assets/*`, `resources/*`, `tests/*`, `docs/*`,
   `deployment/*`, `tools/*`; клиентская — `scenes/server/*`,
   `scripts/server/*` и тесты/документацию.
4. **Никаких `class_name`** в GDScript: подключение только через
   `const X = preload("res://...")`. Причина — headless-запуск и unit-тесты без
   кэша глобальных классов (`.godot/`).
5. **Без внешних зависимостей.** Только встроенные средства Godot; тестовые
   раннеры и оркестрация E2E-тестов — стандартная библиотека Python 3.
6. **Локальный портативный Godot** (`D:\tools\godot-4.8-stable\...`), без
   глобальной установки. Путь может быть переопределён через `GODOT_BIN`.

## Последствия

- Клиентские и серверные модули физически разделены по каталогам и зонам
  ответственности агентов (см. `AGENTS.md` §3), общие контракты — в `docs/`.
- Сервер использует только `Net`, `Settings` (autoload'ы), `scripts/shared/**`
  и `scripts/server/**`; UI-код в серверную сборку не попадает и не может
  случайно выполниться на VPS.
- Проверка правил идёт headless-скриптами (`tests/unit/*`), сетевых сценариев —
  реальными headless-процессами сервера и ботов.
