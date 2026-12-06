#!/bin/bash
load_databases() {
    local d
    ORDERED_NAMES=()

    while IFS= read -r d; do
        validate_name "$d" "Database" > /dev/null || continue
        ORDERED_NAMES+=("$d")
    done < <(find "$DB_ROOT" -mindepth 1 -maxdepth 1 -type d -printf '%f\n')

    sort_names
}

select_database() {
    load_databases

    if (( ${#ORDERED_NAMES[@]} == 0 )); then
        echo "No databases found. Create one first (option 1)."; return 1
    fi

    print_names
    if [[ "$2" == "back" ]]; then
        printf '%3d) %s\n' 0 "Go Back to Main Menu"
    fi
    echo
    pick_from_list "Database" "$1" "$2"
}

create_database() {
    local name existing

    echo
    echo "=== Create Database ==="

    echo "Rules: letters, numbers and '_' only, must start with a letter,"
    echo "       max $MAX_NAME_LEN characters, no spaces, no duplicates, no MySQL reserved keywords."
    echo

    while true; do
        IFS= read -r -p "Enter database name (0 to go back): " name || { echo; exit 0; }

        if [[ "$name" == "0" ]]; then
            echo "Cancelled. No database was created."
            return
        fi

        validate_name "$name" "Database" || continue

        load_databases
        existing=$(find_listed_name "$name")
        if [[ "$existing" == "$name" ]]; then
            echo "Error: Database '$name' already exists."; continue
        elif [[ -n "$existing" ]]; then
            echo "Error: A database named '$existing' already exists (names are not case-sensitive)."; continue
        fi
        break
    done

    if mkdir "$DB_ROOT/$name" 2>/dev/null; then
        echo "Done: Database '$name' created."
    else
        echo "Error: Failed to create database '$name'."
    fi
}


# ---------- 2) List Databases ----------
list_databases() {
    echo
    echo "=== Databases ==="
    load_databases

    if (( ${#ORDERED_NAMES[@]} == 0 )); then
        echo "No databases found. Create one first (option 1)."
    else
        print_names
        echo "Total: ${#ORDERED_NAMES[@]}"
    fi
}

drop_database() {
    local existing

    echo
    echo "=== Drop Database ==="
    select_database "Enter database number or name to drop (0 to go back): " back || return
    existing="$picked"

    cm_ask_yes_no "Drop '$existing' and ALL its tables permanently?" || { echo "Cancelled. Nothing was deleted."; return; }

    rm -rf -- "$DB_ROOT/$existing" 2>/dev/null
    if [[ -e "$DB_ROOT/$existing" ]]; then
        echo "Error: Failed to drop database '$existing'."
    else
        echo "Done: Database '$existing' dropped."
    fi
}

connect_database() {
    local existing

    echo
    echo "=== Connect To Database ==="
    select_database "Enter database number or name to connect to (0 to go back): " back || return
    existing="$picked"

    current_db="$existing"
    echo "Done: Connected to database '$current_db'."

    database_menu          
    current_db=""
}
