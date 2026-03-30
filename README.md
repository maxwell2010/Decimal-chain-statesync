# Запуск скрипта обновления доверительного блока (State Sync)

## Что делает скрипт

Скрипт автоматически:

1. Останавливает сервис `decimal`.
2. Получает текущую высоту сети с `https://node.decimalchain.com/rpc/status`.
3. Считает `trust_height` как `latest_block_height - 3000`.
4. Получает `trust_hash` для `trust_height`.
5. Обновляет `config.toml` (`statesync` и при необходимости `persistent_peers`).
6. Удаляет старые базы данных ноды.
7. Запускает сервис `decimal` и показывает статус.

Важно: скрипт удаляет данные из `/root/.decimal/daemon/data` (`application.db`, `blockstore.db`, `state.db` и др.).

## Требования

- Linux-сервер с `systemd`.
- Установленные утилиты: `bash`, `curl`, `jq`, `sed`.
- Доступ к сервису `decimal` через `systemctl`.
- Права root (или запуск через `sudo`).

## Подготовка

1. Сохраните скрипт в файл, например:
   - `/root/work/scripts/update_statesync.sh`
2. Сделайте файл исполняемым:

```bash
chmod +x /root/work/scripts/update_statesync.sh
```

3. Опционально задайте RPC в `/root/work/config`:

```bash
STATE_SYNC_RPC="https://your-rpc.example.com:26657"
```

Если `STATE_SYNC_RPC` не задан, скрипт не меняет `rpc_servers` и не сможет автоматически подставить `NODE_ID` для `persistent_peers`.

## Запуск

```bash
bash /root/work/scripts/update_statesync.sh
```

или:

```bash
/root/work/scripts/update_statesync.sh
```

## Что проверить после запуска

1. Статус сервиса:

```bash
systemctl status decimal --no-pager -l
```

2. Что в `config.toml` обновились поля:
   - `enable = true`
   - `trust_height = ...`
   - `trust_hash = "..."`
   - `trust_period = "336h0m0s"`
   - `rpc_servers = "...,..."` (если задан `STATE_SYNC_RPC`)

3. Что нода начала синхронизацию:

```bash
journalctl -u decimal -f
```

## Резервная копия конфига

Перед изменениями создается backup:

- `/root/.decimal/daemon/config/config.toml.bak_YYYYMMDD_HHMMSS`

Если нужно откатить конфиг:

```bash
cp /root/.decimal/daemon/config/config.toml.bak_YYYYMMDD_HHMMSS /root/.decimal/daemon/config/config.toml
systemctl restart decimal
```

## Частые проблемы

- `Не удалось получить latest_block_height`:
  Проверьте доступ к `https://node.decimalchain.com/rpc/status` и наличие `jq`.
- `Не удалось получить hash`:
  Повторите запуск через 1-2 минуты.
- `trust_height <= 0`:
  Высота сети слишком мала для расчета `-3000`.
- Сервис не запускается:
  Проверьте логи `journalctl -u decimal -n 200 --no-pager`.
