# ADR 0004 — Command-based GameCore

- Статус: принято
- Дата: 2026-12-24

## Контекст

Правила Samurai Sword насыщены интерактивными эффектами (Parry, Battle Cry,
Jujutsu, Bushido, Ieyasu, Geisha и др.), требуют строгой валидации до изменения
состояния и должны быть воспроизводимы в unit-тестах без сети и UI.

## Решение

- `scripts/game/**` — чистая библиотека правил без сети, UI и `class_name`.
  Единственный публичный фасад — `scripts/game/rules/game_engine.gd`:
  - `static func start_game(players: Array, rng: RandomNumberGenerator) -> Dictionary`
    → `{state, events, ok, code}`;
  - `static func apply_action(state, player_id: int, action: Dictionary, rng) -> ActionResult`
    → `{success, code, message, events, revision, finished, result}`;
  - `static func get_pending_options(state, player_id) -> Array`.
- **Валидация до мутации:** при ошибке `apply_action` не меняет `state` и не
  увеличивает `revision`; при успехе `state.revision += 1`, новые события
  добавляются в `state.event_log` и возвращаются в `events`.
- **Команды как словари** (`play_card`, `use_ability`, `end_turn`,
  `discard_card`, `respond`) с проверкой структуры `action_parser.gd`; сервер
  преобразует типы сообщений протокола в `action` и вызывает `apply_action`.
- **Интерактивные эффекты — через `state.pending`**: движок приостанавливает
  разрешение и ждёт `RESPOND` только от `pending.actor_id`; ответы Battle Cry /
  Jujutsu идут последовательно по часовой стрелке.
- **Данные отдельно от логики:** все карты, персонажи, роли, множители и
  тексты — в `scripts/game/core/card_catalog.gd`; правила — в
  `rules/game_rules.gd`, `effects/card_effects.gd`, `victory/victory_system.gd`.
- **Детерминизм:** весь RNG передаётся снаружи (`RandomNumberGenerator`), в
  тестах и на сервере может задаваться seed (`SS_SEED`/`--seed=`), что даёт
  воспроизводимые раздачи и партии.
- **Источник истины по правилам** — `docs/game-rules.md`. Всё, чего в нём не
  было, сначала фиксируется там с пометкой `[И]`, затем реализуется.
- Автоматические переходы (конец хода, авто-добор, переход Discard → следующий
  ход, автозавершение партии, добор Ushiwaka/Tomoe) выполняются внутри одного
  вызова `apply_action`/`start_game`, а все порождённые события возвращаются
  в одном ответе.

## Последствия

- Правила тестируются тысячами проверок headless-скриптами (`tests/unit/*`,
  включая случайные разыгровки и stress-тесты) без запуска сервера.
- Сервер не содержит логики правил: `GameServerController` отвечает только за
  ревизии, дедупликацию, рассылку view/событий.
- Изменение правил всегда сопровождается unit-тестом и обновлением
  `docs/game-rules.md` (при необходимости — `network-protocol.md`).
