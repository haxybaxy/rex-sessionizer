#!/usr/bin/env bash
# Checks the picker's directory list and order against a fixture. Needs only
# bash and find; Rex isn't involved.
#
#   bash test/list_test.sh

set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
script=$root/sessionizer.sh

tmp=$(mktemp -d "${TMPDIR:-/tmp}/rex-sessionizer-test.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
w=$tmp/work
mkdir -p "$w/project1" "$w/project2/project2-fe" "$w/project2/project2-be" "$w/zeta"
touch "$w/project1/README.md" "$w/project2/project2-fe/package.json" "$w/project2/.DS_Store"

# A second work dir, scanned at depth 1: its subdirectories group projects.
c=$tmp/clients
mkdir -p "$c/acme/site" "$c/acme/shop/shop-fe" "$c/acme/shop/shop-be" "$c/globex/portal" "$c/globex/notes"
touch "$c/acme/README.md" "$c/globex/portal/index.html"

failed=0
# Extra script arguments for the next checks.
extra=()

# The work dir arguments of the checks below; set per group of checks.
work_args=(--work-dir "$w")

# check LABEL CURRENT EXPECTED...
check() {
    local label=$1 current=$2
    shift 2
    local expected got
    expected=$(printf '%s\n' "$@")
    got=$("$script" "${work_args[@]}" --current "$current" ${extra[@]+"${extra[@]}"} --list |
        sed -e "s|^$w/||" -e "s|^$tmp/||")
    # sed indents every line of the lists below, not just the first.
    # shellcheck disable=SC2001
    if [[ $got == "$expected" ]]; then
        echo "ok   $label"
    else
        echo "FAIL $label"
        echo "  expected:"; sed 's/^/    /' <<<"$expected"
        echo "  got:";      sed 's/^/    /' <<<"$got"
        failed=1
    fi
}

check "no current session"        ""          project1 project2 zeta
check "current session last"      project1    project2 zeta project1
check "subprojects first"         project2    project2/project2-be project2/project2-fe project1 zeta project2
check "siblings first"            project2-fe project2/project2-be project1 project2 zeta project2/project2-fe
check "unknown session"           nosuch      project1 project2 zeta

# Two work dirs, the second at depth 1.
work_args=(--work-dir "$w" --work-dir "$c" --depth 1)

check "several work dirs, in order" "" \
    project1 project2 zeta clients/acme/shop clients/acme/site clients/globex/notes clients/globex/portal
check "a depth-1 project is current" site \
    project1 project2 zeta clients/acme/shop clients/globex/notes clients/globex/portal clients/acme/site
check "a depth-1 project's subprojects first" shop \
    clients/acme/shop/shop-be clients/acme/shop/shop-fe \
    project1 project2 zeta clients/acme/site clients/globex/notes clients/globex/portal clients/acme/shop
check "no siblings of a depth-1 project from its group" notes \
    project1 project2 zeta clients/acme/shop clients/acme/site clients/globex/portal clients/globex/notes

work_args=(--work-dir "$tmp/missing" --work-dir "$w")
check "a missing work dir lists nothing" "" project1 project2 zeta

# Overlapping work dirs: project2's subdirectories are both its subprojects and
# projects of the second work dir.
work_args=(--work-dir "$w" --work-dir "$w" --depth 1)
check "overlapping work dirs list each project once" project2 \
    project2/project2-be project2/project2-fe project1 zeta project2
work_args=(--work-dir "$w" --work-dir "$w/")
check "so does a work dir given twice" "" project1 project2 zeta

# A depth that's not a number, and one with no work dir.
for bad in "--work-dir $w --depth x" "--depth 1"; do
    # shellcheck disable=SC2086
    if "$script" $bad --list >/dev/null 2>&1; then
        echo "FAIL rejects: $bad"; failed=1
    else
        echo "ok   rejects: $bad"
    fi
done

# Excluded directories, at the top level and nested.
work_args=(--work-dir "$w")
mkdir -p "$w/zeta.worktree" "$w/project2/project2-fe.worktree" "$w/old"
extra=(--exclude '*.worktree' --exclude old)
check "excludes by pattern"       ""          project1 project2 zeta
check "excludes nested"           project2    project2/project2-be project2/project2-fe project1 zeta project2

# An excluded directory holding a copy of a project, and one of its own.
mkdir -p "$w/old/project1" "$w/old/retired"
touch "$w/old/project1/README.md" "$w/old/retired/README.md"
check "a copy in an excluded dir isn't current" project1 project2 zeta project1
check "nor are an excluded dir's own projects"  retired  project1 project2 zeta
check "nor is an excluded dir"                  old      project1 project2 zeta

# Excluding with several work dirs, the second at depth 1.
work_args=(--work-dir "$w" --work-dir "$c" --depth 1)
extra=(--exclude '*.worktree' --exclude old --exclude acme --exclude notes)
check "excludes groups, and projects in the others" "" project1 project2 zeta clients/globex/portal
check "an excluded group's projects aren't current" shop project1 project2 zeta clients/globex/portal

# The home directory. The fixture's root stands in for it.
export HOME=$tmp
work_args=(--work-dir "$w")
extra=(--exclude '*.worktree' --exclude old --home)
check "lists the home directory first"  project2 \
    "$tmp" project2/project2-be project2/project2-fe project1 zeta project2
work_args=(--work-dir "$tmp/nowhere")
check "even with no projects"           "" "$tmp"

# What the float hands back, with stand-ins for fzf, which picks the first line,
# and rex, which records its arguments.
bin=$tmp/bin
mkdir -p "$bin"
printf '#!/bin/sh\nhead -n 1\n' >"$bin/fzf"
# shellcheck disable=SC2016 # $* is for the stand-in to expand
printf '#!/bin/sh\necho "$*" >"%s"\n' "$tmp/handed" >"$bin/rex"
chmod +x "$bin/fzf" "$bin/rex"

# hands_back LABEL EXPECTED ARGS...
hands_back() {
    local label=$1 expected=$2 got
    shift 2
    PATH=$bin:$PATH "$script" --work-dir "$w" --exclude old "$@"
    got=$(cat "$tmp/handed")
    if [[ $got == "$expected" ]]; then
        echo "ok   $label"
    else
        echo "FAIL $label"; echo "  expected: $expected"; echo "  got:      $got"
        failed=1
    fi
}

hands_back "the float hands back the pick"  "do sessionizer_go path=$w/project1"
hands_back "with --new-tab, for a new tab"  "do sessionizer_new_tab path=$w/project1" --new-tab
hands_back "and the home directory"         "do sessionizer_go path=$tmp" --home

exit $failed
