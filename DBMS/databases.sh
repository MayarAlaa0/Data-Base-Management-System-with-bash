#!/bin/bash
# ==========================================================
#  Database operations: Create / List / Connect / Drop
#  Loaded by main.sh with "source", so it can use:
#    DB_ROOT, current_db, validate_name, ensure_permission, MAX_NAME_LEN, database_menu
#  A wrong input (bad name, name not found, bad answer) shows an error
#  and asks again. Only a system problem (a permission that cannot be
#  added, a failed mkdir/rm) goes back to the Main Menu.
# ==========================================================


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
        existing=$(find "$DB_ROOT" -mindepth 1 -maxdepth 1 -type d -iname "$name" -printf '%f\n' | head -n 1)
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
    local dbs

    echo
    echo "=== Databases ==="
    ensure_permission "$DB_ROOT" rx || return
    dbs=$(find "$DB_ROOT" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort)

    if [[ -z "$dbs" ]]; then
        echo "No databases found. Create one first (option 1)."
    else
        echo "$dbs" | nl -w3 -s') '
        echo "Total: $(echo "$dbs" | wc -l)"
    fi
}


# ---------- 4) Drop Database ----------
drop_database() {
    local dbs name existing answer

    echo
    echo "=== Drop Database ==="
    ensure_permission "$DB_ROOT" rx || return
    dbs=$(find "$DB_ROOT" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort)

    if [[ -z "$dbs" ]]; then
        echo "No databases to drop."; return
    fi

    echo "$dbs" | nl -w3 -s') '
    echo

    # ask again until the name is valid and the database exists
    while true; do
        IFS= read -r -p "Enter database name to drop: " name || { echo; exit 0; }

        validate_name "$name" "Database" || continue

        # find the database (letter case is ignored: 'SCHOOL' finds 'school')
        existing=$(find "$DB_ROOT" -mindepth 1 -maxdepth 1 -type d -iname "$name" -printf '%f\n' | head -n 1)
        if [[ -z "$existing" ]]; then
            echo "Error: Database '$name' does not exist."; continue
        fi
        break
    done

    # ask again until the answer is y or n
    while true; do
        IFS= read -r -p "Drop '$existing' and ALL its tables permanently? (y/n): " answer || { echo; exit 0; }
        case "$answer" in
            y|Y|yes|YES|Yes) break ;;
            n|N|no|NO|No) echo "Cancelled. Nothing was deleted."; return ;;
            "")           echo "Error: You didn't answer. Type y or n." ;;
            *)            echo "Error: '$answer' is not a valid answer. Type y or n." ;;
        esac
    done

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
    local dbs name existing

    echo
    echo "=== Connect To Database ==="
    ensure_permission "$DB_ROOT" rx || return
    dbs=$(find "$DB_ROOT" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort)

    if [[ -z "$dbs" ]]; then
        echo "No databases to connect to. Create one first (option 1)."; return
    fi

    echo "$dbs" | nl -w3 -s') '
    echo

    # ask again until the name is valid and the database exists
    while true; do
        IFS= read -r -p "Enter database name to connect to: " name || { echo; exit 0; }

        validate_name "$name" "Database" || continue

        # find the database (letter case is ignored: 'SCHOOL' finds 'school')
        existing=$(find "$DB_ROOT" -mindepth 1 -maxdepth 1 -type d -iname "$name" -printf '%f\n' | head -n 1)
        if [[ -z "$existing" ]]; then
            echo "Error: Database '$name' does not exist."; continue
        fi
        break
    done

    # we must be able to open the folder and change what is inside it
    ensure_permission "$DB_ROOT/$existing" rwx || return

    current_db="$existing"
    echo "Done: Connected to database '$current_db'."

    database_menu          # in tables.sh - returns when the user picks "Back"
    current_db=""
}
