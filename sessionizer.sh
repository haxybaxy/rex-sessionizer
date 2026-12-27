#!/usr/bin/env bash
#
# rex-sessionizer picker. Started by init.lua in a floating terminal; see
# that file for the Lua side.
#
#   sessionizer.sh --work-dir DIR [--depth N] ... [--current LABEL]
#                  [--exclude PATTERN]... [--home] [--new-tab] [--list]
#
# --work-dir may be given more than once. --depth applies to the work dir
# before it: with depth 0, the default, the work dir's subdirectories are the
# projects; with depth N, the directories N levels below the work dir are
# scanned for projects instead, so with depth 1 each subdirectory of each of
# the work dir's subdirectories is a project.
#
# Basic behavior:
# - Lists project directories inside the work dirs as options in a fuzzy
#   picker (fzf)
# - Hands the chosen directory to Rex with `rex do sessionizer_go`, which
#   creates or finds the session and asks the app to show it (this needs
#   Remote Control on in Rex → Settings → Rex Server)
# - Current session is always placed at the bottom of the list for easy switching
#
# Smart nested directory handling:
# - If the current project only contains subdirectories (no files),
#   those subdirectories are shown at the top of the picker
# - If the current project's parent only contains directories,
#   all sibling directories are shown at the top
# - Top-level work directories are always available at the bottom of the list
#
# Example structure:
#   ~/work/
#   ├── project1/
#   └── project2/
#       ├── project2-fe/
#       └── project2-be/
#
# Picker shows:
# - When not in project2: project1, project2
# - When in project2 or its subdirectories: project2-fe, project2-be, project1, project2
#
# --exclude PATTERN leaves out directories whose name matches the glob PATTERN
# (e.g. '*.worktree'), at every level. It can be given more than once.
#
# --home lists the home directory too, always first.
#
# --new-tab hands the pick to sessionizer_new_tab instead, which opens a new tab
# when the project already has a session.
#
# --list prints the candidates in picker order, one absolute path per line,
# and exits. The native picker (picker = "native" in init.lua) lists these in
# Rex's command palette; it also helps with debugging.

set -euo pipefail

work_dirs=()
depths=()
current=""
list_only=false
show_home=false
action=sessionizer_go
excludes=()

while [[ $# -gt 0 ]]; do
    case $1 in
        --work-dir) work_dirs+=("${2%/}"); depths+=(0); shift 2 ;;
        --depth)
            if [[ ${#work_dirs[@]} -eq 0 ]]; then
                echo "sessionizer: --depth must follow a --work-dir" >&2; exit 2
            fi
            if ! [[ $2 =~ ^[0-9]+$ ]]; then
                echo "sessionizer: --depth takes a whole number, got: $2" >&2; exit 2
            fi
            depths[${#depths[@]}-1]=$2; shift 2 ;;
        --current)  current=$2;  shift 2 ;;
        --exclude)  excludes+=("$2"); shift 2 ;;
        --home)     show_home=true; shift ;;
        --new-tab)  action=sessionizer_new_tab; shift ;;
        --list)     list_only=true; shift ;;
        *) echo "sessionizer: unknown option: $1" >&2; exit 2 ;;
    esac
done
if [[ ${#work_dirs[@]} -eq 0 ]]; then
    work_dirs=("$HOME/work")
    depths=(0)
fi

# Functions
has_only_directories() {
    local dir=$1
    # Count non-directory items *excluding* .DS_Store
    local non_dirs
    non_dirs=$(find "$dir" -mindepth 1 -maxdepth 1 ! -type d ! -name ".DS_Store" 2>/dev/null | wc -l)

    # True if: no non-dir items AND at least one subdirectory exists
    [[ $non_dirs -eq 0 ]] && [[ -n "$(subdirectories "$dir")" ]]
}

# True if the directory's name matches an --exclude pattern.
is_excluded() {
    local name=${1##*/} pattern
    # The ${a[@]+...} form keeps bash 3.2 quiet about an empty array under set -u.
    for pattern in ${excludes[@]+"${excludes[@]}"}; do
        # shellcheck disable=SC2053 # the pattern is a glob on purpose
        [[ $name == $pattern ]] && return 0
    done
    return 1
}

# Subdirectories of a directory, sorted, without excluded ones. A work dir that
# doesn't exist lists nothing, so the others still list.
subdirectories() {
    { find "$1" -mindepth 1 -maxdepth 1 -type d 2>/dev/null || true; } | sort -f |
        while IFS= read -r dir; do
            is_excluded "$dir" || echo "$dir"
        done
}

# The directories whose subdirectories are projects: each work dir, or with a
# depth, the directories that many levels below it, without excluded ones.
roots=()
find_roots() {
    local i level n dir
    for i in "${!work_dirs[@]}"; do
        level=${work_dirs[i]}
        for ((n = 0; n < 10#${depths[i]}; n++)); do
            [[ -n $level ]] || break
            level=$(while IFS= read -r dir; do subdirectories "$dir"; done <<< "$level")
        done
        [[ -n $level ]] || continue
        while IFS= read -r dir; do roots+=("$dir"); done <<< "$level"
    done
}

# Bash 3.2, macOS's, treats an empty array as unset under set -u.
all_roots() {
    [[ ${#roots[@]} -gt 0 ]] && printf '%s\n' "${roots[@]}"
    return 0
}

is_root() {
    local root
    while IFS= read -r root; do
        [[ $root == "$1" ]] && return 0
    done < <(all_roots)
    return 1
}

get_top_level_directories() {
    local root
    while IFS= read -r root; do
        subdirectories "$root"
    done < <(all_roots)
}

# The directory of the current session: the first one (up to two levels below
# a root) whose name is the session's label. Excluded directories, and those
# inside one, don't count: an archived copy must not stand in for the project
# of the same name.
find_current_directory() {
    local label=$1 root dir parent
    [[ -z $label ]] && return 0
    while IFS= read -r root; do
        while IFS= read -r dir; do
            # Not basename: a process per directory takes seconds in a big tree.
            [[ ${dir##*/} == "$label" ]] || continue
            is_excluded "$dir" && continue
            parent=${dir%/*}
            [[ $parent != "$root" ]] && is_excluded "$parent" && continue
            echo "$dir"
            return
        done < <(find "$root" -mindepth 1 -maxdepth 2 -type d 2>/dev/null)
    done < <(all_roots)
}

find_work_directories() {
    local current_dir=$1

    # If not in a project, just show top-level directories
    if [[ -z $current_dir ]]; then
        get_top_level_directories
        return
    fi

    local parent_dir
    parent_dir=$(dirname "$current_dir")
    local context_dirs=""

    # Check if current directory only has subdirectories
    if has_only_directories "$current_dir"; then
        # Show subdirectories of current directory
        context_dirs=$(subdirectories "$current_dir")
    # Check if parent only has directories and parent is not a root
    elif ! is_root "$parent_dir" && has_only_directories "$parent_dir"; then
        # Show sibling directories (including current)
        context_dirs=$(subdirectories "$parent_dir")
    fi

    # If we have context directories, show them first, then top-level
    if [[ -n $context_dirs ]]; then
        printf "%s\n%s\n" "$context_dirs" "$(get_top_level_directories)"
    else
        get_top_level_directories
    fi
}

# Candidates in picker order: with --home the home directory, then context dirs,
# top-level dirs, current dir last.
# Work dirs can overlap, so each directory is kept only where it comes first.
candidates() {
    local current_dir=$1
    local all_dirs
    all_dirs=$({
        if $show_home; then echo "$HOME"; fi
        find_work_directories "$current_dir"
    } | awk '!seen[$0]++')

    if [[ -n $current_dir ]] && grep -qxF "$current_dir" <<< "$all_dirs"; then
        grep -vxF "$current_dir" <<< "$all_dirs" || true
        echo "$current_dir"
    else
        echo "$all_dirs"
    fi
}

# Main script
main() {
    find_roots

    local current_dir
    current_dir=$(find_current_directory "$current")

    if $list_only; then
        candidates "$current_dir"
        return
    fi

    local header="Switch project"
    [[ -n $current ]] && header="Current session: $current"
    [[ $action == sessionizer_new_tab ]] && header="New tab in project"

    local selected
    selected=$(candidates "$current_dir" | sed -e "s|^$HOME/||" -e "s|^$HOME\$|~|" |
        fzf --header="$header" --prompt="project> ") || true

    [[ -z $selected ]] && return
    # shellcheck disable=SC2088 # the picker shows the home directory as ~
    [[ $selected == "~" ]] && selected=$HOME
    [[ $selected == /* ]] || selected="$HOME/$selected"

    # shellcheck disable=SC1010
    if ! rex do "$action" path="$selected" >/dev/null; then
        echo
        echo "Could not switch to $selected." >&2
        echo "If the error above mentions Remote Control, turn it on in Rex → Settings → Rex Server." >&2
        read -r -p "Press Enter to close…"
    fi
}

main
