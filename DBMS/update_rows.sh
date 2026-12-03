#!/bin/bash
# ==========================================================
#  Update Table  -  Database Menu option 7   (loaded by main.sh with "source")
#  Uses: check_database, load_table_meta, selected_table, col_names, col_types,
#        pk_index (tables.sh) | load_tables (list_drop.sh)
#        read_menu_choice, pick_from_list, print_names, validate_value (validation.sh)
#        wh_ask_conditions, wh_text, wh_row_matches (where.sh)
#        cm_split_record, cm_ask_yes_no, cm_load_records, cm_choose_columns (common.sh)
#
#  Two ways to choose the records, ONE common update process:
#    "row"   one record, chosen by its row number
#    "where" every record that matches a WHERE condition
#  Both fill match_rows (positions of the records), then ur_update_records
#  does the rest: columns -> new values -> changes -> confirm -> save.
#
#  Storage: <table>.data = one record per line, values separated by ':'
#  NULL = an EMPTY value, for example  105:Mona::6000
#  ${x:-NULL} means "x, or the word NULL when x is empty".
#  Keys: 0 = Back,  :q while typing a value = cancel.
#
#  Shared variables (declared "local" in update_rows, so nothing leaks out):
#  rows, pk_values, new_rows, match_rows, columns, REC, CUR, NEWREC,
#  NEW_VALUE, changed_rows, mode
#
#  Order of the calls:
#    update_rows -> ur_pick_records -> ur_update_records
#                   -> ur_pick_columns -> ur_apply_changes -> ur_save_record
# ==========================================================


# $1 = title, the rest = positions of the records to show (none = all records).
# "No" is the row number the user types to choose a record.
ur_show_table() {
    local title="$1"
    local position i

    shift
    local list=("$@")
    if (( ${#list[@]} == 0 )); then
        list=("${!rows[@]}")              # all positions: 0 1 2 ...
    fi

    echo
    echo "$title"
    echo "--------------------"

    printf "No\t"
    for (( i = 0; i < ${#col_names[@]}; i++ )); do
        printf "%s\t" "${col_names[i]}"
    done
    echo

    for position in "${list[@]}"; do
        cm_split_record "${rows[position]}"
        printf "%s\t" "$((position + 1))"
        for (( i = 0; i < ${#col_names[@]}; i++ )); do
            printf "%s\t" "${REC[i]:-NULL}"
        done
        echo
    done
}


# $1 = column position (0 = first). The answer goes into NEW_VALUE ("" = NULL).
# Returns 2 if the user typed :q (cancel).
ur_ask_value() {
    local i="$1"
    local value p
    local label="${col_names[i]} (${col_types[i]})"
    local old_text="${CUR[i]:-NULL}"

    (( i + 1 == pk_index )) && label+=" (primary key)"
    (( ${#match_rows[@]} > 1 )) && old_text="different in each record"

    while true; do
        IFS= read -r -p "New value for $label, now '$old_text' [:q = cancel]: " value || { echo; exit 0; }

        [[ "$value" == ":q" ]] && return 2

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

        # primary key: no OTHER record may have this value
        # (only one record can reach here, so it is match_rows[0])
        if (( i + 1 == pk_index )); then
            for (( p = 0; p < ${#pk_values[@]}; p++ )); do
                if (( p != match_rows[0] )) && [[ "${pk_values[p]}" == "$value" ]]; then
                    echo "Error: Primary key '$value' already exists."
                    continue 2
                fi
            done
        fi

        NEW_VALUE="$value"
        return 0
    done
}


# Asks the new values, builds new_rows, shows the changes and asks to confirm.
# The file is NOT touched here.
# Returns 0 = confirmed, 1 = nothing changed / user said no, 2 = cancelled with :q
ur_apply_changes() {
    local i r new_line

    # 1) one new value for each chosen column
    NEWREC=("${CUR[@]}")
    for i in "${columns[@]}"; do
        ur_ask_value "$i" || return 2
        NEWREC[i]="$NEW_VALUE"
    done

    # 2) the new line of every matched record (the others stay as they are)
    changed_rows=0
    new_rows=("${rows[@]}")
    for r in "${match_rows[@]}"; do
        cm_split_record "${rows[r]}"
        for i in "${columns[@]}"; do
            REC[i]="${NEWREC[i]}"
        done
        new_line=$(IFS=:; printf '%s' "${REC[*]}")
        if [[ "$new_line" != "${rows[r]}" ]]; then
            new_rows[r]="$new_line"
            changed_rows=$((changed_rows + 1))
        fi
    done

    if (( changed_rows == 0 )); then
        echo "No value was changed. Nothing to save."
        return 1
    fi

    # 3) show the changes
    echo
    if (( ${#match_rows[@]} == 1 )); then
        echo "Changes for row $((match_rows[0] + 1)):"
        for i in "${columns[@]}"; do
            echo "  ${col_names[i]}: ${CUR[i]:-NULL} -> ${NEWREC[i]:-NULL}"
        done
    else
        echo "Changes (${#match_rows[@]} record(s) match, $changed_rows will change):"
        for i in "${columns[@]}"; do
            echo "  ${col_names[i]} -> ${NEWREC[i]:-NULL}"
        done
    fi

    # 4) confirm
    if ! cm_ask_yes_no "Save these changes?"; then
        echo "Cancelled. Nothing was changed."
        return 1
    fi
    return 0
}


# Writes new_rows to a temporary file, then mv replaces the .data file in one step.
# If anything fails, the temporary file is removed and the original is untouched.
ur_save_record() {
    local temp_file="$DB_ROOT/$current_db/.$selected_table.data.upd.tmp"

    check_database || return 1

    if printf '%s\n' "${new_rows[@]}" > "$temp_file" 2>/dev/null &&
       chmod --reference="$data_file" -- "$temp_file" 2>/dev/null &&
       mv -- "$temp_file" "$data_file" 2>/dev/null; then
        return 0
    fi

    rm -f -- "$temp_file" 2>/dev/null
    echo "Error: Failed to save the data file of '$selected_table'. The original data was not changed."
    return 1
}


# Asks which columns to update. The answer goes into "columns".
#   row mode  : menu  1 = entire record, 2 = specific columns, 0 = back
#   where mode: always specific columns
# Returns 1 if the user went back.
ur_pick_columns() {
    local i

    if [[ "$mode" == "where" ]]; then
        cm_choose_columns
        return
    fi

    while true; do
        echo
        echo "Row $((match_rows[0] + 1)):"
        for (( i = 0; i < ${#col_names[@]}; i++ )); do
            echo "  ${col_names[i]} = ${CUR[i]:-NULL}"
        done
        echo
        echo "1. Update Entire Record"
        echo "2. Update Specific Columns"
        echo "0. Back"
        read_menu_choice 2 "Enter your choice [0-2]: " 0 || continue

        case "$choice" in
            0) return 1 ;;
            1) columns=("${!col_names[@]}"); return 0 ;;      # all columns: 0 1 2 ...
            2) cm_choose_columns && return 0 ;;                # 0 there = back to this menu
        esac
    done
}


# The common update process (uses $mode and match_rows).
# columns -> new values -> changes -> confirm -> save
# Returns 0 if the file was saved, 1 otherwise.
ur_update_records() {
    local result

    cm_split_record "${rows[match_rows[0]]}"
    CUR=("${REC[@]}")                  # the first matched record (old values)

    while true; do
        ur_pick_columns || return 1

        # the primary key cannot get the SAME value in several records
        if (( ${#match_rows[@]} > 1 )) && [[ " ${columns[*]} " == *" $((pk_index - 1)) "* ]]; then
            echo "Error: The primary key '${col_names[pk_index - 1]}' must stay unique, so it cannot be updated in ${#match_rows[@]} records at once. Choose other columns."
            continue
        fi

        ur_apply_changes
        result=$?
        if (( result == 2 )); then
            echo "Cancelled. Nothing was changed."
            continue                   # :q -> choose the columns again
        fi
        (( result == 1 )) && return 1

        ur_save_record || return 1
        echo "Done: $changed_rows row(s) updated in table '$selected_table'."
        return 0
    done
}


# Shows the table and asks which records to update.
# Fills match_rows and mode ("row" or "where").
# Returns 1 = back to the table list, 2 = ask again (nothing chosen).
ur_pick_records() {
    local i

    ur_show_table "Table: $selected_table"
    echo
    echo "1. Update one record (choose its row number)"
    echo "2. Update all records that match a condition (WHERE)"
    echo "0. Back"
    until read_menu_choice 2 "Enter your choice [0-2]: " 0; do :; done

    case "$choice" in
        0)  return 1 ;;

        1)  until read_menu_choice "${#rows[@]}" "Choose the row number to update (0 to go back): " 0; do :; done
            [[ "$choice" == "0" ]] && return 2
            match_rows=("$((choice - 1))")
            mode="row" ;;

        2)  wh_ask_conditions || return 2
            match_rows=()
            for (( i = 0; i < ${#rows[@]}; i++ )); do
                cm_split_record "${rows[i]}"
                wh_row_matches && match_rows+=("$i")
            done
            echo
            if (( ${#match_rows[@]} == 0 )); then
                echo "No records match: $(wh_text)"
                return 2
            fi
            echo "${#match_rows[@]} record(s) match: $(wh_text)"
            ur_show_table "Matching records" "${match_rows[@]}"
            mode="where" ;;
    esac
    return 0
}


# ---------- Update Table (Database Menu option 7) ----------
update_rows() {
    local mode meta_file data_file changed_rows NEW_VALUE result
    local rows=() pk_values=() new_rows=() match_rows=() columns=()
    local REC=() CUR=() NEWREC=()

    echo
    echo "=== Update Table ==="
    check_database || return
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
        (( $? == 2 )) && return

        selected_table="$picked"
        meta_file="$DB_ROOT/$current_db/$selected_table.meta"
        data_file="$DB_ROOT/$current_db/$selected_table.data"
        load_table_meta "$meta_file" || continue

        # STEP 2 + 3: choose the records, then update them
        # (the file is read again every time, so the table is always up to date)
        while true; do
            check_database || break
            cm_load_records || break
            if (( ${#rows[@]} == 0 )); then
                echo "Table '$selected_table' has no records. Insert some records first."
                break
            fi

            ur_pick_records
            result=$?
            (( result == 1 )) && break         # back to the table list
            (( result == 2 )) && continue      # ask again

            if ur_update_records; then
                cm_ask_yes_no "Do you want to update another record?" || return
            fi
        done
    done
}
