#!/bin/bash
# ==========================================================
#  Shared rules and input checking
#  Loaded by main.sh with "source". Used by databases.sh and tables.sh.
#    validate_name     - naming rules for databases, tables and columns
#    read_menu_choice  - reads and checks a number (menus and choices)
#    ensure_permission - adds a missing permission and tells the user
#    validate_value    - checks a value against a column datatype (integer/string)
# ==========================================================

MAX_NAME_LEN=64

# Listed one by one: ranges like [A-Za-z] may also match letters such as 'é'
LETTERS="ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
DIGITS="0123456789"

# MySQL 8.0 reserved words: not allowed as names
RESERVED="
    accessible add all alter analyze and as asc asensitive before between bigint binary blob
    both by call cascade case change char character check collate column condition constraint
    continue convert create cross cube cume_dist current_date current_time current_timestamp
    current_user cursor database databases day_hour day_microsecond day_minute day_second dec
    decimal declare default delayed delete dense_rank desc describe deterministic distinct
    distinctrow div double drop dual each else elseif empty enclosed escaped except exists
    exit explain false fetch first_value float float4 float8 for force foreign from fulltext
    function generated get grant group grouping groups having high_priority hour_microsecond
    hour_minute hour_second if ignore in index infile inner inout insensitive insert int int1
    int2 int3 int4 int8 integer intersect interval into io_after_gtids io_before_gtids is
    iterate join json_table key keys kill lag last_value lateral lead leading leave left like
    limit linear lines load localtime localtimestamp lock long longblob longtext loop
    low_priority master_bind master_ssl_verify_server_cert match maxvalue mediumblob mediumint
    mediumtext middleint minute_microsecond minute_second mod modifies natural not
    no_write_to_binlog nth_value ntile null numeric of on optimize optimizer_costs option
    optionally or order out outer outfile over partition percent_rank precision primary
    procedure purge range rank read reads read_write real recursive references regexp release
    rename repeat replace require resignal restrict return revoke right rlike row rows
    row_number schema schemas second_microsecond select sensitive separator set show signal
    smallint spatial specific sql sqlexception sqlstate sqlwarning sql_big_result
    sql_calc_found_rows sql_small_result ssl starting stored straight_join system table
    terminated then tinyblob tinyint tinytext to trailing trigger true undo union unique
    unlock unsigned update usage use using utc_date utc_time utc_timestamp values varbinary
    varchar varcharacter varying virtual when where while window with write xor year_month
    zerofill
"


# ---------- Name rules (databases, tables, columns) ----------
# $1 = the name to check
# $2 = what is being named: "Database", "Table" or "Column"
# Returns 0 if valid, or prints an error and returns 1
validate_name() {
    local name="$1" kind="$2" bad

    # spaces and empty input
    if [[ -z "$name" ]]; then
        echo "Error: $kind name cannot be empty."; return 1
    elif [[ "$name" =~ ^[[:space:]]+$ ]]; then
        echo "Error: $kind name cannot be only spaces."; return 1
    elif [[ "$name" =~ ^[[:space:]] ]]; then
        echo "Error: $kind name cannot start with a space."; return 1
    elif [[ "$name" =~ [[:space:]]$ ]]; then
        echo "Error: $kind name cannot end with a space."; return 1
    elif [[ "$name" =~ [[:space:]] ]]; then
        echo "Error: $kind name cannot contain spaces. Use '_' instead (e.g. my_database)."; return 1
    fi

    # length
    if (( ${#name} > MAX_NAME_LEN )); then
        echo "Error: $kind name is too long (${#name} characters). Maximum is $MAX_NAME_LEN."; return 1
    fi

    # first character (must be a letter)
    if [[ "$name" =~ ^[$DIGITS]+$ ]]; then
        echo "Error: $kind name cannot be only numbers."; return 1
    elif [[ "$name" =~ ^[$DIGITS] ]]; then
        echo "Error: $kind name cannot start with a number ('${name:0:1}'). Start with a letter."; return 1
    elif [[ ! "${name:0:1}" =~ ^[$LETTERS]$ ]]; then
        echo "Error: $kind name cannot start with '${name:0:1}'. Start with a letter."; return 1
    fi

    # allowed characters: English letters, numbers, '_' (list every bad character found)
    bad=$(echo "$name" | grep -o "[^${LETTERS}${DIGITS}_]" | sort -u | sed "s/.*/'&'/" | tr '\n' ' ')
    if [[ -n "$bad" ]]; then
        echo "Error: Invalid character(s): ${bad% }. Only English letters, numbers and '_' are allowed."; return 1
    fi

    # reserved MySQL keyword (any letter case)
    if echo $RESERVED | tr ' ' '\n' | grep -qixF -- "$name"; then
        echo "Error: '$name' is a reserved MySQL keyword and cannot be used as a ${kind,,} name."; return 1
    fi

    return 0
}


# ---------- Permissions ----------
# $1 = path, $2 = needed permissions (any of: r w x)
# If one is missing, adds it and tells the user.
# Returns 1 (after printing an error) only if it cannot be added.
ensure_permission() {
    local path="$1" needed="$2" missing="" p i

    for (( i = 0; i < ${#needed}; i++ )); do
        p="${needed:i:1}"
        test "-$p" "$path" || missing+="$p"
    done

    [[ -z "$missing" ]] && return 0

    if chmod "u+$missing" -- "$path" 2>/dev/null; then
        # check again: the permission must really work now
        for (( i = 0; i < ${#missing}; i++ )); do
            test "-${missing:i:1}" "$path" || break
        done
        if (( i == ${#missing} )); then
            echo "Note: Permission was missing, so '$missing' permission was added for you on '$path'."
            return 0
        fi
    fi

    echo "Error: Could not add '$missing' permission on '$path' (you may not be its owner)."
    return 1
}


# Reads a number (1 to $1) into $choice.
# $2 = the question to show (optional, default is the menu question)
# Returns 1 (after printing an error) if the input is invalid.
read_menu_choice() {
    local max="$1" raw
    local prompt="${2:-Enter your choice [1-$max]: }"
    IFS= read -r -p "$prompt" raw || { echo; exit 0; }

    if [[ -z "$raw" ]]; then
        echo "Error: You didn't enter anything. Type a number from 1 to $max."
    elif [[ "$raw" =~ ^[[:space:]]+$ ]]; then
        echo "Error: Input cannot be only spaces. Type a number from 1 to $max."
    elif [[ "$raw" =~ [[:space:]] ]]; then
        echo "Error: Input cannot contain spaces. Type a single number from 1 to $max."
    elif (( ${#raw} > 10 )); then
        echo "Error: Input is too long. Type a single number from 1 to $max."
    elif [[ ! "$raw" =~ ^[$DIGITS]+$ ]]; then
        echo "Error: '$raw' is not a valid choice. Use English digits only (1-$max), no letters or symbols."
    elif [[ "$raw" =~ ^0[$DIGITS]+$ ]]; then
        echo "Error: '$raw' has leading zeros. Type the number plainly (e.g. 1)."
    elif (( raw < 1 || raw > max )); then
        echo "Error: '$raw' is out of range. Choose a number between 1 and $max."
    else
        choice="$raw"
        return 0
    fi
    return 1
}


# ---------- Value rules (data typed into a table) ----------
MAX_INT_DIGITS=18      # longest integer allowed (fits in a 64-bit number)

# $1 = the value to check
# $2 = the column datatype as stored in the .meta file: "integer" or "string"
# $3 = the column name (used in the messages)
# Returns 0 if valid, or prints an error and returns 1
#
# integer: whole numbers only, optional '-' at the start, no leading zeros
# string : any text, spaces inside are fine. Not allowed: empty, only spaces,
#          a space at the start or end, ':' (it separates the fields in the
#          .data file) and control characters such as Tab
validate_value() {
    local value="$1" type="$2" column="$3" digits

    # empty input and only spaces (both datatypes)
    if [[ -z "$value" ]]; then
        echo "Error: Value for '$column' cannot be empty."; return 1
    elif [[ "$value" =~ ^[[:space:]]+$ ]]; then
        echo "Error: Value for '$column' cannot be only spaces."; return 1
    fi

    case "$type" in
        integer)
            if [[ "$value" =~ [[:space:]] ]]; then
                echo "Error: '$column' is an integer column, so the value cannot contain spaces."; return 1
            elif [[ "$value" =~ ^-?[$DIGITS]*\.[$DIGITS]*$ && "$value" =~ [$DIGITS] ]]; then
                echo "Error: '$value' is a decimal number. '$column' is an integer column: whole numbers only."; return 1
            elif [[ ! "$value" =~ ^-?[$DIGITS]+$ ]]; then
                echo "Error: '$value' is not a valid integer for '$column'. Use English digits only, with an optional '-' at the start (no letters, symbols or '+')."; return 1
            elif [[ "$value" =~ ^-?0[$DIGITS]+$ ]]; then
                echo "Error: '$value' has leading zeros. Type the number plainly (e.g. 7)."; return 1
            elif [[ "$value" == "-0" ]]; then
                echo "Error: '-0' is not valid. Type 0."; return 1
            fi
            digits="${value#-}"
            if (( ${#digits} > MAX_INT_DIGITS )); then
                echo "Error: The number is too long (${#digits} digits). Maximum is $MAX_INT_DIGITS digits."; return 1
            fi
            ;;
        string)
            if [[ "$value" =~ ^[[:space:]] ]]; then
                echo "Error: Value for '$column' cannot start with a space."; return 1
            elif [[ "$value" =~ [[:space:]]$ ]]; then
                echo "Error: Value for '$column' cannot end with a space."; return 1
            elif [[ "$value" == *:* ]]; then
                echo "Error: Value for '$column' cannot contain ':' (it separates the fields in the data file)."; return 1
            elif [[ "$value" =~ [[:cntrl:]] ]]; then
                echo "Error: Value for '$column' cannot contain control characters (such as Tab)."; return 1
            fi
            ;;
        *)
            echo "Error: Column '$column' has an unsupported datatype '$type'."; return 1
            ;;
    esac

    return 0
}
