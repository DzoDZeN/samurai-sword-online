# Руководство разработчика Samurai Sword Online

Документ описывает локальную разработку: инструменты, запуск клиента и сервера,
UI-предпросмотр, тесты, экспорт и отладку. Правила игры —
[`game-rules.md`](game-rules.md), архитектура — [`architecture.md`](architecture.md),
протокол — [`network-protocol.md`](network-protocol.md), деплой —
[`deployment.md`](deployment.md).

## 1. Требования и инструменты

- Windows x64 (основная среда разработки), PowerShell 5.1+.
- Python 3.10+ (проверено на 3.13). Только стандартная библиотека — сторонние
  пакеты не нужны.
- Локальный портативный **Godot 4.8 Stable** (x86_64, console-бинарник),
  например `D:\tools\godot-4.8-stable\Godot_v4.8-stable_win64_console.exe`.
  Глобальная установка не требуется.
- Export templates 4.8 (Windows + Linux) в `%APPDATA%\Godot\export_templates\4.8.stable`.
- Git Bash (необязательно) — для проверки bash-скриптов `bash -n`.

Все Python-обёртки в `tools/` сами подставляют `GODOT_BIN`, если переменная не
задана и файл `D:\tools\godot-4.8-stable\Godot_v4.8-stable_win64_console.exe`
существует. Чтобы использовать другой бинарник:

```powershell
$env:GODOT_BIN = "C:\path\to\Godot_v4.8-stable_win64_console.exe"
```

или в PowerShell-скриптах параметром `-Godot`. Путь репозитория может содержать
пробелы — всегда заключайте путь в кавычки:

```powershell
$godot = "D:\tools\godot-4.8-stable\Godot_v4.8-stable_win64_console.exe"
& $godot --headless --path . --import
```

## 2. Подготовка репозитория

```powershell
# Обновить кэш импорта (.godot/) — первый шаг после клонирования/обновления
& $godot --headless --path . --import
```

В проекте **нет `class_name`**: все скрипты подключаются через
`const X = preload("res://...")`, глобальных классов нет. Не добавляйте
`class_name` — headless-тесты и экспорт без кэша импорта сломаются.

## 3. Запуск сервера (разработка)

Сервер запускается из того же `project.godot` в headless-режиме:

```powershell
# порт 24500 по умолчанию, вход без пароля
& $godot --headless --path . -- --server

# порт, пароль и тайм-аут переподключения
& $godot --headless --path . -- --server --port=24600 --grace=30 --verbose
```

Без `--server` (но с `--headless`) запустится клиентский режим — он не нужен для
сервера; всегда передавайте `--server` (или собранный серверный PCK, где режим
включён feature-тегом `dedicated_server`).

Конфигурация — переменные окружения и/или аргументы после `--` (аргументы
перекрывают env; полная таблица — `docs/architecture.md` §2):

| env | аргумент | по умолчанию | смысл |
|---|---|---|---|
| `SS_PORT` | `--port=N` | `24500` | UDP-порт |
| `SS_INVITE_PASSWORD` | — | пусто | пригласительный пароль |
| `SS_INVITE_PASSWORD_FILE` | `--password-file=PATH` | — | файл с паролем (первая строка) |
| `SS_ADMIN_PASSWORD` | — | пусто | пароль входа администратора (пусто = админ-вход отключён) |
| `SS_ADMIN_PASSWORD_FILE` | `--admin-password-file=PATH` | — | файл с паролем администратора (первая строка; приоритет над `SS_ADMIN_PASSWORD`) |
| `SS_GRACE_SECONDS` | `--grace=N` | `120` | тайм-аут переподключения, с |
| `SS_SEED` | `--seed=N` | случайный | зерно RNG |
| `SS_VERBOSE` | `--verbose` | выкл. | подробные логи |
| `SS_JOIN_RATE_MAX` | `--join-rate-max=N` | `5` | лимит `JOIN_REQUEST` с одного IP |
| `SS_JOIN_RATE_WINDOW` | `--join-rate-window=SEC` | `60` | окно рейт-лимита, с |
| `SS_JOIN_TIMEOUT` | `--join-timeout=SEC` | `10` | ожидание `JOIN_REQUEST` после подключения, с |

Пример с паролем через переменную окружения (PowerShell):

```powershell
$env:SS_INVITE_PASSWORD = "test-pass"
& $godot --headless --path . -- --server --port=24600
```

Сервер пишет в stdout:

```
[server] Samurai Sword Online — сервер запущен
[server] Конфигурация: port=24600, invite_password=set, admin_password=not_set, grace_seconds=120.0, seed=random, ...
```

Пароли в лог не выводятся (только `set`/`not_set`). Остановка — `Ctrl+C` или
закрытие процесса; при получении сигнала завершения сервер закрывает сокет.

Для локальной проверки админ-функционала задайте `$env:SS_ADMIN_PASSWORD = "..."`
перед запуском сервера: в клиенте внизу экрана подключения появится кнопка
«Войти как админ» (пароль администратора заменяет пригласительный), админ
становится владельцем лобби, может исключать игроков (в т. ч. в партии) и
запускать тестовую партию с 1–7 игроками без готовности.

## 4. Запуск клиента

Из редактора Godot 4.8: открыть `project.godot`, F5 (main scene —
`res://scenes/app/boot.tscn`). Или из консоли:

```powershell
& $godot --path .
```

Порядок в UI:

1. **Main Menu** → «Играть» → экран **Connection**.
2. Указать адрес (`127.0.0.1` для локальной игры), UDP-порт (`24500`), имя
   (правила валидации — `docs/network-protocol.md` §4.1), пароль (если задан на
   сервере) → «Подключиться».
3. **Lobby**: все игроки нажимают «Готов», владелец (первый вошедший) запускает
   партию при 3–7 игроках. Для локальной проверки запустите 3 клиента (можно с
   разными `--user-data-dir` или на разных машинах/профилях Windows) и одного
   сервера.
4. **Game Table** → **Game Result** → реванш (только владелец) возвращает всех в
   лобби.

Настройки клиента (имя, последний адрес/порт, полноэкранный режим, VSync,
громкость) хранятся в `user://settings.cfg` (`%APPDATA%\Godot\app_userdata\Samurai Sword Online\settings.cfg`).
Resume-токены на диск не пишутся.

### Два клиента на одной машине

Второй экземпляр Godot по умолчанию использует тот же `user://`; для раздельных
настроек можно задать каталог данных:

```powershell
& $godot --path . --user-data-dir="C:\temp\ss-client-2"
```

(В экспортированном клиенте аналог — ключ `--user-data-dir` или отдельная
учётная запись Windows; для тестов используются headless-боты, см. §6.)

## 5. UI-предпросмотр без сервера (mock-режим)

`UIManager` поддерживает mock-клиент (`scripts/ui/mock/mock_client.gd`): экраны
наполняются демонстрационными данными без сети. Удобная обёртка:

```powershell
python tools/ui_preview.py --screen menu
python tools/ui_preview.py --screen connection --state error
python tools/ui_preview.py --screen lobby --state all_ready
python tools/ui_preview.py --screen lobby --state admin
python tools/ui_preview.py --screen table --state admin
python tools/ui_preview.py --screen table --state discard
python tools/ui_preview.py --screen pending --pending battle_cry
python tools/ui_preview.py --screen result --state swordmaster
python tools/ui_preview.py --screen table --headless       # дымовой прогон без окна
python tools/ui_preview.py --screen result --shot "$env:TEMP\result.png"
```

PowerShell-обёртка: `.\tools\ui_preview.ps1 --screen pending --pending parry`.

| Параметр | Значения |
|---|---|
| `--screen` | `menu`, `connection`, `lobby`, `table`, `pending`, `result` |
| `--pending` (для `pending`, по умолчанию `parry`) | `parry`, `battle_cry`, `jujutsu`, `bushido`, `ieyasu_draw` |
| `--state` | `all_ready` (лобби), `finished` (лобби/стол), `error` (connection/lobby/table), `discard` / `waiting` / `nobunaga` (стол), `swordmaster` (результат), `rules` / `settings` (меню — сразу открыть диалог), `pending_<тип>` (сокращение для стола), `admin` / `admin_<state>` (лобби/стол — админ-превью: кнопки исключения, подсказки тестового старта) |
| `--select` | uid/идентификатор выбранной карты (подсветка) |
| `--shot PATH` | сохранить PNG и выйти (нужно окно, не `--headless`) |
| `--headless` / `--exit` | без окна / выйти после прогрева кадров |

Прямые флаги Godot (их использует `run_all_tests.py`): `--ui-mock[=<screen>]`,
`--ui-mock-pending=`, `--ui-mock-state=`, `--ui-mock-select=`,
`--ui-mock-shot=<path>`, `--ui-mock-exit`. В `--headless` режим выходит сам
через несколько кадров; ошибки/утечки (`ObjectDB instances leaked`,
`SCRIPT ERROR`) недопустимы. Например, окно с открытыми правилами или
справочником персонажей и множителей:
`godot --path . --ui-mock=menu --ui-mock-state=rules --ui-mock-shot=rules.png`,
`godot --path . --ui-mock=menu --ui-mock-state=reference --ui-mock-shot=reference.png`.
Состояния меню: `rules`, `reference` (или `characters`), `settings`.

### 5.1. Графика и звук UI

Ассеты создаются детерминированными генераторами на Python (только стандартная
библиотека), без внешних зависимостей и сторонних ресурсов:

```powershell
python tools/generate_ui_art.py        # assets/ui/cards/*.svg (19), characters/*.svg (12), winline_mark.svg
python tools/generate_sound_effects.py # assets/audio/sfx/*.wav (14 эффектов)
```

- `assets/ui/cards/<def_id>.svg` — оригинальный арт карт (240×138), используется
  в `CardView`, сбросе и подсказках.
- `assets/ui/characters/<char_id>.svg` — медальоны персонажей (200×200) для мест
  игроков и экрана результата.
- `assets/ui/winline_mark.svg` — логотип WINLINE (240×72): тёмно-синяя/чёрная
  капсула с оранжевой обводкой, оранжевым кругом справа и белой жирной
  курсивной надписью; в матче выводится в правом верхнем углу поля.
- `assets/audio/sfx/*.wav` — 22.05 кГц, 16-bit mono: клики/наведение UI,
  карты, удар/парирование, ранение, лечение, честь, смена хода, гонг старта,
  победа/поражение, ошибка. Генерируются процедурно и нормализуются по RMS
  (`BASE_VOLUME_DB` в `tools/generate_sound_effects.py`), проигрываются
  `scripts/ui/sfx_manager.gd` (пул `AudioStreamPlayer` в `UIManager`).
  В `Settings` хранятся `sfx_enabled` и `sfx_volume`; общая громкость следует
  шине Master. Диалог «Настройки» открывается из меню и кнопкой «Звук» на
  столе. В `--headless` звук не воспроизводится.

После перегенерации ассетов выполните `godot --headless --path . --import`.

## 6. Тесты

Всё запускается из корня репозитория.

### 6.1. Единый раннер

```powershell
python tools/run_all_tests.py                 # unit + network + integration + ui
python tools/run_all_tests.py --only=unit,ui  # выборочно
python tools/run_all_tests.py --skip=network,integration
python tools/run_all_tests.py --list
.\tools\run_all_tests.ps1 --only=ui           # та же обёртка в PowerShell
```

Шаги идут в порядке `unit → network → integration → ui`. Шаг считается
успешным только при коде выхода 0, наличии сводки шага и отсутствии ошибок
выполнения/утечек. Итог — строка `ALL TESTS: N/M steps passed, 0 failed`.

| Шаг | Что делает | Ориентир по времени | Сводка |
|---|---|---|---|
| `unit` | `godot --headless --path . --script res://tests/unit/run_unit_tests.gd` (12 наборов) | ~1 с | `UNIT TESTS: 12 suites, 51704 checks, 0 failures, ...` |
| `network` | `tests/network/run_network_tests.py`: реальный headless-сервер + headless-боты, 17 сценариев | ~1–2 мин | `NETWORK TESTS: 17/17 passed, ...` |
| `integration` | `tests/integration/run_integration_tests.py`: 1 сервер + ≥2 отдельных клиентских процесса, 4 сценария | ~11 с | `INTEGRATION TESTS: 4/4 passed, ...` |
| `ui` | 19 headless-прогонов mock-экранов (см. §5) | ~18 с | `UI MOCK SMOKE: 19/19 screens passed` |

Требуется около 100–150 секунд на полный прогон. Если `GODOT_BIN` не задан,
раннеры берут локальный порт `D:\tools\godot-4.8-stable\...`.

### 6.2. По отдельности

```powershell
# Unit (PowerShell-скрипт или напрямую)
.\tools\run_unit_tests.ps1
& $godot --headless --path . --script res://tests/unit/run_unit_tests.gd

# Network E2E (17 сценариев; фильтр по подстроке имени, список)
python tools/run_network_tests.py --list
python tools/run_network_tests.py --only=resume
python tools/run_network_tests.py --only=admin

# Integration (4 сценария)
python tools/run_integration_tests.py --list
python tools/run_integration_tests.py --only=rematch

# UI smoke
python tools/run_all_tests.py --only=ui
```

Сценарии network: `join_name_validation`, `join_password`, `lobby_rules`,
`room_full_and_game_in_progress`, `join_rate_limit`,
`join_timeout_and_unjoined_violations`, `malformed_and_oversized_envelopes`,
`game_protocol_rejections`, `leave_in_game_aborts`, `full_match_and_rematch`,
`disconnect_and_resume`, `resume_timeout`, `server_loss`, `full_match_3p`,
`kick_all_lobby`, `admin_login_and_owner`, `admin_kick_and_test_start`.

Сценарии integration: `lobby_start_views`, `turn_actions_sync`,
`disconnect_resume_full_match`, `full_match_rematch_second_match`.

### 6.3. Как устроены E2E-тесты

- `tests/network/e2e_harness.py`: `Scenario` поднимает один headless-сервер
  (`--server`, свободный UDP-порт, чистые env), `bot_client.tscn` +
  `tests/network/bot_client.gd` — headless-клиент, управляющий реальным
  `ClientController` по сценарию (ожидание событий/маркеров). Для
  злонамеренных проверок боты шлют сырые RPC-конверты через `Net`.
- Сервер и боты запускаются как отдельные процессы Godot; обмен — реальный
  ENet/UDP по `127.0.0.1`.
- В `integration` каждый игрок — отдельный процесс-клиент. Seeds
  фиксированы: `SEED_PARRY = 1`, `SEED_FULL = 5` (см. комментарии в
  `run_integration_tests.py`). Проверяются приватность (сканер ищет чужие руки,
  колоду, скрытые роли и токены в каждом view), совпадение публичных частей
  view, непрерывность `sequence_id`, финальные ревизии, раскрытие ролей после
  финиша и отсутствие утечек.
- Тесты автономны: занимают свободные порты, убирают процессы за собой;
  параллельный запуск нескольких раннеров не рекомендуется (нагрузка на CPU).

### 6.4. Что проверяют unit-тесты

`tests/unit/test_*.gd` (11 файлов): `test_setup`, `test_turn_flow`,
`test_weapons`, `test_properties_bushido`, `test_characters`, `test_actions`,
`test_victory`, `test_card_catalog`, `test_engine_robustness`,
`test_random_playouts`, `test_updater`. Покрыты: раздача/роли/персонажи, ход и фазы,
парирование и модификаторы урона, все карты и персонажи, победы (Honor,
Swordmaster, конец колоды), 3 игрока, тестовые партии на 1–2 игрока
(наборы ролей, честь, Swordmaster-дуэль), защита от некорректных действий,
случайные разыгровки и стресс-тесты, а также автообновление (сравнение версий,
разбор релиза GitHub, проверка скачанного exe, команда установки).
50 000+ проверок за ~0.7 с.

При изменении правил сначала обновите `docs/game-rules.md` (с пометкой `[И]`,
если правило не из официальных), затем `scripts/game/**` и unit-тест.

## 7. Экспорт

Пресеты — в `export_presets.cfg` (пути результатов в `export/`, каталог в
`.gitignore`):

| Пресет | Платформа | Результат | Исключено из PCK |
|---|---|---|---|
| `Windows Client` | Windows Desktop (x86_64) | `export/client/SamuraiSwordOnline.exe` (PCK встроен — один самодостаточный файл) + `.console.exe` (вспомогательная консольная обёртка) | сервер, тесты, доки, деплой, tools |
| `Linux Dedicated Server` | Linux (x86_64, `dedicated_server=true`) | `export/server/SamuraiSwordServer.x86_64` + `.pck` | клиент, UI, assets, resources, тесты, доки, деплой, tools |

```powershell
New-Item -ItemType Directory -Force -Path export\client, export\server | Out-Null
& $godot --headless --path . --export-release "Windows Client" "export/client/SamuraiSwordOnline.exe"
& $godot --headless --path . --export-release "Linux Dedicated Server" "export/server/SamuraiSwordServer.x86_64"
# Клиентский exe пересобирать после любых изменений кода/ресурсов клиента и обновлять zip рядом с ним.
# Версию поднимать в project.godot (application/config/version) и export_presets.cfg (file_version/product_version);
# меню показывает версию из ProjectSettings автоматически.
```

или `.\deployment\scripts\build_server.ps1` (только сервер). Клиентский пресет
использует `embed_pck=true`: PCK встроен в `SamuraiSwordOnline.exe`, и для
передачи друзьям достаточно одного этого файла (`.console.exe` нужен только
для чтения консольного вывода при отладке). Серверный пресет использует
`embed_pck=false` — PCK лежит рядом с бинарником.

После пересборки клиента упакуйте zip рядом с exe:

```powershell
Compress-Archive -Path export\client\SamuraiSwordOnline.exe -DestinationPath export\client\SamuraiSwordOnline-windows-x64.zip -Force
```

### 7.1. Автообновление и публикация релиза

Экспортированный Windows-клиент при запуске (через ~1.2 с после показа меню)
и по кнопке «Проверить обновления» запрашивает
`https://api.github.com/repos/DzoDZeN/samurai-sword-online/releases/latest`,
сравнивает `tag_name` с `application/config/version` и при наличии более новой
версии предлагает обновиться. После согласия скачивает ассет
`SamuraiSwordOnline.exe` в `user://updates/`, проверяет размер и заголовок `MZ`,
запускает скрытый PowerShell-хелпер, который после выхода игры заменяет exe и
перезапускает его. В редакторе, headless- и серверной сборках апдейтер отключён.

Чтобы новая версия стала доступна игрокам, опубликуйте GitHub Release с тегом
`v<version>` и ассетами `SamuraiSwordOnline.exe` (обязательно) и
`SamuraiSwordOnline-windows-x64.zip` (желательно):

```powershell
python tools/publish_release.py --notes "Что нового в версии"
# токен: env GITHUB_TOKEN / GH_TOKEN или git credential fill (github.com)
# --dry-run — только показать план; --repo owner/name — другой репозиторий
```

Скрипт использует только stdlib Python, создаёт релиз или обновляет описание
существующего, перезаливает ассеты с теми же именами и не печатает токен.

Проверка:

```powershell
# Клиент: mock-режим без окна, код выхода 0
& ".\export\client\SamuraiSwordOnline.console.exe" --headless --ui-mock=menu --ui-mock-exit

# Серверный PCK под Windows-Godot (нативный Linux-бинарник требует Linux)
& $godot --headless --main-pack export/server/SamuraiSwordServer.pck -- --port=24501
# ожидаются строки [server] ... в stdout; процесс остаётся жив
```

Linux-бинарник без Linux/WSL можно проверить в Docker (Docker Desktop / Docker
Engine; нужен только предсобранный `export/server/`, Godot внутри образа не
требуется):

```powershell
docker build -f deployment/docker/Dockerfile -t samurai-sword-server:latest .
docker run --rm --read-only --tmpfs /tmp:rw,noexec,nosuid,size=32m --cap-drop ALL `
  -p 24501:24500/udp -e SS_PORT=24500 samurai-sword-server:latest
# в другом терминале:
docker logs -f <container>     # ожидаются [server] ... без задержки (stdbuf)
```

Полный матч через контейнер проверяется теми же headless-ботами
(`tests/network/bot_client.tscn`), направленными на `127.0.0.1:<хост-порт>`;
подробности Docker-развёртывания — `docs/deployment.md` §12.

Проверить состав PCK можно по логу экспорта (`Сохранение файла: res://...`):
клиентский PCK содержит `scripts/client`, `scripts/ui`, `scenes/client`,
`assets/`, но не `scripts/server`, `scenes/server`, `tests/`, `docs/`;
серверный — `scripts/server`, `scenes/server`, `scripts/game`, `scripts/shared`,
`scripts/network`, `scripts/settings`, `scripts/app`, но не клиент/UI/ассеты.

## 8. Отладка и типичные проблемы

| Проблема | Причина / решение |
|---|---|
| Кириллица в консоли «кракозябрами» | GODOT/Windows кодировка. Для Python задайте `$env:PYTHONIOENCODING="utf-8"` (обёртки делают это сами). При перенаправлении PowerShell `*>` файл получается в UTF-16LE — читайте `Get-Content -Encoding UTF8` или используйте Python-раннеры |
| `*>` и разбор вывода | Раннеры `tools/*.py` читают stdout как UTF-8; не смешивайте с PowerShell-перенаправлением в одном файле |
| `Parse Error` после изменений | Запустите `& $godot --headless --path . --import`; проверьте, что нет `class_name` и синтаксис GDScript 4.8 |
| `ERROR: ... ObjectDB instances leaked` в headless | Утечка Node/Ref при выходе; тесты `ui` считают это ошибкой. Обычно забытый `queue_free()`/`free()` или циклическая ссылка |
| Сервер не стартует | `SS_PORT` занят (`address already in use`), неверный env/аргумент (в логе `Ошибка конфигурации`), порт < 1 или > 65535 |
| Клиент не подключается | Сервер не запущен/другой порт/адрес, firewall для UDP, неверный пароль (`INVALID_PASSWORD`), идёт партия (`GAME_IN_PROGRESS`), 7 игроков (`ROOM_FULL`) |
| Долгий запуск network/integration | Каждый сценарий поднимает несколько процессов Godot; на слабой машине увеличьте таймаут или запускайте `--only=<сценарий>` |
| Тест упал с таймаутом | Проверьте, не занят ли порт/не остались ли процессы Godot (`Get-Process Godot*`), повторите сценарий отдельно; смотрите последние строки вывода |
| Пути с пробелами | Всегда `"путь"` при вызове `godot`/`scipy` из PowerShell; в Python — `subprocess.run([...])` списком |
| WSL/Linux недоступен | Нативный серверный бинарник Linux запускается в Docker (см. §7); PCK можно проверить через `--main-pack` под Windows-Godot, скрипты — `bash -n` |

Отладочные логи сервера удобно смотреть с `SS_VERBOSE=1`/`--verbose`; не
добавляйте в горячий код UI `print` и не логируйте пароли, руки, колоду и
resume-токены ни на клиенте, ни на сервере.

## 9. Правила работы с кодом (кратко)

- Зоны ответственности и порядок изменений — в `AGENTS.md` §2–3. Общие файлы
  (`project.godot`, `network_protocol.gd`, `docs/*`, `export_presets.cfg`)
  меняет только главный агент/интегратор.
- Сервер — единственный источник истины; клиент не шлёт состояние и не
  применяет правила; скрытие данных — только на сервере (`PlayerViewBuilder`).
- Любое изменение протокола — одновременно `scripts/network/network_protocol.gd`,
  `docs/network-protocol.md` и обе стороны (клиент/сервер) + тесты.
- Данные карт/персонажей/тиражей — только в `scripts/game/core/card_catalog.gd`.
- Никаких внешних зависимостей, БД, Node.js, Redis, REST; никаких
  `class_name`; без `OS.delay_*`/`sleep` в игровом коде. Docker — не
  зависимость кода, а опциональная упаковка готового серверного экспорта
  (`deployment/docker/**`).
- Секреты — только из env/файла; не коммитить `server.env`, пароли, токены.
- Готовность изменения: `--import` без ошибок, unit-тесты (для правил),
  network/integration (для сети), `--only=ui` (для UI), актуальная документация.
