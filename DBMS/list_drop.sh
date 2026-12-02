#!/bin/bash
# ==========================================================
#  List Tables and Drop Table for the connected database
#  This file is loaded by main.sh with "source", so it can use:
#    DB_ROOT, current_db, validate_name, ensure_permission,
#    pick_from_list, merge_order, print_names, find_listed_name (validation.sh),
#    check_database, MAX_COLUMNS (tables.sh)
#
#  load_tables      - finds the valid tables and fills ORDERED_NAMES (A-Z)
#  list_tables      - Database Menu option 2
#  drop_table       - Database Menu option 3 (asks for a number or a name, then y/n)
#  Any error prints a message and goes back to the Database Menu.
# ==========================================================


# ---------- 2) List Tables ----------

# Returns 0 if the .meta file is a healthy table definition:
#   every line = name:integer|string:yes|no, valid + unique column names,
#   at least one column, exactly one primary key.
meta_is_valid() {
    local file="$1" line cname ctype ckey extra count=0 keys=0
    local -A cols=()

    [[ -r "$file" ]] || return 1
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%$'\r'}"
        IFS=: read -r cname ctype ckey extra <<< "$line"
        [[ -z "$extra" ]] || return 1
        validate_name "$cname" "Column" >/dev/null 2>&1 || return 1
        [[ "$ctype" == "integer" || "$ctype" == "string" ]] || return 1
        case "$ckey" in
            yes) (( keys++ )) ;;
            no)  ;;
            *)   return 1 ;;
        esac
        [[ -n "${cols[${cname,,}]+x}" ]] && return 1        # duplicate column
        cols[${cname,,}]=1
        (( count++ ))
    done < "$file"

    (( count >= 1 && count <= MAX_COLUMNS && keys == 1 ))
}

# Fills ORDERED_NAMES with the valid tables of the connected database, in alphabetic order.
# A table is valid when it has BOTH regular files <name>.meta and <name>.data,
# a valid name and a healthy .meta.
# Silently ignored : temp / backup / hidden files, folders, symlinks, invalid or reserved names.
# Warning + ignored: only one of the two files exists, or the .meta is empty/corrupted.
load_tables() {
    local db_dir="$DB_ROOT/$current_db" f base ext key old_nullglob
    local -A has_meta=() has_data=() skip=()
    declare -gA VALID_NAMES=()
    ORDERED_NAMES=()

    old_nullglob=$(shopt -p nullglob)
    shopt -s nullglob
    for f in "$db_dir"/*.meta "$db_dir"/*.data; do          # '*' does not match hidden files
        base="${f##*/}"; ext="${base##*.}"; base="${base%.*}"
        validate_name "$base" "Table" >/dev/null 2>&1 || continue
        key="${base,,}"
        if [[ -L "$f" || ! -f "$f" ]]; then                  # symlink or folder
            skip["$key"]=1; continue
        fi
        if [[ "$ext" == "meta" ]]; then has_meta["$key"]="$base"; else has_data["$key"]="$base"; fi
    done
    eval "$old_nullglob"

    for key in "${!has_meta[@]}"; do
        [[ -n "${skip[$key]+x}" ]] && continue
        if [[ -z "${has_data[$key]+x}" ]]; then
            echo "Warning: Table '${has_meta[$key]}' is incomplete (.data file is missing) - skipped."
        elif ! meta_is_valid "$db_dir/${has_meta[$key]}.meta"; then
            echo "Warning: Table '${has_meta[$key]}' has an empty or corrupted .meta file - skipped."
        else
            VALID_NAMES["$key"]="${has_meta[$key]}"
        fi
    done
    for key in "${!has_data[@]}"; do
        [[ -n "${skip[$key]+x}" || -n "${has_meta[$key]+x}" ]] && continue
        echo "Warning: Table '${has_data[$key]}' is incomplete (.meta file is missing) - skipped."
    done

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
    local existing answer leftover db_dir="$DB_ROOT/$current_db"

    echo
    echo "=== Drop Table ==="
    check_database || return
    load_tables

    if (( ${#ORDERED_NAMES[@]} == 0 )); then
        echo "No tables to drop."; return
    fi

    print_names
    echo

    # pick by number or by name (asks again until valid)
    pick_from_list "Table" "Enter table number or name to drop: "
    existing="$picked"

    # ask again until the answer is y or n
    while true; do
        IFS= read -r -p "Drop table '$existing' and ALL its data permanently? (y/yes or n/no): " answer || { echo; exit 0; }
        case "$answer" in
            y|Y|yes|YES|Yes) break ;;
            n|N|no|NO|No) echo "Cancelled. Nothing was deleted."; return ;;
            "")           echo "Error: You didn't answer. Type y/yes or n/no." ;;
            *)            echo "Error: '$answer' is not a valid answer. Type y/yes or n/no." ;;
        esac
    done

    # things may have changed while the user was answering
    check_database || return

    find "$db_dir" -mindepth 1 -maxdepth 1 \
         \( -iname "$existing.meta" -o -iname "$existing.data" \) -delete 2>/dev/null

    # check that both files are really gone
    leftover=$(find "$db_dir" -mindepth 1 -maxdepth 1 \
               \( -iname "$existing.meta" -o -iname "$existing.data" \) -print -quit)
    if [[ -n "$leftover" ]]; then
        echo "Error: Failed to drop table '$existing'."
    else
        echo "Done: Table '$existing' dropped."
    fi
}
