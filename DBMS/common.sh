#!/bin/bash
# ==========================================================
#  Helpers shared by update_rows.sh, alter_table.sh, insert.sh and gui.sh
#  Loaded by main.sh with "source" (add common.sh to the list in main.sh).
#  Uses: DB_ROOT, current_db, DIGITS, selected_table, col_names, col_types, pk_index,
#        READONLY_MODE (tables.sh)
#
#  The functions share variables that the CALLER declares with "local"
#  (in Bash a function can use the local variables of the function that called it):
#    data_file   path of the .data file (set by the caller before load_valid_records)
#    rows        every record line of the table        (filled by load_valid_records, tables.sh)
#    pk_values   the primary key of every record       (filled by load_valid_records, tables.sh)
#    REC         the values of one record              (filled by cm_split_record)
#    columns     chosen column positions, 0 = first   (filled by cm_choose_columns)
#
#  PERMISSIONS (one place for the shared rules):
#    - LOADING a table (load_valid_records, tables.sh) needs READ permission only (files are 444).
#    - REPLACING a file (Update / Delete: cm_save_rows below; Alter: at_save) is done with a
#      temporary file + mv, which needs write+execute on the FOLDER only (check_database_writable,
#      tables.sh). The data file itself is never chmod-ed.
#    - APPENDING (Insert) is the only case that must open the .data file for writing:
#      cm_append_line makes it u+w for the append and sets it back to READONLY_MODE.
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


# $1 = path of a .data file, $2 = the record line to add.
# Adds ONE record at the end of a read-only (444) data file. The file is made
# writable (u+w) only for the append and is set back to READONLY_MODE right
# after, also when the write fails. A failed write is cut back to the old size.
# Returns 0 if the record was written, 1 if not (nothing is left half written).
# Prints a message only if the permissions could not be set back.
cm_append_line() {
    local file="$1" line="$2" old_size written=0

    old_size=$(stat -c %s -- "$file" 2>/dev/null) || return 1
    chmod u+w -- "$file" 2>/dev/null || return 1

    if printf '%s\n' "$line" >> "$file" 2>/dev/null; then
        written=1
    else
        truncate -s "$old_size" -- "$file" 2>/dev/null     # cut the file back to what it was
    fi

    # back to read-only, whether the write worked or not
    if ! chmod "$READONLY_MODE" -- "$file" 2>/dev/null; then
        echo "Warning: Could not set '$file' back to $READONLY_MODE. Check its permissions."
    fi

    (( written == 1 ))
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


# $1 = name of an array with the record lines to save, $2 = a short tag for the temporary
# file name (upd / del). Used by Update and Delete (and the GUI).
# Replaces the .data file with those lines in ONE step: the lines are checked first, written
# to a temporary file, made read-only (READONLY_MODE), then mv replaces the .data file.
# That needs write+execute on the FOLDER only (check_database_writable): the .data file
# itself is never opened for writing or chmod-ed. An empty array gives an empty file.
# If anything fails, the temporary file is removed and the original is untouched.
# Needs: data_file, selected_table (set by the caller), check_records (tables.sh).
cm_save_rows() {
    local -n cm_rows="$1"
    local temp_file="$DB_ROOT/$current_db/.$selected_table.data.$2.tmp"
    local ok=1

    check_database_writable || return 1

    # the new data must be valid (types, primary key empty / repeated) before it is written
    if ! check_records "$1"; then
        echo "Error: The new data is not valid. The original data was not changed."
        return 1
    fi

    rm -f -- "$temp_file" 2>/dev/null                  # a leftover of an earlier failure

    if (( ${#cm_rows[@]} > 0 )); then
        printf '%s\n' "${cm_rows[@]}" > "$temp_file" 2>/dev/null || ok=0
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
