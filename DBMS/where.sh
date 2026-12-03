#!/bin/bash
# ==========================================================
#  WHERE conditions (used by Update Table)
#  This file is loaded by main.sh with "source". It uses:
#    DIGITS, MAX_INT_DIGITS, validate_value, read_menu_choice   (validation.sh)
#    col_names, col_types                                       (tables.sh)
#  It never reads or writes any file. It only asks for the conditions
#  and tells whether ONE record (the array REC) passes them.
#
#  What a condition looks like:   column  operator  value
#    integer column:  =  !=  >  <  >=  <=  IS NULL  IS NOT NULL
#    string  column:  =  !=  LIKE  NOT LIKE  IS NULL  IS NOT NULL
#  Several conditions are joined with AND / OR, read from left to right.
#  AND is evaluated before OR (the SQL rule):  a OR b AND c = a OR (b AND c)
#
#  NULL rules (same as SQL):
#    - IS NULL / IS NOT NULL are the ONLY way to look for NULL values.
#    - Every other operator is false for a NULL value
#      (NULL = 0 is false, NULL != 'Ali' is false, NULL NOT LIKE 'A%' is false).
#    - Typing NULL (or an empty value) as the value to compare with is an
#      error that tells the user to use IS NULL / IS NOT NULL.
#
#  The functions use the prefix wh_ so they never clash with select.sh.
# ==========================================================

wh_col=()      # per condition: column number (0 = first column)
wh_op=()       # per condition: the operator
wh_val=()      # per condition: the value typed ("" for IS NULL / IS NOT NULL)
wh_glob=()     # per condition: the LIKE pattern as a Bash pattern
wh_conn=()     # per condition: AND / OR (joins it to the ones before, "" for the first)
wh_count=0     # number of conditions


# ---------- 1) Ask for the conditions ----------
# Asks for at least one condition and fills the wh_* arrays.
# Returns 1 if the user typed 0 (back) at the first column question.
wh_ask_conditions() {
    local i
    local raw
    local words
    local index
    local type
    local op
    local ops=()
    local allowed
    local value
    local glob
    local char
    local answer
    local prompt
    local connector=""
    local column_count=${#col_names[@]}

    wh_col=(); wh_op=(); wh_val=(); wh_glob=(); wh_conn=(); wh_count=0

    while true; do

        # ----- the column (number or name) -----
        echo
        echo "Columns:"
        for (( i = 0; i < column_count; i++ )); do
            echo "  $((i + 1))) ${col_names[i]} (${col_types[i]})"
        done

        prompt="Choose the column for the condition (number or name): "
        if (( wh_count == 0 )); then prompt="Choose the column for the condition (number or name, 0 to go back): "; fi

        index=-1
        while (( index < 0 )); do
            IFS= read -r -p "$prompt" raw || { echo; exit 0; }
            read -r raw <<< "$raw"                      # removes the spaces around the input

            if [[ -z "$raw" ]]; then
                echo "Error: You didn't enter anything. Type a column number (1-$column_count) or a column name."
            elif [[ "$raw" == "0" && $wh_count -eq 0 ]]; then
                return 1
            elif [[ "$raw" =~ ^[$DIGITS]+$ ]]; then
                if [[ "$raw" =~ ^0[$DIGITS]+$ ]]; then
                    echo "Error: '$raw' has leading zeros. Type the number plainly (e.g. 1)."
                elif (( ${#raw} > 10 )) || (( raw < 1 || raw > column_count )); then
                    echo "Error: '$raw' is not in the columns list. Choose a number between 1 and $column_count."
                else
                    index=$((raw - 1))
                fi
            else
                for (( i = 0; i < column_count; i++ )); do
                    if [[ "${col_names[i],,}" == "${raw,,}" ]]; then index=$i; fi
                done
                if (( index < 0 )); then
                    echo "Error: Column '$raw' does not exist. Choose a number (1-$column_count) or a name from the list."
                fi
            fi
        done
        type="${col_types[index]}"

        # ----- the operator (number or symbol) -----
        if [[ "$type" == "integer" ]]; then
            ops=("=" "!=" ">" "<" ">=" "<=" "IS NULL" "IS NOT NULL")
        else
            ops=("=" "!=" "LIKE" "NOT LIKE" "IS NULL" "IS NOT NULL")
        fi
        allowed=""
        for (( i = 0; i < ${#ops[@]}; i++ )); do
            if (( i > 0 )); then allowed+=", "; fi
            allowed+="${ops[i]}"
        done

        echo
        echo "Operators for $type column '${col_names[index]}':"
        for (( i = 0; i < ${#ops[@]}; i++ )); do
            echo "  $((i + 1))) ${ops[i]}"
        done

        op=""
        while [[ -z "$op" ]]; do
            IFS= read -r -p "Choose the operator (number or symbol) [1-${#ops[@]}]: " raw || { echo; exit 0; }
            read -r -a words <<< "$raw"                 # "not   like" -> "not like"
            raw="${words[*]}"
            raw="${raw^^}"

            if [[ -z "$raw" ]]; then
                echo "Error: You didn't enter anything. Type a number from 1 to ${#ops[@]} or an operator."
            elif [[ "$raw" =~ ^[$DIGITS]+$ ]]; then
                if [[ "$raw" =~ ^0[$DIGITS]+$ ]]; then
                    echo "Error: '$raw' has leading zeros. Type the number plainly (e.g. 1)."
                elif (( ${#raw} > 10 )) || (( raw < 1 || raw > ${#ops[@]} )); then
                    echo "Error: '$raw' is out of range. Choose a number between 1 and ${#ops[@]}."
                else
                    op="${ops[raw - 1]}"
                fi
            else
                for (( i = 0; i < ${#ops[@]}; i++ )); do
                    if [[ "${ops[i]}" == "$raw" ]]; then op="${ops[i]}"; fi
                done
                if [[ -z "$op" ]]; then
                    echo "Error: '$raw' cannot be used on the $type column '${col_names[index]}'. Allowed: $allowed."
                fi
            fi
        done

        # ----- the value (IS NULL / IS NOT NULL need no value) -----
        value=""
        glob=""
        if [[ "$op" != "IS NULL" && "$op" != "IS NOT NULL" ]]; then
            if [[ "$op" == "LIKE" || "$op" == "NOT LIKE" ]]; then
                echo "Pattern: % = any number of characters, _ = exactly one character. Case-sensitive."
            fi
            while true; do
                IFS= read -r -p "Enter the value to compare '${col_names[index]}' ($type) with: " value || { echo; exit 0; }

                # NULL cannot be compared with = or >. Tell the user what to use instead.
                if [[ -z "$value" ]]; then
                    echo "Error: The value cannot be empty. To find empty (NULL) values choose the operator IS NULL or IS NOT NULL."
                    continue
                fi
                if [[ "${value^^}" == "NULL" ]]; then
                    echo "Error: 'NULL' cannot be used as a value to compare with. To find NULL values choose the operator IS NULL or IS NOT NULL."
                    continue
                fi

                # the same rules as Insert
                validate_value "$value" "$type" "${col_names[index]}" || continue
                break
            done

            # LIKE: only % and _ are wildcards, every other character is matched as it is
            if [[ "$op" == "LIKE" || "$op" == "NOT LIKE" ]]; then
                for (( i = 0; i < ${#value}; i++ )); do
                    char="${value:i:1}"
                    case "$char" in
                        "%") glob+="*" ;;
                        "_") glob+="?" ;;
                        "\\"|"*"|"?"|"["|"]"|"("|")"|"|"|"!"|"@"|"+") glob+="\\$char" ;;
                        *) glob+="$char" ;;
                    esac
                done
            fi
        fi

        wh_col+=("$index")
        wh_op+=("$op")
        wh_val+=("$value")
        wh_glob+=("$glob")
        wh_conn+=("$connector")
        wh_count=$((wh_count + 1))

        echo
        echo "Filter so far: $(wh_text)"

        # another condition? ask again until the answer is y/yes or n/no
        while true; do
            IFS= read -r -p "Add another condition? (y/yes or n/no): " answer || { echo; exit 0; }
            case "${answer,,}" in
                y|yes) break ;;
                n|no)  return 0 ;;
                "")    echo "Error: You didn't answer. Type y/yes or n/no." ;;
                *)     echo "Error: '$answer' is not a valid answer. Type y/yes or n/no." ;;
            esac
        done

        echo "  1) AND"
        echo "  2) OR"
        while true; do
            if read_menu_choice 2 "Connect it to the conditions above with [1-2]: "; then break; fi
        done
        if [[ "$choice" == "1" ]]; then connector="AND"; else connector="OR"; fi
    done
}


# ---------- 2) Print the conditions as text ----------
# Example:  WHERE age > 21 AND name LIKE 'A%' OR salary IS NULL
wh_text() {
    local k
    local text="WHERE"
    for (( k = 0; k < wh_count; k++ )); do
        if (( k > 0 )); then text+=" ${wh_conn[k]}"; fi
        if [[ "${wh_op[k]}" == "IS NULL" || "${wh_op[k]}" == "IS NOT NULL" ]]; then
            text+=" ${col_names[wh_col[k]]} ${wh_op[k]}"
        elif [[ "${col_types[wh_col[k]]}" == "integer" ]]; then
            text+=" ${col_names[wh_col[k]]} ${wh_op[k]} ${wh_val[k]}"
        else
            text+=" ${col_names[wh_col[k]]} ${wh_op[k]} '${wh_val[k]}'"
        fi
    done
    printf '%s' "$text"
}


# ---------- 3) Does the record pass ONE condition? ----------
# $1 = condition number (from 0). The record is in the array REC.
wh_condition_true() {
    local k="$1"
    local v="${REC[wh_col[k]]}"
    local w="${wh_val[k]}"
    local op="${wh_op[k]}"
    local type="${col_types[wh_col[k]]}"
    local int_re="^(0|-?[1-9][$DIGITS]{0,$((MAX_INT_DIGITS - 1))})\$"

    # NULL: only IS NULL / IS NOT NULL can see it, every other operator is false
    if [[ "$op" == "IS NULL" ]]; then
        [[ -z "$v" ]]; return
    elif [[ "$op" == "IS NOT NULL" ]]; then
        [[ -n "$v" ]]; return
    fi
    if [[ -z "$v" ]]; then return 1; fi

    if [[ "$type" == "integer" ]]; then
        # a value that is not a clean integer (file edited by hand) is never calculated with
        if [[ ! "$v" =~ $int_re ]]; then return 1; fi
        case "$op" in
            "=")  (( v == w )) ;;
            "!=") (( v != w )) ;;
            ">")  (( v >  w )) ;;
            "<")  (( v <  w )) ;;
            ">=") (( v >= w )) ;;
            "<=") (( v <= w )) ;;
            *)    return 1 ;;
        esac
    else
        case "$op" in
            "=")        [[ "$v" == "$w" ]] ;;
            "!=")       [[ "$v" != "$w" ]] ;;
            "LIKE")     [[ "$v" == ${wh_glob[k]} ]] ;;
            "NOT LIKE") [[ "$v" != ${wh_glob[k]} ]] ;;
            *)          return 1 ;;
        esac
    fi
}


# ---------- 4) Does the record pass ALL the conditions? ----------
# The record is in the array REC. AND is evaluated before OR:
#   c1 OR c2 AND c3  =  c1 OR (c2 AND c3)
# "group" is the AND-group being built, "total" is the OR of the finished groups.
wh_row_matches() {
    local k
    local r
    local group=0
    local total=0

    for (( k = 0; k < wh_count; k++ )); do
        if wh_condition_true "$k"; then r=1; else r=0; fi

        if (( k == 0 )); then
            group=$r
        elif [[ "${wh_conn[k]}" == "AND" ]]; then
            group=$(( group && r ))
        else
            total=$(( total || group ))        # OR: close the group, start a new one
            group=$r
        fi
    done
    total=$(( total || group ))

    (( total == 1 ))
}
