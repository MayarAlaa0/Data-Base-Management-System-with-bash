#!/bin/bash
# ==========================================================
#  Alter Table  -  Database Menu option 8   (loaded by main.sh with "source")
#  Uses: DB_ROOT, current_db, MAX_COLUMNS
#        validate_name, validate_value, read_menu_choice, ensure_permission  (validation.sh)
<<<<<<< HEAD
#        check_database, select_table, load_table_meta, table_name_is_free,
#        selected_table, col_names, col_types, pk_index                      (tables.sh)
=======
#        check_database_writable, select_table, load_table_meta, table_name_is_free,
#        load_valid_records, check_records,
#        selected_table, col_names, col_types, pk_index, has_pk              (tables.sh)
>>>>>>> e06becb (modified primary key to be optional and gui enhancing)
#        cm_split_record, cm_ask_yes_no, cm_show_structure,
#        cm_load_records, cm_choose_columns                                  (common.sh)
#
#  What it can do (like MySQL ALTER TABLE):
#    1) Add Column            (at any position, old records get NULL)
#    2) Drop Column           (not the primary key)
#    3) Rename Column
#    4) Change Column Datatype  (integer <-> string, existing data is checked first)
#    5) Change Primary Key    (also gives a key to a table that has none;
#                              the new column must have no NULL and no duplicates)
#    6) Rename Table
#
#  The primary key is optional: a table without one (has_pk=0, pk_index=0) can be
#  altered like any other. n_pk = 0 means "the new structure has no primary key".
#  A table whose .meta file is empty (no columns yet) can be altered too:
#  Add Column makes its first column (it is not a primary key; use option 5 for that).
#
#  Every change is built in memory first, then written to temporary files and
#  moved over the originals. The originals are only replaced after the
#  temporary files were written successfully.
#
#  Shared variables (declared "local" in alter_table or in the operation):
#    data_file, rows, pk_values, REC, columns   used by the functions of common.sh
#    n_names, n_types, n_pk   the NEW structure (used by at_meta_text / at_save)
#    new_rows                 the NEW data lines (used by at_rows_text / at_save)
# ==========================================================

at_new_name=""


# Asks for a NEW column name until it is valid and not used by another column.
# $1 = the question, $2 = position (0-based) of a column allowed to keep its own
# name (for rename), or -1. The result goes into at_new_name.
at_ask_new_name() {
    local prompt="$1" skip="$2" i taken name

    while true; do
        IFS= read -r -p "$prompt" name || { echo; exit 0; }
        validate_name "$name" "Column" || continue
        taken=0
        for (( i = 0; i < ${#col_names[@]}; i++ )); do
            if (( i != skip )) && [[ "${col_names[i],,}" == "${name,,}" ]]; then
                taken=1
            fi
        done
        if (( taken == 1 )); then
            echo "Error: Column '$name' already exists (names are not case-sensitive)."
            continue
        fi
        at_new_name="$name"
        return 0
    done
}


# Prints the text of the new .meta file (from n_names, n_types and n_pk).
# n_pk = 0 -> every column gets "no" (a table without a primary key).
at_meta_text() {
    local i key
    for (( i = 0; i < ${#n_names[@]}; i++ )); do
        if (( i + 1 == n_pk )); then key="yes"; else key="no"; fi
        echo "${n_names[i]}:${n_types[i]}:$key"
    done
}


# Prints the new data lines (new_rows), one per line. Prints nothing if there are no rows.
at_rows_text() {
    local line
    for line in "${new_rows[@]}"; do
        printf '%s\n' "$line"            # not echo: a line like "-n" would be lost
    done
}


<<<<<<< HEAD
=======
# $1 = path of the NEW .meta file, $2 = name of the array with the data lines to check.
# Returns 0 if the new .meta is a valid table definition and every line fits it.
# The locals hide the structure of the table in use, so nothing of it is changed.
at_check_new() {
    local -a col_names=() col_types=()
    local pk_index=0 has_pk=0

    load_table_meta "$1" || return 1
    check_records "$2"
}


>>>>>>> e06becb (modified primary key to be optional and gui enhancing)
# Saves the new structure (n_names, n_types, n_pk) and, if $1 = 1, the new records (new_rows).
# Step 1: write the new content to temporary files (the originals are not touched).
# Step 2: move the temporary files over the originals.
# Returns 0 on success, 1 on failure (after an error message).
at_save() {
    local with_data="$1" ok=1
    local dir="$DB_ROOT/$current_db"
    local meta="$dir/$selected_table.meta"
    local data="$dir/$selected_table.data"
    local tmp_meta="$dir/.$selected_table.meta.tmp"
    local tmp_data="$dir/.$selected_table.data.tmp"

    check_database || return 1

    # 1) write the temporary files (same permissions as the originals)
    if ! at_meta_text > "$tmp_meta" 2>/dev/null; then
        ok=0
    elif ! chmod --reference="$meta" -- "$tmp_meta" 2>/dev/null; then
        ok=0
    fi

    if (( ok == 1 && with_data == 1 )); then
        if ! at_rows_text > "$tmp_data" 2>/dev/null; then
            ok=0
        elif ! chmod --reference="$data" -- "$tmp_data" 2>/dev/null; then
            ok=0
        fi
    fi

    if (( ok == 0 )); then
        rm -f -- "$tmp_meta" "$tmp_data" 2>/dev/null
        echo "Error: Failed to alter table '$selected_table'. Nothing was changed."
        return 1
    fi

    # 2) replace the originals
    if (( with_data == 1 )); then
        if ! mv -- "$tmp_data" "$data" 2>/dev/null; then ok=0; fi
    fi
    if (( ok == 1 )); then
        if ! mv -- "$tmp_meta" "$meta" 2>/dev/null; then ok=0; fi
    fi

    if (( ok == 0 )); then
        rm -f -- "$tmp_meta" "$tmp_data" 2>/dev/null
        echo "Error: Failed to save table '$selected_table'. Check the table before using it."
        return 1
    fi
    return 0
}


# ---------- 1) Add Column ----------
at_add_column() {
    local count=${#col_names[@]} p type r i line
    local -a n_names n_types new_rows
    local n_pk

    echo
    echo "--- Add Column ---"
    if (( count >= MAX_COLUMNS )); then
        echo "Error: The table already has the maximum of $MAX_COLUMNS columns."; return
    fi

    at_ask_new_name "Enter new column name: " -1 || return

    echo "  1) integer   2) string"
    until read_menu_choice 2 "Choose datatype [1-2]: "; do :; done
    if [[ "$choice" == "1" ]]; then type="integer"; else type="string"; fi

    if (( count == 0 )); then
        p=1                                   # the first column of the table
    else
        until read_menu_choice $((count + 1)) "Position of the new column [1-$((count + 1))] ($((count + 1)) = last): "; do :; done
        p="$choice"
    fi

    cm_load_records || return

    # the new structure: the old columns with the new one put at position p
    n_names=()
    n_types=()
    for (( i = 0; i <= count; i++ )); do
        if (( i == p - 1 )); then
            n_names+=("$at_new_name")
            n_types+=("$type")
        fi
        if (( i < count )); then
            n_names+=("${col_names[i]}")
            n_types+=("${col_types[i]}")
        fi
    done

    if (( count == 0 )); then
        n_pk=0                                # the primary key is optional: none (see Change Primary Key)
    elif (( pk_index > 0 && p <= pk_index )); then
        n_pk=$((pk_index + 1))                # the key moved one place to the right
    else
        n_pk=$pk_index                        # 0 stays 0 (no primary key)
    fi

    # old records get NULL (empty) in the new column
    new_rows=()
    for (( r = 0; r < ${#rows[@]}; r++ )); do
        cm_split_record "${rows[r]}"
        line=""
        for (( i = 0; i <= count; i++ )); do
            if (( i == p - 1 )); then
                line+=":"                     # the new empty value
            fi
            if (( i < count )); then
                line+=":${REC[i]}"
            fi
        done
        new_rows+=("${line:1}")               # remove the first ':'
    done

    echo
    if (( count == 0 )); then
        echo "Add column '$at_new_name' ($type) as the first column of the table."
    else
        echo "Add column '$at_new_name' ($type) at position $p. ${#rows[@]} existing record(s) will get NULL."
    fi
    cm_ask_yes_no "Apply this change?" || { echo "Cancelled. Nothing was changed."; return; }

    at_save 1 && echo "Done: Column '$at_new_name' added to table '$selected_table'."
}


# ---------- 2) Drop Column ----------
at_drop_column() {
    local r i idx name line
    local -a n_names n_types new_rows
    local n_pk

    echo
    echo "--- Drop Column ---"
    if (( ${#col_names[@]} <= 1 )); then
        echo "Error: A table must keep at least one column."; return
    fi

    cm_choose_columns one || return
    idx="${columns[0]}"
    name="${col_names[idx]}"

    if (( idx + 1 == pk_index )); then
        echo "Error: '$name' is the primary key and cannot be dropped. Change the primary key first (option 5)."
        return
    fi

    cm_load_records || return

    # the new structure: every column except the dropped one
    n_names=()
    n_types=()
    for (( i = 0; i < ${#col_names[@]}; i++ )); do
        if (( i != idx )); then
            n_names+=("${col_names[i]}")
            n_types+=("${col_types[i]}")
        fi
    done

    n_pk=$pk_index
    if (( pk_index > 0 && idx + 1 < pk_index )); then
        n_pk=$((pk_index - 1))                # the key moved one place to the left
    fi

    # every record without the value of the dropped column
    new_rows=()
    for (( r = 0; r < ${#rows[@]}; r++ )); do
        cm_split_record "${rows[r]}"
        line=""
        for (( i = 0; i < ${#col_names[@]}; i++ )); do
            if (( i != idx )); then
                line+=":${REC[i]}"
            fi
        done
        new_rows+=("${line:1}")               # remove the first ':'
    done

    echo
    echo "Column '$name' and all its values (${#rows[@]} record(s)) will be deleted. This cannot be undone."
    cm_ask_yes_no "Drop column '$name'?" || { echo "Cancelled. Nothing was changed."; return; }

    at_save 1 && echo "Done: Column '$name' dropped from table '$selected_table'."
}


# ---------- 3) Rename Column ----------
at_rename_column() {
    local idx old
    local -a n_names n_types
    local n_pk

    echo
    echo "--- Rename Column ---"
    cm_choose_columns one || return
    idx="${columns[0]}"
    old="${col_names[idx]}"

    at_ask_new_name "Enter new name for '$old': " "$idx" || return

    if [[ "$at_new_name" == "$old" ]]; then
        echo "The new name is the same as the old one. Nothing was changed."; return
    fi

    n_names=("${col_names[@]}")
    n_names[idx]="$at_new_name"
    n_types=("${col_types[@]}")
    n_pk=$pk_index

    cm_ask_yes_no "Rename column '$old' to '$at_new_name'?" || { echo "Cancelled. Nothing was changed."; return; }

    at_save 0 && echo "Done: Column '$old' renamed to '$at_new_name'."
}


# ---------- 4) Change Column Datatype ----------
at_change_type() {
    local idx old_type new_type name r v bad=0 shown=0
    local -a n_names n_types
    local n_pk

    echo
    echo "--- Change Column Datatype ---"
    cm_choose_columns one || return
    idx="${columns[0]}"
    name="${col_names[idx]}"
    old_type="${col_types[idx]}"

    if [[ "$old_type" == "integer" ]]; then new_type="string"; else new_type="integer"; fi
    echo "Column '$name' is $old_type. It will become $new_type."

    cm_load_records || return

    # string -> integer: every existing value must be a valid integer
    if [[ "$new_type" == "integer" ]]; then
        for (( r = 0; r < ${#rows[@]}; r++ )); do
            cm_split_record "${rows[r]}"
            v="${REC[idx]}"
            if [[ -z "$v" ]]; then continue; fi           # NULL is always fine
            if ! validate_value "$v" "integer" "$name" > /dev/null; then
                bad=$((bad + 1))
                if (( shown < 5 )); then
                    echo "  Row $((r + 1)): '$v' is not a valid integer."
                    shown=$((shown + 1))
                fi
            fi
        done
        if (( bad > 0 )); then
            echo "Error: $bad value(s) in '$name' cannot be converted to integer. Fix them with Update Table first."
            return
        fi
    fi

    # only the .meta changes: the values in .data stay the same text
    n_names=("${col_names[@]}")
    n_types=("${col_types[@]}")
    n_types[idx]="$new_type"
    n_pk=$pk_index

    cm_ask_yes_no "Change '$name' from $old_type to $new_type?" || { echo "Cancelled. Nothing was changed."; return; }

    at_save 0 && echo "Done: Column '$name' is now $new_type."
}


# ---------- 5) Change Primary Key ----------
# Also used to give a primary key to a table that has none (has_pk=0).
at_change_pk() {
    local idx name r j v q
    local -a values n_names n_types
    local n_pk

    echo
    echo "--- Change Primary Key ---"
    if (( has_pk )); then
        echo "Current primary key: ${col_names[pk_index - 1]}"
    else
        echo "This table has no primary key. The column you choose will become the primary key."
    fi
    cm_choose_columns one || return
    idx="${columns[0]}"
    name="${col_names[idx]}"

    if (( idx + 1 == pk_index )); then
        echo "'$name' is already the primary key. Nothing was changed."; return
    fi

    cm_load_records || return

    # the new key: no NULL, no duplicates.
    # values[j] = the value of row j+1, compared with every row before it.
    values=()
    for (( r = 0; r < ${#rows[@]}; r++ )); do
        cm_split_record "${rows[r]}"
        v="${REC[idx]}"
        if [[ -z "$v" ]]; then
            echo "Error: Row $((r + 1)) has NULL in '$name'. A primary key cannot have NULL values."
            return
        fi
        for (( j = 0; j < r; j++ )); do
            if [[ "${values[j]}" == "$v" ]]; then
                echo "Error: The value '$v' is repeated in '$name' (rows $((j + 1)) and $((r + 1))). A primary key must be unique."
                return
            fi
        done
        values+=("$v")
    done

    n_names=("${col_names[@]}")
    n_types=("${col_types[@]}")
    n_pk=$((idx + 1))

    if (( has_pk )); then
        q="Make '$name' the primary key (instead of '${col_names[pk_index - 1]}')?"
    else
        q="Make '$name' the primary key?"
    fi
    cm_ask_yes_no "$q" || { echo "Cancelled. Nothing was changed."; return; }

    at_save 0 && echo "Done: '$name' is now the primary key of '$selected_table'."
}


# ---------- 6) Rename Table ----------
at_rename_table() {
    local new old="$selected_table"
    local dir="$DB_ROOT/$current_db"

    echo
    echo "--- Rename Table ---"
    while true; do
        IFS= read -r -p "Enter new name for table '$old': " new || { echo; exit 0; }
        validate_name "$new" "Table" || continue
        if [[ "$new" == "$old" ]]; then
            echo "Error: The new name is the same as the old one."; continue
        fi
        # a change of letter case only (students -> Students) is allowed
        if [[ "${new,,}" != "${old,,}" ]]; then
            table_name_is_free "$new" || continue
        fi
        break
    done

    cm_ask_yes_no "Rename table '$old' to '$new'?" || { echo "Cancelled. Nothing was changed."; return; }

    check_database || return

    if ! mv -- "$dir/$old.data" "$dir/$new.data" 2>/dev/null; then
        echo "Error: Failed to rename table '$old'. Nothing was changed."
        return
    fi

    if mv -- "$dir/$old.meta" "$dir/$new.meta" 2>/dev/null; then
        selected_table="$new"
        echo "Done: Table '$old' renamed to '$new'."
        return
    fi

    # the .meta could not be renamed: give the .data its old name back
    if mv -- "$dir/$new.data" "$dir/$old.data" 2>/dev/null; then
        echo "Error: Failed to rename table '$old'. Nothing was changed."
    else
        echo "Error: Failed to rename table '$old', and the data file could not be moved back."
        echo "       The files may now be named '$new.data' and '$old.meta'. Check the database folder."
    fi
}


# ---------- Alter Table (Database Menu option 8) ----------
alter_table() {
    local meta data_file
    local rows=() pk_values=() REC=() columns=()

    echo
    echo "=== Alter Table ==="
    check_database || return
    select_table || return

    while true; do
        meta="$DB_ROOT/$current_db/$selected_table.meta"
        data_file="$DB_ROOT/$current_db/$selected_table.data"

        # read the structure again each round, so the screen is always up to date.
        # A .meta with no text at all is a table with no columns yet: it is allowed
        # (Add Column can give it its first column).
        if [[ -f "$meta" ]] && ! grep -q '[^[:space:]]' "$meta"; then
            col_names=(); col_types=(); pk_index=0; has_pk=0
        else
            load_table_meta "$meta" || return
        fi
        if [[ ! -f "$data_file" ]]; then
            echo "Error: The data file of table '$selected_table' (.data) is missing."; return
        fi
        ensure_permission "$data_file" rw || return

        cm_show_structure
        echo
        echo "1. Add Column"
        echo "2. Drop Column"
        echo "3. Rename Column"
        echo "4. Change Column Datatype"
        echo "5. Change Primary Key"
        echo "6. Rename Table"
        echo "0. Back"
        read_menu_choice 6 "Enter your choice [0-6]: " 0 || continue

        # a table with no columns can only get a column or a new name
        if (( ${#col_names[@]} == 0 && choice >= 2 && choice <= 5 )); then
            echo "Error: The table has no columns yet. Use option 1 (Add Column) first."
            continue
        fi

        case "$choice" in
            0) return ;;
            1) at_add_column ;;
            2) at_drop_column ;;
            3) at_rename_column ;;
            4) at_change_type ;;
            5) at_change_pk ;;
            6) at_rename_table ;;
        esac
    done
}
