#!/usr/bin/env bash
# ==============================================================
# CUSTOM BACKUP AND RESTORE SYSTEM USING CRON JOBS
# Project 3 - Linux Shell Scripting
#
# Features:
#   * Full and incremental backups (GNU tar snapshots)
#   * GZIP compression and SHA-256 integrity verification
#   * Interactive restore of a complete backup chain
#   * Daily, weekly and monthly cron scheduling
#   * Logging and optional email notifications
#
# Run:
#   chmod +x backup_restore.sh
#   ./backup_restore.sh
#
# Optional:
#   BACKUP_BASE_DIR="$HOME/my_backups" ./backup_restore.sh
#   ADMIN_EMAIL="admin@example.com" ./backup_restore.sh
# ==============================================================

set -o pipefail
umask 077

APP_NAME="CustomBackupRestore"
BASE_DIR="${BACKUP_BASE_DIR:-$HOME/custom_backup_system}"
BACKUP_DIR="$BASE_DIR/backup"
SNAPSHOT_DIR="$BASE_DIR/snapshots"
LOG_DIR="$BASE_DIR/logs"
LOG_FILE="$LOG_DIR/backup.log"
SOURCE_FILE="$BASE_DIR/backup_sources.conf"
LOCK_FILE="$BASE_DIR/backup.lock"
CRON_MARKER="# CUSTOM_BACKUP_RESTORE_CRON"
ADMIN_EMAIL="${ADMIN_EMAIL:-}"
SCRIPT_PATH="$(readlink -f "$0" 2>/dev/null || realpath "$0" 2>/dev/null || printf '%s' "$0")"

# ---------------------------- SETUP ----------------------------

setup_environment() {
    local dir
    for dir in "$BASE_DIR" "$BACKUP_DIR" "$SNAPSHOT_DIR" "$LOG_DIR"; do
        mkdir -p "$dir" || {
            printf 'Error: Cannot create directory: %s\n' "$dir" >&2
            exit 1
        }
        chmod 700 "$dir" 2>/dev/null || true
    done

    touch "$LOG_FILE" "$LOCK_FILE"
    chmod 600 "$LOG_FILE" "$LOCK_FILE" 2>/dev/null || true

    if [[ ! -f "$SOURCE_FILE" ]]; then
        cat > "$SOURCE_FILE" <<'EOF'
# Add one absolute file or directory path per line.
# Lines beginning with # are ignored.
# Example:
# /home/yourname/Documents
# /etc
EOF
        chmod 600 "$SOURCE_FILE" 2>/dev/null || true
    fi
}

log_action() {
    local message="$1"
    printf '%s [%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "${SUDO_USER:-${USER:-unknown}}" "$message" >> "$LOG_FILE"
    if command -v logger >/dev/null 2>&1; then
        logger -t "$APP_NAME" -- "$message" 2>/dev/null || true
    fi
}

notify_admin() {
    local subject="$1" body="$2"
    [[ -n "$ADMIN_EMAIL" ]] || return 0
    if command -v mail >/dev/null 2>&1; then
        printf '%s\n' "$body" | mail -s "[$APP_NAME] $subject" "$ADMIN_EMAIL" 2>/dev/null \
            || log_action "WARNING: Email notification failed."
    else
        log_action "WARNING: 'mail' command is unavailable; notification skipped."
    fi
}

log_error() {
    local message="$1"
    printf 'Error: %s\n' "$message" >&2
    log_action "ERROR: $message"
    notify_admin "Backup error" "$message (host: $(hostname))"
}

require_commands() {
    local missing=() command_name
    for command_name in tar gzip sha256sum flock crontab; do
        command -v "$command_name" >/dev/null 2>&1 || missing+=("$command_name")
    done
    # crontab is only essential for scheduling, but report it clearly.
    for command_name in tar gzip sha256sum flock; do
        if ! command -v "$command_name" >/dev/null 2>&1; then
            printf 'Required command missing: %s\n' "$command_name" >&2
            return 1
        fi
    done
    if (( ${#missing[@]} > 0 )); then
        log_action "NOTICE: crontab is not installed; scheduling options will be unavailable."
    fi
}

# ---------------------- SOURCE MANAGEMENT ----------------------

load_sources() {
    SOURCES=()
    local path
    [[ -f "$SOURCE_FILE" ]] || {
        log_error "Source configuration file is missing."
        return 1
    }

    while IFS= read -r path || [[ -n "$path" ]]; do
        path="${path%$'\r'}"
        [[ -z "$path" || "$path" =~ ^[[:space:]]*# ]] && continue
        if [[ "$path" == /* && -e "$path" ]]; then
            SOURCES+=("$path")
        else
            log_action "WARNING: Ignoring missing or non-absolute source: $path"
        fi
    done < "$SOURCE_FILE"

    if (( ${#SOURCES[@]} == 0 )); then
        log_error "No valid backup sources configured. Use menu option 1 first."
        return 1
    fi
}

show_sources() {
    echo
    echo "============== CONFIGURED BACKUP SOURCES =============="
    local path count=0
    while IFS= read -r path || [[ -n "$path" ]]; do
        [[ -z "$path" || "$path" =~ ^[[:space:]]*# ]] && continue
        ((count+=1))
        printf '%2d. %s\n' "$count" "$path"
    done < "$SOURCE_FILE"
    (( count > 0 )) || echo "No sources configured."
    echo "======================================================="
}

add_source() {
    local path
    read -r -p "Enter an existing absolute file/directory path: " path
    if [[ "$path" != /* || ! -e "$path" ]]; then
        echo "Invalid path. Enter an existing absolute path."
        return
    fi
    if [[ "$path" == "$BASE_DIR" || "$path" == "$BASE_DIR/"* ]]; then
        echo "The backup system directory cannot be selected as a source."
        return
    fi
    if grep -Fqx -- "$path" "$SOURCE_FILE"; then
        echo "This source is already configured."
        return
    fi
    printf '%s\n' "$path" >> "$SOURCE_FILE"
    chmod 600 "$SOURCE_FILE" 2>/dev/null || true
    log_action "Added source: $path"
    echo "Backup source added successfully."
}

remove_source() {
    show_sources
    local path temp
    read -r -p "Enter the exact path to remove: " path
    temp="$(mktemp)"
    grep -Fvx -- "$path" "$SOURCE_FILE" > "$temp" || true
    if cmp -s "$SOURCE_FILE" "$temp"; then
        rm -f "$temp"
        echo "Source not found."
        return
    fi
    cat "$temp" > "$SOURCE_FILE"
    rm -f "$temp"
    chmod 600 "$SOURCE_FILE" 2>/dev/null || true
    log_action "Removed source: $path"
    echo "Source removed."
}

# -------------------------- BACKUPS ---------------------------

create_backup() {
    local backup_type="${1:-incremental}"
    local timestamp archive snapshot checksum_file base_relative
    local -a tar_sources=()

    if [[ "$backup_type" != "full" && "$backup_type" != "incremental" ]]; then
        log_error "Invalid backup type: $backup_type"
        return 1
    fi

    load_sources || return 1
    timestamp="$(date '+%Y%m%d%H%M%S%N')"
    archive="$BACKUP_DIR/${backup_type}_backup_${timestamp}.tar.gz"
    snapshot="$SNAPSHOT_DIR/current.snar"
    checksum_file="${archive%.tar.gz}.sha256"

    # GNU tar incremental snapshots work with paths relative to /.
    local source
    for source in "${SOURCES[@]}"; do
        tar_sources+=("${source#/}")
    done

    # Prevent a selected parent directory (such as /home/user) from
    # recursively including this project's own backup directory.
    base_relative="${BASE_DIR#/}"
    echo
    echo "Starting $backup_type backup..."
    if [[ "$backup_type" == "full" ]]; then
        rm -f "$snapshot"
    fi

    if ! tar --listed-incremental="$snapshot" \
             --exclude="./$base_relative" \
             --exclude="./$base_relative/*" \
             -czf "$archive" -C / -- "${tar_sources[@]}"; then
        rm -f "$archive" "$checksum_file"
        log_error "$backup_type backup command failed."
        return 1
    fi

    if ! tar -tzf "$archive" >/dev/null 2>&1; then
        rm -f "$archive" "$checksum_file"
        log_error "Created archive failed structural validation: $archive"
        return 1
    fi

    if ! (cd "$BACKUP_DIR" && sha256sum "$(basename "$archive")" > "$(basename "$checksum_file")"); then
        rm -f "$archive" "$checksum_file"
        log_error "Could not create SHA-256 checksum for $archive"
        return 1
    fi

    chmod 600 "$archive" "$checksum_file" 2>/dev/null || true
    log_action "SUCCESS: $backup_type backup created: $archive"
    echo "Backup completed successfully."
    echo "Archive : $archive"
    echo "Checksum: $checksum_file"
    notify_admin "Backup successful" "$backup_type backup created: $archive"
}

list_backups() {
    echo
    echo "==================== AVAILABLE BACKUPS ===================="
    local -a files=("$BACKUP_DIR"/*.tar.gz)
    if [[ ! -e "${files[0]}" ]]; then
        echo "No backup archives found."
    else
        local file
        for file in "${files[@]}"; do
            printf '%-48s %8s\n' "$(basename "$file")" "$(du -h "$file" | awk '{print $1}')"
        done
    fi
    echo "============================================================"
}

# Reject absolute paths and parent-directory traversal before extraction.
safe_archive_paths() {
    local archive="$1" member
    while IFS= read -r member; do
        member="${member#./}"
        [[ "$member" != /* ]] || return 1
        [[ ! "$member" =~ (^|/)\.\.(/|$) ]] || return 1
    done < <(tar -tzf "$archive" 2>/dev/null) || return 1
}

verify_backup() {
    local archive="$1" checksum_file
    [[ -f "$archive" ]] || {
        echo "Archive not found: $archive"
        return 1
    }
    checksum_file="${archive%.tar.gz}.sha256"
    [[ -f "$checksum_file" ]] || {
        echo "Checksum file is missing."
        return 1
    }

    if ! (cd "$BACKUP_DIR" && sha256sum -c "$(basename "$checksum_file")"); then
        echo "Checksum verification FAILED."
        log_action "FAILED checksum verification: $archive"
        return 1
    fi
    if ! tar -tzf "$archive" >/dev/null 2>&1; then
        echo "Archive validation FAILED."
        log_action "FAILED archive validation: $archive"
        return 1
    fi
    if ! safe_archive_paths "$archive"; then
        echo "Archive contains an unsafe path. Restore blocked."
        log_action "BLOCKED unsafe archive paths: $archive"
        return 1
    fi
    echo "Backup integrity verified: $(basename "$archive")"
}

# --------------------------- RESTORE --------------------------

restore_backup() {
    local -a archives=()
    local file selected destination selected_stamp full_index=-1 i stamp
    local selected_archive full_stamp

    shopt -s nullglob
    for file in "$BACKUP_DIR"/*.tar.gz; do archives+=("$file"); done
    shopt -u nullglob

    if (( ${#archives[@]} == 0 )); then
        echo "No backups are available."
        return
    fi

    # Sort by timestamp (the timestamp is the third underscore-separated field).
    mapfile -t archives < <(printf '%s\n' "${archives[@]}" | sort -t_ -k3,3)

    echo
    echo "==================== RESTORE POINTS ===================="
    for i in "${!archives[@]}"; do
        printf '%2d. %s\n' "$((i+1))" "$(basename "${archives[$i]}")"
    done
    echo "========================================================"
    read -r -p "Select archive number to restore: " selected
    if [[ ! "$selected" =~ ^[0-9]+$ ]] || (( selected < 1 || selected > ${#archives[@]} )); then
        echo "Invalid selection."
        return
    fi

    selected_archive="${archives[$((selected-1))]}"
    selected_stamp="$(basename "$selected_archive")"
    selected_stamp="${selected_stamp%.tar.gz}"
    selected_stamp="${selected_stamp##*_}"

    # Locate the latest full backup no later than the selected point.
    for i in "${!archives[@]}"; do
        file="$(basename "${archives[$i]}")"
        [[ "$file" == full_backup_*.tar.gz ]] || continue
        stamp="${file#full_backup_}"
        stamp="${stamp%.tar.gz}"
        if [[ "$stamp" < "$selected_stamp" || "$stamp" == "$selected_stamp" ]]; then
            full_index="$i"
            full_stamp="$stamp"
        fi
    done

    if (( full_index < 0 )); then
        echo "No preceding full backup exists. Restore cannot continue."
        return
    fi

    read -r -p "Enter an existing destination directory (not the source directory): " destination
    if [[ ! -d "$destination" ]]; then
        echo "Destination must be an existing directory."
        return
    fi
    destination="$(cd "$destination" && pwd -P)"
    if [[ "$destination" == "$BASE_DIR" || "$destination" == "$BASE_DIR/"* ]]; then
        echo "Restore destination cannot be inside the backup system directory."
        return
    fi

    echo
    echo "Restore chain:"
    for i in "${!archives[@]}"; do
        (( i < full_index )) && continue
        file="$(basename "${archives[$i]}")"
        stamp="${file%.tar.gz}"
        stamp="${stamp##*_}"
        [[ "$stamp" > "$selected_stamp" ]] && break
        if [[ "$file" == full_backup_*.tar.gz || "$file" == incremental_backup_*.tar.gz ]]; then
            echo "  $file"
        fi
    done

    echo
    echo "WARNING: Files in the destination may be overwritten."
    read -r -p "Continue with restore? (y/n): " confirm
    [[ "$confirm" =~ ^[Yy]$ ]] || {
        echo "Restore cancelled."
        return
    }

    for i in "${!archives[@]}"; do
        (( i < full_index )) && continue
        file="$(basename "${archives[$i]}")"
        stamp="${file%.tar.gz}"
        stamp="${stamp##*_}"
        [[ "$stamp" > "$selected_stamp" ]] && break

        if (( i != full_index )) && [[ "$file" == full_backup_*.tar.gz ]]; then
            continue
        fi
        if [[ "$file" == full_backup_*.tar.gz || "$file" == incremental_backup_*.tar.gz ]]; then
            if ! verify_backup "${archives[$i]}"; then
                echo "Restore stopped: archive verification failed."
                return 1
            fi
            echo "Restoring $(basename "${archives[$i]}")..."
            if ! tar --listed-incremental=/dev/null -xzf "${archives[$i]}" -C "$destination"; then
                log_error "Extraction failed for ${archives[$i]}"
                return 1
            fi
        fi
    done

    log_action "SUCCESS: Restored through $selected_archive into $destination"
    notify_admin "Restore completed" "Restore through $selected_archive completed on $(hostname)."
    echo "Restore completed. Check the destination directory."
}

# ---------------------- CRON SCHEDULING -----------------------

cron_available() {
    command -v crontab >/dev/null 2>&1 || {
        echo "crontab is not installed. Install cron/cronie first."
        return 1
    }
}

install_cron() {
    cron_available || return
    local current quoted_path
    current="$(crontab -l 2>/dev/null || true)"
    current="$(printf '%s\n' "$current" | grep -Fv "$CRON_MARKER" | grep -Fv -- "$SCRIPT_PATH --cron-incremental" | grep -Fv -- "$SCRIPT_PATH --cron-weekly" | grep -Fv -- "$SCRIPT_PATH --cron-monthly" || true)"
    quoted_path="'${SCRIPT_PATH//\'/\'\\\'\'}'"

    {
        [[ -n "$current" ]] && printf '%s\n' "$current"
        printf '0 2 * * * bash %s --cron-incremental %s\n' "$quoted_path" "$CRON_MARKER"
        printf '0 3 * * 0 bash %s --cron-weekly %s\n' "$quoted_path" "$CRON_MARKER"
        printf '0 4 1 * * bash %s --cron-monthly %s\n' "$quoted_path" "$CRON_MARKER"
    } | crontab - || {
        log_error "Could not install cron schedules."
        return 1
    }

    log_action "Installed daily, weekly and monthly cron schedules."
    echo "Cron schedules installed:"
    echo "  Daily incremental backup : 02:00"
    echo "  Weekly full backup        : Sunday, 03:00"
    echo "  Monthly full backup       : Day 1, 04:00"
}

remove_cron() {
    cron_available || return
    local current
    current="$(crontab -l 2>/dev/null || true)"
    printf '%s\n' "$current" \
        | grep -Fv "$CRON_MARKER" \
        | grep -Fv -- "$SCRIPT_PATH --cron-incremental" \
        | grep -Fv -- "$SCRIPT_PATH --cron-weekly" \
        | grep -Fv -- "$SCRIPT_PATH --cron-monthly" \
        | crontab - || {
            log_error "Could not update crontab."
            return 1
        }
    log_action "Removed this project's cron schedules."
    echo "Project cron schedules removed."
}

view_cron() {
    cron_available || return
    echo
    echo "================ CURRENT CRONTAB ================"
    crontab -l 2>/dev/null || echo "No crontab entries found."
    echo "================================================="
}

view_logs() {
    echo
    echo "================ RECENT BACKUP LOGS ================"
    tail -n 40 "$LOG_FILE" 2>/dev/null || echo "No log entries found."
    echo "===================================================="
}

# -------------------------- MAIN MENU -------------------------

main_menu() {
    local choice file
    while true; do
        echo
        echo "======================================================"
        echo "         CUSTOM BACKUP AND RESTORE SYSTEM"
        echo "======================================================"
        echo "1.  Add backup source"
        echo "2.  Remove backup source"
        echo "3.  View configured sources"
        echo "4.  Create full backup"
        echo "5.  Create incremental backup"
        echo "6.  List available backups"
        echo "7.  Verify a backup"
        echo "8.  Restore backup"
        echo "9.  Install cron schedules"
        echo "10. View cron schedules"
        echo "11. Remove cron schedules"
        echo "12. View recent logs"
        echo "13. Exit"
        echo "======================================================"
        read -r -p "Enter your choice: " choice || exit 0

        case "$choice" in
            1) add_source ;;
            2) remove_source ;;
            3) show_sources ;;
            4) create_backup full ;;
            5) create_backup incremental ;;
            6) list_backups ;;
            7)
                list_backups
                read -r -p "Enter archive filename: " file
                # Only accept a basename to prevent arbitrary file paths.
                file="$(basename "$file")"
                verify_backup "$BACKUP_DIR/$file"
                ;;
            8) restore_backup ;;
            9) install_cron ;;
            10) view_cron ;;
            11) remove_cron ;;
            12) view_logs ;;
            13)
                log_action "Interactive session exited."
                echo "Thank you for using the system."
                exit 0
                ;;
            *) echo "Invalid option. Select 1-13." ;;
        esac
    done
}

# --------------------------- ENTRY ----------------------------

setup_environment
require_commands || exit 1

case "${1:-}" in
    --cron-incremental)
        exec 9>"$LOCK_FILE"
        flock -n 9 || { log_action "Skipped incremental backup: another backup is running."; exit 0; }
        log_action "Cron started daily incremental backup."
        create_backup incremental
        ;;
    --cron-weekly|--cron-monthly)
        exec 9>"$LOCK_FILE"
        flock -n 9 || { log_action "Skipped scheduled full backup: another backup is running."; exit 0; }
        log_action "Cron started scheduled full backup ($1)."
        create_backup full
        ;;
    "")
        exec 9>"$LOCK_FILE"
        flock -n 9 || { echo "Another backup operation is running. Try again later."; exit 1; }
        log_action "Interactive session started."
        main_menu
        ;;
    *)
        echo "Usage: $0 [--cron-incremental|--cron-weekly|--cron-monthly]"
        exit 1
        ;;
esac
