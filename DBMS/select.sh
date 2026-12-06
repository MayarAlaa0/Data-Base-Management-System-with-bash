#!/bin/bash
# ==========================================================
#  Select From Table: an interactive query builder
#  Loaded by main.sh with "source". Called from the Database Menu: 5) select_from_table
#
#  Uses:
#    validation.sh  validate_value
#    common.sh      cm_ask_yes_no, cm_choose_columns, cm_split_record
#    where.sh       wh_ask_conditions, wh_text, wh_row_matches, wh_count
#                   (the WHERE part, shared with Update Table)
#    tables.sh      check_database, select_table, load_table_meta,
#                   selected_table, col_names, col_types, pk_index
#  It only reads the .meta and .data files, it never changes them.
#  It works the same for tables with and without a primary key.
#
#   FROM    select_table           which table
#   SELECT  choose_select_columns  which columns to show   -> columns
#   WHERE   collect_where          optional conditions     -> wh_* arrays
#   run     run_select_query       read .data, keep matching rows -> result_cells
#   show    print_result_table     table + messages
# ==========================================================

result_cells=()        # the shown cells of all matching rows, one row after the other
result_widths=()       # width of every shown column (for the table layout)
result_rows=0          # number of matching rows
total_records=0        # number of valid records read from the .data file
bad_count=0            # number of malformed records that were skipped
bad_notes=()           # the first few malformed records: "line N: reason"


# ----- SELECT: which columns to show -----

# Fills "columns" (declared local in select_from_table), in the table's own order.
choose_select_columns() {
    echo
    echo "--- SELECT: choose the columns to show ---"
    while true; do
        if cm_ask_yes_no "Show all columns?"; then
            columns=("${!col_names[@]}")
            return 0
        fi
        cm_choose_columns && return 0        # 0 there = back to the question
    done
}


# ----- WHERE -----

# Asks for the optional WHERE part. wh_count stays 0 if there is no filter.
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


# ----- Reading the records -----

# Returns 0 if the record in REC is well-formed, otherwise puts the reason in $bad_reason.
# An empty value is NULL (valid), so only the integers that are not empty are checked.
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

# $1 = path of the .data file. Reads every record once, in file order, and keeps
# the shown columns of the matching ones in result_cells. Does not change the file.
# Malformed records are skipped and counted (see bad_count / bad_notes).
run_select_query() {
    local data="$1" line lineno=0 j idx cell bad_reason
    local -a REC=()

    result_cells=(); result_widths=(); result_rows=0
    total_records=0; bad_count=0; bad_notes=()
    for idx in "${columns[@]}"; do result_widths+=("${#col_names[idx]}"); done
    shopt -u nocasematch                     # LIKE and = are case-sensitive

    # "|| [[ -n $line ]]" also reads a last line without a line ending
    while IFS= read -r line || [[ -n "$line" ]]; do
        (( ++lineno ))
        cm_split_record "$line"

        # an empty line is an error, except in a one-column table (there it is a NULL record,
        # possible when the table has no primary key)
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

        # no conditions = every record (wh_row_matches is only for 1+ conditions)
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


# ----- Showing the result -----

# $1 = name of an array that holds the cells, $2 = position of the row's first cell.
# Prints one row padded to the column widths.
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

# Prints the query as text, e.g.  SELECT name, age FROM people WHERE age > 30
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

    select_table || return                    # FROM
    meta="$DB_ROOT/$current_db/$selected_table.meta"
    data="$DB_ROOT/$current_db/$selected_table.data"

    # the table must be complete and healthy before anything is asked
    load_table_meta "$meta" || return
    if [[ ! -f "$data" ]]; then
        echo "Error: The data file of table '$selected_table' (.data) is missing."; return
    fi
    if [[ ! -r "$data" ]]; then
        echo "Error: The data file of table '$selected_table' (.data) cannot be read."; return
    fi

    choose_select_columns                     # SELECT
    collect_where                             # WHERE

    echo
    echo "Query: $(query_text)"
    run_select_query "$data"
    print_result_table
}
