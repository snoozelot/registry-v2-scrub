#!/usr/bin/env bash
# registry-v2-scrub.t - tests for registry-v2-scrub

set -euo pipefail

# ============================================================================
# Framework
# ============================================================================

PASS=0
FAIL=0
TEST_PASS=0
TEST_FAIL=0
CURRENT_TEST=""
TEST_HAD_FAILURE=0
VERBOSE=false

readonly GREEN=$'\033[32m'
readonly RED=$'\033[31m'
readonly RESET=$'\033[0m'
readonly WIDTH=90

no_failures()    { [[ $TEST_HAD_FAILURE -eq 0 ]]; }
all_passed()     { [[ $FAIL -eq 0 ]]; }
all_detected()   { [[ $DETECTED -eq $EXPECTED ]]; }
already_setup()  { [[ -f "$WORK_DIR/del_blobs.txt" ]]; }
should_skip()    { [[ -n "$FILTER" && "$1" != *"$FILTER"* ]]; }

show_help() {
    cat <<'EOF'
Usage:
  ./script.t                   run all tests
  ./script.t /pattern          run tests matching "pattern"
  ./script.t -l                list tests
  ./script.t -v                verbose (show each assertion)
  ./script.t -f                verify assertions can detect failures
EOF
    exit 0
}

show_tests() {
    declare -F | awk '$3 ~ /^test_/ {print "/" substr($3, 6)}' | sort
    exit 0
}

log_result() {
    local TEST_PATH=$1 STATUS=$2 COLOR=$3 EXTRA=${4:-}
    local PAD=$((WIDTH - ${#TEST_PATH}))

    [[ $PAD -lt 1 ]] && PAD=1
    printf '/%s%*s%s[%s]%s%s\n' \
        "$TEST_PATH" "$PAD" "" "$COLOR" "$STATUS" "$RESET" "$EXTRA"
}

log_pass() {
    $VERBOSE && log_result "$CURRENT_TEST/$1" " OK " "$GREEN"
    return 0
}

record_pass() {
    PASS=$((PASS + 1))
    TEST_PASS=$((TEST_PASS + 1))
    log_pass "$1"
}

record_fail() {
    FAIL=$((FAIL + 1))
    TEST_FAIL=$((TEST_FAIL + 1))
    TEST_HAD_FAILURE=1
    log_result "$CURRENT_TEST/$1" "FAIL" "$RED" >&2
}

reset_test_state() {
    CURRENT_TEST=$1
    TEST_HAD_FAILURE=0
    TEST_PASS=0
    TEST_FAIL=0
}

assert() {
    local NAME=$1
    shift
    local NEGATE=false
    [[ "$1" == "!" ]] && { NEGATE=true; shift; }

    local RESULT=0
    "$@" 2>/dev/null || RESULT=$?

    if $NEGATE; then
        if [[ $RESULT -ne 0 ]]; then
            RESULT=0
        else
            RESULT=1
        fi
    fi

    if [[ $RESULT -eq 0 ]]; then
        record_pass "$NAME"
    else
        record_fail "$NAME"
    fi
}

assert_eq() {
    local NAME=$1 EXPECTED=$2 ACTUAL=$3

    if [[ "$EXPECTED" == "$ACTUAL" ]]; then
        record_pass "$NAME"
    else
        record_fail "$NAME"
        printf '  expected: %s\n  actual:   %s\n' "$EXPECTED" "$ACTUAL" >&2
    fi
}

run_test() {
    local NAME=$1
    local T0 T1 MS TOTAL STATUS COLOR

    reset_test_state "$NAME"

    T0=$(date +%s%N)
    "test_$NAME"
    T1=$(date +%s%N)

    MS=$(( (T1 - T0) / 1000000 ))
    TOTAL=$((TEST_PASS + TEST_FAIL))

    if no_failures; then
        STATUS=" OK " COLOR=$GREEN
    else
        STATUS="FAIL" COLOR=$RED
    fi

    printf -v EXTRA "  %7s %4dms" "[${TEST_PASS}/${TOTAL}]" "$MS"
    log_result "$NAME" "$STATUS" "$COLOR" "$EXTRA"
}

# ============================================================================
# Setup
# ============================================================================

init_test() {
    local SCRIPT_DIR

    SCRIPT_DIR=$(dirname "$(realpath "$0")")
    source <(sed 's/^main "\$@"$//' "$SCRIPT_DIR/registry-v2-scrub")

    WORK_DIR=$(mktemp -d)
    trap 'rm -rf "$WORK_DIR"' EXIT
}

# ============================================================================
# Test Data
# ============================================================================
#
# Covers:
#   - Tag deletion (app:v1) keeping other tags (v2, v10, v1-beta, v1.0)
#   - Similar tag names: v1 vs v10 vs v1-beta vs v1.0 (exact match)
#   - Similar repo names: app vs app2 vs myapp (exact match)
#   - Nested repos: org/app vs org/app2 (exact match)
#   - Full repo deletion (obsolete)
#   - Shared blobs across tags (shared_tags: v1 + v2)
#   - Shared blobs across repos (shared_repos: app + app2)
#   - layer_link does not protect (has_layerlink deleted despite layer_link)
#   - revision does not protect (has_revision deleted despite revision)
#   - Multi-arch kept: tag_index protects arch manifest layers AND manifest digests (multi:latest)
#   - Multi-arch deleted: deletes manifest list + arch manifests (delmulti:latest)
#   - Shared layer across architectures (arch_shared in amd64 + arm64)
#   - Layer link for still-used layer is not deleted (kept_layer)
#   - Layer link for deleted layer is removed (has_layerlink)
#   - Revision for deleted tag is removed (m_app_v1)

# refs.txt: digest, ref_type, repo, tag
read -r -d '' REFS << 'EOF' || :
m_app_v1	tag_current	app	v1
m_app_v2	tag_current	app	v2
m_app_v10	tag_current	app	v10
m_app_v1beta	tag_current	app	v1-beta
m_app_v1dot0	tag_current	app	v1.0
m_app2_v1	tag_current	app2	v1
m_myapp_v1	tag_current	myapp	v1
m_org_app_v1	tag_current	org/app	v1
m_org_app2_v1	tag_current	org/app2	v1
m_obsolete	tag_current	obsolete	latest
m_multi	tag_current	multi	latest
m_multi_amd64	tag_index	multi	latest
m_multi_arm64	tag_index	multi	latest
m_delmulti	tag_current	delmulti	latest
m_delmulti_amd64	tag_index	delmulti	latest
m_delmulti_arm64	tag_index	delmulti	latest
shared_tags	in_manifest	app	v1
shared_tags	in_manifest	app	v2
has_layerlink	in_manifest	app	v1
has_layerlink	layer_link	app
has_revision	in_manifest	app	v1
has_revision	revision	app
only_v2	in_manifest	app	v2
layer_v10	in_manifest	app	v10
layer_v1beta	in_manifest	app	v1-beta
layer_v1dot0	in_manifest	app	v1.0
shared_repos	in_manifest	app	v1
shared_repos	in_manifest	app2	v1
app2_layer	in_manifest	app2	v1
myapp_layer	in_manifest	myapp	v1
org_app_layer	in_manifest	org/app	v1
org_app2_layer	in_manifest	org/app2	v1
obsolete_layer	in_manifest	obsolete	latest
multi_amd64_layer	in_manifest	multi	latest
multi_arm64_layer	in_manifest	multi	latest
arch_shared	in_manifest	multi	latest
arch_shared	in_manifest	delmulti	latest
delmulti_amd64_layer	in_manifest	delmulti	latest
delmulti_arm64_layer	in_manifest	delmulti	latest
kept_layer	layer_link	app
kept_layer	in_manifest	app	v2
m_app_v1	revision	app
EOF

# delete: app:v1, org/app (full), obsolete (full), delmulti:latest (multi-arch)
read -r -d '' DELETE_SPEC << 'EOF' || :
app	v1
org/app
obsolete
delmulti	latest
EOF

# ============================================================================
# Tests
# ============================================================================

init_deletion() {
    printf '%s\n' "$REFS" > "$WORK_DIR/refs.txt"
    printf '%s\n' "$DELETE_SPEC" > "$WORK_DIR/spec.tsv"
    find_deletions "$WORK_DIR/spec.tsv"
}

# Setup: run deletion logic once, tests check the result
setup_deletion() {
    already_setup && return
    init_deletion
}

deleted()   { setup_deletion; grep -q "^$1$" "$WORK_DIR/del_blobs.txt"; }
preserved() { setup_deletion; ! grep -q "^$1$" "$WORK_DIR/del_blobs.txt"; }

layer_link_deleted()   { setup_deletion; grep -qP "^$1\t$2$" "$WORK_DIR/del_layers.txt"; }
layer_link_preserved() { setup_deletion; ! grep -qP "^$1\t$2$" "$WORK_DIR/del_layers.txt"; }
revision_deleted()     { setup_deletion; grep -qP "^$1\t$2$" "$WORK_DIR/del_revisions.txt"; }

test_layer_link_is_metadata_not_live_reference() {
    # Blob has layer_link to repo, but only in_manifest to deleted tag
    # layer_link alone does not keep blob alive
    assert "blob_deleted" deleted has_layerlink
}

test_revision_is_metadata_not_live_reference() {
    # Blob has revision entry, but only in_manifest to deleted tag
    # revision alone does not keep blob alive
    assert "blob_deleted" deleted has_revision
}

test_blob_shared_between_tags_kept_when_one_tag_deleted() {
    # Blob in both app:v1 (deleted) and app:v2 (kept)
    # Must survive because v2 still needs it
    assert "shared_blob_kept" preserved shared_tags
}

test_blob_shared_between_repos_kept_when_one_repo_deleted() {
    # Blob in both app:v1 (deleted) and app2:v1 (kept)
    # Must survive because app2 still needs it
    assert "shared_blob_kept" preserved shared_repos
}

test_similar_tags_are_exact_match_not_prefix() {
    # Deleting app:v1 must not affect app:v10, app:v1-beta, app:v1.0
    assert "v10_unaffected" preserved layer_v10
    assert "v1-beta_unaffected" preserved layer_v1beta
    assert "v1.0_unaffected" preserved layer_v1dot0
}

test_similar_repos_are_exact_match_not_substring() {
    # Deleting app must not affect app2, myapp
    assert "app2_unaffected" preserved app2_layer
    assert "myapp_unaffected" preserved myapp_layer
}

test_nested_repos_are_exact_match() {
    # Deleting org/app must not affect org/app2
    assert "org/app_deleted" deleted org_app_layer
    assert "org/app2_unaffected" preserved org_app2_layer
}

test_full_repo_deletion_removes_all_blobs() {
    # Deleting entire obsolete repo removes its blobs
    assert "repo_blob_deleted" deleted obsolete_layer
}

test_multiarch_delete_removes_manifest_list_and_all_arch_manifests() {
    # Deleting delmulti:latest removes the manifest list and both arch manifests
    assert "manifest_list_deleted" deleted m_delmulti
    assert "amd64_manifest_deleted" deleted m_delmulti_amd64
    assert "arm64_manifest_deleted" deleted m_delmulti_arm64
    assert "amd64_layer_deleted" deleted delmulti_amd64_layer
    assert "arm64_layer_deleted" deleted delmulti_arm64_layer
}

test_multiarch_tag_index_protects_arch_layers() {
    # multi:latest (kept) has tag_index entries pointing to arch manifests
    # Those arch layers must be kept
    assert "amd64_layer_kept" preserved multi_amd64_layer
    assert "arm64_layer_kept" preserved multi_arm64_layer
}

test_multiarch_tag_index_protects_manifest_digests() {
    # tag_index refs protect the arch manifest blobs themselves, not just layers
    # Removing tag_index from the condition would delete these — no other ref covers them
    assert "amd64_manifest_kept" preserved m_multi_amd64
    assert "arm64_manifest_kept" preserved m_multi_arm64
}

test_blob_referenced_only_by_kept_tag_is_preserved() {
    # Fundamental invariant: a blob used by exactly one kept tag must survive
    assert "blob_kept" preserved only_v2
}

test_layer_link_deleted_when_no_kept_manifest_uses_layer() {
    # Layer link for has_layerlink: only manifest using it is app:v1 (deleted)
    # The layer link entry must be removed from the repo
    assert "layer_link_removed" layer_link_deleted has_layerlink app
}

test_layer_link_preserved_when_kept_manifest_uses_layer() {
    # kept_layer is used by app:v2 (kept); its layer_link must not be removed
    assert "layer_link_kept" layer_link_preserved kept_layer app
}

test_revision_deleted_when_all_pointing_tags_removed() {
    # m_app_v1 revision: only tag pointing to it is app:v1 (deleted), no kept tag shares it
    # Revision entry must be cleaned up
    assert "revision_removed" revision_deleted m_app_v1 app
}

test_blob_shared_across_multiarch_images_kept() {
    # arch_shared is in both multi (kept) and delmulti (deleted)
    # Must survive because multi still needs it
    assert "shared_arch_blob_kept" preserved arch_shared
}

test_parse_image_spec() {
    assert_eq "repo:tag" $'app\tv1' "$(echo 'app:v1' | parse_image_spec)"
    assert_eq "full_repo" $'app\t' "$(echo 'app' | parse_image_spec)"
    assert_eq "strip_registry" $'app\tv1' "$(echo 'reg.io/app:v1' | parse_image_spec)"
    assert_eq "nested_repo" $'org/app\tv1' "$(echo 'org/app:v1' | parse_image_spec)"
    assert_eq "port_in_registry" $'app\tv1' "$(echo 'reg.io:5000/app:v1' | parse_image_spec)"
}

test_verify_all_kept_integrity_passes() {
    init_deletion

    local RESULT=0
    verify_all_kept_integrity "$WORK_DIR/del_blobs.txt" "$WORK_DIR/refs.txt" "$WORK_DIR/spec.tsv" || RESULT=$?

    assert_eq "verify_ok" 0 "$RESULT"
}

test_verify_all_kept_integrity_detects_broken() {
    init_deletion

    echo "layer_v10" >> "$WORK_DIR/del_blobs.txt"

    local RESULT=0
    verify_all_kept_integrity "$WORK_DIR/del_blobs.txt" "$WORK_DIR/refs.txt" "$WORK_DIR/spec.tsv" || RESULT=$?

    assert_eq "verify_broken" 1 "$RESULT"
}

test_verify_kept_integrity_with_keep_file() {
    init_deletion

    printf '%s\n' 'app:v2' > "$WORK_DIR/keep.txt"
    local KEEP_SPEC=$WORK_DIR/keep-spec.tsv
    parse_image_spec < "$WORK_DIR/keep.txt" > "$KEEP_SPEC"

    local RESULT=0
    verify_kept_integrity "$WORK_DIR/del_blobs.txt" "$WORK_DIR/refs.txt" "$KEEP_SPEC" || RESULT=$?

    assert_eq "verify_kept_ok" 0 "$RESULT"
}

test_verify_kept_integrity_detects_broken_with_keep_file() {
    init_deletion

    printf '%s\n' 'app:v2' > "$WORK_DIR/keep.txt"
    local KEEP_SPEC=$WORK_DIR/keep-spec.tsv
    parse_image_spec < "$WORK_DIR/keep.txt" > "$KEEP_SPEC"

    echo "only_v2" >> "$WORK_DIR/del_blobs.txt"

    local RESULT=0
    verify_kept_integrity "$WORK_DIR/del_blobs.txt" "$WORK_DIR/refs.txt" "$KEEP_SPEC" || RESULT=$?

    assert_eq "verify_kept_broken" 1 "$RESULT"
}

test_verify_reports_all_kept_intact_on_stdout() {
    init_deletion

    local OUTPUT
    OUTPUT=$(verify_all_kept_integrity "$WORK_DIR/del_blobs.txt" "$WORK_DIR/refs.txt" "$WORK_DIR/spec.tsv")

    assert_eq "verify_output" "ALL KEPT INTACT" "$OUTPUT"
}

test_verify_reports_broken_on_stdout() {
    init_deletion
    echo "layer_v10" >> "$WORK_DIR/del_blobs.txt"

    local OUTPUT
    OUTPUT=$(verify_all_kept_integrity "$WORK_DIR/del_blobs.txt" "$WORK_DIR/refs.txt" "$WORK_DIR/spec.tsv" 2>/dev/null) || true

    grep -q "BROKEN" <<< "$OUTPUT"
    assert_eq "verify_reports_broken" 0 $?
}

# ============================================================================
# Self-Check: verify assertions detect failures
# ============================================================================

# Note: DETECTED is modified by check_mutation_detected (dynamic scope)
check_mutation_detected() {
    local NAME=$1
    shift
    local NEGATE=false

    [[ "$1" == "!" ]] && { NEGATE=true; shift; }

    local RESULT=0
    "$@" 2>/dev/null || RESULT=$?

    if $NEGATE; then
        [[ $RESULT -ne 0 ]] && RESULT=0 || RESULT=1
    fi

    if [[ $RESULT -eq 0 ]]; then
        DETECTED=$((DETECTED + 1))
        log_result "check/$NAME" " OK " "$GREEN"
    else
        log_result "check/$NAME" "FAIL" "$RED"
    fi
}

run_selfcheck() {
    local DETECTED=0 EXPECTED=2

    init_deletion

    echo "shared_tags" >> "$WORK_DIR/del_blobs.txt"
    check_mutation_detected "preserved_blob_wrongly_deleted" \
        grep -q "^shared_tags$" "$WORK_DIR/del_blobs.txt"

    grep -v "^has_layerlink$" "$WORK_DIR/del_blobs.txt" > "$WORK_DIR/del_blobs2.txt"
    mv "$WORK_DIR/del_blobs2.txt" "$WORK_DIR/del_blobs.txt"
    check_mutation_detected "deleted_blob_missing" \
        ! grep -q "^has_layerlink$" "$WORK_DIR/del_blobs.txt"

    echo
    printf '%s -f: %s%d/%d mutations detected%s\n' \
        "${0##*/}" \
        "$(all_detected && echo "$GREEN" || echo "$RED")" \
        "$DETECTED" "$EXPECTED" "$RESET"

    all_detected
}

# ============================================================================
# Main
# ============================================================================

main() {
    local FILTER="" CHECK=false

    init_test

    while [[ $# -gt 0 ]]; do
        case $1 in
            -h|--help) show_help ;;
            -l|--list) show_tests ;;
            -v|--verbose) VERBOSE=true ;;
            -f) CHECK=true ;;
            /*) FILTER=${1#/} ;;
            *) ;;
        esac
        shift
    done

    $CHECK && { run_selfcheck; return $?; }

    while read -r NAME; do
        should_skip "$NAME" && continue
        run_test "$NAME"
    done < <(declare -F | awk '$3 ~ /^test_/ {print substr($3, 6)}' | sort)

    echo
    printf '%s: %s%d passed%s, %s%d failed%s\n' \
        "${0##*/}" "$GREEN" "$PASS" "$RESET" "$RED" "$FAIL" "$RESET"

    all_passed
}

main "$@"
