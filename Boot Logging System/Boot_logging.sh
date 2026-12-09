#!/bin/bash

# Project 5: Customized Linux Boot and Logging System (Final Version)
# Run with: sudo bash ./boot_logging_system_final.sh

LOG_FILE="/var/log/boot_logging_system.log"
REPORT_DIR="/var/log/boot_reports"
GRUB_FILE="/etc/default/grub"
CUSTOM_RSYSLOG_CONF="/etc/rsyslog.d/50-bootproject.conf"
CUSTOM_LOG="/var/log/boot_project.log"

if [ -z "$BASH_VERSION" ]; then
    echo "Please run this script with bash: sudo bash $0"
    exit 1
fi

if [[ $EUID -ne 0 ]]; then
    echo "Please run this script using sudo."
    exit 1
fi

mkdir -p "$REPORT_DIR"
touch "$LOG_FILE"
chmod 640 "$LOG_FILE"

log_action() {
    local message="$1"
    echo "$(date '+%Y-%m-%d %H:%M:%S') : $message" >> "$LOG_FILE"
    if command -v logger >/dev/null 2>&1; then
        logger -t BootLogging "$message"
    fi
}

backup_grub() {
    local b="${GRUB_FILE}.bak.$(date +%Y%m%d_%H%M%S)"
    cp "$GRUB_FILE" "$b"
    echo "Backup created: $b"
    log_action "Backup created: $b"
}

update_grub_cfg() {
    echo "Updating GRUB..."
    if command -v update-grub >/dev/null 2>&1; then
        update-grub
    elif command -v grub2-mkconfig >/dev/null 2>&1; then
        grub2-mkconfig -o /boot/grub2/grub.cfg
    elif command -v grub-mkconfig >/dev/null 2>&1; then
        grub-mkconfig -o /boot/grub/grub.cfg
    else
        echo "No GRUB update command found."
        return 1
    fi
    log_action "GRUB configuration updated"
}

# ---------------- VIEW OPTIONS ----------------

show_grub() {
    echo "========== GRUB CONFIGURATION =========="
    if [[ -f $GRUB_FILE ]]; then
        grep -E '^(GRUB_DEFAULT|GRUB_TIMEOUT|GRUB_TIMEOUT_STYLE|GRUB_CMDLINE_LINUX_DEFAULT|GRUB_CMDLINE_LINUX)=' "$GRUB_FILE"
    else
        echo "GRUB configuration not found."
    fi
    log_action "Viewed GRUB configuration"
}

show_kernel() {
    echo "========== KERNEL BOOT PARAMETERS =========="
    cat /proc/cmdline
    log_action "Viewed kernel boot parameters"
}

boot_analysis() {
    echo "========== BOOT TIME ANALYSIS =========="
    if command -v systemd-analyze >/dev/null 2>&1; then
        systemd-analyze
        echo
        echo "Top startup services:"
        systemd-analyze blame | head -15
        log_action "Performed boot time analysis"
    else
        echo "systemd-analyze is unavailable."
    fi
}

journal_logs() {
    echo "========== JOURNAL LOGS =========="
    if command -v journalctl >/dev/null 2>&1; then
        journalctl -n 20 --no-pager
        log_action "Viewed journal logs"
    else
        echo "journalctl command is unavailable."
    fi
}

system_logs() {
    echo "========== SYSTEM LOGS =========="
    if [[ -f /var/log/syslog ]]; then
        tail -n 20 /var/log/syslog
    elif [[ -f /var/log/messages ]]; then
        tail -n 20 /var/log/messages
    else
        echo "Syslog file not found."
    fi
    log_action "Viewed system logs"
}

error_logs() {
    echo "========== SYSTEM ERROR LOGS =========="
    if [[ -f /var/log/syslog ]]; then
        grep -iE 'error|failed|critical|warning' /var/log/syslog | tail -20
    elif command -v dmesg >/dev/null 2>&1; then
        dmesg --level=err,warn | tail -20
    else
        echo "No supported error log source found."
    fi
    log_action "Viewed system error logs"
}

logging_status() {
    echo "========== RSYSLOG AND JOURNALD STATUS =========="
    systemctl --no-pager --full status rsyslog 2>&1 | head -12
    echo
    echo "Active state:"
    systemctl is-active systemd-journald rsyslog
    echo
    if pgrep -a rsyslogd; then
        echo "Rsyslog process is running."
    else
        echo "Rsyslog process is not running."
    fi
    log_action "Checked rsyslog status"
}

# ---------------- TROUBLESHOOTING ----------------

troubleshoot() {
    echo "========== BOOT TROUBLESHOOTING =========="

    echo "1. Checking GRUB configuration..."
    if [[ -f /boot/grub/grub.cfg || -f /boot/grub2/grub.cfg ]]; then
        echo "   OK: grub.cfg exists."
    else
        echo "   PROBLEM: grub.cfg missing."
        echo "   FIX: run  sudo update-grub"
    fi

    echo "2. Checking current kernel image..."
    if [[ -f "/boot/vmlinuz-$(uname -r)" ]]; then
        echo "   OK: kernel image found."
    else
        echo "   PROBLEM: kernel image not found in /boot."
        echo "   FIX: reinstall the kernel package (apt install --reinstall linux-image-\$(uname -r))"
    fi

    echo "3. Checking initramfs..."
    if [[ -f "/boot/initrd.img-$(uname -r)" ]]; then
        echo "   OK: initramfs found."
    else
        echo "   PROBLEM: initramfs missing."
        echo "   FIX: run  sudo update-initramfs -u"
    fi

    echo "4. Checking systemd-journald..."
    if pgrep -x systemd-journald >/dev/null; then
        echo "   OK: journald running."
    else
        echo "   PROBLEM: journald not running."
        echo "   FIX: sudo systemctl restart systemd-journald"
    fi

    echo "5. Checking rsyslog..."
    if pgrep -x rsyslogd >/dev/null; then
        echo "   OK: rsyslog running."
    else
        echo "   PROBLEM: rsyslog not running."
        echo "   FIX: sudo systemctl restart rsyslog"
    fi

    echo "6. Failed services:"
    systemctl --failed --no-pager

    echo "7. Errors from previous boot (last 15):"
    journalctl -b -1 -p err --no-pager 2>/dev/null | tail -15 || echo "   No previous boot logs."

    echo "8. Kernel errors from current boot (last 10):"
    dmesg --level=err,crit,alert,emerg 2>/dev/null | tail -10

    log_action "Performed boot troubleshooting"
}

# ---------------- MODIFY OPTIONS ----------------

modify_grub_timeout() {
    echo "========== MODIFY GRUB TIMEOUT =========="
    grep -E '^GRUB_TIMEOUT=' "$GRUB_FILE"
    read -rp "Enter new GRUB_TIMEOUT in seconds: " t
    if [[ ! "$t" =~ ^[0-9]+$ ]]; then
        echo "Invalid number."
        return
    fi
    backup_grub
    if grep -qE '^GRUB_TIMEOUT=' "$GRUB_FILE"; then
        sed -i "s/^GRUB_TIMEOUT=.*/GRUB_TIMEOUT=$t/" "$GRUB_FILE"
    else
        echo "GRUB_TIMEOUT=$t" >> "$GRUB_FILE"
    fi
    echo "New value:"
    grep -E '^GRUB_TIMEOUT=' "$GRUB_FILE"
    log_action "Changed GRUB_TIMEOUT to $t"
    update_grub_cfg
}

add_kernel_param() {
    echo "========== ADD KERNEL PARAMETER =========="
    grep -E '^GRUB_CMDLINE_LINUX_DEFAULT=' "$GRUB_FILE"
    read -rp "Parameter to add (e.g. noquiet, nomodeset, loglevel=7): " param
    if [[ ! "$param" =~ ^[A-Za-z0-9_.=,:-]+$ ]]; then
        echo "Invalid parameter."
        return
    fi
    if grep -E '^GRUB_CMDLINE_LINUX_DEFAULT=' "$GRUB_FILE" | grep -qw -- "$param"; then
        echo "Parameter already present."
        return
    fi
    backup_grub
    if grep -qE '^GRUB_CMDLINE_LINUX_DEFAULT=' "$GRUB_FILE"; then
        sed -i "s/^\(GRUB_CMDLINE_LINUX_DEFAULT=\"[^\"]*\)\"/\1 $param\"/" "$GRUB_FILE"
    else
        echo "GRUB_CMDLINE_LINUX_DEFAULT=\"$param\"" >> "$GRUB_FILE"
    fi
    echo "New value:"
    grep -E '^GRUB_CMDLINE_LINUX_DEFAULT=' "$GRUB_FILE"
    log_action "Added kernel parameter: $param"
    update_grub_cfg
    echo "Reboot the system, then check option 2 to see the new parameter in /proc/cmdline."
}

remove_kernel_param() {
    echo "========== REMOVE KERNEL PARAMETER =========="
    grep -E '^GRUB_CMDLINE_LINUX_DEFAULT=' "$GRUB_FILE"
    read -rp "Parameter to remove: " param
    if [[ ! "$param" =~ ^[A-Za-z0-9_.=,:-]+$ ]]; then
        echo "Invalid parameter."
        return
    fi
    backup_grub
    sed -i -E "/^GRUB_CMDLINE_LINUX_DEFAULT=/ s/ ?\b${param}\b//" "$GRUB_FILE"
    echo "New value:"
    grep -E '^GRUB_CMDLINE_LINUX_DEFAULT=' "$GRUB_FILE"
    log_action "Removed kernel parameter: $param"
    update_grub_cfg
}

restore_grub_backup() {
    echo "========== RESTORE GRUB BACKUP =========="
    local latest
    latest=$(ls -1t ${GRUB_FILE}.bak.* 2>/dev/null | head -1)
    if [[ -z "$latest" ]]; then
        echo "No backup found."
        return
    fi
    echo "Latest backup: $latest"
    read -rp "Restore this backup? (y/n): " ans
    if [[ "$ans" == "y" ]]; then
        cp "$latest" "$GRUB_FILE"
        log_action "Restored GRUB from $latest"
        update_grub_cfg
    fi
}

enable_persistent_journal() {
    echo "========== ENABLE PERSISTENT JOURNALD =========="
    mkdir -p /var/log/journal
    if grep -qE '^#?Storage=' /etc/systemd/journald.conf; then
        sed -i 's/^#\?Storage=.*/Storage=persistent/' /etc/systemd/journald.conf
    else
        echo "Storage=persistent" >> /etc/systemd/journald.conf
    fi
    systemctl restart systemd-journald
    grep -E '^Storage=' /etc/systemd/journald.conf
    echo "Journal now persists across reboots."
    journalctl --disk-usage
    log_action "Enabled persistent journald storage"
}

add_rsyslog_rule() {
    echo "========== ADD CUSTOM RSYSLOG RULE =========="
    echo "local5.*    $CUSTOM_LOG" > "$CUSTOM_RSYSLOG_CONF"
    touch "$CUSTOM_LOG"
    chmod 640 "$CUSTOM_LOG"
    systemctl restart rsyslog
    logger -p local5.info "Test message from boot project"
    sleep 1
    echo "Rule file: $CUSTOM_RSYSLOG_CONF"
    cat "$CUSTOM_RSYSLOG_CONF"
    echo
    echo "Contents of $CUSTOM_LOG:"
    cat "$CUSTOM_LOG"
    log_action "Added custom rsyslog rule for local5"
}

# ---------------- REPORT ----------------

generate_report() {
    local report="$REPORT_DIR/boot_report_$(date '+%Y%m%d_%H%M%S').txt"

    {
        echo "=========================================="
        echo " LINUX BOOT AND LOGGING SYSTEM REPORT"
        echo "=========================================="
        echo "Date: $(date)"
        echo "Hostname: $(hostname)"
        echo "Kernel: $(uname -r)"
        echo

        echo "----- GRUB CONFIGURATION -----"
        grep -E '^(GRUB_DEFAULT|GRUB_TIMEOUT|GRUB_TIMEOUT_STYLE|GRUB_CMDLINE_LINUX_DEFAULT|GRUB_CMDLINE_LINUX)=' "$GRUB_FILE" 2>/dev/null
        echo

        echo "----- KERNEL PARAMETERS -----"
        cat /proc/cmdline
        echo

        echo "----- BOOT ANALYSIS -----"
        systemd-analyze 2>&1
        echo
        systemd-analyze blame 2>&1 | head -15
        echo

        echo "----- JOURNAL LOGS -----"
        journalctl -n 20 --no-pager 2>&1
        echo

        echo "----- FAILED SERVICES -----"
        systemctl --failed --no-pager
        echo

        echo "----- RECENT SYSTEM LOGS -----"
        if [[ -f /var/log/syslog ]]; then
            tail -n 20 /var/log/syslog
        else
            echo "Syslog unavailable."
        fi
        echo

        echo "----- SERVICE STATUS -----"
        systemctl is-active systemd-journald rsyslog 2>&1
        echo

        echo "----- RECENT PROJECT ACTIVITIES -----"
        tail -n 20 "$LOG_FILE"
    } > "$report"

    chmod 640 "$report"
    echo "Report generated successfully!"
    echo "Location: $report"
    log_action "Generated system report: $report"
}

# ---------------- MAIN MENU ----------------

while true
do
    echo
    echo "=========================================="
    echo " CUSTOMIZED LINUX BOOT AND LOGGING SYSTEM"
    echo "=========================================="
    echo " --- View ---"
    echo " 1. View GRUB Configuration"
    echo " 2. View Kernel Boot Parameters"
    echo " 3. Analyze Boot Time"
    echo " 4. View Journal Logs"
    echo " 5. View System Logs"
    echo " 6. View Error Logs"
    echo " 7. Check Rsyslog Status"
    echo " 8. Boot Troubleshooting"
    echo " 9. Generate System Report"
    echo "10. View Project Activity Log"
    echo " --- Modify ---"
    echo "11. Modify GRUB Timeout"
    echo "12. Add Kernel Boot Parameter"
    echo "13. Remove Kernel Boot Parameter"
    echo "14. Restore GRUB Backup"
    echo "15. Enable Persistent Journald Logging"
    echo "16. Add Custom Rsyslog Rule"
    echo "17. Exit"
    echo "=========================================="

    read -rp "Enter your choice: " choice

    case "$choice" in
        1) show_grub ;;
        2) show_kernel ;;
        3) boot_analysis ;;
        4) journal_logs ;;
        5) system_logs ;;
        6) error_logs ;;
        7) logging_status ;;
        8) troubleshoot ;;
        9) generate_report ;;
        10)
            echo "========== PROJECT ACTIVITY LOG =========="
            tail -n 20 "$LOG_FILE"
            ;;
        11) modify_grub_timeout ;;
        12) add_kernel_param ;;
        13) remove_kernel_param ;;
        14) restore_grub_backup ;;
        15) enable_persistent_journal ;;
        16) add_rsyslog_rule ;;
        17)
            log_action "Project script exited"
            echo "Thank you for using the system!"
            exit 0
            ;;
        *)
            echo "Invalid choice. Please try again."
            ;;
    esac
done
