#!/bin/bash
# ==========================================================
#  Update Table  -  Database Menu option 7   (loaded by main.sh with "source")
#  Uses: check_database, check_database_writable, load_table_meta, load_valid_records,
#        check_records, READONLY_MODE, selected_table, col_names, col_types,
#        pk_index (tables.sh) | load_tables (list_drop.sh)
#        read_menu_choice, pick_from_list, print_names, validate_value (validation.sh)
#        wh_ask_conditions, wh_text, wh_row_matches (where.sh)
#        cm_split_record, cm_ask_yes_no, cm_choose_columns (common.sh)
#
#  The records to update are chosen ONLY with a WHERE condition.
#  The table is not shown and no row number is asked.
#  Steps:  columns -> new values -> WHERE -> number of matches -> confirm -> save
#
#  Storage: <table>.data = one record per line, values separated by ':'
#  NULL = an EMPTY value, for example  105:Mona::6000
#  ${x:-NULL} means "x, or the word NULL when x is empty".
#  Keys: 0 = Back,  :q while typing a value = cancel.
#
#  Safety: the table is checked before it is used (a corrupted table is never
#  updated), the new data is checked before it is saved, and the new .data file
#  is made read-only (444) before it replaces the old one. The old file is not
#  touched until that move, so a failure leaves it as it was.
#
#  Shared variables (declared "local" in update_rows, so nothing leaks out):
#  rows, pk_values, new_rows, match_rows, columns, REC, NEWREC,
#  NEW_VALUE, changed_rows
#
#  Order of the calls:
#    update_rows -> ur_update_records
#                   -> cm_choose_columns -> ur_ask_new_values
#                   -> ur_pick_records (WHERE) -> ur_apply_changes -> ur_save_record
# ==========================================================


# $1 = a new primary key value. Returns 0 if a record that is NOT being
# updated already has it. The rows in match_rows are skipped, so a row may
# keep its current value. (called after the WHERE, when match_rows is filled)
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


# $1 = column position (0 = first). The answer goes into NEW_VALUE ("" = NULL).
# Returns 2 if the user typed :q (cancel).
ur_ask_value() {
    local i="$1"
    local value
    local label="${col_names[i]} (${col_types[i]})"

    if (( i + 1 == pk_index )); then label+=" (primary key)"; fi

    while true; do
        IFS= read -r -p "New value for $label [:q = cancel]: " value || { echo; exit 0; }

        if [[ "$value" == ":q" ]]; then return 2; fi

        # empty = NULL (never allowed in the primary key)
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

        # the word NULL typed as a value
        if [[ "${value^^}" == "NULL" ]]; then
            if [[ "${col_types[i]}" == "integer" ]]; then
                echo "Error: NULL is not an integer. Leave the value empty to set NULL."
                continue
            fi
            echo "Note: '$value' will be stored as text. Leave it empty for a real NULL."
        fi

        # same rules as Insert
        validate_value "$value" "${col_types[i]}" "${col_names[i]}" || continue

        # (the primary key duplicate check is done in ur_pick_records,
        #  after the WHERE, when the records to update are known)

        NEW_VALUE="$value"
        return 0
    done
}


# Asks the new value of every chosen column ("columns").
# The answers go into NEWREC (NEWREC[i] = new value of column i, "" = NULL).
# Returns 2 if the user typed :q (cancel).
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


# Returns 0 if the primary key column is one of the chosen "columns".
ur_pk_chosen() {
    local i
    for i in "${columns[@]}"; do
        if (( i + 1 == pk_index )); then return 0; fi
    done
    return 1
}


# Asks the WHERE condition and fills match_rows (positions of the matching records).
# Shows how many records match. The table itself is not shown.
# Returns 0 = ok, 1 = back (0 at the first column question), 2 = ask the WHERE again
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

    # the primary key cannot get the SAME value in several records
    if (( ${#match_rows[@]} > 1 )) && ur_pk_chosen; then
        echo "Error: The primary key '${col_names[pk_index - 1]}' must stay unique, so it cannot be updated in ${#match_rows[@]} records at once. Change the WHERE condition."
        return 2
    fi

    # the new primary key must not belong to a record that is NOT being updated
    # (the matched record may keep its own current value)
    if ur_pk_chosen && ur_pk_taken "${NEWREC[pk_index - 1]}"; then
        echo "Error: Primary key '${NEWREC[pk_index - 1]}' already exists in another record. Change the WHERE condition."
        return 2
    fi
    return 0
}


# Builds new_rows from match_rows and NEWREC, shows the changes and asks to confirm.
# The file is NOT touched here.
# Returns 0 = confirmed, 1 = nothing changed / user said no
ur_apply_changes() {
    local i r new_line

    # the new line of every matched record (the others stay as they are)
    changed_rows=0
    new_rows=("${rows[@]}")
    for r in "${match_rows[@]}"; do
        cm_split_record "${rows[r]}"
        for i in "${columns[@]}"; do
            REC[i]="${NEWREC[i]}"
        done

        # join the values with ':'
        new_line=""
        for (( i = 0; i < ${#col_names[@]}; i++ )); do
            new_line+=":${REC[i]}"
        done
        new_line="${new_line:1}"          # remove the first ':'

        if [[ "$new_line" != "${rows[r]}" ]]; then
            new_rows[r]="$new_line"
            changed_rows=$((changed_rows + 1))
        fi
    done

    if (( changed_rows == 0 )); then
        echo "No value was changed. Nothing to save."
        return 1
    fi

    # show the changes
    echo
    echo "Changes (${#match_rows[@]} record(s) match, $changed_rows will change):"
    for i in "${columns[@]}"; do
        echo "  ${col_names[i]} -> ${NEWREC[i]:-NULL}"
    done

    # confirm
    if ! cm_ask_yes_no "Save these changes to ${#match_rows[@]} matching record(s)?"; then
        echo "Cancelled. Nothing was changed."
        return 1
    fi
    return 0
}


# Writes new_rows to a temporary file, then mv replaces the .data file in one step.
# The new data is checked first, and the temporary file is made read-only (444) before
# the move, so the .data file is never writable. The old file is not opened for writing.
# If anything fails, the temporary file is removed and the original is untouched.
ur_save_record() {
    local temp_file="$DB_ROOT/$current_db/.$selected_table.data.upd.tmp"
    local ok=1

    check_database_writable || return 1

    # the new data must be valid (types, primary key empty / repeated) before it is written
    if ! check_records new_rows; then
        echo "Error: The new data is not valid. The original data was not changed."
        return 1
    fi

    rm -f -- "$temp_file" 2>/dev/null                  # a leftover of an earlier failure

    if ! printf '%s\n' "${new_rows[@]}" > "$temp_file" 2>/dev/null; then
        ok=0
    elif ! chmod "$READONLY_MODE" -- "$temp_file" 2>/dev/null; then
        ok=0
    elif ! mv -- "$temp_file" "$data_file" 2>/dev/null; then
        ok=0
    fi

    if (( ok == 0 )); then
        rm -f -- "$temp_file" 2>/dev/null
        echo "Error: Failed to save the data file of '$selected_table'. The original data was not changed."
        return 1
    fi
    return 0
}


# The update process:
# columns -> new values -> WHERE -> number of matches -> changes -> confirm -> save
# Returns 0 if the file was saved, 1 if the user went back (or the save failed).
ur_update_records() {
    local result

    while true; do
        # 1) which columns to change (0 = back to the table list)
        echo
        echo "--- UPDATE: choose the columns to change (0 = back to the table list) ---"
        cm_choose_columns || return 1

        # 2) the new values (:q = cancel, choose the columns again)
        ur_ask_new_values
        if (( $? == 2 )); then
            echo "Cancelled. Nothing was changed."
            continue
        fi

        # 3) WHERE (asked again until some records match; 0 = back to the columns)
        while true; do
            ur_pick_records
            result=$?
            if (( result == 0 )); then break; fi
            if (( result == 1 )); then continue 2; fi
        done

        # 4) changes -> confirm -> save
        ur_apply_changes || continue

        ur_save_record || return 1
        echo "Done: $changed_rows row(s) updated in table '$selected_table'."
        return 0
    done
}


# ---------- Update Table (Database Menu option 7) ----------
update_rows() {
    local meta_file data_file changed_rows NEW_VALUE
    local rows=() pk_values=() new_rows=() match_rows=() columns=()
    local REC=() NEWREC=()

    echo
    echo "=== Update Table ==="
    check_database_writable || return
    load_tables                        # list_drop.sh: valid tables (A-Z) in ORDERED_NAMES

    if (( ${#ORDERED_NAMES[@]} == 0 )); then
        echo "No tables found in '$current_db'. Create one first (option 1)."
        return
    fi

    # STEP 1: choose the table (0 = back to the Database Menu)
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

        # STEP 2: columns, new values, WHERE, confirm, save
        # (the file is read and checked again every time, so a corrupted table is never updated)
        while true; do
            check_database_writable || break
            load_valid_records || break
            if (( ${#rows[@]} == 0 )); then
                echo "Table '$selected_table' has no records. Insert some records first."
                break
            fi

            if ur_update_records; then
                cm_ask_yes_no "Do you want to run another update?" || return
            else
                break                                   # back to the table list
            fi
        done
    done
}

