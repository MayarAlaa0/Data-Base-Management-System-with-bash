#!/bin/bash

result_cells=()        
result_widths=()       
result_rows=0          
total_records=0        
bad_count=0            
bad_notes=()           


choose_select_columns() {
    echo
    echo "--- SELECT: choose the columns to show ---"
    while true; do
        if cm_ask_yes_no "Show all columns?"; then
            columns=("${!col_names[@]}")
            return 0
        fi
        cm_choose_columns && return 0        
    done
}


collect_where() {
    wh_count=0

    echo
    echo "--- WHERE: filter the results (optional) ---"
    cm_ask_yes_no "Do you want to filter the results?" || return 0

    echo "Conditions are read from left to right. AND is evaluated before OR (like SQL)."
    if ! wh_ask_conditions; then
        wh_count=0
        echo "No filter applied."
    fi
}

record_is_valid() {
    local i n="${#col_names[@]}"

    if (( ${#REC[@]} != n )); then
        bad_reason="expected $n value(s) but found ${#REC[@]}"; return 1
    fi
    for (( i = 0; i < n; i++ )); do
        if [[ -n "${REC[i]}" && "${col_types[i]}" == "integer" ]] &&
           ! validate_value "${REC[i]}" integer "${col_names[i]}" > /dev/null; then
            bad_reason="'${REC[i]}' is not a valid integer (column '${col_names[i]}')"; return 1
        fi
    done
    return 0
}

run_select_query() {
    local data="$1" line lineno=0 j idx cell bad_reason
    local -a REC=()

    result_cells=(); result_widths=(); result_rows=0
    total_records=0; bad_count=0; bad_notes=()
    for idx in "${columns[@]}"; do result_widths+=("${#col_names[idx]}"); done
    shopt -u nocasematch                     

    while IFS= read -r line || [[ -n "$line" ]]; do
        (( ++lineno ))
        cm_split_record "$line"

        if [[ -z "$line" ]] && (( ${#col_names[@]} != 1 )); then
            bad_reason="empty line"
        elif record_is_valid; then
            bad_reason=""
        fi
        if [[ -n "$bad_reason" ]]; then
            (( ++bad_count ))
            (( bad_count <= 5 )) && bad_notes+=("line $lineno: $bad_reason")
            continue
        fi
        (( ++total_records ))
        
        if (( wh_count > 0 )); then
            wh_row_matches || continue
        fi
        (( ++result_rows ))

        j=0
        for idx in "${columns[@]}"; do
            cell="${REC[idx]:-NULL}"
            result_cells+=("$cell")
            (( ${#cell} > result_widths[j] )) && result_widths[j]=${#cell}
            (( ++j ))
        done
    done < "$data"
}


print_table_row() {
    local -n cells="$1"
    local first="$2" cols="${#columns[@]}" out="|" cell pad j
    for (( j = 0; j < cols; j++ )); do
        cell="${cells[first + j]}"
        printf -v pad '%*s' $(( result_widths[j] - ${#cell} )) ''
        out+=" $cell$pad |"
    done
    printf '%s\n' "$out"
}

print_result_table() {
    local cols="${#columns[@]}" j r k line="+" dashes idx
    local -a headers=()

    echo
    if (( total_records == 0 && bad_count == 0 )); then
        echo "Table '$selected_table' is empty (it has no records)."
    elif (( total_records == 0 )); then
        echo "Table '$selected_table' has no valid records."
    elif (( result_rows == 0 )); then
        echo "No matching records found."
    else
        for idx in "${columns[@]}"; do headers+=("${col_names[idx]}"); done
        for (( j = 0; j < cols; j++ )); do
            printf -v dashes '%*s' $(( result_widths[j] + 2 )) ''
            line+="${dashes// /-}+"
        done

        echo "$line"
        print_table_row headers 0
        echo "$line"
        k=0
        for (( r = 0; r < result_rows; r++ )); do
            print_table_row result_cells "$k"
            (( k += cols ))
        done
        echo "$line"
        echo "$result_rows row(s) returned."
    fi

    if (( bad_count > 0 )); then
        echo
        echo "Warning: $bad_count malformed record(s) in the data file were skipped:"
        for r in "${bad_notes[@]}"; do echo "  - $r"; done
        (( bad_count > ${#bad_notes[@]} )) && echo "  - ... and $(( bad_count - ${#bad_notes[@]} )) more"
    fi
}

query_text() {
    local text="SELECT " idx first=1
    for idx in "${columns[@]}"; do
        (( first )) || text+=", "
        text+="${col_names[idx]}"
        first=0
    done
    text+=" FROM $selected_table"
    (( wh_count > 0 )) && text+=" $(wh_text)"
    printf '%s' "$text"
}

select_from_table() {
    local meta data
    local -a columns=()

    echo
    echo "=== Select From Table ==="
    check_database || return

    select_table || return                    
    meta="$DB_ROOT/$current_db/$selected_table.meta"
    data="$DB_ROOT/$current_db/$selected_table.data"

    load_table_meta "$meta" || return
    if [[ ! -f "$data" ]]; then
        echo "Error: The data file of table '$selected_table' (.data) is missing."; return
    fi
    if [[ ! -r "$data" ]]; then
        echo "Error: The data file of table '$selected_table' (.data) cannot be read."; return
    fi

    choose_select_columns                     
    collect_where                             

    echo
    echo "Query: $(query_text)"
    run_select_query "$data"
    print_result_table
}
