#!/usr/bin/env bash
# First launch provisions only the pinned local Core, never Ollama or a remote provider.
set -euo pipefail
umask 077
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
engine="$root/core_runtime/engine"
expected_bytes=1282439264
expected_sha=d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5
core_url='https://huggingface.co/ggml-org/Qwen3-1.7B-GGUF/resolve/main/Qwen3-1.7B-Q4_K_M.gguf?download=true'
model="$engine/aurorafox-core.gguf"
partial="$engine/.aurorafox-core.gguf.partial"
lock="$engine/.model-install.lock"
receipt="$engine/.verified-model.receipt"
prepare_only=0
source=''
while [[ $# -gt 0 ]]; do
    case "$1" in
      --prepare-core-only) prepare_only=1; shift ;;
      --model-file) [[ $# -ge 2 && -n "$2" ]] || { echo "Укажите путь к GGUF." >&2; exit 2; }; source="$2"; shift 2 ;;
      --) shift; break ;;
      *) break ;;
    esac
done
[[ -x "$root/TRENVOQ_AI.x86_64" && -x "$engine/llama-server" ]] || { echo "Не найдены приложение и локальный движок. Распакуйте пакет целиком." >&2; exit 2; }
valid_model() {
    [[ -f "$1" && ! -L "$1" ]] || return 1
    [[ "$(stat -c %s -- "$1")" == "$expected_bytes" && "$(head -c 4 -- "$1")" == GGUF ]] || return 1
    local actual
    actual="$(sha256sum <"$1")"
    [[ "${actual%% *}" == "$expected_sha" ]]
}
model_identity() {
    LC_ALL=C stat -c '%d:%i:%s:%y:%z' -- "$model"
}
remember_installed() {
    local identity tmp
    identity="$(model_identity)" || return 1
    tmp="$(mktemp "$engine/.verified-model.XXXXXX")" || return 1
    if ! printf '%s %s\n' "$expected_sha" "$identity" >"$tmp" || ! mv -T -- "$tmp" "$receipt"; then
        rm -f -- "$tmp"
        return 1
    fi
}
verify_installed() {
    [[ -f "$model" && ! -L "$model" ]] || return 1
    local identity previous
    identity="$(model_identity)" || return 1
    if [[ -f "$receipt" && ! -L "$receipt" && "$(stat -c %s -- "$receipt")" -lt 256 ]]; then
        IFS= read -r previous <"$receipt" || previous=''
        if [[ "$previous" == "$expected_sha $identity" ]]; then
            return 0
        fi
    fi
    valid_model "$model" || return 1
    # Ignore a failed memo write (e.g. read-only media); verify on next launch.
    if [[ "$(model_identity)" == "$identity" ]]; then
        remember_installed || true
        return 0
    fi
    return 1
}
install_locked() {
    if verify_installed; then
        return
    fi
    if [[ -e "$model" || -L "$model" ]]; then
        echo "Существующая модель не прошла проверку. Она оставлена без изменений." >&2
        return 2
    fi
    if [[ -n "$source" ]] && ! valid_model "$source"; then
        echo "Указанный GGUF не соответствует версии или контрольной сумме пакета." >&2
        return 2
    fi
    if [[ -L "$partial" || ( -e "$partial" && ! -f "$partial" ) ]]; then
        echo "Недопустимый файл временной загрузки." >&2
        return 2
    fi
    if [[ -e "$partial" ]] && ! valid_model "$partial" &&
        { [[ -n "$source" ]] || [[ "$(stat -c %s -- "$partial")" -ge "$expected_bytes" ]]; }; then
        rm -- "$partial"
    fi
    if ! valid_model "$partial"; then
        local have=0 needed space
        [[ ! -f "$partial" ]] || have="$(stat -c %s -- "$partial")"
        needed=$((expected_bytes - have))
        space="$(df -PB1 -- "$engine" | awk 'END{print $4}')"
        [[ "$space" =~ ^[0-9]+$ && "$space" -ge "$((needed + 33554432))" ]] ||
          { echo "Для установки локальной модели не хватает места на диске." >&2; return 2; }
        if [[ -n "$source" ]]; then
            cp -- "$source" "$partial"
        else
            command -v curl >/dev/null || { echo "Нужен curl или уже скачанный GGUF (параметр --model-file)." >&2; return 2; }
            echo "Первый запуск: загружаю 1,28 ГБ для локального ИИ. Потом он работает без интернета."
            curl --fail --location --proto '=https' --proto-redir '=https' --connect-timeout 20 --max-time 1800 \
                --max-filesize "$expected_bytes" --continue-at - --output "$partial" "$core_url" ||
              { echo "Загрузка не завершилась. Запустите ещё раз для продолжения или передайте проверенный GGUF." >&2; return 2; }
        fi
    fi
    if ! valid_model "$partial"; then
        echo "Размер или контрольная сумма загрузки не совпали. Модель не установлена." >&2
        return 2
    fi
    mv -T -- "$partial" "$model"
    remember_installed || true
}
if [[ ! -f "$model" ]]; then
    command -v flock >/dev/null || { echo "Нужен flock для безопасной установки локальной модели." >&2; exit 2; }
    [[ ! -L "$lock" && ( ! -e "$lock" || -f "$lock" ) ]] || { echo "Недопустимый файл блокировки." >&2; exit 2; }
    (
      flock -x -w 15 9 || { echo "Подготовка модели уже запущена в другом окне." >&2; exit 2; }
      install_locked
    ) 9>>"$lock"
elif ! verify_installed; then
    echo "Существующая модель не прошла проверку. Она оставлена без изменений." >&2
    exit 2
fi
echo "Локальный ИИ: модель установлена и проверена."
[[ $prepare_only -eq 1 ]] || exec "$root/TRENVOQ_AI.x86_64" "$@"
