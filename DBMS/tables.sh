#!/bin/bash
# ==========================================================
#  Table operations for the connected database
#  This file is loaded by main.sh with "source", so it can use:
#    DB_ROOT, current_db, read_menu_choice, validate_name,
#    ensure_permission, MAX_NAME_LEN, merge_order, print_names
#
#  A table is two files inside its database folder:
#    <table>.meta   one line per column ->  name:type:primary_key(yes/no)
#    <table>.data   the rows (empty until Insert)
#  Tables are listed in simple alphabetic order (A-Z, letter case ignored).
#  Any error prints a message and goes back to the Database Menu.
# ==========================================================


MAX_COLUMNS=1017       # same as MySQL (InnoDB)


# ---------- 1) Create Table ----------

# $1 = table name
# Returns 0 if the name is free, or prints an error and returns 1
table_name_is_free() {
    local table="$1" existing

    # letter case is ignored
    existing=$(find "$DB_ROOT/$current_db" -mindepth 1 -maxdepth 1 \
               \( -iname "$table.meta" -o -iname "$table.data" \) -printf '%f\n' | head -n 1)
    existing="${existing%.*}"

    if [[ -z "$existing" ]]; then
        return 0
    elif [[ "$existing" == "$table" ]]; then
        echo "Error: Table '$table' already exists."
    else
        echo "Error: A table named '$existing' already exists (names are not case-sensitive)."
    fi
    return 1
}

# The database folder must still exist and be usable
check_database() {
    ensure_permission "$DB_ROOT" rx || return 1
    if [[ ! -d "$DB_ROOT/$current_db" ]]; then
        echo "Error: Database '$current_db' no longer exists."; return 1
    fi
    ensure_permission "$DB_ROOT/$current_db" rwx
}

# $1 = table name, $2 = content of the .meta file
# Writes temporary files first, so a failure leaves nothing half-created
save_table() {
    local table="$1" content="$2"
    local path="$DB_ROOT/$current_db/$table"
    local tmp_meta="$DB_ROOT/$current_db/.$table.meta.tmp"
    local tmp_data="$DB_ROOT/$current_db/.$table.data.tmp"

    if { printf '%s' "$content" > "$tmp_meta" &&
         : > "$tmp_data" &&
         mv -- "$tmp_data" "$path.data" &&
         mv -- "$tmp_meta" "$path.meta"; } 2>/dev/null; then
        return 0
    fi

    # something failed: remove whatever was made
    rm -f -- "$tmp_meta" "$tmp_data" "$path.data" "$path.meta" 2>/dev/null
    return 1
}

create_table() {
    local table column type count i key content=""
    local -a names=() types=()
    local -A used=()            # column names already taken (lower case)

    echo
    echo "=== Create Table ==="
    check_database || return

    echo "Rules: English letters, numbers and '_' only, must start with a letter,"
    echo "       max $MAX_NAME_LEN characters, no spaces, no duplicates, no MySQL reserved keywords."
    echo

    # table name
    IFS= read -r -p "Enter table name: " table || { echo; exit 0; }
    validate_name "$table" "Table" || return
    table_name_is_free "$table" || return

    # number of columns
    read_menu_choice "$MAX_COLUMNS" "Enter number of columns [1-$MAX_COLUMNS]: " || return
    count="$choice"

    # name and datatype of every column
    for (( i = 0; i < count; i++ )); do
        echo
        echo "--- Column $((i + 1)) of $count ---"

        # ask again until the column name is valid and not a duplicate
        while true; do
            IFS= read -r -p "Enter column name: " column || { echo; exit 0; }
            validate_name "$column" "Column" || continue
            if [[ -n "${used[${column,,}]}" ]]; then
                echo "Error: Column '$column' is duplicated (names are not case-sensitive)."
                continue
            fi
            break
        done

        # ask again until the datatype choice is valid
        while true; do
            echo "  1) integer   2) string"
            read_menu_choice 2 "Choose datatype [1-2]: " && break
        done
        case "$choice" in
            1) type="integer" ;;
            2) type="string" ;;
        esac

        used[${column,,}]=1
        names+=("$column")
        types+=("$type")
    done

    # primary key (exactly one column)
    echo
    echo "Columns:"
    for (( i = 0; i < count; i++ )); do
        echo "  $((i + 1))) ${names[i]} (${types[i]})"
    done
    read_menu_choice "$count" "Choose the primary key column [1-$count]: " || return

    for (( i = 0; i < count; i++ )); do
        key="no"
        (( i + 1 == choice )) && key="yes"
        content+="${names[i]}:${types[i]}:$key"$'\n'
    done

    # check again: things may have changed while the user was typing
    check_database || return
    table_name_is_free "$table" || return

    if save_table "$table" "$content"; then
        echo "Done: Table '$table' created."
    else
        echo "Error: Failed to create table '$table'."
    fi
}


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
    local name existing answer leftover db_dir="$DB_ROOT/$current_db"

    echo
    echo "=== Drop Table ==="
    check_database || return
    load_tables

    if (( ${#ORDERED_NAMES[@]} == 0 )); then
        echo "No tables to drop."; return
    fi

    print_names
    echo
    IFS= read -r -p "Enter table name to drop: " name || { echo; exit 0; }

    validate_name "$name" "Table" || return

    # find the table (letter case is ignored)
    existing=$(find_listed_name "$name") || { echo "Error: Table '$name' does not exist."; return; }

    IFS= read -r -p "Drop table '$existing' and ALL its data permanently? (y/n): " answer || { echo; exit 0; }
    case "$answer" in
        y|Y|yes|YES|Yes) ;;
        n|N|no|NO|No) echo "Cancelled. Nothing was deleted."; return ;;
        "")           echo "Error: You didn't answer. Type y or n."; return ;;
        *)            echo "Error: '$answer' is not a valid answer. Type y or n."; return ;;
    esac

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
            1) create_table ;;
            2) list_tables ;;
            3) drop_table ;;
            4) echo "'Insert into Table' is not implemented yet." ;;
            5) echo "'Select From Table' is not implemented yet." ;;
            6) echo "'Delete From Table' is not implemented yet." ;;
            7) echo "'Update Table' is not implemented yet." ;;
            8) echo "Disconnected from '$current_db'."; return ;;
        esac
    done
}
