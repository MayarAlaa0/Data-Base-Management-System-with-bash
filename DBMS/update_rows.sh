#!/bin/bash

ur_pk_taken() {
    local p m skip
    for (( p = 0; p < ${#pk_values[@]}; p++ )); do
        skip=0
        for m in "${match_rows[@]}"; do
            if (( m == p )); then skip=1; break; fi
        done
        if (( skip == 1 )); then continue; fi

        if [[ "${pk_values[p]}" == "$1" ]]; then
            return 0
        fi
    done
    return 1
}

ur_ask_value() {
    local i="$1"
    local value
    local label="${col_names[i]} (${col_types[i]})"

    if (( i + 1 == pk_index )); then label+=" (primary key)"; fi

    while true; do
        IFS= read -r -p "New value for $label [:q = cancel]: " value || { echo; exit 0; }

        if [[ "$value" == ":q" ]]; then return 2; fi

        if [[ -z "$value" ]]; then
            if (( i + 1 == pk_index )); then
                echo "Error: The primary key cannot be empty or NULL."
                continue
            fi
            if cm_ask_yes_no "Set this column to NULL?"; then
                NEW_VALUE=""
                return 0
            fi
            continue
        fi

        if [[ "${value^^}" == "NULL" ]]; then
            if [[ "${col_types[i]}" == "integer" ]]; then
                echo "Error: NULL is not an integer. Leave the value empty to set NULL."
                continue
            fi
            echo "Note: '$value' will be stored as text. Leave it empty for a real NULL."
        fi

        validate_value "$value" "${col_types[i]}" "${col_names[i]}" || continue

        NEW_VALUE="$value"
        return 0
    done
}

ur_ask_new_values() {
    local i

    NEWREC=()
    echo
    echo "--- New values (:q = back to the column choice) ---"
    for i in "${columns[@]}"; do
        ur_ask_value "$i" || return 2
        NEWREC[i]="$NEW_VALUE"
    done
    return 0
}

ur_pk_chosen() {
    local i
    for i in "${columns[@]}"; do
        if (( i + 1 == pk_index )); then return 0; fi
    done
    return 1
}

ur_pick_records() {
    local i

    echo
    echo "--- WHERE: which records to update (0 = back to the column choice) ---"
    wh_ask_conditions || return 1

    match_rows=()
    for (( i = 0; i < ${#rows[@]}; i++ )); do
        cm_split_record "${rows[i]}"
        if wh_row_matches; then match_rows+=("$i"); fi
    done

    echo
    if (( ${#match_rows[@]} == 0 )); then
        echo "No records match the WHERE condition: $(wh_text)"
        return 2
    fi
    echo "${#match_rows[@]} record(s) match: $(wh_text)"

    if (( ${#match_rows[@]} > 1 )) && ur_pk_chosen; then
        echo "Error: The primary key '${col_names[pk_index - 1]}' must stay unique, so it cannot be updated in ${#match_rows[@]} records at once. Change the WHERE condition."
        return 2
    fi

    if ur_pk_chosen && ur_pk_taken "${NEWREC[pk_index - 1]}"; then
        echo "Error: Primary key '${NEWREC[pk_index - 1]}' already exists in another record. Change the WHERE condition."
        return 2
    fi
    return 0
}

ur_apply_changes() {
    local i r new_line

    changed_rows=0
    new_rows=("${rows[@]}")
    for r in "${match_rows[@]}"; do
        cm_split_record "${rows[r]}"
        for i in "${columns[@]}"; do
            REC[i]="${NEWREC[i]}"
        done

        new_line=""
        for (( i = 0; i < ${#col_names[@]}; i++ )); do
            new_line+=":${REC[i]}"
        done
        new_line="${new_line:1}"

        if [[ "$new_line" != "${rows[r]}" ]]; then
            new_rows[r]="$new_line"
            changed_rows=$((changed_rows + 1))
        fi
    done

    if (( changed_rows == 0 )); then
        echo "No value was changed. Nothing to save."
        return 1
    fi

    echo
    echo "Changes (${#match_rows[@]} record(s) match, $changed_rows will change):"
    for i in "${columns[@]}"; do
        echo "  ${col_names[i]} -> ${NEWREC[i]:-NULL}"
    done

    if ! cm_ask_yes_no "Save these changes to ${#match_rows[@]} matching record(s)?"; then
        echo "Cancelled. Nothing was changed."
        return 1
    fi
    return 0
}

ur_save_record() {
    cm_save_rows new_rows upd
}

ur_update_records() {
    local result

    while true; do
        echo
        echo "--- UPDATE: choose the columns to change (0 = back to the table list) ---"
        cm_choose_columns || return 1

        ur_ask_new_values
        if (( $? == 2 )); then
            echo "Cancelled. Nothing was changed."
            continue
        fi

        while true; do
            ur_pick_records
            result=$?
            if (( result == 0 )); then break; fi
            if (( result == 1 )); then continue 2; fi
        done

        ur_apply_changes || continue

        ur_save_record || return 1
        echo "Done: $changed_rows row(s) updated in table '$selected_table'."
        return 0
    done
}

update_rows() {
    local meta_file data_file changed_rows NEW_VALUE
    local rows=() pk_values=() new_rows=() match_rows=() columns=()
    local REC=() NEWREC=()

    echo
    echo "=== Update Table ==="
    check_database || return
    load_tables

    if (( ${#ORDERED_NAMES[@]} == 0 )); then
        echo "No tables found in '$current_db'. Create one first (option 1)."
        return
    fi

    while true; do
        echo
        print_names
        echo
        pick_from_list "Table" "Enter table number or name (0 to go back): " back
        if (( $? == 2 )); then return; fi

        selected_table="$picked"
        meta_file="$DB_ROOT/$current_db/$selected_table.meta"
        data_file="$DB_ROOT/$current_db/$selected_table.data"
        load_table_meta "$meta_file" || continue

        while true; do
            check_database || break
            load_valid_records || break
            if (( ${#rows[@]} == 0 )); then
                echo "Table '$selected_table' has no records. Insert some records first."
                break
            fi

            if ur_update_records; then
                cm_ask_yes_no "Do you want to run another update?" || return
            else
                break
            fi
        done
    done
}
