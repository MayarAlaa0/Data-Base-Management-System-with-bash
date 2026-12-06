#!/bin/bash

cm_split_record() {
    IFS=: read -r -a REC <<< "$1:"
}

cm_ask_yes_no() {
    local answer

    while true; do
        IFS= read -r -p "$1 (y/yes or n/no): " answer || { echo; exit 0; }
        case "${answer,,}" in
            y|yes) return 0 ;;
            n|no)  return 1 ;;
            "")    echo "Error: You didn't answer. Type y/yes or n/no." ;;
            *)     echo "Error: '$answer' is not a valid answer. Type y/yes or n/no." ;;
        esac
    done
}

cm_append_line() {
    local file="$1" line="$2" old_size

    old_size=$(stat -c %s -- "$file" 2>/dev/null) || return 1

    if printf '%s\n' "$line" >> "$file" 2>/dev/null; then
        return 0
    fi

    truncate -s "$old_size" -- "$file" 2>/dev/null
    return 1
}

cm_show_structure() {
    local i mark

    echo
    echo "Table '$selected_table' structure:"
    if (( ${#col_names[@]} == 0 )); then
        echo "  (no columns yet)"
        return
    fi
    for (( i = 0; i < ${#col_names[@]}; i++ )); do
        mark=""
        if (( i + 1 == pk_index )); then mark=" [PRIMARY KEY]"; fi
        echo "  $((i + 1))) ${col_names[i]} (${col_types[i]})$mark"
    done
}

cm_save_rows() {
    local -n cm_rows="$1"
    local temp_file="$DB_ROOT/$current_db/.$selected_table.data.$2.tmp"
    local ok=1

    check_database || return 1

    if ! check_records "$1"; then
        echo "Error: The new data is not valid. The original data was not changed."
        return 1
    fi

    rm -f -- "$temp_file" 2>/dev/null

    if (( ${#cm_rows[@]} > 0 )); then
        printf '%s\n' "${cm_rows[@]}" > "$temp_file" 2>/dev/null || ok=0
    else
        : > "$temp_file" 2>/dev/null || ok=0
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

cm_parse_columns() {
    local one="$2" i item index
    local -a items chosen=()

    IFS=',' read -r -a items <<< "$1,"
    if [[ "$one" == "one" ]] && (( ${#items[@]} > 1 )); then
        echo "Error: Choose only one column."
        return 1
    fi

    for item in "${items[@]}"; do
        read -r item <<< "$item"
        index=-1

        case "$item" in
            "")
                echo "Error: Empty item in the list."
                return 1 ;;
            *[!0-9]*)
                for (( i = 0; i < ${#col_names[@]}; i++ )); do
                    if [[ "${col_names[i],,}" == "${item,,}" ]]; then index=$i; fi
                done
                if (( index < 0 )); then
                    echo "Error: Column '$item' does not exist."
                    return 1
                fi ;;
            0?*|??????????*)
                echo "Error: '$item' is not a valid column number."
                return 1 ;;
            *)
                if (( item < 1 || item > ${#col_names[@]} )); then
                    echo "Error: Column number '$item' is not in the list."
                    return 1
                fi
                index=$((item - 1)) ;;
        esac

        if [[ -n "${chosen[index]}" ]]; then
            echo "Error: Column '${col_names[index]}' was selected more than once."
            return 1
        fi
        chosen[index]=1
    done

    columns=()
    for i in "${!chosen[@]}"; do
        columns+=("$i")
    done
    return 0
}

cm_choose_columns() {
    local one="$1" raw prompt

    if [[ "$one" == "one" ]]; then
        prompt="Enter the column number or name (0 to go back): "
    else
        prompt="Enter column numbers or names separated by commas, e.g. 2,4 or name,salary (0 to go back): "
    fi

    while true; do
        cm_show_structure

        IFS= read -r -p "$prompt" raw || { echo; exit 0; }
        read -r raw <<< "$raw"

        if [[ -z "$raw" ]]; then
            echo "Error: You didn't select any column."
            continue
        fi
        if [[ "$raw" == "0" ]]; then return 1; fi

        if cm_parse_columns "$raw" "$one"; then return 0; fi
    done
}
