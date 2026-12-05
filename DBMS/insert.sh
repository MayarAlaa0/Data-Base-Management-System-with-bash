#!/bin/bash
# ==========================================================
#  Insert Into Table  -  Database Menu option 4
#  This file is loaded by main.sh with "source". It uses:
#    DB_ROOT, current_db, validate_value, ensure_permission          (validation.sh)
#    check_database, select_table, load_table_meta, selected_table,
#    col_names, col_types, pk_index                                  (tables.sh)
<<<<<<< HEAD
#    cm_ask_yes_no, cm_split_record                                  (common.sh)
=======
#    cm_ask_yes_no, cm_append_line                                   (common.sh)
>>>>>>> e06becb (modified primary key to be optional and gui enhancing)
#
#  Records are added at the end of <table>.data, values separated by ':'.
#  An empty value = NULL (asked first, never allowed in the primary key).
#  Any error prints a message and goes back to the Database Menu.
<<<<<<< HEAD
=======
#
#  The .data file is read-only (444). The table is checked first, and just
#  before writing it is checked again together with the new record. cm_append_line
#  (common.sh) makes the file writable (u+w) only for the append and sets it back
#  to 444 right after, also when the write fails.
>>>>>>> e06becb (modified primary key to be optional and gui enhancing)
# ==========================================================


# $1 = path of the .data file, $2 = the primary key value.
# Returns 0 if a record already has this value in the primary key column.
# The values are compared as text, so "1" and "1.0" are different.
pk_exists() {
    local line
    while IFS= read -r line || [[ -n "$line" ]]; do
        cm_split_record "$line"
        if [[ "${REC[pk_index - 1]}" == "$2" ]]; then return 0; fi
    done < "$1"
    return 1
}

insert_into_table() {
<<<<<<< HEAD
    local meta data i count value label line old_size
    local -a values=() REC=()
=======
    local meta data_file i count value line rc
    local -a values=() rows=() pk_values=() new_lines=()
>>>>>>> e06becb (modified primary key to be optional and gui enhancing)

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
    echo "       Empty value = NULL (allowed in every column except the primary key)."

    # one record per round: repeat until the user answers "n"
    while true; do
        values=()

        # ask for every column, again and again until the value is valid
        # (nothing is written to the file in this loop)
        echo
        for (( i = 0; i < count; i++ )); do
            label="${col_names[i]} (${col_types[i]})"
            if (( i + 1 == pk_index )); then label="${col_names[i]} (${col_types[i]}, primary key)"; fi

            while true; do
                IFS= read -r -p "Enter $label: " value || { echo; exit 0; }

                # empty value: NULL is allowed in every column except the primary key
                if [[ -z "$value" ]]; then
                    if (( i + 1 == pk_index )); then
                        echo "Error: The primary key cannot be empty or NULL."; continue
                    fi
                    if cm_ask_yes_no "The value is empty. Set this column to NULL?"; then
                        break                                         # the value stays empty = NULL
                    fi
                    continue
                fi

                # the word NULL typed as a value: say clearly what the user can do
                if [[ "${value^^}" == "NULL" ]]; then
                    if [[ "${col_types[i]}" == "integer" ]]; then
                        echo "Error: '$value' is not an integer. To store a real NULL, leave the value empty and answer yes to the NULL question."
                        continue
                    fi
                    echo "Note: '$value' will be stored as the TEXT '$value', not as NULL. For a real NULL, leave the value empty."
                fi

                validate_value "$value" "${col_types[i]}" "${col_names[i]}" || continue

                if (( i + 1 == pk_index )) && pk_exists "$data" "$value"; then
                    echo "Error: Primary key value '$value' already exists in table '$selected_table'. Enter a different value."
                    continue
                fi
                break
            done
            values+=("$value")
        done

        # check again: things may have changed while the user was typing
        check_database || return
        if [[ ! -f "$data" ]]; then
            echo "Error: The data file of table '$selected_table' (.data) is missing. Nothing was inserted."; return
        fi
        ensure_permission "$data" rw || return
        if pk_exists "$data" "${values[pk_index - 1]}"; then
            echo "Error: Primary key value '${values[pk_index - 1]}' already exists in table '$selected_table'. Nothing was inserted."
            return
        fi

        # join the values with ':'
        line=""
        for (( i = 0; i < count; i++ )); do
            line+=":${values[i]}"
        done
        line="${line:1}"                  # remove the first ':'

<<<<<<< HEAD
        # write the whole record in one step
        old_size=$(stat -c %s -- "$data")
        if printf '%s\n' "$line" >> "$data" 2>/dev/null; then
            echo "Done: Record inserted into table '$selected_table'."
        else
            # the write failed: cut the file back to what it was
            truncate -s "$old_size" -- "$data" 2>/dev/null
=======
        # write the whole record in one step (common.sh: writable only for this append)
        if ! cm_append_line "$data_file" "$line"; then
>>>>>>> e06becb (modified primary key to be optional and gui enhancing)
            echo "Error: Failed to write to '$selected_table'. Nothing was inserted."; return
        fi

        cm_ask_yes_no "Add another record?" || return
    done
}
