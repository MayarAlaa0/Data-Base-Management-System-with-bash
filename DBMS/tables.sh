#!/bin/bash

MAX_COLUMNS=1017

table_name_is_free() {
    local table="$1" existing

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

check_database() {
    if [[ ! -d "$DB_ROOT/$current_db" ]]; then
        echo "Error: Database '$current_db' no longer exists."; return 1
    fi
    return 0
}

save_table() {
    local table="$1" content="$2" ok=1
    local path="$DB_ROOT/$current_db/$table"
    local tmp_meta="$DB_ROOT/$current_db/.$table.meta.new.tmp"
    local tmp_data="$DB_ROOT/$current_db/.$table.data.new.tmp"

    if ! printf '%s' "$content" > "$tmp_meta" 2>/dev/null; then
        ok=0
    elif ! : > "$tmp_data" 2>/dev/null; then
        ok=0
    fi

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

column_name_is_used() {
    local c
    for c in "${col_names[@]}"; do
        if [[ "${c,,}" == "${1,,}" ]]; then return 0; fi
    done
    return 1
}

create_table() {
    local table column i key content=""
    local selected_table="" pk_index=0 has_pk=0
    local -a col_names=() col_types=() columns=()

    echo
    echo "=== Create Table ==="
    check_database || return

    echo "Rules: letters, numbers and '_' only, must start with a letter,"
    echo "       max $MAX_NAME_LEN characters, no spaces, no duplicates, no MySQL reserved keywords."
    echo

    while true; do
        IFS= read -r -p "Enter table name: " table || { echo; exit 0; }
        validate_name "$table" "Table" || continue
        table_name_is_free "$table" || continue
        break
    done
    selected_table="$table"

    while true; do
        echo
        echo "--- Column $(( ${#col_names[@]} + 1 )) ---"

        while true; do
            IFS= read -r -p "Enter column name: " column || { echo; exit 0; }
            validate_name "$column" "Column" || continue
            if column_name_is_used "$column"; then
                echo "Error: Column '$column' is duplicated (names are not case-sensitive)."
                continue
            fi
            break
        done

        echo "  1) integer   2) string"
        until read_menu_choice 2 "Choose datatype [1-2]: "; do :; done

        col_names+=("$column")
        if [[ "$choice" == "1" ]]; then col_types+=("integer"); else col_types+=("string"); fi

        if (( ${#col_names[@]} >= MAX_COLUMNS )); then
            echo "Note: Maximum of $MAX_COLUMNS columns reached."
            break
        fi

        cm_ask_yes_no "Add another column?" || break
    done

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

    check_database || return
    table_name_is_free "$table" || return

    if ! save_table "$table" "$content"; then
        echo "Error: Failed to create table '$table'."
        return
    fi

    if (( has_pk == 1 )); then
        echo "Done: Table '$table' created with primary key '${col_names[pk_index - 1]}'."
    else
        echo "Done: Table '$table' created without a primary key."
    fi
}

selected_table=""
col_names=()
col_types=()
pk_index=0
has_pk=0

list_table_names() {
    find "$DB_ROOT/$current_db" -mindepth 1 -maxdepth 1 -type f \
         \( -name '*.meta' -o -name '*.data' \) ! -name '.*' -printf '%f\n' |
        sed 's/\.[^.]*$//' | sort -u
}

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

load_table_meta() {
    local meta="$1" line name type key colons lineno=0 pk_count=0

    col_names=(); col_types=(); pk_index=0; has_pk=0

    if [[ ! -f "$meta" ]]; then
        echo "Error: The structure file of table '$selected_table' (.meta) is missing."; return 1
    fi
    if [[ ! -r "$meta" ]]; then
        echo "Error: The structure file of table '$selected_table' (.meta) cannot be read."; return 1
    fi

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

    has_pk=$pk_count
    return 0
}

check_records() {
    local -n lines="$1"
    local n i j key first msg seen=$'\n'
    local -a REC=()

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
                continue
            fi
            if ! validate_value "${REC[i]}" "${col_types[i]}" "${col_names[i]}" > /dev/null; then
                msg=$(validate_value "${REC[i]}" "${col_types[i]}" "${col_names[i]}")
                echo "Error: Line $((n + 1)) of '$selected_table' is invalid: ${msg#Error: }"
                return 1
            fi
        done

        if (( pk_index > 0 )); then
            key="${REC[pk_index - 1]}"
            if [[ "$seen" == *$'\n'"$key"$'\n'* ]]; then
                first=0
                for (( j = 0; j < n; j++ )); do
                    cm_split_record "${lines[j]}"
                    if [[ "${REC[pk_index - 1]}" == "$key" ]]; then first=$((j + 1)); break; fi
                done
                echo "Error: Line $((n + 1)) of '$selected_table' repeats the primary key '$key' (already on line $first)."
                return 1
            fi
            seen+="$key"$'\n'
        fi
    done
    return 0
}

load_valid_records() {
    local line
    local -a REC=()

    rows=()
    pk_values=()

    if [[ ! -f "$data_file" || ! -r "$data_file" ]]; then
        echo "Error: The data file of '$selected_table' is missing or unreadable."
        return 1
    fi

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

database_menu() {
    if [[ -z "$current_db" || ! -d "$DB_ROOT/$current_db" ]]; then
        echo "Error: Not connected to a valid database."; return
    fi

    while true; do
        show_database_menu
        read_menu_choice 9 || continue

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
