#!/bin/bash
# ==========================================================
#  Database operations: Create / List / Connect / Drop
#  Loaded by main.sh with "source", so it can use:
#    DB_ROOT, current_db, validate_name, ensure_permission, MAX_NAME_LEN, database_menu
#  Databases are listed in simple alphabetic order (A-Z, letter case ignored).
#  Any error prints a message and returns to the Main Menu.
# ==========================================================


# Fills ORDERED_NAMES with the valid databases, in alphabetic order.
# Ignored: hidden folders, symbolic links, files, folders with invalid names.
load_databases() {
    local d name old_nullglob
    declare -gA VALID_NAMES=()
    ORDERED_NAMES=()

    old_nullglob=$(shopt -p nullglob)
    shopt -s nullglob
    for d in "$DB_ROOT"/*/; do            # '*' does not match hidden folders
        d="${d%/}"; name="${d##*/}"
        [[ -L "$d" || ! -d "$d" ]] && continue
        validate_name "$name" "Database" >/dev/null 2>&1 || continue
        VALID_NAMES["${name,,}"]="$name"
    done
    eval "$old_nullglob"

    merge_order        # in validation.sh - sorts A-Z
}


# ---------- 1) Create Database ----------
create_database() {
    local name existing

    echo
    echo "=== Create Database ==="
    echo "Rules: English letters, numbers and '_' only, must start with a letter,"
    echo "       max $MAX_NAME_LEN characters, no spaces, no duplicates, no MySQL reserved keywords."
    echo
    IFS= read -r -p "Enter database name: " name || { echo; exit 0; }

    validate_name "$name" "Database" || return
    ensure_permission "$DB_ROOT" rwx || return

    # the name must not exist already (letter case is ignored)
    existing=$(find "$DB_ROOT" -mindepth 1 -maxdepth 1 -type d -iname "$name" -printf '%f\n' | head -n 1)
    if [[ "$existing" == "$name" ]]; then
        echo "Error: Database '$name' already exists."; return
    elif [[ -n "$existing" ]]; then
        echo "Error: A database named '$existing' already exists (names are not case-sensitive)."; return
    fi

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
    fi
    echo
    echo "Total: ${#ORDERED_NAMES[@]}"
}


# ---------- 4) Drop Database ----------
drop_database() {
    local name existing answer

    echo
    echo "=== Drop Database ==="
    ensure_permission "$DB_ROOT" rx || return
    load_databases

    if (( ${#ORDERED_NAMES[@]} == 0 )); then
        echo "No databases to drop."; return
    fi

    print_names
    echo
    IFS= read -r -p "Enter database name to drop: " name || { echo; exit 0; }

    validate_name "$name" "Database" || return

    # find the database (letter case is ignored: 'SCHOOL' finds 'school')
    existing=$(find_listed_name "$name") || { echo "Error: Database '$name' does not exist."; return; }

    # ask for confirmation
    IFS= read -r -p "Drop '$existing' and ALL its tables permanently? (y/n): " answer || { echo; exit 0; }
    case "$answer" in
        y|Y|yes|YES|Yes) ;;
        n|N|no|NO|No) echo "Cancelled. Nothing was deleted."; return ;;
        "")           echo "Error: You didn't answer. Type y or n."; return ;;
        *)            echo "Error: '$answer' is not a valid answer. Type y or n."; return ;;
    esac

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
    local name existing

    echo
    echo "=== Connect To Database ==="
    ensure_permission "$DB_ROOT" rx || return
    load_databases

    if (( ${#ORDERED_NAMES[@]} == 0 )); then
        echo "No databases to connect to. Create one first (option 1)."; return
    fi

    print_names
    echo
    IFS= read -r -p "Enter database name to connect to: " name || { echo; exit 0; }

    validate_name "$name" "Database" || return

    existing=$(find_listed_name "$name") || { echo "Error: Database '$name' does not exist."; return; }

    # we must be able to open the folder and change what is inside it
    ensure_permission "$DB_ROOT/$existing" rwx || return

    current_db="$existing"
    echo "Done: Connected to database '$current_db'."

    database_menu          # in tables.sh - returns when the user picks "Back"
    current_db=""
}

