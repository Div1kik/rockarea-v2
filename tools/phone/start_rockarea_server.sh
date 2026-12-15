#!/data/data/com.termux/files/usr/bin/sh
# Запуск сервера RockArea в Termux (на телефоне).
# Можно запускать вручную или положить копию в ~/.termux/boot/ для автозапуска (Termux:Boot).

command -v termux-wake-lock >/dev/null 2>&1 && termux-wake-lock

DIR="$HOME/rockarea-server"
if [ ! -f "$DIR/rockarea_server.py" ]; then
  DIR="/sdcard/Download/rockarea-server"
fi

if [ ! -f "$DIR/rockarea_server.py" ]; then
  echo "Не найден rockarea_server.py ни в ~/rockarea-server, ни в /sdcard/Download/rockarea-server" >&2
  exit 1
fi

mkdir -p "$HOME/.rockarea"
LOG="$HOME/rockarea-server.log"
cd "$DIR" || exit 1

echo "=== $(date '+%Y-%m-%d %H:%M:%S') Запуск RockArea server из $DIR ===" >> "$LOG"
exec python "$DIR/rockarea_server.py" --host 0.0.0.0 --port 8080 --db "$HOME/.rockarea/rockarea.db" >> "$LOG" 2>&1
