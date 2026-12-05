#!/bin/bash
# ==========================================================
#  Database operations: Create / List / Connect / Drop
#  Loaded by main.sh with "source", so it can use:
#    DB_ROOT, current_db, validate_name, ensure_permission, MAX_NAME_LEN, database_menu,
#    pick_from_list, merge_order, print_names, VALID_NAMES, ORDERED_NAMES (validation.sh)
#    cm_ask_yes_no (common.sh)
#  A wrong input (bad name, name not found, bad answer) shows an error
#  and asks again. Only a system problem (a permission that is missing,
#  a failed mkdir/rm) goes back to the Main Menu.
#  Permissions are only CHECKED here, never changed. Deleting a database needs
#  write permission on its folder and on DB_ROOT, not on the table files inside.
#  Going back: Create, Drop and Connect accept 0 to return to the Main Menu.
#  (0 alone is never a valid name, because a name must start with a letter,
#   so names like 0abc or 05 still get the normal error message.)
# ==========================================================


# Fills ORDERED_NAMES with the databases (folders of DB_ROOT) in alphabetic order.
# VALID_NAMES (lower-case name -> real name) is filled too, for case-free searches.
# A folder with an invalid name (hidden ".x", "my-db", a reserved word ...) is ignored,
# the same way load_tables ignores invalid table names.
load_databases() {
    local d
    declare -gA VALID_NAMES=()

    while IFS= read -r d; do
        validate_name "$d" "Database" > /dev/null || continue
        VALID_NAMES["${d,,}"]="$d"
    done < <(find "$DB_ROOT" -mindepth 1 -maxdepth 1 -type d -printf '%f\n')

    merge_order
}

# $1 = the question, $2 = "back" (optional).
# Shows the databases and asks for a number or a name.
# The real name goes into $picked. Returns 1 (after a message) if there is none.
# With "back", "0) Go Back to Main Menu" is shown and typing 0 returns 2.
select_database() {
    ensure_permission "$DB_ROOT" rx || return 1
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


# ---------- 1) Create Database ----------
create_database() {
    local name existing

    echo
    echo "=== Create Database ==="
    ensure_permission "$DB_ROOT" rwx || return

    echo "Rules: English letters, numbers and '_' only, must start with a letter,"
    echo "       max $MAX_NAME_LEN characters, no spaces, no duplicates, no MySQL reserved keywords."
    echo

    # ask again until the name is valid and not already used (0 = back)
    while true; do
        IFS= read -r -p "Enter database name (0 to go back): " name || { echo; exit 0; }

        # exactly 0 = back to the Main Menu (0abc, 05 ... still get the normal name error)
        if [[ "$name" == "0" ]]; then
            echo "Cancelled. No database was created."
            return
        fi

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
    # 0 = Go Back to Main Menu (returns without dropping anything)
    select_database "Enter database number or name to drop (0 to go back): " back || return
    existing="$picked"

    cm_ask_yes_no "Drop '$existing' and ALL its tables permanently?" || { echo "Cancelled. Nothing was deleted."; return; }

    # deleting needs write permission on both folders (the table files inside are
    # read-only on purpose, and rm -rf removes them without changing their permissions)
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
    # 0 = Go Back to Main Menu (returns without connecting)
    select_database "Enter database number or name to connect to (0 to go back): " back || return
    existing="$picked"

    # connecting only needs to open and read the folder: each write operation
    # checks for the write permission it needs when it runs
    ensure_permission "$DB_ROOT/$existing" rx || return

    current_db="$existing"
    echo "Done: Connected to database '$current_db'."

    database_menu          # in tables.sh - returns when the user picks "Back"
    current_db=""
}
