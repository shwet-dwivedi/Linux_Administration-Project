#!/bin/bash

# ==========================================
# AUTOMATED USER MANAGEMENT SYSTEM
# Project 1 - Linux Shell Scripting
# Run with: sudo ./user_management.sh
# Optional: ADMIN_EMAIL=you@example.com sudo -E ./user_management.sh
# ==========================================

LOG_FILE="/var/log/user_management.log"
REPORT_DIR="/var/log/user_management_reports"
BACKUP_DIR="/var/backups/user_management"
ADMIN_EMAIL="${ADMIN_EMAIL:-root@localhost}"

# Password policy values
PASS_MIN_DAYS=1
PASS_MAX_DAYS=90
PASS_WARN_DAYS=7
MIN_PASS_LEN=8

# ==========================================
# ROOT CHECK + SETUP
# ==========================================

if [[ $EUID -ne 0 ]]; then
    echo "Error: Run this script using sudo."
    exit 1
fi

mkdir -p "$REPORT_DIR" "$BACKUP_DIR"
touch "$LOG_FILE"
chmod 640 "$LOG_FILE"
chmod 700 "$BACKUP_DIR"

# ==========================================
# HELPER FUNCTIONS
# ==========================================

# Log to file and to syslog (logger), recording who ran the action
log_action() {
    local message="$1"
    local actor="${SUDO_USER:-$USER}"
    echo "$(date '+%Y-%m-%d %H:%M:%S') [$actor] : $message" >> "$LOG_FILE"
    logger -t UserManagement "[$actor] $message"
}

# Email notification (needs: sudo apt install mailutils). Skipped if 'mail' is missing.
notify_admin() {
    local subject="$1"
    local body="$2"

    if command -v mail >/dev/null 2>&1; then
        echo "$body" | mail -s "[UserMgmt] $subject" "$ADMIN_EMAIL" 2>/dev/null \
            || log_action "WARNING: email to $ADMIN_EMAIL failed"
    fi
}

# Log a failure and alert the admin
log_error() {
    echo "Error: $1"
    log_action "ERROR: $1"
    notify_admin "Error" "$1 (host: $(hostname))"
}

valid_name() {
    [[ "$1" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]]
}

user_exists()  { id "$1" &>/dev/null; }
group_exists() { getent group "$1" >/dev/null; }

is_protected_user() {
    local uid
    uid=$(id -u "$1")
    [[ "$uid" -lt 1000 || "$1" == "${SUDO_USER:-}" ]]
}

check_password_strength() {
    local pass="$1"

    if [[ ${#pass} -lt $MIN_PASS_LEN ]]; then
        echo "Password must be at least $MIN_PASS_LEN characters."; return 1
    fi
    if [[ ! "$pass" =~ [A-Z] ]]; then
        echo "Password needs an uppercase letter."; return 1
    fi
    if [[ ! "$pass" =~ [a-z] ]]; then
        echo "Password needs a lowercase letter."; return 1
    fi
    if [[ ! "$pass" =~ [0-9] ]]; then
        echo "Password needs a digit."; return 1
    fi
    if [[ ! "$pass" =~ [^A-Za-z0-9] ]]; then
        echo "Password needs a special character."; return 1
    fi
    return 0
}

# Ask for a password twice, enforce strength, then set it
set_strong_password() {
    local username="$1"
    local pass1 pass2

    while true; do
        read -rsp "Enter password for $username: " pass1; echo
        read -rsp "Confirm password: " pass2; echo

        if [[ "$pass1" != "$pass2" ]]; then
            echo "Passwords do not match. Try again."
            continue
        fi
        check_password_strength "$pass1" && break
    done

    echo "$username:$pass1" | chpasswd
}

apply_policy() {
    chage -m "$PASS_MIN_DAYS" -M "$PASS_MAX_DAYS" -W "$PASS_WARN_DAYS" "$1"
}

# ==========================================
# CREATE USER
# ==========================================

create_user() {
    read -rp "Enter username: " username

    if ! valid_name "$username"; then
        echo "Invalid username."
        return
    fi

    if user_exists "$username"; then
        echo "User already exists!"
        return
    fi

    read -rp "Add to a group? (name or blank for none): " groupname

    if [[ -n "$groupname" ]] && ! group_exists "$groupname"; then
        echo "Group '$groupname' does not exist. Create it first (menu option 4)."
        return
    fi

    local cmd=(useradd -m -s /bin/bash)
    [[ -n "$groupname" ]] && cmd+=(-G "$groupname")
    cmd+=("$username")

    if "${cmd[@]}"; then
        chmod 700 "/home/$username"
        echo "User created successfully."

        if set_strong_password "$username"; then
            apply_policy "$username"
            passwd -e "$username" >/dev/null   # force change at first login
            log_action "Created user: $username (group: ${groupname:-none})"
            notify_admin "User created" "User $username created on $(hostname)."
        else
            log_error "User $username created but password setup failed"
        fi
    else
        log_error "Failed to create user: $username"
    fi
}

# ==========================================
# DELETE USER
# ==========================================

delete_user() {
    read -rp "Enter username to delete: " username

    if ! user_exists "$username"; then
        echo "User does not exist."
        return
    fi

    if is_protected_user "$username"; then
        echo "Refusing to delete a system account or the account you are using."
        log_action "BLOCKED delete attempt on: $username"
        return
    fi

    read -rp "Backup home directory first? (y/n): " backup
    if [[ "$backup" =~ ^[Yy]$ && -d "/home/$username" ]]; then
        local bfile="$BACKUP_DIR/${username}_$(date '+%Y%m%d_%H%M%S').tar.gz"
        if tar -czf "$bfile" -C /home "$username" 2>/dev/null; then
            chmod 600 "$bfile"
            echo "Backup saved: $bfile"
            log_action "Backed up home of $username to $bfile"
        else
            echo "Backup failed. Aborting delete."
            log_action "Backup failed for $username; delete aborted"
            return
        fi
    fi

    read -rp "Delete user and home directory? (y/n): " confirm

    pkill -KILL -u "$username" 2>/dev/null   # end active sessions

    if [[ "$confirm" =~ ^[Yy]$ ]]; then
        if userdel -r "$username" 2>/dev/null; then
            echo "User deleted successfully."
            log_action "Deleted user and home directory: $username"
            notify_admin "User deleted" "User $username (with home) deleted on $(hostname)."
        else
            log_error "Failed to delete user: $username"
        fi
    else
        if userdel "$username"; then
            echo "User deleted without removing home directory."
            log_action "Deleted user without home directory: $username"
            notify_admin "User deleted" "User $username (home kept) deleted on $(hostname)."
        else
            log_error "Failed to delete user: $username"
        fi
    fi
}

# ==========================================
# MODIFY USER
# ==========================================

modify_user() {
    read -rp "Enter username: " username

    if ! user_exists "$username"; then
        echo "User does not exist."
        return
    fi

    echo
    echo "1. Lock user account"
    echo "2. Unlock user account"
    echo "3. Change login shell"
    echo "4. Change username"
    echo "5. Set account expiry date"

    read -rp "Choose option: " option

    case $option in
        1)
            if usermod -L "$username"; then
                echo "Account locked."
                log_action "Locked user: $username"
                notify_admin "User locked" "User $username locked on $(hostname)."
            else
                log_error "Failed to lock user: $username"
            fi
            ;;
        2)
            if usermod -U "$username"; then
                echo "Account unlocked."
                log_action "Unlocked user: $username"
            else
                log_error "Failed to unlock user: $username"
            fi
            ;;
        3)
            read -rp "Enter new shell path: " shell

            if grep -Fxq "$shell" /etc/shells && usermod -s "$shell" "$username"; then
                echo "Shell updated."
                log_action "Changed shell of $username to $shell"
            else
                log_error "Invalid shell or failed to change shell for $username"
            fi
            ;;
        4)
            read -rp "Enter new username: " newname

            if valid_name "$newname" && ! user_exists "$newname"; then
                # -d/-m also moves the home directory; group is renamed to match
                if usermod -l "$newname" -d "/home/$newname" -m "$username"; then
                    group_exists "$username" && groupmod -n "$newname" "$username"
                    echo "Username changed."
                    log_action "Renamed user $username to $newname"
                else
                    log_error "Failed to rename $username to $newname"
                fi
            else
                echo "Invalid or already existing username."
            fi
            ;;
        5)
            read -rp "Enter expiry date (YYYY-MM-DD): " expiry

            if usermod -e "$expiry" "$username"; then
                echo "Account expiry set."
                log_action "Set expiry of $username to $expiry"
            else
                log_error "Failed to set expiry for $username"
            fi
            ;;
        *)
            echo "Invalid option."
            ;;
    esac
}

# ==========================================
# CREATE GROUP
# ==========================================

create_group() {
    read -rp "Enter group name: " groupname

    if ! valid_name "$groupname"; then
        echo "Invalid group name."
        return
    fi

    if group_exists "$groupname"; then
        echo "Group already exists."
        return
    fi

    if groupadd "$groupname"; then
        echo "Group created successfully."
        log_action "Created group: $groupname"
    else
        log_error "Failed to create group: $groupname"
    fi
}

# ==========================================
# DELETE GROUP
# ==========================================

delete_group() {
    read -rp "Enter group name: " groupname

    if ! group_exists "$groupname"; then
        echo "Group does not exist."
        return
    fi

    if groupdel "$groupname"; then
        echo "Group deleted successfully."
        log_action "Deleted group: $groupname"
    else
        log_error "Failed to delete group: $groupname (is it a user's primary group?)"
    fi
}

# ==========================================
# ADD / REMOVE USER FROM GROUP
# ==========================================

add_to_group() {
    read -rp "Enter username: " username
    read -rp "Enter group name: " groupname

    if user_exists "$username" && group_exists "$groupname"; then
        if usermod -aG "$groupname" "$username"; then
            echo "User added to group successfully."
            log_action "Added $username to group $groupname"
        else
            log_error "Failed to add $username to group $groupname"
        fi
    else
        echo "Invalid username or group."
    fi
}

remove_from_group() {
    read -rp "Enter username: " username
    read -rp "Enter group name: " groupname

    if user_exists "$username" && group_exists "$groupname"; then
        if gpasswd -d "$username" "$groupname" &>/dev/null; then
            echo "User removed from group successfully."
            log_action "Removed $username from group $groupname"
        else
            log_error "Failed to remove $username from group $groupname"
        fi
    else
        echo "Invalid username or group."
    fi
}

# ==========================================
# CHANGE PASSWORD
# ==========================================

change_password() {
    read -rp "Enter username: " username

    if user_exists "$username"; then
        if set_strong_password "$username"; then
            apply_policy "$username"
            echo "Password updated."
            log_action "Changed password for user: $username"
        else
            log_error "Failed password change for: $username"
        fi
    else
        echo "User does not exist."
    fi
}

# ==========================================
# PASSWORD POLICY (apply to an existing user)
# ==========================================

password_policy() {
    read -rp "Enter username: " username

    if ! user_exists "$username"; then
        echo "User does not exist."
        return
    fi

    if apply_policy "$username"; then
        echo "Password policy applied."
        echo "Minimum age : $PASS_MIN_DAYS day(s)"
        echo "Maximum age : $PASS_MAX_DAYS days"
        echo "Warning     : $PASS_WARN_DAYS days"
        log_action "Applied password policy to $username"
    else
        log_error "Failed to apply password policy to $username"
    fi
}

# ==========================================
# FILE PERMISSIONS
# ==========================================

set_permissions() {
    read -rp "Enter file/directory path: " filepath
    read -rp "Enter permission (e.g. 755): " permission

    if [[ -e "$filepath" && "$permission" =~ ^[0-7]{3,4}$ ]]; then
        if chmod "$permission" "$filepath"; then
            echo "Permissions updated."
            log_action "Changed permissions of $filepath to $permission"
        else
            log_error "Permission change failed on $filepath"
        fi
    else
        echo "Invalid path or permission."
    fi
}

# ==========================================
# CHANGE FILE OWNERSHIP
# ==========================================

change_ownership() {
    read -rp "Enter file/directory path: " filepath
    read -rp "Enter new owner: " username
    read -rp "Enter new group (blank = unchanged): " groupname

    if [[ ! -e "$filepath" ]] || ! user_exists "$username"; then
        echo "Invalid path or username."
        return
    fi

    if [[ -n "$groupname" ]] && ! group_exists "$groupname"; then
        echo "Group does not exist."
        return
    fi

    if chown "$username${groupname:+:$groupname}" "$filepath"; then
        echo "Ownership changed successfully."
        log_action "Changed ownership of $filepath to $username${groupname:+:$groupname}"
    else
        log_error "Ownership change failed on $filepath"
    fi
}

# ==========================================
# DISPLAY USERS
# ==========================================

show_users() {
    echo
    echo "========== REGULAR USERS (UID >= 1000) =========="
    printf "%-15s %-8s %-25s %s\n" "USER" "UID" "HOME" "SHELL"
    getent passwd | awk -F: '$3>=1000 && $3<65534 {printf "%-15s %-8s %-25s %s\n",$1,$3,$6,$7}'
    echo "================================================="
}

# ==========================================
# GENERATE ACTIVITY REPORT
# ==========================================

generate_report() {
    local report_file
    report_file="$REPORT_DIR/report_$(date '+%Y%m%d_%H%M%S').txt"

    {
        echo "=========================================="
        echo " AUTOMATED USER MANAGEMENT REPORT"
        echo "=========================================="
        echo "Host        : $(hostname)"
        echo "Generated on: $(date)"
        echo

        echo "----- CURRENTLY LOGGED-IN USERS (who) -----"
        who
        echo

        echo "----- RECENT LOGIN HISTORY (last) -----"
        last -n 10
        echo

        echo "----- FAILED LOGINS (lastb) -----"
        lastb -n 10 2>/dev/null || echo "(not available)"
        echo

        echo "----- LAST LOGIN PER USER (lastlog) -----"
        lastlog 2>/dev/null | awk 'NR==1 || $0 !~ /Never logged in/'
        echo

        echo "----- REGULAR USERS -----"
        getent passwd | awk -F: '$3>=1000 && $3<65534 {print $1" (uid="$3", shell="$7")"}'
        echo

        echo "----- LOCKED ACCOUNTS -----"
        passwd -Sa 2>/dev/null | awk '$2=="L" || $2=="LK" {print $1}'
        echo

        echo "----- RECENT PROJECT ACTIVITY (last 25 log lines) -----"
        if [[ -f "$LOG_FILE" ]]; then
            tail -n 25 "$LOG_FILE"
        else
            echo "No logs available."
        fi

        echo
        echo "=========================================="
    } > "$report_file"

    chmod 640 "$report_file"
    echo "Report generated successfully!"
    echo "Location: $report_file"
    log_action "Generated activity report: $report_file"

    read -rp "Email this report to $ADMIN_EMAIL? (y/n): " mailit
    [[ "$mailit" =~ ^[Yy]$ ]] && notify_admin "Activity report" "$(cat "$report_file")"
}

# ==========================================
# VIEW LOG
# ==========================================

view_log() {
    echo
    echo "----- LAST 30 LOG ENTRIES -----"
    tail -n 30 "$LOG_FILE"
}

# ==========================================
# MAIN MENU
# ==========================================

log_action "Script started"

while true
do
    echo
    echo "=========================================="
    echo "     AUTOMATED USER MANAGEMENT SYSTEM"
    echo "=========================================="
    echo "1.  Create User"
    echo "2.  Delete User"
    echo "3.  Modify User"
    echo "4.  Create Group"
    echo "5.  Delete Group"
    echo "6.  Add User to Group"
    echo "7.  Remove User from Group"
    echo "8.  Change User Password"
    echo "9.  Apply Password Policy"
    echo "10. Set File Permissions"
    echo "11. Change File Ownership"
    echo "12. Display All Users"
    echo "13. Generate Activity Report"
    echo "14. View Recent Log"
    echo "15. Exit"
    echo "=========================================="

    read -rp "Enter your choice: " choice

    case $choice in
        1)  create_user ;;
        2)  delete_user ;;
        3)  modify_user ;;
        4)  create_group ;;
        5)  delete_group ;;
        6)  add_to_group ;;
        7)  remove_from_group ;;
        8)  change_password ;;
        9)  password_policy ;;
        10) set_permissions ;;
        11) change_ownership ;;
        12) show_users ;;
        13) generate_report ;;
        14) view_log ;;
        15)
            log_action "Script exited"
            echo "Thank you for using the system."
            exit 0
            ;;
        *)
            echo "Invalid choice. Please try again."
            ;;
    esac
done
