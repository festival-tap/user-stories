#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
OUT_DIR="${SCRIPT_DIR}/output"
OUT_FILE="${OUT_DIR}/repo-dump.txt"
TO_STDOUT=false
[[ "${1:-}" == "--stdout" ]] && TO_STDOUT=true

mkdir -p "${OUT_DIR}"
cd "${REPO_ROOT}"

# Build/IDE/tooling directories, matched at ANY depth (fixes nested aws/target, jdk/target).
EXCLUDE_RE='(^|/)(\.git|target|\.idea|\.m2|node_modules|\.mvn/wrapper)/|^\.ai/dump/output/'
# Binary or noise files.
EXCLUDE_FILE_RE='\.(jar|class|png|jpe?g|gif|webp|pdf|zip|tar|gz|lock|iml|ipr|iws|log)$|(^|/)\.DS_Store$'

list_files() {
  if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    # Tracked + untracked-but-not-ignored: honours .gitignore automatically.
    git ls-files -z --cached --others --exclude-standard
  else
    find . -type f -print0 | sed -z 's|^\./||'
  fi
}

dump_stream() {
  echo "================================================================================"
  echo "REPOSITORY DUMP: $(basename "${REPO_ROOT}")"
  echo "GENERATED AT   : $(date -u +"%Y-%m-%dT%H:%M:%SZ")"
  echo "================================================================================"
  echo ""

  list_files | LC_ALL=C sort -z | while IFS= read -r -d '' rel_path; do
    [[ -f "${rel_path}" ]] || continue
    [[ "${rel_path}" =~ ${EXCLUDE_RE} ]] && continue
    [[ "${rel_path}" =~ ${EXCLUDE_FILE_RE} ]] && continue
    grep -Iq . "${rel_path}" 2>/dev/null || continue

    echo "--------------------------------------------------------------------------------"
    echo "FILE: ${rel_path}"
    echo "--------------------------------------------------------------------------------"
    cat "${rel_path}"
    echo ""
    echo ""
  done
}

if [[ "${TO_STDOUT}" == true ]]; then
  dump_stream
else
  dump_stream > "${OUT_FILE}"
  echo "Dumped repository to: ${OUT_FILE}"
fi
