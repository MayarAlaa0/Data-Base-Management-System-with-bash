# Data-Base-Management-System-with-bash
# Bash DBMS

A lightweight database management system written in pure Bash. Databases, tables and records are stored as plain files, and the system is used through a terminal menu (`main.sh`) or an optional Zenity graphical interface (`gui.sh`).

## Features

- **Databases:** create, list, connect to and drop databases.
- **Tables:** create, list and drop tables, with `integer` and `string` columns and an optional primary key.
- **Records:** insert, select, update and delete.
- **Alter Table:** add, drop and rename columns, change a column's datatype, change the primary key, and rename the table.
- **WHERE filters:** conditions joined with `AND` / `OR` (`AND` is evaluated first, as in SQL).
  - Integer columns: `=`, `!=`, `>`, `<`, `>=`, `<=`, `IS NULL`, `IS NOT NULL`
  - String columns: `=`, `!=`, `LIKE`, `NOT LIKE`, `IS NULL`, `IS NOT NULL`
- **NULL support:** an empty value is NULL; it is never allowed in a primary key.
- **Input validation:** every name and value is checked before anything is written.

## Requirements

- Linux with Bash 4.4 or newer and the GNU tools (`awk`, `sed`, `find`, `grep`, `sort`, `stat`, `truncate`). macOS is not supported out of the box: its default Bash is 3.2 and its `find` and `stat` are the BSD versions.
- Write access to the project folder, because the `databases/` folder is created inside it.
- For the GUI only: `zenity` and a graphical session.

No `chmod` is needed. The scripts are started with `bash` and loaded with `source`, so they only need to be readable, and the files the program creates use the normal permissions of the current user.

## Getting Started

```bash
git clone <repository-url>
cd <repository-folder>

bash main.sh     # terminal interface
bash gui.sh      # graphical interface (requires zenity)
```

Databases are created in a `databases/` folder next to the scripts on first run.

## Project Structure

| File | Purpose |
|---|---|
| `main.sh` | Entry point, setup and Main Menu |
| `gui.sh` | Zenity graphical front end (reuses the same backend) |
| `validation.sh` | Name rules, value rules, menu input checking, list picking |
| `common.sh` | Shared helpers (yes/no question, record splitting, column choice, safe file writes) |
| `databases.sh` | Create / List / Connect / Drop Database |
| `tables.sh` | Database Menu, Create Table, table loading and integrity checks |
| `insert.sh` | Insert Into Table |
| `select.sh` | Select From Table (query builder) |
| `update_rows.sh` | Update Table |
| `delete_rows.sh` | Delete From Table |
| `alter_table.sh` | Alter Table |
| `list_drop.sh` | List Tables / Drop Table |
| `where.sh` | WHERE condition builder and evaluator |

## Storage Format

Each database is a folder. Each table is two files inside it:

- `<table>.meta` - one line per column: `name:type:primary_key` (`yes` / `no`)
- `<table>.data` - one record per line, values separated by `:`

```text
# students.meta          # students.data
id:integer:yes           101:Mona:21
name:string:no           102:Ali:
age:integer:no           103::19
```

In `students.data`, the empty value in record 102 is a NULL `age`, and the empty value in record 103 is a NULL `name`.

## Rules

- **Names** (databases, tables, columns): letters, digits and `_` only; must start with a letter; at most 64 characters; no spaces; MySQL reserved words are not allowed; letter case is ignored when checking for duplicates.
- **Integers:** whole numbers with an optional leading `-`; no leading zeros; at most 18 digits.
- **Strings:** any text without `:` or control characters. Spaces are kept exactly as typed, including at the start or end, and a value of only spaces is a real value, not NULL.
- **Primary key:** optional, at most one per table, unique, never NULL. Values are compared as exact text, and so are `a` and `a ` (with a trailing space).

## Data Safety

- Every write operation checks the table structure and all records before changing anything, and never overwrites a table that fails the check.
- Files are replaced through a temporary file and `mv`, so a failed write leaves the original untouched.
- Insert appends one record in a single step and cuts the file back if the write fails.
- Alter Table keeps backups while it works and restores the original files if a step fails.
