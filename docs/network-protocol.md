# Сетевой протокол Samurai Sword Online

Версия протокола: **1** (`NetworkProtocol.PROTOCOL_VERSION`).
Каноническое определение констант и функций — `scripts/network/network_protocol.gd`.
Транспорт — ENet (UDP) через `ENetMultiplayerPeer` + `SceneMultiplayer`, RPC-точки на autoload-узле `Net` (`/root/Net`).

## 1. Принципы

- **Authoritative client-server.** Сервер (peer id 1) — единственный источник истины. Клиент отправляет только *запросы на действие*; сервер проверяет всё самостоятельно.
- RPC-методы:
  - `Net._c2s(envelope: Dictionary)` — `@rpc("any_peer", "call_remote", "reliable", 0)`. Вызывается клиентом через `rpc_id(1, "_c2s", envelope)`.
  - `Net._s2c(envelope: Dictionary)` — `@rpc("authority", "call_remote", "reliable", 1)`. Вызывается сервером через `rpc_id(peer_id, "_s2c", envelope)`.
  - Внутри RPC **никогда** не передаются Node, Resource, PackedScene, Object — только Dictionary/Array/String/int/float/bool/null.
- Транспорт: `EnetTransport` создаёт собственный `SceneMultiplayer`, отключает relay (`set_server_relay_enabled(false)` — сервер не пересылает пакеты между клиентами) и назначает его корню дерева (`tree.set_multiplayer(mp, ^"/root")`). ENet-соединение создаётся с явным числом каналов `CHANNEL_COUNT = 8`; протокольные RPC используют каналы 0 (`_c2s`) и 1 (`_s2c`), остальные — системные/резерв. Сервер — peer id 1 (`SERVER_PEER_ID`).
- Вся доставка критичных сообщений — **reliable** (упорядоченная, с подтверждением). Высокочастотных обновлений нет: сообщения отправляются только по факту действий/событий.
- Размер одного конверта — не более **32768 байт** (`MAX_MESSAGE_BYTES`, с запасом на полный персональный view 7 игроков, публичный сброс и события). Глубина вложенности payload — не более 8 (`MAX_PAYLOAD_DEPTH`, полный персональный view с `players[].in_play[]` и `pending.public` укладывается в 6–7). Ключи — только String. Суммарное число узлов данных в payload — не более 4096 (`MAX_DATA_NODES`).
- Сервер никогда не доверяет: `player_id`, `peer_id`, количеству стойкости/чести, содержимому руки, результатам эффектов, присланным клиентом. Личность отправителя = `multiplayer.get_remote_sender_id()`.
- Сервер не отправляет клиенту скрытые данные (колода, чужие руки, тайные роли, resume-токены других игроков). Скрытие информации обеспечивается формированием представления на сервере (`PlayerViewBuilder`), а не UI.

## 2. Конверты

### 2.1. Запрос клиент → сервер

```jsonc
{
  "protocol_version": 1,          // int, обязательно == PROTOCOL_VERSION
  "type": "PLAY_CARD",            // string, один из C2S_TYPES
  "request_id": 42,               // int > 0, монотонно растёт у клиента; защита от повторов
  "session_id": "srv-...",        // string; "" до JOIN_ACCEPTED, затем session_id сервера
  "expected_state_revision": 17,  // int >= 0; для игровых действий — ревизия, на которой клиент строил действие
  "payload": { }                  // Dictionary, схема зависит от type
}
```

### 2.2. Сообщение сервер → клиент

```jsonc
{
  "protocol_version": 1,
  "type": "GAME_STATE_UPDATED",
  "event_id": 101,                // int, уникальный монотонный id сообщения в рамках запуска сервера
  "sequence_id": 12,              // int, монотонный номер сообщения для конкретного получателя (с 1)
  "state_revision": 18,           // int; ревизия состояния (игры или лобби), к которому относится сообщение
  "payload": { }
}
```

- `event_id` присваивает сервер глобально (счётчик в `Net`), `sequence_id` — на каждого получателя. Клиент может обнаружить пропуск `sequence_id` и запросить `REQUEST_GAME_STATE`.
- Ответы на конкретный запрос (`ACTION_REJECTED`, `ERROR`) содержат `payload.request_id`.

## 3. Типы сообщений

### 3.1. Клиент → сервер (`C2S_TYPES`)

| type | payload | Когда | Ответ сервера |
|---|---|---|---|
| `JOIN_REQUEST` | `{player_name: String, password: String, admin_password?: String, resume: null \| {player_id: int, token: String}}` | Первое сообщение после установки ENet-соединения | `JOIN_ACCEPTED` или `JOIN_REJECTED` (+ разрыв) |
| `PLAYER_READY` | `{}` | В лобби | `LOBBY_UPDATED` всем |
| `PLAYER_NOT_READY` | `{}` | В лобби | `LOBBY_UPDATED` всем |
| `START_GAME` | `{}` | Владелец лобби: все Ready, 3–7 игроков; админ-владелец: 1–7 игроков без готовности | `GAME_STARTED` всем или `ACTION_REJECTED` |
| `PLAY_CARD` | `{action: {type:"play_card", card_uid:int, target_id?:int, mode?:"hand"\|"property", property_uid?:int}}` | Свой ход, фаза Play | `GAME_STATE_UPDATED` всем или `ACTION_REJECTED` |
| `USE_ABILITY` | `{action: {type:"use_ability", ability:"nobunaga_draw"}}` | Свой ход, фаза Play | то же |
| `END_TURN` | `{action: {type:"end_turn"}}` | Свой ход, фаза Play (рука ≤ 7) | то же |
| `DISCARD_CARD` | `{action: {type:"discard_card", card_uid:int}}` | Свой ход, фаза Discard, рука > 7 | то же |
| `RESPOND` | `{action: {type:"respond", decision:"...", card_uid?:int}}` | Ожидается ваш ответ (см. `pending`) | то же |
| `REQUEST_GAME_STATE` | `{}` | В любой момент после входа | `GAME_STATE` (только отправителю) |
| `REMATCH_REQUEST` | `{}` | Состояние FINISHED, запрос владельца | `SESSION_RESET` всем |
| `KICK_ALL` | `{}` | Владелец лобби, состояние LOBBY | `PLAYER_LEFT {reason:"kicked"}` исключённым и владельцу, `LOBBY_UPDATED` владельцу; исключённым — разрыв после `KICK_DELAY_SECONDS` |
| `KICK_PLAYER` | `{player_id: int}` | Только администратор (`is_admin`), любое состояние; нельзя исключить себя | В LOBBY/FINISHED: `PLAYER_LEFT {reason:"kicked"}` исключённому и остальным, `LOBBY_UPDATED` остальным; исключённому — разрыв после `KICK_DELAY_SECONDS`. В IN_GAME: партия прерывается (`GAME_ABORTED {reason:"player_kicked"}`), затем `PLAYER_LEFT` и `LOBBY_UPDATED` вернувшимся в лобби; исключённому — `PLAYER_LEFT` + разрыв. Ошибки: `NOT_ADMIN`, `INVALID_TARGET` |
| `LEAVE_SESSION` | `{}` | В любой момент | `PLAYER_LEFT` остальным, разрыв; в игре — `GAME_ABORTED` |

> `SELECT_TARGET` из первоначального списка команд не выделен в отдельный тип: цель передаётся в `PLAY_CARD.payload.action.target_id` (атомарность: действие с целью — один запрос).

### 3.2. Сервер → клиент (`S2C_TYPES`)

| type | payload | Получатели |
|---|---|---|
| `JOIN_ACCEPTED` | `{player_id:int, token:String, session_id:String, lobby: LobbyView, view?: PlayerGameView (если партия идёт и это восстановление), result?: Result (если FINISHED)}` | Вошедшему |
| `JOIN_REJECTED` | `{code:String, message:String}` | Отклонённому (после чего сервер разрывает соединение) |
| `LOBBY_UPDATED` | `{lobby: LobbyView}` | Всем в лобби |
| `PLAYER_JOINED` | `{player: {player_id, name, seat}, lobby_revision:int}` | Всем в лобби (кроме вошедшего — он получил `JOIN_ACCEPTED`) |
| `PLAYER_LEFT` | `{player_id:int, name:String, reason:"left"\|"disconnected"\|"kicked"}` | Остальным (при `KICK_ALL` — также владельцу о каждом исключённом и исключённому о себе) |
| `PLAYER_DISCONNECTED` | `{player_id:int, name:String, reconnect_deadline_ms:int}` | Всем в игре |
| `PLAYER_CONNECTED` | `{player_id:int, name:String}` | Всем в игре |
| `GAME_STARTED` | `{view: PlayerGameView, events: [Event]}` | Каждому — персональный view |
| `GAME_STATE_UPDATED` | `{view: PlayerGameView, events: [Event]}` | Каждому — персональный view; `events` — только что произошедшие публичные игровые события |
| `GAME_STATE` | `{view: PlayerGameView}` | Запросившему (`REQUEST_GAME_STATE`) |
| `GAME_FINISHED` | `{result: Result, view: PlayerGameView}` | Всем (view с раскрытыми ролями) |
| `GAME_ABORTED` | `{reason:"player_left"\|"reconnect_timeout"\|"player_kicked", message:String}` | Всем оставшимся в партии (сессия возвращается в LOBBY, лобби приходит следующим `LOBBY_UPDATED`; исключённому администратором игроку вместо этого приходит `PLAYER_LEFT {reason:"kicked"}`) |
| `SESSION_RESET` | `{lobby: LobbyView, reason:"rematch"}` | Всем (переход FINISHED → LOBBY) |
| `ACTION_REJECTED` | `{request_id:int, code:String, message:String}` | Отправителю отклонённого запроса |
| `ERROR` | `{code:String, message:String, request_id?:int}` | Отправителю (ошибки формата, рейт-лимит и т. п.) |

## 4. Коды ошибок

### 4.1. Отказ в подключении (`JOIN_REJECTED.code`)

| code | Причина |
|---|---|
| `SERVER_FULL` | В лобби уже `MAX_PLAYERS` (7) участников |
| `GAME_IN_PROGRESS` | Идёт партия, а новый игрок не восстанавливает своё место |
| `NAME_INVALID` | Имя не прошло валидацию (длина 2–20, без управляющих символов, не пустое) |
| `NAME_TAKEN` | Имя уже занято (без учёта регистра) |
| `PASSWORD_REQUIRED` | На сервере задан пароль, а клиент его не передал |
| `PASSWORD_INCORRECT` | Неверный пароль |
| `ADMIN_PASSWORD_INCORRECT` | Передан непустой `admin_password`, но он не совпадает с `SS_ADMIN_PASSWORD` сервера |
| `ADMIN_DISABLED` | Передан непустой `admin_password`, но вход администратора на сервере отключён (`SS_ADMIN_PASSWORD` не задан) |
| `PROTOCOL_MISMATCH` | `protocol_version` не совпадает |
| `RATE_LIMITED` | Слишком много попыток входа (по IP) |
| `RESUME_FAILED` | Передан неверный/просроченный resume-токен |
| `BAD_REQUEST` | Некорректный формат сообщения |
| `SERVER_SHUTTING_DOWN` | Сервер завершает работу |

Сообщения (`message`) — человекочитаемые, на русском языке, для показа пользователю. Пароль никогда не логируется и не возвращается.

### 4.2. Отказ в действии (`ACTION_REJECTED.code`)

`NOT_IN_SESSION`, `NOT_IN_LOBBY`, `NOT_OWNER`, `NOT_ADMIN` (действие доступно только администратору, например `KICK_PLAYER`), `CANNOT_START` (в `message` — причина: не все готовы / мало или много игроков), `GAME_NOT_RUNNING`, `GAME_ALREADY_RUNNING`, `GAME_OVER`, `NOT_YOUR_TURN`, `PENDING_RESPONSE`, `NOT_PENDING_ACTOR`, `STALE_REVISION`, `DUPLICATE_REQUEST` (не ошибка: повторно отправляется прежний ответ/состояние), `UNKNOWN_ACTION`, `UNKNOWN_MESSAGE`, `INVALID_PAYLOAD`, `CARD_NOT_IN_HAND`, `CARD_NOT_IN_PLAY`, `INVALID_TARGET` (для `KICK_PLAYER` — «Игрок не найден.» / «Нельзя исключить самого себя.»), `TARGET_HARMLESS`, `TARGET_TOO_FAR`, `WEAPON_LIMIT_REACHED`, `BUSHIDO_ALREADY_IN_PLAY`, `PARRY_NOT_ACTIVE`, `ABILITY_UNAVAILABLE`, `HAND_TOO_LARGE`, `INVALID_DISCARD`, `INVALID_DECISION`, `NOT_APPLICABLE`, `TOO_MANY_VIOLATIONS`.

## 5. Модели представлений (views)

Все view — обычные `Dictionary` (сериализуемые). См. также `PlayerViewBuilder`.

### 5.1. `LobbyView`

```jsonc
{
  "state": "lobby" | "in_game" | "finished",   // SessionController state
  "session_id": "srv-...",
  "lobby_revision": 5,                          // растёт при каждом изменении лобби
  "owner_id": 3,                                // player_id владельца или null
  "min_players": 3, "max_players": 7,
  "can_start": false,                           // персонально для получателя: owner && state==lobby && 3<=N<=7 && все ready; для админа-владельца: 1<=N<=7 без проверки готовности
  "players": [                                  // в порядке мест (seat) = порядке входа
    {"player_id": 3, "name": "Vlad", "seat": 0, "ready": true, "is_owner": true, "connected": true}
  ],
  "you": {"player_id": 1, "seat": 2, "is_owner": false, "is_admin": false, "ready": false}
}
```

### 5.2. `PlayerGameView`

Собирается **персонально** для каждого игрока. Никаких данных колоды, чужих рук и тайных ролей (до конца партии) в нём нет.

```jsonc
{
  "state_revision": 17,
  "status": "in_progress" | "finished",
  "player_count": 4,
  "turn_number": 6,
  "active_player_id": 2,
  "phase": "recover" | "draw" | "play" | "discard",
  "deck_count": 54,                               // только число карт
  "discard": [ {"uid": 12, "def": "nodachi"}, ... ],  // публичный сброс (старые → новые, последний — верхний)
  "players": [                                    // в порядке мест
    {
      "player_id": 2, "name": "Vlad", "seat": 0, "connected": true,
      "role": "shogun" | "hidden",                // до конца партии раскрыт только Сёгун; после — все
      "role_revealed": true,
      "team": "shogun_samurai" | "ninja" | "ronin" | "hidden", // в собственной записи (player_id == you.player_id) своя команда видна всегда; команды остальных скрыты до конца партии
      "ninja_stars": 0,                           // 1..3 у Ниндзя при role_revealed, иначе 0
      "character": "musashi", "character_name": "Musashi",
      "max_resilience": 5, "resilience": 5,
      "honor": 4, "hand_count": 5,
      "in_play": [ {"uid": 33, "def": "armor"} ], // свойства перед игроком (публично)
      "is_harmless": false, "is_defeated": false, "is_active": true,
      "weapons_played": 0, "weapons_limit": 2
    }
  ],
  "pending": null | {                             // ожидаемый ответ одного игрока
    "type": "parry" | "battle_cry" | "jujutsu" | "bushido" | "ieyasu_draw",
    "actor_id": 4,
    "public": { ... }                             // публичные детали (см. ниже)
  },
  "you": {
    "player_id": 2, "seat": 0,
    "role": "shogun", "ninja_stars": 0, "team": "shogun_samurai",
    "hand": [ {"uid": 5, "def": "parry"}, ... ],  // ТОЛЬКО собственная рука
    "can_act": true,                              // сейчас ваш черёд действовать (свой ход без pending или pending.actor_id == вы)
    "weapons_played": 0, "weapons_limit": 2,
    "pending_options": []                         // варианты ответа, если pending.actor_id == вы, иначе []
  }
}
```

`pending.public`:

| pending.type | public |
|---|---|
| `parry` | `{"attacker_id":2, "target_id":4, "card":{"uid":12,"def":"nodachi"}, "weapon_damage":3}` |
| `battle_cry` | `{"source_id":2, "card":{"uid":41,"def":"battle_cry"}}` |
| `jujutsu` | `{"source_id":2, "card":{"uid":42,"def":"jujutsu"}}` |
| `bushido` | `{"player_id":4, "flipped":{"uid":77,"def":"nodachi"}, "bushido_uid":88}` |
| `ieyasu_draw` | `{"player_id":4, "draws":2, "discard_top":{"uid":12,"def":"nodachi"}}` |

`you.pending_options` — подмножество допустимых решений (что именно можно отправить в `RESPOND.decision`):

| pending.type | Возможные decision | Параметры |
|---|---|---|
| `parry` | `parry`, `weapon_parry` (только Hanzō при руке ≥ 2), `decline` | `card_uid` обязателен для `parry` (карта `parry` из руки) и `weapon_parry` (карта-оружие из руки) |
| `battle_cry` | `parry`, `weapon_parry` (Hanzō), `take_wound` | `card_uid` для `parry`/`weapon_parry` |
| `jujutsu` | `discard_weapon`, `take_wound` | `card_uid` (оружие из руки) для `discard_weapon` |
| `bushido` | `discard_weapon`, `lose_honor` | `card_uid` (оружие из руки) для `discard_weapon` |
| `ieyasu_draw` | `take_discard`, `draw_deck` | — |

### 5.3. Игровые события (`events: [Event]`)

Публичные события, не содержат скрытой информации. Каждое — `Dictionary` с полем `type`. Список типов — `scripts/shared/events/game_events.gd`.

| type | поля |
|---|---|
| `game_started` | `player_count`, `shogun_id` |
| `turn_started` | `player_id`, `turn_number` |
| `phase_changed` | `player_id`, `phase` |
| `recovered` | `player_id`, `amount` |
| `card_drawn` | `player_id`, `count` (без имён карт!) |
| `card_taken_from_discard` | `player_id`, `card:{uid,def}` |
| `card_played` | `player_id`, `card:{uid,def}`, `target_id` (-1 если нет) |
| `card_discarded` | `player_id`, `card:{uid,def}`, `reason` (`"excess"`, `"geisha"`, `"jujutsu"`, `"weapon_parry"`, `"parry"`, `"bushido"`, `"ability"`) |
| `parry_played` | `player_id`, `card:{uid,def}`, `weapon_parry`: bool |
| `attack_resolved` | `attacker_id`, `target_id`, `parried`: bool, `wounds`: int (нанесено), `rp_lost`: int, `defeated`: bool |
| `wounds_dealt` | `source_id`, `target_id`, `source_type` (`"weapon"`, `"battle_cry"`, `"jujutsu"`), `wounds`, `rp_lost`, `rp_left` |
| `player_defeated` | `player_id`, `by_player_id` |
| `honor_transferred` | `from_id`, `to_id`, `amount`, `reason` |
| `honor_lost` | `player_id`, `amount`, `reason` (`"deck_reshuffle"`, `"bushido"`), `honor_left` |
| `resilience_discarded` | `player_id`, `amount`, `resilience_left` |
| `healed` | `player_id`, `amount` |
| `diversion` | `player_id` (кто взял), `target_id` (у кого взял) — без имени карты |
| `bushido_flipped` | `player_id`, `card:{uid,def}` |
| `bushido_passed` | `from_id`, `to_id` |
| `bushido_discarded` | `player_id` |
| `deck_reshuffled` | `deck_count` |
| `turn_auto_passed` | `player_id` — в фазе Play не было легальных действий, ход передан автоматически (см. `docs/game-rules.md` §3.3) |
| `turn_ended` | `player_id` |
| `game_finished` | `reason` (`"victory_of_honor"`, `"victory_of_swordmaster"`), `winner_team` |

### 5.4. `Result` (итог партии, `GAME_FINISHED.payload.result`)

```jsonc
{
  "reason": "victory_of_honor" | "victory_of_swordmaster",
  "winner_team": "shogun_samurai" | "ninja" | "ronin",
  "winner_player_ids": [2],
  "swordmaster_player_id": 4,                      // или null
  "deadly_strike": {"applied": true, "team": "shogun_samurai", "defeated_id": 1, "by_id": 2},
  "teams": [                                       // всегда три команды, в фиксированном порядке
    {"team":"shogun_samurai", "base_score": 7, "penalty": 0, "score": 7,
     "members": [
        {"player_id":2, "name":"Vlad", "role":"shogun", "team":"shogun_samurai", "ninja_stars":0,
         "character":"musashi", "character_name":"Musashi", "honor":3, "multiplier":1,
         "honor_score":3, "daimyo_bonus":1, "total":4,
         "resilience":5, "max_resilience":5}
     ]}
  ],
  "players": [ ... те же элементы, что в members, с доп. полем "is_winner": bool ... ]
}
```

## 6. Жизненный цикл подключения

1. Клиент: `ENetMultiplayerPeer.create_client(host, port)` → `multiplayer.multiplayer_peer = peer`. Ждёт `connected_to_server` (таймаут 10 с) или `connection_failed`.
2. Клиент: `JOIN_REQUEST` (request_id = 1). Таймаут ответа 10 с.
3. Сервер (peer ещё не в сессии):
   - проверяет размер/формат конверта и `protocol_version`;
   - проверяет рейт-лимит по IP (`JOIN_RATE_MAX` попыток за `JOIN_RATE_WINDOW_SECONDS`);
   - при `resume != null` пытается восстановить участника по `player_id + token` (только если он в статусе disconnected и таймер ожидания не истёк; в состоянии FINISHED допускается, если участник ещё в реестре);
   - иначе валидирует имя, уникальность имени, пароль/админ-вход, состояние комнаты (в `IN_GAME` новые игроки отклоняются с `GAME_IN_PROGRESS`) и вместимость (`MAX_PLAYERS = 7`);
     - если в `JOIN_REQUEST.payload` передан непустой `admin_password`: при пустом `SS_ADMIN_PASSWORD` на сервере — `ADMIN_DISABLED`, при несовпадении — `ADMIN_PASSWORD_INCORRECT`; при успехе пригласительный пароль не проверяется, вход получает флаг `is_admin`;
     - иначе — обычная проверка пригласительного пароля (`PASSWORD_REQUIRED`/`PASSWORD_INCORRECT`, если он задан);
   - при успехе: регистрирует участника (админ сразу становится владельцем лобби, см. §8), шлёт `JOIN_ACCEPTED` (с персональным `LobbyView`; при восстановлении в идущей партии — ещё `view`), остальным в лобби — `PLAYER_JOINED` + `LOBBY_UPDATED`; при восстановлении в игре — остальным `PLAYER_CONNECTED` и `GAME_STATE_UPDATED` (обновлённый `connected`);
   - при отказе: `JOIN_REJECTED` и разрыв соединения через `KICK_DELAY_SECONDS = 0.5` с (`Net.disconnect_peer(peer_id)`), чтобы reliable-конверт с причиной отказа успел дойти до клиента; до разрыва peer помечен `kicked`, его сообщения игнорируются.
4. Подключившийся peer, не отправивший валидный `JOIN_REQUEST` за `JOIN_TIMEOUT_SECONDS = 10`, отключается.
5. Любое сообщение, кроме `JOIN_REQUEST`, от не вошедшего peer отклоняется (`ERROR code=NOT_IN_SESSION`); после `MAX_VIOLATIONS = 3` нарушений peer помечается `kicked`, ему отправляется `ERROR code=TOO_MANY_VIOLATIONS` и соединение разрывается через те же 0.5 с (`KICK_DELAY_SECONDS`), чтобы ошибка дошла до клиента.

## 7. Синхронизация и защита от повторной обработки

- `GameState.revision` (и `lobby_revision` для лобби) увеличивается на 1 при каждом успешном изменяющем действии.
- Клиент для игровых действий (`PLAY_CARD`, `USE_ABILITY`, `END_TURN`, `DISCARD_CARD`, `RESPOND`) обязан передавать `expected_state_revision`, равный `state_revision` последнего полученного `view`. Если значение не совпадает с текущим — `ACTION_REJECTED {code:"STALE_REVISION"}` и дополнительно `GAME_STATE` с актуальным view.
- `request_id` уникален в рамках соединения. Сервер хранит кэш последних `REQUEST_CACHE_SIZE = 64` обработанных `request_id` каждого игрока (результат: успех/ошибка). Повторный `request_id` не обрабатывается повторно: сервер возвращает сохранённый ответ (для успешного изменяющего действия — просто ничего не делает повторно; клиенту повторно отправляется `ACTION_REJECTED {code:"DUPLICATE_REQUEST"}` без изменения состояния; при этом дубль не считается ошибкой и не увеличивает счётчик нарушений).
- После каждого успешного действия всем подключённым игрокам отправляется `GAME_STATE_UPDATED` с персональным view и списком событий. При завершении партии — `GAME_FINISHED` (и `view`, и `result`).
- `REQUEST_GAME_STATE` в любой момент возвращает `GAME_STATE` с актуальным view (в лобби — `LOBBY_UPDATED`).

## 8. Отключения и восстановление

- **LOBBY**: отключение = немедленное удаление из реестра; остальным `PLAYER_LEFT` + `LOBBY_UPDATED`; при необходимости владелец переназначается (подключённый администратор, иначе первый по seat среди оставшихся подключённых).
- **IN_GAME**: участник помечается `connected = false`, место сохраняется. Остальным: `PLAYER_DISCONNECTED` и `GAME_STATE_UPDATED`. Запускается таймер `reconnect_grace_seconds` (по умолчанию 120 с). Пока игрок не вернулся, партия не «пропускает» его: если требуется его действие/ответ — игра ждёт; если нет — остальные могут продолжать. Если игрок не вернулся за отведённое время — партия **прерывается**: `GAME_ABORTED {reason:"reconnect_timeout"}`, участник удаляется из реестра, оставшиеся возвращаются в LOBBY (готовность сбрасывается), всем отправляется `LOBBY_UPDATED`.
- **Восстановление**: клиент сохраняет `player_id` и `token` (в памяти; токен не пишется в настройки на диск). При подключении отправляет `JOIN_REQUEST.resume`. Сервер сверяет токен; при успехе обновляет `peer_id`, `connected = true`, шлёт `JOIN_ACCEPTED {..., view}` и остальным `PLAYER_CONNECTED` + `GAME_STATE_UPDATED` (и `LOBBY_UPDATED` при необходимости).
- **LEAVE_SESSION** в IN_GAME: немедленная отмена партии (`GAME_ABORTED {reason:"player_left"}`), участник удаляется, остальные в LOBBY.
- **IN_GAME / FINISHED: сервер недоступен** → у клиентов срабатывает `server_disconnected`; UI показывает ошибку и возвращается на экран подключения. Resume-токен в памяти сохраняется, чтобы можно было переподключиться, если сервер жив (например, кратковременный обрыв сети).
- **FINISHED**: отключение удаляет участника из реестра (как в лобби); владелец переназначается; если участников не осталось — сессия сбрасывается в пустое лобби.
- **REMATCH_REQUEST** (только владелец, состояние FINISHED): результат очищается, `ready` сбрасываются, состояние → LOBBY, всем `SESSION_RESET {lobby, reason:"rematch"}`.
- **KICK_ALL** (только владелец, состояние LOBBY): все остальные участники удаляются из реестра (их таймеры переподключения отменяются, resume-токены аннулируются), seat'ы оставшихся сжимаются (`compact_seats`), `lobby_revision` увеличивается на 1. Каждому исключённому и владельцу отправляется `PLAYER_LEFT {player_id, name, reason:"kicked"}`, затем владельцу — `LOBBY_UPDATED`. Исключённым соединение разрывается через `KICK_DELAY_SECONDS` (0.5 с), чтобы reliable-сообщение `PLAYER_LEFT` успело дойти. Клиент, получивший `PLAYER_LEFT` о себе с `reason:"kicked"`, очищает resume-токен, сбрасывает локальные view и показывает экран подключения с сообщением «Вас исключили из лобби.». Запрос не от владельца / не в LOBBY отклоняется через `ACTION_REJECTED` (`NOT_OWNER` / `NOT_IN_LOBBY`). Если владелец в лобби один, запрос — no-op: владельцу отправляется `LOBBY_UPDATED` без изменения `lobby_revision`.
- **Администратор** (`is_admin`, вход с `admin_password`): всегда назначается владельцем (`owner_id == player_id`, `LobbyView.you.is_admin == true`); при выходе/отключении админа владение возвращается подключённому администратору, иначе первому подключённому по seat. В лобби `can_start` для админа-владельца не требует готовности и допускает 1–7 игроков (`GameEngine.start_game(..., allow_fewer_players=true)`); обычные правила старта (3–7, все ready) для остальных не меняются.
- **KICK_PLAYER** (`{player_id:int}`, только администратор; `NOT_ADMIN` для остальных; `INVALID_TARGET` с сообщениями «Игрок не найден.» / «Нельзя исключить самого себя.»): в LOBBY/FINISHED игрок удаляется из реестра (таймеры отменяются, resume-токен аннулируется), seat'ы сжимаются, `PLAYER_LEFT {reason:"kicked"}` отправляется исключённому и остальным, остальным — `LOBBY_UPDATED`; исключённому соединение разрывается через `KICK_DELAY_SECONDS`. В IN_GAME партия прерывается: `GAME_ABORTED {reason:"player_kicked", message:"Игрок исключён администратором. Партия отменена."}` оставшимся, исключённому — `PLAYER_LEFT {reason:"kicked"}`, комната возвращается в LOBBY (готовность сбрасывается, места сжимаются, владелец переназначается), затем `LOBBY_UPDATED`. Клиент исключённого получает сообщение «Вас исключили из лобби.» или «Вас исключили из игры.» (в зависимости от того, шла ли партия) и очищает resume-токен.

## 9. Безопасность и ограничения MVP

- ENet/UDP **не шифрует** трафик. Пригласительный пароль передаётся в `JOIN_REQUEST` и проверяется на сервере; это простая проверка доступа, а не криптографическая защита. Не используйте важные пароли. Для усиления в будущем — VPN (WireGuard) или DTLS/шифрование канала.
- Пароли (пригласительный и администратора) хранятся только в переменных окружения / файле окружения systemd или отдельном файле (не в Git, не в логах). В логах — только факт «пароль задан/не задан» (`invite_password=set|not_set`, `admin_password=set|not_set`), а также `admin=true|false` при входе. Пустой `SS_ADMIN_PASSWORD` полностью отключает админ-вход (`ADMIN_DISABLED`).
- Сервер: лимит входящих сообщений (32768 байт, проверяется до разбора RPC), проверка типов, глубины (8) и числа узлов (4096), лимит частоты `JOIN_REQUEST` по IP (`JOIN_RATE_MAX = 5` за `JOIN_RATE_WINDOW_SECONDS = 60`), отключение после 3 нарушений формата (с задержкой 0.5 с, чтобы `ERROR` доставлялся), таймаут подключения без JOIN (`JOIN_TIMEOUT_SECONDS = 10`), `max_clients = MAX_PLAYERS + 2 = 9` на уровне ENet.
- Сервер не принимает от клиента никаких данных о состоянии игры.
- Сервер слушает только один UDP-порт (по умолчанию 24500); административных портов нет.
