#!/data/data/com.termux/files/usr/bin/sh
# Автозапуск сервера RockArea при загрузке телефона (через Termux:Boot).
# Копируется в ~/.termux/boot/start_rockarea.sh
termux-wake-lock 2>/dev/null

export HOME=/data/data/com.termux/files/home
export PREFIX=/data/data/com.termux/files/usr
export PATH=$PREFIX/bin:/system/bin:/system/xbin
export TMPDIR=$PREFIX/tmp
export LANG=en_US.UTF-8

cd "$HOME/rockarea-server" || exit 1
exec "$PREFIX/bin/python" "$HOME/rockarea-server/rockarea_server.py" \
  --host 0.0.0.0 --port 8080 \
  --db "$HOME/rockarea-server/rockarea.db" >> "$HOME/rockarea-server.log" 2>&1
