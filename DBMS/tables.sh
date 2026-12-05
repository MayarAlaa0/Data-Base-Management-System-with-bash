#!/bin/bash
# ==========================================================
#  Table operations for the connected database
#  This file is loaded by main.sh with "source", so it can use:
#    DB_ROOT, current_db, read_menu_choice, validate_name, validate_value,
#    ensure_permission, MAX_NAME_LEN, pick_from_list, print_names,
#    ORDERED_NAMES                                              (validation.sh)
#    cm_ask_yes_no, cm_choose_columns, cm_split_record          (common.sh)
#
#  A table is two files inside its database folder:
#    <table>.meta   one line per column ->  name:type:primary_key(yes/no)
#                   AT MOST ONE line has "yes". No "yes" at all = the table
#                   has no primary key (has_pk=0, pk_index=0).
#    <table>.data   the rows, one per line, values separated by ':'
#                   (an empty value = NULL, never in the primary key)
#  Insert is in insert.sh, List Tables / Drop Table in list_drop.sh and
#  Update Table in update_rows.sh (all loaded by main.sh too).
#  Select From Table is in select.sh, Alter Table in alter_table.sh,
#  Delete From Table in delete_rows.sh.
#  Any error prints a message and goes back to the Database Menu.
#
#  PERMISSIONS
#    The table files are read-only (READONLY_MODE = 444) between operations.
#    - Select / List only CHECK what they need (read on files, execute on
#      folders). They never run chmod.
#    - Create / Update / Delete / Alter replace a file by moving a new file
#      over it. That needs write permission on the FOLDER only, so the table
#      files are never made writable. The new file is made 444 before the move.
#    - Insert adds to the end of the .data file, so that one file is made
#      writable (u+w) only for the append and set back to 444 right after.
#    - Drop needs write permission on the folder only.
#
#  INTEGRITY
#    Every write operation calls load_table_meta and load_valid_records first,
#    and check_records on the new data before it is saved. A table that fails a
#    check is never overwritten.
# ==========================================================


MAX_COLUMNS=1017       # same as MySQL (InnoDB)
READONLY_MODE=444      # permissions of the table files (.meta, .data) between operations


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

# The database folder must still exist and can be read (Select, List, ...).
# It only checks: it never changes a permission.
check_database() {
    ensure_permission "$DB_ROOT" x || return 1
    if [[ ! -d "$DB_ROOT/$current_db" ]]; then
        echo "Error: Database '$current_db' no longer exists."; return 1
    fi
    ensure_permission "$DB_ROOT/$current_db" rx
}

# Same as check_database, and the folder must also allow changes: a file can only
# be created, replaced or deleted when its FOLDER is writable.
# Used by every operation that writes: Create, Insert, Update, Delete, Alter, Drop.
check_database_writable() {
    check_database || return 1
    ensure_permission "$DB_ROOT/$current_db" wx
}

# $1 = table name, $2 = content of the .meta file
# Step 1: write the two files as temporary files.
# Step 2: move them to their real names.
# If something fails, everything that was made is removed (the table is new,
# so nothing old can be lost).
save_table() {
    local table="$1" content="$2" ok=1
    local path="$DB_ROOT/$current_db/$table"
    local tmp_meta="$DB_ROOT/$current_db/.$table.meta.new.tmp"
    local tmp_data="$DB_ROOT/$current_db/.$table.data.new.tmp"

    # 1) the temporary files
    if ! printf '%s' "$content" > "$tmp_meta" 2>/dev/null; then
        ok=0
    elif ! : > "$tmp_data" 2>/dev/null; then
        ok=0
    elif ! chmod u+rwx -- "$tmp_meta" "$tmp_data" 2>/dev/null; then
        ok=0
    fi

    # 2) the real names
    if (( ok == 1 )); then
        if ! mv -- "$tmp_data" "$path.data" 2>/dev/null; then
            ok=0
        elif ! mv -- "$tmp_meta" "$path.meta" 2>/dev/null; then
            ok=0
        fi
    fi

    if (( ok == 0 )); then
        rm -f -- "$tmp_meta" "$tmp_data" "$path.data" "$path.meta" 2>/dev/null
        return 1
    fi
    return 0
}

# $1 = a column name. Returns 0 if col_names already has it (letter case is ignored).
column_name_is_used() {
    local c
    for c in "${col_names[@]}"; do
        if [[ "${c,,}" == "${1,,}" ]]; then return 0; fi
    done
    return 1
}

create_table() {
    local table column i key content=""
    # These locals hide the structure of the last used table and let the common
    # functions (cm_choose_columns -> cm_show_structure) work on the table being built.
    local selected_table="" pk_index=0 has_pk=0
    local -a col_names=() col_types=() columns=()

    echo
    echo "=== Create Table ==="
    check_database_writable || return

    echo "Rules: English letters, numbers and '_' only, must start with a letter,"
    echo "       max $MAX_NAME_LEN characters, no spaces, no duplicates, no MySQL reserved keywords."
    echo

    # table name: ask again until it is valid and not already used
    while true; do
        IFS= read -r -p "Enter table name: " table || { echo; exit 0; }
        validate_name "$table" "Table" || continue
        table_name_is_free "$table" || continue
        break
    done
    selected_table="$table"

    # columns: ask for one column, then ask if the user wants another one
    while true; do
        echo
        echo "--- Column $(( ${#col_names[@]} + 1 )) ---"

        # ask again until the column name is valid and not a duplicate
        while true; do
            IFS= read -r -p "Enter column name: " column || { echo; exit 0; }
            validate_name "$column" "Column" || continue
            if column_name_is_used "$column"; then
                echo "Error: Column '$column' is duplicated (names are not case-sensitive)."
                continue
            fi
            break
        done

        # ask again until the datatype choice is valid
        echo "  1) integer   2) string"
        until read_menu_choice 2 "Choose datatype [1-2]: "; do :; done

        col_names+=("$column")
        if [[ "$choice" == "1" ]]; then col_types+=("integer"); else col_types+=("string"); fi

        # stop at the maximum number of columns
        if (( ${#col_names[@]} >= MAX_COLUMNS )); then
            echo "Note: Maximum of $MAX_COLUMNS columns reached."
            break
        fi

        cm_ask_yes_no "Add another column?" || break
    done

    # primary key: OPTIONAL. y = choose one of the columns created above (0 = cancel)
    #                         n = the table is created without a primary key
    echo
    if cm_ask_yes_no "Do you want to define a Primary Key?"; then
        echo "Choose the primary key column."
        cm_choose_columns one || { echo "Cancelled. Table '$table' was not created."; return; }
        pk_index=$(( columns[0] + 1 ))
        has_pk=1
    else
        pk_index=0
        has_pk=0
    fi

    for (( i = 0; i < ${#col_names[@]}; i++ )); do
        if (( i + 1 == pk_index )); then key="yes"; else key="no"; fi
        content+="${col_names[i]}:${col_types[i]}:$key"$'\n'
    done

    # check again: things may have changed while the user was typing
    check_database_writable || return
    table_name_is_free "$table" || return

    if ! save_table "$table" "$content"; then
        echo "Error: Failed to create table '$table'."
        return
    fi

    # the new files are read-only, like every table file (if that fails, remove the table)
    if chmod "$READONLY_MODE" -- "$DB_ROOT/$current_db/$table.meta" "$DB_ROOT/$current_db/$table.data" 2>/dev/null; then
        if (( has_pk == 1 )); then
            echo "Done: Table '$table' created with primary key '${col_names[pk_index - 1]}'."
        else
            echo "Done: Table '$table' created without a primary key."
        fi
    else
        rm -f -- "$DB_ROOT/$current_db/$table.meta" "$DB_ROOT/$current_db/$table.data" 2>/dev/null
        echo "Error: Failed to set the permissions of table '$table'. The table was not created."
    fi
}


# ---------- Table helpers----------

selected_table=""      # table chosen by select_table
col_names=()           # filled by load_table_meta: column names, in order
col_types=()           # filled by load_table_meta: "integer" or "string"
pk_index=0             # filled by load_table_meta: primary key column number (from 1), 0 = no primary key
has_pk=0               # filled by load_table_meta: 1 = the table has a primary key, 0 = it has none

# Prints the names of the tables in the connected database, one per line.
# A name counts if it has a .meta or a .data file, so a damaged table
# (one file missing) is still listed and reported when it is chosen.
list_table_names() {
    find "$DB_ROOT/$current_db" -mindepth 1 -maxdepth 1 -type f \
         \( -name '*.meta' -o -name '*.data' \) ! -name '.*' -printf '%f\n' |
        sed 's/\.[^.]*$//' | sort -u
}

# Shows ALL the tables (damaged ones too, so they can be reported when chosen)
# and asks for a table number or name. Puts the name in $selected_table.
# Returns 1 (after printing a message) if there is no table to choose.
select_table() {
    mapfile -t ORDERED_NAMES < <(list_table_names)
    if (( ${#ORDERED_NAMES[@]} == 0 )); then
        echo "No tables found in '$current_db'. Create one first (option 1)."; return 1
    fi

    print_names
    echo
    pick_from_list "Table" "Enter table number or name: "
    selected_table="$picked"
}

# $1 = path of the .meta file
# Fills col_names, col_types, pk_index and has_pk.
# Returns 1 (after printing an error) if the file is missing, unreadable or damaged.
# A valid .meta has 1 to MAX_COLUMNS lines (name:type:key), valid and different
# column names, type integer or string, key yes or no, and ZERO or ONE "yes"
# (no "yes" = a table without a primary key: has_pk=0, pk_index=0).
# (A Windows line ending "\r" makes the key "yes\r", so such a file is damaged.)
load_table_meta() {
    local meta="$1" line name type key colons lineno=0 pk_count=0

    col_names=(); col_types=(); pk_index=0; has_pk=0

    if [[ ! -f "$meta" ]]; then
        echo "Error: The structure file of table '$selected_table' (.meta) is missing."; return 1
    fi
    ensure_permission "$meta" r || return 1

    while IFS= read -r line || [[ -n "$line" ]]; do
        lineno=$((lineno + 1))

        colons="${line//[^:]/}"
        if (( ${#colons} != 2 )); then
            echo "Error: The .meta file of '$selected_table' is damaged (line $lineno must be name:type:key)."; return 1
        fi
        IFS=: read -r name type key <<< "$line"

        if ! validate_name "$name" "Column" > /dev/null; then
            echo "Error: The .meta file of '$selected_table' is damaged (line $lineno: invalid column name '$name')."; return 1
        elif column_name_is_used "$name"; then
            echo "Error: The .meta file of '$selected_table' is damaged (line $lineno: column '$name' is duplicated)."; return 1
        elif [[ "$type" != "integer" && "$type" != "string" ]]; then
            echo "Error: The .meta file of '$selected_table' is damaged (line $lineno: unsupported datatype '$type')."; return 1
        elif [[ "$key" != "yes" && "$key" != "no" ]]; then
            echo "Error: The .meta file of '$selected_table' is damaged (line $lineno: primary key must be yes or no, not '$key')."; return 1
        fi

        col_names+=("$name")
        col_types+=("$type")
        if [[ "$key" == "yes" ]]; then
            pk_index=$lineno
            pk_count=$((pk_count + 1))
        fi
    done < "$meta"

    if (( lineno == 0 )); then
        echo "Error: The .meta file of '$selected_table' is empty."; return 1
    elif (( lineno > MAX_COLUMNS )); then
        echo "Error: The .meta file of '$selected_table' is damaged ($lineno columns, the maximum is $MAX_COLUMNS)."; return 1
    elif (( pk_count > 1 )); then
        echo "Error: The .meta file of '$selected_table' is damaged ($pk_count primary key columns, only 1 is allowed)."; return 1
    fi

    has_pk=$pk_count        # 0 = no primary key (pk_index stays 0), 1 = pk_index is its column number
    return 0
}


# ---------- Integrity checks (used by every write operation) ----------

# $1 = name of an array that holds record lines (one line of a .data file per element).
# Checks every record against col_names, col_types and pk_index:
#   - one value for every column
#   - every value fits its datatype (an empty value = NULL is fine, except in the primary key)
#   - the primary key is not empty and not repeated (only when the table has one)
# Returns 1 (after an error message) at the first problem. It changes nothing.
check_records() {
    local -n lines="$1"
    local n i key msg
    local -a REC=()
    local -A seen=()

    for (( n = 0; n < ${#lines[@]}; n++ )); do
        cm_split_record "${lines[n]}"

        if (( ${#REC[@]} != ${#col_names[@]} )); then
            echo "Error: Line $((n + 1)) of '$selected_table' has ${#REC[@]} value(s), but the table has ${#col_names[@]} column(s)."
            return 1
        fi

        for (( i = 0; i < ${#col_names[@]}; i++ )); do
            if [[ -z "${REC[i]}" ]]; then
                if (( i + 1 == pk_index )); then
                    echo "Error: Line $((n + 1)) of '$selected_table' has an empty primary key ('${col_names[i]}')."
                    return 1
                fi
                continue                                  # NULL
            fi
            if ! validate_value "${REC[i]}" "${col_types[i]}" "${col_names[i]}" > /dev/null; then
                msg=$(validate_value "${REC[i]}" "${col_types[i]}" "${col_names[i]}")
                echo "Error: Line $((n + 1)) of '$selected_table' is invalid: ${msg#Error: }"
                return 1
            fi
        done

        if (( pk_index > 0 )); then
            key="k${REC[pk_index - 1]}"
            if [[ -n "${seen[$key]}" ]]; then
                echo "Error: Line $((n + 1)) of '$selected_table' repeats the primary key '${REC[pk_index - 1]}' (already on line ${seen[$key]})."
                return 1
            fi
            seen[$key]=$((n + 1))
        fi
    done
    return 0
}

# Reads $data_file into "rows" and the primary keys into "pk_values", runs
# check_records on what it read, and needs READ permission only (the table files
# are read-only, 444). Used by every operation, the terminal ones and the GUI.
# The structure (col_names, col_types, pk_index) must be loaded first.
# pk_values stays empty when the table has no primary key.
# Returns 1 (after an error message) if the file is missing, unreadable or corrupted.
# A corrupted record is never skipped: the caller must stop and save nothing.
load_valid_records() {
    local line
    local -a REC=()

    rows=()
    pk_values=()

    if [[ ! -f "$data_file" || ! -r "$data_file" ]]; then
        echo "Error: The data file of '$selected_table' is missing or unreadable."
        return 1
    fi

    # "|| [[ -n $line ]]" also reads a last line without a line ending
    while IFS= read -r line || [[ -n "$line" ]]; do
        rows+=("$line")
    done < "$data_file"

    if ! check_records rows; then
        echo "       The table was not changed. Fix the file by hand first, then try again."
        rows=()
        return 1
    fi

    for line in "${rows[@]}"; do
        cm_split_record "$line"
        if (( pk_index > 0 )); then pk_values+=("${REC[pk_index - 1]}"); fi
    done
    return 0
}

# ---------- Insert / List / Drop / Update / Select / Alter / Delete ----------
# insert_into_table            -> insert.sh
# list_tables, drop_table      -> list_drop.sh
# update_rows                  -> update_rows.sh
# select_from_table            -> select.sh
# alter_table                  -> alter_table.sh
# delete_rows                  -> delete_rows.sh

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
    echo "  8) Alter Table"
    echo "  9) Back to Main Menu"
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
        read_menu_choice 9 || continue      # invalid input -> show the menu again

        case "$choice" in
            1) create_table ;;
            2) list_tables ;;
            3) drop_table ;;
            4) insert_into_table ;;
            5) select_from_table ;;
            6) delete_rows ;;
            7) update_rows ;;
            8) alter_table ;;
            9) echo "Disconnected from '$current_db'."; return ;;
        esac
    done
}
