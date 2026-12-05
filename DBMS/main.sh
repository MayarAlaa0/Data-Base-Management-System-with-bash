#!/bin/bash
# ==========================================================
#  Bash Shell Script DBMS  -  START HERE:  bash main.sh
#
#  main.sh        this file: setup, Main Menu, program loop
#  validation.sh  name rules, menu input checking, permissions, value rules
#  common.sh      helpers shared by several files: yes/no question, split a record,
#                 load the records, choose columns (functions cm_...)
#  databases.sh   Create / List / Connect / Drop Database
#  tables.sh      Database Menu (after Connect), Create Table, table helpers
#  insert.sh      Insert Into Table
#  list_drop.sh   List Tables / Drop Table
#  where.sh       WHERE conditions (AND / OR, IS NULL / IS NOT NULL)
#  update_rows.sh Update Table (one record, or all records that match a WHERE)
#  select.sh      Select From Table (interactive query builder)
#  alter_table.sh Alter Table (columns, primary key, table name)
#
#  Any error prints a message and goes back to the menu.
# ==========================================================

# This script's folder. Databases are stored as folders inside it (./databases)
SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
DB_ROOT="$SCRIPT_DIR/databases"

current_db=""      # name of the connected database ("" = not connected)
choice=""          # last valid menu number (set by read_menu_choice)

# Load the other files. "source" runs them inside this program,
# so they can use the variables above and call each other's functions.
# (The order does not matter: functions are only used after everything is loaded.)
for file in validation.sh common.sh databases.sh tables.sh insert.sh list_drop.sh where.sh update_rows.sh select.sh alter_table.sh delete_rows.sh; do
    path="$SCRIPT_DIR/$file"
    [[ -f "$path" ]] || { echo "Error: $file not found next to main.sh."; exit 1; }

    # the file must be readable (ensure_permission is not loaded yet)
    if [[ ! -r "$path" ]]; then
        chmod u+r -- "$path" 2>/dev/null && [[ -r "$path" ]] ||
            { echo "Error: Could not add 'r' permission on '$path' (you may not be its owner)."; exit 1; }
        echo "Note: Permission was missing, so 'r' permission was added for you on '$path'."
    fi

    source "$path" || { echo "Error: Failed to load $file."; exit 1; }
done

# Create the databases folder on the first run
if [[ ! -d "$DB_ROOT" ]]; then
    ensure_permission "$SCRIPT_DIR" wx || exit 1
    mkdir -p "$DB_ROOT" || { echo "Error: Failed to create '$DB_ROOT'."; exit 1; }
fi

# Ctrl+C = exit quietly
trap 'echo; echo "Thank you for using Bash DBMS. Session closed."; exit 0' INT


# ---------- Main Menu ----------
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


# ---------- Program start ----------
while true; do
    show_main_menu
    read_menu_choice 5 || continue    # invalid input -> show the menu again

    case "$choice" in
        1) create_database ;;
        2) list_databases ;;
        3) connect_database ;;
        4) drop_database ;;
        5) echo "Thank you for using Bash DBMS. Session closed."; exit 0 ;;
    esac
done
