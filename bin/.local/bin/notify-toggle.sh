#!/bin/bash

# Toggle script for Codex notifications
# Usage: notify-toggle.sh [on|off|toggle|status]

# Configuration
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/codex"
STATE_FILE="${STATE_DIR}/notify.state"

# Function to show current state
show_status() {
    if [ -f "$STATE_FILE" ]; then
        state=$(cat "$STATE_FILE" 2>/dev/null)
        if [ "$state" = "off" ]; then
            echo "Codex notifications: OFF"
        else
            echo "Codex notifications: ON"
        fi
    else
        echo "Codex notifications: ON (default)"
    fi
}

# Function to set state
set_state() {
    local new_state="$1"
    mkdir -p "$STATE_DIR"
    echo "$new_state" > "$STATE_FILE"
    
    if [ "$new_state" = "off" ]; then
        echo "Codex notifications turned OFF"
    else
        echo "Codex notifications turned ON"
    fi
}

# Function to toggle state
toggle_state() {
    local current_state="on"
    
    if [ -f "$STATE_FILE" ]; then
        current_state=$(cat "$STATE_FILE" 2>/dev/null)
    fi
    
    if [ "$current_state" = "off" ]; then
        set_state "on"
    else
        set_state "off"
    fi
}

# Main logic
case "${1:-status}" in
    on)
        set_state "on"
        ;;
    off)
        set_state "off"
        ;;
    toggle)
        toggle_state
        ;;
    status|"")
        show_status
        ;;
    *)
        echo "Usage: $0 [on|off|toggle|status]"
        echo ""
        echo "Commands:"
        echo "  on      - Enable Codex notifications"
        echo "  off     - Disable Codex notifications"
        echo "  toggle  - Toggle notifications on/off"
        echo "  status  - Show current status (default)"
        exit 1
        ;;
esac
