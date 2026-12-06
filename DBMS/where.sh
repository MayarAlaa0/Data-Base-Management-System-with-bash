#!/bin/bash

wh_col=()
wh_op=()
wh_val=()
wh_glob=()
wh_conn=()
wh_count=0

wh_ask_conditions() {
    local i raw index type op allowed value glob char connector=""
    local -a words columns=() ops=()

    wh_col=(); wh_op=(); wh_val=(); wh_glob=(); wh_conn=(); wh_count=0

    while true; do

        if ! cm_choose_columns one; then
            if (( wh_count == 0 )); then return 1; fi
            return 0
        fi
        index="${columns[0]}"
        type="${col_types[index]}"

        if [[ "$type" == "integer" ]]; then
            ops=("=" "!=" ">" "<" ">=" "<=" "IS NULL" "IS NOT NULL")
        else
            ops=("=" "!=" "LIKE" "NOT LIKE" "IS NULL" "IS NOT NULL")
        fi
        printf -v allowed '%s, ' "${ops[@]}"
        allowed="${allowed%, }"

        echo
        echo "Operators for $type column '${col_names[index]}':"
        for (( i = 0; i < ${#ops[@]}; i++ )); do
            echo "  $((i + 1))) ${ops[i]}"
        done

        op=""
        while [[ -z "$op" ]]; do
            IFS= read -r -p "Choose the operator (number or symbol) [1-${#ops[@]}]: " raw || { echo; exit 0; }
            read -r -a words <<< "$raw"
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

        value=""
        glob=""
        if [[ "$op" != "IS "* ]]; then
            if [[ "$op" == *LIKE ]]; then
                echo "Pattern: % = any number of characters, _ = exactly one character. Case-sensitive."
            fi
            while true; do
                IFS= read -r -p "Enter the value to compare '${col_names[index]}' ($type) with: " value || { echo; exit 0; }

                if [[ -z "$value" ]]; then
                    echo "Error: The value cannot be empty. To find empty (NULL) values choose the operator IS NULL or IS NOT NULL."
                    continue
                fi
                if [[ "${value^^}" == "NULL" && "$type" == "integer" ]]; then
                    echo "Error: 'NULL' is not an integer. To find NULL values choose the operator IS NULL or IS NOT NULL."
                    continue
                fi

                validate_value "$value" "$type" "${col_names[index]}" || continue
                break
            done

            if [[ "$op" == *LIKE ]]; then
                for (( i = 0; i < ${#value}; i++ )); do
                    char="${value:i:1}"
                    case "$char" in
                        "%") glob+="*" ;;
                        "_") glob+="?" ;;
                        *)   glob+="\\$char" ;;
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

        cm_ask_yes_no "Add another condition?" || return 0

        echo "  1) AND"
        echo "  2) OR"
        until read_menu_choice 2 "Connect it to the conditions above with [1-2]: "; do :; done
        if [[ "$choice" == "1" ]]; then connector="AND"; else connector="OR"; fi
    done
}

wh_text() {
    local k name
    local text="WHERE"
    for (( k = 0; k < wh_count; k++ )); do
        name="${col_names[wh_col[k]]}"
        if (( k > 0 )); then text+=" ${wh_conn[k]}"; fi
        if [[ "${wh_op[k]}" == "IS "* ]]; then
            text+=" $name ${wh_op[k]}"
        elif [[ "${col_types[wh_col[k]]}" == "integer" ]]; then
            text+=" $name ${wh_op[k]} ${wh_val[k]}"
        else
            text+=" $name ${wh_op[k]} '${wh_val[k]}'"
        fi
    done
    printf '%s' "$text"
}

wh_condition_true() {
    local k="$1"
    local v="${REC[wh_col[k]]}"
    local w="${wh_val[k]}"
    local op="${wh_op[k]}"
    local type="${col_types[wh_col[k]]}"
    local int_re="^(0|-?[1-9][$DIGITS]{0,$((MAX_INT_DIGITS - 1))})\$"

    if [[ "$op" == "IS NULL" ]]; then
        [[ -z "$v" ]]; return
    elif [[ "$op" == "IS NOT NULL" ]]; then
        [[ -n "$v" ]]; return
    fi
    if [[ -z "$v" ]]; then return 1; fi

    if [[ "$type" == "integer" ]]; then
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

wh_row_matches() {
    local k r group=0 total=0

    for (( k = 0; k < wh_count; k++ )); do
        if wh_condition_true "$k"; then r=1; else r=0; fi

        if (( k == 0 )); then
            group=$r
        elif [[ "${wh_conn[k]}" == "AND" ]]; then
            group=$(( group && r ))
        else
            total=$(( total || group ))
            group=$r
        fi
    done
    total=$(( total || group ))

    (( total == 1 ))
}
