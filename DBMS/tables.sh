#!/bin/bash
# ==========================================================
#  Table operations for the connected database
#  This file is loaded by main.sh with "source", so it can use:
#    DB_ROOT, current_db, read_menu_choice, validate_name
#  Any error prints a message and goes back to the Database Menu.
# ==========================================================


# ---------- Database Menu ----------
show_database_menu() {
    echo
    echo "====== Database: $current_db ======"
    echo "  1) Create Table"
    echo "  2) List Tables"
    echo "  3) Drop Table"
    echo "  4) Insert into Table"
    echo "  5) Select From Table"
    echo "  6) Delete From Table"
    echo "  7) Update Table"
    echo "  8) Back to Main Menu"
    echo "=============================="
}

# Runs the Database Menu until the user picks "Back to Main Menu"
database_menu() {
    # never show this menu without a valid connection
    if [[ -z "$current_db" || ! -d "$DB_ROOT/$current_db" ]]; then
        echo "Error: Not connected to a valid database."; return
    fi

    while true; do
        show_database_menu
        read_menu_choice 8 || continue      # invalid input -> show the menu again

        case "$choice" in
            1) echo "'Create Table' is not implemented yet." ;;
            2) echo "'List Tables' is not implemented yet." ;;
            3) echo "'Drop Table' is not implemented yet." ;;
            4) echo "'Insert into Table' is not implemented yet." ;;
            5) echo "'Select From Table' is not implemented yet." ;;
            6) echo "'Delete From Table' is not implemented yet." ;;
            7) echo "'Update Table' is not implemented yet." ;;
            8) echo "Disconnected from '$current_db'."; return ;;
        esac
    done
}
