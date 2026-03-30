#!/bin/bash
# Обновление доверительного блока (State Sync) — всё в work, без папки docs
# Если в work/config задан STATE_SYNC_RPC — подставляется в config.toml в rpc_servers; если пусто — не трогаем
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
if [ -f "$WORK_DIR/config" ]; then
  . "$WORK_DIR/config"
fi
STATE_SYNC_RPC="${STATE_SYNC_RPC-https://node.decimalchain.com/rpc}"

CONFIG_FILE="/root/.decimal/daemon/config/config.toml"
DATA_DIR="/root/.decimal/daemon/data"

echo "=== Обновление доверительного блока ==="
echo "[1/7] Останавливаем сервис decimal..."
systemctl stop decimal || true
sleep 2

echo "[2/7] Получаем текущую высоту блока..."
LATEST_HEIGHT=$(curl -s https://node.decimalchain.com/rpc/status | jq -r '.result.sync_info.latest_block_height | tonumber')
if [ -z "$LATEST_HEIGHT" ] || [ "$LATEST_HEIGHT" -eq 0 ]; then
    echo "Не удалось получить latest_block_height. Проверьте подключение к RPC."
    exit 1
fi
TRUST_HEIGHT=$((LATEST_HEIGHT - 3000))
if [ "$TRUST_HEIGHT" -le 0 ]; then
    echo "trust_height не может быть <= 0. Текущая высота: $LATEST_HEIGHT"
    exit 1
fi
echo "Текущая высота: $LATEST_HEIGHT, доверенная: $TRUST_HEIGHT"

echo "[3/7] Получаем trust_hash..."
TRUST_HASH=$(curl -s "https://node.decimalchain.com/rpc/block?height=$TRUST_HEIGHT" | jq -r '.result.block_id.hash')
if [ -z "$TRUST_HASH" ] || [ "$TRUST_HASH" == "null" ]; then
    echo "Не удалось получить hash для блока $TRUST_HEIGHT."
    exit 1
fi
echo "trust_hash: $TRUST_HASH"

echo "[4/7] Обновляем config.toml..."
cp "$CONFIG_FILE" "$CONFIG_FILE.bak_$(date +%Y%m%d_%H%M%S)"
sed -i "s/^enable\s*=.*/enable = true/" "$CONFIG_FILE"
sed -i "s/^trust_height\s*=.*/trust_height = $TRUST_HEIGHT/" "$CONFIG_FILE"
sed -i "s/^trust_hash\s*=.*/trust_hash = \"$TRUST_HASH\"/" "$CONFIG_FILE"
sed -i "s/^trust_period\s*=.*/trust_period = \"336h0m0s\"/" "$CONFIG_FILE"
if [ -n "${STATE_SYNC_RPC}" ]; then
    # rpc_servers: подставляем через временный файл, чтобы не ломать sed длинной строкой и спецсимволами
    RPC_VAL="${STATE_SYNC_RPC},${STATE_SYNC_RPC}"
    if grep -q '^rpc_servers' "$CONFIG_FILE"; then
        sed -i "/^rpc_servers/d" "$CONFIG_FILE"
    fi
    # Вставляем после trust_period (или после enable), в секции [statesync]
    if grep -q '^trust_period' "$CONFIG_FILE"; then
        sed -i "/^trust_period/a rpc_servers = \"$RPC_VAL\"" "$CONFIG_FILE"
    else
        sed -i "/^enable = true/a rpc_servers = \"$RPC_VAL\"" "$CONFIG_FILE"
    fi
    echo "  rpc_servers задан из work/config (STATE_SYNC_RPC)"

    # NODE_ID с RPC и persistent_peers с доменом вместо IP
    RPC_STATUS="${STATE_SYNC_RPC%/}/status"
    HOST=$(echo "$STATE_SYNC_RPC" | sed -E 's|https?://([^:/]+).*|\1|')
    NODE_ID=$(curl -s "$RPC_STATUS" | jq -r '.result.node_info.id // empty')
    if [ -n "$NODE_ID" ] && [ -n "$HOST" ]; then
        CURRENT=$(grep '^persistent_peers' "$CONFIG_FILE" | sed -E 's/^[^=]*=\s*"([^"]*)".*/\1/')
        CURRENT_CLEAN=$(echo "$CURRENT" | sed -E "s/,?${NODE_ID}@[^,]+,?//g" | sed -E 's/^,|,$//g')
        if [ -n "$CURRENT_CLEAN" ]; then
            NEW_PEERS="${NODE_ID}@${HOST}:26656,${CURRENT_CLEAN}"
        else
            NEW_PEERS="${NODE_ID}@${HOST}:26656"
        fi
        # persistent_peers: замена через временный файл (значение может быть длинным)
        TMP_PEERS=$(mktemp)
        echo "persistent_peers = \"$NEW_PEERS\"" > "$TMP_PEERS"
        sed -i "/^persistent_peers/d" "$CONFIG_FILE"
        # Вставляем после seeds или в конец секции [p2p]; проще — после p2p или laddr
        if grep -q '^seeds' "$CONFIG_FILE"; then
            sed -i "/^seeds/r $TMP_PEERS" "$CONFIG_FILE"
        else
            sed -i "/^laddr = .*26656/r $TMP_PEERS" "$CONFIG_FILE"
        fi
        rm -f "$TMP_PEERS"
        echo "  persistent_peers обновлён: добавлен пир ${NODE_ID}@${HOST}:26656 (NODE_ID получен с RPC)"
    else
        echo "  Не удалось получить NODE_ID с $RPC_STATUS — persistent_peers не меняем."
    fi
else
    if ! grep -q "ba7606973a63e7b763997544c826b7c10e262b3b@194.87.11.13:26656" "$CONFIG_FILE"; then
        echo "  persistent_peers не содержит рекомендуемый пир. Задайте STATE_SYNC_RPC в work/config или обновите вручную."
    fi
fi

echo "[5/7] Удаляем старые данные..."
rm -rf "$DATA_DIR/application.db" \
       "$DATA_DIR/blockstore.db" \
       "$DATA_DIR/cs.wal" \
       "$DATA_DIR/evidence.db" \
       "$DATA_DIR/snapshots" \
       "$DATA_DIR/state.db" \
       "$DATA_DIR/tx_index.db"
echo "Удаление завершено."

echo "[6/7] Запускаем сервис decimal..."
systemctl start decimal
echo "[7/7] Ждём 10 секунд и показываем статус..."
sleep 10
systemctl status decimal --no-pager -l

echo "Готово. State Sync настроен на блок $TRUST_HEIGHT. Резервная копия конфига: $CONFIG_FILE.bak_*"
