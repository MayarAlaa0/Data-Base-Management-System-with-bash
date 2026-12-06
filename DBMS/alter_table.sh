#!/bin/bash

at_new_name=""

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

at_meta_text() {
    local i key
    for (( i = 0; i < ${#n_names[@]}; i++ )); do
        if (( i + 1 == n_pk )); then key="yes"; else key="no"; fi
        echo "${n_names[i]}:${n_types[i]}:$key"
    done
}

at_rows_text() {
    local line
    for line in "${new_rows[@]}"; do
        printf '%s\n' "$line"
    done
}

at_check_new() {
    local -a col_names=() col_types=()
    local pk_index=0 has_pk=0

    load_table_meta "$1" || return 1
    check_records "$2"
}

at_save() {
    local with_data="$1" ok=1 restored=1 check_rows="rows"
    local dir="$DB_ROOT/$current_db"
    local meta="$dir/$selected_table.meta"
    local data="$dir/$selected_table.data"
    local tmp_meta="$dir/.$selected_table.meta.tmp"
    local tmp_data="$dir/.$selected_table.data.tmp"
    local bak_meta="$dir/.$selected_table.meta.bak"
    local bak_data="$dir/.$selected_table.data.bak"
    local -a rows pk_values

    check_database || return 1

    load_valid_records || return 1
    if (( with_data == 1 )); then check_rows="new_rows"; fi

    rm -f -- "$tmp_meta" "$tmp_data" "$bak_meta" "$bak_data" 2>/dev/null
    at_meta_text > "$tmp_meta" 2>/dev/null || ok=0
    if (( ok == 1 && with_data == 1 )); then
        at_rows_text > "$tmp_data" 2>/dev/null || ok=0
    fi

    if (( ok == 1 )) && ! at_check_new "$tmp_meta" "$check_rows"; then
        rm -f -- "$tmp_meta" "$tmp_data" 2>/dev/null
        echo "Error: The new table is not valid. Nothing was changed."
        return 1
    fi

    if (( ok == 1 )); then
        cp -p -- "$meta" "$bak_meta" 2>/dev/null || ok=0
    fi
    if (( ok == 1 && with_data == 1 )); then
        cp -p -- "$data" "$bak_data" 2>/dev/null || ok=0
    fi
    if (( ok == 0 )); then
        rm -f -- "$tmp_meta" "$tmp_data" "$bak_meta" "$bak_data" 2>/dev/null
        echo "Error: Failed to alter table '$selected_table'. Nothing was changed."
        return 1
    fi

    if (( with_data == 1 )); then
        mv -- "$tmp_data" "$data" 2>/dev/null || ok=0
    fi
    if (( ok == 1 )); then
        mv -- "$tmp_meta" "$meta" 2>/dev/null || ok=0
    fi

    if (( ok == 1 )); then
        rm -f -- "$bak_meta" "$bak_data" 2>/dev/null
        return 0
    fi

    if [[ -f "$bak_data" ]]; then mv -f -- "$bak_data" "$data" 2>/dev/null || restored=0; fi
    if [[ -f "$bak_meta" ]]; then mv -f -- "$bak_meta" "$meta" 2>/dev/null || restored=0; fi
    rm -f -- "$tmp_meta" "$tmp_data" 2>/dev/null
    if (( restored == 1 )); then
        echo "Error: Failed to alter table '$selected_table'. The original files were restored."
    else
        echo "Error: Failed to alter table '$selected_table', and the original files could not be fully restored."
        echo "       Backup files (.bak) may still be in '$dir'. Check the table before using it."
    fi
    return 1
}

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
        p=1
    else
        until read_menu_choice $((count + 1)) "Position of the new column [1-$((count + 1))] ($((count + 1)) = last): "; do :; done
        p="$choice"
    fi

    load_valid_records || return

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
        n_pk=0
    elif (( pk_index > 0 && p <= pk_index )); then
        n_pk=$((pk_index + 1))
    else
        n_pk=$pk_index
    fi

    new_rows=()
    for (( r = 0; r < ${#rows[@]}; r++ )); do
        cm_split_record "${rows[r]}"
        line=""
        for (( i = 0; i <= count; i++ )); do
            if (( i == p - 1 )); then
                line+=":"
            fi
            if (( i < count )); then
                line+=":${REC[i]}"
            fi
        done
        new_rows+=("${line:1}")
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

    load_valid_records || return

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
        n_pk=$((pk_index - 1))
    fi

    new_rows=()
    for (( r = 0; r < ${#rows[@]}; r++ )); do
        cm_split_record "${rows[r]}"
        line=""
        for (( i = 0; i < ${#col_names[@]}; i++ )); do
            if (( i != idx )); then
                line+=":${REC[i]}"
            fi
        done
        new_rows+=("${line:1}")
    done

    echo
    echo "Column '$name' and all its values (${#rows[@]} record(s)) will be deleted. This cannot be undone."
    cm_ask_yes_no "Drop column '$name'?" || { echo "Cancelled. Nothing was changed."; return; }

    at_save 1 && echo "Done: Column '$name' dropped from table '$selected_table'."
}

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

    load_valid_records || return

    if [[ "$new_type" == "integer" ]]; then
        for (( r = 0; r < ${#rows[@]}; r++ )); do
            cm_split_record "${rows[r]}"
            v="${REC[idx]}"
            if [[ -z "$v" ]]; then continue; fi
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

    n_names=("${col_names[@]}")
    n_types=("${col_types[@]}")
    n_types[idx]="$new_type"
    n_pk=$pk_index

    cm_ask_yes_no "Change '$name' from $old_type to $new_type?" || { echo "Cancelled. Nothing was changed."; return; }

    at_save 0 && echo "Done: Column '$name' is now $new_type."
}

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

    load_valid_records || return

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

at_rename_table() {
    local new old="$selected_table"
    local dir="$DB_ROOT/$current_db"
    local -a rows pk_values

    echo
    echo "--- Rename Table ---"
    while true; do
        IFS= read -r -p "Enter new name for table '$old': " new || { echo; exit 0; }
        validate_name "$new" "Table" || continue
        if [[ "$new" == "$old" ]]; then
            echo "Error: The new name is the same as the old one."; continue
        fi
        if [[ "${new,,}" != "${old,,}" ]]; then
            table_name_is_free "$new" || continue
        fi
        break
    done

    cm_ask_yes_no "Rename table '$old' to '$new'?" || { echo "Cancelled. Nothing was changed."; return; }

    check_database || return
    load_valid_records || return

    if ! mv -- "$dir/$old.data" "$dir/$new.data" 2>/dev/null; then
        echo "Error: Failed to rename table '$old'. Nothing was changed."
        return
    fi

    if mv -- "$dir/$old.meta" "$dir/$new.meta" 2>/dev/null; then
        selected_table="$new"
        echo "Done: Table '$old' renamed to '$new'."
        return
    fi

    if mv -- "$dir/$new.data" "$dir/$old.data" 2>/dev/null; then
        echo "Error: Failed to rename table '$old'. Nothing was changed."
    else
        echo "Error: Failed to rename table '$old', and the data file could not be moved back."
        echo "       The files may now be named '$new.data' and '$old.meta'. Check the database folder."
    fi
}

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

        if [[ -f "$meta" ]] && ! grep -q '[^[:space:]]' "$meta"; then
            col_names=(); col_types=(); pk_index=0; has_pk=0
        else
            load_table_meta "$meta" || return
        fi
        if [[ ! -f "$data_file" ]]; then
            echo "Error: The data file of table '$selected_table' (.data) is missing."; return
        fi

        load_valid_records || return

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
