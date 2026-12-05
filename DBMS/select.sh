#!/bin/bash
# ==========================================================
#  Select From Table: an interactive query builder
#  Loaded by main.sh with "source" (after tables.sh). It is called from the
#  Database Menu in tables.sh:   5) select_from_table
#
#  It uses these from the other files:
#    validation.sh  DIGITS, MAX_INT_DIGITS, validate_value, read_menu_choice,
#                   ensure_permission
#    tables.sh      DB_ROOT, current_db, check_database, select_table,
#                   load_table_meta, and the table structure it fills:
#                   selected_table, col_names, col_types, pk_index
#  It only reads the .meta and .data files, it never changes them.
<<<<<<< HEAD
=======
#  It works the same for tables with and without a primary key.
#
#   FROM    select_table           which table
#   SELECT  choose_select_columns  which columns to show   -> columns
#   WHERE   collect_where          optional conditions     -> wh_* arrays
#   run     run_select_query       read .data, keep matching rows -> result_cells
#   show    print_result_table     table + messages
>>>>>>> e06becb (modified primary key to be optional and gui enhancing)
# ==========================================================


# ---------- 5) Select From Table ----------
#
# SELECT is a small pipeline. Each step is its own function, so DISTINCT,
# ORDER BY, LIMIT, GROUP BY, aggregates and HAVING can later be added as extra
# steps between "filter" and "print" without touching the other steps:
#
#   FROM    select_table             which table (shared with Insert)
#   SELECT  choose_select_columns    which columns to show        -> sel_cols
#   WHERE   collect_conditions       optional AND / OR conditions -> cond_* arrays
#           validate_conditions      last check of the conditions
#   run     run_select_query         read .data, keep matching rows -> result_cells
#           (future steps work on result_cells here)
#   show    print_result_table       headers + rows + messages
#
# Datatypes: the .meta file says "integer" or "string". "integer" is the
# project's number type.
#
# Conditions are joined from left to right with AND / OR. AND is evaluated
# before OR (the SQL rule), so   a OR b AND c   means   a OR (b AND c).
# There are no parentheses.

sel_cols=()            # columns to show: 0-based numbers, in the table's own order
cond_col=()            # per condition: 0-based column number
cond_op=()             # per condition: = != > < >= <= LIKE "NOT LIKE"
cond_val=()            # per condition: the value typed by the user
cond_conn=()           # per condition: AND / OR (joins it to the ones before; "" for the first)
cond_glob=()           # per condition: the LIKE pattern as a safe Bash pattern
cond_count=0
result_cells=()        # all matching rows, one cell after the other (rows x sel_cols)
result_widths=()       # width of every shown column (for the table layout)
result_rows=0          # number of matching rows
total_records=0        # number of valid records read from the .data file
bad_count=0            # number of malformed records that were skipped
bad_notes=()           # the first few malformed records: "line N: reason"
resolved_col=0         # set by resolve_column_token
picked_op=""           # set by ask_operator
picked_val=""          # set by ask_value
like_glob=""           # set by like_to_glob
allowed_ops=()         # set by set_allowed_operators

# Removes spaces at both ends of $1 and puts the result in $trimmed.
trim_spaces() {
    local s="$1"
    s="${s#"${s%%[![:space:]]*}"}"
    s="${s%"${s##*[![:space:]]}"}"
    trimmed="$s"
}

# Asks until the user types a valid number from 1 to $1 (prompt = $2). Result in $choice.
ask_choice() {
    until read_menu_choice "$1" "$2"; do :; done
}

# Prints the columns of the chosen table with their numbers.
show_columns() {
    local i key
    for (( i = 0; i < ${#col_names[@]}; i++ )); do
        key=""
        (( i + 1 == pk_index )) && key=", primary key"
        echo "  $((i + 1))) ${col_names[i]} (${col_types[i]}$key)"
    done
}

# $1 = what the user typed: a column number or a column name.
# Puts the 0-based column number in $resolved_col.
# Returns 1 (after printing an error) if it is not a column of the table.
resolve_column_token() {
    local tok="$1" i n="${#col_names[@]}"

    if [[ -z "$tok" ]]; then
        echo "Error: You didn't enter anything. Type a column number (1-$n) or a column name."; return 1
    elif [[ "$tok" =~ [[:space:]] ]]; then
        echo "Error: '$tok' cannot contain spaces. Type a column number (1-$n) or a column name."; return 1
    elif [[ "$tok" =~ ^[$DIGITS]+$ ]]; then
        if [[ "$tok" =~ ^0[$DIGITS]+$ ]]; then
            echo "Error: '$tok' has leading zeros. Type the number plainly (e.g. 1)."; return 1
        elif (( ${#tok} > 10 )) || (( 10#$tok < 1 || 10#$tok > n )); then
            echo "Error: '$tok' is not in the columns list. Choose a number between 1 and $n."; return 1
        fi
        resolved_col=$(( 10#$tok - 1 ))
        return 0
    fi

    # a column name (letter case is ignored)
    for (( i = 0; i < n; i++ )); do
        if [[ "${col_names[i],,}" == "${tok,,}" ]]; then resolved_col=$i; return 0; fi
    done
    echo "Error: Column '$tok' does not exist. Choose a number (1-$n) or a name from the list."
    return 1
}


# ----- SELECT: which columns to show -----

# Asks for the columns to show until the answer is valid. Fills sel_cols.
# The columns are always shown in the table's own order, whatever order they were typed in.
choose_select_columns() {
    local raw tok i n="${#col_names[@]}"
    local -a items=()
    local -A picked=()

    echo
    echo "--- SELECT: choose the columns to show ---"
    echo "  0) All columns (*)"
    show_columns
    echo "Type column numbers or names separated by commas (e.g. 1,3), or 0 for all columns."

    while true; do
        IFS= read -r -p "Columns: " raw || { echo; exit 0; }
        trim_spaces "$raw"; raw="$trimmed"

        if [[ -z "$raw" ]]; then
            echo "Error: You didn't enter anything. Type column numbers (e.g. 1,3) or 0 for all columns."; continue
        fi

        # all columns
        if [[ "$raw" == "0" || "$raw" == "*" ]]; then
            sel_cols=()
            for (( i = 0; i < n; i++ )); do sel_cols+=("$i"); done
            return 0
        fi

        if [[ "$raw" == ,* || "$raw" == *, || "$raw" == *,,* ]]; then
            echo "Error: Empty item in the list. Separate columns with a single comma (e.g. 1,3)."; continue
        fi

        # check every item: it must exist and must not be chosen twice
        IFS=',' read -r -a items <<< "$raw"
        picked=()
        local ok=1
        for tok in "${items[@]}"; do
            trim_spaces "$tok"; tok="$trimmed"
            if [[ "$tok" == "0" || "$tok" == "*" ]]; then
                echo "Error: '$tok' means all columns and cannot be combined with other columns."; ok=0; break
            fi
            resolve_column_token "$tok" || { ok=0; break; }
            if [[ -n "${picked[$resolved_col]}" ]]; then
                echo "Error: Column '${col_names[resolved_col]}' was selected more than once."; ok=0; break
            fi
            picked[$resolved_col]=1
        done
        (( ok )) || continue

        sel_cols=()
        for (( i = 0; i < n; i++ )); do
            [[ -n "${picked[$i]}" ]] && sel_cols+=("$i")
        done
        return 0
    done
}


# ----- WHERE: collecting and checking the conditions -----

# $1 = datatype. Puts the operators allowed for it in allowed_ops.
set_allowed_operators() {
    case "$1" in
        string)  allowed_ops=("=" "!=" "LIKE" "NOT LIKE") ;;
        integer) allowed_ops=("=" "!=" ">" "<" ">=" "<=") ;;
        *)       allowed_ops=() ;;
    esac
}

# $1 = datatype, $2 = operator. Returns 0 if the operator may be used on that datatype.
operator_allowed() {
    local op
    set_allowed_operators "$1"
    for op in "${allowed_ops[@]}"; do
        [[ "$op" == "$2" ]] && return 0
    done
    return 1
}

# $1 = text. Returns 0 if it is an operator of any datatype.
is_known_operator() {
    case "$1" in
        "="|"!="|">"|"<"|">="|"<="|"LIKE"|"NOT LIKE") return 0 ;;
    esac
    return 1
}

# $1 = datatype, $2 = column name. Asks for an operator (number or the operator itself)
# until it is valid for that datatype. Result in $picked_op.
ask_operator() {
    local type="$1" column="$2" raw norm i list=""
    set_allowed_operators "$type"
    for i in "${allowed_ops[@]}"; do list+="$i, "; done
    list="${list%, }"

    echo
    echo "Operators for $type column '$column':"
    for (( i = 0; i < ${#allowed_ops[@]}; i++ )); do
        echo "  $((i + 1))) ${allowed_ops[i]}"
    done

    while true; do
        IFS= read -r -p "Choose the operator (number or symbol) [1-${#allowed_ops[@]}]: " raw || { echo; exit 0; }
        trim_spaces "$raw"; norm="${trimmed^^}"
        while [[ "$norm" == *"  "* ]]; do norm="${norm//  / }"; done   # "NOT   LIKE" -> "NOT LIKE"

        if [[ -z "$norm" ]]; then
            echo "Error: You didn't enter anything. Type a number from 1 to ${#allowed_ops[@]} or an operator."
        elif [[ "$norm" =~ ^[$DIGITS]+$ ]]; then
            if [[ "$norm" =~ ^0[$DIGITS]+$ ]]; then
                echo "Error: '$norm' has leading zeros. Type the number plainly (e.g. 1)."
            elif (( ${#norm} > 10 )) || (( 10#$norm < 1 || 10#$norm > ${#allowed_ops[@]} )); then
                echo "Error: '$norm' is out of range. Choose a number between 1 and ${#allowed_ops[@]}."
            else
                picked_op="${allowed_ops[10#$norm - 1]}"; return 0
            fi
        elif operator_allowed "$type" "$norm"; then
            picked_op="$norm"; return 0
        elif is_known_operator "$norm"; then
            echo "Error: Operator '$norm' cannot be used on the $type column '$column'. Allowed: $list."
        else
            echo "Error: '$raw' is not a valid operator. Type a number from 1 to ${#allowed_ops[@]} or one of the operators listed."
        fi
    done
}

# $1 = datatype, $2 = operator, $3 = column name. Asks for the value to compare with
# until it is valid for the datatype (same rules as Insert). Result in $picked_val.
ask_value() {
    local type="$1" op="$2" column="$3" raw

    if [[ "$op" == "LIKE" || "$op" == "NOT LIKE" ]]; then
        echo "Pattern: % = any number of characters, _ = exactly one character. Case-sensitive."
    fi
    while true; do
        IFS= read -r -p "Enter the value to compare '$column' ($type) with: " raw || { echo; exit 0; }
        validate_value "$raw" "$type" "$column" || continue
        picked_val="$raw"
        return 0
    done
}

# $1 = LIKE pattern. Puts a Bash pattern in $like_glob where only % (any characters)
# and _ (one character) are wildcards. Every other character is matched literally.
like_to_glob() {
    local p="$1" i c
    like_glob=""
    for (( i = 0; i < ${#p}; i++ )); do
        c="${p:i:1}"
        case "$c" in
            "%") like_glob+="*" ;;
            "_") like_glob+="?" ;;
            "\\"|"*"|"?"|"["|"]"|"("|")"|"|"|"!"|"@"|"+") like_glob+="\\$c" ;;
            *) like_glob+="$c" ;;
        esac
    done
}

# $1 = connector for this condition ("" for the first one: AND / OR).
# Asks for the column, the operator and the value, then stores the condition.
add_condition() {
    local connector="$1" type column raw

    echo
    echo "Columns:"
    show_columns
    while true; do
        IFS= read -r -p "Choose the column for the condition (number or name): " raw || { echo; exit 0; }
        resolve_column_token "$raw" && break
    done
    column="${col_names[resolved_col]}"
    type="${col_types[resolved_col]}"

    ask_operator "$type" "$column"
    ask_value "$type" "$picked_op" "$column"

    like_glob=""
    [[ "$picked_op" == "LIKE" || "$picked_op" == "NOT LIKE" ]] && like_to_glob "$picked_val"

    cond_col+=("$resolved_col")
    cond_op+=("$picked_op")
    cond_val+=("$picked_val")
    cond_conn+=("$connector")
    cond_glob+=("$like_glob")
    (( ++cond_count ))
}

# $1 = condition number (from 0). Prints it as text, e.g.  age > 30   or   name LIKE 'May%'
condition_text() {
    local k="$1"
    if [[ "${col_types[cond_col[k]]}" == "integer" ]]; then
        printf '%s %s %s' "${col_names[cond_col[k]]}" "${cond_op[k]}" "${cond_val[k]}"
    else
        printf "%s %s '%s'" "${col_names[cond_col[k]]}" "${cond_op[k]}" "${cond_val[k]}"
    fi
}

# Prints all conditions as one text, e.g.  age > 30 AND city = 'Cairo'
where_text() {
    local k text=""
    for (( k = 0; k < cond_count; k++ )); do
        (( k > 0 )) && text+=" ${cond_conn[k]} "
        text+="$(condition_text "$k")"
    done
    printf '%s' "$text"
}

# Asks for the optional WHERE part. Fills the cond_* arrays (stays empty if the user says No).
collect_conditions() {
    local connector=""

    cond_col=(); cond_op=(); cond_val=(); cond_conn=(); cond_glob=(); cond_count=0

    echo
    echo "--- WHERE: filter the results (optional) ---"
    echo "  1) Yes"
    echo "  2) No"
    ask_choice 2 "Do you want to filter the results? [1-2]: "
    [[ "$choice" == 2 ]] && return 0

    echo "Conditions are read from left to right. AND is evaluated before OR (like SQL)."
    while true; do
        add_condition "$connector"
        echo "Filter so far: WHERE $(where_text)"

        echo
        echo "  1) Yes"
        echo "  2) No"
        ask_choice 2 "Do you want to add another condition? [1-2]: "
        [[ "$choice" == 2 ]] && break

        echo "  1) AND"
        echo "  2) OR"
        ask_choice 2 "Connect it to the conditions above with [1-2]: "
        if [[ "$choice" == 1 ]]; then connector="AND"; else connector="OR"; fi
    done
}

# Last check before running: every condition must be complete and allowed.
# Returns 1 (after printing an error) if something is wrong.
validate_conditions() {
    local k col type
    for (( k = 0; k < cond_count; k++ )); do
        col="${cond_col[k]}"
        if [[ ! "$col" =~ ^[$DIGITS]+$ ]] || (( col >= ${#col_names[@]} )); then
            echo "Error: Condition $((k + 1)) uses a column that does not exist."; return 1
        fi
        type="${col_types[col]}"
        if ! operator_allowed "$type" "${cond_op[k]}"; then
            echo "Error: Condition $((k + 1)): operator '${cond_op[k]}' cannot be used on the $type column '${col_names[col]}'."; return 1
        fi
        validate_value "${cond_val[k]}" "$type" "${col_names[col]}" > /dev/null || {
            echo "Error: Condition $((k + 1)): '${cond_val[k]}' is not a valid $type value."; return 1; }
        if (( k > 0 )) && [[ "${cond_conn[k]}" != "AND" && "${cond_conn[k]}" != "OR" ]]; then
            echo "Error: Condition $((k + 1)) is not joined with AND or OR."; return 1
        fi
    done
    return 0
}


# ----- Reading the records and evaluating the conditions -----
# These functions work on the record in the array $rec (one element per column).

# Returns 0 if $rec is a well-formed record of the table, otherwise puts the reason in $bad_reason.
# $rec holds one extra last element (the end marker added by run_select_query),
# so a record with a stray ':' at the end or too few / too many values is noticed.
record_is_valid() {
    local i n="${#col_names[@]}"

    if (( ${#rec[@]} != n + 1 )); then
        bad_reason="expected $n value(s) but found $(( ${#rec[@]} - 1 ))"; return 1
    fi
    for (( i = 0; i < n; i++ )); do
        if [[ -z "${rec[i]}" ]]; then
            bad_reason="empty value in column '${col_names[i]}'"; return 1
        elif [[ "${col_types[i]}" == "integer" && ! "${rec[i]}" =~ $int_re ]]; then
            bad_reason="'${rec[i]}' is not a valid integer (column '${col_names[i]}')"; return 1
        fi
    done
    return 0
}

# $1 = condition number (from 0). Returns 0 if the record in $rec satisfies it.
# Integers were checked by record_is_valid, so arithmetic on them is exact and safe.
condition_true() {
    local k="$1" v="${rec[cond_col[k]]}" w="${cond_val[k]}"

    if [[ "${col_types[cond_col[k]]}" == "integer" ]]; then
        case "${cond_op[k]}" in
            "=")  (( v == w )) ;;
            "!=") (( v != w )) ;;
            ">")  (( v >  w )) ;;
            "<")  (( v <  w )) ;;
            ">=") (( v >= w )) ;;
            "<=") (( v <= w )) ;;
            *)    return 1 ;;
        esac
    else
        case "${cond_op[k]}" in
            "=")        [[ "$v" == "$w" ]] ;;
            "!=")       [[ "$v" != "$w" ]] ;;
            "LIKE")     [[ "$v" == ${cond_glob[k]} ]] ;;
            "NOT LIKE") [[ "$v" != ${cond_glob[k]} ]] ;;
            *)          return 1 ;;
        esac
    fi
}

# Returns 0 if the record in $rec passes all conditions (no conditions = every record).
# AND is evaluated before OR:  c1 OR c2 AND c3  =  c1 OR (c2 AND c3)
row_matches() {
    local k group=0 total=0 r

    (( cond_count == 0 )) && return 0

    for (( k = 0; k < cond_count; k++ )); do
        if condition_true "$k"; then r=1; else r=0; fi

        if (( k == 0 )); then
            group=$r
        elif [[ "${cond_conn[k]}" == "AND" ]]; then
            (( group = group && r ))
        else                                   # OR: close the AND-group and start a new one
            (( total = total || group ))
            group=$r
        fi
    done
    (( total = total || group ))
    (( total ))
}

# $1 = path of the .data file. Reads every record once, in file order, and keeps
# the shown columns of the matching ones in result_cells. Does not change the file.
# Malformed records are skipped and counted (see bad_count / bad_notes).
run_select_query() {
    local data="$1" lineno=0 j idx cell bad_reason
    local int_re="^(0|-?[1-9][$DIGITS]{0,$(( MAX_INT_DIGITS - 1 ))})\$"
    local -a rec=()

    result_cells=(); result_widths=(); result_rows=0
    total_records=0; bad_count=0; bad_notes=()
    for idx in "${sel_cols[@]}"; do result_widths+=("${#col_names[idx]}"); done
    shopt -u nocasematch                     # LIKE and = are case-sensitive

    # "sed" adds an end marker ":E" to every line so that a record like "1:Ali:" is noticed
    while IFS=: read -r -a rec || (( ${#rec[@]} )); do
        (( ++lineno ))

<<<<<<< HEAD
        if ! record_is_valid; then
=======
        # an empty line is an error, except in a one-column table (there it is a NULL record,
        # possible when the table has no primary key)
        if [[ -z "$line" ]] && (( ${#col_names[@]} != 1 )); then
            bad_reason="empty line"
        elif record_is_valid; then
            bad_reason=""
        fi
        if [[ -n "$bad_reason" ]]; then
>>>>>>> e06becb (modified primary key to be optional and gui enhancing)
            (( ++bad_count ))
            (( bad_count <= 5 )) && bad_notes+=("line $lineno: $bad_reason")
            continue
        fi
        (( ++total_records ))

        row_matches || continue
        (( ++result_rows ))

        j=0
        for idx in "${sel_cols[@]}"; do
            cell="${rec[idx]}"
            result_cells+=("$cell")
            (( ${#cell} > result_widths[j] )) && result_widths[j]=${#cell}
            (( ++j ))
        done
    done < <(sed 's/$/:E/' -- "$data")
}


# ----- Showing the result -----

# $1 = name of an array that holds the cells, $2 = position of the row's first cell.
# Prints one row padded to the column widths. Cells are read by position: slicing
# a big array ("${array[@]:k:n}") gets slower with every row, direct access does not.
print_table_row() {
    local -n cells="$1"
    local first="$2" cols="${#sel_cols[@]}" out="|" cell pad j
    for (( j = 0; j < cols; j++ )); do
        cell="${cells[first + j]}"
        printf -v pad '%*s' $(( result_widths[j] - ${#cell} )) ''
        out+=" $cell$pad |"
    done
    printf '%s\n' "$out"
}

# Prints the result as a table, or a message if there is nothing to show.
print_result_table() {
    local cols="${#sel_cols[@]}" j r k line="+" dashes idx
    local -a headers=()

    echo
    if (( total_records == 0 && bad_count == 0 )); then
        echo "Table '$selected_table' is empty (it has no records)."
    elif (( total_records == 0 )); then
        echo "Table '$selected_table' has no valid records."
    elif (( result_rows == 0 )); then
        echo "No matching records found."
    else
        for idx in "${sel_cols[@]}"; do headers+=("${col_names[idx]}"); done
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
    for idx in "${sel_cols[@]}"; do
        (( first )) || text+=", "
        text+="${col_names[idx]}"
        first=0
    done
    text+=" FROM $selected_table"
    (( cond_count > 0 )) && text+=" WHERE $(where_text)"
    printf '%s' "$text"
}

select_from_table() {
    local meta data

    echo
    echo "=== Select From Table ==="
    check_database || return

    # FROM
    select_table || return
    meta="$DB_ROOT/$current_db/$selected_table.meta"
    data="$DB_ROOT/$current_db/$selected_table.data"

    # the table must be complete and healthy before anything is asked
    load_table_meta "$meta" || return
    if [[ ! -f "$data" ]]; then
        echo "Error: The data file of table '$selected_table' (.data) is missing."; return
    fi
    ensure_permission "$data" r || return

    choose_select_columns                     # SELECT
    collect_conditions                        # WHERE
    validate_conditions || return

    echo
    echo "Query: $(query_text)"
    run_select_query "$data"
    print_result_table
}
