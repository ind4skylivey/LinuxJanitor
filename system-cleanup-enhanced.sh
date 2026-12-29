#!/bin/bash

################################################################################
# Enhanced Linux System Cleanup Script - Power User Edition
# 
# A comprehensive system cleanup automation tool with advanced features:
# - Multi-distro support with robust detection
# - 3 Aggressiveness Modes (Safe, Standard, Aggressive)
# - Dev Junk Cleanup (Cargo, Go, npm, Gradle, Maven, VS Code)
# - Electron/Heavy Apps Cleanup (Discord, Slack, Spotify)
# - Kernel Assassin (Old kernel removal)
# - Real-time progress visualization & Reporting
# - Snap & Flatpak cleanup
# - Telegram cache cleanup
# - Core dump & crash report cleanup
# - /var/log old file cleanup
# - /tmp & /var/tmp cleanup
# - pnpm/yarn/bun cache cleanup
# - Debtap & pkgfile cache (Arch)
# - paccache support (smart pacman cache)
# - fwupd cache cleanup
# - Config persistence (saves/loads settings)
# - Self-maintenance (auto-clean old reports)
#
# Supported Distributions:
#   - Arch-based: Arch, Manjaro, CachyOS, EndeavourOS
#   - Debian-based: Debian, Ubuntu, Linux Mint, Pop!_OS
#   - RHEL-based: Fedora, RHEL, CentOS, Rocky, AlmaLinux
#   - SUSE-based: openSUSE Leap, Tumbleweed
#   - Gentoo
#
# Author: iL1v3y by S1B Gr0up
# Version: 3.0
# License: MIT
################################################################################

set -o pipefail

################################################################################
# GLOBAL CONSTANTS
################################################################################

readonly SCRIPT_VERSION="3.0"
readonly SCRIPT_NAME="System Cleanup Enhanced"
# Config directories - set dynamically based on TARGET_USER
CONFIG_DIR=""

################################################################################
# COLOR DEFINITIONS
################################################################################

readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[1;33m'
readonly BLUE='\033[0;34m'
readonly PURPLE='\033[0;35m'
readonly CYAN='\033[0;36m'
readonly WHITE='\033[1;37m'
readonly BOLD='\033[1m'
readonly DIM='\033[2m'
readonly UNDERLINE='\033[4m'
readonly NC='\033[0m'

################################################################################
# PROTECTED CACHE DIRECTORIES (never deleted by any cleanup level)
################################################################################

readonly -a PROTECTED_CACHE_DIRS=(
    "nvim"
    "helix"
    "zellij"
    "vim"
    "emacs"
    "kitty"
    "alacritty"
    "tmux"
    "zen"
    "fish"
    "mesa_shader_cache"
    "fontconfig"
    "starship"
)

################################################################################
# GLOBAL VARIABLES
################################################################################

DISTRO=""
DISTRO_NAME=""
DISTRO_VERSION=""
DISTRO_ARCH=""
TARGET_USER=$(whoami)
TARGET_HOME=$(eval echo ~$TARGET_USER)
CONTAINER_RUNTIME=""
ALL_USERS_MODE=false
SPACE_BEFORE=0
SPACE_AFTER=0
SPACE_FREED=0
TOTAL_FREED=0
FREED_LOG=""
PACKAGES_REMOVED=0
INTERACTIVE_MODE=false
AUTO_YES=false
DRY_RUN_MODE=false
VERBOSE_MODE=false
ENABLE_BACKUP=true
PARALLEL_EXECUTION=false
CLEANUP_LEVEL="standard" # Default level: safe, standard, aggressive

################################################################################
# CONFIGURATION DEFAULTS
################################################################################

declare -g -A CONFIG=(
    [journal_retention]="2weeks"
    # Standard
    [enable_package_cache]="true"
    [enable_orphaned_packages]="true"
    [enable_journal_cleanup]="true"
    [enable_user_cache]="true"
    [enable_browser_cache]="true"
    [enable_thumbnails]="true"
    [enable_trash]="true"
    [enable_pip_cache]="true"
    [enable_npm_cache]="true"
    # Aggressive / Specific
    [enable_dev_tools]="false"
    [enable_electron_apps]="false"
    [enable_docker_cleanup]="false"
    [enable_docker_volumes]="false"
    [enable_old_kernels]="false"
    [enable_var_log]="false"
    [enable_snap]="false"
    [enable_flatpak]="false"
    [enable_telegram]="false"
    [enable_temp_dirs]="false"
    [enable_coredumps]="false"
    [enable_fwupd]="false"
    [enable_js_managers]="false"
    [enable_paccache]="false"
    [enable_debtap]="false"
    [enable_pkgfile]="false"
    [paccache_keep]="2"
    
    [backup_enabled]="true"
    [parallel_execution]="true"
)

################################################################################
# UTILITY FUNCTIONS
################################################################################

print_status() { echo -e "${DIM}[$(date '+%H:%M:%S')]${NC} ${BOLD}${CYAN}[INFO]${NC} ${WHITE}$1${NC}"; }
print_success() { echo -e "${DIM}[$(date '+%H:%M:%S')]${NC} ${BOLD}${GREEN}[SUCCESS]${NC} ${WHITE}$1${NC}"; }
print_warning() { echo -e "${DIM}[$(date '+%H:%M:%S')]${NC} ${BOLD}${YELLOW}[WARNING]${NC} ${WHITE}$1${NC}"; }
print_error() { echo -e "${DIM}[$(date '+%H:%M:%S')]${NC} ${BOLD}${RED}[ERROR]${NC} ${WHITE}$1${NC}" >&2; }
print_header() { echo -e "${BOLD}${PURPLE}$1${NC}"; }
print_verbose() { [ "$VERBOSE_MODE" = true ] && print_status "$1"; }

show_spinner() {
    local pid=$1
    local message=$2
    if [ "$INTERACTIVE_MODE" = true ]; then
        echo -ne "  ${CYAN}▶${NC} ${WHITE}${message}${NC}"
        wait $pid
        local exit_code=$?
        if [ $exit_code -eq 0 ]; then
            echo -e "\r  ${GREEN}✓${NC} ${WHITE}${message}${NC}"
        else
            echo -e "\r  ${RED}✗${NC} ${WHITE}${message}${NC}"
        fi
        return $exit_code
    fi
    local delay=0.1
    local spinstr='⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏'
    tput civis
    while ps -p $pid > /dev/null 2>&1; do
        local temp=${spinstr#?}
        printf " ${CYAN}[%c]${NC} ${WHITE}%s${NC}\r" "$spinstr" "$message"
        local spinstr=$temp${spinstr%"$temp"}
        sleep $delay
    done
    tput cnorm
    wait $pid
    local exit_code=$?
    printf "    \r"
    return $exit_code
}

command_exists() { command -v "$1" >/dev/null 2>&1; }
is_root() { [ "$(id -u)" -eq 0 ]; }

# Get home directory for any user
get_user_home() {
    local user="$1"
    getent passwd "$user" 2>/dev/null | cut -d: -f6
}

# Resolve target user and home
resolve_target_user() {
    if [ -n "$TARGET_USER" ]; then
        local home
        home=$(get_user_home "$TARGET_USER")
        if [ -n "$home" ]; then
            TARGET_HOME="$home"
        else
            print_error "User '$TARGET_USER' not found. Using current user."
            TARGET_USER=$(whoami)
            TARGET_HOME=$(eval echo ~$TARGET_USER)
        fi
    else
        TARGET_USER=$(whoami)
        TARGET_HOME=$(eval echo ~$TARGET_USER)
    fi
    print_status "Target user: $TARGET_USER (home: $TARGET_HOME)"
}

# System users to exclude (never clean these)
readonly -a EXCLUDED_USERS=(
    "root" "daemon" "bin" "sys" "games" "man" 
    "lp" "mail" "news" "uucp" "proxy" "bind"
    "dbus" "http" "https" "gitlab" "mysql"
    "postgresql" "redis" "mongodb" "nobody"
)

# Get list of valid system users (real human users only)
get_system_users() {
    local users=()
    while IFS=: read -r username _ _ _ _ home shell; do
        # Skip excluded users
        local skip=false
        for excluded in "${EXCLUDED_USERS[@]}"; do
            if [ "$username" = "$excluded" ]; then
                skip=true
                break
            fi
        done
        [ "$skip" = true ] && continue

        # Skip users without valid home or with nologin/false
        if [ -z "$home" ] || [ ! -d "$home" ]; then
            continue
        fi

        if [ "$shell" = "/bin/false" ] || [ "$shell" = "/usr/sbin/nologin" ] || [ "$shell" = "/usr/bin/nologin" ]; then
            continue
        fi

        users+=("$username")
    done < <(getent passwd)

    printf '%s\n' "${users[@]}"
}

# Run cleanup for a single user (used by --all-users mode)
cleanup_single_user() {
    local user="$1"

    TARGET_USER="$user"
    TARGET_HOME=$(get_user_home "$user")

    if [ -z "$TARGET_HOME" ] || [ ! -d "$TARGET_HOME" ]; then
        print_warning "Skipping $user: no valid home directory"
        return 1
    fi

    CONFIG_DIR="$TARGET_HOME/.config/system-cleanup"
    CONFIG_FILE="$CONFIG_DIR/config.conf"
    LOG_DIR="$CONFIG_DIR/logs"
    BACKUP_DIR="$CONFIG_DIR/backups"
    REPORT_DIR="$CONFIG_DIR/reports"

    initialize_directories

    print_status "Processing user: $user (home: $TARGET_HOME)"
    run_user_cleanup_logic
    print_success "Cleanup completed for: $user"
}

# Process all users (--all-users mode)
process_all_users() {
    print_header "\n>>> Processing All Users"
    
    # Get list of users
    local users
    users=$(get_system_users)
    
    if [ -z "$users" ]; then
        print_warning "No valid users found to process"
        return 0
    fi
    
    local user_count
    user_count=$(echo "$users" | wc -l)
    print_status "Found $user_count users to process"
    
    echo "$users" | while read -r user; do
        [ -z "$user" ] && continue
        print_status "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
        print_status "User: $user"

        if [ "$DRY_RUN_MODE" = true ]; then
            cleanup_single_user "$user"
        elif ask_yes_no "Clean cache for user '$user'?" "y"; then
            cleanup_single_user "$user"
        else
            print_status "Skipped: $user"
        fi
    done
}

get_size_human() { [ -e "$1" ] && du -sh "$1" 2>/dev/null | head -1 | cut -f1 || echo "0"; }
get_size_bytes() { local v; v=$(du -sb "$1" 2>/dev/null | head -1 | cut -f1); echo "${v:-0}"; }
get_size_bytes_sudo() { local v; v=$(sudo du -sb "$1" 2>/dev/null | head -1 | cut -f1); echo "${v:-0}"; }
get_available_space_bytes() { df -B1 / | awk 'NR==2 {print $4}'; }

track_freed() {
    local bytes=$1
    if [ "$bytes" -gt 0 ] 2>/dev/null && [ -n "$FREED_LOG" ]; then
        echo "$bytes" >> "$FREED_LOG"
    fi
}

sum_all_freed() {
    if [ -n "$FREED_LOG" ] && [ -f "$FREED_LOG" ]; then
        local total=0
        while read -r line; do
            total=$((total + line))
        done < "$FREED_LOG"
        TOTAL_FREED=$total
        rm -f "$FREED_LOG"
    fi
}

bytes_to_human() {
    local bytes=$1
    if [ $bytes -lt 1024 ]; then echo "${bytes}B"
    elif [ $bytes -lt 1048576 ]; then echo "$((bytes / 1024))KB"
    elif [ $bytes -lt 1073741824 ]; then echo "$((bytes / 1048576))MB"
    else echo "$((bytes / 1073741824))GB"; fi
}

ask_yes_no() {
    local question=$1
    local default=${2:-"n"}
    [ "$DRY_RUN_MODE" = true ] && return 1
    [ "$AUTO_YES" = true ] && return 0
    if [ "$INTERACTIVE_MODE" = false ]; then
        [ "$default" = "y" ] && return 0 || return 1
    fi
    
    local prompt
    [ "$default" = "y" ] && prompt="[Y/n]" || prompt="[y/N]"
    
    local answer
    read -p "$(echo -e ${CYAN}${question}${NC} ${prompt}: )" answer
    answer=${answer:-$default}
    [[ "$answer" =~ ^[Yy] ]]
}

################################################################################
# CONFIGURATION & LEVELS
################################################################################

initialize_directories() { mkdir -p "$CONFIG_DIR" "$LOG_DIR" "$BACKUP_DIR" "$REPORT_DIR" 2>/dev/null || true; }

trim_whitespace() {
    local value="$1"
    value="${value#"${value%%[![:space:]]*}"}"
    value="${value%"${value##*[![:space:]]}"}"
    printf '%s' "$value"
}

load_config() {
    if [ -f "$CONFIG_FILE" ]; then
        print_status "Loading saved configuration from $CONFIG_FILE"
        while IFS='=' read -r key value; do
            [[ "$key" =~ ^[[:space:]]*# ]] && continue
            [[ -z "$key" ]] && continue
            key=$(trim_whitespace "$key")
            value=$(trim_whitespace "$value")
            if [ -n "$key" ] && [ -n "$value" ]; then
                CONFIG[$key]="$value"
            fi
        done < "$CONFIG_FILE"
        print_success "Configuration loaded"
    fi
    apply_config_globals
}

apply_config_globals() {
    if [[ "${CONFIG["paccache_keep"]}" =~ ^[0-9]+$ ]]; then
        :
    else
        CONFIG["paccache_keep"]="2"
    fi

    if [ "${CONFIG["parallel_execution"]}" = "true" ]; then
        PARALLEL_EXECUTION=true
    else
        PARALLEL_EXECUTION=false
    fi

    if [ "${CONFIG["backup_enabled"]}" = "true" ]; then
        ENABLE_BACKUP=true
    else
        ENABLE_BACKUP=false
    fi
}

escape_for_sed() {
    printf '%s' "$1" | sed -e 's/[&|]/\\&/g' -e 's|/|\\/|g'
}

save_config() {
    mkdir -p "$CONFIG_DIR" 2>/dev/null
    {
        echo "# LinuxJanitor v${SCRIPT_VERSION} Configuration"
        echo "# Generated: $(date)"
        echo "# Edit manually or use the interactive menu"
        echo ""
        for key in "${!CONFIG[@]}"; do
            echo "$key=${CONFIG[$key]}"
        done
    } | sort > "$CONFIG_FILE"
    print_success "Configuration saved to $CONFIG_FILE"
}

# Set configuration based on Aggressiveness Level
configure_cleanup_level() {
    print_status "Configuring for level: ${BOLD}${YELLOW}${CLEANUP_LEVEL^^}${NC}"
    
    case $CLEANUP_LEVEL in
        "safe")
            CONFIG["enable_package_cache"]="false"
            CONFIG["enable_orphaned_packages"]="false"
            CONFIG["enable_journal_cleanup"]="false"
            CONFIG["enable_user_cache"]="true"
            CONFIG["enable_browser_cache"]="true"
            CONFIG["enable_thumbnails"]="true"
            CONFIG["enable_trash"]="true"
            CONFIG["enable_pip_cache"]="false"
            CONFIG["enable_npm_cache"]="false"
            CONFIG["enable_dev_tools"]="false"
            CONFIG["enable_electron_apps"]="true" # Safe to clean caches
            CONFIG["enable_docker_cleanup"]="false"
            CONFIG["enable_docker_volumes"]="false"
            CONFIG["enable_old_kernels"]="false"
            CONFIG["enable_var_log"]="false"
            CONFIG["enable_snap"]="false"
            CONFIG["enable_flatpak"]="false"
            CONFIG["enable_telegram"]="false"
            CONFIG["enable_temp_dirs"]="false"
            CONFIG["enable_coredumps"]="false"
            CONFIG["enable_fwupd"]="false"
            CONFIG["enable_js_managers"]="false"
            CONFIG["enable_paccache"]="false"
            CONFIG["enable_debtap"]="false"
            CONFIG["enable_pkgfile"]="false"
            ;; 
        "standard")
            CONFIG["enable_package_cache"]="true"
            CONFIG["enable_orphaned_packages"]="true"
            CONFIG["enable_journal_cleanup"]="true"
            CONFIG["enable_user_cache"]="true"
            CONFIG["enable_browser_cache"]="true"
            CONFIG["enable_thumbnails"]="true"
            CONFIG["enable_trash"]="true"
            CONFIG["enable_pip_cache"]="true"
            CONFIG["enable_npm_cache"]="true"
            CONFIG["enable_dev_tools"]="false" # Dev tools usually manual in standard
            CONFIG["enable_electron_apps"]="true"
            CONFIG["enable_docker_cleanup"]="false"
            CONFIG["enable_docker_volumes"]="false"
            CONFIG["enable_old_kernels"]="false"
            CONFIG["enable_var_log"]="false"
            CONFIG["enable_snap"]="true"
            CONFIG["enable_flatpak"]="true"
            CONFIG["enable_telegram"]="true"
            CONFIG["enable_temp_dirs"]="true"
            CONFIG["enable_coredumps"]="true"
            CONFIG["enable_fwupd"]="true"
            CONFIG["enable_var_log"]="false"
            CONFIG["enable_js_managers"]="true"
            CONFIG["enable_paccache"]="true"
            CONFIG["enable_debtap"]="true"
            CONFIG["enable_pkgfile"]="false"
            ;; 
        "aggressive")
            CONFIG["enable_package_cache"]="true"
            CONFIG["enable_orphaned_packages"]="true"
            CONFIG["enable_journal_cleanup"]="true"
            CONFIG["enable_user_cache"]="true"
            CONFIG["enable_browser_cache"]="true"
            CONFIG["enable_thumbnails"]="true"
            CONFIG["enable_trash"]="true"
            CONFIG["enable_pip_cache"]="true"
            CONFIG["enable_npm_cache"]="true"
            CONFIG["enable_dev_tools"]="true"
            CONFIG["enable_electron_apps"]="true"
            CONFIG["enable_docker_cleanup"]="true"
            CONFIG["enable_docker_volumes"]="true" # Dangerous!
            CONFIG["enable_old_kernels"]="true"    # Dangerous!
            CONFIG["journal_retention"]="1d"       # Aggressive retention
            CONFIG["enable_snap"]="true"
            CONFIG["enable_flatpak"]="true"
            CONFIG["enable_telegram"]="true"
            CONFIG["enable_temp_dirs"]="true"
            CONFIG["enable_coredumps"]="true"
            CONFIG["enable_fwupd"]="true"
            CONFIG["enable_var_log"]="true"
            CONFIG["enable_js_managers"]="true"
            CONFIG["enable_paccache"]="true"
            CONFIG["paccache_keep"]="1"          # Aggressive: keep only current version
            CONFIG["enable_debtap"]="true"
            CONFIG["enable_pkgfile"]="true"
            ;; 
    esac
}

################################################################################
# DISTRIBUTION DETECTION
################################################################################

detect_distro() {
    print_status "Detecting Linux distribution..."
    if [ -f /etc/os-release ]; then
        source /etc/os-release
        DISTRO=$ID
        DISTRO_NAME=$PRETTY_NAME
        DISTRO_VERSION=$VERSION_ID
    else
        DISTRO="unknown"
        DISTRO_NAME="Unknown"
    fi
    DISTRO_ARCH=$(uname -m)
    print_success "Detected: ${BOLD}${YELLOW}$DISTRO_NAME${NC} ($DISTRO_ARCH)"
}

################################################################################
# BACKUP & STATS
################################################################################

create_backup() {
    [ "${CONFIG["backup_enabled"]}" != "true" ] && return 0
    [ "$ENABLE_BACKUP" != true ] && return 0
    
    print_status "Creating package list backup..."
    local backup_file="$BACKUP_DIR/backup_$(date +%Y%m%d_%H%M%S).log"
    
    {
        echo "# System Cleanup Backup - $DISTRO_NAME - $(date)"
        if command_exists pacman; then pacman -Qq; 
        elif command_exists dpkg; then dpkg --get-selections; 
        elif command_exists dnf; then dnf list installed; 
        elif command_exists rpm; then rpm -qa; fi
    } > "$backup_file" 2>/dev/null
    
    print_success "Backup created: $backup_file"
}

initialize_stats() { TOTAL_FREED=0; SPACE_BEFORE=$(get_available_space_bytes); PACKAGES_REMOVED=0; FREED_LOG="$LOG_DIR/.freed_bytes_$$"; rm -f "$FREED_LOG"; touch "$FREED_LOG"; }
update_stats() { SPACE_AFTER=$(get_available_space_bytes); sum_all_freed; SPACE_FREED=$TOTAL_FREED; rm -f "$FREED_LOG" 2>/dev/null; }

################################################################################
# CLEANUP FUNCTIONS
################################################################################

# --- DEV TOOLS CLEANUP (NEW) ---
clean_dev_tools() {
    [ "${CONFIG["enable_dev_tools"]}" != "true" ] && return 0
    print_header "\n>>> Cleaning Development Tools"
    
    local freed_total=0

    # Cargo (Rust)
    if [ -d "$TARGET_HOME/.cargo/registry" ]; then
        local size=$(get_size_human "$TARGET_HOME/.cargo/registry")
        local size_bytes=$(du -sb "$TARGET_HOME/.cargo/registry" 2>/dev/null | cut -f1)
        if [ "$DRY_RUN_MODE" = true ]; then
            print_status "[DRY RUN] Would clean Cargo registry ($size)"
        elif ask_yes_no "Clean Cargo registry ($size)? (Will re-download dependencies)" "n"; then
            rm -rf "$TARGET_HOME/.cargo/registry"/*
            freed_total=$((freed_total + ${size_bytes:-0}))
            print_success "Cargo registry cleaned"
        fi
    fi

    # Go
    if command_exists go; then
        local go_cache=$(go env GOCACHE 2>/dev/null)
        if [ -d "$go_cache" ]; then
            local size_bytes=$(du -sb "$go_cache" 2>/dev/null | cut -f1)
             if [ "$DRY_RUN_MODE" = true ]; then
                print_status "[DRY RUN] Would run 'go clean -modcache'"
            elif ask_yes_no "Clean Go module cache?" "n"; then
                go clean -modcache
                freed_total=$((freed_total + ${size_bytes:-0}))
                print_success "Go module cache cleaned"
            fi
        fi
    fi

    # Gradle
    if [ -d "$TARGET_HOME/.gradle/caches" ]; then
        local size=$(get_size_human "$TARGET_HOME/.gradle/caches")
        local size_bytes=$(du -sb "$TARGET_HOME/.gradle/caches" 2>/dev/null | cut -f1)
        if [ "$DRY_RUN_MODE" = true ]; then
             print_status "[DRY RUN] Would clean Gradle caches ($size)"
        elif ask_yes_no "Clean Gradle caches ($size)?" "n"; then
            rm -rf "$TARGET_HOME/.gradle/caches"/*
            freed_total=$((freed_total + ${size_bytes:-0}))
            print_success "Gradle caches cleaned"
        fi
    fi

    # Maven
    if [ -d "$TARGET_HOME/.m2/repository" ]; then
        local size=$(get_size_human "$TARGET_HOME/.m2/repository")
        local size_bytes=$(du -sb "$TARGET_HOME/.m2/repository" 2>/dev/null | cut -f1)
        if [ "$DRY_RUN_MODE" = true ]; then
             print_status "[DRY RUN] Would clean Maven repository ($size)"
        elif ask_yes_no "Clean Maven repository ($size)?" "n"; then
            rm -rf "$TARGET_HOME/.m2/repository"/*
            freed_total=$((freed_total + ${size_bytes:-0}))
            print_success "Maven repository cleaned"
        fi
    fi
    
    # VS Code Workspace Storage (Accumulates junk from old projects)
    if [ -d "$TARGET_HOME/.config/Code/User/workspaceStorage" ]; then
        local size=$(get_size_human "$TARGET_HOME/.config/Code/User/workspaceStorage")
        local size_bytes=$(du -sb "$TARGET_HOME/.config/Code/User/workspaceStorage" 2>/dev/null | cut -f1)
        if [ "$DRY_RUN_MODE" = true ]; then
             print_status "[DRY RUN] Would clean old VS Code workspaces ($size)"
        elif ask_yes_no "Clean VS Code Workspace Storage ($size)? (Resets window states for old projects)" "n"; then
            # Delete folders older than 30 days
            find "$TARGET_HOME/.config/Code/User/workspaceStorage" -mindepth 1 -maxdepth 1 -mtime +30 -exec rm -rf {} + 2>/dev/null
            local new_bytes=$(du -sb "$TARGET_HOME/.config/Code/User/workspaceStorage" 2>/dev/null | cut -f1)
            freed_total=$((freed_total + ${size_bytes:-0} - ${new_bytes:-0}))
            print_success "Old VS Code workspaces (>30 days) cleaned"
        fi
    fi

    track_freed $freed_total
}

clean_browser_cache() {
    [ "${CONFIG["enable_browser_cache"]}" != "true" ] && return 0
    print_header "\n>>> Cleaning Browser Caches"

    local -a browser_paths=(
        "$TARGET_HOME/.cache/mozilla"
        "$TARGET_HOME/.cache/chromium"
        "$TARGET_HOME/.cache/google-chrome"
        "$TARGET_HOME/.cache/BraveSoftware"
        "$TARGET_HOME/.cache/opera"
        "$TARGET_HOME/.cache/vivaldi"
        "$TARGET_HOME/.cache/msedge"
    )

    local freed_total=0
    for path in "${browser_paths[@]}"; do
        if [ -d "$path" ]; then
            local size=$(get_size_human "$path")
            local size_bytes=$(du -sb "$path" 2>/dev/null | cut -f1)
            if [ "$DRY_RUN_MODE" = true ]; then
                print_status "[DRY RUN] Would clean browser cache ($path, $size)"
            else
                find "$path" -mindepth 1 -maxdepth 1 -exec rm -rf {} + 2>/dev/null
                freed_total=$((freed_total + ${size_bytes:-0}))
                print_success "Cleaned browser cache ($path, $size)"
            fi
        fi
    done
    track_freed $freed_total
}

clean_pip_cache() {
    [ "${CONFIG["enable_pip_cache"]}" != "true" ] && return 0
    print_header "\n>>> Cleaning pip Cache"

    if command_exists pip; then
        if [ "$DRY_RUN_MODE" = true ]; then
            print_status "[DRY RUN] Would run 'pip cache purge'"
        else
            pip cache purge > /dev/null 2>&1 && print_success "pip cache purged"
        fi
        return 0
    fi

    if [ -d "$TARGET_HOME/.cache/pip" ]; then
        local size=$(get_size_human "$TARGET_HOME/.cache/pip")
        local size_bytes=$(du -sb "$TARGET_HOME/.cache/pip" 2>/dev/null | cut -f1)
        if [ "$DRY_RUN_MODE" = true ]; then
            print_status "[DRY RUN] Would clean pip cache ($size)"
        else
            rm -rf "$TARGET_HOME/.cache/pip"/*
            track_freed ${size_bytes:-0}
            print_success "pip cache cleaned ($size)"
        fi
    fi
}

clean_npm_cache() {
    [ "${CONFIG["enable_npm_cache"]}" != "true" ] && return 0
    print_header "\n>>> Cleaning npm Cache"

    if command_exists npm; then
        local npm_cache="$TARGET_HOME/.npm"
        local size_bytes=0
        [ -d "$npm_cache" ] && size_bytes=$(du -sb "$npm_cache" 2>/dev/null | cut -f1)
        if [ "$DRY_RUN_MODE" = true ]; then
            print_status "[DRY RUN] Would run 'npm cache clean --force'"
        else
            npm cache clean --force > /dev/null 2>&1
            track_freed ${size_bytes:-0}
            print_success "npm cache cleaned"
        fi
    fi
}

# --- ELECTRON/HEAVY APPS CLEANUP (NEW) ---
clean_electron_apps() {
    [ "${CONFIG["enable_electron_apps"]}" != "true" ] && return 0
    print_header "\n>>> Cleaning Electron & Heavy Apps"
    
    declare -A apps=(
        ["Discord"]="$TARGET_HOME/.config/discord/Cache"
        ["Slack"]="$TARGET_HOME/.config/Slack/Cache"
        ["Spotify"]="$TARGET_HOME/.cache/spotify"
        ["Zoom"]="$TARGET_HOME/.cache/zoom"
        ["Code Cache"]="$TARGET_HOME/.config/Code/Cache"
        ["Chrome"]="$TARGET_HOME/.cache/google-chrome"
    )
    
    local freed_total=0
    for app in "${!apps[@]}"; do
        local path="${apps[$app]}"
        if [ -d "$path" ]; then
            local size=$(get_size_human "$path")
            local size_bytes=$(du -sb "$path" 2>/dev/null | cut -f1)
            if [ "$size" != "0" ]; then
                if [ "$DRY_RUN_MODE" = true ]; then
                    print_status "[DRY RUN] Would clean $app cache ($size)"
                else
                    rm -rf "$path/"* 2>/dev/null
                    freed_total=$((freed_total + ${size_bytes:-0}))
                    print_success "Cleaned $app cache ($size)"
                fi
            fi
        fi
    done
    track_freed $freed_total
}

# --- PACMAN ADVANCED CACHE (v3.0) ---
clean_paccache() {
    [ "${CONFIG["enable_paccache"]}" != "true" ] && return 0
    case $DISTRO in
        "arch"|"manjaro"|"cachyos"|"endeavouros")
            print_status "Cleaning pacman cache (keeping ${CONFIG["paccache_keep"]:-2} versions)..."
            if command_exists paccache; then
                local cache_size=$(sudo du -sh /var/cache/pacman/pkg/ 2>/dev/null | cut -f1)
                local cache_bytes=$(get_size_bytes_sudo /var/cache/pacman/pkg/)
                if [ "$DRY_RUN_MODE" = true ]; then
                    print_status "[DRY RUN] Would run paccache -rk${CONFIG["paccache_keep"]:-2} ($cache_size)"
                else
                    (sudo paccache -rk${CONFIG["paccache_keep"]:-2} > /dev/null 2>&1) &
                    show_spinner $! "Cleaning pacman cache (keeping ${CONFIG["paccache_keep"]:-2} versions)..."
                    local new_size=$(sudo du -sh /var/cache/pacman/pkg/ 2>/dev/null | cut -f1)
                    local new_bytes=$(get_size_bytes_sudo /var/cache/pacman/pkg/)
                    local freed=$((cache_bytes - new_bytes))
                    track_freed $freed
                    print_success "Pacman cache: $cache_size → $new_size"
                fi
            else
                print_warning "paccache not found. Install pacman-contrib: sudo pacman -S pacman-contrib"
            fi
            ;;
    esac
}

# --- DEBTAP CACHE (v3.0) ---
clean_debtap() {
    [ "${CONFIG["enable_debtap"]}" != "true" ] && return 0
    case $DISTRO in
        "arch"|"manjaro"|"cachyos"|"endeavouros")
            if [ -d "/var/cache/debtap" ]; then
                local size=$(sudo du -sh /var/cache/debtap/ 2>/dev/null | cut -f1)
                local size_bytes=$(sudo du -sb /var/cache/debtap/ 2>/dev/null | cut -f1)
                if [ "$DRY_RUN_MODE" = true ]; then
                    print_status "[DRY RUN] Would clean debtap cache ($size)"
                else
                    sudo rm -rf /var/cache/debtap/* 2>/dev/null
                    track_freed ${size_bytes:-0}
                    print_success "Debtap cache cleaned ($size)"
                fi
            fi
            ;;
    esac
}

# --- PKGFILE CACHE (v3.0) ---
clean_pkgfile() {
    [ "${CONFIG["enable_pkgfile"]}" != "true" ] && return 0
    case $DISTRO in
        "arch"|"manjaro"|"cachyos"|"endeavouros")
            if [ -d "/var/cache/pkgfile" ]; then
                local size=$(sudo du -sh /var/cache/pkgfile/ 2>/dev/null | cut -f1)
                local size_bytes=$(sudo du -sb /var/cache/pkgfile/ 2>/dev/null | cut -f1)
                if [ "$DRY_RUN_MODE" = true ]; then
                    print_status "[DRY RUN] Would clean pkgfile cache ($size)"
                else
                    sudo rm -rf /var/cache/pkgfile/* 2>/dev/null
                    track_freed ${size_bytes:-0}
                    print_success "Pkgfile cache cleaned ($size)"
                fi
            fi
            ;;
    esac
}

# --- SNAP CLEANUP (v3.0) ---
clean_snap() {
    [ "${CONFIG["enable_snap"]}" != "true" ] && return 0
    command_exists snap || return 0
    print_header "\n>>> Cleaning Snap"

    if [ -d "/var/lib/snapd/cache" ]; then
        local cache_size=$(sudo du -sh /var/lib/snapd/cache/ 2>/dev/null | cut -f1)
        local cache_bytes=$(sudo du -sb /var/lib/snapd/cache/ 2>/dev/null | cut -f1)
        if [ "$DRY_RUN_MODE" = true ]; then
            print_status "[DRY RUN] Would clean snap cache ($cache_size)"
        else
            sudo rm -rf /var/lib/snapd/cache/* 2>/dev/null
            track_freed ${cache_bytes:-0}
            print_success "Snap download cache cleaned ($cache_size)"
        fi
    fi

    if [ "$DRY_RUN_MODE" = true ]; then
        print_status "[DRY RUN] Would remove disabled snap revisions"
    else
        local disabled_count=0
        while read -r snap_name snap_rev; do
            if [ -n "$snap_name" ] && [ -n "$snap_rev" ]; then
                sudo snap remove "$snap_name" --revision="$snap_rev" > /dev/null 2>&1
                ((disabled_count++))
            fi
        done < <(snap list --all 2>/dev/null | awk '/disabled/{print $1, $3}')
        if [ $disabled_count -gt 0 ]; then
            print_success "Removed $disabled_count disabled snap revision(s)"
        else
            print_status "No disabled snap revisions found"
        fi
    fi
}

# --- FLATPAK CLEANUP (v3.0) ---
clean_flatpak() {
    [ "${CONFIG["enable_flatpak"]}" != "true" ] && return 0
    command_exists flatpak || return 0
    print_header "\n>>> Cleaning Flatpak"

    if [ "$DRY_RUN_MODE" = true ]; then
        print_status "[DRY RUN] Would run 'flatpak uninstall --unused'"
    else
        local unused=$(flatpak list --unused 2>/dev/null | wc -l)
        if [ "$unused" -gt 0 ]; then
            print_status "Found $unused unused Flatpak runtimes/apps"
            flatpak uninstall --unused -y > /dev/null 2>&1
            # Flatpak doesn't easily report freed bytes; skip tracking
            print_success "Removed $unused unused Flatpak items"
        else
            print_status "No unused Flatpak items found"
        fi
    fi
}

# --- TELEGRAM CACHE (v3.0) ---
clean_telegram() {
    [ "${CONFIG["enable_telegram"]}" != "true" ] && return 0
    print_header "\n>>> Cleaning Telegram"

    local tg_paths=(
        "$TARGET_HOME/.local/share/TelegramDesktop/tdata/user_data/cache"
        "$TARGET_HOME/.local/share/TelegramDesktop/tdata/emoji"
        "$TARGET_HOME/.local/share/TelegramDesktop/tdata/user_data/media_cache"
        "$TARGET_HOME/.local/share/TelegramDesktop/tdata/temp"
    )

    local total_size=0
    for tg_path in "${tg_paths[@]}"; do
        if [ -d "$tg_path" ]; then
            local size_bytes=$(du -sb "$tg_path" 2>/dev/null | cut -f1)
            total_size=$((total_size + size_bytes))
            if [ "$DRY_RUN_MODE" = true ]; then
                local human_size=$(get_size_human "$tg_path")
                print_status "[DRY RUN] Would clean $tg_path ($human_size)"
            else
                rm -rf "$tg_path"/* 2>/dev/null
            fi
        fi
    done

    if [ $total_size -gt 0 ]; then
        track_freed $total_size
        print_success "Telegram cache cleaned ($(bytes_to_human $total_size))"
    else
        print_status "No Telegram cache found"
    fi
}

# --- TEMP DIRECTORIES (v3.0) ---
clean_temp_dirs() {
    [ "${CONFIG["enable_temp_dirs"]}" != "true" ] && return 0
    print_header "\n>>> Cleaning Temp Directories"

    local temp_dirs=("/tmp" "/var/tmp")
    for dir in "${temp_dirs[@]}"; do
        if [ -d "$dir" ]; then
            local size=$(sudo du -sh "$dir" 2>/dev/null | cut -f1)
            local size_bytes=$(sudo du -sb "$dir" 2>/dev/null | cut -f1)
            if [ "$DRY_RUN_MODE" = true ]; then
                print_status "[DRY RUN] Would clean $dir ($size)"
            else
                sudo find "$dir" -mindepth 1 -maxdepth 1 -mtime +1 -exec rm -rf {} + 2>/dev/null
                local new_bytes=$(sudo du -sb "$dir" 2>/dev/null | cut -f1)
                local freed=$(( ${size_bytes:-0} - ${new_bytes:-0} ))
                track_freed $freed
                print_success "Cleaned $dir (files older than 1 day, was $size)"
            fi
        fi
    done
}

# --- CORE DUMPS (v3.0) ---
clean_coredumps() {
    [ "${CONFIG["enable_coredumps"]}" != "true" ] && return 0
    print_header "\n>>> Cleaning Core Dumps"

    if [ -d "/var/lib/systemd/coredump" ]; then
        local size=$(sudo du -sh /var/lib/systemd/coredump/ 2>/dev/null | cut -f1)
        local size_bytes=$(sudo du -sb /var/lib/systemd/coredump/ 2>/dev/null | cut -f1)
        if [ "$size" != "0" ] && [ -n "$size" ]; then
            if [ "$DRY_RUN_MODE" = true ]; then
                print_status "[DRY RUN] Would clean systemd coredumps ($size)"
            else
                sudo rm -rf /var/lib/systemd/coredump/* 2>/dev/null
                track_freed ${size_bytes:-0}
                print_success "Systemd coredumps cleaned ($size)"
            fi
        fi
    fi

    if [ -d "/var/crash" ]; then
        local crash_files=$(sudo find /var/crash -type f 2>/dev/null | wc -l)
        if [ "$crash_files" -gt 0 ]; then
            local size=$(sudo du -sh /var/crash/ 2>/dev/null | cut -f1)
            local size_bytes=$(sudo du -sb /var/crash/ 2>/dev/null | cut -f1)
            if [ "$DRY_RUN_MODE" = true ]; then
                print_status "[DRY RUN] Would clean $crash_files crash reports ($size)"
            else
                sudo rm -rf /var/crash/* 2>/dev/null
                track_freed ${size_bytes:-0}
                print_success "Crash reports cleaned ($crash_files files, $size)"
            fi
        fi
    fi
}

# --- FWUPD CACHE (v3.0) ---
clean_fwupd() {
    [ "${CONFIG["enable_fwupd"]}" != "true" ] && return 0
    if [ -d "/var/cache/fwupd" ]; then
        local size=$(sudo du -sh /var/cache/fwupd/ 2>/dev/null | cut -f1)
        local size_bytes=$(sudo du -sb /var/cache/fwupd/ 2>/dev/null | cut -f1)
        if [ "$size" != "0" ] && [ -n "$size" ]; then
            if [ "$DRY_RUN_MODE" = true ]; then
                print_status "[DRY RUN] Would clean fwupd cache ($size)"
            else
                sudo rm -rf /var/cache/fwupd/* 2>/dev/null
                track_freed ${size_bytes:-0}
                print_success "Fwupd cache cleaned ($size)"
            fi
        fi
    fi
}

# --- VAR LOG CLEANUP (v3.0) ---
clean_var_log() {
    [ "${CONFIG["enable_var_log"]}" != "true" ] && return 0
    print_header "\n>>> Cleaning Old Log Files"

    if [ "$DRY_RUN_MODE" = true ]; then
        local gz_count=$(sudo find /var/log -name "*.gz" 2>/dev/null | wc -l)
        local old_count=$(sudo find /var/log -name "*.old" 2>/dev/null | wc -l)
        local rotated_count=$(sudo find /var/log -name "*.1" -o -name "*.2" -o -name "*.3" 2>/dev/null | wc -l)
        print_status "[DRY RUN] Would clean: $gz_count .gz, $old_count .old, $rotated_count rotated logs"
    else
        sudo find /var/log -name "*.gz" -mtime +7 -delete 2>/dev/null
        sudo find /var/log -name "*.old" -delete 2>/dev/null
        sudo find /var/log -name "*.[0-9]" -mtime +7 -delete 2>/dev/null
        sudo find /var/log -name "*.log" -size +50M -exec truncate -s 0 {} \; 2>/dev/null
        print_success "Old log files cleaned"
    fi
}

# --- JS PACKAGE MANAGERS (v3.0) ---
clean_js_managers() {
    [ "${CONFIG["enable_js_managers"]}" != "true" ] && return 0
    print_header "\n>>> Cleaning JS Package Managers"

    local freed_total=0

    if command_exists pnpm; then
        local store_path=$(pnpm store path 2>/dev/null)
        if [ -n "$store_path" ] && [ -d "$store_path" ]; then
            local size=$(get_size_human "$store_path")
            local size_bytes=$(du -sb "$store_path" 2>/dev/null | cut -f1)
            if [ "$DRY_RUN_MODE" = true ]; then
                print_status "[DRY RUN] Would prune pnpm store ($size)"
            else
                pnpm store prune > /dev/null 2>&1
                local new_bytes=$(du -sb "$store_path" 2>/dev/null | cut -f1)
                freed_total=$((freed_total + ${size_bytes:-0} - ${new_bytes:-0}))
                print_success "pnpm store pruned ($size)"
            fi
        fi
    fi

    if command_exists yarn; then
        if [ -d "$TARGET_HOME/.cache/yarn" ]; then
            local size=$(get_size_human "$TARGET_HOME/.cache/yarn")
            local size_bytes=$(du -sb "$TARGET_HOME/.cache/yarn" 2>/dev/null | cut -f1)
            if [ "$DRY_RUN_MODE" = true ]; then
                print_status "[DRY RUN] Would clean yarn cache ($size)"
            else
                yarn cache clean > /dev/null 2>&1
                local new_bytes=$(du -sb "$TARGET_HOME/.cache/yarn" 2>/dev/null | cut -f1)
                freed_total=$((freed_total + ${size_bytes:-0} - ${new_bytes:-0}))
                print_success "Yarn cache cleaned ($size)"
            fi
        fi
    fi

    if command_exists bun; then
        local bun_cache="$TARGET_HOME/.bun/install/cache"
        if [ -d "$bun_cache" ]; then
            local size=$(get_size_human "$bun_cache")
            local size_bytes=$(du -sb "$bun_cache" 2>/dev/null | cut -f1)
            if [ "$DRY_RUN_MODE" = true ]; then
                print_status "[DRY RUN] Would clean bun cache ($size)"
            else
                bun pm cache rm > /dev/null 2>&1
                local new_bytes=$(du -sb "$bun_cache" 2>/dev/null | cut -f1)
                freed_total=$((freed_total + ${size_bytes:-0} - ${new_bytes:-0}))
                print_success "Bun cache cleaned ($size)"
            fi
        fi
    fi

    track_freed $freed_total
}

# --- SELF-REPORT CLEANUP (v3.0) ---
clean_own_reports() {
    if [ -d "$REPORT_DIR" ]; then
        local old_reports=$(find "$REPORT_DIR" -name "*.html" -mtime +30 2>/dev/null | wc -l)
        if [ "$old_reports" -gt 0 ]; then
            find "$REPORT_DIR" -name "*.html" -mtime +30 -delete 2>/dev/null
            print_status "Cleaned $old_reports old report(s) (>30 days)"
        fi
    fi
    if [ -d "$LOG_DIR" ]; then
        find "$LOG_DIR" -name "*.log" -mtime +30 -delete 2>/dev/null
    fi
    if [ -d "$BACKUP_DIR" ]; then
        find "$BACKUP_DIR" -name "*.log" -mtime +90 -delete 2>/dev/null
    fi
}

# --- KERNEL ASSASSIN (NEW) ---
clean_old_kernels() {
    [ "${CONFIG["enable_old_kernels"]}" != "true" ] && return 0
    print_header "\n>>> Kernel Assassin (Remove Old Kernels)"
    
    local current_kernel=$(uname -r)
    print_status "Current Kernel: $current_kernel"
    
    if [ "$DRY_RUN_MODE" = true ]; then
        print_status "[DRY RUN] Would attempt to remove old kernels (keeping current + 1 backup)"
        return 0
    fi

    case $DISTRO in
        "ubuntu"|"debian"|"linuxmint"|"pop")
            if ask_yes_no "Remove old kernels (keeping current)? This triggers apt autoremove." "n"; then
                 (sudo apt-get autoremove --purge -y > /dev/null 2>&1) &
                 show_spinner $! "Purging old kernels..."
                 print_success "Old kernels purged."
            fi
            ;; 
        "fedora"|"rhel"|"centos"|"almalinux")
             if ask_yes_no "Remove old kernels (keep latest 2)?" "n"; then
                 (sudo dnf remove --oldinstallonly --setopt installonly_limit=2 -y > /dev/null 2>&1) &
                 show_spinner $! "Removing old kernels..."
                 print_success "Old kernels removed."
             fi
             ;; 
        "arch"|"manjaro")
             print_warning "Kernel cleanup on Arch is risky via script. Recommendation: Use 'pacman -Sc' (already handled) or remove manual kernel packages."
             ;; 
        *)
             print_verbose "Kernel cleanup not implemented for $DISTRO"
             ;; 
    esac
}

# --- STANDARD CLEANUP WRAPPERS ---

clean_package_cache() {
    if [ "${OPTIN_PACCACHE:-false}" = true ]; then
        interactive_paccache
        return 0
    fi
    [ "${CONFIG["enable_package_cache"]}" != "true" ] && return 0
    print_status "Cleaning package cache..."

    if [ "$DRY_RUN_MODE" = true ]; then
        print_status "[DRY RUN] Would clean package manager cache for $DISTRO"
        return 0
    fi

    case $DISTRO in
        "arch"|"manjaro"|"cachyos"|"endeavouros")
            if [ "${CONFIG["enable_paccache"]}" = "true" ]; then
                print_verbose "Skipping pacman cache here; handled by paccache step"
                return 0
            fi
            if command_exists paccache; then
                (sudo paccache -rk"${CONFIG["paccache_keep"]}" --noconfirm > /dev/null 2>&1) &
            else
                (sudo pacman -Sc --noconfirm > /dev/null 2>&1) &
            fi
            show_spinner $! "Cleaning package cache..."
            ;;
        "debian"|"ubuntu"|"linuxmint"|"pop")
            (sudo apt clean && sudo apt autoclean > /dev/null 2>&1) &
            show_spinner $! "Cleaning package cache..."
            ;;
        "fedora"|"rhel"|"centos"|"almalinux"|"rocky")
            (sudo dnf clean all > /dev/null 2>&1) &
            show_spinner $! "Cleaning package cache..."
            ;;
        "opensuse-leap"|"opensuse-tumbleweed"|"opensuse")
            (sudo zypper clean --all > /dev/null 2>&1) &
            show_spinner $! "Cleaning package cache..."
            ;;
        "gentoo")
            if command_exists eclean; then
                (sudo eclean-dist -d > /dev/null 2>&1) &
                show_spinner $! "Cleaning distfiles..."
            else
                print_warning "eclean not found; install gentoolkit for Gentoo cache cleanup"
            fi
            ;;
        *)
            print_verbose "Package cache cleanup not implemented for $DISTRO"
            ;;
    esac
}

remove_orphans() {
    [ "${CONFIG["enable_orphaned_packages"]}" != "true" ] && return 0
    print_status "Checking for orphaned packages..."
    
    case $DISTRO in
        "arch"|"manjaro")
            if [ -n "$(pacman -Qtdq)" ]; then
                 if [ "$DRY_RUN_MODE" = true ]; then print_status "[DRY RUN] Would remove orphans"; else
                    if ask_yes_no "Remove orphaned packages?" "y"; then
                        sudo pacman -Rns $(pacman -Qtdq) --noconfirm > /dev/null 2>&1
                        print_success "Orphans removed"
                    fi
                 fi
            fi
            ;; 
        "debian"|"ubuntu"|"linuxmint"|"pop")
             if [ "$DRY_RUN_MODE" = true ]; then print_status "[DRY RUN] Would run apt autoremove"; else
                sudo apt autoremove -y > /dev/null 2>&1
                print_success "Auto-remove completed"
             fi
             ;;
        "fedora"|"rhel"|"centos"|"almalinux"|"rocky")
             if [ "$DRY_RUN_MODE" = true ]; then print_status "[DRY RUN] Would run dnf autoremove"; else
                sudo dnf autoremove -y > /dev/null 2>&1
                print_success "Auto-remove completed"
             fi
             ;;
        "opensuse-leap"|"opensuse-tumbleweed"|"opensuse")
             print_verbose "Orphaned package removal is not automated for openSUSE"
             ;;
    esac
}

# Detect container runtime (Podman or Docker)
detect_container_runtime() {
    local has_podman=false
    local has_docker=false
    
    command_exists podman && has_podman=true
    command_exists docker && has_docker=true
    
    if [ "$has_podman" = true ] && [ "$has_docker" = true ]; then
        print_status "Both Podman and Docker detected"
        if ask_yes_no "Which container runtime to use? (podman/docker)" "y"; then
            CONTAINER_RUNTIME="podman"
        else
            CONTAINER_RUNTIME="docker"
        fi
    elif [ "$has_podman" = true ]; then
        CONTAINER_RUNTIME="podman"
    elif [ "$has_docker" = true ]; then
        CONTAINER_RUNTIME="docker"
    else
        CONTAINER_RUNTIME=""
    fi
    
    [ -n "$CONTAINER_RUNTIME" ] && print_status "Using container runtime: $CONTAINER_RUNTIME"
}

clean_docker_enhanced() {
    [ "${CONFIG["enable_docker_cleanup"]}" != "true" ] && return 0
    
    # Detect runtime
    detect_container_runtime
    [ -z "$CONTAINER_RUNTIME" ] && return 0
    
    print_header "\n>>> Container Cleanup ($CONTAINER_RUNTIME)"
    
    # In aggressive mode, auto-confirm Docker cleanup
    local docker_default="n"
    [ "$CLEANUP_LEVEL" = "aggressive" ] && docker_default="y"
    
    if [ "$DRY_RUN_MODE" = true ]; then
        print_status "[DRY RUN] Would prune $CONTAINER_RUNTIME system"
        [ "${CONFIG["enable_docker_volumes"]}" = "true" ] && print_status "[DRY RUN] Would prune volumes (Aggressive)"
        return 0
    fi
    
    if ask_yes_no "Prune unused $CONTAINER_RUNTIME images/containers?" "$docker_default"; then
        $CONTAINER_RUNTIME system prune -af > /dev/null 2>&1
        print_success "$CONTAINER_RUNTIME system pruned"
    fi
    
    if [ "${CONFIG["enable_docker_volumes"]}" = "true" ]; then
        print_warning "Volume pruning deletes ALL unused volumes. Database data might be lost."
        if ask_yes_no "Prune unused $CONTAINER_RUNTIME VOLUMES?" "$docker_default"; then
            $CONTAINER_RUNTIME volume prune -f > /dev/null 2>&1
            print_success "$CONTAINER_RUNTIME volumes pruned"
        fi
    fi
}

clean_common_caches() {
    local freed_total=0

    if [ "$DRY_RUN_MODE" = true ]; then
        print_status "[DRY RUN] Would clean user cache, thumbnails, and trash for $TARGET_USER"
        return 0
    fi

    if [ "${CONFIG["enable_user_cache"]}" = "true" ]; then
        local cache_bytes=$(du -sb "$TARGET_HOME/.cache" 2>/dev/null | cut -f1)
        local exclude_args=()
        for dir in "${PROTECTED_CACHE_DIRS[@]}"; do
            exclude_args+=(-not -name "$dir")
        done
        find "$TARGET_HOME/.cache" -mindepth 1 -maxdepth 1 "${exclude_args[@]}" -exec rm -rf {} + 2>/dev/null
        local new_bytes=$(du -sb "$TARGET_HOME/.cache" 2>/dev/null | cut -f1)
        freed_total=$((freed_total + ${cache_bytes:-0} - ${new_bytes:-0}))
    fi
    if [ "${CONFIG["enable_thumbnails"]}" = "true" ]; then
        local thumb_bytes=0
        [ -d "$TARGET_HOME/.thumbnails" ] && thumb_bytes=$(du -sb "$TARGET_HOME/.thumbnails" 2>/dev/null | cut -f1)
        [ -d "$TARGET_HOME/.cache/thumbnails" ] && thumb_bytes=$((thumb_bytes + $(du -sb "$TARGET_HOME/.cache/thumbnails" 2>/dev/null | cut -f1)))
        rm -rf "$TARGET_HOME/.thumbnails/"* "$TARGET_HOME/.cache/thumbnails/"* 2>/dev/null
        freed_total=$((freed_total + ${thumb_bytes:-0}))
    fi
    if [ "${CONFIG["enable_trash"]}" = "true" ]; then
        local trash_bytes=$(du -sb "$TARGET_HOME/.local/share/Trash/" 2>/dev/null | cut -f1)
        rm -rf "$TARGET_HOME/.local/share/Trash/"* 2>/dev/null
        freed_total=$((freed_total + ${trash_bytes:-0}))
    fi
    track_freed $freed_total
    return 0
}

################################################################################
# EXECUTION FLOW
################################################################################

run_system_cleanup_logic() {
    clean_package_cache
    clean_paccache
    clean_debtap
    clean_pkgfile
    remove_orphans
    clean_old_kernels
    clean_docker_enhanced
    clean_snap
    clean_flatpak
    clean_fwupd
    clean_var_log
    clean_coredumps
    clean_temp_dirs

    if [ "${CONFIG["enable_journal_cleanup"]}" = "true" ]; then
        if [ "$DRY_RUN_MODE" = true ]; then
            print_status "[DRY RUN] Vacuum journal"
        else
            sudo journalctl --vacuum-time="${CONFIG["journal_retention"]}" > /dev/null 2>&1
        fi
    fi
}

run_user_cleanup_logic() {
    clean_browser_cache
    clean_pip_cache
    clean_npm_cache
    clean_common_caches
    clean_electron_apps
    clean_dev_tools
    clean_telegram
    clean_js_managers
}

run_cleanup_logic() {
    run_system_cleanup_logic

    print_status "Running user-level cleanup tasks..."
    run_user_cleanup_logic

    clean_own_reports
}

################################################################################
# OPT-IN CLEANERS
# Each module lists its candidates, asks for explicit confirmation, and honors
# --dry-run. They never run as part of the automatic cleanup levels, and they
# never touch container runtimes.
################################################################################

OPTIN_MENU=false
OPTIN_SNAPPER=false
OPTIN_PACCACHE=false
OPTIN_RUST=false
OPTIN_PROTONPLUS=false
SNAPPER_DAYS_CLI=""
RUST_PATHS_CLI=""
RUST_EXCLUDES_CLI=""
OPTIN_APPLY=false
OPTIN_AUTHORIZED=false
OPTIN_MAXDEPTH_CLI=""
OPTIN_MENU_PHASE=""
OPTIN_SAVED_PACCACHE=""

optin_requested() {
    [ "$OPTIN_MENU" = true ] || [ "$OPTIN_SNAPPER" = true ] || [ "$OPTIN_PACCACHE" = true ] || [ "$OPTIN_RUST" = true ] || [ "$OPTIN_PROTONPLUS" = true ]
}

# Optional settings file. Values are read, never executed.
optin_config_file() {
    printf '%s' "${CLEANUP_OPTIN_CONFIG:-$TARGET_HOME/.config/system-cleanup-enhanced.conf}"
}

optin_config_value() {
    local key="$1"
    local file
    file=$(optin_config_file)
    [ -f "$file" ] || return 0
    local line k v
    while IFS= read -r line || [ -n "$line" ]; do
        line=$(trim_whitespace "$line")
        [[ -z "$line" || "$line" == \#* ]] && continue
        [[ "$line" != *=* ]] && continue
        k=$(trim_whitespace "${line%%=*}")
        v=$(trim_whitespace "${line#*=}")
        v="${v%\"}"; v="${v#\"}"
        v="${v%\'}"; v="${v#\'}"
        if [ "$k" = "$key" ]; then
            printf '%s' "$v"
            return 0
        fi
    done < "$file"
}

# Explicit confirmation for opt-in modules.
# Dry-run, automatic mode (-y), and non-terminal input never confirm a deletion.
confirm_opt_in() {
    local question="$1"
    if [ "$DRY_RUN_MODE" = true ] || [ "$OPTIN_AUTHORIZED" != true ]; then
        return 1
    fi
    if [ "$AUTO_YES" = true ]; then
        print_warning "Automatic mode (-y) does not confirm opt-in deletions. Skipped."
        return 1
    fi
    if [ ! -t 0 ]; then
        print_warning "No terminal available for confirmation. Skipped."
        return 1
    fi
    local answer=""
    read -r -p "$(echo -e "${CYAN}${question}${NC} [y/N]: ")" answer || answer=""
    [[ "$answer" =~ ^[Yy]$ ]]
}

optin_prompt_value() {
    local question="$1"
    local current="$2"
    local answer=""
    if [ "$INTERACTIVE_MODE" = true ] && [ -t 0 ] && [ "$AUTO_YES" != true ]; then
        read -r -p "$(echo -e "${CYAN}${question}${NC} [${current}]: ")" answer || answer=""
    fi
    if [ -n "$answer" ]; then
        printf '%s' "$answer"
    else
        printf '%s' "$current"
    fi
}

resolve_snapper_days() {
    local days=""
    if [ -n "$SNAPPER_DAYS_CLI" ]; then
        days="$SNAPPER_DAYS_CLI"
    elif [ -n "${CLEANUP_SNAPPER_DAYS:-}" ]; then
        days="$CLEANUP_SNAPPER_DAYS"
    else
        days=$(optin_config_value "CLEANUP_SNAPPER_DAYS")
    fi
    [[ "$days" =~ ^[0-9]+$ ]] || days="7"
    if [ -z "$SNAPPER_DAYS_CLI" ]; then
        days=$(optin_prompt_value "Delete snapshots older than how many days?" "$days")
        [[ "$days" =~ ^[0-9]+$ ]] || days="7"
    fi
    printf '%s' "$days"
}

# Read snapper CSV from stdin and print candidates older than N days.
# Output: id<TAB>date<TAB>description
# Never prints snapshot 0, the current/default snapshot, or rows without a date.
snapper_candidates_from_csv() {
    local days="$1"
    local now="${2:-$(date +%s)}"
    DAYS="$days" NOW="$now" python3 -c '
import csv, os, sys, datetime

days = int(os.environ["DAYS"])
now = int(os.environ["NOW"])
cutoff = now - days * 86400

rows = list(csv.reader(sys.stdin))
if not rows:
    sys.exit(0)

header = [h.strip().lower() for h in rows[0]]
start = 0
if header and not header[0].lstrip("#").strip().isdigit():
    start = 1
else:
    header = []

def col(row, name, fallback):
    if header and name in header:
        idx = header.index(name)
        return row[idx].strip() if idx < len(row) else ""
    return row[fallback].strip() if fallback < len(row) else ""

def parse_date(value):
    value = value.strip()
    if not value:
        return None
    for fmt in ("%Y-%m-%d %H:%M:%S", "%Y-%m-%dT%H:%M:%S", "%Y-%m-%d %H:%M", "%Y-%m-%d"):
        try:
            return datetime.datetime.strptime(value, fmt).timestamp()
        except ValueError:
            pass
    try:
        return datetime.datetime.fromisoformat(value).timestamp()
    except ValueError:
        return None

for row in rows[start:]:
    if not row:
        continue
    raw_id = col(row, "#", 0).lstrip("#").strip()
    marked = raw_id
    raw_id = raw_id.replace("*", "").strip()
    if not raw_id.isdigit():
        continue
    if int(raw_id) == 0:
        continue
    joined = " ".join(cell.strip().lower() for cell in row)
    if "*" in marked or "current" in joined or "default" in joined:
        continue
    if header and "active" in header:
        active = col(row, "active", -1).lower()
        if active in ("yes", "true", "*"):
            continue
    date_text = col(row, "date", 3)
    stamp = parse_date(date_text)
    if stamp is None:
        continue
    if stamp < cutoff:
        desc = col(row, "description", 6).replace("\t", " ")
        print(f"{int(raw_id)}\t{date_text}\t{desc}")
'
}

snapper_list_csv() {
    local config="$1"
    if [ "$(id -u)" -eq 0 ]; then
        snapper --csvout --iso -c "$config" list
    elif sudo -n true >/dev/null 2>&1; then
        sudo -n snapper --csvout --iso -c "$config" list
    else
        sudo snapper --csvout --iso -c "$config" list
    fi
}


OPTIN_GUARDED_PATH=""

resolve_optin_maxdepth() {
    local depth="${OPTIN_MAXDEPTH_CLI:-}"
    [ -n "$depth" ] || depth="${CLEANUP_OPTIN_MAXDEPTH:-}"
    [ -n "$depth" ] || depth=$(optin_config_value "CLEANUP_OPTIN_MAXDEPTH")
    [ -n "$depth" ] || depth=6
    if ! [[ "$depth" =~ ^[0-9]{1,3}$ ]] || [ "$((10#$depth))" -lt 1 ] || [ "$((10#$depth))" -gt 100 ]; then
        print_warning "Invalid scan depth: $depth. Use an integer from 1 to 100." >&2
        return 1
    fi
    printf '%s' "$((10#$depth))"
}

# optin_guard_path root|rust|protonplus|protonroot PATH [ROOTS]
optin_guard_path() {
    local kind="$1" path="$2" roots="${3-}" result excludes=""
    OPTIN_GUARDED_PATH=""
    if ! command_exists python3; then
        print_warning "python3 is required to validate cleanup paths. Stopped." >&2
        return 1
    fi
    if [ "$kind" = rust ]; then
        excludes=$(resolve_rust_excludes)
    fi
    if result=$(python3 - "$kind" "$path" "$roots" "$TARGET_HOME" "$excludes" <<'PY'
import os, sys, fnmatch, stat, re

kind, path, roots, home, excludes = sys.argv[1:]
critical = [
    "/etc", "/usr", "/boot", "/bin", "/sbin", "/lib", "/lib64",
    "/proc", "/sys", "/dev", "/run",
    "/var/lib", "/var/log", "/var/db", "/var/run", "/var/spool",
]

def within(child, parent):
    return child != parent and child.startswith(parent.rstrip("/") + "/")

def protected(p):
    return p in ("/", "/var") or any(p == c or within(p, c) for c in critical)

def refuse(reason):
    raise ValueError(reason)

try:
    if not home.startswith("/") or not os.path.isdir(home):
        refuse("user home cannot be resolved")
    home_real = os.path.realpath(home)
    if protected(home_real):
        refuse("user home is a critical system path")

    def physical(p):
        if not p or not p.startswith("/"):
            refuse("missing or non-absolute path")
        if any(c in p for c in "\n\r\t"):
            refuse("unsupported control characters")
        canonical = os.path.realpath(p)
        lexical = os.path.normpath(p)
        if protected(canonical) or protected(lexical):
            refuse("critical system path: " + canonical)
        base = home.rstrip("/")
        if p == home or (base and p.startswith(base + "/")):
            current = home_real
            rest = p[len(home):]
        else:
            current = "/"
            rest = p
        for component in rest.split("/"):
            if not component:
                continue
            if component in (".", ".."):
                refuse("unsafe path component")
            current = os.path.join(current, component)
            if os.path.islink(current):
                refuse("symlink: " + current + " -> " + os.path.realpath(current))
        if os.path.realpath(current) != canonical:
            refuse("path cannot be resolved safely")
        return canonical

    canonical = physical(path)

    if kind == "root":
        pass
    elif kind == "rust":
        allowed = []
        for root in roots.split(":"):
            if not root:
                continue
            try:
                resolved_root = physical(root)
            except ValueError:
                continue
            if within(canonical, resolved_root):
                allowed.append(resolved_root)
        if not allowed:
            refuse("outside allowed Rust scan roots")
        if os.path.basename(path.rstrip("/")) != "target" or os.path.basename(canonical) != "target":
            refuse("directory is not named target")
        if not stat.S_ISDIR(os.lstat(canonical).st_mode):
            refuse("not a real directory")
        parent = os.path.dirname(canonical)
        manifest = os.path.join(parent, "Cargo.toml")
        if os.path.islink(manifest) or not os.path.isfile(manifest):
            refuse("missing regular sibling Cargo.toml")

        for p in (path, canonical, parent):
            for protected_dir in (
                os.path.join(home, ".cargo"), os.path.join(home, ".rustup"),
                os.path.join(home_real, ".cargo"), os.path.join(home_real, ".rustup"),
            ):
                if p == protected_dir or within(p, protected_dir):
                    refuse("excluded Rust path")
            if any(c in ("Steam", "steamapps", ".steam") for c in p.split("/")):
                refuse("excluded Steam path")
            for pattern in excludes.split(":"):
                if pattern and (fnmatch.fnmatchcase(p, pattern) or fnmatch.fnmatchcase(p, pattern + "/*")):
                    refuse("excluded Rust path")

        device = os.lstat(canonical).st_dev
        def walk_error(error):
            raise error
        with open("/proc/self/mountinfo", encoding="utf-8") as mounts:
            for line in mounts:
                fields = line.split()
                if len(fields) > 4:
                    mount = fields[4]
                    for code, value in (("040", " "), ("011", chr(9)), ("012", chr(10)), ("134", chr(92))):
                        mount = mount.replace(chr(92) + code, value)
                    if mount == canonical or within(mount, canonical):
                        refuse("contains a mounted filesystem: " + mount)
        for current, dirs, files in os.walk(canonical, followlinks=False, onerror=walk_error):
            for name in dirs + files:
                item = os.path.join(current, name)
                if os.path.islink(item):
                    resolved = os.path.realpath(item)
                    if protected(resolved) or not any(resolved == r or within(resolved, r) for r in allowed):
                        refuse("contains a symlink outside allowed scope: " + item + " -> " + resolved)
                elif os.lstat(item).st_dev != device:
                    refuse("contains another filesystem: " + item)
    elif kind in ("protonplus", "protonroot"):
        archives = physical(os.path.join(home, ".cache", "ProtonPlus", "archives"))
        if not within(archives, home_real):
            refuse("archive directory is outside user home")
        if kind == "protonroot":
            if canonical != archives or not os.path.isdir(canonical):
                refuse("not the ProtonPlus archive directory")
        else:
            if not within(canonical, archives):
                refuse("outside " + archives)
            if not stat.S_ISREG(os.lstat(canonical).st_mode):
                refuse("not a regular archive file")
    else:
        refuse("unknown cleanup module")
except (ValueError, OSError) as error:
    print(str(error), file=sys.stderr)
    sys.exit(1)
print(canonical)
PY
    ); then
        OPTIN_GUARDED_PATH="$result"
        return 0
    fi
    print_warning "Refusing unsafe path: $path. Stopped." >&2
    return 1
}

optin_human_bytes() {
    awk -v n="$1" 'BEGIN {
        if (n < 1024) { printf "%d B", n; exit }
        split("KiB MiB GiB TiB", u, " ")
        i=1; n=n/1024
        while (n >= 1024 && i < 4) { n=n/1024; i++ }
        printf "%.1f %s", n, u[i]
    }'
}

optin_final_summary() {
    echo
    print_header "Final summary: $1"
    printf '%s\n' "$2"
    printf 'Total reclaimable size: %s\n' "$3"
    echo
}


run_optin_snapper_read() {
    if [ "$(id -u)" -eq 0 ]; then
        snapper "$@"
    elif sudo -n true >/dev/null 2>&1; then
        sudo -n snapper "$@"
    else
        sudo snapper "$@"
    fi
}

snapper_size_summary() {
    local config="$1" usage
    shift
    if usage=$(run_optin_snapper_read --csvout -c "$config" list --columns number,used-space 2>/dev/null); then
        printf '%s\n' "$usage" | python3 -c '
import csv, re, sys
values = {}
for row in csv.reader(sys.stdin):
    if len(row) >= 2:
        key = row[0].strip().lstrip("#")
        if key.isdigit():
            values[str(int(key))] = row[1].strip()
units = {"": 1, "B": 1, "KiB": 1024, "MiB": 1024**2, "GiB": 1024**3,
         "TiB": 1024**4, "KB": 1000, "MB": 1000**2, "GB": 1000**3, "TB": 1000**4}
total = 0
for key in sys.argv[1:]:
    m = re.fullmatch(r"([0-9]+(?:\.[0-9]+)?)\s*(B|KiB|MiB|GiB|TiB|KB|MB|GB|TB)?", values.get(key, ""))
    if not m:
        print("unknown (filesystem did not report snapshot sizes)")
        sys.exit(0)
    total += float(m.group(1)) * units[m.group(2) or ""]
n = total
unit = "B"
for u in ("KiB", "MiB", "GiB", "TiB"):
    if n < 1024:
        break
    n /= 1024
    unit = u
print(f"approximately {n:.1f} {unit} (exclusive snapshot data)")
' "$@"
    else
        printf '%s\n' "unknown (filesystem did not report snapshot sizes)"
    fi
}


clean_snapper_snapshots() {
    print_header "\n>>> Opt-in: old Snapper snapshots"

    if ! command_exists snapper; then
        print_warning "snapper is not installed. Skipping snapshot cleanup."
        return 0
    fi
    if ! command_exists python3; then
        print_warning "python3 is required to read the snapshot list safely. Skipping."
        return 0
    fi

    local config="${CLEANUP_SNAPPER_CONFIG:-root}"
    local days
    days=$(resolve_snapper_days)
    print_status "Looking for snapshots older than ${days} days in config '${config}'..."

    local listing
    if ! listing=$(snapper_list_csv "$config" 2>/dev/null); then
        print_warning "Could not list snapshots (snapper -c ${config} list). Skipping."
        return 0
    fi
    if grep -qi "no permissions" <<< "$listing"; then
        print_warning "No permission to list snapshots. Skipping."
        return 0
    fi

    local candidates
    candidates=$(printf '%s\n' "$listing" | snapper_candidates_from_csv "$days")

    if [ -z "$candidates" ]; then
        print_status "No snapshots older than ${days} days (snapshot #0 is never included)."
        return 0
    fi

    echo
    printf '  %-6s %-22s %s\n' "ID" "DATE" "DESCRIPTION"
    local ids=()
    local id date_text desc
    while IFS=$'\t' read -r id date_text desc; do
        [ -z "$id" ] && continue
        [ "$id" = "0" ] && continue
        ids+=("$id")
        printf '  %-6s %-22s %s\n' "$id" "$date_text" "$desc"
    done <<< "$candidates"

    if [ "${#ids[@]}" -eq 0 ]; then
        print_status "No snapshots older than ${days} days (snapshot #0 is never included)."
        return 0
    fi

    local cmd=(snapper -c "$config" delete --sync "${ids[@]}")
    echo
    if [ "$DRY_RUN_MODE" = true ]; then
        print_status "[DRY RUN] Would delete ${#ids[@]} snapshot(s). Nothing was deleted."
        print_status "[DRY RUN] Command: sudo ${cmd[*]}"
        return 0
    fi

    local summary="" total fresh fresh_listing snap
    for snap in "${ids[@]}"; do
        case "$snap" in
            ''|0|*[!0-9]*)
                print_warning "Refusing protected or invalid snapshot ID: $snap. Stopped."
                return 1
                ;;
        esac
    done
    while IFS=$'\t' read -r id date_text desc; do
        [ -n "$id" ] || continue
        summary+="  Snapshot $id | $date_text | $desc"$'\n'
    done <<< "$candidates"
    total=$(snapper_size_summary "$config" "${ids[@]}")
    optin_final_summary "Snapper snapshots (config: $config)" "${summary%$'\n'}" "$total"

    if confirm_opt_in "Delete these ${#ids[@]} snapshot(s)?"; then
        if ! fresh_listing=$(snapper_list_csv "$config" 2>/dev/null); then
            print_warning "Could not recheck snapshots. Nothing was deleted."
            return 1
        fi
        fresh=$(printf '%s\n' "$fresh_listing" | snapper_candidates_from_csv "$days")
        if [ "$fresh" != "$candidates" ]; then
            print_warning "Snapshot candidates changed. Nothing was deleted."
            return 1
        fi
        if sudo "${cmd[@]}"; then
            print_success "Deleted snapshots: ${ids[*]}"
        else
            print_error "snapper delete failed."
        fi
    else
        print_status "Snapshot cleanup skipped."
    fi
}

show_paccache_size() {
    local cache_dir="/var/cache/pacman/pkg"
    if [ -d "$cache_dir" ]; then
        local usage size
        if ! usage=$(du -sh "$cache_dir" 2>/dev/null) || [ -z "$usage" ]; then
            if ! usage=$(sudo -n du -sh "$cache_dir" 2>/dev/null); then
                usage=""
            fi
        fi
        size=$(printf '%s\n' "$usage" | cut -f1)
        print_status "Current pacman cache size (${cache_dir}): ${size:-unknown}"
    else
        print_warning "Pacman cache directory not found: ${cache_dir}"
    fi
}

paccache_candidates() {
    local choice="$1" option output
    local -a options=() collected=()
    case "$choice" in
        1) options=("-dk1" "-duk0") ;;
        2) options=("-dk0") ;;
        *) return 1 ;;
    esac
    for option in "${options[@]}"; do
        output=$(sudo -n paccache "$option" -vv --nocolor -c /var/cache/pacman/pkg 2>/dev/null) || return 1
        collected+=("$output")
    done
    printf '%s\n' "${collected[@]}" | python3 -c '
import sys
seen = set()
for line in sys.stdin:
    line = line.rstrip("\n")
    if line.startswith("/var/cache/pacman/pkg/") and line not in seen:
        seen.add(line)
        print(line)
'
}

run_paccache_choice() {
    local choice="$1"
    local -a cmds=()
    case "$choice" in
        1)
            if [ "$DRY_RUN_MODE" = true ]; then
                cmds=("paccache -dk1" "paccache -duk0")
            else
                cmds=("paccache -rk1" "paccache -ruk0")
            fi
            ;;
        2)
            if [ "$DRY_RUN_MODE" = true ]; then
                cmds=("paccache -dk0")
            else
                cmds=("paccache -rk0")
            fi
            ;;
        *)
            print_status "Pacman cache cleanup skipped."
            return 0
            ;;
    esac

    local cmd
    if [ "$DRY_RUN_MODE" = true ]; then
        for cmd in "${cmds[@]}"; do
            print_status "[DRY RUN] Would run: sudo ${cmd}"
            # -d only lists candidates; it does not remove packages.
            # shellcheck disable=SC2086
            sudo -n $cmd -c /var/cache/pacman/pkg 2>/dev/null ||
                $cmd -c /var/cache/pacman/pkg 2>/dev/null ||
                print_warning "Could not preview: ${cmd}"
        done
        return 0
    fi

    local candidates fresh size total file summary=""
    if [ ! -d /var/cache/pacman/pkg ] || [ -L /var/cache/pacman/pkg ] ||
       [ "$(realpath -e -- /var/cache/pacman/pkg)" != /var/cache/pacman/pkg ]; then
        print_warning "Refusing unsafe pacman cache directory. Stopped."
        return 1
    fi
    if ! candidates=$(paccache_candidates "$choice"); then
        print_warning "Could not list pacman cache candidates. Nothing was deleted."
        return 1
    fi
    if [ -z "$candidates" ]; then
        print_status "No pacman cache candidates. Nothing was deleted."
        return 0
    fi

    total=0
    local -a files=()
    while IFS= read -r file; do
        [ -n "$file" ] || continue
        if [ "$(dirname -- "$file")" != /var/cache/pacman/pkg ] ||
           [ "$(realpath -m -- "$file")" != "$file" ]; then
            print_warning "Refusing unsafe package cache path: $file. Stopped."
            return 1
        fi
        files+=("$file")
        size=$(LC_ALL=C du -sb -- "$file" 2>/dev/null | cut -f1) ||
            size=$(LC_ALL=C sudo -n du -sb -- "$file" 2>/dev/null | cut -f1) || size=""
        if ! [[ "$size" =~ ^[0-9]+$ ]]; then
            print_warning "Could not measure package cache file: $file. Nothing was deleted."
            return 1
        fi
        total=$((total + size))
        summary+="  $file"$'\n'
    done <<< "$candidates"

    optin_final_summary "pacman cache" "${summary%$'\n'}" "$(optin_human_bytes "$total")"
    if ! confirm_opt_in "Apply pacman cache option ${choice}?"; then
        print_status "Pacman cache cleanup skipped."
        return 0
    fi

    if ! fresh=$(paccache_candidates "$choice") || [ "$fresh" != "$candidates" ]; then
        print_warning "Pacman cache candidates changed or could not be rechecked. Nothing was deleted."
        return 1
    fi
    # Remove only the exact files shown in the confirmed summary.
    if sudo rm -f -- "${files[@]}"; then
        print_success "Removed ${#files[@]} pacman cache file(s)."
    else
        print_error "Pacman cache cleanup failed."
        return 1
    fi
}

interactive_paccache() {
    print_header "\n>>> Opt-in: interactive pacman cache"

    if ! command_exists paccache; then
        print_warning "paccache is not installed. Install pacman-contrib to use this menu."
        print_status "Leaving the existing package-cache fallback unchanged."
        return 0
    fi

    show_paccache_size
    echo
    echo -e "  ${BOLD}1)${NC} Conservative: keep the latest version, drop uninstalled packages"
    echo -e "      paccache -rk1 && paccache -ruk0"
    echo -e "  ${BOLD}2)${NC} Full: remove every cached package version"
    echo -e "      paccache -rk0"
    echo -e "  ${BOLD}3)${NC} Skip"
    echo

    local choice="3"
    if [ "$OPTIN_MENU_PHASE" = apply ] && [ -n "$OPTIN_SAVED_PACCACHE" ]; then
        choice="$OPTIN_SAVED_PACCACHE"
    elif [ -t 0 ] && [ "$AUTO_YES" != true ]; then
        read -r -p "$(echo -e "${YELLOW}Select option [1-3]:${NC} ")" choice || choice="3"
    else
        if [ "$DRY_RUN_MODE" = true ]; then
            run_paccache_choice 1
            run_paccache_choice 2
            return 0
        fi
        print_status "No interactive confirmation available. Skipping."
        return 0
    fi

    case "$choice" in
        1|2)
            if [ "$OPTIN_MENU_PHASE" = preview ]; then
                OPTIN_SAVED_PACCACHE="$choice"
            fi
            run_paccache_choice "$choice"
            ;;
        *)
            if [ "$OPTIN_MENU_PHASE" = preview ]; then
                OPTIN_SAVED_PACCACHE="3"
            fi
            print_status "Pacman cache cleanup skipped."
            ;;
    esac
}

resolve_rust_paths() {
    local paths=""
    if [ -n "$RUST_PATHS_CLI" ]; then
        paths="$RUST_PATHS_CLI"
    elif [ -n "${CLEANUP_RUST_PATHS:-}" ]; then
        paths="$CLEANUP_RUST_PATHS"
    else
        paths=$(optin_config_value "CLEANUP_RUST_PATHS")
    fi
    [ -n "$paths" ] || paths="$TARGET_HOME/Projects:$TARGET_HOME/Repos:$TARGET_HOME/src"
    if [ -z "$RUST_PATHS_CLI" ]; then
        paths=$(optin_prompt_value "Rust project roots (colon-separated)" "$paths")
    fi
    printf '%s' "$paths"
}

resolve_rust_excludes() {
    local excludes=""
    if [ -n "$RUST_EXCLUDES_CLI" ]; then
        excludes="$RUST_EXCLUDES_CLI"
    elif [ -n "${CLEANUP_RUST_EXCLUDES:-}" ]; then
        excludes="$CLEANUP_RUST_EXCLUDES"
    else
        excludes=$(optin_config_value "CLEANUP_RUST_EXCLUDES")
    fi
    printf '%s' "$excludes"
}

rust_target_excluded() {
    local path="$1"
    local home="$TARGET_HOME"
    case "$path" in
        "$home/.cargo"|"$home/.cargo/"*|"$home/.rustup"|"$home/.rustup/"*) return 0 ;;
        */Steam|*/Steam/*|*/steamapps|*/steamapps/*|*/.steam|*/.steam/*) return 0 ;;
    esac

    local excludes
    excludes=$(resolve_rust_excludes)
    [ -z "$excludes" ] && return 1

    local pattern
    local IFS=':'
    for pattern in $excludes; do
        [ -z "$pattern" ] && continue
        # shellcheck disable=SC2254
        case "$path" in
            $pattern|$pattern/*) return 0 ;;
        esac
    done
    return 1
}

# Print Rust target directories: path<TAB>size<TAB>mtime
find_rust_targets() {
    local paths="$1" root canonical target parent size mtime depth
    local -a root_list=()
    local -A seen=()
    depth=$(resolve_optin_maxdepth) || return 1
    mapfile -t root_list < <(tr ":" "\n" <<< "$paths")
    for root in "${root_list[@]}"; do
        [ -n "$root" ] || continue
        rust_target_excluded "$root" && continue
        if [ ! -e "$root" ] && [ ! -L "$root" ]; then
            continue
        fi
        if ! optin_guard_path root "$root"; then
            return 1
        fi
        canonical="$OPTIN_GUARDED_PATH"
        [ -d "$canonical" ] || continue
        while IFS= read -r -d '' target; do
            if [ -L "$target" ]; then
                print_warning "Skipping symlink: $target -> $(realpath -m -- "$target")" >&2
                continue
            fi
            [ -d "$target" ] || continue
            parent=$(dirname -- "$target")
            [ -e "$parent/Cargo.toml" ] || [ -L "$parent/Cargo.toml" ] || continue
            rust_target_excluded "$target" && continue
            rust_target_excluded "$parent" && continue
            [ -z "${seen[$target]:-}" ] || continue
            optin_guard_path rust "$target" "$paths" || continue
            target="$OPTIN_GUARDED_PATH"
            [ -z "${seen[$target]:-}" ] || continue
            seen["$target"]=1
            size=$(du -sh -- "$target" 2>/dev/null | cut -f1)
            mtime=$(date -r "$target" '+%Y-%m-%d %H:%M' 2>/dev/null || echo "unknown")
            printf '%s\t%s\t%s\n' "$target" "${size:-unknown}" "$mtime"
        done < <(find -P "$canonical" -mindepth 1 -maxdepth "$depth" \
            \( -name .cargo -o -name .rustup -o -name Steam -o -name steamapps -o -name .steam \) -prune \
            -o -name target -print0 -prune 2>/dev/null)
    done
    return 0
}

clean_rust_targets() {
    print_header "\n>>> Opt-in: Rust target/ directories"

    local paths found depth
    depth=$(resolve_optin_maxdepth) || return 1
    paths=$(resolve_rust_paths)
    print_status "Scanning: ${paths} (maximum depth: $depth)"

    if ! found=$(find_rust_targets "$paths"); then
        print_warning "Rust cleanup stopped. Nothing was deleted."
        return 1
    fi
    if [ -z "$found" ]; then
        print_status "No Rust target/ directories with a sibling Cargo.toml were found."
        return 0
    fi

    echo
    printf '  %-8s %-18s %s\n' "SIZE" "MODIFIED" "PATH"
    local target size mtime
    while IFS=$'\t' read -r target size mtime; do
        [ -z "$target" ] && continue
        printf '  %-8s %-18s %s\n' "$size" "$mtime" "$target"
    done <<< "$found"
    echo

    local -a selected=()
    local bytes total=0 summary=""
    while IFS=$'\t' read -r -u 9 target size mtime; do
        [ -z "$target" ] && continue
        if ! optin_guard_path rust "$target" "$paths"; then
            print_warning "Rust cleanup stopped. Nothing was deleted."
            return 1
        fi

        if [ "$DRY_RUN_MODE" = true ]; then
            print_status "[DRY RUN] Would remove: ${target} (${size}, modified ${mtime})"
            continue
        fi

        if [ "$AUTO_YES" = true ] || [ ! -t 0 ]; then
            confirm_opt_in "Remove ${target} (${size})?" || true
            print_status "Kept ${target}"
            continue
        fi

        if confirm_opt_in "Remove ${target} (${size})?"; then
            selected+=("$target")
        else
            print_status "Kept ${target}"
        fi
    done 9<<< "$found"

    [ "$DRY_RUN_MODE" = true ] && return 0
    [ "${#selected[@]}" -gt 0 ] || return 0

    for target in "${selected[@]}"; do
        if ! optin_guard_path rust "$target" "$paths"; then
            print_warning "Rust cleanup stopped. Nothing was deleted."
            return 1
        fi
        if ! bytes=$(du -sb -- "$target" 2>/dev/null | cut -f1) || ! [[ "$bytes" =~ ^[0-9]+$ ]]; then
            print_warning "Could not measure $target. Rust cleanup stopped. Nothing was deleted."
            return 1
        fi
        total=$((total + bytes))
        summary+="  $target ($(optin_human_bytes "$bytes"))"$'\n'
    done

    optin_final_summary "Rust target/ directories" "${summary%$'\n'}" "$(optin_human_bytes "$total")"
    if ! confirm_opt_in "Delete the ${#selected[@]} selected Rust target/ director(ies)?"; then
        print_status "Rust cleanup skipped."
        return 0
    fi

    # Validate the complete selection before starting any deletion.
    for target in "${selected[@]}"; do
        if ! optin_guard_path rust "$target" "$paths"; then
            print_warning "Rust cleanup stopped. Nothing was deleted."
            return 1
        fi
    done
    for target in "${selected[@]}"; do
        if ! optin_guard_path rust "$target" "$paths"; then
            print_warning "Rust cleanup stopped."
            return 1
        fi
        if rm -rf --one-file-system -- "$OPTIN_GUARDED_PATH"; then
            print_success "Removed ${OPTIN_GUARDED_PATH}"
        else
            print_error "Could not remove $target. Rust cleanup stopped."
            return 1
        fi
    done
}

clean_protonplus_archives() {
    print_header "\n>>> Opt-in: ProtonPlus archives"

    local archives="$TARGET_HOME/.cache/ProtonPlus/archives"
    local depth file size bytes total=0 summary=""
    local -a files=()
    if [ ! -e "$archives" ] && [ ! -L "$archives" ]; then
        # A missing archives directory reached through a symlinked parent is refused, not skipped.
        if [ -L "$TARGET_HOME/.cache" ] || [ -L "$TARGET_HOME/.cache/ProtonPlus" ]; then
            optin_guard_path protonroot "$archives" || true
            print_warning "ProtonPlus cleanup stopped. Nothing was deleted."
            return 1
        fi
        print_warning "ProtonPlus archives directory not found: ${archives}. Skipping."
        return 0
    fi
    if ! optin_guard_path protonroot "$archives"; then
        print_warning "ProtonPlus cleanup stopped. Nothing was deleted."
        return 1
    fi
    archives="$OPTIN_GUARDED_PATH"
    depth=$(resolve_optin_maxdepth) || return 1

    while IFS= read -r -d '' file; do
        if [ -L "$file" ]; then
            print_warning "Skipping symlink: $file -> $(realpath -m -- "$file")"
            continue
        fi
        if ! optin_guard_path protonplus "$file"; then
            print_warning "ProtonPlus cleanup stopped. Nothing was deleted."
            return 1
        fi
        file="$OPTIN_GUARDED_PATH"
        if ! bytes=$(du -sb -- "$file" 2>/dev/null | cut -f1) || ! [[ "$bytes" =~ ^[0-9]+$ ]]; then
            print_warning "Could not measure $file. ProtonPlus cleanup stopped. Nothing was deleted."
            return 1
        fi
        files+=("$file")
        total=$((total + bytes))
        summary+="    $file"$'\n'
    done < <(find -P "$archives" -mindepth 1 -maxdepth "$depth" \
        \( -type f -o -type l \) -print0 2>/dev/null)

    if [ "${#files[@]}" -eq 0 ]; then
        print_status "No ProtonPlus archive files found within depth $depth ($archives). Skipping."
        return 0
    fi

    size=$(optin_human_bytes "$total")
    print_status "ProtonPlus archives: ${#files[@]} file(s), ${size} in ${archives} (maximum depth: $depth)"
    print_status "Only files inside archives/ are removed. compatdata, runners, and the rest of ProtonPlus stay untouched."

    if [ "$DRY_RUN_MODE" = true ]; then
        print_status "[DRY RUN] Would delete ${#files[@]} file(s) inside ${archives}"
        printf '%s' "$summary"
        return 0
    fi

    optin_final_summary "ProtonPlus archives" "${summary%$'\n'}" "$size"
    if ! confirm_opt_in "Delete ${#files[@]} file(s) inside ${archives}?"; then
        print_status "ProtonPlus archives cleanup skipped."
        return 0
    fi

    for file in "${files[@]}"; do
        if ! optin_guard_path protonplus "$file"; then
            print_warning "ProtonPlus cleanup stopped. Nothing was deleted."
            return 1
        fi
    done
    for file in "${files[@]}"; do
        if ! optin_guard_path protonplus "$file"; then
            print_warning "ProtonPlus cleanup stopped."
            return 1
        fi
        if ! rm -f -- "$OPTIN_GUARDED_PATH"; then
            print_error "Could not remove $file. ProtonPlus cleanup stopped."
            return 1
        fi
    done
    print_success "Deleted files inside ${archives}"
}

JANITOR_NO_LOGO=false
[ "${CLEANUP_NO_LOGO:-}" = "1" ] && JANITOR_NO_LOGO=true

render_janitor_logo() {
    [ -t 1 ] || return 1
    [ "$JANITOR_NO_LOGO" = true ] && return 1
    [ "${TERM:-}" = "dumb" ] && return 1

    local script_dir candidate logo="" rendered=""
    script_dir="$(dirname -- "$(readlink -f "${BASH_SOURCE[0]}")")"
    for candidate in \
        "$script_dir/assets/linuxjanitor-logo.png" \
        "${XDG_DATA_HOME:-$HOME/.local/share}/linuxjanitor/linuxjanitor-logo.png"; do
        if [ -f "$candidate" ] && [ -r "$candidate" ] && [ -s "$candidate" ]; then
            logo="$candidate"
            break
        fi
    done
    [ -n "$logo" ] || return 1

    if { [ -n "${KITTY_WINDOW_ID:-}" ] || [ "${TERM:-}" = "xterm-kitty" ] || [ "${TERM_PROGRAM:-}" = "ghostty" ]; } &&
       [ -z "${TMUX:-}" ] && [ -z "${STY:-}" ] && command -v kitten >/dev/null 2>&1; then
        # Encode the image inline and scale it to five rows at the current cursor.
        if rendered=$(kitten icat --align left --fit none --stdin=no --transfer-mode=stream \
            --use-window-size 80,24,800,600 "$logo" </dev/null 2>/dev/null) &&
           [[ "$rendered" == *$'\033_Ga=T,'* ]]; then
            rendered=${rendered/$'\033_Ga=T,'/$'\033_Ga=T,r=5,'}
            printf '%s\n' "$rendered"
            return 0
        fi
    fi

    if command -v chafa >/dev/null 2>&1; then
        chafa --size 12x5 --animate off "$logo" </dev/null 2>/dev/null && return 0
    fi
    if command -v viu >/dev/null 2>&1; then
        viu -t -h 5 "$logo" </dev/null 2>/dev/null && return 0
    fi
    if command -v timg >/dev/null 2>&1; then
        timg -g12x5 "$logo" </dev/null 2>/dev/null && return 0
    fi
    return 1
}

# Usage: render_janitor_header [subtitle] [badge] [text-only]
render_janitor_header() {
    local subtitle="${1:-Main Menu}" badge="${2:-}" text_only="${3:-}"
    local accent="" title="" muted="" bold="" reset="" badge_color="" note=""

    if [ "$text_only" != "text-only" ]; then
        if render_janitor_logo; then
            printf '\n'
        fi
    fi

    if [ -t 1 ] && [ -z "${NO_COLOR:-}" ] && [ "${TERM:-}" != "dumb" ]; then
        accent=$'\033[1;35m'
        title=$'\033[1;97m'
        muted=$'\033[2m'
        bold=$'\033[1m'
        reset=$'\033[0m'
    fi

    printf '%s◈%s %sLinuxJanitor%s  %sv%s  ·  Power User Edition%s\n' \
        "$accent" "$reset" "$title" "$reset" "$muted" "$SCRIPT_VERSION" "$reset"
    printf '%s%s%s\n' "$accent" "────────────────────────────────────────────────────" "$reset"
    printf '%s›%s %s%s%s' "$accent" "$reset" "$bold" "$subtitle" "$reset"
    if [ -n "$badge" ]; then
        if [ "$badge" = "APPLY" ]; then
            note="Deletions require your confirmation"
            [ -n "$bold" ] && badge_color=$'\033[1;31m'
        else
            note="Preview only, nothing is deleted"
            [ -n "$bold" ] && badge_color=$'\033[1;33m'
        fi
        printf '  %s[%s]%s  %s·  %s%s' "$badge_color" "$badge" "$reset" "$muted" "$note" "$reset"
    fi
    printf '\n'
}

janitor_plain_or_color() {
    if [ -t 1 ]; then
        "$@"
    else
        "$@" | sed -e "s/$(printf '\033')\[[0-9;?]*[A-Za-z]//g"
    fi
}

print_optin_menu_choices() {
    echo -e "  ${BOLD}1)${NC} Old Snapper snapshots"
    echo -e "  ${BOLD}2)${NC} Interactive pacman cache (paccache)"
    echo -e "  ${BOLD}3)${NC} Rust target/ directories"
    echo -e "  ${BOLD}4)${NC} ProtonPlus archives"
    echo -e "  ${BOLD}5)${NC} All of the above, each with its own confirmation"
    echo -e "  ${BOLD}6)${NC} Back"
    echo
}

show_optin_menu() {
    echo
    if [ "$OPTIN_APPLY" = true ] && [ "$DRY_RUN_MODE" != true ]; then
        render_janitor_header "Opt-in Cleaners" "APPLY"
    else
        render_janitor_header "Opt-in Cleaners" "DRY-RUN"
    fi
    echo
    janitor_plain_or_color print_optin_menu_choices
    local choice=""
    local prompt="› Choose a cleaner [1-6] › "
    if [ -t 1 ] && [ -z "${NO_COLOR:-}" ] && [ "${TERM:-}" != "dumb" ]; then
        prompt="$(echo -e "${BOLD}${CYAN}${prompt}${NC}")"
    fi
    read -r -p "$prompt" choice || choice="6"
    case "$choice" in
        1) OPTIN_SNAPPER=true ;;
        2) OPTIN_PACCACHE=true ;;
        3) OPTIN_RUST=true ;;
        4) OPTIN_PROTONPLUS=true ;;
        5) OPTIN_SNAPPER=true; OPTIN_PACCACHE=true; OPTIN_RUST=true; OPTIN_PROTONPLUS=true ;;
        *) print_status "No opt-in cleaner selected." ;;
    esac
}

run_selected_optin_cleaners() {
    if [ "$OPTIN_SNAPPER" = true ]; then
        if [ "$OPTIN_MENU_PHASE" = preview ] && command_exists snapper; then
            SNAPPER_DAYS_CLI=$(resolve_snapper_days)
        fi
        clean_snapper_snapshots
    fi
    if [ "$OPTIN_PACCACHE" = true ]; then
        clean_package_cache
    fi
    if [ "$OPTIN_RUST" = true ]; then
        if [ "$OPTIN_MENU_PHASE" = preview ]; then
            RUST_PATHS_CLI=$(resolve_rust_paths)
        fi
        clean_rust_targets
    fi
    [ "$OPTIN_PROTONPLUS" = true ] && clean_protonplus_archives
    return 0
}

run_optin_cleaners() {
    INTERACTIVE_MODE=true
    OPTIN_AUTHORIZED=false
    if [ "$OPTIN_MENU" = true ] && [ "$OPTIN_SNAPPER" != true ] && [ "$OPTIN_PACCACHE" != true ] && [ "$OPTIN_RUST" != true ] && [ "$OPTIN_PROTONPLUS" != true ]; then
        show_optin_menu
    fi

    if [ "$DRY_RUN_MODE" = true ]; then
        print_warning "DRY RUN ACTIVE"
        run_selected_optin_cleaners
        return 0
    fi

    if [ "$OPTIN_APPLY" = true ]; then
        OPTIN_AUTHORIZED=true
        run_selected_optin_cleaners
        OPTIN_AUTHORIZED=false
        return 0
    fi

    DRY_RUN_MODE=true
    print_warning "DRY RUN ACTIVE (default). Use --apply to enable confirmed deletions."
    if [ "$OPTIN_MENU" = true ]; then
        OPTIN_MENU_PHASE=preview
    fi
    run_selected_optin_cleaners

    if [ "$OPTIN_MENU" = true ] &&
       { [ "$OPTIN_SNAPPER" = true ] || [ "$OPTIN_PACCACHE" = true ] || [ "$OPTIN_RUST" = true ] || [ "$OPTIN_PROTONPLUS" = true ]; } &&
       [ -t 0 ] && [ "$AUTO_YES" != true ]; then
        DRY_RUN_MODE=false
        OPTIN_AUTHORIZED=true
        if confirm_opt_in "Preview complete. Proceed with the selected opt-in cleaners?"; then
            OPTIN_MENU_PHASE=apply
            run_selected_optin_cleaners
        else
            print_status "Opt-in cleanup finished. Nothing was deleted."
        fi
        OPTIN_AUTHORIZED=false
        DRY_RUN_MODE=true
    fi
    OPTIN_MENU_PHASE=""
    return 0
}


################################################################################
# MENUS & ARGUMENTS
################################################################################

print_main_menu_choices() {
    echo -e "${CYAN}Select a cleanup mode:${NC}"
    echo
    echo -e "  ${BOLD}1)${NC} ${GREEN}Standard Cleanup${NC}    (Recommended - Pkg cache, Trash, Snap, Flatpak, Telegram)"
    echo -e "  ${BOLD}2)${NC} ${BLUE}Safe Cleanup${NC}        (Temp files, Browser cache only)"
    echo -e "  ${BOLD}3)${NC} ${RED}Aggressive Cleanup${NC}  (Dev junk, Docker, Old Kernels, debtap, pkgfile, /var/log)"
    echo -e "  ${BOLD}4)${NC} ${YELLOW}Interactive Mode${NC}    (Ask for every step)"
    echo -e "  ${BOLD}5)${NC} ${PURPLE}Dry Run${NC}             (Simulation only - Aggressive check)"
    echo -e "  ${BOLD}6)${NC} ${CYAN}Opt-in Cleaners${NC}     (Snapper, paccache, Rust target/, ProtonPlus)"
    echo -e "  ${BOLD}7)${NC} Exit"
    echo
    
}

show_main_menu() {
    if [ -t 1 ]; then
        clear
    fi
    render_janitor_header "Main Menu"
    echo
    janitor_plain_or_color print_main_menu_choices
    local choice
    read -p "$(echo -e ${YELLOW}Select option [1-7]:${NC} )" choice
    
    case $choice in
        1) CLEANUP_LEVEL="standard"; INTERACTIVE_MODE=false ;;
        2) CLEANUP_LEVEL="safe"; INTERACTIVE_MODE=false ;;
        3) CLEANUP_LEVEL="aggressive"; INTERACTIVE_MODE=false ;;
        4) CLEANUP_LEVEL="standard"; INTERACTIVE_MODE=true ;;
        5) DRY_RUN_MODE=true; CLEANUP_LEVEL="aggressive" ;;
        6) OPTIN_MENU=true; INTERACTIVE_MODE=true ;;
        7) echo "Bye!"; exit 0 ;;
        *) echo "Invalid option"; sleep 1; show_main_menu ;;
    esac
}

show_help() {
    cat << EOF
${BOLD}${CYAN}System Cleanup Enhanced v${SCRIPT_VERSION} - Power User Edition${NC}

${BOLD}USAGE:${NC}
    $(basename "$0") [OPTIONS]

${BOLD}MODES:${NC}
    --safe              Clean only temp caches (0 risk)
    --standard          Standard cleanup (Packages, caches, trash) [Default]
    --aggressive        Dev junk, Docker volumes, Old kernels (High risk/reward)

${BOLD}OPTIONS:${NC}
    -i, --interactive   Ask before each major step
    -y, --yes           Automatic mode
    -d, --dry-run       Show what would happen
    --no-backup         Skip backup generation
    --no-logo           Use a text-only header (also: CLEANUP_NO_LOGO=1)
    -u, --user USER     Run cleanup for a specific user (default: current user)
    -a, --all-users     Clean all users on the system (with confirmation)
    -h, --help          Show this help message
    --version           Show version

${BOLD}OPT-IN CLEANERS:${NC}
    --opt-in                 Open the opt-in cleaner menu
    --snapper-snapshots      List old Snapper snapshots and ask before deleting
    --interactive-paccache   Choose how to trim the pacman cache
    --rust-targets           List Rust target/ directories and ask before deleting
    --protonplus-archives    List ProtonPlus archive files and ask before deleting
    --snapshot-days N        Snapshot age threshold in days (default: 7)
    --rust-paths PATHS       Colon-separated roots to scan for Rust target/ dirs
    --rust-excludes PATTERNS Colon-separated path patterns to skip
    --maxdepth N             Maximum opt-in scan depth (default: 6)
    --apply                  Enable opt-in deletions after interactive confirmation

    Opt-in cleaners never run during automatic cleanup. They default to dry-run.
    Even with --apply, deletion always needs an explicit interactive confirmation.
    --dry-run takes precedence over --apply.
    Optional settings: ~/.config/system-cleanup-enhanced.conf

${BOLD}EXAMPLES:${NC}
    $(basename "$0")                    # Interactive menu
    $(basename "$0") --standard          # Standard cleanup
    $(basename "$0") --aggressive -y     # Aggressive cleanup, no prompts
    $(basename "$0") --user john         # Clean John's user cache
    $(basename "$0") -u mary --dry-run   # Simulate cleaning Mary's cache
    $(basename "$0") --all-users         # Clean ALL users on system
    $(basename "$0") -a --dry-run        # Preview what would be cleaned for all users
EOF
}

parse_arguments() {
    while [[ $# -gt 0 ]]; do
        case $1 in
            --safe) CLEANUP_LEVEL="safe"; shift ;;
            --standard) CLEANUP_LEVEL="standard"; shift ;;
            --aggressive) CLEANUP_LEVEL="aggressive"; shift ;;
            -i|--interactive) INTERACTIVE_MODE=true; AUTO_YES=false; shift ;;
            -y|--yes) AUTO_YES=true; INTERACTIVE_MODE=false; shift ;;
            -d|--dry-run) DRY_RUN_MODE=true; shift ;;
            --no-backup) ENABLE_BACKUP=false; shift ;;
            --no-logo) JANITOR_NO_LOGO=true; shift ;;
            -u|--user)
                if [ -z "${2:-}" ]; then
                    print_error "--user requires an argument"
                    exit 1
                fi
                TARGET_USER="$2"
                shift 2
                ;;
            -a|--all-users)
                ALL_USERS_MODE=true
                shift
                ;;
            --version)
                echo "${SCRIPT_NAME} v${SCRIPT_VERSION}"
                exit 0
                ;;
            -h|--help) show_help; exit 0 ;;
            --apply) OPTIN_APPLY=true; shift ;;
            --maxdepth)
                if [ -z "${2:-}" ]; then
                    print_error "--maxdepth requires an integer from 1 to 100"
                    exit 1
                fi
                OPTIN_MAXDEPTH_CLI="$2"
                shift 2
                ;;
            --opt-in) OPTIN_MENU=true; shift ;;
            --snapper-snapshots) OPTIN_SNAPPER=true; shift ;;
            --interactive-paccache) OPTIN_PACCACHE=true; shift ;;
            --rust-targets) OPTIN_RUST=true; shift ;;
            --protonplus-archives) OPTIN_PROTONPLUS=true; shift ;;
            --snapshot-days)
                if [ -z "${2:-}" ] || ! [[ "$2" =~ ^[0-9]+$ ]]; then
                    print_error "--snapshot-days requires a non-negative integer"
                    exit 1
                fi
                SNAPPER_DAYS_CLI="$2"
                shift 2
                ;;
            --rust-paths)
                if [ -z "${2:-}" ]; then
                    print_error "--rust-paths requires an argument"
                    exit 1
                fi
                RUST_PATHS_CLI="$2"
                shift 2
                ;;
            --rust-excludes)
                if [ -z "${2:-}" ]; then
                    print_error "--rust-excludes requires an argument"
                    exit 1
                fi
                RUST_EXCLUDES_CLI="$2"
                shift 2
                ;;
            *)
                print_warning "Unknown option: $1"
                shift
                ;;
        esac
    done
}

main() {
    local menu_only=true arg
    for arg in "$@"; do
        [ "$arg" = "--no-logo" ] || menu_only=false
    done

    # Display options alone still open the interactive menu
    if [ "$menu_only" = true ]; then
        parse_arguments "$@"
        show_main_menu
    else
        parse_arguments "$@"
    fi
    
    # Resolve target user and home directory
    resolve_target_user

    if optin_requested; then
        run_optin_cleaners
        return 0
    fi

    if [ "$OPTIN_APPLY" = true ]; then
        print_error "--apply requires an opt-in cleaner option."
        return 1
    fi
    
    # Handle --all-users mode
    if [ "$ALL_USERS_MODE" = true ]; then
        CONFIG_DIR="$TARGET_HOME/.config/system-cleanup"
        CONFIG_FILE="$CONFIG_DIR/config.conf"
        LOG_DIR="$CONFIG_DIR/logs"
        BACKUP_DIR="$CONFIG_DIR/backups"
        REPORT_DIR="$CONFIG_DIR/reports"

        initialize_directories
        configure_cleanup_level
        load_config

        render_janitor_header "All Users Mode" "" "text-only"
        echo

        if [ "$DRY_RUN_MODE" = true ]; then
            print_warning "DRY RUN ACTIVE"
        elif [ "$CLEANUP_LEVEL" != "safe" ]; then
            sudo -v || { print_error "Sudo required for this mode."; exit 1; }
        fi

        detect_distro
        initialize_stats
        create_backup

        run_system_cleanup_logic
        process_all_users

        save_config
        update_stats
        echo
        print_header "═════════════════════════════════════════════════════════════════"
        echo -e "${BOLD}${YELLOW}Space Freed:${NC} ${GREEN}$(bytes_to_human $SPACE_FREED)${NC}"
        echo "Report saved to: $REPORT_DIR"
        generate_html_report
        return 0
    fi
    
    # Set config directories based on target user
    CONFIG_DIR="$TARGET_HOME/.config/system-cleanup"
    CONFIG_FILE="$CONFIG_DIR/config.conf"
    LOG_DIR="$CONFIG_DIR/logs"
    BACKUP_DIR="$CONFIG_DIR/backups"
    REPORT_DIR="$CONFIG_DIR/reports"
    
    # Initialize
    initialize_directories
    configure_cleanup_level
    load_config
    
    # Header
    if [ "$DRY_RUN_MODE" = true ]; then
        render_janitor_header "Mode: ${CLEANUP_LEVEL^^}" "DRY-RUN" "text-only"
    else
        render_janitor_header "Mode: ${CLEANUP_LEVEL^^}" "" "text-only"
    fi
    echo
    
    # Sudo check if needed
    if [ "$CLEANUP_LEVEL" != "safe" ] && [ "$DRY_RUN_MODE" = false ]; then
        sudo -v || { print_error "Sudo required for this mode."; exit 1; }
    fi
    
    detect_distro
    initialize_stats
    create_backup
    
    # Run
    echo
    if [ "$DRY_RUN_MODE" = true ]; then print_warning "DRY RUN ACTIVE"; fi
    run_cleanup_logic
    
    # Summary
    save_config
    update_stats
    echo
    print_header "═════════════════════════════════════════════════════════════════"
    echo -e "${BOLD}${YELLOW}Space Freed:${NC} ${GREEN}$(bytes_to_human $SPACE_FREED)${NC}"
    echo "Report saved to: $REPORT_DIR"
    
    # Generate HTML Report
    generate_html_report
}

# Generate HTML Report
generate_html_report() {
    local report_file="$REPORT_DIR/cleanup_$(date +%Y%m%d_%H%M%S).html"
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    local space_freed_display=$(bytes_to_human $SPACE_FREED)
    
    local user_cache_size="N/A"
    if [ -d "$TARGET_HOME/.cache" ]; then
        user_cache_size=$(du -sh "$TARGET_HOME/.cache/" 2>/dev/null | cut -f1)
    fi
    local journal_size
    journal_size=$(sudo journalctl --disk-usage 2>/dev/null | awk '{print $NF}' | head -1)
    journal_size=${journal_size:-N/A}
    local pacman_cache_size="N/A"
    if [ -d "/var/cache/pacman/pkg" ]; then
        pacman_cache_size=$(sudo du -sh /var/cache/pacman/pkg/ 2>/dev/null | cut -f1)
    fi
    local trash_size="N/A"
    if [ -d "$TARGET_HOME/.local/share/Trash" ]; then
        trash_size=$(du -sh "$TARGET_HOME/.local/share/Trash/" 2>/dev/null | cut -f1)
    fi
    local thumb_size="N/A"
    if [ -d "$TARGET_HOME/.cache/thumbnails" ]; then
        thumb_size=$(du -sh "$TARGET_HOME/.cache/thumbnails/" 2>/dev/null | cut -f1)
    fi
    
    local total_disk=$(df -B1 / | awk 'NR==2 {print $2}')
    local pct=0
    if [ "$total_disk" -gt 0 ] && [ "$SPACE_FREED" -gt 0 ]; then
        pct=$((SPACE_FREED * 100 / total_disk))
    fi
    local dashoffset=$((440 - (440 * pct / 100)))
    
    cat > "$report_file" << 'HTMLEOF'
<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>LinuxJanitor Cleanup Report</title>
    <style>
        :root {
            --primary: #2ecc71;
            --primary-dark: #27ae60;
            --danger: #e74c3c;
            --warning: #f39c12;
            --dark: #2c3e50;
            --dark-light: #34495e;
            --light: #ecf0f1;
            --light-dark: #bdc3c7;
            --accent: #3498db;
        }
        * { margin: 0; padding: 0; box-sizing: border-box; }
        body { font-family: 'Segoe UI', system-ui, sans-serif; background: linear-gradient(135deg, #1a1a2e 0%, #16213e 100%); min-height: 100vh; padding: 20px; color: var(--light); }
        .container { max-width: 900px; margin: 0 auto; }
        
        /* Header */
        .header { text-align: center; padding: 40px 0; }
        .header h1 { font-size: 2.5rem; margin-bottom: 10px; background: linear-gradient(90deg, var(--primary), var(--accent)); -webkit-background-clip: text; -webkit-text-fill-color: transparent; }
        .header .version { color: var(--light-dark); font-size: 0.9rem; }
        .header .timestamp { color: var(--light-dark); margin-top: 10px; }
        
        /* Cards */
        .cards { display: grid; grid-template-columns: repeat(auto-fit, minmax(200px, 1fr)); gap: 20px; margin: 30px 0; }
        .card { background: rgba(255,255,255,0.05); border-radius: 15px; padding: 25px; text-align: center; border: 1px solid rgba(255,255,255,0.1); backdrop-filter: blur(10px); }
        .card .icon { font-size: 2.5rem; margin-bottom: 15px; }
        .card .label { color: var(--light-dark); font-size: 0.85rem; text-transform: uppercase; letter-spacing: 1px; }
        .card .value { font-size: 1.8rem; font-weight: bold; margin-top: 10px; }
        .card.space .value { color: var(--primary); }
        .card.mode .value { color: var(--warning); }
        .card.distro .value { color: var(--accent); }
        
        /* Donut Chart */
        .chart-section { background: rgba(255,255,255,0.05); border-radius: 15px; padding: 30px; margin: 30px 0; border: 1px solid rgba(255,255,255,0.1); }
        .chart-section h2 { margin-bottom: 20px; color: var(--light); }
        .donut-chart { width: 200px; height: 200px; margin: 0 auto; position: relative; }
        .donut-chart svg { transform: rotate(-90deg); }
        .donut-chart circle { fill: none; stroke-width: 30; }
        .donut-chart .bg { stroke: rgba(255,255,255,0.1); }
        .donut-chart .progress { stroke: var(--primary); stroke-linecap: round; transition: stroke-dashoffset 1s ease; }
        .donut-chart .center-text { position: absolute; top: 50%; left: 50%; transform: translate(-50%, -50%); text-align: center; }
        .donut-chart .center-text .size { font-size: 1.5rem; font-weight: bold; }
        .donut-chart .center-text .label { font-size: 0.8rem; color: var(--light-dark); }
        
        /* Legend */
        .legend { display: flex; flex-wrap: wrap; gap: 15px; justify-content: center; margin-top: 25px; }
        .legend-item { display: flex; align-items: center; gap: 8px; }
        .legend-dot { width: 12px; height: 12px; border-radius: 50%; }
        
        /* Details Table */
        .details { background: rgba(255,255,255,0.05); border-radius: 15px; padding: 30px; margin: 30px 0; border: 1px solid rgba(255,255,255,0.1); }
        .details h2 { margin-bottom: 20px; color: var(--light); }
        .details table { width: 100%; border-collapse: collapse; }
        .details th, .details td { padding: 12px 15px; text-align: left; border-bottom: 1px solid rgba(255,255,255,0.1); }
        .details th { color: var(--light-dark); font-weight: 600; font-size: 0.85rem; text-transform: uppercase; }
        .details td { color: var(--light); }
        .details tr:last-child td { border-bottom: none; }
        .details .size-col { text-align: right; font-family: monospace; }
        
        /* Footer */
        .footer { text-align: center; padding: 30px; color: var(--light-dark); font-size: 0.85rem; }
        .footer .made-with { margin-top: 10px; }
        
        /* Status badges */
        .badge { display: inline-block; padding: 4px 12px; border-radius: 20px; font-size: 0.75rem; font-weight: 600; text-transform: uppercase; }
        .badge.safe { background: rgba(46, 204, 113, 0.2); color: var(--primary); }
        .badge.standard { background: rgba(243, 156, 18, 0.2); color: var(--warning); }
        .badge.aggressive { background: rgba(231, 76, 60, 0.2); color: var(--danger); }
        
        /* Animations */
        @keyframes fadeIn { from { opacity: 0; transform: translateY(20px); } to { opacity: 1; transform: translateY(0); } }
        .card { animation: fadeIn 0.5s ease forwards; }
        .card:nth-child(1) { animation-delay: 0.1s; }
        .card:nth-child(2) { animation-delay: 0.2s; }
        .card:nth-child(3) { animation-delay: 0.3s; }
    </style>
</head>
<body>
    <div class="container">
        <!-- Header -->
        <div class="header">
            <h1>🧹 LinuxJanitor</h1>
            <div class="version">vSCRIPT_VERSION - Power User Edition</div>
            <div class="timestamp">TIMESTAMP</div>
        </div>
        
        <!-- Summary Cards -->
        <div class="cards">
            <div class="card space">
                <div class="icon">💾</div>
                <div class="label">Space Freed</div>
                <div class="value">SPACE_FREED</div>
            </div>
            <div class="card mode">
                <div class="icon">⚡</div>
                <div class="label">Mode</div>
                <div class="value"><span class="badge MODE">MODE_UPPER</span></div>
            </div>
            <div class="card distro">
                <div class="icon">🐧</div>
                <div class="label">System</div>
                <div class="value">DISTRO</div>
            </div>
        </div>
        
        <!-- Donut Chart -->
        <div class="chart-section">
            <h2>📊 Cleanup Summary</h2>
            <div class="donut-chart">
                <svg width="200" height="200" viewBox="0 0 200 200">
                    <circle class="bg" cx="100" cy="100" r="70"></circle>
                    <circle class="progress" cx="100" cy="100" r="70" stroke-dasharray="440" stroke-dashoffset="220"></circle>
                </svg>
                <div class="center-text">
                    <div class="size">50%</div>
                    <div class="label">of target</div>
                </div>
            </div>
            <div class="legend">
                <div class="legend-item"><span class="legend-dot" style="background: #2ecc71"></span> User Cache</div>
                <div class="legend-item"><span class="legend-dot" style="background: #3498db"></span> Package Cache</div>
                <div class="legend-item"><span class="legend-dot" style="background: #9b59b6"></span> Thumbnails</div>
                <div class="legend-item"><span class="legend-dot" style="background: #e74c3c"></span> Trash</div>
            </div>
        </div>
        
        <!-- Details Table -->
        <div class="details">
            <h2>📋 Cleanup Details</h2>
            <table>
                <thead>
                    <tr>
                        <th>Category</th>
                        <th>Description</th>
                        <th class="size-col">Size</th>
                    </tr>
                </thead>
                <tbody>
                    <tr>
                        <td>🗂️ User Cache</td>
                        <td>~/.cache/* (protected caches retained)</td>
                        <td class="size-col">USER_CACHE_SIZE</td>
                    </tr>
                    <tr>
                        <td>📦 Package Cache</td>
                        <td>System package manager cache</td>
                        <td class="size-col">PKG_CACHE_SIZE</td>
                    </tr>
                    <tr>
                        <td>🖼️ Thumbnails</td>
                        <td>Image thumbnails cache</td>
                        <td class="size-col">THUMB_SIZE</td>
                    </tr>
                    <tr>
                        <td>🗑️ Trash</td>
                        <td>User trashbin</td>
                        <td class="size-col">TRASH_SIZE</td>
                    </tr>
                </tbody>
            </table>
        </div>
        
        <!-- Footer -->
        <div class="footer">
            <div>Generated by LinuxJanitor vSCRIPT_VERSION</div>
            <div class="made-with">🧹 Keeping your Linux clean since 2024</div>
        </div>
    </div>
</body>
</html>
HTMLEOF

    # Replace variables (escape user-controlled values for sed)
    local esc_version esc_timestamp esc_space esc_mode esc_mode_upper esc_distro
    local esc_user_cache esc_pkg_cache esc_thumb esc_trash
    esc_version=$(escape_for_sed "$SCRIPT_VERSION")
    esc_timestamp=$(escape_for_sed "$timestamp")
    esc_space=$(escape_for_sed "$space_freed_display")
    esc_mode=$(escape_for_sed "$CLEANUP_LEVEL")
    esc_mode_upper=$(escape_for_sed "${CLEANUP_LEVEL^^}")
    esc_distro=$(escape_for_sed "${DISTRO_NAME:-Unknown}")
    esc_user_cache=$(escape_for_sed "${user_cache_size:-N/A}")
    esc_pkg_cache=$(escape_for_sed "${pacman_cache_size:-N/A}")
    esc_thumb=$(escape_for_sed "${thumb_size:-N/A}")
    esc_trash=$(escape_for_sed "${trash_size:-N/A}")

    sed -i "s|SCRIPT_VERSION|${esc_version}|g" "$report_file"
    sed -i "s|TIMESTAMP|${esc_timestamp}|g" "$report_file"
    sed -i "s|SPACE_FREED|${esc_space}|g" "$report_file"
    sed -i "s|MODE_UPPER|${esc_mode_upper}|g" "$report_file"
    sed -i "s|MODE|${esc_mode}|g" "$report_file"
    sed -i "s|DISTRO|${esc_distro}|g" "$report_file"
    sed -i "s|USER_CACHE_SIZE|${esc_user_cache}|g" "$report_file"
    sed -i "s|PKG_CACHE_SIZE|${esc_pkg_cache}|g" "$report_file"
    sed -i "s|THUMB_SIZE|${esc_thumb}|g" "$report_file"
    sed -i "s|TRASH_SIZE|${esc_trash}|g" "$report_file"
    sed -i "s|50%|${pct}%|g" "$report_file"
    sed -i "s|stroke-dashoffset=\"220\"|stroke-dashoffset=\"${dashoffset}\"|g" "$report_file"
    
    print_success "HTML Report generated: $report_file"
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    main "$@"
fi