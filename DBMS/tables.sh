#!/bin/bash
# ==========================================================
#  Table operations for the connected database
#  This file is loaded by main.sh with "source", so it can use:
#    DB_ROOT, current_db, read_menu_choice, validate_name,
#    ensure_permission, MAX_NAME_LEN, merge_order, print_names, find_listed_name
#
#  A table is two files inside its database folder:
#    <table>.meta   one line per column ->  name:type:primary_key(yes/no)
#    <table>.data   the rows, one per line, values separated by ':'
#  List Tables / Drop Table show the tables in alphabetic order (A-Z, letter case ignored).
#  Select From Table is in select.sh.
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

    if {
        printf '%s' "$content" > "$tmp_meta" &&
        chmod u+rwx "$tmp_meta" &&
        : > "$tmp_data" &&
        chmod u+rwx "$tmp_data" &&
        mv -- "$tmp_data" "$path.data" &&
        mv -- "$tmp_meta" "$path.meta"
    } 2>/dev/null; then
        return 0
    fi

    # something failed: remove whatever was made
    rm -f -- "$tmp_meta" "$tmp_data" "$path.data" "$path.meta" 2>/dev/null
    return 1
}

create_table() {
    local table column type count i key content="" answer more raw pk=""
    local -a names=() types=()
    local -A used=()            # column names already taken (lower case)

    echo
    echo "=== Create Table ==="
    check_database || return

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

    # columns: ask for one column, then ask if the user wants another one
    while true; do
        echo
        echo "--- Column $(( ${#names[@]} + 1 )) ---"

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

        # stop at the maximum number of columns
        if (( ${#names[@]} >= MAX_COLUMNS )); then
            echo "Note: Maximum of $MAX_COLUMNS columns reached."
            break
        fi

        # ask again until the answer is y/yes or n/no
        while true; do
            IFS= read -r -p "Add another column? (y/yes or n/no): " answer || { echo; exit 0; }
            case "${answer,,}" in
                y|yes) more=1; break ;;
                n|no)  more=0; break ;;
                "")    echo "Error: You didn't answer. Type y/yes or n/no." ;;
                *)     echo "Error: '$answer' is not a valid answer. Type y/yes or n/no." ;;
            esac
        done
        (( more )) || break
    done

    # primary key (exactly one of the columns created above)
    count="${#names[@]}"
    echo
    echo "Columns:"
    for (( i = 0; i < count; i++ )); do
        echo "  $((i + 1))) ${names[i]} (${types[i]})"
    done

    # ask again until the user enters a valid column number or column name
    while [[ -z "$pk" ]]; do
        IFS= read -r -p "Choose the primary key column (number 1-$count or name): " raw || { echo; exit 0; }

        if [[ -z "$raw" ]]; then
            echo "Error: You didn't enter anything. Type a column number (1-$count) or a column name."
        elif [[ "$raw" =~ [[:space:]] ]]; then
            echo "Error: Input cannot contain spaces. Type a column number (1-$count) or a column name."
        elif [[ "$raw" =~ ^[$DIGITS]+$ ]]; then
            if (( ${#raw} > 10 )) || (( 10#$raw < 1 || 10#$raw > count )); then
                echo "Error: '$raw' is not in the columns list. Choose a number between 1 and $count."
            else
                pk=$(( 10#$raw ))
            fi
        else
            # match a column name (letter case is ignored)
            for (( i = 0; i < count; i++ )); do
                if [[ "${names[i],,}" == "${raw,,}" ]]; then
                    pk=$(( i + 1 ))
                    break
                fi
            done
            [[ -z "$pk" ]] && echo "Error: Column '$raw' does not exist. Choose a number (1-$count) or a name from the list."
        fi
    done

    for (( i = 0; i < count; i++ )); do
        key="no"
        (( i + 1 == pk )) && key="yes"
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


# ---------- 4) Insert Into Table ----------

selected_table=""      # table chosen by select_table
col_names=()           # filled by load_table_meta: column names, in order
col_types=()           # filled by load_table_meta: "integer" or "string"
pk_index=0             # filled by load_table_meta: primary key column number (from 1)

# Prints the names of the tables in the connected database, one per line.
# A name counts if it has a .meta or a .data file, so a damaged table
# (one file missing) is still listed and reported when it is chosen.
list_table_names() {
    find "$DB_ROOT/$current_db" -mindepth 1 -maxdepth 1 -type f \
         \( -name '*.meta' -o -name '*.data' \) ! -name '.*' -printf '%f\n' |
        sed 's/\.[^.]*$//' | sort -u
}

# Shows the tables and asks for a table number or name until it is valid and exists.
# Puts the table name (as stored on disk) in $selected_table.
# Returns 1 (after printing a message) if there is no table to choose.
select_table() {
    local tables name t
    local -a list=()

    tables=$(list_table_names)
    if [[ -z "$tables" ]]; then
        echo "No tables found in '$current_db'. Create one first (option 1)."; return 1
    fi
    mapfile -t list <<< "$tables"

    echo "$tables" | nl -w3 -s') '
    echo

    while true; do
        IFS= read -r -p "Enter table number or name: " name || { echo; exit 0; }

        # a menu number (table names can never be only digits, so this is not ambiguous)
        if [[ "$name" =~ ^[$DIGITS]+$ ]]; then
            if [[ "$name" =~ ^0[$DIGITS]+$ ]]; then
                echo "Error: '$name' has leading zeros. Type the number plainly (e.g. 1)."
            elif (( ${#name} > 10 )) || (( 10#$name < 1 || 10#$name > ${#list[@]} )); then
                echo "Error: '$name' is not in the table list. Choose a number between 1 and ${#list[@]}."
            else
                selected_table="${list[10#$name - 1]}"
                return 0
            fi
            continue
        fi

        validate_name "$name" "Table" || continue

        # find the table (letter case is ignored: 'STUDENTS' finds 'students')
        selected_table=""
        for t in "${list[@]}"; do
            if [[ "${t,,}" == "${name,,}" ]]; then selected_table="$t"; break; fi
        done

        [[ -n "$selected_table" ]] && return 0
        echo "Error: Table '$name' does not exist."
    done
}

# $1 = path of the .meta file
# Fills col_names, col_types and pk_index.
# Returns 1 (after printing an error) if the file is missing, unreadable or damaged.
# A valid .meta has one line per column (name:type:key), valid and different
# column names, type integer or string, key yes or no, and exactly one "yes".
load_table_meta() {
    local meta="$1" line name type key colons lineno=0 pk_count=0
    local -A seen=()

    col_names=(); col_types=(); pk_index=0

    if [[ ! -f "$meta" ]]; then
        echo "Error: The structure file of table '$selected_table' (.meta) is missing."; return 1
    fi
    ensure_permission "$meta" r || return 1

    while IFS= read -r line || [[ -n "$line" ]]; do
        (( ++lineno ))

        colons="${line//[^:]/}"
        if (( ${#colons} != 2 )); then
            echo "Error: The .meta file of '$selected_table' is damaged (line $lineno must be name:type:key)."; return 1
        fi
        IFS=: read -r name type key <<< "$line"

        if ! validate_name "$name" "Column" > /dev/null; then
            echo "Error: The .meta file of '$selected_table' is damaged (line $lineno: invalid column name '$name')."; return 1
        elif [[ -n "${seen[${name,,}]}" ]]; then
            echo "Error: The .meta file of '$selected_table' is damaged (line $lineno: column '$name' is duplicated)."; return 1
        elif [[ "$type" != "integer" && "$type" != "string" ]]; then
            echo "Error: The .meta file of '$selected_table' is damaged (line $lineno: unsupported datatype '$type')."; return 1
        elif [[ "$key" != "yes" && "$key" != "no" ]]; then
            echo "Error: The .meta file of '$selected_table' is damaged (line $lineno: primary key must be yes or no, not '$key')."; return 1
        fi

        seen[${name,,}]=1
        col_names+=("$name")
        col_types+=("$type")
        if [[ "$key" == "yes" ]]; then
            pk_index=$lineno
            (( ++pk_count ))
        fi
    done < "$meta"

    if (( lineno == 0 )); then
        echo "Error: The .meta file of '$selected_table' is empty."; return 1
    elif (( pk_count == 0 )); then
        echo "Error: The .meta file of '$selected_table' is damaged (no primary key column)."; return 1
    elif (( pk_count > 1 )); then
        echo "Error: The .meta file of '$selected_table' is damaged ($pk_count primary key columns, only 1 is allowed)."; return 1
    fi
    return 0
}

# $1 = path of the .data file, $2 = primary key column number, $3 = the value
# Exit status: 0 = a record already has this value in that column
#              1 = no record has it (also when the file is empty)
#              2 = the file could not be read
# The value goes in through the environment (not -v) so awk does not change
# backslashes, and it is compared as text, so "1" and "1.0" are different.
pk_exists() {
    PK_VALUE="$3" awk -F':' -v col="$2" '
        ($col "") == ENVIRON["PK_VALUE"] { found = 1; exit }
        END { exit (found ? 0 : 1) }
    ' "$1"
}

# Tells the user the result of pk_exists. $1 = its exit status, $2 = the value.
# Returns 0 if the value is free to use, 1 if it is taken or the check failed.
report_pk_check() {
    case "$1" in
        0) echo "Error: Primary key value '$2' already exists in table '$selected_table'. Enter a different value."; return 1 ;;
        1) return 0 ;;
        *) echo "Error: Could not read the data file of '$selected_table' to check the primary key."; return 1 ;;
    esac
}

insert_into_table() {
    local meta data i count value line rc old_size answer
    local -a values=()

    echo
    echo "=== Insert Into Table ==="
    check_database || return
    select_table || return

    meta="$DB_ROOT/$current_db/$selected_table.meta"
    data="$DB_ROOT/$current_db/$selected_table.data"

    # the table must be complete and healthy before anything is asked
    load_table_meta "$meta" || return
    if [[ ! -f "$data" ]]; then
        echo "Error: The data file of table '$selected_table' (.data) is missing."; return
    fi
    ensure_permission "$data" rw || return
    if [[ -s "$data" && -n "$(tail -c 1 "$data")" ]]; then
        echo "Error: The data file of '$selected_table' is damaged (the last record has no line ending)."; return
    fi

    count="${#col_names[@]}"
    echo
    echo "Table '$selected_table' has $count column(s). Enter a value for each one."
    echo "Rules: integer = whole number (e.g. 15, -3); string = text, no ':' and no space at the start or end."

    # one record per round: repeat until the user answers "n"
    while true; do
        values=()

        # ask for every column, again and again until the value is valid
        # (nothing is written to the file in this loop)
        echo
        for (( i = 0; i < count; i++ )); do
            while true; do
                if (( i + 1 == pk_index )); then
                    IFS= read -r -p "Enter ${col_names[i]} (${col_types[i]}, primary key): " value || { echo; exit 0; }
                else
                    IFS= read -r -p "Enter ${col_names[i]} (${col_types[i]}): " value || { echo; exit 0; }
                fi

                validate_value "$value" "${col_types[i]}" "${col_names[i]}" || continue

                if (( i + 1 == pk_index )); then
                    pk_exists "$data" "$pk_index" "$value"; rc=$?
                    report_pk_check "$rc" "$value" || continue
                fi
                break
            done
            values+=("$value")
        done

        # the record must have exactly one value for every column
        if (( ${#values[@]} != count )); then
            echo "Error: Expected $count values but got ${#values[@]}. Nothing was inserted."; return
        fi

        # check again: things may have changed while the user was typing
        check_database || return
        if [[ ! -f "$data" ]]; then
            echo "Error: The data file of table '$selected_table' (.data) is missing. Nothing was inserted."; return
        fi
        ensure_permission "$data" rw || return
        pk_exists "$data" "$pk_index" "${values[pk_index - 1]}"; rc=$?
        report_pk_check "$rc" "${values[pk_index - 1]}" || { echo "Nothing was inserted."; return; }

        # write the whole record in one step (values joined with ':')
        line=$(IFS=:; printf '%s' "${values[*]}")
        old_size=$(stat -c %s -- "$data")
        if printf '%s\n' "$line" >> "$data" 2>/dev/null; then
            echo "Done: Record inserted into table '$selected_table'."
        else
            # the write failed: cut the file back to what it was
            truncate -s "$old_size" -- "$data" 2>/dev/null
            echo "Error: Failed to write to '$selected_table'. Nothing was inserted."; return
        fi

        # ask again until the answer is y/yes or n/no
        while true; do
            IFS= read -r -p "Add another record? (y/yes or n/no): " answer || { echo; exit 0; }
            case "${answer,,}" in
                y|yes) break ;;
                n|no)  return ;;
                "")    echo "Error: You didn't answer. Type y/yes or n/no." ;;
                *)     echo "Error: '$answer' is not a valid answer. Type y/yes or n/no." ;;
            esac
        done
    done
}

# ---------- Select From Table ----------
# select_from_table is in select.sh (loaded by main.sh after this file).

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
            4) insert_into_table ;;
            5) select_from_table ;;
            6) echo "'Delete From Table' is not implemented yet." ;;
            7) echo "'Update Table' is not implemented yet." ;;
            8) echo "Disconnected from '$current_db'."; return ;;
        esac
    done
}
