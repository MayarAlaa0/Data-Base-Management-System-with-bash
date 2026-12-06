#!/bin/bash
pk_exists() {
    local file="$1"
    local col="$2"
    local target="$3"
    local record
    local -a fields

    [[ -r "$file" ]] || return 2

    while IFS= read -r record || [[ -n "$record" ]]; do
        IFS=: read -r -a fields <<< "$record"

        if [[ "${fields[col-1]}" == "$target" ]]; then
            return 0
        fi
    done < "$file" || return 2

    return 1
}

report_pk_check() {
    case "$1" in
        0) echo "Error: Primary key value '$2' already exists in table '$selected_table'. Enter a different value."; return 1 ;;
        1) return 0 ;;
        *) echo "Error: Could not read the data file of '$selected_table' to check the primary key."; return 1 ;;
    esac
}

ins_file_is_complete() {
    [[ ! -s "$1" || -z "$(tail -c 1 "$1")" ]]
}

insert_into_table() {
    local meta data_file i count value line rc
    local -a values=() rows=() pk_values=() new_lines=()

    echo
    echo "=== Insert Into Table ==="
    check_database || return
    select_table || return

    meta="$DB_ROOT/$current_db/$selected_table.meta"
    data_file="$DB_ROOT/$current_db/$selected_table.data"

    # the table must be complete and healthy before anything is asked
    load_table_meta "$meta" || return
    load_valid_records || return
    if ! ins_file_is_complete "$data_file"; then
        echo "Error: The data file of '$selected_table' is damaged (the last record has no line ending)."; return
    fi

    count="${#col_names[@]}"
    echo
    echo "Table '$selected_table' has $count column(s). Enter a value for each one."
    echo "Rules: integer = whole number (e.g. 15, -3); string = text, no ':' (spaces are allowed, also at the start or end)."
    echo "       A string of only spaces is allowed: it is a value, not NULL."
    echo "       Empty value = NULL (allowed in every column except the primary key)."


    while true; do
        values=()

        echo
        for (( i = 0; i < count; i++ )); do
            while true; do
                if (( i + 1 == pk_index )); then
                    IFS= read -r -p "Enter ${col_names[i]} (${col_types[i]}, primary key): " value || { echo; exit 0; }
                else
                    IFS= read -r -p "Enter ${col_names[i]} (${col_types[i]}): " value || { echo; exit 0; }
                fi

                if [[ -z "$value" ]]; then
                    if (( i + 1 == pk_index )); then
                        echo "Error: The primary key cannot be empty or NULL."; continue
                    fi
                    if cm_ask_yes_no "The value is empty. Set this column to NULL?"; then
                        break                                         # the value stays empty = NULL
                    fi
                    continue
                fi

                if [[ "${value^^}" == "NULL" ]]; then
                    if [[ "${col_types[i]}" == "integer" ]]; then
                        echo "Error: '$value' is not an integer. To store a real NULL, leave the value empty and answer yes to the NULL question."
                        continue
                    fi
                    echo "Note: '$value' will be stored as the TEXT '$value', not as NULL. For a real NULL, leave the value empty."
                fi

                validate_value "$value" "${col_types[i]}" "${col_names[i]}" || continue

                if [[ -z "${value// /}" ]]; then
                    echo "Note: ${#value} space(s) will be stored as a value, not as NULL. For a real NULL, leave the value empty."
                fi

                if (( i + 1 == pk_index )); then
                    pk_exists "$data_file" "$pk_index" "$value"; rc=$?
                    report_pk_check "$rc" "$value" || continue
                fi
                break
            done
            values+=("$value")
        done

        if (( ${#values[@]} != count )); then
            echo "Error: Expected $count values but got ${#values[@]}. Nothing was inserted."; return
        fi

        check_database || return
        load_valid_records || { echo "Nothing was inserted."; return; }
        if ! ins_file_is_complete "$data_file"; then
            echo "Error: The data file of '$selected_table' is damaged (the last record has no line ending). Nothing was inserted."; return
        fi
        line=$(IFS=:; printf '%s' "${values[*]}")
        new_lines=("${rows[@]}" "$line")
        check_records new_lines || { echo "Nothing was inserted."; return; }

        if ! cm_append_line "$data_file" "$line"; then
            echo "Error: Failed to write to '$selected_table'. Nothing was inserted."; return
        fi
        echo "Done: Record inserted into table '$selected_table'."

        cm_ask_yes_no "Add another record?" || return
    done
}
