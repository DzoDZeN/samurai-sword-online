# ADR 0007 — Boot-сцена, autoload'ы и транспорт `Net`

- Статус: принято
- Дата: 2026-12-24

## Контекст

Одному проекту нужно запускаться и как клиент, и как выделенный сервер, причём
без ручной сборки сцены и без зависимости от редактора. RPC-точки должны быть
доступны до создания игровых узлов и работать как на сервере, так и на клиенте.

## Решение

- **Main scene — `res://scenes/app/boot.tscn`** с `scripts/app/app_manager.gd`.
  В `_ready()`:
  - если `OS.has_feature("dedicated_server")` или в аргументах (обычных либо
    после `--`) есть `--server` → `change_scene_to_file("res://scenes/server/server_main.tscn")`;
  - иначе создаются дочерние узлы `Client` (`ClientController`) и `UI`
    (`UIManager`).
- **Autoload'ы** (`project.godot`):
  - `Settings` → `scripts/settings/settings_manager.gd` (локальные настройки
    клиента в `user://settings.cfg`; безопасен в headless — не применяет
    дисплейные параметры);
  - `Net` → `scripts/network/network_manager.gd` (единственная RPC-точка
    `/root/Net`).
- **Транспорт:** `EnetTransport` (`scripts/network/enet_transport.gd`) создаёт
  собственный `SceneMultiplayer`, отключает relay
  (`_mp.set_server_relay_enabled(false)`) и назначает его корню
  `tree.set_multiplayer(mp, ^"/root")`. Это исключает ошибки канала 0 при
  отключении клиента и гарантирует, что `_c2s`/`_s2c` на `Net` доступны без
  ручной настройки сцены.
- **Каналы:** `CHANNEL_COUNT = 8` передаётся явно в `create_server` /
  `create_client`; `RPC_C2S_CHANNEL = 0`, `RPC_S2C_CHANNEL = 1`; оба RPC
  `reliable`, `call_remote`; `_c2s` — `any_peer` (проверка отправителя на
  сервере), `_s2c` — `authority`. Сервер — peer id 1.
- **Отложенное отключение:** при `JOIN_REJECTED`, `TOO_MANY_VIOLATIONS` и
  иных «киках» сервер сначала отправляет reliable-конверт, затем отключает peer
  через `KICK_DELAY_SECONDS = 0.5` с (`_kick_if_kicked`), помечая его `kicked`
  и игнорируя дальнейшие сообщения. Без задержки клиент не успевал получить
  причину отказа/ошибки до разрыва ENet.
- **Приватность и валидация:** `Net` проверяет размер (`MAX_MESSAGE_BYTES`),
  глубину (`MAX_PAYLOAD_DEPTH`), число узлов (`MAX_DATA_NODES`), типы и
  `protocol_version` до передачи конверта наверх; отклонённые конверты
  учитываются как нарушения.

## Последствия

- Один и тот же `boot.tscn` обслуживает клиент, сервер в разработке и
  экспортированные сборки; режим сервера включается feature-тегом, а не
  отдельной main scene.
- `Net` можно тестировать изолированно (юнит/сетевые тесты, raw-RPC боты).
- Любое изменение RPC-каналов/сигнатур требует синхронного обновления
  `network_manager.gd`, `enet_transport.gd`, `network_protocol.gd` и
  `docs/network-protocol.md`.
