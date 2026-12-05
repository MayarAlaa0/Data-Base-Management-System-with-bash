#!/bin/bash
# ==========================================================
#  Delete From Table  -  Database Menu option 6   (loaded by main.sh with "source")
#  Uses: check_database_writable, select_table, load_table_meta, load_valid_records,
#        check_records, READONLY_MODE, selected_table,
#        col_names, col_types, pk_index                (tables.sh)
#        read_menu_choice, choice                      (validation.sh)
#        cm_split_record, cm_ask_yes_no                (common.sh)
#        wh_ask_conditions, wh_text, wh_row_matches, wh_count (where.sh)
#
#  Like MySQL:  DELETE FROM table [WHERE conditions]
#    - no WHERE : every record is removed, the table and its .meta stay
#    - WHERE    : only the matching records are removed
#  The table is checked before it is used (a corrupted table is never changed).
#  The .data file is not touched until the user confirms. The kept records are
#  checked, written to a temporary file in their original order and made read-only
#  (444), then mv replaces the .data file in one step. The .meta file is never touched.
#
#  Shared variables (declared "local" in delete_rows, so nothing leaks out):
#  rows, pk_values, kept_rows, deleted_count, REC, columns, meta_file, data_file
# ==========================================================


# Sorts the records of "rows" into kept_rows (stay) and deleted_count (go).
# $1 = "all" -> every record goes, "where" -> the ones that match the wh_* conditions.
dr_split_rows() {
    local mode="$1" r

    kept_rows=()
    deleted_count=0
    shopt -u nocasematch                     # LIKE and = are case-sensitive

    for (( r = 0; r < ${#rows[@]}; r++ )); do
        cm_split_record "${rows[r]}"
        if [[ "$mode" == "all" ]] || wh_row_matches; then
            deleted_count=$((deleted_count + 1))
        else
            kept_rows+=("${rows[r]}")
        fi
    done
}


# Writes kept_rows to a temporary file, then mv replaces the .data file in one step.
# The kept records are checked first and the temporary file is made read-only (444)
# before the move, so the .data file is never writable.
# If anything fails, the temporary file is removed and the original is untouched.
dr_save_rows() {
    local temp_file="$DB_ROOT/$current_db/.$selected_table.data.del.tmp"
    local ok=1

    check_database_writable || return 1

    # the records that stay must be valid before anything is written
    if ! check_records kept_rows; then
        echo "Error: The remaining records are not valid. The original data was not changed."
        return 1
    fi

    rm -f -- "$temp_file" 2>/dev/null                  # a leftover of an earlier failure

    if (( ${#kept_rows[@]} > 0 )); then
        printf '%s\n' "${kept_rows[@]}" > "$temp_file" 2>/dev/null || ok=0
    else
        : > "$temp_file" 2>/dev/null || ok=0           # no record is left: an empty file
    fi

    if (( ok == 1 )) && ! chmod "$READONLY_MODE" -- "$temp_file" 2>/dev/null; then
        ok=0
    fi
    if (( ok == 1 )) && ! mv -- "$temp_file" "$data_file" 2>/dev/null; then
        ok=0
    fi

    if (( ok == 0 )); then
        rm -f -- "$temp_file" 2>/dev/null
        echo "Error: Failed to save the data file of '$selected_table'. The original data was not changed."
        return 1
    fi
    return 0
}


# ---------- Delete From Table (Database Menu option 6) ----------
delete_rows() {
    local meta_file data_file deleted_count mode before
    local rows=() pk_values=() kept_rows=() REC=() columns=()

    echo
    echo "=== Delete From Table ==="
    check_database_writable || return
    select_table || return

    meta_file="$DB_ROOT/$current_db/$selected_table.meta"
    data_file="$DB_ROOT/$current_db/$selected_table.data"

    # the table must be complete and healthy before anything is asked
    load_table_meta "$meta_file" || return
    load_valid_records || return
    if (( ${#rows[@]} == 0 )); then
        echo "Table '$selected_table' has no records. Nothing to delete."
        return
    fi

    # all records, or the ones that match a WHERE
    echo
    echo "1. Delete all records"
    echo "2. Delete records that match a condition (WHERE)"
    echo "0. Back"
    until read_menu_choice 2 "Enter your choice [0-2]: " 0; do :; done

    case "$choice" in
        0) return ;;
        1) mode="all"; wh_count=0 ;;
        2) mode="where"
           wh_ask_conditions || { echo "Cancelled. Nothing was deleted."; return; } ;;
    esac

    dr_split_rows "$mode"
    echo
    if (( deleted_count == 0 )); then
        echo "No records match: $(wh_text)"
        return
    fi
    before="${#rows[@]}"
    if [[ "$mode" == "where" ]]; then
        echo "$deleted_count of $before record(s) match: $(wh_text)"
    else
        echo "All $before record(s) will be deleted. The table '$selected_table' and its structure stay."
    fi

    cm_ask_yes_no "Delete $deleted_count record(s) from '$selected_table' permanently?" ||
        { echo "Cancelled. Nothing was deleted."; return; }

    # check again: the file may have changed while the user was answering
    check_database_writable || return
    load_valid_records || return
    dr_split_rows "$mode"
    if (( ${#rows[@]} != before )); then
        echo "Error: The table '$selected_table' changed while you were answering. Nothing was deleted."
        return
    fi

    dr_save_rows || return
    echo "Done: $deleted_count record(s) deleted from table '$selected_table'."
}
