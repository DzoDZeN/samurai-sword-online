# Архитектура Samurai Sword Online

## 1. Обзор

Один репозиторий Godot 4.8 (GDScript), две роли одного проекта:

```
┌──────────────────────────── Клиент (Windows, Godot) ───────────────────────────┐
│ scenes/client/*  (UI: MainMenu → Connection → Lobby → GameTable → GameResult)  │
│        │ читает view / вызывает команды                                        │
│ scripts/ui/ui_manager.gd, scripts/ui/**                                        │
│        │                                                                       │
│ scripts/client/client_controller.gd  ← сигналы/команды → UI                    │
│        │  └─ scripts/client/client_game_replica.gd (последний PlayerGameView)  │
│ scripts/network/connection_manager.gd                                          │
│        │                                                                       │
│ Net (autoload, scripts/network/network_manager.gd) ── ENet/UDP (reliable RPC)  │
└───────────────────────────────────────┬────────────────────────────────────────┘
                                        │  UDP (один порт, по умолчанию 24500)
┌───────────────────────────────────────┴────────────────────────────────────────┐
│ Dedicated Server (Linux headless, Godot)                                       │
│ scenes/server/server_main.tscn → scripts/server/server_bootstrap.gd            │
│   ServerSession (ENet, приём подключений, лимиты, маршрутизация)               │
│     └─ SessionController (ОДНА комната: LOBBY → IN_GAME → FINISHED → LOBBY)    │
│          ├─ PlayerRegistry (peer_id ↔ player_id, имя, ready, owner, токен)     │
│          ├─ LobbyController (ready/owner/условия старта, LobbyView)            │
│          └─ GameServerController (матч)                                        │
│               ├─ PlayerViewBuilder (публичный / персональный view)             │
│               └─ GameCore: GameEngine.apply_action(state, player_id, action, rng)│
│                    (scripts/game/** — чистые правила, без сети и UI)            │
└────────────────────────────────────────────────────────────────────────────────┘
```

- **GameCore** (`scripts/game/**`) не зависит от сети и UI. Используется сервером для исполнения правил; клиент использует из GameCore только `card_catalog.gd` (тексты/названия карт) и перечисления.
- **Net** (autoload `res://scripts/network/network_manager.gd`) — тонкая обёртка транспорта: `ENetMultiplayerPeer` + `SceneMultiplayer`, два RPC-метода (`_c2s`, `_s2c`), конверты протокола, счётчики `event_id`/`sequence_id`/`request_id`.
- **Boot** (`scenes/app/boot.tscn`, `scripts/app/app_manager.gd`) — единственная main scene. В `_ready()` выбирает режим:
  - сервер: аргумент `--server` (в `OS.get_cmdline_args()` / `OS.get_cmdline_user_args()`) **или** feature-тег `dedicated_server` (экспортированная серверная сборка) → загружает `scenes/server/server_main.tscn`;
  - иначе: клиент → создаёт дочерние узлы `Client` (`scripts/client/client_controller.gd`), `Updater` (`scripts/app/update_manager.gd`) и `UI` (`scripts/ui/ui_manager.gd`).
- Autoload-синглтоны: `Settings` (локальные настройки клиента, `user://settings.cfg`) и `Net`. Оба безопасны для серверного экспорта (UI-скрипты в серверную сборку не входят).

## 2. Режимы запуска

| Режим | Команда (разработка) | Main scene | Примечание |
|---|---|---|---|
| Клиент | `godot --path .` | `res://scenes/app/boot.tscn` | создаёт `Client` + `Updater` + `UI` |
| Сервер (разработка) | `godot --headless --path . -- --server --port=24500` | `res://scenes/app/boot.tscn` | `Boot` загружает `server_main.tscn` |
| Сервер (экспорт) | `./samurai-sword-server.x86_64` | `res://scenes/app/boot.tscn` | feature `dedicated_server` → серверный режим |
| Клиент (экспорт) | `SamuraiSwordOnline.exe` | `res://scenes/app/boot.tscn` | feature `dedicated_server` отсутствует |

Конфигурация сервера — только переменные окружения и/или аргументы командной строки (после `--`):

| Источник | Переменная/аргумент | По умолчанию | Смысл |
|---|---|---|---|
| env | `SS_PORT` / `--port=` | `24500` | UDP-порт |
| env | `SS_INVITE_PASSWORD` | — | пригласительный пароль (если пуст — вход без пароля) |
| env / файл | `SS_INVITE_PASSWORD_FILE` / `--password-file=` | — | файл с паролем (одна строка) |
| env | `SS_ADMIN_PASSWORD` | — | пароль входа администратора (если пуст — админ-вход отключён: `ADMIN_DISABLED`) |
| env / файл | `SS_ADMIN_PASSWORD_FILE` / `--admin-password-file=` | — | файл с паролем администратора (одна строка; приоритет над `SS_ADMIN_PASSWORD`) |
| env | `SS_GRACE_SECONDS` / `--grace=` | `120` | тайм-аут переподключения в игре, с |
| env | `SS_SEED` / `--seed=` | случайный | зерно RNG партии (для воспроизводимости/тестов) |
| env / арг | `SS_VERBOSE=1` / `--verbose` | выкл. | подробные логи |
| env | `SS_JOIN_RATE_MAX` / `--join-rate-max=` | `5` | попыток `JOIN_REQUEST` с одного IP за окно |
| env | `SS_JOIN_RATE_WINDOW` / `--join-rate-window=` | `60` | окно рейт-лимита JOIN, с |
| env | `SS_JOIN_TIMEOUT` / `--join-timeout=` | `10` | таймаут ожидания `JOIN_REQUEST` после подключения peer'а, с |

Пароли никогда не печатаются в лог; логируется только `invite_password=set|not_set`
и `admin_password=set|not_set`. `SS_INVITE_PASSWORD_FILE`/`--password-file=` имеет
приоритет над `SS_INVITE_PASSWORD`, `SS_ADMIN_PASSWORD_FILE`/`--admin-password-file=` —
над `SS_ADMIN_PASSWORD` (файл — первая строка; хвостовой `\r` отбрасывается).
Вход администратора (`JOIN_REQUEST.payload.admin_password`) не требует пригласительного
пароля, даёт флаг `is_admin` и владение лобби; при пустом `SS_ADMIN_PASSWORD` возвращает
`ADMIN_DISABLED`.

## 3. GameCore

Каталог `scripts/game/`. Соглашение: без `class_name`, подключение через `preload("res://...")`, чтобы headless-запуск и тесты не зависели от кэша глобальных классов.

| Файл | Назначение |
|---|---|
| `core/card_catalog.gd` | данные: `CARDS` (id → {name, type, effect, copies, difficulty, damage, text_ru, text_en, …}), `CHARACTERS`, `ROLES`, `ROLE_SETS`, `HONOR_SETUP`, `HAND_SIZES`, `multiplier`, `initial_hand_size`, `starting_honor`, `build_initial_deck(rng)`. Единственное место для добавления/правки карт; `ROLE_SETS[1..2]`/`HONOR_SETUP[1..2]` — тестовые партии админа (`[И]`). |
| `core/card.gd` | экземпляр карты: `uid`, `def`; хелперы `is_weapon()`, `is_property()`, … |
| `core/deck.gd` | колода: `cards` (верх — в конце массива), `draw()`, `shuffle(rng)`, `is_empty()`, `size()`. |
| `core/player_state.gd` | состояние игрока: роль, звёзды, команда, персонаж, `resilience`, `honor`, `hand` (uid), `in_play` (uid), `connected`, `weapons_played`. |
| `core/turn_state.gd` | `active_player_id`, `phase`, `turn_number`. |
| `core/game_state.gd` | полное состояние партии: `players`, `seat_order`, `deck`, `discard`, `cards` (uid → Card), `turn`, `pending`, `status`, `revision`, `result`, `events`, `shogun_id`, `player_count`, `final_defeat`. |
| `actions/action_result.gd` | результат `apply_action`: `{success, code, message, events, revision, finished, result}`. |
| `actions/action_parser.gd` | проверка структуры action-словаря (типы, обязательные поля). |
| `rules/game_rules.gd` | чистые правила-запросы: `is_harmless`, `difficulty`, `max_weapon_plays`, `count_in_play`, `formula`; функции, не меняющие состояние. |
| `effects/card_effects.gd` | обработчики эффектов карт/способностей (вызываются движком после валидации). |
| `victory/victory_system.gd` | `check_honor_end`, `check_swordmaster`, `build_result` — подсчёт очков, победитель, Deadly Strike. |
| `rules/game_engine.gd` | **фасад**: `start_game(players, rng, allow_fewer_players=false) -> GameState`, `apply_action(state, player_id, action, rng) -> Dictionary`. Вся валидация — до мутации состояния. |

### 3.1. Публичный контракт GameEngine

```gdscript
# players: Array[Dictionary] [{ "player_id": int, "name": String }, ...] в порядке мест (seat = индекс)
#          количество: MIN_PLAYERS..MAX_PLAYERS (3..7); при allow_fewer_players=true — 1..7 (тестовая партия админа, docs/game-rules.md §11.1)
static func start_game(players: Array, rng: RandomNumberGenerator, allow_fewer_players: bool = false) -> Dictionary
# -> { "state": GameState, "events": Array, "ok": bool, "code": String }

static func apply_action(state, player_id: int, action: Dictionary, rng: RandomNumberGenerator) -> Dictionary
# -> ActionResult: {
#      "success": bool,
#      "code": String,          # "" | код ошибки (см. network-protocol.md §4.2)
#      "message": String,       # человекочитаемо (рус.)
#      "events": Array,         # события, порождённые этим действием (пусто при ошибке)
#      "revision": int,         # state.revision после действия
#      "finished": bool,        # state.status == "finished"
#      "result": Dictionary     # state.result (или {})
#    }
```

- `start_game` полностью выполняет подготовку (роли, персонажи, честь, стойкость, раздача стартовых рук, перемешивание) и **автоматически начинает ход Сёгуна** (Recover → Bushido (нет) → Draw → выход в фазу Play либо в `pending` Ieyasu, если он Сёгун и сброс непуст). `state.event_log` содержит все события с начала партии; `start_game.events` — события старта.
- `apply_action` при ошибке **не изменяет** `state`. При успехе: `state.revision += 1`, новые события добавляются в `state.event_log` и возвращаются в `events`.
- Все случайные выборы (перемешивание, роли, персонажи, случайные карты Diversion/Geisha, выбор цели случайного эффекта) — только через переданный `rng`.
- Ходы, фазы, автоматические переходы (конец хода → начало следующего хода, авто-добор, автопереход Discard → следующий ход при руке ≤ 7, автопередача хода из Play без легальных действий с событием `turn_auto_passed`) выполняются внутри `apply_action`/`start_game` и возвращают все порождённые события в одном ответе.
- `GameRules.has_play_option(state, player)` / `is_card_playable_in_play(...)` определяют наличие легального действия для автопередачи хода (см. `docs/game-rules.md` §3.3, `[И]`).

### 3.2. Формат action (вход `apply_action`)

| type | поля | Условия |
|---|---|---|
| `play_card` | `card_uid:int`, `target_id?:int`, `mode?:"hand"\|"property"`, `property_uid?:int` | свой ход, фаза `play`, нет `pending` |
| `use_ability` | `ability:"nobunaga_draw"` | свой ход, фаза `play`, персонаж Nobunaga, `resilience >= 2` |
| `end_turn` | — | свой ход, фаза `play` (или `discard` при руке ≤ 7) |
| `discard_card` | `card_uid:int` | свой ход, фаза `discard`, рука > 7 |
| `respond` | `decision:String`, `card_uid?:int` | есть `pending` и `pending.actor_id == player_id` |

Валидация `pending`: пока `pending` не пуст, принимаются только `respond` от `pending.actor_id`; любые другие действия отклоняются (`PENDING_RESPONSE` / `NOT_PENDING_ACTOR`).

### 3.3. `pending` в GameState

```gdscript
pending = {}  # или
{
  "type": "parry" | "battle_cry" | "jujutsu" | "bushido" | "ieyasu_draw",
  "actor_id": int,
  "ctx": { ... }   # приватный контекст (card_uid атаки, очередь отвечающих queue, source_id, draws, ...)
}
```
Одновременно ожидается ответ только одного игрока (ответы Battle Cry/Jujutsu обрабатываются последовательно по очереди).

### 3.4. Структура `GameState` (контракт для сервера и `PlayerViewBuilder`)

Все классы GameCore — `RefCounted` без `class_name`, подключаются через `preload("res://scripts/game/...")`. Поля — обычные `var` (публичные).

```gdscript
# scripts/game/core/game_state.gd
players: Dictionary        # player_id:int -> PlayerState
seat_order: Array          # Array[int] player_id в порядке мест (seat 0,1,2,...)
player_count: int
shogun_id: int
deck: Deck                 # deck.cards: Array[int]; верх колоды — deck.cards.back(); deck.size(), deck.is_empty()
discard: Array             # Array[int] uid; старые -> новые, последний элемент — верх сброса
cards: Dictionary          # uid:int -> Card (card.uid: int, card.def: String, card.is_weapon()/is_property()/is_action(), card.ref() -> {"uid","def"})
turn: TurnState            # active_player_id:int, phase:String, turn_number:int
pending: Dictionary        # {} или {type:String, actor_id:int, ctx:Dictionary}
status: String             # "in_progress" | "finished"
revision: int              # 1 после start_game; +1 за каждое успешное действие
result: Dictionary         # {} или Result (см. network-protocol.md §5.4)
final_defeat: Dictionary   # {} или {"defeated_id": int, "by_id": int} — победа, завершившая партию
event_log: Array           # все события партии с начала (Array[Dictionary])
```

```gdscript
# scripts/game/core/player_state.gd
player_id: int; name: String; seat: int
role: String               # "shogun" | "samurai" | "ninja" | "ronin"
ninja_stars: int           # 0..3 (только у ninja)
team: String               # "shogun_samurai" | "ninja" | "ronin"
character: String          # id персонажа (см. game_enums.gd / card_catalog.gd)
max_resilience: int; resilience: int
honor: int
hand: Array                # Array[int] uid карт в руке
in_play: Array             # Array[int] uid карт свойств перед игроком
connected: bool            # всегда true в GameCore; сервер накладывает фактическое значение через connected_by_player
weapons_played: int        # атак оружием в текущем ходу
```

`pending.ctx` (приватный контекст; серверу для view нужны только перечисленные поля):

| pending.type | ctx |
|---|---|
| `parry` | `{"attacker_id": int, "target_id": int, "card_uid": int, "damage": int}` (`target_id == actor_id`, `card_uid` — уже сброшенная карта атаки, `damage` — итоговый урон с модификаторами) |
| `battle_cry` | `{"source_id": int, "card_uid": int, "queue": Array[int]}` (`queue[0] == actor_id`; очередь оставшихся отвечающих) |
| `jujutsu` | `{"source_id": int, "card_uid": int, "queue": Array[int]}` |
| `bushido` | `{"player_id": int, "bushido_uid": int, "flipped_uid": int, "flipped_def": String}` |
| `ieyasu_draw` | `{"player_id": int, "draws": int, "discard_top_uid": int}` |

`GameEngine` дополнительно предоставляет:

```gdscript
static func get_pending_options(state, player_id: int) -> Array
# -> допустимые значения RESPOND.decision для этого игрока ([] если pending пуст или actor_id != player_id).
```

События: см. `docs/network-protocol.md` §5.3 и `scripts/shared/events/game_events.gd`. Уточнения семантики полей:
- `wounds_dealt.wounds` — итоговое значение урона (после модификаторов, до ограничения остатком стойкости); `rp_lost` — фактически потерянная стойкость; `rp_left` — остаток стойкости.
- `attack_resolved` эмитится один раз на каждую атаку оружием (в т. ч. при немедленном разрешении без Parry): `wounds` — итоговый урон, `rp_lost` — фактически потерянная стойкость, `defeated` — стал ли цель побеждённым.
- `card_played.target_id`: цель карты; для свойств перед собой — `player_id`; для карт без цели (Battle Cry, Jujutsu, Tea Ceremony, Daimyo, Nobunaga) — `-1`.
- `parry_played` сопровождается `card_discarded` с `reason = "parry"` или `"weapon_parry"`.
- `card_discarded.player_id` — владелец сброшенной карты (для Geisha — цель Geisha).
- Если цель атаки оружием не имеет ни одного варианта парирования (нет `parry` в руке и не может `weapon_parry`), `pending` не создаётся: атака разрешается сразу в том же ответе.
- `Result.deadly_strike` при неприменённом штрафе: `{"applied": false, "team": "", "defeated_id": -1, "by_id": -1}`.
- `Result.swordmaster_player_id`: id единственного выжившего при `victory_of_swordmaster`, иначе `null`.

## 4. Серверные компоненты (`scripts/server/`)

| Файл | Ответственность |
|---|---|
| `server_bootstrap.gd` | Корень `server_main.tscn`. Читает конфигурацию (env/args), создаёт `ServerSession`, запускает его, обрабатывает корректное завершение (лог, `Net.close()`), пишет итоговый статус. |
| `server_session.gd` | Транспорт и «внешний контур»: `Net.host_server(port, MAX_PLAYERS + 2)`; учёт peer'ов (ip, время подключения, число нарушений, признак входа); таймаут JOIN; рейт-лимит JOIN по IP; разбор конвертов; маршрутизация `JOIN_REQUEST` → `SessionController.handle_join_request`, остальных сообщений → `SessionController.handle_message`; отправка (`send_to_player`, `send_to_peer`, `broadcast`) через `Net`; логирование подключений/отключений/ошибок. Отключение при `JOIN_REJECTED` и `TOO_MANY_VIOLATIONS` отложено на `KICK_DELAY_SECONDS` (0.5 с, `_kick_if_kicked`), чтобы reliable-сообщение успело дойти до клиента; peer при этом помечается `kicked` и его дальнейшие сообщения игнорируются. `kick_peer_delayed(peer_id)` используется и при исключении игроков из лобби (`KICK_ALL`). |
| `session_controller.gd` | Жизненный цикл **единственной** комнаты: `LOBBY → IN_GAME → FINISHED → LOBBY`. Хранит `state`, `session_id`, `lobby_revision`, `owner`. Делегирует: `PlayerRegistry` (участники), `LobbyController` (ready/условия старта/`LobbyView`), `GameServerController` (матч). Обрабатывает join/leave/disconnect/resume, админ-вход (`admin_password` → `is_admin`, `ADMIN_PASSWORD_INCORRECT`/`ADMIN_DISABLED`), таймеры переподключения, `START_GAME` (для админа — 1–7 без готовности), `REMATCH_REQUEST`, `KICK_ALL`, `KICK_PLAYER` (в LOBBY/FINISHED — удаление; в IN_GAME — `GAME_ABORTED reason="player_kicked"` и возврат в LOBBY), `REQUEST_GAME_STATE`. Никаких коллекций комнат. |
| `player_registry.gd` | `player_id ↔ peer_id`, имя, seat, ready, connected, `is_owner`, `is_admin`, `resume_token` (случайный, 32 hex-символа, `crypto`), `token_expires`; поиск по peer/player_id/имени (case-insens), выдача player_id (монотонный счётчик), выбор нового владельца (`reassign_owner`: подключённый админ, иначе первый по seat). |
| `lobby_controller.gd` | Логика лобби: `set_ready`, `all_ready`, `can_start(player_id)` (админ-владелец: 1–7 без готовности; обычный владелец: 3–7 и все ready), `can_kick_all(player_id)`, `can_kick_player(player_id, target_id)` (только админ, цель существует, не он сам), `build_lobby_view(player_id)` (включает `you.is_admin`), сброс готовности. |
| `game_server_controller.gd` | Один матч: `start_match(players, rng, allow_fewer_players=false)` → `GameEngine.start_game`; обработка игровых запросов: проверка `expected_state_revision`, дедупликация `request_id` (кэш 64), вызов `GameEngine.apply_action`, рассылка `GAME_STATE_UPDATED`/`GAME_FINISHED` с персональными view; `REQUEST_GAME_STATE` → `GAME_STATE`; `abort()`, `get_result()`, `clear()`. |
| `player_view_builder.gd` | `build_view(state, viewer_id, connected_by_player, owner_id?) -> Dictionary`, `build_public_view(state)`, `build_players_public(state)`; гарантирует отсутствие скрытых данных в view. |

Поток обработки игровой команды (как в ТЗ): получить команду → определить отправителя через `get_remote_sender_id()` (в `Net`) → найти `player_id` в `PlayerRegistry` → проверить состояние комнаты (`IN_GAME`) → проверить версию (`expected_state_revision`) → проверить дубль (`request_id`) → передать в `GameEngine.apply_action` → разослать обновления. При отказе — `ACTION_REJECTED` только отправителю; состояние не меняется.

## 5. Клиентские компоненты

| Файл | Ответственность |
|---|---|
| `scripts/app/app_manager.gd` | Boot: выбор режима (сервер/клиент), создание `ServerSession` или `Client` + `Updater` + `UI`. |
| `scripts/app/update_manager.gd` | Внутриигровое автообновление (только экспортированный Windows-клиент, не headless/редактор): запрос `releases/latest` GitHub, сравнение semver с `application/config/version`, выбор ассета `SamuraiSwordOnline.exe`, скачивание в `user://updates/`, проверка размера/заголовка `MZ`, установка скрытым PowerShell-хелпером после выхода процесса (замена exe и перезапуск). Сигналы `check_finished`, `download_progress`, `download_finished`. |
| `scripts/network/network_protocol.gd` | Константы протокола, типы сообщений, коды ошибок, сборка/валидация конвертов, валидация имени, лимиты. |
| `scripts/network/enet_transport.gd` | Низкоуровневая обёртка ENet: `host(port, max_clients)`, `join(host, port)`, `close()`, `disconnect_peer(id)`, настройка `SceneMultiplayer` (создаёт собственный `SceneMultiplayer`, отключает relay `set_server_relay_enabled(false)`, назначает его `tree.set_multiplayer(mp, ^"/root")`). `CHANNEL_COUNT = 8` передаётся явно в `ENetMultiplayerPeer.create_server(port, max_clients, CHANNEL_COUNT)` / `create_client(host, port, CHANNEL_COUNT)`; RPC используют каналы 0 (`_c2s`) и 1 (`_s2c`). |
| `scripts/network/network_manager.gd` | Autoload `Net`. RPC-точки `_c2s`/`_s2c`, проверка размера/формата конверта, счётчики `event_id`/`sequence_id`/`request_id`, сигналы: `peer_connected(peer_id)`, `peer_disconnected(peer_id)`, `envelope_received_from_peer(peer_id, envelope)`, `connected_to_server`, `connection_failed`, `server_disconnected`, `envelope_received(envelope)`; методы `host_server`, `connect_to_server`, `close`, `disconnect_peer`, `send_to_server(type, payload, session_id, expected_revision)`, `send_to_peer(peer_id, type, payload, state_revision)`. |
| `scripts/network/connection_manager.gd` | Клиентский конечный автомат подключения: `IDLE → CONNECTING → JOINING → JOINED`; таймауты; формирование `JOIN_REQUEST` (имя, пароль, `admin_password`, resume); сигналы `join_accepted(payload)`, `join_rejected(code, message)`, `connection_lost(reason)`. |
| `scripts/client/client_controller.gd` | Узел `Client` (создаётся Boot). Хранит `session_id`, `player_id`, `resume_token`, `lobby`, `replica` (`ClientGameReplica`), `result`, `is_admin`, состояние (`screen_state`). Публичные методы для UI и сигналы — см. §5.1. |
| `scripts/client/client_game_replica.gd` | Локальная копия последнего `PlayerGameView` + журнал публичных событий + `result`. Только чтение; никаких изменений авторитетного состояния. Хелперы для UI (рука, игроки, `pending`, допустимые цели для подсказок). |
| `scripts/ui/ui_manager.gd` | Корень UI: тема, экраны, тосты, модалки; для автообновления — авто-проверка при показе меню, ручная проверка из меню, модалки «Доступно обновление», прогресс/отмена загрузки и ошибка со ссылкой на страницу релиза; после загрузки вызывает `Updater.apply_downloaded_update()` и завершает процесс. |

### 5.1. Контракт `Client` (ClientController) для UI

Сигналы:

```gdscript
signal connection_state_changed(state: String, message: String)   # "idle"|"connecting"|"joining"|"joined"|"disconnected"
signal join_failed(code: String, message: String)                 # отказ JOIN_REJECTED
signal lobby_changed(lobby: Dictionary)                           # LobbyView
signal game_started()                                             # получен GAME_STARTED
signal game_updated(events: Array)                                # GAME_STATE_UPDATED (replica уже обновлена)
signal game_aborted(reason: String, message: String)              # партия прервана → затем придёт lobby_changed
signal game_finished(result: Dictionary)                          # GAME_FINISHED (replica содержит финальный view)
signal session_reset()                                            # SESSION_RESET (FINISHED → LOBBY), lobby_changed придёт/уже пришёл
signal disconnected(reason: String, message: String)              # потеря соединения с сервером / LEAVE / кик
signal action_rejected(request_id: int, code: String, message: String)
signal notice(text: String, kind: String)                         # "info"|"warn"|"error" — для тостов/уведомлений
```

Методы (вызывает UI):

```gdscript
func connect_to_server(address: String, port: int, player_name: String, password: String, resume: bool = true, admin_password: String = "") -> void
func disconnect_from_server() -> void            # локальный разрыв (например, «Назад» на экране подключения)
func set_ready(ready: bool) -> void
func request_start_game() -> void
func request_rematch() -> void
func request_kick_all() -> void                   # владелец в LOBBY: исключить всех остальных (KICK_ALL)
func request_kick_player(player_id: int) -> void  # админ: исключить одного игрока (KICK_PLAYER)
func request_state() -> void
func leave_session() -> void                     # LEAVE_SESSION + локальный сброс (resume-токен очищается)
func play_card(card_uid: int, params: Dictionary = {}) -> void   # params: target_id?, mode?, property_uid?
func use_ability(ability: String) -> void
func end_turn() -> void
func discard_card(card_uid: int) -> void
func respond(decision: String, card_uid: int = -1) -> void
func clear_resume() -> void                      # забыть сохранённое место (новый вход как новый игрок)
# Свойства только для чтения:
var lobby: Dictionary            # актуальный LobbyView (персональный)
var replica: ClientGameReplica
var result: Dictionary
var player_id: int
var in_game: bool
var session_state: String        # "none" | "lobby" | "in_game" | "finished"
var is_admin: bool               # текущий игрок вошёл как администратор (из LobbyView.you.is_admin / JOIN_ACCEPTED)
var last_join_params: Dictionary # address, port, player_name, password, admin_password (для повторного подключения с экрана)
```

Поведение: при `server_disconnected` во время сессии Controller испускает `disconnected("server_lost", "Соединение с сервером потеряно")`, очищает `lobby/replica/result`, **сохраняя** `player_id/resume_token/session_id` в памяти для попытки переподключения (пока пользователь не вызвал `leave_session()`/`clear_resume()`). После `disconnected` UI показывает экран подключения с сообщением; кнопка Connect повторно отправляет `JOIN_REQUEST` с `resume`.

## 6. UI (`scripts/ui/`, `scenes/client/`)

- `ui_manager.gd` — узел `UI` (создаётся Boot): загружает и переключает экраны (PackedScene), подключает сигналы `Client`, показывает тосты/уведомления, применяет тему (`resources/themes/`), обрабатывает `--ui-mock` (см. development-guide).
- Экраны: `main_menu.tscn`, `connection.tscn`, `lobby.tscn`, `game_table.tscn`, `game_result.tscn`; компоненты в `scenes/client/components/` (`card_view.tscn`, `player_seat.tscn`, `player_list_item.tscn`, `settings_dialog.tscn`, …).
- UI **не** управляет игровой логикой и не меняет состояние: только вызывает методы `Client` и отображает `view`/события. Анимации (Tween) декоративные и не влияют на состояние.
- Главное меню: «Играть», «Настройки» (диалог `SettingsDialog`), «Правила игры» (текст `RULES_TEXT` в прокручиваемом модальном окне), «Персонажи и множители» (`scripts/ui/components/reference_content.gd`: таблица множителей чести ролей по числу игроков и 12 персонажей из `CardCatalog`), «Выход». Модальные окна открываются через `UIManager.modal_info` / `modal_custom`.
- Навигация по сигналам:
  - `join_failed` → остаёмся на экране подключения, показываем ошибку;
  - `lobby_changed` → экран лобби (если сейчас не идёт игра);
  - `game_started` → игровой стол;
  - `game_finished` → экран результата;
  - `session_reset` → экран лобби;
  - `game_aborted` → уведомление и (после `lobby_changed`) экран лобби;
  - `disconnected` → экран подключения с сообщением (в т. ч. «Вас исключили из лобби.» / «Вас исключили из игры.» при `PLAYER_LEFT {reason:"kicked"}` о себе; resume-токен при этом очищается).
- Экран подключения (`connection_screen.gd`): внизу по центру — неприметная flat-кнопка «Войти как админ»; по нажатию открывается `modal_custom` с secret-полем пароля администратора; при подтверждении вызывается `Client.connect_to_server(..., admin_password)` (пригласительный пароль при этом не требуется). Ошибки `ADMIN_PASSWORD_INCORRECT`/`ADMIN_DISABLED` показываются в баннере с подсказками из `ui_texts.gd`.
- Лобби (`lobby_screen.gd`): владельцу в состоянии LOBBY при >1 игроке показывается панель «Управление лобби» с кнопкой «Исключить всех» (подтверждение через `modal_confirm`, затем `Client.request_kick_all()`). Администратору дополнительно доступна кнопка «Исключить игрока…» (`modal_choice` → `modal_confirm` → `Client.request_kick_player(player_id)`), подсказки о тестовом старте с 1–7 игроками без готовности и пометка «Вы — администратор» / «Место №N за столом · администратор».
- Игровой стол (`game_table_screen.gd`): администратору в верхней панели показывается кнопка «Админ» → выбор игрока (`modal_choice`) → подтверждение (`modal_confirm`, предупреждение о прерывании партии) → `Client.request_kick_player(player_id)`.
- Mock-режим (`mock_client.gd`): `--ui-mock-state=admin` / `admin_<state>` включает админ-превью (`is_admin=true`, админ-подсказки и кнопки в лобби/столе; `request_kick_player` локально исключает игрока или прерывает партию).
- Визуальный стиль: тёмная японская эстетика (тёмный фон, красный диск солнца, золотые акценты), оригинальная графика (SVG-эмблемы, нарисованные программно/вручную), без копирования иллюстраций издателя.
- Графика и звук: арт карт (`assets/ui/cards/*.svg`), медальоны персонажей (`assets/ui/characters/*.svg`), логотип WINLINE (`assets/ui/winline_mark.svg`, тёмная капсула 240×72 с оранжевой обводкой, оранжевым кругом и белой курсивной надписью) и WAV-эффекты (`assets/audio/sfx/*.wav`) генерируются детерминированно скриптами `tools/generate_ui_art.py` и `tools/generate_sound_effects.py`. На экране стола в правом верхнем углу поля поверх контента показан ненавязчивый логотип WINLINE (`mouse_filter = IGNORE`, не перехватывает ввод); центр поля сбалансирован, чтобы он не перекрывал окно ответа.
- Стол: `CardView` 112×160 (hover-подъём с возвратом в слот, z-index наведённой карты выше соседей); рука отображается в порядке «свойства → оружие → действия (кроме Parry) → Parry», внутри группы — порядок каталога и `uid` (`UiTexts.sort_cards_for_display`, только отображение, данные сервера не меняются). Соперники и результаты сортируются по `seat` (по часовой стрелке от следующего после локального игрока; в результате при отсутствии `seat` используется карта мест из лобби).
- Активный игрок: место (`PlayerSeat`) выделяется пульсирующей золотой рамкой 3 px с золотым свечением и чипом «ХОД» (заполненный золотой), имя и строка «Ходит: …» в верхней панели — золотые; собственное место подписано «ВАШ ХОД». Игрок с нулевой стойкостью получает красную рамку/подсветку и явный чип «Обескровлен» (tooltip: побеждён и беззащитен до начала своего следующего хода).
- Ответы `pending`: выбор `parry` автоматизирован — при нажатии «Парировать» клиент сам отправляет `RESPOND` с первой подходящей картой (`_first_matching_card_uid`); ручной выбор карты остаётся только fallback'ом.
- Слои UI: `ModalHost.z_index = 1000`, `ToastHost.z_index = 1100`; на столе тосты смещены ниже верхней панели. Модальные окна и правая колонка лобби прокручиваются (`ScrollContainer`), длинные тексты переносятся (`autowrap` + tooltip).
- Звук: `scripts/ui/sfx_manager.gd` (создаётся внутри `UIManager`, без autoload) — пул из 8 `AudioStreamPlayer`, антидребезг по интервалам, пропуск в headless. `UIManager` проигрывает клики/наведение UI, гонг старта партии, победу/поражение по результату, ошибки/отказы, а также звуки публичных игровых событий (`card_played`, `parry_played`, `attack_resolved`, `wounds_dealt`, `card_drawn`, `healed`/`recovered`, `honor_transferred`, `turn_started` и др.), не более 3 разных звуков на пакет событий. Все WAV нормализованы по RMS с базовым запасом `BASE_VOLUME_DB`; в `Settings` хранятся `sfx_enabled` и `sfx_volume` (диалог «Настройки» открывается из меню и кнопкой «Звук» на столе), общая громкость по-прежнему идёт через шину Master.
- Анимации розыгрыша карт и эффектов: декоративный слой `PlayFxLayer` поверх стола (`game_table_screen.gd`), не блокирует ввод; состояние обновляется в `refresh_all()`.
  - `card_played`/`parry_played`: до 4 летящих карточек (stagger 0.07 с) от места актёра к цели (`target_id`), к центру поля или дугой обратно к владельцу для свойств на себя; приземление с масштабным «пульсом» и вспышкой сброса/места.
  - `_play_event_fx`: всплывающие подписи с обводкой и вспышки места — «Парировано» / «Стойкость −N» (`attack_resolved`), «Стойкость −1» (`wounds_dealt` не от оружия), «Стойкость +N» (`healed`/`recovered`), «Честь ±N» (`honor_transferred`/`honor_lost`), «Побеждён!» (`player_defeated`), «Колода перемешана» (`deck_reshuffled`); подписи на одном месте стекаются вертикально. Лимиты: `FX_FLOAT_MAX` подписей и `FX_CHILD_LIMIT` дочерних узлов слоя.
- Пользовательские тексты сокращены до сути: `RULES_TEXT` (меню), описания карт и персонажей (`CardCatalog` `text_ru`), `FACE_TEXTS`/`JOIN_ERROR_HINTS`/`card_tooltip` (`ui_texts.gd`), подсказки, лог событий и экран результата.

## 7. Политика отключений в партии (MVP)

1. Игрок отключился в `IN_GAME` → `connected=false`, место сохраняется, таймер `reconnect_grace_seconds` (120 с по умолчанию, `SS_GRACE_SECONDS`). Партия продолжается, пока не потребуется действие/ответ отсутствующего игрока. `PLAYER_DISCONNECTED` (с `reconnect_deadline_ms`) и обновлённый view рассылаются остальным. Владелец в игре не переназначается.
2. Игрок вернулся с валидным `resume` (`player_id` + `token`) → место и рука восстанавливаются, таймер отменяется, приходит полный персональный view (`JOIN_ACCEPTED` + `GAME_STATE_UPDATED`).
3. Таймер истёк → партия отменяется (`GAME_ABORTED`, `reason:"reconnect_timeout"`), участник удаляется из реестра, остальные возвращаются в лобби (`LOBBY_UPDATED`, готовность сброшена, владелец переназначается при необходимости). Автоигра за отсутствующего (турнирное правило «Abbandono») в MVP не реализована — см. roadmap.
4. Явный `LEAVE_SESSION` в игре → немедленная отмена партии (`GAME_ABORTED`, `reason:"player_left"`), участник удаляется, остальные в лобби.
5. Отключение в `LOBBY` или `FINISHED` удаляет участника сразу; владелец переназначается первому подключённому по seat; при пустом реестре сессия сбрасывается в пустое лобби.

## 8. Ресурсы VPS и производительность

- Один процесс Godot headless (`--headless`, рендерер не создаётся), одна комната, один матч, без БД/Redis/Node.js. Docker не нужен; при желании тот же готовый экспорт упаковывается в контейнер (`deployment/docker/**`, см. `docs/deployment.md` §12) — это лишь альтернативный способ запуска, не добавляющий сервисов.
- Нет опроса по таймеру: вся обработка событийная (RPC). Таймеры одноразовые: таймаут JOIN, таймер переподключения.
- Потребление памяти сервером — десятки мегабайт; измеряется на VPS (см. `docs/deployment.md`).
- Трафик: одно сообщение на действие, ~1–4 КБ на игрока (полный персональный view) — для пошаговой игры незаметно.
- RNG партии: `RandomNumberGenerator` с `randomize()` (или `SS_SEED` для воспроизводимости).

## 9. Обработка ошибок и логирование

- Сервер пишет в stdout/stderr: запуск/остановку, конфигурацию (без паролей), подключения/отключения (peer_id, имя, ip, `admin=true|false`), причины отказов JOIN, старт матча (игроки, персонажи — публично), конец матча (победитель, счёт), действия администратора (`KICK_PLAYER` в лобби/партии, отмена партии), отклонённые действия (код, игрок, тип), ошибки формата/лимитов. **Не** логируются: пароли (пригласительный и администратора), карты на руках, колода, resume-токены.
- systemd: `journald` с ограничением размера (`SystemMaxUse`/`LogRateLimit` — см. deployment).
- Клиент: ошибки соединения показываются пользователю; отказы действий — ненавязчивые уведомления (тосты); при рассинхроне — автоматический `REQUEST_GAME_STATE`.

## 10. Архитектурные решения (ADR)

См. `docs/decisions/`:
- `0001-godot-version-and-monorepo.md`
- `0002-single-session-controller.md`
- `0003-authoritative-server-and-full-personal-view.md`
- `0004-command-based-game-core.md`
- `0005-disconnect-policy-mvp.md`
- `0006-card-data-and-unknown-counts.md`
- `0007-boot-scene-and-autoloads.md`

## 11. Тестирование

| Уровень | Расположение | Что проверяет | Запуск |
|---|---|---|---|
| Unit | `tests/unit/` (12 наборов) | правила GameCore, каталог карт, персонажи, ходы, победа, тестовые партии на 1–2 игрока, автопередача хода, случайные разыгровки, стресс-тесты, автообновление | `tools/run_unit_tests.ps1` или `godot --headless --path . --script res://tests/unit/run_unit_tests.gd` |
| Network E2E | `tests/network/` (`run_network_tests.py`, `e2e_harness.py`, `bot_client.gd`) — 17 сценариев | реальный headless-сервер + headless-боты: JOIN (имя/пароль/рейт-лимит/таймаут), лобби, лимиты конвертов, отклонения действий, LEAVE в игре, полный матч и реванш, disconnect/resume, таймаут resume, потеря сервера, матч на 3 игроков, исключение всех из лобби владельцем (`KICK_ALL`), админ-вход/владение/секреты (`admin_login_and_owner`), исключение игрока админом и тестовый старт 1–2 игроков (`admin_kick_and_test_start`) | `python tools/run_network_tests.py` |
| Integration | `tests/integration/run_integration_tests.py` — 4 сценария | один сервер и ≥2 отдельных клиентских процесса: лобби → старт → приватность и консистентность view, синхронизация хода (атака → `pending` → отказ → `END_TURN`), отключение и resume в полной партии, полный матч → `NOT_OWNER` → реванш → второй матч | `python tools/run_integration_tests.py` |
| UI mock smoke | `tools/run_all_tests.py` (шаг `ui`), `tools/ui_preview.py` | все экраны и состояния (`menu`, `connection`, `lobby` + `admin*`, `table` + `admin*`, `pending` c `parry`/`battle_cry`/`jujutsu`/`bushido`/`ieyasu_draw`, `result`) в headless-режиме без ошибок и утечек | `python tools/run_all_tests.py --only=ui` |
| Всё сразу | `tools/run_all_tests.py`, `tools/run_all_tests.ps1` | unit + network + integration + UI smoke | `python tools/run_all_tests.py` |

Интеграционные тесты используют фиксированные seed (`SEED_PARRY = 1`,
`SEED_FULL = 5`), фильтруют ожидаемый шум `TARGET_TOO_FAR` от auto-play и
проверяют `privacy_violations`, непрерывность `sequence_id`, совпадение
публичных view между клиентами, финальные ревизии и раскрытие ролей после
финиша. Подробности запуска и отладки — в `docs/development-guide.md`.
