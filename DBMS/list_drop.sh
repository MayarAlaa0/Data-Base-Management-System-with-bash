#!/bin/bash
# ==========================================================
#  List Tables and Drop Table for the connected database
#  This file is loaded by main.sh with "source", so it can use:
#    DB_ROOT, current_db, validate_name, ensure_permission,
#    pick_from_list, merge_order, print_names (validation.sh),
#    check_database_writable, list_table_names, load_table_meta (tables.sh),
#    cm_ask_yes_no (common.sh)
#
#  load_tables      - finds the valid tables and fills ORDERED_NAMES (A-Z)
#  list_tables      - Database Menu option 2 (read-only: it only checks permissions)
#  drop_table       - Database Menu option 3 (asks for a number or a name, then y/n)
#                     Deleting a file needs write permission on its FOLDER, not on the
#                     file, so the table files are not touched before they are removed.
#  Any error prints a message and goes back to the Database Menu.
# ==========================================================


# ---------- 2) List Tables ----------

# $1 = path of a .meta file. Returns 0 if it is a healthy table definition.
# Uses the same checks as load_table_meta (one rule for the whole program).
# The locals keep the structure of the current table safe, and the file must
# already be readable, so listing never changes a permission.
meta_is_valid() {
    local selected_table="" pk_index=0 has_pk=0
    local -a col_names=() col_types=()

    [[ -r "$1" ]] || return 1
    load_table_meta "$1" > /dev/null 2>&1
}

# Fills ORDERED_NAMES with the valid tables of the connected database, in alphabetic order.
# A table is valid when it has BOTH regular files <name>.meta and <name>.data
# (not symlinks), a valid name and a healthy .meta.
# Silently ignored : hidden / temporary files, folders, invalid or reserved names.
# Warning + ignored: one of the two files is missing, or the .meta is empty/corrupted.
load_tables() {
    local dir="$DB_ROOT/$current_db" name
    declare -gA VALID_NAMES=()

    while IFS= read -r name; do
        validate_name "$name" "Table" > /dev/null || continue

        if [[ ! -f "$dir/$name.meta" || -L "$dir/$name.meta" ]]; then
            echo "Warning: Table '$name' is incomplete (.meta file is missing) - skipped."
        elif [[ ! -f "$dir/$name.data" || -L "$dir/$name.data" ]]; then
            echo "Warning: Table '$name' is incomplete (.data file is missing) - skipped."
        elif ! meta_is_valid "$dir/$name.meta"; then
            echo "Warning: Table '$name' has an empty or corrupted .meta file - skipped."
        else
            VALID_NAMES["${name,,}"]="$name"
        fi
    done < <(list_table_names)

    merge_order        # in validation.sh - sorts A-Z
}

list_tables() {
    echo
    if [[ -z "$current_db" ]]; then
        echo "Error: No database is currently connected."; return 1
    fi

    echo "=== Tables in $current_db ==="
    ensure_permission "$DB_ROOT" rx || return 1
    if [[ -L "$DB_ROOT/$current_db" || ! -d "$DB_ROOT/$current_db" ]]; then
        echo "Error: Database '$current_db' does not exist or is invalid."; return 1
    fi
    ensure_permission "$DB_ROOT/$current_db" rx || return 1

    load_tables

    if (( ${#ORDERED_NAMES[@]} == 0 )); then
        echo "No tables found."
    else
        print_names
    fi
    echo
    echo "Total: ${#ORDERED_NAMES[@]}"
}


# ---------- 3) Drop Table ----------
drop_table() {
    local existing db_dir="$DB_ROOT/$current_db"

    echo
    echo "=== Drop Table ==="
    check_database_writable || return       # the folder must allow deleting files
    load_tables

    if (( ${#ORDERED_NAMES[@]} == 0 )); then
        echo "No tables to drop."; return
    fi

    print_names
    echo

    # pick by number or by name (asks again until valid)
    pick_from_list "Table" "Enter table number or name to drop: "
    existing="$picked"

    cm_ask_yes_no "Drop table '$existing' and ALL its data permanently?" || { echo "Cancelled. Nothing was deleted."; return; }

    # things may have changed while the user was answering
    check_database_writable || return

    # delete the two files (no permission is added to them), then check that both are really gone
    rm -f -- "$db_dir/$existing.meta" "$db_dir/$existing.data" 2>/dev/null
    if [[ -e "$db_dir/$existing.meta" || -e "$db_dir/$existing.data" ]]; then
        echo "Error: Failed to drop table '$existing'."
    else
        echo "Done: Table '$existing' dropped."
    fi
}
