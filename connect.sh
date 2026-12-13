#!/usr/bin/env bash
# Подключение ноутбука (Mac или Linux) к серверу разработки MORФEUS (dev-vibe).
#
# Запуск — строкой из сообщения администратора:
#   /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/morfeus-team/connect/main/connect.sh)" -- <устройство> <логин-github>
#
# Что делает (повторный запуск безопасен: сделанное пропускается):
#   1. SSH-ключ ~/.ssh/id_ed25519_dev_vibe и запись «Host dev-vibe» в ~/.ssh/config;
#   2. публичный ключ — в буфер обмена, открывает страницу GitHub для его добавления и ждёт,
#      пока ключ появится в аккаунте (сервер берёт ключи оттуда);
#   3. ждёт, пока сервер пустит (до пары минут);
#   4. на сервере — первичная настройка: вход в GitHub по коду (код копируется, страница
#      открывается сама), набор morfeus, регистрация.
# Секретов в скрипте нет. Закрытый ключ остаётся только на этом компьютере.
set -euo pipefail

NAME="${1:-}"; LOGIN="${2:-}"; HOST="${3:-134.122.61.217}"
KEY="$HOME/.ssh/id_ed25519_dev_vibe"
CONF="$HOME/.ssh/config"
START="# >>> dev-vibe >>>"
END="# <<< dev-vibe <<<"

say()  { printf '\n== %s\n' "$*"; }
die()  { printf '\nОШИБКА: %s\n' "$*" >&2; exit 1; }
copy() { if command -v pbcopy >/dev/null; then pbcopy; elif command -v xclip >/dev/null; then xclip -selection clipboard; elif command -v wl-copy >/dev/null; then wl-copy; else return 1; fi; }
browse() { if command -v open >/dev/null; then open "$1"; elif command -v xdg-open >/dev/null; then xdg-open "$1" >/dev/null 2>&1; else return 1; fi; }

[[ "$NAME" =~ ^[a-z][a-z0-9-]{0,19}$ ]] || die "нужно имя устройства из сообщения администратора (латиница в нижнем регистре)."
[[ "$LOGIN" =~ ^[A-Za-z0-9-]{1,39}$ ]] || die "нужен логин GitHub из сообщения администратора."
command -v ssh >/dev/null && command -v ssh-keygen >/dev/null || die "нет ssh. На Linux поставьте пакет openssh-client."
command -v curl >/dev/null || die "нет curl."

# 1. ключ и запись в ~/.ssh/config
say "1/4 Ключ для входа на сервер"
mkdir -p "$HOME/.ssh"; chmod 700 "$HOME/.ssh"
if [ -f "$KEY" ]; then
  echo "Ключ уже есть: $KEY"
else
  ssh-keygen -q -t ed25519 -N "" -f "$KEY" -C "dev-vibe-$NAME"
  echo "Ключ создан: $KEY (закрытая часть остаётся только на этом компьютере)"
fi
touch "$CONF"; chmod 600 "$CONF"
tmp="$(mktemp)"
awk -v s="$START" -v e="$END" '$0==s{skip=1;next} $0==e{skip=0;next} !skip' "$CONF" > "$tmp"
{
  cat "$tmp"
  echo "$START"
  echo "Host dev-vibe"
  echo "    HostName $HOST"
  echo "    User dev-$NAME"
  echo "    IdentityFile $KEY"
  echo "    IdentitiesOnly yes"
  echo "    StrictHostKeyChecking accept-new"
  echo "    ServerAliveInterval 30"
  if [ "$(uname)" = "Darwin" ]; then echo "    UseKeychain yes"; echo "    AddKeysToAgent yes"; fi
  echo "$END"
} > "$CONF"
rm -f "$tmp"
echo "Сервер записан в $CONF как dev-vibe (пользователь dev-$NAME)."
[ "${MORFEUS_CONNECT_DRYRUN:-}" = "1" ] && { echo "DRYRUN: дальше не иду."; exit 0; }

# 2. ключ в аккаунте GitHub
say "2/4 Ключ в GitHub ($LOGIN)"
PUB="$(awk '{print $1" "$2}' "$KEY.pub")"
on_github() { curl -fsS --max-time 15 "https://github.com/$LOGIN.keys" 2>/dev/null | grep -qF "$PUB"; }
if on_github; then
  echo "Ключ уже добавлен в github.com/$LOGIN."
else
  if copy < "$KEY.pub"; then copied="ключ уже скопирован — вставьте его (Cmd+V / Ctrl+V)"; else copied="ключ — строка ниже"; fi
  echo "Сейчас откроется GitHub. Войдите в аккаунт $LOGIN, если попросит, и:"
  echo "  - Title: dev-vibe"
  echo "  - Key: $copied"
  echo "  - нажмите Add SSH key (GitHub может спросить пароль или код — это нормально)."
  [ "${copied#ключ уже}" = "$copied" ] && { echo; cat "$KEY.pub"; }
  sleep 2
  browse "https://github.com/settings/ssh/new" || echo "Откройте вручную: https://github.com/settings/ssh/new"
  printf 'Жду, пока ключ появится в GitHub'
  for _ in $(seq 1 180); do
    on_github && break
    printf '.'; sleep 5
  done
  echo
  on_github || die "за 15 минут ключ в github.com/$LOGIN не появился. Добавьте его и запустите эту же команду ещё раз."
  echo "Ключ в GitHub есть."
fi

# 3. сервер забирает ключи с GitHub раз в минуту. Пробуем редко: частые неудачные входы
#    сервер считает подбором и блокирует адрес на 30 минут.
say "3/4 Жду, пока сервер пустит"
ok=""
for i in 1 2 3 4 5 6; do
  if ssh -o BatchMode=yes -o ConnectTimeout=15 dev-vibe true 2>/dev/null; then ok=1; break; fi
  [ "$i" -eq 1 ] && echo "Сервер ещё не подхватил ключ, проверяю раз в 30 секунд (до 3 минут)…"
  sleep 30
done
[ -n "$ok" ] || die "сервер не пускает. Подождите 5 минут и запустите эту же команду ещё раз; если снова так — пришлите скриншот администратору."
echo "Сервер пускает."

# 4. первичная настройка на сервере. Код входа в GitHub копируем и открываем страницу сами.
say "4/4 Настройка на сервере"
opened=""
set +e
ssh -t dev-vibe dev-vibe-init | while IFS= read -r line; do
  line="${line%$'\r'}"
  printf '%s\n' "$line"
  if [ -z "$opened" ] && [[ "$line" =~ code:[[:space:]]*([A-Z0-9]{4}-[A-Z0-9]{4}) ]]; then
    code="${BASH_REMATCH[1]}"
    printf '%s' "$code" | copy && echo ">>> Код $code скопирован. Открываю страницу GitHub: вставьте код и подтвердите (аккаунт $LOGIN)."
    browse "https://github.com/login/device" || echo ">>> Откройте https://github.com/login/device и введите код $code."
    opened=1
  fi
done
rc="${PIPESTATUS[0]}"
set -e
[ "$rc" -eq 0 ] || die "настройка на сервере не закончилась (причина выше). Запустите эту же команду ещё раз — сделанное пропустится."

cat <<EOF

Готово: ноутбук подключён к серверу разработки.

Осталось в приложении ChatGPT (режим Codex):
  - Settings -> Coding -> Connections -> SSH -> Add -> отметить dev-vibe -> Add (статус Connected);
  - Work -> Choose project -> New project -> папка на dev-vibe: /home/dev-$NAME/morfeus-services
    -> Use folder -> Create project -> Trust folder.
Дальше любая задача — новый чат в этом проекте.
EOF
