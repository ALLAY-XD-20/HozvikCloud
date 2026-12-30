#!/usr/bin/env bash
# HOZVIKCLOUD — Zero-SFTP Google Drive Backup & VPS Migration
# For Pterodactyl Panel (github.com/pterodactyl/panel) + Wings (github.com/pterodactyl/wings)
# HozvikCloud — by Pawan Kumar (Its2Pawan) — https://www.its2pawan.online
set -u
VERSION="3.0.1"

# ---------- Config (override via /etc/hozvikcloud.conf or env) ----------
PANEL_DIR="${PANEL_DIR:-/var/www/pterodactyl}"
WINGS_DIR="${WINGS_DIR:-/etc/pterodactyl}"
WINGS_DATA="${WINGS_DATA:-/var/lib/pterodactyl}"
RCLONE_REMOTE="${RCLONE_REMOTE:-gdrive}"
DRIVE_FOLDER="${DRIVE_FOLDER:-Panelbackup}"
NODE_NAME="${NODE_NAME:-$(hostname)}"
AUTO_HOURS="${AUTO_HOURS:-6}"
KEEP="${KEEP:-5}"
CONF="/etc/hozvikcloud.conf"
[ -f "$CONF" ] && . "$CONF"
WORK="/tmp/hozvikcloud"; mkdir -p "$WORK"
TS="$(date +%Y%m%d-%H%M%S)"

# ---------- Colours ----------
C='[1;31m'; P='[1;91m'; G='[1;32m'; Y='[1;33m'; R='[1;31m'; D='[2;31m'; N='[0m'; BG=''; BLOOD='[1;91m'
read_tty(){ if (exec 3</dev/tty) 2>/dev/null; then read -r "$1" </dev/tty; else read -r "$1"; fi; }
say(){ printf "%b\n" "$*"; }
need_root(){ [ "$(id -u)" = 0 ] || { say "${R}Run as root: sudo bash $0${N}"; exit 1; }; }
have(){ command -v "$1" >/dev/null 2>&1; }

install_rclone(){
  have rclone && return 0
  say "${Y}Installing rclone...${N}"
  curl -fsSL https://rclone.org/install.sh | bash || { say "${R}rclone install failed${N}"; return 1; }
}
drive_ok(){ rclone lsd "${RCLONE_REMOTE}:" >/dev/null 2>&1; }

db_dump(){
  # Panel .env se DB creds padho, mysqldump lo (password file me, argv me nahi)
  local env="$PANEL_DIR/.env"; [ -f "$env" ] || return 0
  local host db user pass
  host=$(grep -E '^DB_HOST=' "$env"|cut -d= -f2-); db=$(grep -E '^DB_DATABASE=' "$env"|cut -d= -f2-)
  user=$(grep -E '^DB_USERNAME=' "$env"|cut -d= -f2-); pass=$(grep -E '^DB_PASSWORD=' "$env"|cut -d= -f2-)
  [ -n "$db" ] && have mysqldump || return 0
  local cnf="$WORK/.my.cnf"; printf '[client]\nhost=%s\nuser=%s\npassword=%s\n' "${host:-127.0.0.1}" "$user" "$pass" > "$cnf"; chmod 600 "$cnf"
  mysqldump --defaults-extra-file="$cnf" --single-transaction "$db" > "$WORK/panel-db.sql" 2>/dev/null
  rm -f "$cnf"
}

backup_panel(){
  need_root; install_rclone || return 1
  [ -d "$PANEL_DIR" ] || { say "${R}Panel not found: $PANEL_DIR${N}"; return 1; }
  say "${C}Backing up Panel...${N}"; db_dump
  local f="$WORK/panel-$TS.tar.gz"
  tar -czf "$f" -C / "${PANEL_DIR#/}" ${WORK#/}/panel-db.sql 2>/dev/null || tar -czf "$f" -C / "${PANEL_DIR#/}"
  rclone copy "$f" "${RCLONE_REMOTE}:${DRIVE_FOLDER}/Panel/" --progress && say "${G}Panel backup uploaded: panel-$TS.tar.gz${N}"
  prune "${DRIVE_FOLDER}/Panel"
}
backup_wings(){
  need_root; install_rclone || return 1
  [ -d "$WINGS_DIR" ] || { say "${R}Wings config not found: $WINGS_DIR${N}"; return 1; }
  say "${C}Backing up Wings / Node...${N}"
  local f="$WORK/wings-$NODE_NAME-$TS.tar.gz"
  tar -czf "$f" -C / "${WINGS_DIR#/}" "${WINGS_DATA#/}/volumes" 2>/dev/null || tar -czf "$f" -C / "${WINGS_DIR#/}"
  rclone copy "$f" "${RCLONE_REMOTE}:${DRIVE_FOLDER}/node1/$NODE_NAME/" --progress && say "${G}Wings backup uploaded: wings-$NODE_NAME-$TS.tar.gz${N}"
  prune "${DRIVE_FOLDER}/node1/$NODE_NAME"
}
prune(){ # purane backups rakho sirf KEEP
  rclone lsf "${RCLONE_REMOTE}:$1" --files-only 2>/dev/null | sort | head -n "-$KEEP" | while read_tty old; do
    [ -n "$old" ] && rclone deletefile "${RCLONE_REMOTE}:$1/$old" && say "${D}Pruned old: $old${N}"; done
}
restore_one(){ # $1 = drive path label, $2 = extract note
  need_root; install_rclone || return 1
  say "${C}Available backups in $1:${N}"
  rclone lsf "${RCLONE_REMOTE}:$1" --files-only | sort
  printf "File name to restore (blank = latest): "; read_tty pick
  [ -z "$pick" ] && pick=$(rclone lsf "${RCLONE_REMOTE}:$1" --files-only | sort | tail -1)
  [ -n "$pick" ] || { say "${R}No backup found${N}"; return 1; }
  printf "${Y}Restore %s ? This overwrites current files. Type YES: ${N}" "$pick"; read_tty ok
  [ "$ok" = "YES" ] || { say "Cancelled."; return 0; }
  rclone copy "${RCLONE_REMOTE}:$1/$pick" "$WORK/" --progress
  tar -xzf "$WORK/$pick" -C /
  say "${G}Restored $pick — $2${N}"
}
auto_backup_cron(){
  need_root; install_rclone || return 1
  local self; self="$(readlink -f "$0")"; cp "$self" /usr/local/bin/hozvikcloud; chmod +x /usr/local/bin/hozvikcloud
  ( crontab -l 2>/dev/null | grep -v hozvikcloud; echo "0 */$AUTO_HOURS * * * /usr/local/bin/hozvikcloud --both >> /var/log/hozvikcloud.log 2>&1" ) | crontab -
  say "${G}Auto backup ON: every ${AUTO_HOURS}h (cron)${N}"
  say "${C}Instant test run background me chal raha hai (menu 11 se dekho)${N}"
}
rclone_config(){
  install_rclone || return 1
  say "${C}Google Drive setup: remote name rakho '${RCLONE_REMOTE}'${N}"
  say "Headless VPS par: apne PC par 'rclone authorize drive' chalao, token yahan paste karo."
  rclone config </dev/tty
  printf "Drive folder [%s]: " "$DRIVE_FOLDER"; read_tty v; [ -n "$v" ] && DRIVE_FOLDER="$v"
  cat > "$CONF" <<EOF
RCLONE_REMOTE="$RCLONE_REMOTE"
DRIVE_FOLDER="$DRIVE_FOLDER"
PANEL_DIR="$PANEL_DIR"
WINGS_DIR="$WINGS_DIR"
WINGS_DATA="$WINGS_DATA"
AUTO_HOURS="$AUTO_HOURS"
KEEP="$KEEP"
EOF
  rclone mkdir "${RCLONE_REMOTE}:${DRIVE_FOLDER}/Panel" 2>/dev/null
  rclone mkdir "${RCLONE_REMOTE}:${DRIVE_FOLDER}/node1/$NODE_NAME" 2>/dev/null
  say "${G}Saved $CONF — layout: ${RCLONE_REMOTE}:${DRIVE_FOLDER}/Panel + /node1/$NODE_NAME${N}"
}
remove_all(){
  printf "${R}Remove auto-backup cron + rclone config from THIS VPS? Type YES: ${N}"; read_tty ok
  [ "$ok" = "YES" ] || { say "Cancelled."; return 0; }
  crontab -l 2>/dev/null | grep -v hozvikcloud | crontab -
  rm -f /usr/local/bin/hozvikcloud "$CONF"
  say "${G}Cron + config removed. Drive backups untouched.${N}"
}
status(){
  say "${C}Backup Status${N}"
  say "Panel:  ${RCLONE_REMOTE}:${DRIVE_FOLDER}/Panel"; rclone lsf "${RCLONE_REMOTE}:${DRIVE_FOLDER}/Panel" 2>/dev/null | sort | tail -3
  say "Wings:  ${RCLONE_REMOTE}:${DRIVE_FOLDER}/node1/$NODE_NAME"; rclone lsf "${RCLONE_REMOTE}:${DRIVE_FOLDER}/node1/$NODE_NAME" 2>/dev/null | sort | tail -3
  say "Cron:"; crontab -l 2>/dev/null | grep hozvikcloud || say "  auto backup OFF"
  say "Free disk: $(df -h / | awk 'NR==2{print $4}')  IP: $(hostname -I | awk '{print $1}')"
}


install_panel(){ need_root; say "${C}Installing Pterodactyl Panel via pterodactyl-installer.se ...${N}"
  bash <(curl -s https://pterodactyl-installer.se) </dev/tty || bash <(curl -sSL https://pterodactyl-installer.se) </dev/tty; }
install_wings(){ need_root; say "${C}Installing Wings via pterodactyl-installer.se (choose Wings in menu)...${N}"
  bash <(curl -s https://pterodactyl-installer.se) </dev/tty || bash <(curl -sSL https://pterodactyl-installer.se) </dev/tty; }
install_both(){ install_panel; install_wings; }


LOG_DIR="/var/log/hozvikcloud"; PID_DIR="/run/hozvikcloud"
run_bg(){ # $1 name, rest command — background me chalao, CLI free rakho
  local name="$1"; shift; mkdir -p "$LOG_DIR" "$PID_DIR" 2>/dev/null || { LOG_DIR="$WORK/logs"; PID_DIR="$WORK/pids"; mkdir -p "$LOG_DIR" "$PID_DIR"; }
  nohup "$@" >> "$LOG_DIR/$name.log" 2>&1 & echo $! > "$PID_DIR/$name.pid"
  say "${G}▶ $name background me start (PID $!) — log: $LOG_DIR/$name.log${N}"; }
jobs_status(){ say "${C}Background jobs:${N}"; for f in "$PID_DIR"/*.pid; do [ -e "$f" ] || { say "  koi job nahi"; break; }
  local n=$(basename "$f" .pid) pid=$(cat "$f"); kill -0 "$pid" 2>/dev/null && say "  🩸 $n RUNNING pid=$pid" || say "  ✓ $n done"; done
  say "${D}Logs: tail -f $LOG_DIR/*.log${N}"; }
ask(){ # $1 prompt $2 default -> REPLY
  printf "${P}%s [%s]: ${N}" "$1" "$2"; read_tty v; REPLY="${v:-$2}"; }
setup_inputs(){ # saare inputs CLI se lo
  ask "Panel dir" "$PANEL_DIR"; PANEL_DIR="$REPLY"
  ask "Wings config dir" "$WINGS_DIR"; WINGS_DIR="$REPLY"
  ask "Wings data dir" "$WINGS_DATA"; WINGS_DATA="$REPLY"
  ask "Rclone remote" "$RCLONE_REMOTE"; RCLONE_REMOTE="$REPLY"
  ask "Drive folder" "$DRIVE_FOLDER"; DRIVE_FOLDER="$REPLY"
  ask "Node name" "$NODE_NAME"; NODE_NAME="$REPLY"
  ask "Auto backup hours" "$AUTO_HOURS"; AUTO_HOURS="$REPLY"
  ask "Keep last backups" "$KEEP"; KEEP="$REPLY"
  say "${G}Inputs set: panel=$PANEL_DIR wings=$WINGS_DIR drive=${RCLONE_REMOTE}:${DRIVE_FOLDER} node=$NODE_NAME auto=${AUTO_HOURS}h keep=$KEEP${N}"; }


doctor(){ say "${C}🩸 HOZVIKCLOUD Doctor${N}"
  for c in curl tar rclone mysqldump systemctl crontab; do have $c && say "  ✓ $c" || say "  ✗ $c missing"; done
  [ -d "$PANEL_DIR" ] && say "  ✓ Panel dir $PANEL_DIR" || say "  ✗ Panel dir nahi: $PANEL_DIR"
  [ -d "$WINGS_DIR" ] && say "  ✓ Wings dir $WINGS_DIR" || say "  ✗ Wings dir nahi: $WINGS_DIR"
  drive_ok && say "  ✓ Google Drive connected (${RCLONE_REMOTE}:)" || say "  ✗ Drive connect nahi — menu 5 chalao"
  systemctl is-active --quiet wings 2>/dev/null && say "  ✓ Wings service running" || say "  • Wings service check nahi hua"
  say "  Disk free: $(df -h /|awk 'NR==2{print $4}')  RAM: $(free -h 2>/dev/null|awk 'NR==2{print $7" free / "$2}')"; }
show_logs(){ ls -t /var/log/hozvikcloud/*.log 2>/dev/null | head -5 | while read_tty f; do say "${C}== $f ==${N}"; tail -20 "$f"; done; }
show_config(){ say "panel=$PANEL_DIR wings=$WINGS_DIR data=$WINGS_DATA drive=${RCLONE_REMOTE}:${DRIVE_FOLDER} node=$NODE_NAME auto=${AUTO_HOURS}h keep=$KEEP version=$VERSION"; }


ptero_animation(){ # 🦖 pterodactyl udta hua intro
  [ -t 1 ] || return 0
  local frames=(
"        __\n   \\   /  \\   /\n    \\_/    \\_/\n      \\  🩸  /\n       \\____/"
"        __\n  \\    /  \\    /\n   \\__/    \\__/\n      \\  🩸  /\n       \\____/"
"        __\n \\     /  \\     /\n  \\___/    \\___/\n      \\  🩸  /\n       \\____/"
"        __\n   \\   /  \\   /\n    \\_/    \\_/\n      \\  🩸  /\n       \\____/")
  local i bar=""
  for i in 1 2 3 4 5 6 7 8; do
    clear; printf "${BLOOD}%b${N}\n" "${frames[$((i%4))]}"
    bar="${bar}█"; printf "${R}  HOZVIKCLOUD loading [%-8s]${N}\n" "$bar"; sleep 0.18
  done
  clear
}

banner(){
  clear
  printf '[38;2;255;45;85m  ██╗  ██╗ ██████╗ ███████╗██╗   ██╗██╗██╗  ██╗[0m
'
  printf '[38;2;255;80;80m  ██║  ██║██╔═══██╗╚══███╔╝██║   ██║██║██║ ██╔╝[0m
'
  printf '[38;2;255;110;70m  ███████║██║   ██║  ███╔╝ ██║   ██║██║█████╔╝ [0m
'
  printf '[38;2;255;140;60m  ██╔══██║██║   ██║ ███╔╝  ╚██╗ ██╔╝██║██╔═██╗ [0m
'
  printf '[38;2;255;170;50m  ██║  ██║╚██████╔╝███████╗ ╚████╔╝ ██║██║  ██╗[0m
'
  printf '[38;2;0;200;255m   ██████╗██╗      ██████╗ ██╗   ██╗██████╗  [0m
'
  printf '[38;2;0;170;255m  ██╔════╝██║     ██╔═══██╗██║   ██║██╔══██╗ [0m
'
  printf '[38;2;80;140;255m  ██║     ██║     ██║   ██║██║   ██║██║  ██║ [0m
'
  printf '[38;2;140;110;255m  ╚██████╗███████╗╚██████╔╝╚██████╔╝██████╔╝ [0m
'
  printf '[2m  Pterodactyl Panel + Wings • Drive Backup • v%s[0m
' "$VERSION"
  printf '[38;2;0;200;255m  ╭──────────────────────────────────────────────────╮[0m
'
  printf '  │ [32m●[0m Panel   [32m●[0m Wings   [36m%s:[0m Auto %sh   Free %s │
' "$RCLONE_REMOTE" "$AUTO_HOURS" "$(df -h /|awk 'NR==2{print $4}')"
  printf '[38;2;0;200;255m  ├──────────────────────────────────────────────────┤[0m
'
  printf '  │  [1;31mBACKUP[0m                                          │
'
  printf '  │   [1] Panel Only       [2] Wings / Node Only     │
'
  printf '  │   [3] Both (2 Files)   [4] Auto Backup (%sh)      │
' "$AUTO_HOURS"
  printf '  │   [5] Google Drive     [7] Backup Status         │
'
  printf '  │  [1;36mINSTALL[0m                                         │
'
  printf '  │   [8] Install Panel    [9] Install Wings         │
'
  printf '  │  [10] Install Both    [11] Background Jobs       │
'
  printf '  │  [12] Setup Inputs     [6] Remove Backup         │
'
  printf '  │   [0] Exit                                       │
'
  printf '[38;2;0;200;255m  ╰──────────────────────────────────────────────────╯[0m
'
}


# ---------- Single-file self install ----------
if [ "${1:-}" = "--install-self" ]; then
  [ "$(id -u)" = 0 ] || { echo "Run as root: sudo bash $0 --install-self"; exit 1; }
  [ -f "$0" ] && cp "$(readlink -f "$0")" /usr/local/bin/hozvikcloud || curl -fsSL -o /usr/local/bin/hozvikcloud https://hozvikcloud.vercel.app/hozvikcloud.sh && chmod +x /usr/local/bin/hozvikcloud
  echo "HOZVIKCLOUD installed — run: hozvikcloud"; exit 0
fi

# ---------- CLI flags (cron / agents) ----------
case "${1:-}" in
  --panel) backup_panel; exit $? ;;
  --wings) backup_wings; exit $? ;;
  --both)  backup_panel; backup_wings; exit $? ;;
  --status) status; exit 0 ;;
  --install-panel) install_panel; exit $? ;;
  --install-wings) install_wings; exit $? ;;
  --install-both) install_both; exit $? ;;
  --doctor) doctor; exit 0 ;;
  --logs) show_logs; exit 0 ;;
  --config) show_config; exit 0 ;;
  --version|-v) say "hozvikcloud $VERSION"; exit 0 ;;
  --help|-h) say "HOZVIKCLOUD CLI v$VERSION — Pterodactyl Panel + Wings hub"
  say "Usage: hozvikcloud [command]"
  say "  (no command)        menu kholo (blood look)"
  say "  --panel             Panel backup Google Drive par"
  say "  --wings             Wings backup Google Drive par"
  say "  --both              dono backup (2 files)"
  say "  --status            backup + background jobs status"
  say "  --install-panel     Panel install (pterodactyl-installer.se)"
  say "  --install-wings     Wings install"
  say "  --install-both      dono install"
  say "  --install-self      CLI ko /usr/local/bin me install"
  say "  --doctor            health check (panel/wings/drive/disk)"
  say "  --logs              background job logs"
  say "  --config            current settings"
  say "  --version           version dekho"; exit 0 ;;
esac

ptero_animation
while true; do
  banner
  printf "${P}[HOZVIKCLOUD]${N}-[SELECT 0-12]\n> "; read_tty choice
  case "$choice" in
    1) printf "1=Backup  2=Restore: "; read_tty a; [ "$a" = 2 ] && restore_one "$DRIVE_FOLDER/Panel" "Panel files + panel-db.sql restored. Import DB, then: cd $PANEL_DIR && php artisan migrate --force" || backup_panel ;;
    2) printf "1=Backup  2=Restore: "; read_tty a; [ "$a" = 2 ] && restore_one "$DRIVE_FOLDER/node1/$NODE_NAME" "Wings config restored. Restart: systemctl restart wings" || backup_wings ;;
    3) run_bg both bash "$0" --both ;;
    4) run_bg auto-backup bash -c "AUTO_HOURS=$AUTO_HOURS bash $0 --both"; auto_backup_cron ;;
    5) rclone_config ;;
    6) remove_all ;;
    7) status ;;
    8) run_bg install-panel bash "$0" --install-panel ;;
    9) run_bg install-wings bash "$0" --install-wings ;;
    10) run_bg install-both bash "$0" --install-both ;;
    11) jobs_status ;;
    12) setup_inputs ;;
    0) printf '\033[0m'; say "${G}Bye. Stay backed up.${N}"; exit 0 ;;
    *) say "${R}Invalid option${N}" ;;
  esac
  printf "\nPress Enter to continue..."; read_tty _
done
