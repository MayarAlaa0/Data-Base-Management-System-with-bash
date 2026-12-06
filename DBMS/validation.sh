#!/bin/bash

MAX_NAME_LEN=64

LETTERS="ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
DIGITS="0123456789"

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

RESERVED_PADDED=" $(echo $RESERVED) "

validate_name() {
    local name="$1" kind="$2" bad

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

    if (( ${#name} > MAX_NAME_LEN )); then
        echo "Error: $kind name is too long (${#name} characters). Maximum is $MAX_NAME_LEN."; return 1
    fi

    if [[ "$name" =~ ^[$DIGITS]+$ ]]; then
        echo "Error: $kind name cannot be only numbers."; return 1
    elif [[ "$name" =~ ^[$DIGITS] ]]; then
        echo "Error: $kind name cannot start with a number ('${name:0:1}'). Start with a letter."; return 1
    elif [[ ! "${name:0:1}" =~ ^[$LETTERS]$ ]]; then
        echo "Error: $kind name cannot start with '${name:0:1}'. Start with a letter."; return 1
    fi
    if [[ "$name" == *[!${LETTERS}${DIGITS}_]* ]]; then
        bad=$(echo "$name" | grep -o "[^${LETTERS}${DIGITS}_]" | sort -u | sed "s/.*/'&'/" | tr '\n' ' ')
        echo "Error: Invalid character(s): ${bad% }. Only letters, numbers and '_' are allowed."; return 1
    fi

    if [[ "$RESERVED_PADDED" == *" ${name,,} "* ]]; then
        echo "Error: '$name' is a reserved MySQL keyword and cannot be used as a ${kind,,} name."; return 1
    fi

    return 0
}

read_menu_choice() {
    local max="$1" raw
    local min="${3:-1}"
    local prompt="${2:-Enter your choice [$min-$max]: }"
    IFS= read -r -p "$prompt" raw || { echo; exit 0; }

    if [[ -z "$raw" ]]; then
        echo "Error: You didn't enter anything. Type a number from $min to $max."
    elif [[ "$raw" =~ ^[[:space:]]+$ ]]; then
        echo "Error: Input cannot be only spaces. Type a number from $min to $max."
    elif [[ "$raw" =~ [[:space:]] ]]; then
        echo "Error: Input cannot contain spaces. Type a single number from $min to $max."
    elif [[ ! "$raw" =~ ^[$DIGITS]$ ]]; then
        echo "Error: '$raw' is not a valid choice. Enter a single digit from $min to $max."
    elif (( raw < min || raw > max )); then
        echo "Error: '$raw' is out of range. Choose a number between $min and $max."
    else
        choice="$raw"
        return 0
    fi
    return 1
}

MAX_INT_DIGITS=18

validate_value() {
    local value="$1" type="$2" column="$3" digits

    if [[ -z "$value" ]]; then
        echo "Error: Value for '$column' cannot be empty."; return 1
    fi

    case "$type" in
        integer)
            if [[ "$value" =~ ^[[:space:]]+$ ]]; then
                echo "Error: Value for '$column' cannot be only spaces."; return 1
            elif [[ "$value" =~ [[:space:]] ]]; then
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
            if [[ "$value" == *:* ]]; then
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

ORDERED_NAMES=()

sort_names() {
    local n line
    local -a sorted=()

    while IFS= read -r line; do
        sorted+=("${line#*$'\t'}")
    done < <(for n in "${ORDERED_NAMES[@]}"; do printf '%s\t%s\n' "${n,,}" "$n"; done | LC_ALL=C sort)

    ORDERED_NAMES=("${sorted[@]}")
}

print_names() {
    local i
    for i in "${!ORDERED_NAMES[@]}"; do
        printf '%3d) %s\n' "$((i + 1))" "${ORDERED_NAMES[i]}"
    done
}

find_listed_name() {
    local n
    for n in "${ORDERED_NAMES[@]}"; do
        if [[ "${n,,}" == "${1,,}" ]]; then
            printf '%s' "$n"
            return 0
        fi
    done
    return 1
}

picked=""
pick_from_list() {
    local kind="$1" prompt="$2" allow_back="$3" raw found

    while true; do
        IFS= read -r -p "$prompt" raw || { echo; exit 0; }

        if [[ "$allow_back" == "back" && "$raw" == "0" ]]; then
            return 2
        fi

        if [[ "$raw" =~ ^[$DIGITS]+$ ]]; then
            if [[ "$raw" =~ ^0[$DIGITS]+$ ]]; then
                echo "Error: '$raw' has leading zeros. Type the number plainly (e.g. 1)."
            elif (( ${#raw} > 10 )) || (( 10#$raw < 1 || 10#$raw > ${#ORDERED_NAMES[@]} )); then
                echo "Error: '$raw' is not in the list. Choose a number between 1 and ${#ORDERED_NAMES[@]}."
            else
                picked="${ORDERED_NAMES[10#$raw - 1]}"
                return 0
            fi
            continue
        fi

        validate_name "$raw" "$kind" || continue
        if found=$(find_listed_name "$raw"); then
            picked="$found"
            return 0
        fi
        echo "Error: ${kind} '$raw' does not exist."
    done
}
