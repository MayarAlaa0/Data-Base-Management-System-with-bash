#!/bin/bash
# ==========================================================
#  Insert Into Table  -  Database Menu option 4
#  This file is loaded by main.sh with "source". It uses:
#    DB_ROOT, current_db, DIGITS, validate_value, ensure_permission  (validation.sh)
#    check_database, select_table, load_table_meta, selected_table,
#    col_names, col_types, pk_index                                  (tables.sh)
#
#  Records are added at the end of <table>.data, values separated by ':'.
#  An empty value = NULL (asked first, never allowed in the primary key).
#  Any error prints a message and goes back to the Database Menu.
# ==========================================================


# $1 = path of the .data file, $2 = primary key column number, $3 = the value
# Exit status: 0 = a record already has this value in that column
#              1 = no record has it (also when the file is empty)
#              2 = the file could not be read
# The value goes in through the environment (not -v) so awk does not change
# backslashes, and it is compared as text, so "1" and "1.0" are different.
pk_exists() {
    PK_VALUE="$3" awk -F':' -v col="$2" '
        ($col "") == ENVIRON["PK_VALUE"] { found = 1; exit }
        END { exit (found ? 0 : 1) }
    ' "$1"
}

# Tells the user the result of pk_exists. $1 = its exit status, $2 = the value.
# Returns 0 if the value is free to use, 1 if it is taken or the check failed.
report_pk_check() {
    case "$1" in
        0) echo "Error: Primary key value '$2' already exists in table '$selected_table'. Enter a different value."; return 1 ;;
        1) return 0 ;;
        *) echo "Error: Could not read the data file of '$selected_table' to check the primary key."; return 1 ;;
    esac
}

insert_into_table() {
    local meta data i count value line rc old_size answer set_null
    local -a values=()

    echo
    echo "=== Insert Into Table ==="
    check_database || return
    select_table || return

    meta="$DB_ROOT/$current_db/$selected_table.meta"
    data="$DB_ROOT/$current_db/$selected_table.data"

    # the table must be complete and healthy before anything is asked
    load_table_meta "$meta" || return
    if [[ ! -f "$data" ]]; then
        echo "Error: The data file of table '$selected_table' (.data) is missing."; return
    fi
    ensure_permission "$data" rw || return
    if [[ -s "$data" && -n "$(tail -c 1 "$data")" ]]; then
        echo "Error: The data file of '$selected_table' is damaged (the last record has no line ending)."; return
    fi

    count="${#col_names[@]}"
    echo
    echo "Table '$selected_table' has $count column(s). Enter a value for each one."
    echo "Rules: integer = whole number (e.g. 15, -3); string = text, no ':' and no space at the start or end."
    echo "       Empty value = NULL (allowed in every column except the primary key)."

    # one record per round: repeat until the user answers "n"
    while true; do
        values=()

        # ask for every column, again and again until the value is valid
        # (nothing is written to the file in this loop)
        echo
        for (( i = 0; i < count; i++ )); do
            while true; do
                if (( i + 1 == pk_index )); then
                    IFS= read -r -p "Enter ${col_names[i]} (${col_types[i]}, primary key): " value || { echo; exit 0; }
                else
                    IFS= read -r -p "Enter ${col_names[i]} (${col_types[i]}): " value || { echo; exit 0; }
                fi

                # empty value: NULL is allowed in every column except the primary key
                if [[ -z "$value" ]]; then
                    if (( i + 1 == pk_index )); then
                        echo "Error: The primary key cannot be empty or NULL."; continue
                    fi
                    echo "The value is empty."
                    while true; do
                        IFS= read -r -p "Do you want to set this column to NULL? (y/yes or n/no): " answer || { echo; exit 0; }
                        case "${answer,,}" in
                            y|yes) set_null="yes"; break ;;
                            n|no)  set_null="no"; break ;;
                            "")    echo "Error: You didn't answer. Type y/yes or n/no." ;;
                            *)     echo "Error: '$answer' is not a valid answer. Type y/yes or n/no." ;;
                        esac
                    done
                    if [[ "$set_null" == "yes" ]]; then break; fi     # the value stays empty = NULL
                    continue
                fi

                # the word NULL typed as a value: say clearly what the user can do
                if [[ "${value^^}" == "NULL" ]]; then
                    if [[ "${col_types[i]}" == "integer" ]]; then
                        echo "Error: '$value' is not an integer. To store a real NULL, leave the value empty and answer yes to the NULL question."
                        continue
                    fi
                    echo "Note: '$value' will be stored as the TEXT '$value', not as NULL. For a real NULL, leave the value empty."
                fi

                validate_value "$value" "${col_types[i]}" "${col_names[i]}" || continue

                if (( i + 1 == pk_index )); then
                    pk_exists "$data" "$pk_index" "$value"; rc=$?
                    report_pk_check "$rc" "$value" || continue
                fi
                break
            done
            values+=("$value")
        done

        # the record must have exactly one value for every column
        if (( ${#values[@]} != count )); then
            echo "Error: Expected $count values but got ${#values[@]}. Nothing was inserted."; return
        fi

        # check again: things may have changed while the user was typing
        check_database || return
        if [[ ! -f "$data" ]]; then
            echo "Error: The data file of table '$selected_table' (.data) is missing. Nothing was inserted."; return
        fi
        ensure_permission "$data" rw || return
        pk_exists "$data" "$pk_index" "${values[pk_index - 1]}"; rc=$?
        report_pk_check "$rc" "${values[pk_index - 1]}" || { echo "Nothing was inserted."; return; }

        # write the whole record in one step (values joined with ':')
        line=$(IFS=:; printf '%s' "${values[*]}")
        old_size=$(stat -c %s -- "$data")
        if printf '%s\n' "$line" >> "$data" 2>/dev/null; then
            echo "Done: Record inserted into table '$selected_table'."
        else
            # the write failed: cut the file back to what it was
            truncate -s "$old_size" -- "$data" 2>/dev/null
            echo "Error: Failed to write to '$selected_table'. Nothing was inserted."; return
        fi

        # ask again until the answer is y/yes or n/no
        while true; do
            IFS= read -r -p "Add another record? (y/yes or n/no): " answer || { echo; exit 0; }
            case "${answer,,}" in
                y|yes) break ;;
                n|no)  return ;;
                "")    echo "Error: You didn't answer. Type y/yes or n/no." ;;
                *)     echo "Error: '$answer' is not a valid answer. Type y/yes or n/no." ;;
            esac
        done
    done
}
