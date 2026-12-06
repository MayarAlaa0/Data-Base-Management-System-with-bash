#!/bin/bash

meta_is_valid() {
    local selected_table="" pk_index=0 has_pk=0
    local -a col_names=() col_types=()

    [[ -r "$1" ]] || return 1
    if ! grep -q '[^[:space:]]' "$1"; then return 0; fi
    load_table_meta "$1" > /dev/null 2>&1
}

load_tables() {
    local dir="$DB_ROOT/$current_db" name
    ORDERED_NAMES=()

    while IFS= read -r name; do
        validate_name "$name" "Table" > /dev/null || continue

        if [[ ! -f "$dir/$name.meta" || -L "$dir/$name.meta" ]]; then
            echo "Warning: Table '$name' is incomplete (.meta file is missing) - skipped."
        elif [[ ! -f "$dir/$name.data" || -L "$dir/$name.data" ]]; then
            echo "Warning: Table '$name' is incomplete (.data file is missing) - skipped."
        elif ! meta_is_valid "$dir/$name.meta"; then
            echo "Warning: Table '$name' has a corrupted .meta file - skipped."
        else
            ORDERED_NAMES+=("$name")
        fi
    done < <(list_table_names)

    sort_names
}

list_tables() {
    echo
    if [[ -z "$current_db" ]]; then
        echo "Error: No database is currently connected."; return 1
    fi

    echo "=== Tables in $current_db ==="
    if [[ -L "$DB_ROOT/$current_db" || ! -d "$DB_ROOT/$current_db" ]]; then
        echo "Error: Database '$current_db' does not exist or is invalid."; return 1
    fi

    load_tables

    if (( ${#ORDERED_NAMES[@]} == 0 )); then
        echo "No tables found."
    else
        print_names
    fi
    echo
    echo "Total: ${#ORDERED_NAMES[@]}"
}

drop_table() {
    local existing db_dir="$DB_ROOT/$current_db"

    echo
    echo "=== Drop Table ==="
    check_database || return
    load_tables

    if (( ${#ORDERED_NAMES[@]} == 0 )); then
        echo "No tables to drop."; return
    fi

    print_names
    echo

    pick_from_list "Table" "Enter table number or name to drop: "
    existing="$picked"

    cm_ask_yes_no "Drop table '$existing' and ALL its data permanently?" || { echo "Cancelled. Nothing was deleted."; return; }

    check_database || return

    rm -f -- "$db_dir/$existing.meta" "$db_dir/$existing.data" 2>/dev/null
    if [[ -e "$db_dir/$existing.meta" || -e "$db_dir/$existing.data" ]]; then
        echo "Error: Failed to drop table '$existing'."
    else
        echo "Done: Table '$existing' dropped."
    fi
}
