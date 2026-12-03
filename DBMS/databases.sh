#!/bin/bash
# ==========================================================
#  Database operations: Create / List / Connect / Drop
#  Loaded by main.sh with "source", so it can use:
#    DB_ROOT, current_db, validate_name, ensure_permission, MAX_NAME_LEN, database_menu,
#    pick_from_list, merge_order, print_names, VALID_NAMES, ORDERED_NAMES (validation.sh)
#    cm_ask_yes_no (common.sh)
#  A wrong input (bad name, name not found, bad answer) shows an error
#  and asks again. Only a system problem (a permission that cannot be
#  added, a failed mkdir/rm) goes back to the Main Menu.
# ==========================================================


# Fills ORDERED_NAMES with the databases (folders of DB_ROOT) in alphabetic order.
# VALID_NAMES (lower-case name -> real name) is filled too, for case-free searches.
load_databases() {
    local d
    declare -gA VALID_NAMES=()

    while IFS= read -r d; do
        VALID_NAMES["${d,,}"]="$d"
    done < <(find "$DB_ROOT" -mindepth 1 -maxdepth 1 -type d -printf '%f\n')

    merge_order
}

# $1 = the question. Shows the databases and asks for a number or a name.
# The real name goes into $picked. Returns 1 (after a message) if there is none.
select_database() {
    ensure_permission "$DB_ROOT" rx || return 1
    load_databases

    if (( ${#ORDERED_NAMES[@]} == 0 )); then
        echo "No databases found. Create one first (option 1)."; return 1
    fi

    print_names
    echo
    pick_from_list "Database" "$1"
}


# ---------- 1) Create Database ----------
create_database() {
    local name existing

    echo
    echo "=== Create Database ==="
    ensure_permission "$DB_ROOT" rwx || return

    echo "Rules: English letters, numbers and '_' only, must start with a letter,"
    echo "       max $MAX_NAME_LEN characters, no spaces, no duplicates, no MySQL reserved keywords."
    echo

    # ask again until the name is valid and not already used
    while true; do
        IFS= read -r -p "Enter database name: " name || { echo; exit 0; }

        validate_name "$name" "Database" || continue

        # the name must not exist already (letter case is ignored)
        load_databases
        existing="${VALID_NAMES[${name,,}]}"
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
    ensure_permission "$DB_ROOT" rx || return
    load_databases

    if (( ${#ORDERED_NAMES[@]} == 0 )); then
        echo "No databases found. Create one first (option 1)."
    else
        print_names
        echo "Total: ${#ORDERED_NAMES[@]}"
    fi
}


# ---------- 4) Drop Database ----------
drop_database() {
    local existing

    echo
    echo "=== Drop Database ==="
    select_database "Enter database number or name to drop: " || return
    existing="$picked"

    cm_ask_yes_no "Drop '$existing' and ALL its tables permanently?" || { echo "Cancelled. Nothing was deleted."; return; }

    # deleting needs write permission on both folders
    ensure_permission "$DB_ROOT" wx || return
    ensure_permission "$DB_ROOT/$existing" rwx || return

    # delete, then check that it is really gone
    rm -rf -- "$DB_ROOT/$existing" 2>/dev/null
    if [[ -e "$DB_ROOT/$existing" ]]; then
        echo "Error: Failed to drop database '$existing'."
    else
        echo "Done: Database '$existing' dropped."
    fi
}


# ---------- 3) Connect To Database ----------
connect_database() {
    local existing

    echo
    echo "=== Connect To Database ==="
    select_database "Enter database number or name to connect to: " || return
    existing="$picked"

    # we must be able to open the folder and change what is inside it
    ensure_permission "$DB_ROOT/$existing" rwx || return

    current_db="$existing"
    echo "Done: Connected to database '$current_db'."

    database_menu          # in tables.sh - returns when the user picks "Back"
    current_db=""
}
