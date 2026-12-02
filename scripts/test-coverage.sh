# Sourced by build.sh for an instrumented test run.
prepare_test_coverage() {
    llvm_cov="$(xcrun --find llvm-cov)"
    llvm_profdata="$(xcrun --find llvm-profdata)"
    mkdir -p "$work/profiles"
    # Shared production files occur in several suites. Keep one symbol name per function in LCOV.
    common+=(-module-name CoverageTests -profile-generate -profile-coverage-mapping)
}

run_test_suite() {
    local suite="$1"
    shift
    if "$coverage"; then
        LLVM_PROFILE_FILE="$work/profiles/$suite.profraw" "$work/$suite" "$@"
    else
        "$work/$suite" "$@"
    fi
}

write_test_coverage() {
    local suite
    local profiles=("$work/profiles/"*.profraw)
    if [[ ! -f "${profiles[0]}" ]]; then
        printf 'No test executables produced coverage data.\n' >&2
        return 1
    fi
    local objects=("$work/${suites[0]}")
    for suite in "${suites[@]:1}"; do
        objects+=(--object "$work/$suite")
    done
    local profile="$work/tests.profdata"
    local destination="$output/coverage"
    local report=("${objects[@]}" "--instr-profile=$profile" '--ignore-filename-regex=(^|/)Tests/')
    "$llvm_profdata" merge --sparse "${profiles[@]}" -o "$profile" || return
    (cd "$root" && "$llvm_cov" report "${report[@]}") | tee "$work/coverage-summary.txt" || return
    "$llvm_cov" export --format=lcov "${report[@]}" > "$work/coverage.lcov" || return
    mkdir -p "$destination" || return
    mv "$work/coverage-summary.txt" "$destination/summary.txt" || return
    mv "$work/coverage.lcov" "$destination/coverage.lcov" || return
    printf 'Coverage reports: %s\n' "$destination"
}
