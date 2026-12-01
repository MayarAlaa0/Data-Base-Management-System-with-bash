#!/bin/bash
# ==========================================================
#  Table operations for the connected database
#  This file is loaded by main.sh with "source", so it can use:
#    DB_ROOT, current_db, read_menu_choice, validate_name,
#    ensure_permission, MAX_NAME_LEN
#
#  A table is two files inside its database folder:
#    <table>.meta   one line per column ->  name:type:primary_key(yes/no)
#    <table>.data   the rows (empty until Insert)
#  Any error prints a message and goes back to the Database Menu.
# ==========================================================


MAX_COLUMNS=1017       # same as MySQL (InnoDB)


# ---------- 1) Create Table ----------

# $1 = table name
# Returns 0 if the name is free, or prints an error and returns 1
table_name_is_free() {
    local table="$1" existing

    # letter case is ignored
    existing=$(find "$DB_ROOT/$current_db" -mindepth 1 -maxdepth 1 \
               \( -iname "$table.meta" -o -iname "$table.data" \) -printf '%f\n' | head -n 1)
    existing="${existing%.*}"

    if [[ -z "$existing" ]]; then
        return 0
    elif [[ "$existing" == "$table" ]]; then
        echo "Error: Table '$table' already exists."
    else
        echo "Error: A table named '$existing' already exists (names are not case-sensitive)."
    fi
    return 1
}

# The database folder must still exist and be usable
check_database() {
    ensure_permission "$DB_ROOT" rx || return 1
    if [[ ! -d "$DB_ROOT/$current_db" ]]; then
        echo "Error: Database '$current_db' no longer exists."; return 1
    fi
    ensure_permission "$DB_ROOT/$current_db" rwx
}

# $1 = table name, $2 = content of the .meta file
# Writes temporary files first, so a failure leaves nothing half-created
save_table() {
    local table="$1" content="$2"
    local path="$DB_ROOT/$current_db/$table"
    local tmp_meta="$DB_ROOT/$current_db/.$table.meta.tmp"
    local tmp_data="$DB_ROOT/$current_db/.$table.data.tmp"

    if { printf '%s' "$content" > "$tmp_meta" &&
         : > "$tmp_data" &&
         mv -- "$tmp_data" "$path.data" &&
         mv -- "$tmp_meta" "$path.meta"; } 2>/dev/null; then
        return 0
    fi

    # something failed: remove whatever was made
    rm -f -- "$tmp_meta" "$tmp_data" "$path.data" "$path.meta" 2>/dev/null
    return 1
}

create_table() {
    local table column type count i key content=""
    local -a names=() types=()
    local -A used=()            # column names already taken (lower case)

    echo
    echo "=== Create Table ==="
    check_database || return

    echo "Rules: English letters, numbers and '_' only, must start with a letter,"
    echo "       max $MAX_NAME_LEN characters, no spaces, no duplicates, no MySQL reserved keywords."
    echo

    # table name
    IFS= read -r -p "Enter table name: " table || { echo; exit 0; }
    validate_name "$table" "Table" || return
    table_name_is_free "$table" || return

    # number of columns
    read_menu_choice "$MAX_COLUMNS" "Enter number of columns [1-$MAX_COLUMNS]: " || return
    count="$choice"

    # name and datatype of every column
    for (( i = 0; i < count; i++ )); do
        echo
        echo "--- Column $((i + 1)) of $count ---"

        # ask again until the column name is valid and not a duplicate
        while true; do
            IFS= read -r -p "Enter column name: " column || { echo; exit 0; }
            validate_name "$column" "Column" || continue
            if [[ -n "${used[${column,,}]}" ]]; then
                echo "Error: Column '$column' is duplicated (names are not case-sensitive)."
                continue
            fi
            break
        done

        # ask again until the datatype choice is valid
        while true; do
            echo "  1) integer   2) string"
            read_menu_choice 2 "Choose datatype [1-2]: " && break
        done
        case "$choice" in
            1) type="integer" ;;
            2) type="string" ;;
        esac

        used[${column,,}]=1
        names+=("$column")
        types+=("$type")
    done

    # primary key (exactly one column)
    echo
    echo "Columns:"
    for (( i = 0; i < count; i++ )); do
        echo "  $((i + 1))) ${names[i]} (${types[i]})"
    done
    read_menu_choice "$count" "Choose the primary key column [1-$count]: " || return

    for (( i = 0; i < count; i++ )); do
        key="no"
        (( i + 1 == choice )) && key="yes"
        content+="${names[i]}:${types[i]}:$key"$'\n'
    done

    # check again: things may have changed while the user was typing
    check_database || return
    table_name_is_free "$table" || return

    if save_table "$table" "$content"; then
        echo "Done: Table '$table' created."
    else
        echo "Error: Failed to create table '$table'."
    fi
}


# ---------- Database Menu ----------
show_database_menu() {
    echo
    echo "====== Database: $current_db ======"
    echo "  1) Create Table"
    echo "  2) List Tables"
    echo "  3) Drop Table"
    echo "  4) Insert into Table"
    echo "  5) Select From Table"
    echo "  6) Delete From Table"
    echo "  7) Update Table"
    echo "  8) Back to Main Menu"
    echo "=============================="
}

# Runs the Database Menu until the user picks "Back to Main Menu"
database_menu() {
    # never show this menu without a valid connection
    if [[ -z "$current_db" || ! -d "$DB_ROOT/$current_db" ]]; then
        echo "Error: Not connected to a valid database."; return
    fi

    while true; do
        show_database_menu
        read_menu_choice 8 || continue      # invalid input -> show the menu again

        case "$choice" in
            1) create_table ;;
            2) echo "'List Tables' is not implemented yet." ;;
            3) echo "'Drop Table' is not implemented yet." ;;
            4) echo "'Insert into Table' is not implemented yet." ;;
            5) echo "'Select From Table' is not implemented yet." ;;
            6) echo "'Delete From Table' is not implemented yet." ;;
            7) echo "'Update Table' is not implemented yet." ;;
            8) echo "Disconnected from '$current_db'."; return ;;
        esac
    done
}
