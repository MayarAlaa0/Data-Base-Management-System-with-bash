#!/bin/bash
# ==========================================================
#  Helpers shared by update_rows.sh and alter_table.sh
#  Loaded by main.sh with "source" (add common.sh to the list in main.sh).
#  Uses: DB_ROOT, current_db, DIGITS, selected_table, col_names, col_types, pk_index
#
#  The functions share variables that the CALLER declares with "local"
#  (in Bash a function can use the local variables of the function that called it):
#    data_file   path of the .data file (set by the caller before cm_load_records)
#    rows        every record line of the table        (filled by cm_load_records)
#    pk_values   the primary key of every record       (filled by cm_load_records)
#    REC         the values of one record              (filled by cm_split_record)
#    columns     chosen column positions, 0 = first   (filled by cm_choose_columns)
# ==========================================================


# $1 = one line of the .data file -> its values go into the array REC.
# The extra ':' keeps an empty LAST value (NULL):  "105:Mona:" -> 105, Mona, (empty)
cm_split_record() {
    IFS=: read -r -a REC <<< "$1:"
}


# $1 = the question. Asks until the answer is y/yes or n/no.
# Returns 0 for yes, 1 for no.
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


# Prints the columns of the chosen table with their numbers.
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


# Reads $data_file into "rows" and the primary keys into "pk_values".
# Checks that the file can be used and that every line has one value for every
# column (the table display and the column choice work by position).
# Returns 1 (after an error message) if the file cannot be used.
cm_load_records() {
    local line n=0

    rows=()
    pk_values=()

    if [[ ! -f "$data_file" || ! -r "$data_file" || ! -w "$data_file" ]]; then
        echo "Error: The data file of '$selected_table' is missing, unreadable or read-only."
        return 1
    fi

    # "|| [[ -n $line ]]" also reads a last line without a line ending
    while IFS= read -r line || [[ -n "$line" ]]; do
        n=$((n + 1))
        cm_split_record "$line"

        if (( ${#REC[@]} != ${#col_names[@]} )); then
            echo "Error: Line $n of '$selected_table' has ${#REC[@]} value(s), but the table has ${#col_names[@]} column(s)."
            echo "       Line $n is: $line"
            echo "       Fix that line (values separated by ':', an empty value means NULL) and try again."
            return 1
        fi

        rows+=("$line")
        if (( pk_index > 0 )); then pk_values+=("${REC[pk_index - 1]}"); fi
    done < "$data_file"

    return 0
}


# Checks the list of columns typed by the user and puts their positions into
# "columns" (in the table's own order).
# $1 = the typed list (spaces around it already removed), $2 = "one" or empty.
# Returns 1 (after an error message) if the list is not valid.
cm_parse_columns() {
    local one="$2" i item index
    local -a items chosen=()          # chosen[2]=1 means column 2 was already chosen

    # the extra ',' keeps an empty last item, so "2," is an error
    IFS=',' read -r -a items <<< "$1,"
    if [[ "$one" == "one" ]] && (( ${#items[@]} > 1 )); then
        echo "Error: Choose only one column."
        return 1
    fi

    for item in "${items[@]}"; do
        read -r item <<< "$item"                  # remove spaces around the item
        index=-1

        case "$item" in
            "")
                echo "Error: Empty item in the list."
                return 1 ;;
            *[!0-9]*)                             # not only digits -> a column name
                for (( i = 0; i < ${#col_names[@]}; i++ )); do
                    if [[ "${col_names[i],,}" == "${item,,}" ]]; then index=$i; fi
                done
                if (( index < 0 )); then
                    echo "Error: Column '$item' does not exist."
                    return 1
                fi ;;
            0?*|??????????*)                      # leading zero or too long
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

    # the positions of "chosen" come out from small to big = the table's order
    columns=()
    for i in "${!chosen[@]}"; do
        columns+=("$i")
    done
    return 0
}


# Asks for columns by number or name. The result goes into "columns" (in the
# table's own order). Asks again until the input is valid.
# $1 = "one"  -> exactly ONE column      (example:  3  or  age)
#      empty  -> one or more columns separated by commas  (example: 2,4  or  name,salary)
# Returns 1 if the user typed 0 (back).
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
        read -r raw <<< "$raw"                    # remove spaces around the input

        if [[ -z "$raw" ]]; then
            echo "Error: You didn't select any column."
            continue
        fi
        if [[ "$raw" == "0" ]]; then return 1; fi

        if cm_parse_columns "$raw" "$one"; then return 0; fi
    done
}
