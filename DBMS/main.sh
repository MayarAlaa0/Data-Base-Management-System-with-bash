#!/bin/bash

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
DB_ROOT="$SCRIPT_DIR/databases"

current_db=""
choice=""

for file in validation.sh common.sh databases.sh tables.sh insert.sh list_drop.sh where.sh update_rows.sh select.sh alter_table.sh delete_rows.sh; do
    path="$SCRIPT_DIR/$file"
    [[ -f "$path" ]] || { echo "Error: $file not found next to main.sh."; exit 1; }
    source "$path" || { echo "Error: Failed to load $file."; exit 1; }
done

if [[ ! -d "$DB_ROOT" ]]; then
    mkdir -p "$DB_ROOT" || { echo "Error: Failed to create '$DB_ROOT'."; exit 1; }
fi

trap 'echo; echo "Thank you for using Bash DBMS. Session closed."; exit 0' INT

show_main_menu() {
    echo
    echo "========== Main Menu =========="
    echo "  1) Create Database"
    echo "  2) List Databases"
    echo "  3) Connect To Database"
    echo "  4) Drop Database"
    echo "  5) Exit"
    echo "==============================="
}

while true; do
    show_main_menu
    read_menu_choice 5 || continue

    case "$choice" in
        1) create_database ;;
        2) list_databases ;;
        3) connect_database ;;
        4) drop_database ;;
        5) echo "Thank you for using Bash DBMS. Session closed."; exit 0 ;;
    esac
done
