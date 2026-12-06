#!/bin/bash
# ==========================================================
#  Bash DBMS - Zenity GUI          START HERE:  bash gui.sh
#
#  A graphical front end for the same backend as main.sh. It loads the same
#  files with "source" and reuses their non-interactive functions
#  (validate_name, validate_value, load_table_meta, load_tables, pk_exists,
#   wh_row_matches, run_select_query, dr_split_rows, dr_save_rows,
#   ur_pk_taken, ur_save_record, at_save, save_table ...).
#  Only the parts that ask questions in the terminal (read -p) are replaced
#  by zenity dialogs. The storage format (.meta / .data) is not changed.
#
#  gz_call runs a backend function in the CURRENT shell (so it can set
#  variables) and keeps what it prints in $GZ_MSG, which is shown in a dialog.
#  Every dialog that is cancelled (Cancel / Esc / window closed) = go back.
#
#  File permissions are NOT managed by the program: the normal Linux
#  permissions of the current user (umask) apply.
#
#  Needs: bash 4.4+, zenity, a graphical session (DISPLAY / WAYLAND_DISPLAY).
# ==========================================================

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
DB_ROOT="$SCRIPT_DIR/databases"

current_db=""
choice=""

# ---------- Requirements ----------
if ! command -v zenity > /dev/null 2>&1; then
    echo "Error: zenity is not installed. Install it first (e.g. sudo apt install zenity)." >&2
    exit 1
fi
if [[ -z "$DISPLAY" && -z "$WAYLAND_DISPLAY" ]]; then
    echo "Error: no graphical session found (DISPLAY is empty). Run gui.sh from a desktop session." >&2
    exit 1
fi

# ---------- Load the backend (same files and checks as main.sh) ----------
for file in validation.sh common.sh databases.sh tables.sh insert.sh list_drop.sh where.sh update_rows.sh select.sh alter_table.sh delete_rows.sh; do
    path="$SCRIPT_DIR/$file"
    [[ -f "$path" ]] || { echo "Error: $file not found next to gui.sh." >&2; exit 1; }
    source "$path" || { echo "Error: Failed to load $file." >&2; exit 1; }
done

if [[ ! -d "$DB_ROOT" ]]; then
    mkdir -p "$DB_ROOT" || { echo "Error: Failed to create '$DB_ROOT'." >&2; exit 1; }
fi

GZ_TMP="$(mktemp)" || exit 1
GZ_THEME_DIR=""
trap 'rm -f "$GZ_TMP"; [[ -n "$GZ_THEME_DIR" ]] && rm -rf -- "$GZ_THEME_DIR"' EXIT
trap 'exit 0' INT TERM

# ---------- Background picture of the menus ----------
# zenity has no option for a background, but GTK reads a style file (gtk.css)
# from $XDG_CONFIG_HOME. We make a private config folder with a gtk.css that
# puts menu_bg.png in the top-right corner, and give it ONLY to the menu
# windows (see gz_menu). Other apps and the other dialogs are not touched.
# No menu_bg.png next to gui.sh = menus without a picture, nothing else changes.
if [[ -r "$SCRIPT_DIR/menu_bg.png" ]] && GZ_THEME_DIR="$(mktemp -d)"; then
    mkdir -p "$GZ_THEME_DIR/gtk-4.0" "$GZ_THEME_DIR/gtk-3.0"
    cp -- "$SCRIPT_DIR/menu_bg.png" "$GZ_THEME_DIR/menu_bg.png"
    for v in gtk-4.0 gtk-3.0; do
        cat > "$GZ_THEME_DIR/$v/gtk.css" <<'CSS'
/* the whole window is white; menu_bg.png is the logo in the top-left corner
   (the space from the edges is part of the picture) */
window, window.background, dialog {
    background-color: #ffffff;
    background-image: url("../menu_bg.png");
    background-repeat: no-repeat;
    background-position: left top;
}
/* the parts on top of the window: no colour of their own, so they show the white */
headerbar, .titlebar, .dialog-action-area, .dialog-action-box, actionbar, box, scrolledwindow, frame {
    background-color: transparent;
    background-image: none;
    box-shadow: none;
}
headerbar, .titlebar { border: none; }
/* the list itself stays plain white */
treeview, columnview, listview, .view {
    background-color: #ffffff;
}
CSS
    done
    # keep the user's desktop settings (dark mode, fonts ...) in these windows
    [[ -d "$HOME/.config/dconf" ]] && ln -s "$HOME/.config/dconf" "$GZ_THEME_DIR/dconf"
    [[ -d "$HOME/.config/fontconfig" ]] && ln -s "$HOME/.config/fontconfig" "$GZ_THEME_DIR/fontconfig"
else
    echo "Note: menu_bg.png was not found next to gui.sh, so the menus have no logo and no white background." >&2
fi

# zenity 4 renamed --icon-name to --icon (and warns about the old name);
# zenity 3 only knows --icon-name. Pick the right one once.
GZ_ZENITY_MAJOR=$(command zenity --version 2>/dev/null | cut -d. -f1)
if [[ "$GZ_ZENITY_MAJOR" =~ ^[0-9]+$ ]] && (( GZ_ZENITY_MAJOR >= 4 )); then
    GZ_ICON_OPT="--icon"
else
    GZ_ICON_OPT="--icon-name"
fi

# Every zenity call goes through here: GTK/GLib print harmless warnings on
# stderr (e.g. "Error while getting flags for FD") that only mess up the terminal.
zenity() { command zenity "$@" 2>/dev/null; }

GZ_TITLE="Bash DBMS"
GZ_SEP=$'\x1e'          # separator of the values of a zenity form (never typed by a user)
GZ_MSG=""               # text printed by the last gz_call
FORM_VALUES=()          # values returned by gz_form
GZ_FORM_PAGE=8          # max fields in one form window (more = several pages)

# Rules shown when a name is asked (one short line each, so the dialog stays narrow)
GZ_NAME_RULES="letters, numbers and _ only.
Must start with a letter, max $MAX_NAME_LEN characters.
No spaces, no MySQL reserved keywords."


# ==========================================================
#  Dialog helpers
# ==========================================================

# Escapes text for Pango markup (user data goes through this before it is shown)
gz_esc() {
    local s="$1"
    s="${s//&/&amp;}"; s="${s//</&lt;}"; s="${s//>/&gt;}"
    printf '%s' "$s"
}

# Dialog heading: big blue title + grey sub text. $1 = title, $2 = sub text (plain)
# ONLY for dialogs that understand markup: --list, --forms, --info, --error,
# --warning, --question. NOT for --entry (see gz_entry).
gz_head() {
    printf "<span size='x-large' weight='bold' foreground='#3584e4'>%s</span>" "$(gz_esc "$1")"
    if [[ -n "$2" ]]; then
        printf "\n<span foreground='#8a8a8a'>%s</span>" "$(gz_esc "$2")"
    fi
}

gz_info()  { zenity --info    --title="$GZ_TITLE" --width=440 "$GZ_ICON_OPT"=dialog-information --text="$(gz_esc "$1")"; }
gz_error() { zenity --error   --title="$GZ_TITLE - Error" --width=440 --text="$(gz_esc "$1")"; }
gz_warn()  { zenity --warning --title="$GZ_TITLE - Warning" --width=440 --text="$(gz_esc "$1")"; }

# $1 = question, $2 = OK label, $3 = Cancel label, $4 = icon (optional). Returns 0 for OK.
gz_confirm() {
    zenity --question --title="$GZ_TITLE" --width=460 "$GZ_ICON_OPT"="${4:-dialog-question}" \
           --ok-label="${2:-Yes}" --cancel-label="${3:-No}" --text="$(gz_esc "$1")"
}

# $1 = title, $2 = sub text, $3 = default value. Prints the typed text.
# zenity --entry shows --text as PLAIN text (no Pango markup, so no gz_head here)
# and treats "_" as a keyboard shortcut marker, so every "_" is doubled to be shown.
gz_entry() {
    local text="$1"
    [[ -n "$2" ]] && text+=$'\n\n'"$2"
    text="${text//_/__}"
    zenity --entry --title="$GZ_TITLE - $1" --width=480 --text="$text" --entry-text="$3"
}

# Runs a backend function here (not in a subshell) and keeps its output in GZ_MSG.
gz_call() {
    "$@" > "$GZ_TMP" 2>&1
    local rc=$?
    GZ_MSG="$(<"$GZ_TMP")"
    return $rc
}

# Shows the message of the last failed gz_call
gz_fail() {
    if [[ -n "$GZ_MSG" ]]; then gz_error "$GZ_MSG"; else gz_error "The operation failed."; fi
}

# $1 = title, $2 = sub text, then groups of 3: id label description
# Prints the id of the chosen row. Cancel button text: $GZ_CANCEL (default "Back").
# GZ_BG=1 shows the background picture (only the main and database menus use it).
gz_menu() {
    local title="$1" sub="$2" out cfg="${XDG_CONFIG_HOME:-$HOME/.config}" pad="" height=470
    shift 2
    local -a rows=()
    while (( $# >= 3 )); do rows+=("$1" "$2" "$3"); shift 3; done
    # with the logo: an empty line above the heading leaves room for the picture
    if [[ "$GZ_BG" == "1" && -n "$GZ_THEME_DIR" ]]; then cfg="$GZ_THEME_DIR"; pad=$'\n'; height=510; fi

    while true; do
        out=$(XDG_CONFIG_HOME="$cfg" zenity --list --title="$GZ_TITLE" --width=680 --height="$height" \
              --text="$pad$(gz_head "$title" "$sub")" \
              --column=ID --column=Action --column=Description \
              --hide-column=1 --print-column=1 \
              --ok-label="Select" --cancel-label="${GZ_CANCEL:-Back}" \
              "${rows[@]}") || return 1
        if [[ -n "$out" ]]; then printf '%s' "$out"; return 0; fi
    done
}

# A form with one text field per label. The values go into FORM_VALUES.
# Long forms are split into pages of GZ_FORM_PAGE fields, so the window never
# gets taller than the screen (a too tall window is pushed down by the desktop).
# $1 = title, $2 = sub text, then the labels. Returns 1 on cancel.
gz_form() {
    local title="$1" sub="$2" l out n s pages psub
    shift 2
    local -a labels=("$@") chunk=() args=() vals=()
    n=${#labels[@]}
    pages=$(( (n + GZ_FORM_PAGE - 1) / GZ_FORM_PAGE ))
    FORM_VALUES=()

    for (( s = 0; s < n; s += GZ_FORM_PAGE )); do
        chunk=("${labels[@]:s:GZ_FORM_PAGE}")
        args=()
        for l in "${chunk[@]}"; do args+=("--add-entry=$l"); done

        psub="$sub"
        if (( pages > 1 )); then psub+=$'\n'"Page $(( s / GZ_FORM_PAGE + 1 )) of $pages"; fi

        out=$(zenity --forms --title="$GZ_TITLE" --text="$(gz_head "$title" "$psub")" \
              --separator="$GZ_SEP" --ok-label="OK" --cancel-label="Cancel" "${args[@]}") || return 1

        # the extra separator keeps an empty last value (NULL), like cm_split_record
        IFS="$GZ_SEP" read -r -a vals <<< "$out$GZ_SEP"
        if (( ${#vals[@]} != ${#chunk[@]} )); then
            gz_error "The form returned ${#vals[@]} value(s) but ${#chunk[@]} were expected."
            return 1
        fi
        FORM_VALUES+=("${vals[@]}")
    done
    return 0
}


# ==========================================================
#  Pickers
# ==========================================================

# Lists the databases (name + number of tables). Result in $picked.
# $1 = title, $2 = sub text, $3 = OK label, $4 = Cancel label
gz_pick_database() {
    local d n sel
    local -a rows=()

    load_databases
    if (( ${#ORDERED_NAMES[@]} == 0 )); then
        gz_info "No databases found. Create one first."; return 1
    fi
    for d in "${ORDERED_NAMES[@]}"; do
        n=$(find "$DB_ROOT/$d" -mindepth 1 -maxdepth 1 -type f -name '*.meta' ! -name '.*' 2>/dev/null | wc -l)
        rows+=("$d" "$((n))")
    done

    while true; do
        sel=$(zenity --list --title="$GZ_TITLE" --width=520 --height=440 \
              --text="$(gz_head "$1" "$2")" --column="Database" --column="Tables" \
              --print-column=1 --ok-label="${3:-Select}" --cancel-label="${4:-Back}" "${rows[@]}") || return 1
        if [[ -n "$sel" ]]; then picked="$sel"; return 0; fi
    done
}

# Lists the tables of the connected database. Result in $picked.
# $1 = title, $2 = sub text, $3 = "valid" (only healthy tables, like Drop/Update)
#      or "all" (damaged ones too, they are reported when chosen)
gz_pick_table() {
    local n sel cols recs dir="$DB_ROOT/$current_db"
    local -a rows=()

    if [[ "$3" == "valid" ]]; then
        gz_call load_tables            # warnings about damaged tables stay in GZ_MSG
    else
        mapfile -t ORDERED_NAMES < <(list_table_names)
    fi
    if (( ${#ORDERED_NAMES[@]} == 0 )); then
        gz_info "No tables found in '$current_db'. Create one first."; return 1
    fi

    # a damaged table shows "-" (it is reported with a clear error when chosen)
    for n in "${ORDERED_NAMES[@]}"; do
        if [[ -f "$dir/$n.meta" && -f "$dir/$n.data" ]] && meta_is_valid "$dir/$n.meta"; then
            cols=$(grep -c '' "$dir/$n.meta"); recs=$(grep -c '' "$dir/$n.data")
        elif [[ -f "$dir/$n.meta" && -f "$dir/$n.data" ]] && ! grep -q '[^[:space:]]' "$dir/$n.meta"; then
            cols=0; recs=$(grep -c '' "$dir/$n.data")
        else
            cols="-"; recs="-"
        fi
        rows+=("$n" "$cols" "$recs")
    done

    while true; do
        sel=$(zenity --list --title="$GZ_TITLE" --width=560 --height=440 \
              --text="$(gz_head "$1" "$2")" --column="Table" --column="Columns" --column="Records" \
              --print-column=1 --ok-label="Select" --cancel-label="Back" "${rows[@]}") || return 1
        if [[ -n "$sel" ]]; then picked="$sel"; selected_table="$sel"; return 0; fi
    done
}

# The columns of the chosen table. The positions (0 = first) go into "columns".
# $1 = one | many   $2 = title   $3 = sub text   $4 = checked at start: TRUE / FALSE (many)
gz_choose_columns() {
    local mode="$1" title="$2" sub="$3" def="${4:-FALSE}" i mark sel
    local -a rows=() picks=()

    while true; do
        rows=()
        for (( i = 0; i < ${#col_names[@]}; i++ )); do
            mark=""
            if (( i + 1 == pk_index )); then mark="Primary key"; fi
            if [[ "$mode" == "one" ]]; then
                rows+=("$((i + 1))" "${col_names[i]}" "${col_types[i]}" "$mark")
            else
                rows+=("$def" "$((i + 1))" "${col_names[i]}" "${col_types[i]}" "$mark")
            fi
        done

        if [[ "$mode" == "one" ]]; then
            sel=$(zenity --list --title="$GZ_TITLE" --width=560 --height=440 --text="$(gz_head "$title" "$sub")" \
                  --column="#" --column="Column" --column="Type" --column="Key" --print-column=1 \
                  --ok-label="Select" --cancel-label="Back" "${rows[@]}") || return 1
        else
            sel=$(zenity --list --checklist --title="$GZ_TITLE" --width=600 --height=460 --text="$(gz_head "$title" "$sub")" \
                  --column=" " --column="#" --column="Column" --column="Type" --column="Key" --print-column=2 \
                  --separator=" " --ok-label="Continue" --cancel-label="Back" "${rows[@]}") || return 1
        fi

        picks=($sel)
        if (( ${#picks[@]} == 0 )); then
            gz_error "You didn't select any column."
            continue
        fi
        columns=()
        for i in "${picks[@]}"; do columns+=($((i - 1))); done
        return 0
    done
}

# Short text with the structure of the chosen table (for dialog sub texts)
gz_structure_text() {
    local i mark shown=0
    if (( ${#col_names[@]} == 0 )); then printf '(no columns yet)'; return; fi
    for (( i = 0; i < ${#col_names[@]}; i++ )); do
        if (( shown >= 10 )); then printf '... and %d more column(s)' $(( ${#col_names[@]} - shown )); break; fi
        mark=""
        if (( i + 1 == pk_index )); then mark="  [PRIMARY KEY]"; fi
        printf '%d) %s (%s)%s\n' "$((i + 1))" "${col_names[i]}" "${col_types[i]}" "$mark"
        shown=$((shown + 1))
    done
}


# ==========================================================
#  WHERE builder (fills the wh_* arrays of where.sh)
#  Returns 1 if the user cancelled before the first condition is complete.
# ==========================================================
gz_where() {
    local i index type op value glob char connector="" sel hint
    local -a ops=() meanings=() rows=() columns=()

    wh_col=(); wh_op=(); wh_val=(); wh_glob=(); wh_conn=(); wh_count=0

    while true; do
        # ----- column -----
        if ! gz_choose_columns one "WHERE: condition $((wh_count + 1))" "Choose the column to filter by."; then
            if (( wh_count == 0 )); then return 1; fi
            return 0
        fi
        index="${columns[0]}"
        type="${col_types[index]}"

        # ----- operator -----
        if [[ "$type" == "integer" ]]; then
            ops=("=" "!=" ">" "<" ">=" "<=" "IS NULL" "IS NOT NULL")
            meanings=("equal to" "not equal to" "greater than" "less than" "greater or equal" "less or equal" "value is empty (NULL)" "value is not empty")
        else
            ops=("=" "!=" "LIKE" "NOT LIKE" "IS NULL" "IS NOT NULL")
            meanings=("equal to" "not equal to" "matches a pattern (% and _)" "does not match a pattern" "value is empty (NULL)" "value is not empty")
        fi
        rows=()
        for (( i = 0; i < ${#ops[@]}; i++ )); do rows+=("${ops[i]}" "${meanings[i]}"); done

        op=$(zenity --list --title="$GZ_TITLE" --width=520 --height=400 \
             --text="$(gz_head "WHERE: operator" "Column '${col_names[index]}' ($type)")" \
             --column="Operator" --column="Meaning" --print-column=1 \
             --ok-label="Select" --cancel-label="Back" "${rows[@]}") || continue
        [[ -n "$op" ]] || continue

        # ----- value -----
        value=""; glob=""
        if [[ "$op" != "IS "* ]]; then
            hint="Compare '${col_names[index]}' ($type) with:"
            if [[ "$op" == *LIKE ]]; then
                hint+=$'\n'"Pattern: % = any number of characters, _ = exactly one."
                hint+=$'\n'"Case-sensitive."
            fi

            while true; do
                value=$(gz_entry "WHERE ${col_names[index]} $op" "$hint" "$value") || continue 2
                if [[ -z "$value" ]]; then
                    gz_error "The value cannot be empty. To find empty (NULL) values choose IS NULL or IS NOT NULL."
                elif [[ "${value^^}" == "NULL" ]]; then
                    gz_error "'NULL' cannot be used as a value to compare with. Choose IS NULL or IS NOT NULL instead."
                elif ! gz_call validate_value "$value" "$type" "${col_names[index]}"; then
                    gz_fail
                else
                    break
                fi
            done

            # LIKE: only % and _ are wildcards (same translation as where.sh)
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

        wh_col+=("$index"); wh_op+=("$op"); wh_val+=("$value")
        wh_glob+=("$glob"); wh_conn+=("$connector"); wh_count=$((wh_count + 1))

        # ----- another condition? -----
        gz_confirm "Filter so far:
$(wh_text)

Add another condition?" "Add condition" "Done" || return 0

        sel=$(gz_menu "Connect the next condition" "AND is evaluated before OR (like SQL)." \
              AND "AND" "Both conditions must be true" OR "OR" "At least one condition must be true") || return 0
        connector="$sel"
    done
}


# ==========================================================
#  Databases
# ==========================================================
gz_create_database() {
    local name="" existing

    while true; do
        name=$(gz_entry "Create Database" "$GZ_NAME_RULES" "$name") || return
        if ! gz_call validate_name "$name" "Database"; then gz_fail; continue; fi

        load_databases
        existing=$(find_listed_name "$name")
        if [[ "$existing" == "$name" ]]; then
            gz_error "Database '$name' already exists."; continue
        elif [[ -n "$existing" ]]; then
            gz_error "A database named '$existing' already exists (names are not case-sensitive)."; continue
        fi
        break
    done

    if mkdir "$DB_ROOT/$name" 2>/dev/null; then
        gz_info "Database '$name' created."
    else
        gz_error "Failed to create database '$name'."
    fi
}

# zenity --list always has 2 buttons, so the OK one does something useful:
# Connect opens the chosen database, Back returns to the main menu.
gz_list_databases() {
    gz_pick_database "Databases" "Choose a database and press Connect, or press Back." "Connect" "Back" || return

    current_db="$picked"
    gz_database_menu
    current_db=""
}

gz_drop_database() {
    local existing

    gz_pick_database "Drop Database" "Choose the database to delete." "Drop" "Back" || return
    existing="$picked"

    gz_confirm "Drop database '$existing' and ALL its tables permanently?

This cannot be undone." "Drop" "Cancel" dialog-warning || { gz_info "Cancelled. Nothing was deleted."; return; }

    rm -rf -- "$DB_ROOT/$existing" 2>/dev/null
    if [[ -e "$DB_ROOT/$existing" ]]; then
        gz_error "Failed to drop database '$existing'."
    else
        gz_info "Database '$existing' dropped."
    fi
}

gz_connect_database() {
    gz_pick_database "Connect To Database" "Choose the database to open." "Connect" "Back" || return

    current_db="$picked"
    gz_database_menu
    current_db=""
}


# ==========================================================
#  Tables
# ==========================================================
gz_create_table() {
    local table="" column="" type i key content="" ok msg out
    local selected_table="" pk_index=0
    local -a col_names=() col_types=() columns=()

    gz_call check_database || { gz_fail; return; }

    # table name
    while true; do
        table=$(gz_entry "Create Table" "$GZ_NAME_RULES" "$table") || return
        if ! gz_call validate_name "$table" "Table"; then gz_fail; continue; fi
        if ! gz_call table_name_is_free "$table"; then gz_fail; continue; fi
        break
    done
    selected_table="$table"

    # columns: one form per column
    while true; do
        msg="Table '$table' - column $(( ${#col_names[@]} + 1 ))"
        if (( ${#col_names[@]} > 0 )); then
            # the columns added so far, 4 per line so the dialog does not get too wide
            msg+=$'\n'"So far:"
            for (( i = 0; i < ${#col_names[@]}; i++ )); do
                if (( i % 4 == 0 )); then msg+=$'\n'"  "; else msg+=", "; fi
                msg+="${col_names[i]} (${col_types[i]})"
            done
        fi

        ok=0
        while (( ok == 0 )); do
            out=$(zenity --forms --title="$GZ_TITLE" --text="$(gz_head "Add Column" "$msg")" \
                  --separator="$GZ_SEP" --add-entry="Column name" --add-combo="Datatype" \
                  --combo-values="integer|string" --ok-label="Add" --cancel-label="Cancel") || {
                gz_info "Cancelled. Table '$table' was not created."; return; }
            IFS="$GZ_SEP" read -r -a FORM_VALUES <<< "$out$GZ_SEP"
            column="${FORM_VALUES[0]}"; type="${FORM_VALUES[1]}"

            if ! gz_call validate_name "$column" "Column"; then gz_fail
            elif column_name_is_used "$column"; then gz_error "Column '$column' is duplicated (names are not case-sensitive)."
            elif [[ "$type" != "integer" && "$type" != "string" ]]; then gz_error "Choose a datatype (integer or string)."
            else ok=1
            fi
        done
        col_names+=("$column"); col_types+=("$type")

        if (( ${#col_names[@]} >= MAX_COLUMNS )); then
            gz_info "Maximum of $MAX_COLUMNS columns reached."; break
        fi
        gz_confirm "Column '$column' ($type) added.

Add another column?" "Add another" "Finish" || break
    done

    # primary key: OPTIONAL (like in the terminal version)
    pk_index=0
    if gz_confirm "Do you want to define a primary key for '$table'?" "Choose primary key" "No primary key"; then
        gz_choose_columns one "Primary Key" "Choose the primary key column of '$table'." || { gz_info "Cancelled. Table '$table' was not created."; return; }
        pk_index=$(( columns[0] + 1 ))
    fi

    for (( i = 0; i < ${#col_names[@]}; i++ )); do
        if (( i + 1 == pk_index )); then key="yes"; else key="no"; fi
        content+="${col_names[i]}:${col_types[i]}:$key"$'\n'
    done

    gz_call check_database || { gz_fail; return; }
    gz_call table_name_is_free "$table" || { gz_fail; return; }

    if save_table "$table" "$content"; then
        if (( pk_index > 0 )); then
            gz_info "Table '$table' created with ${#col_names[@]} column(s) and primary key '${col_names[pk_index - 1]}'."
        else
            gz_info "Table '$table' created with ${#col_names[@]} column(s), without a primary key."
        fi
    else
        gz_error "Failed to create table '$table'."
    fi
}

gz_list_tables() {
    gz_call check_database || { gz_fail; return; }
    gz_call load_tables                    # warnings about damaged tables stay in GZ_MSG
    if [[ "$GZ_MSG" == *Warning* ]]; then gz_warn "$GZ_MSG"; fi
    gz_pick_table "Tables in $current_db" "Press Close when done." all > /dev/null
}

gz_drop_table() {
    local existing

    gz_call check_database || { gz_fail; return; }
    gz_pick_table "Drop Table" "Choose the table to delete." valid || return
    existing="$picked"

    gz_confirm "Drop table '$existing' and ALL its data permanently?

This cannot be undone." "Drop" "Cancel" dialog-warning || { gz_info "Cancelled. Nothing was deleted."; return; }

    gz_call check_database || { gz_fail; return; }
    rm -f -- "$DB_ROOT/$current_db/$existing.meta" "$DB_ROOT/$current_db/$existing.data" 2>/dev/null
    if [[ -e "$DB_ROOT/$current_db/$existing.meta" || -e "$DB_ROOT/$current_db/$existing.data" ]]; then
        gz_error "Failed to drop table '$existing'."
    else
        gz_info "Table '$existing' dropped."
    fi
}


# ---------- value checking shared by Insert and Update ----------
# $1 = column position, $2 = value, $3 = .data path to check the primary key
# for duplicates (empty = do not check). Error text goes into GZ_MSG. Empty = NULL.
gz_validate_field() {
    local i="$1" value="$2" data="$3" rc
    GZ_MSG=""

    if [[ -z "$value" ]]; then
        if (( i + 1 == pk_index )); then GZ_MSG="Error: The primary key cannot be empty or NULL."; return 1; fi
        return 0
    fi
    if [[ "${value^^}" == "NULL" && "${col_types[i]}" == "integer" ]]; then
        GZ_MSG="Error: '$value' is not an integer. Leave the field empty to store NULL."; return 1
    fi
    gz_call validate_value "$value" "${col_types[i]}" "${col_names[i]}" || return 1
    if [[ -n "$data" ]] && (( i + 1 == pk_index )); then
        pk_exists "$data" "$pk_index" "$value"; rc=$?
        gz_call report_pk_check "$rc" "$value" || return 1
    fi
    return 0
}

# Label of a column in a form
gz_label() {
    local l="${col_names[$1]} (${col_types[$1]})"
    if (( $1 + 1 == pk_index )); then l+=" - primary key"; fi
    printf '%s' "$l"
}


# ---------- Insert ----------
gz_insert() {
    local meta data data_file i count line v
    local -a values=() labels=() rows=() pk_values=() new_lines=()

    gz_call check_database || { gz_fail; return; }
    gz_pick_table "Insert Into Table" "Choose the table." all || return

    meta="$DB_ROOT/$current_db/$selected_table.meta"
    data="$DB_ROOT/$current_db/$selected_table.data"
    data_file="$data"                       # used by load_valid_records (tables.sh)

    # the table must be complete and healthy before anything is asked (same as insert.sh)
    gz_call load_table_meta "$meta" || { gz_fail; return; }
    gz_call load_valid_records || { gz_fail; return; }
    if ! ins_file_is_complete "$data"; then
        gz_error "The data file of '$selected_table' is damaged (the last record has no line ending)."; return
    fi

    count="${#col_names[@]}"
    for (( i = 0; i < count; i++ )); do labels+=("$(gz_label "$i")"); done

    while true; do
        gz_form "Insert Into '$selected_table'" "integer = whole number (e.g. 15, -3)
string = text, no ':' (spaces are allowed, also at the start or end)
Empty field = NULL (not allowed in the primary key)" \
            "${labels[@]}" || { gz_info "Cancelled. Nothing was inserted."; return; }
        values=("${FORM_VALUES[@]}")

        # check every value; a wrong one is asked again alone (the others are kept)
        for (( i = 0; i < count; i++ )); do
            while ! gz_validate_field "$i" "${values[i]}" "$data"; do
                v=$(gz_entry "Fix the value" "$GZ_MSG"$'\n\n'"${labels[i]}" "${values[i]}") || { gz_info "Cancelled. Nothing was inserted."; return; }
                values[i]="$v"
            done
        done

        # check again: things may have changed while the user was typing.
        # The table must still be healthy, and the table WITH the new record must be valid
        # (this also finds a primary key that was added by someone else in the meantime).
        gz_call check_database || { gz_fail; return; }
        gz_call load_valid_records || { gz_fail; return; }
        if ! ins_file_is_complete "$data"; then
            gz_error "The data file of '$selected_table' is damaged (the last record has no line ending). Nothing was inserted."; return
        fi
        line=$(IFS=:; printf '%s' "${values[*]}")
        new_lines=("${rows[@]}" "$line")
        gz_call check_records new_lines || { gz_fail; return; }

        if cm_append_line "$data" "$line"; then
            gz_confirm "Record inserted into '$selected_table'.

Add another record?" "Add another" "Done" || return
        else
            gz_error "Failed to write to '$selected_table'. Nothing was inserted."; return
        fi
    done
}


# ---------- Select ----------
gz_select() {
    local meta data i line
    local -a columns=() hdr=()

    gz_call check_database || { gz_fail; return; }
    gz_pick_table "Select From Table" "Choose the table (FROM)." all || return

    meta="$DB_ROOT/$current_db/$selected_table.meta"
    data="$DB_ROOT/$current_db/$selected_table.data"
    gz_call load_table_meta "$meta" || { gz_fail; return; }
    if [[ ! -f "$data" ]]; then gz_error "The data file of table '$selected_table' (.data) is missing."; return; fi
    if [[ ! -r "$data" ]]; then gz_error "The data file of table '$selected_table' (.data) cannot be read."; return; fi

    # SELECT: all columns or a choice
    if ! gz_confirm "Show all columns of '$selected_table'?" "All columns" "Choose columns"; then
        gz_choose_columns many "SELECT: columns" "Tick the columns to show." TRUE || return
    else
        columns=("${!col_names[@]}")
    fi

    # WHERE: optional
    wh_count=0
    if gz_confirm "Do you want to filter the results (WHERE)?" "Add a filter" "No filter"; then
        gz_where || { wh_count=0; gz_info "No filter applied."; }
    fi

    run_select_query "$data"

    if (( total_records == 0 && bad_count == 0 )); then
        gz_info "Table '$selected_table' is empty (it has no records)."
    elif (( total_records == 0 )); then
        gz_warn "Table '$selected_table' has no valid records."
    elif (( result_rows == 0 )); then
        gz_info "No matching records found.

$(query_text)"
    else
        for i in "${columns[@]}"; do hdr+=("--column=${col_names[i]}"); done
        printf '%s\n' "${result_cells[@]}" | zenity --list --title="$GZ_TITLE" --width=900 --height=540 \
            --text="$(gz_head "$result_rows row(s) returned" "$(query_text)")" \
            --cancel-label="Close" --ok-label="OK" "${hdr[@]}" > /dev/null
    fi

    if (( bad_count > 0 )); then
        line="$bad_count malformed record(s) in the data file were skipped:"
        for i in "${bad_notes[@]}"; do line+=$'\n'"  - $i"; done
        if (( bad_count > ${#bad_notes[@]} )); then line+=$'\n'"  - ... and $(( bad_count - ${#bad_notes[@]} )) more"; fi
        gz_warn "$line"
    fi
}


# ---------- Delete ----------
gz_delete() {
    local meta_file data_file deleted_count mode before sel
    local rows=() pk_values=() kept_rows=() REC=() columns=()

    gz_call check_database || { gz_fail; return; }
    gz_pick_table "Delete From Table" "Choose the table." all || return

    meta_file="$DB_ROOT/$current_db/$selected_table.meta"
    data_file="$DB_ROOT/$current_db/$selected_table.data"

    gz_call load_table_meta "$meta_file" || { gz_fail; return; }
    gz_call load_valid_records || { gz_fail; return; }
    if (( ${#rows[@]} == 0 )); then gz_info "Table '$selected_table' has no records. Nothing to delete."; return; fi

    sel=$(gz_menu "Delete From '$selected_table'" "${#rows[@]} record(s) in the table." \
          all "Delete all records" "The table and its structure stay" \
          where "Delete records that match a condition" "Build a WHERE filter") || return

    case "$sel" in
        all)   mode="all"; wh_count=0 ;;
        where) mode="where"
               gz_where || { gz_info "Cancelled. Nothing was deleted."; return; } ;;
    esac

    dr_split_rows "$mode"
    if (( deleted_count == 0 )); then gz_info "No records match: $(wh_text)"; return; fi
    before="${#rows[@]}"

    if [[ "$mode" == "where" ]]; then
        sel="$deleted_count of $before record(s) match:"$'\n'"$(wh_text)"
    else
        sel="All $before record(s) will be deleted. The table '$selected_table' and its structure stay."
    fi
    gz_confirm "$sel

Delete $deleted_count record(s) from '$selected_table' permanently?" "Delete" "Cancel" dialog-warning ||
        { gz_info "Cancelled. Nothing was deleted."; return; }

    # check again: the file may have changed while the user was answering
    gz_call check_database || { gz_fail; return; }
    gz_call load_valid_records || { gz_fail; return; }
    dr_split_rows "$mode"
    if (( ${#rows[@]} != before )); then
        gz_error "The table '$selected_table' changed while you were answering. Nothing was deleted."; return
    fi

    gz_call dr_save_rows || { gz_fail; return; }
    gz_info "$deleted_count record(s) deleted from table '$selected_table'."
}


# ---------- Update ----------

# Columns -> new values -> WHERE -> confirm -> save.
# Returns 0 if saved, 1 if the user went back (or the save failed).
gz_update_records() {
    local i r k v new_line msg
    local -a labels=()

    while true; do
        gz_choose_columns many "UPDATE: columns" "Tick the columns to change." FALSE || return 1

        # new values (one form field per chosen column)
        labels=()
        for i in "${columns[@]}"; do labels+=("$(gz_label "$i")"); done
        gz_form "New values for '$selected_table'" "Leave a field EMPTY to set that column to NULL
(not allowed in the primary key)." \
            "${labels[@]}" || continue

        NEWREC=()
        k=0
        for i in "${columns[@]}"; do
            v="${FORM_VALUES[k]}"
            while ! gz_validate_field "$i" "$v" ""; do
                v=$(gz_entry "Fix the value" "$GZ_MSG"$'\n\n'"$(gz_label "$i")" "$v") || continue 3
            done
            NEWREC[i]="$v"
            k=$((k + 1))
        done

        # WHERE: asked again until some records match
        while true; do
            gz_where || continue 2
            match_rows=()
            for (( i = 0; i < ${#rows[@]}; i++ )); do
                cm_split_record "${rows[i]}"
                if wh_row_matches; then match_rows+=("$i"); fi
            done

            if (( ${#match_rows[@]} == 0 )); then
                gz_info "No records match the WHERE condition:
$(wh_text)"; continue
            fi
            msg=""
            for i in "${columns[@]}"; do
                if (( i + 1 == pk_index )); then msg="pk"; fi
            done
            if [[ "$msg" == "pk" ]]; then
                if (( ${#match_rows[@]} > 1 )); then
                    gz_error "The primary key '${col_names[pk_index - 1]}' must stay unique, so it cannot be updated in ${#match_rows[@]} records at once. Change the WHERE condition."; continue
                fi
                if ur_pk_taken "${NEWREC[pk_index - 1]}"; then
                    gz_error "Primary key '${NEWREC[pk_index - 1]}' already exists in another record. Change the WHERE condition."; continue
                fi
            fi
            break
        done

        # build the new lines (the file is not touched yet)
        changed_rows=0
        new_rows=("${rows[@]}")
        for r in "${match_rows[@]}"; do
            cm_split_record "${rows[r]}"
            for i in "${columns[@]}"; do REC[i]="${NEWREC[i]}"; done
            new_line=""
            for (( i = 0; i < ${#col_names[@]}; i++ )); do new_line+=":${REC[i]}"; done
            new_line="${new_line:1}"
            if [[ "$new_line" != "${rows[r]}" ]]; then
                new_rows[r]="$new_line"
                changed_rows=$((changed_rows + 1))
            fi
        done

        if (( changed_rows == 0 )); then
            gz_info "No value was changed. Nothing to save."; continue
        fi

        msg="${#match_rows[@]} record(s) match, $changed_rows will change:"$'\n'
        for i in "${columns[@]}"; do msg+="  ${col_names[i]} -> ${NEWREC[i]:-NULL}"$'\n'; done
        msg+=$'\n'"$(wh_text)"$'\n\n'"Save these changes?"
        gz_confirm "$msg" "Save" "Cancel" || { gz_info "Cancelled. Nothing was changed."; continue; }

        gz_call ur_save_record || { gz_fail; return 1; }
        return 0
    done
}

gz_update() {
    local meta_file data_file changed_rows
    local rows=() pk_values=() new_rows=() match_rows=() columns=() REC=() NEWREC=()

    gz_call check_database || { gz_fail; return; }

    while true; do
        gz_pick_table "Update Table" "Choose the table." valid || return

        meta_file="$DB_ROOT/$current_db/$selected_table.meta"
        data_file="$DB_ROOT/$current_db/$selected_table.data"
        gz_call load_table_meta "$meta_file" || { gz_fail; continue; }

        while true; do
            gz_call check_database || { gz_fail; break; }
            gz_call load_valid_records || { gz_fail; break; }    # read again: always up to date
            if (( ${#rows[@]} == 0 )); then
                gz_info "Table '$selected_table' has no records. Insert some records first."; break
            fi

            if gz_update_records; then
                gz_confirm "$changed_rows row(s) updated in table '$selected_table'.

Run another update on this table?" "Update more" "Done" || return
            else
                break                                            # back to the table list
            fi
        done
    done
}


# ---------- Alter ----------

# Asks a NEW column name. $1 = title, $2 = text, $3 = position allowed to keep
# its own name (rename) or -1. Result in at_new_name.
gz_ask_new_name() {
    local i taken name=""
    while true; do
        name=$(gz_entry "$1" "$2"$'\n\n'"$GZ_NAME_RULES" "$name") || return 1
        if ! gz_call validate_name "$name" "Column"; then gz_fail; continue; fi
        taken=0
        for (( i = 0; i < ${#col_names[@]}; i++ )); do
            if (( i != $3 )) && [[ "${col_names[i],,}" == "${name,,}" ]]; then taken=1; fi
        done
        if (( taken == 1 )); then gz_error "Column '$name' already exists (names are not case-sensitive)."; continue; fi
        at_new_name="$name"
        return 0
    done
}

gz_alter_add_column() {
    local count=${#col_names[@]} p type r i line sel
    local -a n_names n_types new_rows rows_ui=()
    local n_pk

    if (( count >= MAX_COLUMNS )); then gz_error "The table already has the maximum of $MAX_COLUMNS columns."; return; fi
    gz_ask_new_name "Add Column" "Name of the new column in '$selected_table'." -1 || return

    type=$(zenity --list --title="$GZ_TITLE" --width=420 --height=300 --text="$(gz_head "Datatype" "Column '$at_new_name'")" \
           --column="Datatype" --column="Holds" --print-column=1 --ok-label="Select" --cancel-label="Back" \
           integer "Whole numbers" string "Text") || return
    [[ -n "$type" ]] || return

    if (( count == 0 )); then
        p=1
    else
        for (( i = 0; i < count; i++ )); do rows_ui+=("$((i + 1))" "Before column '${col_names[i]}'"); done
        rows_ui+=("$((count + 1))" "At the end (last column)")
        p=$(zenity --list --title="$GZ_TITLE" --width=480 --height=420 --text="$(gz_head "Position" "Where should '$at_new_name' go?")" \
            --column="#" --column="Position" --print-column=1 --ok-label="Select" --cancel-label="Back" "${rows_ui[@]}") || return
        [[ -n "$p" ]] || return
    fi

    gz_call load_valid_records || { gz_fail; return; }

    n_names=(); n_types=()
    for (( i = 0; i <= count; i++ )); do
        if (( i == p - 1 )); then n_names+=("$at_new_name"); n_types+=("$type"); fi
        if (( i < count )); then n_names+=("${col_names[i]}"); n_types+=("${col_types[i]}"); fi
    done

    # the primary key is optional: the first column of an empty table is not a key
    if (( count == 0 )); then n_pk=0
    elif (( pk_index > 0 && p <= pk_index )); then n_pk=$((pk_index + 1))
    else n_pk=$pk_index
    fi

    new_rows=()
    for (( r = 0; r < ${#rows[@]}; r++ )); do
        cm_split_record "${rows[r]}"
        line=""
        for (( i = 0; i <= count; i++ )); do
            if (( i == p - 1 )); then line+=":"; fi
            if (( i < count )); then line+=":${REC[i]}"; fi
        done
        new_rows+=("${line:1}")
    done

    if (( count == 0 )); then
        sel="Add column '$at_new_name' ($type) as the first column of the table."
    else
        sel="Add column '$at_new_name' ($type) at position $p. ${#rows[@]} existing record(s) will get NULL."
    fi
    gz_confirm "$sel

Apply this change?" "Apply" "Cancel" || { gz_info "Cancelled. Nothing was changed."; return; }

    gz_call at_save 1 || { gz_fail; return; }
    gz_info "Column '$at_new_name' added to table '$selected_table'."
}

gz_alter_drop_column() {
    local r i idx name line
    local -a n_names n_types new_rows
    local n_pk

    if (( ${#col_names[@]} <= 1 )); then gz_error "A table must keep at least one column."; return; fi
    gz_choose_columns one "Drop Column" "Choose the column to delete." || return
    idx="${columns[0]}"; name="${col_names[idx]}"

    if (( idx + 1 == pk_index )); then
        gz_error "'$name' is the primary key and cannot be dropped. Change the primary key first."; return
    fi
    gz_call load_valid_records || { gz_fail; return; }

    n_names=(); n_types=()
    for (( i = 0; i < ${#col_names[@]}; i++ )); do
        if (( i != idx )); then n_names+=("${col_names[i]}"); n_types+=("${col_types[i]}"); fi
    done
    n_pk=$pk_index
    if (( pk_index > 0 && idx + 1 < pk_index )); then n_pk=$((pk_index - 1)); fi

    new_rows=()
    for (( r = 0; r < ${#rows[@]}; r++ )); do
        cm_split_record "${rows[r]}"
        line=""
        for (( i = 0; i < ${#col_names[@]}; i++ )); do
            if (( i != idx )); then line+=":${REC[i]}"; fi
        done
        new_rows+=("${line:1}")
    done

    gz_confirm "Column '$name' and all its values (${#rows[@]} record(s)) will be deleted.

This cannot be undone. Drop column '$name'?" "Drop column" "Cancel" dialog-warning || { gz_info "Cancelled. Nothing was changed."; return; }

    gz_call at_save 1 || { gz_fail; return; }
    gz_info "Column '$name' dropped from table '$selected_table'."
}

gz_alter_rename_column() {
    local idx old
    local -a n_names n_types
    local n_pk

    gz_choose_columns one "Rename Column" "Choose the column to rename." || return
    idx="${columns[0]}"; old="${col_names[idx]}"

    gz_ask_new_name "Rename Column" "New name for '$old'." "$idx" || return
    if [[ "$at_new_name" == "$old" ]]; then gz_info "The new name is the same as the old one. Nothing was changed."; return; fi

    n_names=("${col_names[@]}"); n_names[idx]="$at_new_name"
    n_types=("${col_types[@]}")
    n_pk=$pk_index

    gz_call at_save 0 || { gz_fail; return; }
    gz_info "Column '$old' renamed to '$at_new_name'."
}

gz_alter_change_type() {
    local idx old_type new_type name r v bad=0 shown=0 msg=""
    local -a n_names n_types
    local n_pk

    gz_choose_columns one "Change Datatype" "Choose the column (integer <-> string)." || return
    idx="${columns[0]}"; name="${col_names[idx]}"; old_type="${col_types[idx]}"
    if [[ "$old_type" == "integer" ]]; then new_type="string"; else new_type="integer"; fi

    gz_call load_valid_records || { gz_fail; return; }

    if [[ "$new_type" == "integer" ]]; then
        for (( r = 0; r < ${#rows[@]}; r++ )); do
            cm_split_record "${rows[r]}"
            v="${REC[idx]}"
            if [[ -z "$v" ]]; then continue; fi
            if ! validate_value "$v" "integer" "$name" > /dev/null; then
                bad=$((bad + 1))
                if (( shown < 5 )); then msg+="  Row $((r + 1)): '$v' is not a valid integer."$'\n'; shown=$((shown + 1)); fi
            fi
        done
        if (( bad > 0 )); then
            gz_error "$bad value(s) in '$name' cannot be converted to integer. Fix them with Update Table first."$'\n\n'"$msg"; return
        fi
    fi

    n_names=("${col_names[@]}"); n_types=("${col_types[@]}"); n_types[idx]="$new_type"; n_pk=$pk_index

    gz_confirm "Change '$name' from $old_type to $new_type?" "Change" "Cancel" || { gz_info "Cancelled. Nothing was changed."; return; }
    gz_call at_save 0 || { gz_fail; return; }
    gz_info "Column '$name' is now $new_type."
}

gz_alter_change_pk() {
    local idx name r v dup sub q
    local -a values=() n_names n_types
    local n_pk

    if (( pk_index > 0 )); then
        sub="Current primary key: ${col_names[pk_index - 1]}. Choose the new one."
    else
        sub="This table has no primary key. The column you choose will become the primary key."
    fi
    gz_choose_columns one "Change Primary Key" "$sub" || return
    idx="${columns[0]}"; name="${col_names[idx]}"
    if (( idx + 1 == pk_index )); then gz_info "'$name' is already the primary key. Nothing was changed."; return; fi

    gz_call load_valid_records || { gz_fail; return; }

    # the new key: no NULL, no duplicates
    for (( r = 0; r < ${#rows[@]}; r++ )); do
        cm_split_record "${rows[r]}"
        v="${REC[idx]}"
        if [[ -z "$v" ]]; then
            gz_error "Row $((r + 1)) has NULL in '$name'. A primary key cannot have NULL values."; return
        fi
        values+=("$v")
    done
    if (( ${#values[@]} > 1 )); then
        dup=$(printf '%s\n' "${values[@]}" | LC_ALL=C sort | uniq -d | head -n 1)
        if [[ -n "$dup" ]]; then
            gz_error "The value '$dup' is repeated in '$name'. A primary key must be unique."; return
        fi
    fi

    n_names=("${col_names[@]}"); n_types=("${col_types[@]}"); n_pk=$((idx + 1))

    if (( pk_index > 0 )); then
        q="Make '$name' the primary key (instead of '${col_names[pk_index - 1]}')?"
    else
        q="Make '$name' the primary key?"
    fi
    gz_confirm "$q" "Change" "Cancel" || { gz_info "Cancelled. Nothing was changed."; return; }
    gz_call at_save 0 || { gz_fail; return; }
    gz_info "'$name' is now the primary key of '$selected_table'."
}

gz_alter_rename_table() {
    local new="" old="$selected_table" dir="$DB_ROOT/$current_db"

    while true; do
        new=$(gz_entry "Rename Table" "New name for table '$old'."$'\n\n'"$GZ_NAME_RULES" "$new") || return
        if ! gz_call validate_name "$new" "Table"; then gz_fail; continue; fi
        if [[ "$new" == "$old" ]]; then gz_error "The new name is the same as the old one."; continue; fi
        # a change of letter case only (students -> Students) is allowed
        if [[ "${new,,}" != "${old,,}" ]]; then
            gz_call table_name_is_free "$new" || { gz_fail; continue; }
        fi
        break
    done

    gz_call check_database || { gz_fail; return; }

    if ! mv -- "$dir/$old.data" "$dir/$new.data" 2>/dev/null; then
        gz_error "Failed to rename table '$old'. Nothing was changed."; return
    fi
    if mv -- "$dir/$old.meta" "$dir/$new.meta" 2>/dev/null; then
        selected_table="$new"
        gz_info "Table '$old' renamed to '$new'."
        return
    fi
    # the .meta could not be renamed: give the .data its old name back
    if mv -- "$dir/$new.data" "$dir/$old.data" 2>/dev/null; then
        gz_error "Failed to rename table '$old'. Nothing was changed."
    else
        gz_error "Failed to rename table '$old', and the data file could not be moved back.
The files may now be named '$new.data' and '$old.meta'. Check the database folder."
    fi
}

gz_alter() {
    local meta data_file sel
    local rows=() pk_values=() REC=() columns=()

    gz_call check_database || { gz_fail; return; }
    gz_pick_table "Alter Table" "Choose the table." all || return

    while true; do
        meta="$DB_ROOT/$current_db/$selected_table.meta"
        data_file="$DB_ROOT/$current_db/$selected_table.data"

        # read the structure again each round. A .meta with no text = a table with
        # no columns yet: allowed (Add Column gives it its first column).
        if [[ -f "$meta" ]] && ! grep -q '[^[:space:]]' "$meta"; then
            col_names=(); col_types=(); pk_index=0; has_pk=0
        else
            gz_call load_table_meta "$meta" || { gz_fail; return; }
        fi
        if [[ ! -f "$data_file" ]]; then gz_error "The data file of table '$selected_table' (.data) is missing."; return; fi

        sel=$(gz_menu "Alter Table: $selected_table" "$(gz_structure_text)" \
              add    "➕  Add Column"            "At any position, old records get NULL" \
              drop   "🗑️  Drop Column"           "Not the primary key" \
              rename "✏️  Rename Column"          "Give a column a new name" \
              type   "🔁  Change Column Datatype" "integer <-> string (data is checked first)" \
              pk     "🔑  Change Primary Key"     "The new column needs no NULL and no duplicates" \
              table  "📄  Rename Table"           "Give the table a new name") || return

        if (( ${#col_names[@]} == 0 )) && [[ "$sel" != "add" && "$sel" != "table" ]]; then
            gz_error "The table has no columns yet. Use Add Column first."; continue
        fi

        case "$sel" in
            add)    gz_alter_add_column ;;
            drop)   gz_alter_drop_column ;;
            rename) gz_alter_rename_column ;;
            type)   gz_alter_change_type ;;
            pk)     gz_alter_change_pk ;;
            table)  gz_alter_rename_table ;;
        esac
    done
}


# ==========================================================
#  Menus
# ==========================================================
gz_database_menu() {
    local sel

    if [[ -z "$current_db" || ! -d "$DB_ROOT/$current_db" ]]; then
        gz_error "Not connected to a valid database."; return
    fi

    while true; do
        sel=$(GZ_BG=1 GZ_CANCEL="Disconnect" gz_menu "Database: $current_db" "Choose an operation" \
              create "➕  Create Table"      "Define columns, datatypes and a primary key" \
              list   "📋  List Tables"       "Show the tables of this database" \
              drop   "🗑️  Drop Table"        "Delete a table and its data" \
              insert "📥  Insert Into Table" "Add records with a form" \
              select "🔍  Select From Table" "Choose columns, filter with WHERE" \
              delete "✂️  Delete From Table"  "All records or the ones that match" \
              update "✏️  Update Table"       "Change values of matching records" \
              alter  "🛠️  Alter Table"        "Columns, primary key, table name") || break

        case "$sel" in
            create) gz_create_table ;;
            list)   gz_list_tables ;;
            drop)   gz_drop_table ;;
            insert) gz_insert ;;
            select) gz_select ;;
            delete) gz_delete ;;
            update) gz_update ;;
            alter)  gz_alter ;;
        esac

        # the database folder may have disappeared
        if [[ ! -d "$DB_ROOT/$current_db" ]]; then
            gz_error "Database '$current_db' no longer exists."; break
        fi
    done
}

gz_main_menu() {
    local sel
    while true; do
        sel=$(GZ_BG=1 GZ_CANCEL="Exit" gz_menu "Bash DBMS" "Main menu" \
              create  "➕  Create Database"    "Make a new database" \
              list    "📋  List Databases"     "Show all databases" \
              connect "🔌  Connect To Database" "Open a database and work with its tables" \
              drop    "🗑️  Drop Database"      "Delete a database and all its tables") || break

        case "$sel" in
            create)  gz_create_database ;;
            list)    gz_list_databases ;;
            connect) gz_connect_database ;;
            drop)    gz_drop_database ;;
        esac
    done
}

gz_main_menu
exit 0
