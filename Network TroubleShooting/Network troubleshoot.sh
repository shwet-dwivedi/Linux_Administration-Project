#!/bin/bash

# ==============================================
# Cross-Platform Network Troubleshooting Toolkit
# Version 2.0
# Supports Linux and macOS
# ==============================================

export PATH="$PATH:/usr/local/sbin:/usr/sbin:/sbin"
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"
export LC_ALL=C

cd -- "$(dirname -- "$0")" || exit 1

umask 077
mkdir -p logs || exit 1

LOG="logs/report_$(date +%Y-%m-%d_%H-%M-%S)_$$.txt"

OS=$(uname -s)
DISTRO="Unknown"
PKG_MANAGER="unknown"
FULL_MODE=0
ADMIN=()

# ==============================================
# COLORS
# ==============================================

RED='\033[0;31m'
GREEN='\033[0;32m'
CYAN='\033[0;36m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
BOLD='\033[1m'
NC='\033[0m'

exec > >(tee -a "$LOG") 2>&1

# ==============================================
# OUTPUT FUNCTIONS
# ==============================================

success() {
    printf "${GREEN}[SUCCESS]${NC} %s\n" "$1"
}

error() {
    printf "${RED}[FAILED]${NC} %s\n" "$1"
}

info() {
    printf "${CYAN}[INFO]${NC} %s\n" "$1"
}

warning() {
    printf "${YELLOW}[WARNING]${NC} %s\n" "$1"
}

suggestion() {
    printf "${YELLOW}[SOLUTION]${NC} %s\n" "$1"
}

separator() {
    printf '%s\n' "--------------------------------------------"
}

header() {
    echo
    printf "${CYAN}============================================${NC}\n"
    printf "${BOLD}${CYAN}  %s${NC}\n" "$1"
    printf "${CYAN}============================================${NC}\n"
    echo
}

field() {
    printf "%-23s : %s\n" "$1" "$2"
}

pause() {
    echo
    read -rp "Press Enter to continue..." answer
}

clear_screen() {
    if [[ -t 0 && -n "$TERM" ]]; then
        clear
    fi
}

has_command() {
    command -v "$1" >/dev/null 2>&1
}

get_admin() {
    ADMIN=()

    if (( EUID == 0 )); then
        return 0
    fi

    if ! has_command sudo; then
        error "Administrator privileges are required."
        return 1
    fi

    if sudo -v; then
        ADMIN=(sudo)
        return 0
    fi

    error "Administrator authentication failed."
    return 1
}

# ==============================================
# RAW OUTPUT HANDLER
# ==============================================

raw_output() {
    local output="$1"
    local answer

    {
        echo
        echo "========== FULL RAW OUTPUT =========="
        printf '%s\n' "$output"
        echo "====================================="
    } >> "$LOG"

    if (( FULL_MODE == 1 )); then
        return
    fi

    while true; do

        echo
        printf "${YELLOW}[F] Full raw output | [Enter] Main menu${NC}\n"

        read -rp "Choice: " answer || return

        case "$answer" in

            f|F)
                header "FULL RAW OUTPUT"
                printf '%s\n' "$output"
                pause
                return
                ;;

            "")
                return
                ;;

            *)
                warning "Enter F or press Enter."
                ;;

        esac
    done
}

# ==============================================
# OPERATING SYSTEM DETECTION
# ==============================================

detect_system() {

    case "$OS" in

        Linux)

            DISTRO="Linux"

            if [[ -r /etc/os-release ]]; then
                source /etc/os-release
                DISTRO="${PRETTY_NAME:-Linux}"
            fi

            if has_command apt-get; then
                PKG_MANAGER="apt"

            elif has_command pacman; then
                PKG_MANAGER="pacman"

            elif has_command dnf; then
                PKG_MANAGER="dnf"

            elif has_command yum; then
                PKG_MANAGER="yum"

            elif has_command zypper; then
                PKG_MANAGER="zypper"

            fi
            ;;

        Darwin)

            DISTRO="macOS $(sw_vers -productVersion)"
            PKG_MANAGER="brew"
            ;;

        *)

            error "Unsupported operating system: $OS"
            return 1
            ;;

    esac

    field "Operating System" "$DISTRO"
    field "Package Manager" "$PKG_MANAGER"
    field "Architecture" "$(uname -m)"
    field "Kernel Version" "$(uname -r)"
    field "Bash Version" "$BASH_VERSION"

    return 0
}

# ==============================================
# PACKAGE MAPPING
# ==============================================

get_package() {

    local tool="$1"

    case "$PKG_MANAGER" in

        apt)
            case "$tool" in
                ping)             echo "iputils-ping" ;;
                traceroute)       echo "traceroute" ;;
                dig|nslookup)     echo "dnsutils" ;;
                ip|ss)            echo "iproute2" ;;
                ifconfig|netstat) echo "net-tools" ;;
                nc)               echo "netcat-openbsd" ;;
                nft)              echo "nftables" ;;
                timeout)          echo "coreutils" ;;
            esac
            ;;

        pacman)
            case "$tool" in
                ping)             echo "iputils" ;;
                traceroute)       echo "traceroute" ;;
                dig|nslookup)     echo "bind" ;;
                ip|ss)            echo "iproute2" ;;
                ifconfig|netstat) echo "net-tools" ;;
                nc)               echo "openbsd-netcat" ;;
                nft)              echo "nftables" ;;
                timeout)          echo "coreutils" ;;
            esac
            ;;

        dnf|yum)
            case "$tool" in
                ping)             echo "iputils" ;;
                traceroute)       echo "traceroute" ;;
                dig|nslookup)     echo "bind-utils" ;;
                ip|ss)            echo "iproute" ;;
                ifconfig|netstat) echo "net-tools" ;;
                nc)               echo "nmap-ncat" ;;
                nft)              echo "nftables" ;;
                timeout)          echo "coreutils" ;;
            esac
            ;;

        zypper)
            case "$tool" in
                ping)             echo "iputils" ;;
                traceroute)       echo "traceroute" ;;
                dig|nslookup)     echo "bind-utils" ;;
                ip|ss)            echo "iproute2" ;;
                ifconfig|netstat) echo "net-tools" ;;
                nc)               echo "netcat-openbsd" ;;
                nft)              echo "nftables" ;;
                timeout)          echo "coreutils" ;;
            esac
            ;;

        brew)
            case "$tool" in
                dig|nslookup) echo "bind" ;;
                gtimeout)     echo "coreutils" ;;
                nc)           echo "netcat" ;;
            esac
            ;;

    esac
}

# ==============================================
# HOMEBREW DETECTION AND INSTALLATION
# ==============================================

setup_homebrew() {

    local answer

    if has_command brew; then
        return 0
    fi

    if [[ -x /opt/homebrew/bin/brew ]]; then

        eval "$(/opt/homebrew/bin/brew shellenv)"
        return 0

    elif [[ -x /usr/local/bin/brew ]]; then

        eval "$(/usr/local/bin/brew shellenv)"
        return 0

    fi

    warning "Homebrew is not installed."

    info "Homebrew is required to install missing macOS packages."

    echo
    read -rp "Install Homebrew? [y/N]: " answer

    case "$answer" in

        y|Y|yes|YES)

            if (( EUID == 0 )); then
                error "Do not install Homebrew as root."
                return 1
            fi

            local installer
            installer=$(mktemp) || return 1

            if ! curl -fsSL \
                https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh \
                -o "$installer"; then

                rm -f "$installer"
                error "Unable to download Homebrew installer."
                return 1
            fi

            /bin/bash "$installer"
            local result=$?

            rm -f "$installer"

            if (( result != 0 )); then
                error "Homebrew installation failed."
                return 1
            fi
            ;;

        *)
            warning "Homebrew installation cancelled."
            return 1
            ;;

    esac

    if [[ -x /opt/homebrew/bin/brew ]]; then

        eval "$(/opt/homebrew/bin/brew shellenv)"

    elif [[ -x /usr/local/bin/brew ]]; then

        eval "$(/usr/local/bin/brew shellenv)"

    fi

    hash -r

    if has_command brew; then
        success "Homebrew is ready."
        return 0
    fi

    error "Homebrew could not be located."
    return 1
}

# ==============================================
# AUTOMATIC PACKAGE INSTALLATION
# ==============================================

install_packages() {

    local packages=("$@")

    header "INSTALLING DEPENDENCIES"

    if [[ "$PKG_MANAGER" == "brew" ]]; then

        setup_homebrew || return 1

        brew install "${packages[@]}"

        return $?
    fi

    get_admin || return 1

    case "$PKG_MANAGER" in

        apt)
            "${ADMIN[@]}" apt-get update &&
            "${ADMIN[@]}" apt-get install -y "${packages[@]}"
            ;;

        pacman)
            "${ADMIN[@]}" pacman -S \
                --needed --noconfirm "${packages[@]}"
            ;;

        dnf)
            "${ADMIN[@]}" dnf install -y "${packages[@]}"
            ;;

        yum)
            "${ADMIN[@]}" yum install -y "${packages[@]}"
            ;;

        zypper)
            "${ADMIN[@]}" zypper --non-interactive \
                install "${packages[@]}"
            ;;

        *)
            error "Unsupported package manager."
            return 1
            ;;

    esac
}

# ==============================================
# DEPENDENCY CHECKER
# ==============================================

check_dependencies() {

    local tools=()
    local missing_tools=()
    local missing_packages=()
    local tool package existing duplicate answer
    local failed=0

    header "SYSTEM INFORMATION"

    detect_system || return 1

    if [[ "$OS" == "Linux" ]]; then

        tools=(
            ping traceroute nslookup dig
            ip ifconfig ss netstat nc
            nft timeout
        )

    elif [[ "$OS" == "Darwin" ]]; then

        tools=(
            ping traceroute nslookup dig
            ifconfig netstat route nc
            lsof pfctl gtimeout
        )

    fi

    header "DEPENDENCY CHECK"

    for tool in "${tools[@]}"; do

        if has_command "$tool"; then

            printf "%-20s ${GREEN}[INSTALLED]${NC}\n" "$tool"

        else

            printf "%-20s ${RED}[MISSING]${NC}\n" "$tool"

            missing_tools+=("$tool")

        fi

    done

    if (( ${#missing_tools[@]} == 0 )); then

        echo
        success "All required tools are ready."
        return 0

    fi

    echo
    warning "${#missing_tools[@]} commands are missing."

    for tool in "${missing_tools[@]}"; do

        package=$(get_package "$tool")

        if [[ -z "$package" ]]; then

            warning "No automatic package mapping for $tool."
            failed=1
            continue

        fi

        duplicate=0

        for existing in "${missing_packages[@]}"; do

            if [[ "$existing" == "$package" ]]; then
                duplicate=1
                break
            fi

        done

        if (( duplicate == 0 )); then
            missing_packages+=("$package")
        fi

    done

    if (( ${#missing_packages[@]} == 0 )); then

        error "No installable packages were identified."
        return 1

    fi

    echo
    info "Packages required:"

    for package in "${missing_packages[@]}"; do
        echo "  - $package"
    done

    echo
    read -rp "Install missing packages? [y/N]: " answer

    case "$answer" in

        y|Y|yes|YES)

            if ! install_packages "${missing_packages[@]}"; then

                error "Dependency installation failed."
                suggestion "Check internet access and repositories."
                return 1

            fi
            ;;

        *)

            warning "Installation cancelled."
            return 1
            ;;

    esac

    hash -r

    header "VERIFYING DEPENDENCIES"

    for tool in "${tools[@]}"; do

        if has_command "$tool"; then

            printf "%-20s ${GREEN}[READY]${NC}\n" "$tool"

        else

            printf "%-20s ${RED}[MISSING]${NC}\n" "$tool"
            failed=1

        fi

    done

    if (( failed == 0 )); then

        success "All dependencies are ready."
        return 0

    fi

    error "Some dependencies are unavailable."
    return 1
}

# ==============================================
# CROSS-PLATFORM TIMEOUT
# ==============================================

run_timeout() {

    local seconds="$1"
    shift

    if [[ "$OS" == "Darwin" ]]; then

        gtimeout "$seconds" "$@"

    else

        timeout "$seconds" "$@"

    fi
}

# ==============================================
# INPUT VALIDATION
# ==============================================

valid_host() {

    local host="$1"

    [[ -n "$host" ]] &&
    [[ "$host" =~ ^[a-zA-Z0-9:.%][a-zA-Z0-9._:%-]*$ ]]
}

valid_port() {

    local port="$1"

    [[ "$port" =~ ^[0-9]{1,5}$ ]] || return 1

    (( 10#$port >= 1 && 10#$port <= 65535 ))
}

# ==============================================
# 1. NETWORK CONNECTIVITY
# ==============================================

connectivity() {

    local host="${1:-8.8.8.8}"
    local ping_output trace_output
    local ping_status trace_status
    local packet_loss latency hops raw

    header "NETWORK CONNECTIVITY"

    if ! valid_host "$host"; then

        error "Invalid hostname or IP address."
        pause
        return 1

    fi

    field "Target" "$host"
    field "Packets" "4"

    info "Testing network connectivity..."

    if [[ "$OS" == "Darwin" ]]; then

        ping_output=$(run_timeout 15 ping \
            -c 4 -W 2000 "$host" 2>&1)

    else

        ping_output=$(run_timeout 15 ping \
            -c 4 -W 2 "$host" 2>&1)

    fi

    ping_status=$?

    packet_loss=$(printf '%s\n' "$ping_output" |
        grep -E 'packet loss' | tail -n 1)

    latency=$(printf '%s\n' "$ping_output" |
        grep -E 'min/avg/max' | tail -n 1)

    echo

    if (( ping_status == 0 )); then

        success "Destination responds to ICMP."

    else

        error "Ping test failed."
        suggestion "Check Wi-Fi, Ethernet and routing."
        suggestion "The destination may block ICMP."

    fi

    [[ -n "$packet_loss" ]] && echo "$packet_loss"
    [[ -n "$latency" ]] && echo "$latency"

    echo
    info "Tracing network path..."

    trace_output=$(run_timeout 25 traceroute \
        -n -m 15 -w 1 "$host" 2>&1)

    trace_status=$?

    hops=$(printf '%s\n' "$trace_output" |
        awk '/^[[:space:]]*[0-9]+[[:space:]]/ {
            n++
        } END {print n+0}')

    field "Hop rows returned" "$hops"

    if (( trace_status != 0 )); then
        warning "Traceroute failed or timed out."
    fi

    echo
    info "Network path preview:"

    printf '%s\n' "$trace_output" | head -n 6

    raw=$(printf "PING\n%s\n\nTRACEROUTE\n%s\n" \
        "$ping_output" "$trace_output")

    raw_output "$raw"

    return "$ping_status"
}

# ==============================================
# 2. DNS DIAGNOSTICS
# ==============================================

dns_check() {

    local domain="${1:-google.com}"
    local ns_output dig_output
    local ns_status dig_status
    local dns_status addresses server query_time raw

    header "DNS DIAGNOSTICS"

    if ! valid_host "$domain"; then

        error "Invalid domain name."
        pause
        return 1

    fi

    field "Domain" "$domain"

    info "Querying DNS servers..."

    ns_output=$(run_timeout 10 nslookup "$domain" 2>&1)
    ns_status=$?

    dig_output=$(dig "$domain" A \
        +time=2 +tries=1 2>&1)

    dig_status=$?

    dns_status=$(printf '%s\n' "$dig_output" |
        sed -n 's/.*status: \([^,]*\),.*/\1/p' |
        head -n 1)

    addresses=$(printf '%s\n' "$dig_output" |
        awk '$4 == "A" {print $5}')

    server=$(printf '%s\n' "$dig_output" |
        sed -n 's/^;; SERVER: //p' |
        head -n 1)

    query_time=$(printf '%s\n' "$dig_output" |
        sed -n 's/^;; Query time: //p' |
        head -n 1)

    echo

    field "DNS status" "${dns_status:-UNKNOWN}"
    field "DNS server" "${server:-Unavailable}"
    field "Query time" "${query_time:-Unavailable}"

    echo

    if (( dig_status == 0 )) &&
       [[ "$dns_status" == "NOERROR" &&
          -n "$addresses" ]]; then

        success "IPv4 DNS resolution successful."

        echo
        info "Resolved IPv4 addresses:"

        printf '%s\n' "$addresses" | head -n 5

        dns_result=0

    else

        case "$dns_status" in

            NXDOMAIN)
                error "Domain does not exist."
                suggestion "Verify the domain name."
                ;;

            SERVFAIL)
                error "DNS server failed to resolve domain."
                suggestion "Inspect the DNS resolver."
                ;;

            NOERROR)
                warning "No IPv4 address was returned."
                suggestion "The domain may only have IPv6 records."
                ;;

            *)
                error "DNS query failed."
                suggestion "Check network and DNS configuration."
                ;;

        esac

        dns_result=1

    fi

    raw=$(printf "NSLOOKUP (exit %s)\n%s\n\nDIG\n%s\n" \
        "$ns_status" "$ns_output" "$dig_output")

    raw_output "$raw"

    return "$dns_result"
}

# ==============================================
# 3. IP CONFIGURATION AND ROUTING
# ==============================================

ip_check() {

    local interfaces routes gateway interface
    local dns_config legacy raw

    header "IP CONFIGURATION AND ROUTING"

    if [[ "$OS" == "Linux" ]]; then

        interfaces=$(ip addr show 2>&1)
        legacy=$(ifconfig -a 2>&1)
        routes=$(ip route show 2>&1)

        gateway=$(printf '%s\n' "$routes" |
            awk '/^default/ {
                for(i=1;i<=NF;i++)
                    if($i=="via") print $(i+1)
            }' | head -n 1)

        interface=$(printf '%s\n' "$routes" |
            awk '/^default/ {
                for(i=1;i<=NF;i++)
                    if($i=="dev") print $(i+1)
            }' | head -n 1)

        dns_config=$(cat /etc/resolv.conf 2>&1)

        info "Network interfaces:"

        printf "%-18s %-12s %s\n" \
            "INTERFACE" "STATE" "ADDRESSES"

        separator

        ip -brief addr show | head -n 12

    else

        interfaces=$(ifconfig -a 2>&1)
        routes=$(netstat -rn 2>&1)
        legacy=$(route -n get default 2>&1)

        gateway=$(printf '%s\n' "$legacy" |
            awk '/gateway:/ {print $2; exit}')

        interface=$(printf '%s\n' "$legacy" |
            awk '/interface:/ {print $2; exit}')

        dns_config=$(scutil --dns 2>&1)

        info "IPv4 interfaces:"

        printf "%-18s %s\n" "INTERFACE" "IP ADDRESS"

        separator

        printf '%s\n' "$interfaces" |

            awk '
                /^[^[:space:]]/ {
                    iface=$1
                    sub(/:$/, "", iface)
                }

                $1=="inet" {
                    printf "%-18s %s\n", iface, $2
                }
            ' | head -n 12

    fi

    echo
    info "Default network route"

    separator

    field "Default gateway" "${gateway:-Not detected}"
    field "Network interface" "${interface:-Not detected}"

    echo

    local result

    if [[ -n "$gateway" || -n "$interface" ]]; then

        success "Default IPv4 route detected."
        result=0

    else

        error "No default IPv4 route detected."
        suggestion "Check network configuration and DHCP."
        result=1

    fi

    raw=$(printf \
        "INTERFACES\n%s\n\nROUTING TABLE\n%s\n\nADDITIONAL CONFIGURATION\n%s\n\nDNS CONFIGURATION\n%s\n" \
        "$interfaces" "$routes" "$legacy" "$dns_config")

    raw_output "$raw"

    return "$result"
}

# ==============================================
# 4. PORT AVAILABILITY
# ==============================================

port_check() {

    local host="$1"
    local port="$2"

    local tcp_output udp_output
    local netstat_output connection_output
    local tcp_status udp_status connection_status
    local tcp_count udp_count
    local raw i

    local common_ports=(21 22 53 80 443 3306 5432 8080)
    local services=(
        "FTP" "SSH" "DNS" "HTTP"
        "HTTPS" "MySQL" "PostgreSQL" "HTTP-ALT"
    )

    header "PORT AVAILABILITY DIAGNOSTICS"

    if ! valid_host "$host"; then

        error "Invalid hostname or IP address."
        pause
        return 1

    fi

    if ! valid_port "$port"; then

        error "Port must be between 1 and 65535."
        pause
        return 1

    fi

    port=$((10#$port))

    if [[ "$OS" == "Linux" ]]; then

        tcp_output=$(ss -H -tln 2>&1)
        tcp_status=$?

        udp_output=$(ss -H -uln 2>&1)
        udp_status=$?

        netstat_output=$(netstat -tuln 2>&1)

        tcp_count=$(printf '%s\n' "$tcp_output" |
            awk '$1=="LISTEN" {n++} END {print n+0}')

        udp_count=$(printf '%s\n' "$udp_output" |
            awk '$1=="UNCONN" {n++} END {print n+0}')

    else

        netstat_output=$(netstat -an 2>&1)
        local netstat_status=$?

        tcp_output=$(printf '%s\n' "$netstat_output" |
            awk '$1 ~ /^tcp/ && $NF=="LISTEN"')

        udp_output=$(printf '%s\n' "$netstat_output" |
            awk '$1 ~ /^udp/ && $4 !~ /\.\*$/')

        tcp_status=$netstat_status
        udp_status=$netstat_status

        tcp_count=$(printf '%s\n' "$tcp_output" |
            awk 'NF {n++} END {print n+0}')

        udp_count=$(printf '%s\n' "$udp_output" |
            awk 'NF {n++} END {print n+0}')

    fi

    info "LOCAL SOCKET SUMMARY"

    separator

    if (( tcp_status == 0 )); then

        field "Listening TCP sockets" "$tcp_count"

    else

        field "Listening TCP sockets" "Unavailable"

    fi

    if (( udp_status == 0 )); then

        field "Bound UDP sockets" "$udp_count"

    else

        field "Bound UDP sockets" "Unavailable"

    fi

    echo
    info "COMMON LOCAL TCP PORTS"

    separator

    printf "%-8s %-16s %s\n" "PORT" "SERVICE" "STATUS"

    if (( tcp_status == 0 )); then

        for i in "${!common_ports[@]}"; do

            if printf '%s\n' "$tcp_output" |

                awk -v p="${common_ports[$i]}" \
                    '$4 ~ ("[.:]" p "$") {found=1}
                     END {exit !found}'; then

                printf "%-8s %-16s ${GREEN}%s${NC}\n" \
                    "${common_ports[$i]}" \
                    "${services[$i]}" "LISTENING"

            else

                printf "%-8s %-16s %s\n" \
                    "${common_ports[$i]}" \
                    "${services[$i]}" "NOT LISTENING"

            fi

        done

    else

        warning "Local socket inspection failed."

    fi

    echo
    info "CONNECTION TEST"

    separator

    field "Target" "$host"
    field "Port" "$port"
    field "Protocol" "TCP"

    if [[ "$OS" == "Darwin" ]]; then

        connection_output=$(run_timeout 8 \
            nc -zv -G 3 -w 3 "$host" "$port" 2>&1)

    else

        connection_output=$(run_timeout 8 \
            nc -zv -w 3 "$host" "$port" 2>&1)

    fi

    connection_status=$?

    echo

    if (( connection_status == 0 )); then

        success "TCP port $port is reachable."

    else

        error "TCP port $port is unreachable."

        case "$connection_output" in

            *"Connection refused"*|*"Connection refused."*)

                warning "Connection was refused."
                suggestion "Check whether the service is running."
                ;;

            *"timed out"*|*"TIMEOUT"*)

                warning "Connection timed out."
                suggestion "Check firewall and network connectivity."
                ;;

            *)

                if (( connection_status == 124 )); then
                    warning "Connection test exceeded timeout."
                fi

                suggestion "Check hostname, routing and service."
                ;;

        esac

    fi

    raw=$(printf \
        "TCP SOCKETS\n%s\n\nUDP SOCKETS\n%s\n\nNETSTAT\n%s\n\nCONNECTION TEST\n%s\n" \
        "$tcp_output" "$udp_output" \
        "$netstat_output" "$connection_output")

    raw_output "$raw"

    return "$connection_status"
}

# ==============================================
# 5A. LINUX FIREWALL
# ==============================================

linux_firewall() {

    local ufw_output="UFW not installed."
    local nft_output=""
    local firewalld_output="firewalld not installed."
    local rules count nft_status=1
    local firewalld_status
    local raw

    get_admin || return 1

    if has_command ufw; then

        ufw_output=$("${ADMIN[@]}" \
            ufw status verbose 2>&1)

        if grep -q '^Status: active' <<< "$ufw_output"; then

            field "UFW status" "ACTIVE"

            echo
            info "DEFAULT UFW POLICIES"

            separator

            printf '%s\n' "$ufw_output" |
                sed -n 's/^Default: //p' |
                tr ',' '\n'

            echo
            info "UFW RULE PREVIEW"

            separator

            rules=$(printf '%s\n' "$ufw_output" |
                awk '/^--[[:space:]]/ {
                    show=1
                    next
                } show && NF {print}')

            count=$(printf '%s\n' "$rules" |
                awk 'NF {n++} END {print n+0}')

            if (( count > 0 )); then

                printf '%s\n' "$rules" | head -n 5
                field "Total rule entries" "$count"

            else

                info "No explicit UFW rules found."

            fi

        elif grep -q '^Status: inactive' <<< "$ufw_output"; then

            field "UFW status" "INACTIVE"

        else

            warning "Unable to determine UFW status."

        fi

    else

        field "UFW status" "NOT INSTALLED"

    fi

    echo

    if has_command firewall-cmd; then

        firewalld_status=$("${ADMIN[@]}" \
            firewall-cmd --state 2>&1)

        field "firewalld" "$firewalld_status"

        if [[ "$firewalld_status" == "running" ]]; then

            firewalld_output=$("${ADMIN[@]}" \
                firewall-cmd --list-all-zones 2>&1)

            info "Active firewalld zones:"

            "${ADMIN[@]}" firewall-cmd \
                --get-active-zones | head -n 8

        else

            firewalld_output="$firewalld_status"

        fi

    else

        field "firewalld" "NOT INSTALLED"

    fi

    echo

    if has_command nft; then

        nft_output=$("${ADMIN[@]}" nft list ruleset 2>&1)
        nft_status=$?

        if (( nft_status == 0 )); then

            if [[ -n "$nft_output" ]]; then

                info "NFTABLES SUMMARY"

                separator

                field "Ruleset" "DETECTED"

                field "Tables" "$(printf '%s\n' "$nft_output" |
                    grep -c '^table ')"

                field "Chains" "$(printf '%s\n' "$nft_output" |
                    grep -cE '^[[:space:]]+chain ')"

                echo
                info "Base chain policy preview:"

                printf '%s\n' "$nft_output" |
                    grep -E 'hook .*policy ' |
                    head -n 5

            else

                field "nftables ruleset" "EMPTY"

            fi

        else

            warning "Unable to inspect nftables."

        fi

    else

        field "nftables" "NOT AVAILABLE"

    fi

    raw=$(printf \
        "UFW STATUS\n%s\n\nFIREWALLD\n%s\n\nNFTABLES\n%s\n" \
        "$ufw_output" "$firewalld_output" "$nft_output")

    raw_output "$raw"

    return "$nft_status"
}

# ==============================================
# 5B. MACOS FIREWALL
# ==============================================

macos_firewall() {

    local app_firewall
    local app_state app_apps stealth_state
    local pf_info pf_rules pf_status raw
    local result=0

    app_firewall="/usr/libexec/ApplicationFirewall/socketfilterfw"

    if [[ -x "$app_firewall" ]]; then

        app_state=$("$app_firewall" --getglobalstate 2>&1)

        stealth_state=$("$app_firewall" --getstealthmode 2>&1)

        app_apps=$("$app_firewall" --listapps 2>&1)

        info "APPLICATION FIREWALL"

        separator

        if [[ "$app_state" == *"State = 1"* ]]; then

            field "Firewall status" "ENABLED"

        elif [[ "$app_state" == *"State = 0"* ]]; then

            field "Firewall status" "DISABLED"

        else

            echo "$app_state"

        fi

        echo "$stealth_state"

        echo
        info "Application rule preview:"

        printf '%s\n' "$app_apps" | head -n 8

    else

        app_state="Application Firewall utility unavailable."
        stealth_state="Unavailable."
        app_apps="Unavailable."

        warning "$app_state"

        result=1

    fi

    echo
    info "PACKET FILTER FIREWALL (PF)"

    separator

    if ! get_admin; then

        warning "PF inspection requires administrator access."

        pf_info="Administrator access unavailable."
        pf_rules="Administrator access unavailable."

        result=1

    else

        pf_info=$("${ADMIN[@]}" pfctl -s info 2>&1)

        pf_status=$?

        pf_rules=$("${ADMIN[@]}" pfctl -sr 2>&1)

        local rules_status=$?

        if (( pf_status == 0 )); then

            printf '%s\n' "$pf_info" |
                grep '^Status:' | head -n 1

        else

            warning "Unable to read PF status."
            result=1

        fi

        if (( rules_status == 0 )); then

            echo
            info "PF rule preview:"

            printf '%s\n' "$pf_rules" |
                grep -E '^(pass|block|anchor|match)' |
                head -n 5

        else

            warning "Unable to read PF rules."
            result=1

        fi

    fi

    raw=$(printf \
        "APPLICATION FIREWALL\n%s\n\nSTEALTH MODE\n%s\n\nAPPLICATION RULES\n%s\n\nPF STATUS\n%s\n\nPF RULES\n%s\n" \
        "$app_state" "$stealth_state" "$app_apps" \
        "$pf_info" "$pf_rules")

    raw_output "$raw"

    return "$result"
}

# ==============================================
# 5. FIREWALL DISPATCHER
# ==============================================

firewall_check() {

    header "FIREWALL DIAGNOSTICS"

    field "Operating system" "$DISTRO"

    info "Read-only firewall inspection."
    echo

    if [[ "$OS" == "Linux" ]]; then

        linux_firewall

    elif [[ "$OS" == "Darwin" ]]; then

        macos_firewall

    fi
}

# ==============================================
# 6. FULL NETWORK DIAGNOSTICS
# ==============================================

full_diagnostics() {

    local connectivity_result
    local dns_result
    local ip_result
    local port_result
    local firewall_result
    local passed=0

    header "FULL NETWORK DIAGNOSTICS"

    info "Running all network tests automatically."

    FULL_MODE=1

    connectivity "8.8.8.8"
    connectivity_result=$?

    dns_check "google.com"
    dns_result=$?

    ip_check
    ip_result=$?

    port_check "google.com" "443"
    port_result=$?

    firewall_check
    firewall_result=$?

    FULL_MODE=0

    header "FINAL DIAGNOSTIC SUMMARY"

    local names=(
        "Network connectivity"
        "DNS resolution"
        "IP configuration"
        "HTTPS connectivity"
        "Firewall inspection"
    )

    local results=(
        "$connectivity_result"
        "$dns_result"
        "$ip_result"
        "$port_result"
        "$firewall_result"
    )

    local i

    for i in "${!names[@]}"; do

        if (( results[i] == 0 )); then

            printf "%-25s ${GREEN}[PASS]${NC}\n" \
                "${names[$i]}"

            passed=$((passed + 1))

        else

            printf "%-25s ${YELLOW}[REVIEW]${NC}\n" \
                "${names[$i]}"

        fi

    done

    separator

    field "Tests completed" "5"
    field "Tests passed" "$passed"
    field "Require review" "$((5 - passed))"

    echo
    info "Firewall inspection passing does not imply security."

    success "Diagnostic procedure completed."

    field "Report" "$LOG"

    echo

    local answer

    read -rp "[F] View full session report | [Enter] Main menu: " answer

    if [[ "$answer" == "f" || "$answer" == "F" ]]; then

        local report_snapshot

        report_snapshot=$(cat "$LOG")

        header "SESSION REPORT"

        printf '%s\n' "$report_snapshot"

        pause

    fi
}

# ==============================================
# 7. REPORT MANAGEMENT
# ==============================================

report_menu() {

    local answer report_snapshot

    header "DIAGNOSTIC REPORT"

    field "Current report" "$(pwd)/$LOG"

    echo
    info "Recent reports:"

    ls -lht logs/ | head -n 6

    echo

    read -rp "[F] View report | [Enter] Main menu: " answer

    if [[ "$answer" == "f" || "$answer" == "F" ]]; then

        report_snapshot=$(cat "$LOG")

        printf '%s\n' "$report_snapshot"

        pause

    fi
}

# ==============================================
# MAIN MENU
# ==============================================

main_menu() {

    local choice host domain port

    while true; do

        clear_screen

        header "NETWORK TROUBLESHOOTING TOOLKIT v2.0"

        field "System" "$DISTRO"
        field "Package manager" "$PKG_MANAGER"

        separator

        echo "  1. Network Connectivity"
        echo "  2. DNS Diagnostics"
        echo "  3. IP Configuration and Routing"
        echo "  4. Port Availability"
        echo "  5. Firewall Diagnostics"
        echo "  6. Full Network Diagnostics"
        echo "  7. Diagnostic Reports"
        echo "  8. System Dependency Check"
        echo "  0. Exit"

        separator

        read -rp "Enter your choice: " choice || return

        case "$choice" in

            1)

                read -rp "Enter host or IP [8.8.8.8]: " host

                connectivity "${host:-8.8.8.8}"
                ;;

            2)

                read -rp "Enter domain [google.com]: " domain

                dns_check "${domain:-google.com}"
                ;;

            3)

                ip_check
                ;;

            4)

                read -rp "Enter hostname or IP [127.0.0.1]: " host

                read -rp "Enter TCP port: " port

                port_check "${host:-127.0.0.1}" "$port"
                ;;

            5)

                firewall_check
                ;;

            6)

                full_diagnostics
                ;;

            7)

                report_menu
                ;;

            8)

                check_dependencies

                pause
                ;;

            0)

                header "SESSION COMPLETED"

                success "Thank you for using the toolkit."

                field "Session ended" "$(date)"
                field "Report saved" "$(pwd)/$LOG"

                exit 0
                ;;

            *)

                error "Invalid choice."

                pause
                ;;

        esac

    done
}

# ==============================================
# PROGRAM ENTRY POINT
# ==============================================

clear_screen

header "NETWORK TROUBLESHOOTING TOOLKIT v2.0"

info "Cross-platform Linux and macOS diagnostics."

field "Session started" "$(date)"

if ! check_dependencies; then

    error "Toolkit initialization failed."

    suggestion "Install missing dependencies and restart."

    exit 1

fi

echo
success "Toolkit initialization completed."

pause

main_menu
