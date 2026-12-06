#!/bin/bash

dr_split_rows() {
    local mode="$1" r

    kept_rows=()
    deleted_count=0
    shopt -u nocasematch

    for r in "${!rows[@]}"; do
        cm_split_record "${rows[r]}"
        if [[ "$mode" == "all" ]] || wh_row_matches; then
            (( ++deleted_count ))
        else
            kept_rows+=("${rows[r]}")
        fi
    done
}

dr_save_rows() {
    cm_save_rows kept_rows del
}

delete_rows() {
    local meta_file data_file deleted_count mode before
    local rows=() pk_values=() kept_rows=() REC=() columns=()

    echo
    echo "=== Delete From Table ==="
    check_database || return
    select_table || return

    meta_file="$DB_ROOT/$current_db/$selected_table.meta"
    data_file="$DB_ROOT/$current_db/$selected_table.data"

    load_table_meta "$meta_file" || return
    load_valid_records || return
    if (( ${#rows[@]} == 0 )); then
        echo "Table '$selected_table' has no records. Nothing to delete."
        return
    fi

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

    check_database || return
    load_valid_records || return
    dr_split_rows "$mode"
    if (( ${#rows[@]} != before )); then
        echo "Error: The table '$selected_table' changed while you were answering. Nothing was deleted."
        return
    fi

    dr_save_rows || return
    echo "Done: $deleted_count record(s) deleted from table '$selected_table'."
}
